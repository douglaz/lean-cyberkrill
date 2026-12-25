#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
set -euo pipefail

runner=$(cd "$(dirname "$0")" && pwd)/run.sh
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/ckvm-runner-test.XXXXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
mkdir "$test_dir"/{bin,cache,tmp,suite}
export CYBERKRILL_VM_SUITE_DIR=$test_dir/suite
export PATH="$test_dir/bin:$PATH"
export fixture=$test_dir
touch "$test_dir/suite/guest-check.sh"
printf 'image\n' >"$test_dir/image"
sum=$(sha256sum "$test_dir/image")
printf 'alpine /bundle none sha256 %s https://example.invalid/image\n' "${sum%% *}" >"$test_dir/manifest"
runner_args=(--cache "$test_dir/cache" --tmp "$test_dir/tmp" --binary "$test_dir/image")

cat >"$test_dir/bin/cloud-localds" <<'EOF'
#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
exit 0
EOF
cp "$test_dir/bin/cloud-localds" "$test_dir/bin/genisoimage"
cat >"$test_dir/bin/qemu-img" <<'EOF'
#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
if [[ $1 == info ]]; then echo 'file format: qcow2'; fi
EOF
cat >"$test_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
while [[ $1 != -o ]]; do shift; done
cp "$fixture/image" "$2"
case $scenario in
    failed-download) exit 22 ;;
    interrupted-download)
        printf '%s\n' "$$" >"$fixture/downloading"
        exec sleep 60 ;;
esac
EOF
cat >"$test_dir/bin/qemu-system-x86_64" <<'EOF'
#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
[[ $1 != --version ]] || { echo 'QEMU fixture'; exit 0; }
run_id=${2%-alpine}
while [[ $1 != -serial ]]; do shift; done
results=${4#file:}
write_verdict() {
    checks=(guest-environment os-release no-nix binary-sha256
        offline-network version convert-amount ln-decode-invoice ln-decode-offer decode-uri ln-encode-invoice ln-encode-invoice-round-trip
        fm-encode-invite fm-decode-invite fm-decode-ecash onchain-decode-psbt generate-mnemonic
        key-file key-stdin key-conflict stdin-conflict key-read-failure
        private-file-umask-022 private-file-umask-000 private-file-refuses-existing private-file-refuses-link
        ca-probe https-native-ca https-ca-path-used ca-fallback-probe https-ca-fallback)
    for check in "${checks[@]}"; do
        printf 'CKVM %s PASS %s\n' "$run_id" "$check"
    done >"$results"
    printf 'CKVM %s VERDICT alpine PASS passed=%s failed=0\n' "$run_id" "${#checks[@]}" >>"$results"
    printf '{"event": "SHUTDOWN", "data": {"reason": "%s"}}\n' "${shutdown:-guest-shutdown}"
}
case $scenario in
    timeout)
        trap 'write_verdict; exit 0' TERM
        while :; do sleep 0.05; done ;;
    partial-verdict)
        printf 'CKVM %s VERDICT alpine PASS' "$run_id" >"$results"
        trap 'write_verdict; exit 0' TERM
        while :; do sleep 0.05; done ;;
    unterminated-verdict)
        write_verdict
        python3 -c 'import pathlib, sys; p = pathlib.Path(sys.argv[1]); p.write_bytes(p.read_bytes().rstrip(b"\r\n"))' "$results" ;;
    nonzero)
        write_verdict
        echo 'fixture QEMU diagnostic' >&2
        exit 19 ;;
    external-stop) shutdown=host-signal; write_verdict ;;
    success) write_verdict ;;
esac
EOF
chmod +x "$test_dir/bin/"*

expect_exit() {
    local expected=$1 actual=0
    shift
    bash "$runner" "${runner_args[@]}" "$@" >"$test_dir/out" 2>&1 || actual=$?
    if [[ $actual != "$expected" ]]; then
        cat "$test_dir/out" >&2
        echo "expected exit $expected, got $actual" >&2
        exit 1
    fi
}
no_leftovers() {
    [[ -z $(find "$test_dir/tmp" -mindepth 1 -print) ]]
    [[ -z $(find "$test_dir/cache" -name '*.part-*' -print) ]]
}

: >"$test_dir/suite/images.txt"
expect_exit 2
grep -Fq 'no guests selected' "$test_dir/out"
expect_exit 2 --distro alpine --distro alpine
grep -Fq 'duplicate --distro alpine' "$test_dir/out"
cp "$test_dir/manifest" "$test_dir/suite/images.txt"

export scenario=failed-download
expect_exit 2
grep -Fq 'download of the alpine image failed' "$test_dir/out"
no_leftovers

export scenario=interrupted-download
bash "$runner" "${runner_args[@]}" >"$test_dir/out" 2>&1 &
runner_pid=$!
for ((i = 0; i < 100; i++)); do
    [[ -s $test_dir/downloading ]] && break
    sleep 0.05
done
kill -TERM "$runner_pid"
status=0
wait "$runner_pid" || status=$?
[[ $status == 143 && -s $test_dir/downloading ]]
if kill -0 "$(<"$test_dir/downloading")" 2>/dev/null; then
    echo 'download process survived interrupt' >&2
    exit 1
fi
no_leftovers

for scenario in success nonzero external-stop timeout partial-verdict unterminated-verdict; do
    case $scenario in
        success) expect_exit 0 ;;
        nonzero) expect_exit 1; grep -Fq 'fixture QEMU diagnostic' "$test_dir/out" ;;
        external-stop|unterminated-verdict) expect_exit 1 ;;
        timeout|partial-verdict) expect_exit 1 --timeout 2; grep -Fq 'timed out after 2 s' "$test_dir/out" ;;
    esac
    if [[ $scenario == unterminated-verdict ]]; then
        grep -Eq '^CKVM .* VERDICT alpine PASS passed=[0-9]+ failed=0' "$test_dir/out"
    else
        grep -Eq '^CKVM .* VERDICT alpine PASS passed=[0-9]+ failed=0$' "$test_dir/out"
    fi
    no_leftovers
done
echo 'VM runner checks passed'
