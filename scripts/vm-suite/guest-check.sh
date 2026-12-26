#!/bin/sh
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# Runs inside a guest of the VM suite (scripts/vm-suite/run.sh), as root, from the guest's
# cloud-init. Checks the static `cyberkrill` binary on a distribution that has no Nix, with the
# distribution's own CA bundle and no SSL_CERT_FILE:
#
#   sh guest-check.sh PAYLOAD_DIR DISTRO CA_PATH FALLBACK_CA_PATH
#
# PAYLOAD_DIR is the mounted payload disk: `cyberkrill`, `cyberkrill.sha256`, `run-id` and this
# script. DISTRO is the `ID` /etc/os-release must name. CA_PATH is the bundle the binary's probe
# order (packages/http-rust/README.md) must pick in this guest, and FALLBACK_CA_PATH the one it
# must pick once CA_PATH is moved aside, or `none`.
#
# Every line goes to the second serial port, which only this script writes to. The host reads
# the lines that start with "CKVM <run id> ": one "PASS <check>" or "FAIL <check>" per check, then
# "VERDICT <distro> PASS|FAIL passed=N failed=M". Other lines show the commands, their exit
# status and their output, except generate-mnemonic's phrase, which is never printed.
# POSIX sh: Alpine's is BusyBox ash.
set -u
payload=$1
distro=$2
expect_ca=$3
expect_fallback=$4
exec >/dev/ttyS1 2>&1
marker="CKVM $(cat "$payload/run-id")"

passed=0
failed=0
pass() { passed=$((passed + 1)); echo "$marker PASS $1"; }
fail() { failed=$((failed + 1)); echo "$marker FAIL $1"; }
# CONDITION; result NAME: one check, passed when CONDITION, the command just run, exited 0.
result() { if [ $? = 0 ]; then pass "$1"; else fail "$1"; fi; }

work=$(mktemp -d /var/tmp/cyberkrill-vm.XXXXXX)
mkdir "$work/home"
# The binary runs from the read-only payload disk, where nothing can change it.
bin=$payload/cyberkrill
offline=1

# run NAME STDIN ARGS...: the binary with ARGS in an environment of PATH, HOME and LC_ALL only,
# stdin from the file STDIN; stdout and stderr go to $work/NAME.out and $work/NAME.err.
run() {
    name=$1 stdin=$2
    shift 2
    set -- env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$work/home" LC_ALL=C "$bin" "$@"
    [ "$offline" = 0 ] || set -- unshare -n -- "$@"
    "$@" <"$stdin" >"$work/$name.out" 2>"$work/$name.err"
    status=$?
    [ "$offline" = 0 ] || shift 3
    shift 6
    echo "\$ cyberkrill $* (umask $(umask), exit $status)"
}
show() {
    echo 'stdout:'; cat "$work/$1.out"; echo
    if [ -s "$work/$1.err" ]; then echo 'stderr:'; cat "$work/$1.err"; echo; fi
}
# sizes NAME: byte counts only, for generate-mnemonic, whose output is never printed.
sizes() { echo "stdout bytes: $(wc -c <"$work/$1.out"), stderr bytes: $(wc -c <"$work/$1.err")"; }
# json NAME EXPR: a Python expression over the parsed stdout `j` (or FILE with json_file).
json_file() {
    python3 -I -c 'import json, sys
j = json.load(open(sys.argv[1]))
sys.exit(0 if eval(sys.argv[2]) else 1)' "$1" "$2"
}
json() { json_file "$work/$1.out" "$2"; }
ok_json() { [ "$status" = 0 ] && json "$1" "$2"; }
# refused NAME MESSAGE: exit 1, empty stdout, and exactly MESSAGE on stderr.
refused() { [ "$status" = 1 ] && [ ! -s "$work/$1.out" ] && [ "$(cat "$work/$1.err")" = "$2" ]; }
# words FILE: the word count of the phrase in a generate-mnemonic JSON when its "words" field
# agrees, else 0. Prints nothing else from the file.
words() {
    python3 -I -c 'import json, sys
j = json.load(open(sys.argv[1]))
n = len(j["mnemonic"].split())
print(n if j["words"] == n else 0)' "$1" 2>/dev/null || echo 0
}

