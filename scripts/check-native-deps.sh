#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# What native code an executable carries. ECDSA signing, HTTP and TLS are Rust (rust/: k256;
# ureq, rustls, ring), linked as one Rust static library; no C secp256k1, HTTP or TLS library may
# be linked, statically or dynamically.
#
#   check-native-deps.sh <executable>           a dynamically linked build (nix build, lake build)
#   check-native-deps.sh --static <executable>  the static musl release (nix build .#cyberkrill-static)
#
# `--package secp256k1` or `--package http-rust` (after --static, if both) checks a test executable
# of that package alone, which links only its own Rust static library.
#
# Both modes check that:
#   (n1) The executable defines `rust_eh_personality` exactly once. The musl link trace checks
#        which archives contributed members. All defined symbols with binding prefixes
#        must match the selected package's expected entry points exactly, each defined once
#        as text. Dynamic exports with these prefixes may only name those entry points.
#   (n2) no symbol of libsecp256k1, libcurl, OpenSSL or a former libcurl dependency is defined or
#        imported in the symbol table or (dynamic mode) the dynamic one: libsecp256k1 (secp256k1_, and the
#        rustsecp256k1_ prefix of its copy in the Rust secp256k1-sys crate), libcurl (curl_,
#        Curl_), OpenSSL (SSL_, OPENSSL_, EVP_, CRYPTO_, BIO_, X509_), libidn2 (idn2_),
#        libunistring (unistring_, u8_normalize, u16_normalize, u32_normalize), libnghttp2
#        (nghttp2_), libnghttp3 (nghttp3_), libngtcp2 (ngtcp2_), libssh2 (libssh2_), libpsl
#        (psl_), libzstd (ZSTD_), libbrotli (Brotli) and zlib (zlibVersion, inflate,
#        inflateInit*, deflate, deflateInit*, crc32);
#   (n3) no libcurl or OpenSSL version string is present.
# The dynamic mode also checks that:
#   (d1) ldd resolves every library, and the closure holds none of libsecp256k1, libcurl, libssl,
#        libcrypto, libidn2, libunistring, libnghttp2, libnghttp3, libngtcp2, libssh2, libpsl,
#        libzstd, libbrotli* or libz.
# The static mode also checks that:
#   (s1) `file` reports a statically linked executable, with no INTERP and no DYNAMIC header,
#        and ldd refuses it.
# Each check prints what it saw. Exit 0 when all pass, 1 when one fails, 2 on a usage error.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }
usage="check-native-deps.sh [--static] [--package secp256k1|http-rust] <executable>"
static=0
package=app
if [[ ${1:-} == --static ]]; then static=1; shift; fi
if [[ ${1:-} == --package ]]; then
    [[ ${2:-} == secp256k1 || ${2:-} == http-rust ]] || usage_error "$usage"
    package=$2
    shift 2
fi
[[ $# == 1 ]] || usage_error "$usage"
exe=$1
[[ -f $exe ]] || usage_error "missing file: $exe"
for tool in file readelf ldd nm grep awk sort comm; do
    command -v "$tool" >/dev/null || usage_error "required tool missing: $tool"
done
readelf -h "$exe" >/dev/null 2>&1 || usage_error "not an ELF file: $exe"
failed=0
fail() { printf '%s\n' "$*" >&2; failed=1; }
printf 'native dependency audit (%s, %s): %s\n' "$([[ $static == 1 ]] && echo static || echo dynamic)" "$package" "$exe"

symbols=$(nm --defined-only -- "$exe" 2>&1) || usage_error "nm failed for $exe: $symbols"
secp_entries=(lck_rs_secp_sign lck_secp_sign)
http_entries=(lck_rs_http_perform lck_rs_http_response_free lck_rs_http_version
    lck_rs_private_file_write lck_rs_ordinary_file_write lck_http_request lck_http_version
    lck_write_private_file lck_write_ordinary_file lck_rs_cache_file_write lck_write_cache_file)
case $package in
    app) entries=("${secp_entries[@]}" "${http_entries[@]}") ;;
    secp256k1) entries=("${secp_entries[@]}") ;;
    http-rust) entries=("${http_entries[@]}") ;;
esac
symbol_type_and_name() {
    awk '
        /^[0-9a-fA-F]+ [A-Za-z?] / {
            line = $0
            sub(/^[0-9a-fA-F]+ /, "", line)
            print substr(line, 1, 1) " " substr(line, 3)
            next
        }
        /^[[:space:]]+[A-Za-z?] / {
            line = $0
            sub(/^[[:space:]]+/, "", line)
            print substr(line, 1, 1) " " substr(line, 3)
        }
    '
}
binding_prefix='^(lck_rs_secp_|lck_secp_|lck_rs_http_|lck_http_|lck_rs_(private|ordinary|cache)_file_|lck_write_(private|ordinary|cache)_file)'
binding_names() {
    symbol_type_and_name | awk -v re="$binding_prefix" -v text_only="${1:-0}" '
        {
            type = substr($0, 1, 1)
            name = substr($0, 3)
            if ((!text_only || type ~ /^[Tt]$/) && name ~ re) print name
        }
    ' | sort
}
expected=$(printf '%s\n' "${entries[@]}" | sort)
actual=$(binding_names 0 <<<"$symbols")
text_entries=$(binding_names 1 <<<"$symbols")
if [[ $actual != "$expected" ]]; then
    fail "(n1) binding definitions differ from the expected list for $package"
    printf 'expected:\n%s\nactual:\n%s\n' "$expected" "$actual" >&2
