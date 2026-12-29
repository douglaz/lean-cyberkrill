#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# Runs the offline commands of the port and of the Reference on the same inputs and compares
# them: parsed JSON values (or the printed text when a command prints no JSON) and success or
# refusal (rejecting signal deaths). Every row is EQUAL, DOCUMENTED_DIFF (a difference the docs/reference-differences.md section "Differences from the
# Reference" lists, named in the row) or MISMATCH. The script exits 1 on any MISMATCH.
#
#   bash scripts/equivalence-run.sh [<lean-binary> [<rust-binary>]]
#
# Without arguments the binaries come from
#   nix build --no-link --print-out-paths .#default
#   nix build --no-link --print-out-paths github:douglaz/cyberkrill/27cad1faba86260b06665a89f0af5134d23525c2
# Both builds may fetch; nothing after them does. The commands run inside
# `unshare -rn sh -c 'ip link set lo up && ...'`, a network namespace with only the loopback
# interface, with HOME set to a fresh temporary directory, and only offline commands run: no
# Reference command that makes a request is ever started. Fiat amounts are left out for that
# reason.
#
# Inputs: the published vectors already in this repository (BOLT #11 examples, the Reference's
# own invite vectors, BIP174/370/371 PSBTs), and LNURLs and amounts written out below.
# `generate-mnemonic` prints nothing of what it generates: only exit status and word count.
# Nothing is written outside the temporary directory, which is removed at the end; the script
# keeps no record of a run.
#
# Needs bash, python3, unshare (unprivileged user namespaces) and ip.
# Exit 0: no MISMATCH. 1: a MISMATCH. 2: a usage or setup error.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }
setup_error() { echo "setup error: $*" >&2; exit 2; }
reference_commit=27cad1faba86260b06665a89f0af5134d23525c2