echo "guest: $distro, expected CA bundle $expect_ca, then $expect_fallback; kernel $(uname -r)"

# The environment this script inherits sets neither variable, and no command below passes one.
[ -z "${SSL_CERT_FILE+set}" ] && [ -z "${NIX_SSL_CERT_FILE+set}" ]; result guest-environment
os_id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
echo "os-release: ID=$os_id; $(sed -n 's/^PRETTY_NAME=//p' /etc/os-release)"
[ "$os_id" = "$distro" ]; result os-release
[ ! -e /nix ] && [ ! -L /nix ]; result no-nix

sum=$(sha256sum "$bin" | cut -d' ' -f1)
echo "binary sha256: $sum"
[ "$sum" = "$(cat "$payload/cyberkrill.sha256")" ]; result binary-sha256

# Inputs. The invoice, payment hash, payee public key and example private key are extracted and
# reformatted from the BOLT #11 specification's first published example ("Please consider
# supporting this project"):
# https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/11-payment-encoding.md
# (commit 191462825ae341f0a27098765c075f01ca9bc6c2, path 11-payment-encoding.md,
# lightning/bolts contributors, CC-BY-4.0, https://creativecommons.org/licenses/by/4.0/).
# The empty PSBT and the invite JSON are written out here.
# Minimal offer from bolt12/offers-test.json, extracted at the same commit and licence.
# https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/bolt12/offers-test.json
offer=lno1zcss9mk8y3wkklfvevcrszlmu23kfrxh49px20665dqwmn4p72pksese
issuer=02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619
invoice=lnbc1pvjluezsp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygspp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxmmwwd5kgetjypeh2ursdae8g6twvus8g6rfwvs8qun0dfjkxaq9qrsgq357wnc5r2ueh7ck6q93dj32dlqnls087fxdwk8qakdyafkq3yap9us6v52vjjsrvywa6rt52cm9r9zqt8r2t7mlcwspyetp5h2tztugp9lfyql
payment_hash=0001020304050607080900010203040506070809000102030405060708090102
payee=03e7156ae33b0a208d0744199163177e909e80176e55d97a2f221ede0f934dd9ad
bolt11_key=e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734
federation_id=1111111111111111111111111111111111111111111111111111111111111111
guardian_url=wss://127.0.0.1:8174/
printf 'cHNidP8BAAoAAAAAAAAAAAAAAA==\n' >"$work/empty.psbt"
printf '{"federation_id": "%s", "guardians": [{"peer_id": 0, "url": "%s"}], "api_secret": null}\n' \
    "$federation_id" "$guardian_url" >"$work/invite.json"
none=/dev/null

# Each offline command runs in a fresh network namespace with only loopback.
# shellcheck disable=SC2016 # awk fields
unshare -n -- awk -F: 'NR > 2 && $1 ~ /^[[:space:]]*lo$/ { loopback++ }
    END { exit !(NR == 3 && loopback == 1) }' /proc/net/dev
result offline-network
run version $none version
show version
ok_json version 'j == {"version": "1.3.0"}'; result version

run convert-amount $none convert-amount 0.001
show convert-amount
ok_json convert-amount 'j["sats"] == 100000 and j["msats"] == 100000000'; result convert-amount

decoded_ok="j['payment_hash'] == '$payment_hash' and j['destination'] == '$payee'"
run ln-decode-invoice $none ln-decode-invoice "$invoice"
show ln-decode-invoice
ok_json ln-decode-invoice "$decoded_ok"; result ln-decode-invoice
cp "$work/ln-decode-invoice.out" "$work/invoice.json"