elif [[ $text_entries != "$expected" ]]; then
    fail "(n1) expected one executable definition of each binding entry point for $package"
    printf 'expected:\n%s\nexecutable definitions:\n%s\n' "$expected" "$text_entries" >&2
else
    printf 'binding definitions:\n%s\n' "$actual"
fi
personality=$(symbol_type_and_name <<<"$symbols" | awk 'substr($0, 1, 1) ~ /^[Tt]$/ && substr($0, 3) == "rust_eh_personality" {n++} END {print n+0}')
printf 'definitions of rust_eh_personality: %s\n' "$personality"
[[ $personality == 1 ]] || fail "(n1) expected exactly one executable definition of rust_eh_personality"

denied_symbols='^(secp256k1_|rustsecp256k1_|curl_|Curl_|SSL_|OPENSSL_|EVP_|CRYPTO_|BIO_|X509_|idn2_|unistring_|u8_normalize|u16_normalize|u32_normalize|nghttp2_|nghttp3_|ngtcp2_|libssh2_|psl_|ZSTD_|Brotli|zlibVersion|(inflate|deflate|crc32)($|@)|inflateInit|deflateInit)'
denied_names() {
    awk -v re="$denied_symbols" '
        /^[0-9a-fA-F]+ [A-Za-z?] / {
            line = $0
            sub(/^[0-9a-fA-F]+ [A-Za-z?] /, "", line)
            if (line ~ re) print $0
            next
        }
        /^[[:space:]]+[A-Za-z?] / {
            line = $0
            sub(/^[[:space:]]+[A-Za-z?] /, "", line)
            if (line ~ re) print $0
        }
    '
}
forbidden=$(denied_names <<<"$symbols")
imports=$(nm -u -- "$exe" 2>&1) || usage_error "nm -u failed for $exe: $imports"
forbidden_imports=$(denied_names <<<"$imports")
if [[ $static == 0 ]]; then
    dynamic=$(nm -D --defined-only -- "$exe" 2>&1) || usage_error "nm -D failed for $exe: $dynamic"
    unexpected_exports=$(comm -23 <(binding_names <<<"$dynamic") <(printf '%s\n' "$expected"))
    if [[ -n $unexpected_exports ]]; then
        fail "(n1) unexpected dynamic binding definitions for $package:"
        printf '%s\n' "$unexpected_exports" >&2
    fi
    forbidden+=$'\n'$(denied_names <<<"$dynamic")
    dynamic_imports=$(nm -D -u -- "$exe" 2>&1) || usage_error "nm -D -u failed for $exe: $dynamic_imports"
    forbidden_imports+=$'\n'$(denied_names <<<"$dynamic_imports")
fi
count=$(awk 'NF {n++} END {print n+0}' <<<"$forbidden")
printf 'defined libsecp256k1, libcurl, OpenSSL or former libcurl dependency symbols: %s\n' "$count"
if [[ $count != 0 ]]; then
    fail "(n2) libsecp256k1, libcurl, OpenSSL or former libcurl dependency symbols are defined:"
    awk 'NR <= 8' <<<"$forbidden" >&2
fi
count=$(awk 'NF {n++} END {print n+0}' <<<"$forbidden_imports")
printf 'undefined libsecp256k1, libcurl, OpenSSL or former libcurl dependency symbols: %s\n' "$count"
if [[ $count != 0 ]]; then
    fail "(n2) libsecp256k1, libcurl, OpenSSL or former libcurl dependency symbols are imported:"
    awk 'NF && ++n <= 8' <<<"$forbidden_imports" >&2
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
    denied=$(awk '{sub(".*/", "", $1); print $1}' <<<"$closure" | grep -E '^lib(secp256k1|curl|ssl|crypto|idn2|unistring|nghttp2|nghttp3|ngtcp2[a-z_]*|ssh2|psl|zstd|brotli[a-z]*|z)\.so' || true)
    if [[ -n $denied ]]; then
        fail "(d1) the closure holds C secp256k1, HTTP or TLS libraries: $(tr '\n' ' ' <<<"$denied")"
    else
        echo 'C secp256k1, HTTP or TLS libraries in the closure: none'
    fi
fi

if (( failed )); then exit 1; fi
echo 'native dependency checks: PASS'
