#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# Runs the static `cyberkrill` binary in an empty root directory: no /nix, /lib or /usr, only
# the binary, a test CA certificate, the input files written below and /dev/urandom, bound from
# the host because the Lean runtime opens it when it starts. The offline commands run
# first, then `fm-fetch-config` reaches a TLS endpoint on 127.0.0.1 inside a network namespace
# that has only the loopback interface, so nothing can leave the machine:
#   (a) with SSL_CERT_FILE naming the test CA inside the root,
#   (b) with SSL_CERT_FILE and NIX_SSL_CERT_FILE unset and the test CA at the first path the
#       binary probes, /etc/ssl/certs/ca-certificates.crt,
#   (c) with no CA at all, which must fail before connecting, and
#   (d) with SSL_CERT_FILE naming a CA that did not sign the endpoint, which must fail.
# The endpoint serves one federation configuration written below; it stands for no real service.
#
#   nix build .#cyberkrill-static
#   nix develop -c bash scripts/check-static-empty-root.sh result/bin/cyberkrill
#
# Needs unshare (unprivileged user namespaces), mount, chroot, ip, openssl, python3, file, readelf and
# ldd, all in `nix develop`. Prints every command, its exit status and its output, except the
# words of the generated mnemonic: only its exit status and word count. Exit 0 when every check
# passes, 1 when one fails, 2 on a usage error or when the empty root cannot be set up.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }
port=8443