run ln-decode-offer $none ln-decode-offer "$offer"
show ln-decode-offer
ok_json ln-decode-offer "j['issuer_id'] == '$issuer'"; result ln-decode-offer

run decode-uri $none decode-uri "bitcoin:?lno=$offer&amount=0.00000001"
show decode-uri
ok_json decode-uri 'j["network"] == "bitcoin" and j["amount_sats"] == 1'; result decode-uri

run ln-encode-invoice "$work/invoice.json" ln-encode-invoice -k "$bolt11_key" -
show ln-encode-invoice
signed=$(cat "$work/ln-encode-invoice.out")
[ "$status" = 0 ] && case $signed in lnbc1*) true ;; *) false ;; esac; result ln-encode-invoice
run ln-redecode-invoice $none ln-decode-invoice "$signed"
show ln-redecode-invoice
ok_json ln-redecode-invoice "$decoded_ok"; result ln-encode-invoice-round-trip

run fm-encode-invite $none fm-encode-invite "$work/invite.json"
show fm-encode-invite
invite=$(cat "$work/fm-encode-invite.out")
[ "$status" = 0 ] && case $invite in fed1*) true ;; *) false ;; esac; result fm-encode-invite

run fm-decode-invite $none fm-decode-invite "$invite"
show fm-decode-invite
ok_json fm-decode-invite \
    "j['federation_id'] == '$federation_id' and j['guardians'] == [{'peer_id': 0, 'url': '$guardian_url'}]"; result fm-decode-invite

