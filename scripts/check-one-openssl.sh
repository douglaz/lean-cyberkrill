#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }

# A statically linked executable carries its OpenSSL inside: there is no closure for ldd to show,
# so the checks read the file itself. Each prints what it saw; any failure exits 1.
static_mode() {
    local exe=$1 expected=$2
    [[ -f $exe ]] || usage_error "missing file: $exe"
    [[ -z $expected || $expected =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
        usage_error "not an OpenSSL version: $expected"
    local tool
    for tool in file readelf ldd nm grep awk sort; do
        command -v "$tool" >/dev/null || usage_error "required tool missing: $tool"
    done
    readelf -h "$exe" >/dev/null 2>&1 || usage_error "not an ELF file: $exe"
    local failed=0 out headers rc symbols matches count entry found versions
    printf 'static OpenSSL audit: %s\n' "$exe"

    out=$(file -b -- "$exe") || usage_error "file failed for $exe"
    printf 'file: %s\n' "$out"
    if [[ $out != *"statically linked"* ]]; then
        echo '(s1) file does not report a statically linked executable' >&2
        failed=1
    fi

    headers=$(readelf -lW -- "$exe") || usage_error "readelf -lW failed for $exe"
    if grep -Eq '^ +(INTERP|DYNAMIC) ' <<<"$headers"; then
        echo '(s2) program headers include INTERP or DYNAMIC:' >&2
        grep -E '^ +(INTERP|DYNAMIC) ' <<<"$headers" >&2
        failed=1
    else
        echo 'program headers: no INTERP, no DYNAMIC'
    fi

    set +e
    out=$(ldd -- "$exe" 2>&1)
    rc=$?
    set -e
    printf 'ldd (exit %s): %s\n' "$rc" "$out"
    if [[ $rc == 0 || $out != *"not a dynamic executable"* ]]; then
        echo '(s3) ldd does not refuse the executable as "not a dynamic executable"' >&2
        failed=1
    fi

    # The symbol table: OpenSSL is compiled in, and each entry point is defined exactly once.
    symbols=$(nm --defined-only -- "$exe" 2>&1) || usage_error "nm failed for $exe: $symbols"
    matches=$(awk '/ [TtDdRrBb] (SSL_|OPENSSL_|EVP_|CRYPTO_)/ {print}' <<<"$symbols")
    count=$(awk 'NF {n++} END {print n+0}' <<<"$matches")
    printf 'defined OpenSSL symbols: %s\n' "$count"
    if [[ $count == 0 ]]; then
        echo '(s4) no OpenSSL symbols are defined in the executable' >&2
        failed=1
    fi
    for entry in OpenSSL_version SSL_CTX_new SSL_new EVP_DigestInit_ex CRYPTO_malloc; do
        found=$(awk -v name="$entry" '$NF == name && $(NF-1) ~ /^[Tt]$/ {n++} END {print n+0}' <<<"$symbols")
        printf 'definitions of %s: %s\n' "$entry" "$found"
        if [[ $found != 1 ]]; then
            printf '(s4) %s is defined %s times, not once\n' "$entry" "$found" >&2
            failed=1
        fi
    done

    if found=$(grep -aoE 'OpenSSL [0-9]+\.[0-9]+\.[0-9]+' -- "$exe"); then
        versions=$(sort -u <<<"$found")
    else
        rc=$?
        [[ $rc == 1 ]] || usage_error "version scan failed for $exe (exit $rc)"
        versions=
    fi
    printf 'version strings:\n%s\n' "${versions:-(none)}"
    count=$(awk 'NF {n++} END {print n+0}' <<<"$versions")
    if [[ $count != 1 ]]; then
        printf '(s5) expected one OpenSSL version string, found %s\n' "$count" >&2
        failed=1
    elif [[ -n $expected && $versions != "OpenSSL $expected" ]]; then
        printf '(s5) the version string is not OpenSSL %s\n' "$expected" >&2
        failed=1
    fi

    if (( failed )); then exit 1; fi
    echo 'static one-OpenSSL checks (s1)-(s5): PASS'
    exit 0
}
usage="check-one-openssl.sh <executable> | check-one-openssl.sh --static <executable> [<openssl-version>]"
if [[ ${1:-} == --static ]]; then
    [[ $# == 2 || $# == 3 ]] || usage_error "$usage"
    static_mode "$2" "${3:-}"
fi
[[ $# == 1 ]] || usage_error "$usage"
exe=$1
[[ -f $exe ]] || usage_error "missing file: $exe"
for tool in readelf ldd nm grep awk sort realpath; do
    command -v "$tool" >/dev/null || usage_error "required tool missing: $tool"
done
readelf -h "$exe" >/dev/null 2>&1 || usage_error "not an ELF file: $exe"
if ! closure=$(ldd "$exe" 2>&1); then
    usage_error "ldd failed for $exe: $closure"
fi
[[ $closure != *"not found"* ]] || usage_error "unresolved dependency for $exe: $closure"
printf 'OpenSSL audit: %s\n%s\n' "$exe" "$closure"

# ldd includes the transitive closure. Include the ELF interpreter too.
paths=()
while IFS= read -r path; do
    [[ -z $path ]] || paths+=("$(realpath -e -- "$path")")
done < <(awk '$2 == "=>" && $3 ~ /^\// {print $3}
             $1 ~ /^\// {print $1}' <<<"$closure")
ssl=() crypto=()
while IFS= read -r path; do
    [[ -n $path ]] || continue
    case ${path##*/} in
        libssl.so*) ssl+=("$path");;
        libcrypto.so*) crypto+=("$path");;
    esac
done < <(printf '%s\n' "${paths[@]}" | sort -u)

failed=0
# This dynamic-build gate requires one of each, including rejecting no provider.
if [[ ${#ssl[@]} != 1 || ${#crypto[@]} != 1 ]]; then
    printf '(a) expected one libssl and one libcrypto, found %s and %s: %s\n' \
        "${#ssl[@]}" "${#crypto[@]}" "${ssl[*]} ${crypto[*]}" >&2
    failed=1
fi
for mode in static dynamic; do
    args=(--defined-only)
    [[ $mode == static ]] || args+=(-D)
    if ! symbols=$(nm "${args[@]}" -- "$exe" 2>&1); then
        usage_error "nm ($mode) failed for $exe: $symbols"
    fi
    matches=$(awk '/ [TtDdRrBb] (SSL_|OPENSSL_|EVP_|CRYPTO_)/ {print}' <<<"$symbols")
    count=$(awk 'NF {n++} END {print n+0}' <<<"$matches")
    printf 'defined OpenSSL symbols (%s): %s\n' "$mode" "$count"
    if [[ $count != 0 && ${#ssl[@]} != 0 ]]; then
        printf '(b) %s defines OpenSSL symbols (%s) alongside %s\n' \
            "$exe" "$mode" "${ssl[*]}" >&2
        awk 'NR <= 8 {print}' <<<"$matches" >&2
        failed=1
    fi
done

versions=()
for path in "$exe" "${paths[@]}"; do
    if found=$(grep -aoE 'OpenSSL [0-9]+\.[0-9]+\.[0-9]+' -- "$path"); then
        unique=$(sort -u <<<"$found")
        printf 'version strings in %s:\n%s\n' "$path" "$unique"
        versions+=("$unique")
    else
        rc=$?
        [[ $rc == 1 ]] || usage_error "version scan failed for $path (exit $rc)"
    fi
done
distinct=$(printf '%s\n' "${versions[@]}" | sort -u)
count=$(awk 'NF {n++} END {print n+0}' <<<"$distinct")
if (( count > 1 )); then
    printf '(c) conflicting OpenSSL versions across %s and its closure:\n%s\n' \
        "$exe" "$distinct" >&2
    failed=1
fi
if (( failed )); then exit 1; fi
echo 'one-OpenSSL checks (a), (b), (c): PASS'
