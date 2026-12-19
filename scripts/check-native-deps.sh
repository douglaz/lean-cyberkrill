#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# What native code an executable carries. HTTP and TLS are Rust (packages/http-rust/rust: ureq,
# rustls, ring); no C HTTP or TLS library may be linked, statically or dynamically.
#
#   check-native-deps.sh <executable>           a dynamically linked build (nix build, lake build)
#   check-native-deps.sh --static <executable>  the static musl release (nix build .#cyberkrill-static)
#
# Both modes check that:
#   (n1) the Rust entry points and their Lean shim are defined exactly once;
#   (n2) no symbol of libcurl, OpenSSL or a former libcurl dependency is defined, in the symbol
#        table or (dynamic mode) the dynamic one: libcurl (curl_, Curl_), OpenSSL (SSL_,
#        OPENSSL_, EVP_, CRYPTO_), libidn2 (idn2_), libunistring (unistring_, u8_normalize,
#        u32_normalize), libnghttp2 (nghttp2_), libnghttp3 (nghttp3_), libngtcp2 (ngtcp2_),
#        libssh2 (libssh2_), libpsl (psl_), libzstd (ZSTD_), libbrotli (Brotli) and zlib
#        (zlibVersion, inflateInit2_, deflateInit2_);
#   (n3) no libcurl or OpenSSL version string is present.
# The dynamic mode also checks that:
#   (d1) ldd resolves every library, and the closure holds none of libcurl, libssl, libcrypto,
#        libidn2, libunistring, libnghttp2, libnghttp3, libngtcp2, libssh2, libpsl, libzstd,
#        libbrotli* or libz.
# The static mode also checks that:
#   (s1) `file` reports a statically linked executable, with no INTERP and no DYNAMIC header,
#        and ldd refuses it.
# Each check prints what it saw. Exit 0 when all pass, 1 when one fails, 2 on a usage error.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }
usage="check-native-deps.sh [--static] <executable>"
static=0
if [[ ${1:-} == --static ]]; then static=1; shift; fi
[[ $# == 1 ]] || usage_error "$usage"
exe=$1
[[ -f $exe ]] || usage_error "missing file: $exe"
for tool in file readelf ldd nm grep awk sort; do
    command -v "$tool" >/dev/null || usage_error "required tool missing: $tool"
done
readelf -h "$exe" >/dev/null 2>&1 || usage_error "not an ELF file: $exe"
failed=0
fail() { printf '%s\n' "$*" >&2; failed=1; }
printf 'native dependency audit (%s): %s\n' "$([[ $static == 1 ]] && echo static || echo dynamic)" "$exe"

symbols=$(nm --defined-only -- "$exe" 2>&1) || usage_error "nm failed for $exe: $symbols"
for entry in lck_rs_http_perform lck_rs_http_response_free lck_rs_http_version \
        lck_rs_private_file_write lck_http_request lck_http_version lck_write_private_file; do
    found=$(awk -v name="$entry" '$NF == name && $(NF-1) ~ /^[Tt]$/ {n++} END {print n+0}' <<<"$symbols")
    printf 'definitions of %s: %s\n' "$entry" "$found"
    [[ $found == 1 ]] || fail "(n1) $entry is defined $found times, not once"
done

denied_symbols='^(curl_|Curl_|SSL_|OPENSSL_|EVP_|CRYPTO_|idn2_|unistring_|u8_normalize|u16_normalize|u32_normalize|nghttp2_|nghttp3_|ngtcp2_|libssh2_|psl_|ZSTD_|Brotli|zlibVersion|inflateInit2_|deflateInit2_)'
forbidden=$(awk -v re="$denied_symbols" '$(NF-1) ~ /^[TtDdRrBbVvWw]$/ && $NF ~ re {print}' <<<"$symbols")
if [[ $static == 0 ]]; then
    dynamic=$(nm -D --defined-only -- "$exe" 2>&1) || usage_error "nm -D failed for $exe: $dynamic"
    forbidden+=$'\n'$(awk -v re="$denied_symbols" '$(NF-1) ~ /^[TtDdRrBbVvWw]$/ && $NF ~ re {print}' <<<"$dynamic")
fi
count=$(awk 'NF {n++} END {print n+0}' <<<"$forbidden")
printf 'defined libcurl, OpenSSL or former libcurl dependency symbols: %s\n' "$count"
if [[ $count != 0 ]]; then
    fail "(n2) libcurl, OpenSSL or former libcurl dependency symbols are defined:"
    awk 'NR <= 8' <<<"$forbidden" >&2
fi

if found=$(grep -aoE '(OpenSSL [0-9]+\.[0-9]+\.[0-9]+|libcurl/[0-9]+\.[0-9]+)' -- "$exe"); then
    fail "(n3) version strings of libcurl or OpenSSL: $(sort -u <<<"$found" | tr '\n' ' ')"
else
    rc=$?
    [[ $rc == 1 ]] || usage_error "version scan failed for $exe (exit $rc)"
    echo 'libcurl or OpenSSL version strings: none'
fi

if [[ $static == 1 ]]; then
    out=$(file -b -- "$exe") || usage_error "file failed for $exe"
    printf 'file: %s\n' "$out"
    [[ $out == *"statically linked"* ]] || fail '(s1) file does not report a statically linked executable'
    headers=$(readelf -lW -- "$exe") || usage_error "readelf -lW failed for $exe"
    if grep -Eq '^ +(INTERP|DYNAMIC) ' <<<"$headers"; then
        fail '(s1) program headers include INTERP or DYNAMIC'
    else
        echo 'program headers: no INTERP, no DYNAMIC'
    fi
    set +e
    out=$(ldd -- "$exe" 2>&1)
    rc=$?
    set -e
    printf 'ldd (exit %s): %s\n' "$rc" "$out"
    [[ $rc != 0 && $out == *"not a dynamic executable"* ]] ||
        fail '(s1) ldd does not refuse the executable as "not a dynamic executable"'
else
    closure=$(ldd -- "$exe" 2>&1) || usage_error "ldd failed for $exe: $closure"
    [[ $closure != *"not found"* ]] || usage_error "unresolved dependency for $exe: $closure"
    printf 'NEEDED: %s\n' "$(readelf -dW -- "$exe" | awk '/\(NEEDED\)/ {print $NF}' | tr -d '[]' | tr '\n' ' ')"
    printf 'ldd closure:\n%s\n' "$closure"
    denied=$(awk '{sub(".*/", "", $1); print $1}' <<<"$closure" | grep -E '^lib(curl|ssl|crypto|idn2|unistring|nghttp2|nghttp3|ngtcp2[a-z_]*|ssh2|psl|zstd|brotli[a-z]*|z)\.so' || true)
    if [[ -n $denied ]]; then
        fail "(d1) the closure holds C HTTP or TLS libraries: $(tr '\n' ' ' <<<"$denied")"
    else
        echo 'C HTTP or TLS libraries in the closure: none'
    fi
fi

if (( failed )); then exit 1; fi
echo 'native dependency checks: PASS'
