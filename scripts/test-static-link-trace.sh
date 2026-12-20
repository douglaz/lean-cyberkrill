#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
set -euo pipefail

check=$(dirname "$0")/check-static-link-trace.sh
openssl_dir=toolchain/lib
trace=$(mktemp)
trap 'rm -- "$trace"' EXIT

printf '%s\n' '(liblck_native.a)native.o' 'build/libcurl.adapter.o' "$openssl_dir/libssl.a" "$openssl_dir/libcrypto.a" > "$trace"
for index in {1..11}; do
    printf 'libtest%s.a(member.o)\n' "$index" >> "$trace"
done
bash "$check" "$trace" "$openssl_dir"

printf '%s\n' 'legacy/libsecp256k1.a' >> "$trace"
status=0
result=$(bash "$check" "$trace" "$openssl_dir" 2>&1) || status=$?
printf '%s\n' "$result"
[[ $status == 1 && $result == *'forbidden archive in raw static link trace: legacy/libsecp256k1.a'* ]]
echo "bare legacy archive probe: PASS"