# One v2 note of 1024 msat, made of filler bytes: a stand-in, not a note anyone issued.
python3 -I -c '
p = bytes([2, 0, 32] + [17] * 32 + [1, 81, 10] + [34] * 32 + [51] * 48)
n = int.from_bytes(p, "little")
print("fedimint" + "".join("0123456789abcdefghijklmnopqrstuv"[n >> 5 * i & 31] for i in range((8 * len(p) + 4) // 5)))' >"$work/ecash"
run fm-decode-ecash "$work/ecash" fm-decode-ecash
show fm-decode-ecash
ok_json fm-decode-ecash 'j["version"] == 2 and j["note_count"] == 1 and j["total_msat"] == 1024'; result fm-decode-ecash

run onchain-decode-psbt $none onchain-decode-psbt "$work/empty.psbt"
show onchain-decode-psbt
ok_json onchain-decode-psbt 'j["input_count"] == 0 and j["output_count"] == 0 and j["fee"] == 0'; result onchain-decode-psbt

# Never print generate-mnemonic's stdout or stderr, here or below: only exit statuses, word counts,
# byte counts and file modes.
run generate-mnemonic $none generate-mnemonic
n=$(words "$work/generate-mnemonic.out")
err_bytes=$(wc -c <"$work/generate-mnemonic.err")
rm -f "$work/generate-mnemonic.out" "$work/generate-mnemonic.err"
echo "words: $n, stderr bytes: $err_bytes"
[ "$status" = 0 ] && [ "$n" = 24 ] && [ "$err_bytes" = 0 ]; result generate-mnemonic

# The signing key from --private-key-file: a file (surrounding whitespace trimmed) and stdin each
# sign as -k does; two key sources, stdin asked for both inputs, and an unreadable file are refused.
printf '  %s\r\n' "$bolt11_key" >"$work/key"
printf '%s\n' "$bolt11_key" >"$work/key-stdin"
run key-file $none ln-encode-invoice --private-key-file "$work/key" "$work/invoice.json"
show key-file
[ "$status" = 0 ] && [ ! -s "$work/key-file.err" ] && [ "$(cat "$work/key-file.out")" = "$signed" ]; result key-file
run key-stdin "$work/key-stdin" ln-encode-invoice --private-key-file - "$work/invoice.json"
show key-stdin
[ "$status" = 0 ] && [ ! -s "$work/key-stdin.err" ] && [ "$(cat "$work/key-stdin.out")" = "$signed" ]; result key-stdin
run key-conflict $none ln-encode-invoice -k "$bolt11_key" --private-key-file "$work/key" "$work/invoice.json"
show key-conflict
refused key-conflict 'privateKeyConflict: Use either --private-key or --private-key-file'; result key-conflict
run stdin-conflict "$work/key-stdin" ln-encode-invoice --private-key-file -
show stdin-conflict
refused stdin-conflict 'stdinConflict: The invoice JSON and the signing key cannot both come from stdin'; result stdin-conflict
run key-read-failure $none ln-encode-invoice --private-key-file "$work/absent-key" "$work/invoice.json"
show key-read-failure
refused key-read-failure 'keyReadFailure: Cannot read the signing key file'; result key-read-failure

# The private-file writer: generate-mnemonic -o creates a new mode-0600 file under umask 022 and
# 000, and refuses an existing file and a dangling link without touching either.
for mask in 022 000; do
    out=$work/phrase-$mask.json
    umask $mask
    run private-file-$mask $none generate-mnemonic -o "$out"
    umask 022
    mode=$(stat -c %a "$out" 2>/dev/null || echo none)
    n=$(words "$out")
    rm -f "$out"
    echo "mode: $mode, words: $n"
    sizes private-file-$mask
    [ "$status" = 0 ] && [ "$mode" = 600 ] && [ "$n" = 24 ] &&
        [ ! -s "$work/private-file-$mask.out" ] && [ ! -s "$work/private-file-$mask.err" ]; result private-file-umask-$mask
done
printf unchanged >"$work/existing"
run private-file-existing $none generate-mnemonic -o "$work/existing"
sizes private-file-existing
refused private-file-existing 'outputPathExists: Refusing an existing output path' &&
    [ "$(cat "$work/existing")" = unchanged ]; result private-file-refuses-existing
link=$work/dangling
expected_target=$work/link-target
ln -s "$expected_target" "$link"
run private-file-link $none generate-mnemonic -o "$link"
sizes private-file-link
refused private-file-link 'outputPathExists: Refusing an existing output path' &&
    [ ! -e "$expected_target" ] && [ ! -L "$expected_target" ] && [ -L "$link" ] &&
    [ "$(readlink "$link")" = "$expected_target" ]; result private-file-refuses-link

offline=0

# The CA bundle. probe: print each path of the binary's probe order (packages/http-rust/README.md)
# and set `first` to the first that exists, as the binary does.
probe() {
    first=
    for candidate in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt \
        /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem /etc/ssl/cert.pem; do
        if [ -e "$candidate" ]; then
            echo "  exists: $candidate -> $(readlink -f "$candidate"), $(wc -c <"$candidate") bytes"
            [ -n "$first" ] || first=$candidate
        else
            echo "  absent: $candidate"
        fi
    done
    echo "first existing probe path: ${first:-none}"
}
# fetch NAME INVITE: fm-fetch-config of INVITE to $work/NAME.json. Passes when it exits 0 with
# nothing on stdout or stderr and the configuration is federation $live_id's, with guardians and
# modules (the command itself checks that the configuration hashes to the ID).
fetch() {
    rm -f "$work/$1.json"
    run "$1" $none fm-fetch-config "$2" -o "$work/$1.json"
    show "$1"
    [ "$status" = 0 ] && [ ! -s "$work/$1.out" ] && [ ! -s "$work/$1.err" ] &&
        json_file "$work/$1.json" "j['federation_id'] == '$live_id' and len(j['guardians']) > 0 and len(j['modules']) > 0"
}
# tls_refused NAME INVITE: the same fetch fails TLS and writes no configuration.
tls_refused() {
    rm -f "$work/$1.json"
    run "$1" $none fm-fetch-config "$2" -o "$work/$1.json"
    show "$1"
    [ "$status" != 0 ] && grep -Fq 'fmAllGuardiansFailed: fmTls' "$work/$1.err" && [ ! -s "$work/$1.json" ]
}
# hide PATH moves the file or link aside; blank PATH also puts an empty file in its place;
# unhide PATH undoes either. Only that path changes: a link to the same bundle stays intact.
hide() { mv "$1" "$1.cyberkrill-vm-hidden"; }
blank() {
    hide "$1" || return 1
    : >"$1" || { unhide "$1"; return 1; }
}
unhide() { rm -f "$1"; mv "$1.cyberkrill-vm-hidden" "$1"; }

# A passing negative control needs both a TLS failure with the bundle blanked
# and a successful fetch after restoring it, even when the two paths alias.
check_bundle() {
    path=$1 label=$2
    blank "$path" || return 1
    echo "an empty file replaces $path"
    control_status=0
    tls_refused "$label-blank" "$fetched" || control_status=$?
    unhide "$path" && fetch "$label-restored" "$fetched" && [ "$control_status" = 0 ]
}

probe
native=$first
echo "expected: $expect_ca"
[ "$native" = "$expect_ca" ]; result ca-probe

# Live HTTPS with that bundle: fm-fetch-config of a public federation. Bitcoin Principles, whose
# invite the Reference's tests publish, then Fedi Testnet on signet, whose invite fedimint-sdk
# documents (https://github.com/fedimint/fedimint-sdk, docs/react-native/join.md); two tries each.
fetched=
for live in \
    fed11qgqzxgthwden5te0v9cxjtnzd96xxmmfdckhqunfde3kjurvv4ejucm0d5hsqqfqkggx3jz0tvfv5n7lj0e7gs7nh47z06ry95x4963wfh8xlka7a80su3952t \
    fed11qgqrgvnhwden5te0v9k8q6rp9ekh2arfdeukuet595cr2ttpd3jhq6rzve6zuer9wchxvetyd938gcewvdhk6tcqqysptkuvknc7erjgf4em3zfh90kffqf9srujn6q53d6r056e4apze5cw27h75; do
    run live-decode $none fm-decode-invite "$live"
    live_id=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["federation_id"])' \
        "$work/live-decode.out" 2>/dev/null)
    echo "federation $live_id"
    for try in 1 2; do
        if [ -n "$live_id" ] && fetch live-fetch "$live"; then
            echo "configuration fetched on try $try"
            fetched=$live
            break 2
        fi
        sleep 10
    done
done
[ -n "$fetched" ]; result https-native-ca

# That path is the bundle in use: with an empty file in its place, and every other path as it
# was, the same fetch fails TLS.
[ -n "$fetched" ] && [ -n "$native" ] && check_bundle "$native" native
result https-ca-path-used

# Without that path the binary takes the next one that exists, the fallback expected here
# ("none": the fetch fails TLS, as no CA is compiled in). A fallback is checked like the first
# path: the fetch succeeds with it and fails with an empty file in its place.
if [ -n "$fetched" ] && [ -n "$native" ] && hide "$native"; then
    echo "$native moved aside"
    probe
    fallback=${first:-none}
    echo "expected: $expect_fallback"
    [ "$fallback" = "$expect_fallback" ]; result ca-fallback-probe
    fallback_status=0
    if [ "$fallback" = none ]; then
        tls_refused fallback-none "$fetched" || fallback_status=$?
        unhide "$native" && fetch fallback-restored "$fetched" && [ "$fallback_status" = 0 ]
    else
        { fetch fallback "$fetched" && check_bundle "$fallback" fallback; } || fallback_status=$?
        unhide "$native" && [ "$fallback_status" = 0 ]
    fi
    result https-ca-fallback
else
    fail ca-fallback-probe
    fail https-ca-fallback
fi

rm -rf "$work"
verdict=PASS
[ "$failed" = 0 ] || verdict=FAIL
echo "$marker VERDICT $distro $verdict passed=$passed failed=$failed"