(( $# <= 2 )) || usage_error "equivalence-run.sh [<lean-binary> [<rust-binary>]]"
for tool in python3 unshare ip; do
    command -v "$tool" >/dev/null || usage_error "required tool missing: $tool"
done
script_dir=$(cd "$(dirname "$0")" && pwd -P)
repo=$(cd "$script_dir/.." && pwd -P)

if (( $# >= 1 )); then lean=$1; else
    lean_out=$(cd "$repo" && nix build --no-link --print-out-paths .#default) || setup_error "failed to build .#default"
    lean=$lean_out/bin/cyberkrill
fi
if (( $# == 2 )); then rust=$2; else
    rust_out=$(nix build --no-link --print-out-paths "github:douglaz/cyberkrill/$reference_commit") || setup_error "failed to build Reference $reference_commit"
    rust=$rust_out/bin/cyberkrill
fi
[[ -x $lean ]] || usage_error "not an executable: $lean"
[[ -x $rust ]] || usage_error "not an executable: $rust"
lean=$(cd "$(dirname "$lean")" && pwd -P)/$(basename "$lean")
rust=$(cd "$(dirname "$rust")" && pwd -P)/$(basename "$rust")

for f in packages/lightning/test-data/bolt11.json packages/fedimint-invite/test-data/primary.json \
         packages/bitcoin/BitcoinTests/PsbtVectors.lean; do
    [[ -f $repo/$f ]] || usage_error "missing vector file: $f"
done

work=$(mktemp -d) || setup_error "failed to create temporary directory"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/home" || setup_error "failed to create working directories"
cp "$repo/packages/lightning/test-data/bolt11.json" "$work/bolt11.json" || setup_error "failed to stage bolt11 vectors"
cp "$repo/packages/fedimint-invite/test-data/primary.json" "$work/invites.json" || setup_error "failed to stage invite vectors"
cp "$repo/packages/bitcoin/BitcoinTests/PsbtVectors.lean" "$work/PsbtVectors.lean" || setup_error "failed to stage PSBT vectors"
printf '%s\n%s\n' "$lean" "$rust" > "$work/binaries" || setup_error "failed to write binary paths"

cat > "$work/compare.py" <<'PY' || setup_error "failed to write comparator script"
from decimal import Decimal
import json, os, re, subprocess, sys

work = sys.argv[1]
lean, rust = open(os.path.join(work, "binaries")).read().split("\n")[:2]
os.makedirs(os.path.join(work, "files"), exist_ok=True)


def run(binary, args):
    p = subprocess.run([binary, *args], input=b"", capture_output=True, timeout=60,
                       env={"HOME": os.environ["HOME"], "PATH": "/nonexistent"})
    return p.returncode, p.stdout, p.stderr


def parse(out):
    """The JSON value printed, or the stripped text when it is not JSON."""
    text = out.decode("utf-8", "replace")
    try:
        return ("json", json.loads(text, parse_float=Decimal))
    except ValueError:
        return ("text", text.strip())


def write(name, data):
    path = os.path.join(work, "files", name)
    with open(path, "w") as f:
        f.write(data)
    return path


rows = []


def json_equal(a, b):
    """Strict JSON value equality: bool never equals int/float."""
    if isinstance(a, bool) or isinstance(b, bool):
        return type(a) is type(b) and a == b
    if isinstance(a, dict) and isinstance(b, dict):
        return a.keys() == b.keys() and all(json_equal(a[k], b[k]) for k in a)
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(json_equal(x, y) for x, y in zip(a, b))
    return a == b


def val_equal(lv, rv):
    return lv[0] == rv[0] and json_equal(lv[1], rv[1])


def row(command, case, lean_r, rust_r, documented=None, must_differ=False):
    """documented(lean_exit, lean_value, ref_exit, ref_value) names the README difference a
    mismatch is, or returns None."""
    (lc, lo, _), (rc, ro, _) = lean_r, rust_r
    lv, rv = parse(lo), parse(ro)
    if lc < 0 or rc < 0:
        rows.append(("MISMATCH", command, case, lc, rc, "process killed by signal"))
        return lv, rv
    same_outcome = (lc == 0) == (rc == 0)
    same_value = lc != 0 or val_equal(lv, rv)
    if not must_differ and same_outcome and same_value:
        verdict, why = "EQUAL", ""
    else:
        why = documented(lc, lv, rc, rv) if documented else None
        verdict = "DOCUMENTED_DIFF" if why else "MISMATCH"
        why = why or ("exit status differs" if not same_outcome else "output differs")
    rows.append((verdict, command, case, lc, rc, why))
    return lv, rv


def both(args):
    return run(lean, args), run(rust, args)


def diff_keys(lv, rv):
    if lv[0] != "json" or rv[0] != "json" or not isinstance(lv[1], dict) or not isinstance(rv[1], dict):
        return None
    keys = set(lv[1]) | set(rv[1])
    return {k for k in keys if (k in lv[1]) != (k in rv[1]) or not json_equal(lv[1][k], rv[1][k])}


# version ----------------------------------------------------------------------------------
version_doc = ("Files and flags: version prints the port's own version, 1.8.1; the Reference at "
               "this commit prints 0.2.0")
row("version", "-", *both(["version"]),
    lambda lc, lv, rc, rv: version_doc if (
        lc == 0 and rc == 0 and diff_keys(lv, rv) == {"version"}
        and "version" in lv[1] and lv[1]["version"] == "1.8.1"
        and "version" in rv[1] and rv[1]["version"] == "0.2.0"
    ) else None,
    must_differ=True)

# convert-amount: unit amounts only (a fiat amount makes a request) ------------------------
precision = "Amounts and JSON numbers: precision below one millisatoshi is refused, as are exponent forms and inf, nan and infinity"
amounts = [("0.001", None), ("1btc", None), ("0.5BTC", None), ("100sats", None), ("1sat", None),
           ("100000msats", None), ("1msat", None), ("21000000", None), ("0.00000001", None),
           ("0.00000000001", None), ("0.1sat", None), ("0.000000000001", precision),
           ("1e-3", precision), ("inf", precision), ("nan", precision)]
for amount, doc in amounts:
    row("convert-amount", amount, *both(["convert-amount", amount]),
        (lambda lc, lv, rc, rv, d=doc: d if lc != 0 and rc == 0 else None) if doc else None)
for amount in ["0.001", "100sats", "1msat"]:
    for unit in ["btc", "sats", "msats"]:
        row("convert-amount", f"{amount} --as {unit}", *both(["convert-amount", amount, "--as", unit]))

# BOLT #11: the published examples, extracted and reformatted from
# https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/11-payment-encoding.md
# (lightning/bolts contributors, CC-BY-4.0); see packages/lightning/test-data/bolt11.json.provenance.
bolt11 = json.load(open(os.path.join(work, "bolt11.json")))
# The specification's example private key (tests only), from the same document and commit.
bolt11_key = "e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734"
features_doc = "BOLT #11: ln-encode-invoice writes the features of the JSON or refuses them (invoiceFeatures)"
destination_doc = "BOLT #11: ln-encode-invoice refuses a destination that is not the signing key's (destinationMismatch)"
# Four examples carry feature bit 99 or payment metadata, which the JSON cannot say. L762 has another signer.
refusals = {**dict.fromkeys(("L682", "L704", "L707", "L735"), ("invoiceFeatures:", features_doc)),
            "L762": ("destinationMismatch:", destination_doc)}
for v in bolt11["valid"]:
    lean_r, rust_r = both(["ln-decode-invoice", v["invoice"]])
    lv, rv = row("ln-decode-invoice", v["name"], lean_r, rust_r)
    if lean_r[0] != 0 or rust_r[0] != 0 or not (isinstance(lv[1], dict) and isinstance(rv[1], dict)):
        rows.append(("MISMATCH", "ln-decode-invoice", v["name"], "-", "-", "valid example refused"))
    else:
        # Both encoders sign the Reference's decoding of the same example with the example key.
        path = write(f"invoice-{v['name']}.json", json.dumps(rv[1]))
        lean_r, rust_r = both(["ln-encode-invoice", "-k", bolt11_key, path])
        error, doc = refusals.get(v["name"], (None, None))
        named = error and lean_r[2].decode("utf-8", "replace").startswith(error)
        row("ln-encode-invoice", v["name"], lean_r, rust_r,
            lambda lc, lv, rc, rv: doc if named and lc != 0 and rc == 0 and rv[0] == "text"
            and rv[1].startswith("ln") else None, must_differ=bool(error))
for v in bolt11["invalid"]:
    row("ln-decode-invoice", f"invalid {v['name']}", *both(["ln-decode-invoice", v["invoice"]]))

# LNURL: inputs written out here, encoded as LUD-01 describes (bech32, hrp lnurl, no length limit).
CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"


def bech32_encode(hrp, data8):
    acc, bits, data5 = 0, 0, []
    for b in data8:
        acc = (acc << 8) | b
        bits += 8
        while bits >= 5:
            bits -= 5
            data5.append((acc >> bits) & 31)
    if bits:
        data5.append((acc << (5 - bits)) & 31)
    gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]

    def polymod(values):
        chk = 1
        for v in values:
            top = chk >> 25
            chk = (chk & 0x1ffffff) << 5 ^ v
            for i in range(5):
                chk ^= gen[i] if (top >> i) & 1 else 0
        return chk
    expanded = [ord(c) >> 5 for c in hrp] + [0] + [ord(c) & 31 for c in hrp]
    pm = polymod(expanded + data5 + [0] * 6) ^ 1
    checksum = [(pm >> 5 * (5 - i)) & 31 for i in range(6)]
    return hrp + "1" + "".join(CHARSET[d] for d in data5 + checksum)


url_form = ("LNURL: user info, IPv6, other IPv4 spellings, non-ASCII hosts and xn-- hosts are "
            "refused with unsupportedUrlForm, other schemes with unsupportedScheme")
lnurls = [("https://example.com/.well-known/lnurlp/alice", None),
          ("https://example.com/lnurlp?tag=payRequest&k1=00ff", None),
          ("http://192.0.2.1/lnurlp/bob", None),
          ("https://user@example.com/lnurlp/alice", url_form),
          ("https://[2001:db8::1]/lnurlp/alice", url_form),
          ("ftp://example.com/lnurlp/alice", url_form)]
for url, doc in lnurls:
    encoded = bech32_encode("lnurl", url.encode())
    for text, case in [(encoded, url), (encoded.upper(), url + " (upper case)")]:
        row("ln-decode-lnurl", case, *both(["ln-decode-lnurl", text]),
            (lambda lc, lv, rc, rv, d=doc: d if lc != 0 and rc == 0 else None) if doc else None)
# Neither program has an encoder for LNURLs; both must refuse the command name.
row("ln-encode-lnurl", "not a command of either", *both(["ln-encode-lnurl", "https://example.com/"]))

# Fedimint invites: the Reference's own published vectors; see
# packages/fedimint-invite/test-data/README.md for provenance.
secret_doc = ("Fedimint: an API secret in a fed1 invite is written and read as Fedimint does, with its own "
              "length inside the part")
for i, v in enumerate(json.load(open(os.path.join(work, "invites.json")))):
    secret = v["decoded"]["api_secret"] is not None
    row("fm-decode-invite", f"vector {i}", *both(["fm-decode-invite", v["encoded"]]),
        lambda lc, lv, rc, rv: secret_doc if secret and lc != 0 and rc == 0 else None, must_differ=secret)
    path = write(f"invite-{i}.json", json.dumps(v["decoded"]))
    row("fm-encode-invite", f"vector {i}", *both(["fm-encode-invite", path]),
        lambda lc, lv, rc, rv: secret_doc if secret and lc == 0 and rc == 0
        and rv == ("text", v["encoded"]) and lv != rv else None, must_differ=secret)
    row("fm-encode-invite", f"vector {i} --skip-api-secret",
        *both(["fm-encode-invite", "--skip-api-secret", path]))

# PSBTs: BIP174, BIP370 and BIP371 vectors from bitcoin/bips @ 927b6de (BSD-2-Clause), read
# from packages/bitcoin/BitcoinTests/PsbtVectors.lean, which records their provenance.
src = open(os.path.join(work, "PsbtVectors.lean")).read()
sets = {}
for name, body in re.findall(r"def (bip\w+) : List \([^)]*\) := \[(.*?)\n\]", src, re.S):
    sets[name] = re.findall(r'\(\s*"((?:[^"\\]|\\.)*)",\s*"([0-9a-f]*)",\s*"([A-Za-z0-9+/=]*)"', body)
expected = {"bip174Valid": 10, "bip174SignerFailures": 4, "bip174Invalid": 20, "bip370Valid": 14,
            "bip370Invalid": 24, "bip371Valid": 6, "bip371Invalid": 11}
v2_doc = "PSBT: version 2 PSBTs (BIP370) are decoded; the Reference fails on them"
v2_fields_doc = ("PSBT: refused where the Reference accepts: non-canonical CompactSize key types and "
                 "proprietary subtypes, a global extended key whose path length differs from its "
                 "depth, and version 2 fields in a version 0 PSBT")
fee_doc = ("PSBT: fee is null unless every input has a justified value and the inputs cover the "
           "outputs; among the published valid vectors this changes the fee of \"PSBT with 0 inputs\"")
sighash_doc = "PSBT: sighash_type for each input that asks for a signature hash type; the Reference leaves it out"
# The vectors whose inputs ask for a hash type, each input for ALL, with their number of inputs.
sighash_inputs = {
    "PSBT with one P2PKH input which has a non-final scriptSig and has a sighash type specified. Outputs are empty": 1,
    "redeemScript with non-witness UTXO does not match the scriptPubKey": 2,
    "redeemScript with witness UTXO does not match the scriptPubKey": 2,
    "witnessScript with witness UTXO does not match the redeemScript": 2}


def with_sighash(value, count):
    """What the Reference decoded, with `sighash_type` ALL added to each of its `count` inputs."""
    if value[0] != "json" or len(value[1]["inputs"]) != count:
        return None
    return ("json", {**value[1], "inputs": [{**i, "sighash_type": "ALL"} for i in value[1]["inputs"]]})


for set_name, n in expected.items():
    vectors = sets.get(set_name, [])
    if len(vectors) != n:
        rows.append(("MISMATCH", "onchain-decode-psbt", f"{set_name}: read {len(vectors)} of {n} vectors", "-", "-",
                     "vector file changed"))
    for title, _hex, b64 in vectors:
        def documented(lc, lv, rc, rv, set_name=set_name, title=title):
            if set_name == "bip370Valid" and lc == 0 and rc != 0:
                return v2_doc
            if set_name == "bip370Invalid" and lc != 0 and rc == 0 and title.startswith("PSBTv0"):
                return v2_fields_doc
            if (lc == 0 and rc == 0 and title == "PSBT with 0 inputs"
                    and diff_keys(lv, rv) == {"fee"}
                    and "fee" in lv[1] and lv[1]["fee"] is None
                    and "fee" in rv[1] and type(rv[1]["fee"]) is int and rv[1]["fee"] == 0):
                return fee_doc
            if lc == 0 and rc == 0 and title in sighash_inputs:
                expected_value = with_sighash(rv, sighash_inputs[title])
                if expected_value and val_equal(lv, expected_value):
                    return sighash_doc
            return None
        row("onchain-decode-psbt", f"{set_name}: {title[:60]}", *both(["onchain-decode-psbt", b64]), documented,
            must_differ=(title == "PSBT with 0 inputs" or title in sighash_inputs))

# generate-mnemonic: exit status and word count only; nothing it prints is shown or kept.
def mnemonic(binary, args):
    p = subprocess.run([binary, "generate-mnemonic", *args], capture_output=True, timeout=60,
                       env={"HOME": os.environ["HOME"], "PATH": "/nonexistent"})
    try:
        j = json.loads(p.stdout, parse_float=Decimal)
        if (isinstance(j, dict) and set(j.keys()) == {"mnemonic", "words", "entropy_bits"}
                and isinstance(j["mnemonic"], str)
                and type(j["words"]) is int and type(j["entropy_bits"]) is int):
            shape = (len(j["mnemonic"].split()), j["words"], j["entropy_bits"])
        else:
            shape = None
    except Exception:
        shape = None
    return p.returncode, shape


for args, exp_w in [([], 24), (["-w", "12"], 12), (["-w", "15"], 15), (["-w", "18"], 18),
                    (["-w", "21"], 21), (["-w", "24"], 24), (["-w", "13"], None)]:
    (lc, ls), (rc, rs) = mnemonic(lean, args), mnemonic(rust, args)
    case = " ".join(args) or "(default)"
    lw = ls[0] if ls is not None else "invalid"
    rw = rs[0] if rs is not None else "invalid"
    if lc < 0 or rc < 0:
        ok, why = False, "process killed by signal"
    elif exp_w is None:
        ok = lc > 0 and rc > 0
        why = "" if ok else "expected refusal from both binaries"
    else:
        exp_shape = (exp_w, exp_w, exp_w * 32 // 3)
        ok = lc == 0 and rc == 0 and ls == exp_shape and rs == exp_shape
        why = "" if ok else "unexpected exit status, word count, words or entropy_bits"
    rows.append(("EQUAL" if ok else "MISMATCH", "generate-mnemonic", f"{case}: words {lw} / {rw}",
                 lc, rc, why))

# Table --------------------------------------------------------------------------------------
w_cmd = max(len(r[1]) for r in rows)
w_case = min(max(len(r[2]) for r in rows), 64)
print(f"{'verdict':<15}  {'command':<{w_cmd}}  {'case':<{w_case}}  lean  ref  note")
for verdict, command, case, lc, rc, why in rows:
    print(f"{verdict:<15}  {command:<{w_cmd}}  {case[:w_case]:<{w_case}}  {lc!s:>4}  {rc!s:>3}  {why}")
counts = {k: sum(1 for r in rows if r[0] == k) for k in ["EQUAL", "DOCUMENTED_DIFF", "MISMATCH"]}
print(f"\nrows: {len(rows)}  EQUAL: {counts['EQUAL']}  DOCUMENTED_DIFF: {counts['DOCUMENTED_DIFF']}  "
      f"MISMATCH: {counts['MISMATCH']}")
rc_final = 1 if counts["MISMATCH"] else 0
verdict_tmp = os.path.join(work, "verdict-status.tmp")
verdict_path = os.path.join(work, "verdict-status")
with open(verdict_tmp, "w") as f:
    f.write(f"{rc_final}\n")
    f.flush()
os.replace(verdict_tmp, verdict_path)
sys.exit(rc_final)
PY

echo "lean: $lean"
echo "reference: $rust"
set +e
unshare -rn sh -c 'ip link set lo up || exit 2; HOME="$1/home" exec python3 -I "$1/compare.py" "$1"' _ "$work"
status=$?
set -e
verdict=$(cat "$work/verdict-status" 2>/dev/null || true)
if [[ "$verdict" != "$status" ]] || [[ "$status" != 0 && "$status" != 1 ]]; then
    setup_error "offline runner failed before producing a verdict (status $status)"
fi
exit "$status"
