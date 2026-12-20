#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
wrapper="$repo/cyberkrill.sh"
bash -n "$wrapper"
printf 'PASS: wrapper syntax\n'
source "$wrapper"

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd -- "$tmp"

pass() {
    printf 'PASS: %s\n' "$1"
}

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

reject() {
    local label=$1
    shift
    if "$@" > "$tmp/rejected.out" 2> "$tmp/rejected.err"; then
        fail "$label"
    fi
    pass "$label"
}

equal() {
    local label=$1 expected=$2 actual=$3
    if [[ $actual != "$expected" ]]; then
        printf 'Expected %q, got %q\n' "$expected" "$actual" >&2
        fail "$label"
    fi
    pass "$label"
}

platform=x86_64-linux-static
equal 'Linux x86_64' "$platform" "$(detect_platform Linux x86_64)"
reject 'Darwin x86_64' detect_platform Darwin x86_64
reject 'Linux aarch64' detect_platform Linux aarch64
reject 'unknown OS and arch' detect_platform Unknown unknown

for tag in v1.0.0-rc1 v1.0.0 v1.2.3-beta.1; do
    validate_tag "$tag" || fail "valid tag $tag"
    pass "valid tag $tag"
done
for tag in '' ../v1 v1/v2 v1..v2 .v1 -v1 'v1?x=1' 'v1 foo' $'v1\tfoo'; do
    printf -v label 'invalid tag %q' "$tag"
    reject "$label" validate_tag "$tag"
done

mkdir -- "$tmp/python-path" "$tmp/jq-path"
ln -s -- "$(command -v python3)" "$tmp/python-path/python3"
ln -s -- "$(command -v jq)" "$tmp/jq-path/jq"
published=2026-12-20T00:00:00Z
tag=v1.0.0-rc1
draft='{"tag_name":"v2.0.0","draft":true,"published_at":null}'
prerelease='{"tag_name":"v1.0.0-rc1","draft":false,"prerelease":true,"published_at":"2026-12-20T00:00:00Z"}'
older='{"tag_name":"v0.9.0","draft":false,"published_at":"2026-12-19T00:00:00Z"}'
for parser in jq python; do
    result=$(PATH="$tmp/$parser-path" parse_latest_release <<< "[$draft,$prerelease,$older]")
    equal "$parser skips a draft and selects the first published prerelease" "$tag"$'\t'"$published" "$result"
    for input in '{"message":"API rate limit exceeded"}' '[]' "[$draft]"; do
        PATH="$tmp/$parser-path" reject "$parser rejects $input" parse_latest_release <<< "$input"
    done
    for invalid in 'v1/v2' 'v1..v2' 'v1\u0000'; do
        PATH="$tmp/$parser-path" reject "$parser rejects tag $invalid" parse_latest_release \
            <<< "[{\"tag_name\":\"$invalid\",\"draft\":false,\"published_at\":\"$published\"}]"
    done
done

name="cyberkrill-$tag-$platform"
mkdir -p -- "$name/licenses"
printf '#!%s\nprintf "%%s\\n" "$#" "$@"\n' "$(command -v bash)" > "$name/cyberkrill"
printf 'MIT\n' > "$name/LICENSE-MIT"
printf 'Release notice\n' > "$name/RELEASE-NOTICES.txt"
printf 'LGPL\n' > "$name/licenses/LGPL-3.0.txt"
archive="$tmp/$name.tar.gz"
tar -czf "$archive" "$name"
sha256sum "${archive##*/}" > SHA256SUMS
verify_archive_sha256 "$archive" SHA256SUMS
pass 'matching archive SHA-256'
read -r digest _ < SHA256SUMS
printf '%s *%s\n' "${digest^^}" "${archive##*/}" > binary-sums
verify_archive_sha256 "$archive" binary-sums
pass 'uppercase checksum and binary separator'
cp -- "$archive" original.tar.gz
# Replace the initial gzip magic byte and keep the length unchanged.
printf '\0' | dd of="$archive" bs=1 count=1 conv=notrunc status=none
reject 'single-byte archive tampering' verify_archive_sha256 "$archive" SHA256SUMS
mv -- original.tar.gz "$archive"
printf '%s  other.tar.gz\n' "$digest" > missing-sums
reject 'target checksum absent' verify_archive_sha256 "$archive" missing-sums
printf '1234  %s\n' "${archive##*/}" > malformed-sums
reject 'short hash' verify_archive_sha256 "$archive" malformed-sums
printf '%s %s\n' "$digest" "${archive##*/}" > malformed-separator
reject 'single-space checksum separator' verify_archive_sha256 "$archive" malformed-separator
cp -- SHA256SUMS conflicting-sums
printf '%064d  %s\n' 0 "${archive##*/}" >> conflicting-sums
reject 'conflicting duplicate checksums' verify_archive_sha256 "$archive" conflicting-sums