# The second stage, inside `unshare -rnm`: root in a user namespace with its own mounts and a
# network that is loopback only.
if [[ ${1:-} == --inside ]]; then
    work=$2
    root=$work/root
    ip link set lo up
    mkdir "$root/dev"
    touch "$root/dev/urandom"
    mount --bind /dev/urandom "$root/dev/urandom"
    python3 -I "$work/endpoint.py" "$port" "$work/pki/server.crt" "$work/pki/server.key" \
        "$work/config.json" "$work/requests.log" "$work/ready" 2>"$work/endpoint.err" &
    endpoint=$!
    trap 'kill "$endpoint" 2>/dev/null || true' EXIT
    for _ in $(seq 100); do [[ -e $work/ready ]] && break; sleep 0.1; done
    [[ -e $work/ready ]] || { cat "$work/endpoint.err" >&2; echo "the TLS endpoint did not start" >&2; exit 2; }

    chroot_bin=$(command -v chroot)
    env_bin=$(command -v env)
    failed=0
    fail() { echo "FAIL: $*" >&2; failed=1; }
    # run NAME [VAR=VALUE...] -- ARGS...: run /cyberkrill ARGS in the root with only the listed
    # variables, saving stdout and stderr under $work/out/NAME.
    run() {
        local name=$1; shift
        local vars=()
        while [[ $1 != -- ]]; do vars+=("$1"); shift; done
        shift
        set +e
        "$env_bin" -i "${vars[@]}" "$chroot_bin" "$root" /cyberkrill "$@" \
            >"$work/out/$name.stdout" 2>"$work/out/$name.stderr" <"${stdin:-/dev/null}"
        status=$?
        set -e
        printf '\n$ %s chroot ROOT /cyberkrill %s\n' "${vars[*]:-(empty environment)}" "$*"
        echo "exit: $status"
    }
    # print FILE: its text, ending in a newline whether or not the file does.
    print() { cat "$1"; [[ ! -s $1 || -z $(tail -c 1 "$1") ]] || echo; }
    show() {
        echo 'stdout:'; print "$work/out/$1.stdout"
        if [[ -s $work/out/$1.stderr ]]; then echo 'stderr:'; print "$work/out/$1.stderr"; fi
    }
    # json NAME EXPR: evaluate a Python expression over the parsed stdout `j`; true passes.
    json() {
        python3 -I -c 'import json, sys
j = json.load(open(sys.argv[1]))
sys.exit(0 if eval(sys.argv[2]) else 1)' "$work/out/$1.stdout" "$2"
    }
    listing() { echo "root listing ($1):"; (cd "$root" && find . -mindepth 1 -printf '%M %6s %p\n' | sort -k3); }

    listing 'offline commands'
    mkdir "$work/out"

    run version -- version
    show version
    [[ $status == 0 ]] && json version 'j == {"version": "0.1.0"}' || fail version

    run convert-amount -- convert-amount 0.001
    show convert-amount
    [[ $status == 0 ]] && json convert-amount 'j["sats"] == 100000 and j["msats"] == 100000000' ||
        fail convert-amount

    run ln-decode-invoice -- ln-decode-invoice "$invoice"
    show ln-decode-invoice
    [[ $status == 0 ]] && json ln-decode-invoice "j['payment_hash'] == '$payment_hash' and j['destination'] == '$payee'" ||
        fail ln-decode-invoice

    stdin=$work/out/ln-decode-invoice.stdout run ln-encode-invoice -- ln-encode-invoice -k "$bolt11_key" -
    show ln-encode-invoice
    [[ $status == 0 && $(cat "$work/out/ln-encode-invoice.stdout") == lnbc1* ]] || fail ln-encode-invoice
    run ln-redecode-invoice -- ln-decode-invoice "$(cat "$work/out/ln-encode-invoice.stdout")"
    show ln-redecode-invoice
    [[ $status == 0 ]] && json ln-redecode-invoice "j['payment_hash'] == '$payment_hash' and j['destination'] == '$payee'" ||
        fail 'ln-encode-invoice round trip'

    run fm-encode-invite -- fm-encode-invite /input/invite.json
    show fm-encode-invite
    invite=$(cat "$work/out/fm-encode-invite.stdout")
    [[ $status == 0 && $invite == fed1* ]] || fail fm-encode-invite

    run fm-decode-invite -- fm-decode-invite "$invite"
    show fm-decode-invite
    [[ $status == 0 ]] && json fm-decode-invite "j['federation_id'] == '$federation_id' and j['guardians'] == [{'peer_id': 0, 'url': 'wss://127.0.0.1:$port/'}]" ||
        fail fm-decode-invite

    run onchain-decode-psbt -- onchain-decode-psbt /input/empty.psbt
    show onchain-decode-psbt
    [[ $status == 0 ]] && json onchain-decode-psbt 'j["input_count"] == 0 and j["output_count"] == 0 and j["fee"] == 0' ||
        fail onchain-decode-psbt

    # The mnemonic is never printed: only the exit status and the number of words.
    run generate-mnemonic -- generate-mnemonic
    words=$(python3 -I -c 'import json, sys
print(len(json.load(open(sys.argv[1]))["mnemonic"].split()))' "$work/out/generate-mnemonic.stdout" 2>/dev/null || echo 0)
    rm -f "$work/out/generate-mnemonic.stdout"
    echo "words: $words"
    if [[ -s $work/out/generate-mnemonic.stderr ]]; then echo 'stderr:'; print "$work/out/generate-mnemonic.stderr"; fi
    [[ $status == 0 && $words == 24 ]] || fail generate-mnemonic

    # fetched NAME: the configuration the endpoint serves, as the command reports it.
    fetched() {
        json "$1" "j['federation_id'] == '$federation_id' and j['federation_name'] == 'empty-root test' and j['guardians'] == [{'peer_id': 0, 'name': None, 'url': 'wss://127.0.0.1:$port/'}]"
    }
    requests() { awk 'END {print NR}' "$work/requests.log"; }

    listing '(a) SSL_CERT_FILE'
    before=$(requests)
    run fetch-a SSL_CERT_FILE=/test-ca.crt -- fm-fetch-config "$invite"
    show fetch-a
    [[ $status == 0 ]] && fetched fetch-a || fail '(a) fm-fetch-config with SSL_CERT_FILE'
    echo "endpoint requests: $(( $(requests) - before ))"
    (( $(requests) > before )) || fail '(a) reached no endpoint'

    mkdir -p "$root/etc/ssl/certs"
    mv "$root/test-ca.crt" "$root/etc/ssl/certs/ca-certificates.crt"
    listing '(b) the probed path'
    before=$(requests)
    run fetch-b -- fm-fetch-config "$invite"
    show fetch-b
    [[ $status == 0 ]] && fetched fetch-b || fail '(b) fm-fetch-config with the probed CA path'
    echo "endpoint requests: $(( $(requests) - before ))"
    (( $(requests) > before )) || fail '(b) reached no endpoint'

    rm "$root/etc/ssl/certs/ca-certificates.crt"
    listing '(c) no CA'
    before=$(requests)
    run fetch-c -- fm-fetch-config "$invite"
    show fetch-c
    [[ $status != 0 ]] || fail '(c) fm-fetch-config succeeded without a CA'
    echo "endpoint requests: $(( $(requests) - before ))"
    (( $(requests) == before )) || fail '(c) a request reached the endpoint without a CA'

    cp "$work/pki/other-ca.crt" "$root/other-ca.crt"
    listing '(d) a CA that did not sign the endpoint'
    before=$(requests)
    run fetch-d SSL_CERT_FILE=/other-ca.crt -- fm-fetch-config "$invite"
    show fetch-d
    [[ $status != 0 ]] || fail '(d) fm-fetch-config trusted an endpoint the CA did not sign'
    echo "endpoint requests: $(( $(requests) - before ))"
    (( $(requests) == before )) || fail '(d) a request reached the endpoint past a failed verification'

    if (( failed )); then echo 'empty-root checks: FAIL' >&2; exit 1; fi
    echo 'empty-root checks: PASS'
    exit 0
fi

[[ $# == 1 ]] || usage_error "check-static-empty-root.sh <static cyberkrill binary>"
binary=$1
[[ -f $binary ]] || usage_error "missing file: $binary"
for tool in unshare mount chroot ip openssl python3 file readelf ldd; do
    command -v "$tool" >/dev/null || usage_error "required tool missing: $tool (run inside nix develop)"
done
info=$(file -b -- "$binary")
[[ $info == *"statically linked"* ]] || usage_error "not a statically linked executable: $info"
if readelf -lW -- "$binary" | grep -Eq '^ +(INTERP|DYNAMIC) '; then
    usage_error "$binary has an interpreter or a dynamic section"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$work/root
mkdir -p "$root/input" "$work/pki"
cp -- "$binary" "$root/cyberkrill"
chmod 755 "$root/cyberkrill"

# A throwaway CA, an endpoint certificate for IP:127.0.0.1 signed by it, and a second CA that
# signed nothing here. The keys stay outside the root and go with the work directory.
(
    cd "$work/pki"
    for ca in ca other-ca; do
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
            -keyout "$ca.key" -out "$ca.crt" -subj "/CN=empty-root $ca" \
            -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign 2>/dev/null
    done
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout server.key \
        -out server.csr -subj /CN=127.0.0.1 2>/dev/null
    printf 'subjectAltName=IP:127.0.0.1\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n' >server.ext
    openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 1 \
        -extfile server.ext -out server.crt 2>/dev/null
) || usage_error "openssl could not make the test certificates"
cp "$work/pki/ca.crt" "$root/test-ca.crt"

# Inputs. The invoice and its signing key are the BOLT #11 specification's first example and
# published example private key; the empty PSBT and the invite fields are written out here.
export invoice=lnbc1pvjluezsp5zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zyg3zygspp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxmmwwd5kgetjypeh2ursdae8g6twvus8g6rfwvs8qun0dfjkxaq9qrsgq357wnc5r2ueh7ck6q93dj32dlqnls087fxdwk8qakdyafkq3yap9us6v52vjjsrvywa6rt52cm9r9zqt8r2t7mlcwspyetp5h2tztugp9lfyql
export payment_hash=0001020304050607080900010203040506070809000102030405060708090102
export payee=03e7156ae33b0a208d0744199163177e909e80176e55d97a2f221ede0f934dd9ad
export bolt11_key=e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734
export federation_id=1111111111111111111111111111111111111111111111111111111111111111
printf '{"federation_id": "%s", "guardians": [{"peer_id": 0, "url": "wss://127.0.0.1:%s/"}], "api_secret": null}\n' \
    "$federation_id" "$port" >"$root/input/invite.json"
printf 'cHNidP8BAAoAAAAAAAAAAAAAAA==\n' >"$root/input/empty.psbt"

# The endpoint's one configuration, in the layout fedimintd's /config gives it.
printf '{"global": {"api_endpoints": {"0": "wss://127.0.0.1:%s/"}, "meta": {"federation_name": "empty-root test"}, "consensus_version": {"major": 2, "minor": 0}}, "modules": {}}\n' \
    "$port" >"$work/config.json"
cat >"$work/endpoint.py" <<'PY'
import http.server, ssl, sys
port, cert, key, config, log, ready = sys.argv[1:]
body = open(config, "rb").read()

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self):
        with open(log, "a") as f:
            f.write(f"{self.command} {self.path}\n")
        length = int(self.headers.get("Content-Length") or 0)
        if length:
            self.rfile.read(length)
        found = self.command == "GET" and self.path == "/config"
        data = body if found else b"{}"
        self.send_response(200 if found else 404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = reply

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", int(port)), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(cert, key)
server.socket = context.wrap_socket(server.socket, server_side=True)
open(log, "w").close()
open(ready, "w").close()
server.serve_forever()
PY

echo "binary: $binary"
echo "file: $info"
set +e
ldd_out=$(ldd -- "$binary" 2>&1)
ldd_status=$?
set -e
echo "ldd (exit $ldd_status): $ldd_out"
echo "sha256: $(sha256sum -- "$binary" | awk '{print $1}')"

set +e
unshare -rnm bash "$0" --inside "$work"
status=$?
set -e
[[ $status == 0 ]] || echo "the empty-root run exited $status" >&2
exit "$status"