install_dir="$tmp/bin with spaces"
mkdir -- good
install_from_verified_archive "$archive" "$tmp/good" "$install_dir" "$tag" "$published" "$platform"
binary="$install_dir/cyberkrill"
notices="$install_dir/.cyberkrill-notices"
equal 'installed binary permissions' 755 "$(stat -c %a -- "$binary")"
cmp -- "$name/cyberkrill" "$binary"
cmp -- "$name/LICENSE-MIT" "$notices/LICENSE-MIT"
cmp -- "$name/RELEASE-NOTICES.txt" "$notices/RELEASE-NOTICES.txt"
cmp -- "$name/licenses/LGPL-3.0.txt" "$notices/licenses/LGPL-3.0.txt"
pass 'installed binary and notices match the archive'
equal 'installed tag and publication marker' "$tag"$'\t'"$published" "$(< "$install_dir/.cyberkrill.version")"
[[ -s $install_dir/.cyberkrill.last_check ]] || fail 'successful install timestamp'
pass 'successful install timestamp'

mv -- "$name/cyberkrill" saved-binary
ln -s LICENSE-MIT "$name/cyberkrill"
tar -czf symlink.tar.gz "$name"
mkdir -- symlink
reject 'symlink binary rejected' install_from_verified_archive \
    "$tmp/symlink.tar.gz" "$tmp/symlink" "$install_dir" "$tag" "$published" "$platform"
cmp -- saved-binary "$binary"
rm -- "$name/cyberkrill"
tar -czf missing.tar.gz "$name"
mkdir -- missing
reject 'missing binary rejected' install_from_verified_archive \
    "$tmp/missing.tar.gz" "$tmp/missing" "$install_dir" "$tag" "$published" "$platform"
cmp -- saved-binary "$binary"
pass 'invalid archives preserve the installed binary'

should_check_update "$tmp/uninstalled" || fail 'check when binary absent'
pass 'check when binary absent'
reject 'skip check when stamp is fresh' should_check_update "$install_dir"
printf '%s\n' "$(( $(date +%s) - 86401 ))" > "$install_dir/.cyberkrill.last_check"
should_check_update "$install_dir" || fail 'check when stamp is stale'
pass 'check when stamp is stale'

export CYBERKRILL_INSTALL_DIR="$install_dir" CYBERKRILL_NO_UPDATE=0
unset CYBERKRILL_RELEASE_TAG
mkdir -- "$tmp/wrapper-path"
for tool in bash uname realpath mktemp date mv rm; do
    ln -s -- "$(command -v "$tool")" "$tmp/wrapper-path/$tool"
done
saved_path=$PATH
PATH="$tmp/wrapper-path"
equal 'forward args after wrapper separator' $'2\n--flag\na b' "$(bash "$wrapper" --no-update -- --flag 'a b')"
equal 'forward version subcommand' $'1\nversion' "$(bash "$wrapper" --no-update version)"
equal 'forward flags after the first command argument' $'3\nversion\n--check-update\n--no-update' \
    "$(bash "$wrapper" --no-update version --check-update --no-update)"
equal 'execute wrapper from stdin' $'1\nversion' "$(bash -s -- --no-update version < "$wrapper")"

# A pin and matching local marker let the forced-check path run without the network.
CYBERKRILL_RELEASE_TAG="$tag" bash "$wrapper" --check-update > checked.out 2> checked.err
[[ ! -s checked.out && $(< checked.err) == *'Already up to date'* ]] || fail 'explicit check without subcommand'
pass 'explicit check without subcommand'

printf '%s\n' 1 > "$install_dir/.cyberkrill.last_check"
export CYBERKRILL_REPO='invalid/repo/path'
equal 'periodic failure still runs installed binary' $'1\nversion' "$(bash "$wrapper" version 2> offline.err)"
[[ $(< offline.err) == *'Warning: update failed'* ]] || fail 'periodic failure warning'
equal 'failed check preserves timestamp' 1 "$(< "$install_dir/.cyberkrill.last_check")"
reject 'explicit failure exits nonzero' bash "$wrapper" --check-update
unset CYBERKRILL_REPO
PATH=$saved_path

mv -- "$binary" installed-binary
cp -- "$wrapper" "$binary"
chmod 0755 -- "$binary"
ln -s -- "$binary" wrapper-link
reject 'refuse to overwrite running wrapper via symlink' bash "$tmp/wrapper-link" --check-update
[[ $(< "$tmp/rejected.err") == *'Name the wrapper cyberkrill.sh or set CYBERKRILL_INSTALL_DIR'* ]] ||
    fail 'self-overwrite diagnostic'
cmp -- "$wrapper" "$binary"
pass 'self-overwrite diagnostic and original wrapper'
