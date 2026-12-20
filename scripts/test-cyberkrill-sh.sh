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

no_entries() (
    local dir=$1
    [[ -d $dir ]] || return 1
    shopt -s nullglob dotglob
    local -a entries=("$dir"/"${2-}"*)
    (( ${#entries[@]} == 0 ))
)

for wrapper_function in main update_release download_and_install install_from_verified_archive; do
    definition=$(declare -f "$wrapper_function") || fail "$wrapper_function is defined"
    body=${definition#*$'\n'}
    # Bash prints an outer brace group even for a subshell function.
    [[ ${body%%$'\n'*} =~ ^\{[[:blank:]]*$ && ! ${body#*$'\n'} =~ ^[[:space:]]*\( ]] ||
        fail "$wrapper_function has a brace-group body"
    pass "$wrapper_function has a brace-group body"
done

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
release_repo=douglaz/lean-cyberkrill
tag=v1.0.0-rc1
draft='{"tag_name":"v2.0.0","draft":true,"published_at":"2026-12-21T00:00:00Z"}'
prerelease='{"tag_name":"v1.0.0-rc1","draft":false,"prerelease":true,"published_at":"2026-12-20T00:00:00Z"}'
tied_prerelease='{"tag_name":"v1.0.0-rc2","draft":false,"prerelease":true,"published_at":"2026-12-20T00:00:00Z"}'
older='{"tag_name":"v0.9.0","draft":false,"published_at":"2026-12-19T00:00:00Z"}'
unpublished='{"tag_name":"v3.0.0","draft":false,"published_at":null}'
malformed_date='{"tag_name":"v3.0.0","draft":false,"published_at":"2026-12-22T00:00:00Z\n"}'
for parser in jq python; do
    result=$(PATH="$tmp/$parser-path" parse_latest_release <<< "[$draft,$older,$prerelease,$unpublished,$malformed_date]")
    equal "$parser selects the second non-draft release by publication time" "$tag"$'\t'"$published" "$result"
    result=$(PATH="$tmp/$parser-path" parse_latest_release <<< "[$tied_prerelease,$prerelease]")
    equal "$parser selects the first release tied for latest" "v1.0.0-rc2"$'\t'"$published" "$result"
    for input in '{"message":"API rate limit exceeded"}' '[]' "[$draft,$unpublished,$malformed_date]"; do
        PATH="$tmp/$parser-path" reject "$parser rejects $input" parse_latest_release <<< "$input"
    done
    for invalid in 'v1/v2' 'v1..v2' 'v1\u0000'; do
        PATH="$tmp/$parser-path" reject "$parser rejects tag $invalid" parse_latest_release \
            <<< "[$older,{\"tag_name\":\"$invalid\",\"draft\":false,\"published_at\":\"$published\"}]"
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
check_archive_members "$archive" "$name"
pass 'valid archive members'
mv -- "$name/LICENSE-MIT" saved-license
ln -s RELEASE-NOTICES.txt "$name/LICENSE-MIT"
tar -czf notice-symlink.tar.gz "$name"
reject 'archive with a symlink notice and a regular binary' check_archive_members notice-symlink.tar.gz "$name"
mv -fT -- saved-license "$name/LICENSE-MIT"
tar -czf outside.tar.gz "$name" notice-symlink.tar.gz
reject 'archive member outside the expected root' check_archive_members outside.tar.gz "$name"
tar -czf traversal.tar.gz --transform='s|/LICENSE-MIT$|/../LICENSE-MIT|' "$name"
reject 'archive member with a parent directory component' check_archive_members traversal.tar.gz "$name"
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
install_local_archive() {
    _lck_workspace=$1
    shift
    mkdir -- "$_lck_workspace" && install_from_verified_archive "$@"
}

install_test_archive() {
    local destination=$1
    shift
    mkdir -p -- "$destination" || return 1
    {
        flock -x 9 && with_release_cleanup "$destination" install_local_archive "$@"
    } 9< "$destination"
}

TAR_OPTIONS=--show-defaults install_test_archive "$install_dir" "$tmp/good" \
    "$archive" "$release_repo" "$tag" "$published" "$platform"
binary="$install_dir/cyberkrill"
notices="$install_dir/.cyberkrill-notices"
equal 'installed binary permissions' 755 "$(stat -c %a -- "$binary")"
cmp -- "$name/cyberkrill" "$binary"
cmp -- "$name/LICENSE-MIT" "$notices/LICENSE-MIT"
cmp -- "$name/RELEASE-NOTICES.txt" "$notices/RELEASE-NOTICES.txt"
cmp -- "$name/licenses/LGPL-3.0.txt" "$notices/licenses/LGPL-3.0.txt"
pass 'installed binary and notices match the archive'
equal 'installed repository, tag and publication marker' "$release_repo"$'\t'"$tag"$'\t'"$published" \
    "$(< "$install_dir/.cyberkrill.version")"
[[ -s $install_dir/.cyberkrill.last_check ]] || fail 'successful install timestamp'
pass 'successful install timestamp'

cp -a -- "$install_dir" previous-install
printf 'new binary\n' >> "$name/cyberkrill"
printf 'new notice\n' >> "$name/RELEASE-NOTICES.txt"
tar -czf replacement.tar.gz "$name"
fail_metadata_rename() (
    trap - EXIT HUP INT TERM
    local workspace=$1 destination=$2 metadata=$3 expected_binary="$name/cyberkrill"
    mv() {
        if [[ ${@: -2:1} == "$destination"/.cyberkrill-stage.*/"$metadata" ]]; then
            cmp -- "$expected_binary" "$destination/cyberkrill" && printf 'binary published\n' >&2
            return 1
        fi
        command mv "$@"
    }
    install_test_archive "$destination" "$workspace" "$tmp/replacement.tar.gz" \
        another/repo "$tag" pinned "$platform"
)
reject 'interrupted publication at the version rename' \
    fail_metadata_rename "$tmp/rollback-update" "$install_dir" .cyberkrill.version
[[ $(< "$tmp/rejected.err") == 'binary published' ]] || fail 'rollback exercised after binary publication'
diff -r -- previous-install "$install_dir"
pass 'rollback restores all previous files and removes the stage'
reject 'first install fails at the timestamp rename' \
    fail_metadata_rename "$tmp/rollback-first" "$tmp/first-bin" .cyberkrill.last_check
[[ $(< "$tmp/rejected.err") == 'binary published' ]] || fail 'first-install rollback exercised after publication'
no_entries "$tmp/first-bin" || fail 'first-install rollback removed every new target'
pass 'first-install rollback removes all new files and the stage'

next_tag=v1.0.0-rc2
next_name="cyberkrill-$next_tag-$platform"
mkdir -- term-release term-workspaces
cp -a -- "$name" "$next_name"
tar -czf "term-release/$next_name.tar.gz" "$next_name"
(
    trap - EXIT HUP INT TERM
    wrapper_pid=$BASHPID
    mv() {
        if [[ ${@: -2:1} == "$install_dir"/.cyberkrill-stage.*/.cyberkrill.last_check ]]; then
            [[ $BASHPID == "$wrapper_pid" ]] &&
                cmp -- "$next_name/cyberkrill" "$binary" &&
                cmp -- "$next_name/RELEASE-NOTICES.txt" "$notices/RELEASE-NOTICES.txt" &&
                printf '%s\t%s\tpinned\n' "$release_repo" "$next_tag" | cmp - "$install_dir/.cyberkrill.version" &&
                cmp -- previous-install/.cyberkrill.last_check "$install_dir/.cyberkrill.last_check" || return 1
            printf 'new binary, notices and version published before timestamp\n' >&2
            kill -TERM "$wrapper_pid"
            return 1
        fi
        command mv "$@"
    }
    install_test_archive "$install_dir" "$tmp/term-workspaces/install" \
        "$tmp/term-release/$next_name.tar.gz" "$release_repo" "$next_tag" pinned "$platform"
) > term.out 2> term.err &
wrapper_pid=$!
status=0
wait "$wrapper_pid" || status=$?
if (( status != 143 )); then
    cat -- term.err >&2
fi
equal 'SIGTERM during local archive publication exits 143' 143 "$status"
equal 'SIGTERM follows the version rename in the installer process' \
    'new binary, notices and version published before timestamp' "$(< term.err)"
no_entries "$install_dir" .cyberkrill-stage. || fail 'SIGTERM removes the publication stage'
diff -r -- previous-install "$install_dir" || fail 'SIGTERM restores all four targets'
no_entries "$tmp/term-workspaces" || fail 'SIGTERM removes the workspace'
flock -n -x "$install_dir" true || fail 'SIGTERM releases the installation lock'
pass 'SIGTERM restores all four targets, removes temporary files and releases the lock'
cp -- "$binary" "$name/cyberkrill"

mv -- "$name/cyberkrill" saved-binary
ln -s LICENSE-MIT "$name/cyberkrill"
tar -czf symlink.tar.gz "$name"
reject 'symlink binary rejected' install_test_archive "$install_dir" "$tmp/symlink" \
    "$tmp/symlink.tar.gz" "$release_repo" "$tag" "$published" "$platform"
cmp -- saved-binary "$binary"
rm -- "$name/cyberkrill"
tar -czf missing.tar.gz "$name"
reject 'missing binary rejected' install_test_archive "$install_dir" "$tmp/missing" \
    "$tmp/missing.tar.gz" "$release_repo" "$tag" "$published" "$platform"
cmp -- saved-binary "$binary"
pass 'invalid archives preserve the installed binary'

fallback_dir="$tmp/fallback-bin"
mkdir -- "$fallback_dir"
mkfifo -- fallback-ready fallback-stop
{
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "%%s\\n" "$#" "$@"\nprintf "ready\\n" >&7\nIFS= read -r -t 10 stop <&6\n'
} > "$fallback_dir/cyberkrill"
chmod 0755 -- "$fallback_dir/cyberkrill"
missing_fd_path="$tmp/no-proc/self/fd/8"
(
    exec 7<> fallback-ready 6<> fallback-stop
    (
        flock -x 9
        exec_target "$missing_fd_path" "$fallback_dir/cyberkrill" --flag 'a b' '' $'line\nbreak'
    ) 9< "$fallback_dir" > fallback.out &
    fallback_pid=$!
    IFS= read -r -t 5 ready <&7 && [[ $ready == ready ]] || fail 'fallback binary reached the lock check'
    reject 'running fallback binary blocks an exclusive lock' flock -n -x "$fallback_dir" true
    flock -n -s "$fallback_dir" true || fail 'running fallback binary allows a shared lock'
    pass 'running fallback binary allows a shared lock'
    printf 'stop\n' >&6
    wait "$fallback_pid"
    flock -n -x "$fallback_dir" true || fail 'fallback exit releases the shared lock'
    pass 'fallback exit releases the shared lock'
)
equal 'execute by path without procfs and forward arguments verbatim' $'4\n--flag\na b\n\nline\nbreak' "$(< fallback.out)"

cp -p -- "$binary" "$fallback_dir/replacement"
replace_during_downgrade() (
    flock() {
        if [[ $1 == -s ]]; then
            command flock -u 9 &&
                command flock -x "$fallback_dir" mv -fT -- "$fallback_dir/replacement" "$fallback_dir/cyberkrill" || return 1
        fi
        command flock "$@"
    }
    flock -x 9 && exec_target "$missing_fd_path" "$fallback_dir/cyberkrill" version
) 9< "$fallback_dir"
reject 'fallback refuses a binary replaced during lock conversion' replace_during_downgrade
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'Installed binary changed'* ]] || fail 'fallback replacement refusal'

should_check_update "$tmp/uninstalled" || fail 'check when binary absent'
pass 'check when binary absent'
reject 'skip check when stamp is fresh' should_check_update "$install_dir"
printf '%s\n' "$(( $(date +%s) - 86401 ))" > "$install_dir/.cyberkrill.last_check"
should_check_update "$install_dir" || fail 'check when stamp is stale'
pass 'check when stamp is stale'

export CYBERKRILL_INSTALL_DIR="$install_dir" CYBERKRILL_NO_UPDATE=0 CYBERKRILL_REPO="$release_repo"
unset CYBERKRILL_RELEASE_TAG
mkdir -- "$tmp/wrapper-path"
for tool in bash uname realpath mkdir flock jq mktemp date mv rm stat timeout; do
    ln -s -- "$(command -v "$tool")" "$tmp/wrapper-path/$tool"
done
saved_path=$PATH
PATH="$tmp/wrapper-path"
equal 'forward args after wrapper separator' $'2\n--flag\na b' "$(bash "$wrapper" --no-update -- --flag 'a b')"
equal 'forward version subcommand' $'1\nversion' "$(bash "$wrapper" --no-update version)"
equal 'cached invocation can run alongside another reader' $'1\nversion' \
    "$(flock -s "$install_dir" timeout 5 bash "$wrapper" --no-update version)"
equal 'forward flags after the first command argument' $'3\nversion\n--check-update\n--no-update' \
    "$(bash "$wrapper" --no-update version --check-update --no-update)"
equal 'execute wrapper from stdin' $'1\nversion' "$(bash -s -- --no-update version < "$wrapper")"

# A pin and matching local marker let the forced-check path run without the network.
CYBERKRILL_RELEASE_TAG="$tag" bash "$wrapper" --check-update > checked.out 2> checked.err
[[ ! -s checked.out && $(< checked.err) == *'Already up to date'* ]] || fail 'explicit check without subcommand'
pass 'explicit check without subcommand'

printf '%s\n' 1 > "$install_dir/.cyberkrill.last_check"
offline_output=$(bash "$wrapper" version 2> offline.err)
equal 'periodic failure exits zero and runs installed binary' $'1\nversion' "$offline_output"
[[ $(< offline.err) == *'curl: command not found'*'Warning: update failed'* ]] || fail 'periodic failure warning'
equal 'failed check preserves timestamp' 1 "$(< "$install_dir/.cyberkrill.last_check")"
reject 'explicit failure exits nonzero' bash "$wrapper" --check-update
CYBERKRILL_REPO=invalid/repo/path reject 'invalid repository rejected' bash "$wrapper" --no-update version
[[ $(< "$tmp/rejected.err") == *'CYBERKRILL_REPO must be a GitHub owner/repository'* ]] || fail 'invalid repository diagnostic'

CYBERKRILL_REPO=another/repo CYBERKRILL_RELEASE_TAG="$tag" \
    reject 'forced check for another repo at the same tag tries to fetch' bash "$wrapper" --check-update version
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'curl: command not found'*'does not match another/repo'* &&
   $(< "$tmp/rejected.err") != *'Already up to date'* ]] || fail 'forced repo switch fetch and refusal'
CYBERKRILL_REPO=another/repo CYBERKRILL_RELEASE_TAG="$tag" \
    reject 'repo switch cannot fall back after a failed fetch' bash "$wrapper" version
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'does not match another/repo'* ]] || fail 'repo switch refusal'
CYBERKRILL_RELEASE_TAG=v2.0.0 \
    reject 'tag switch cannot fall back after a failed fetch' bash "$wrapper" version
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'curl: command not found'*'does not match'*'at v2.0.0'* ]] ||
    fail 'tag switch fetch and refusal'
CYBERKRILL_REPO=another/repo reject 'no-update refuses a mismatched repo' bash "$wrapper" --no-update version
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'updates are disabled'* ]] || fail 'no-update repo refusal'
CYBERKRILL_NO_UPDATE=1 CYBERKRILL_RELEASE_TAG=v2.0.0 \
    reject 'no-update refuses a mismatched pin' bash "$wrapper" version
[[ ! -s $tmp/rejected.out && $(< "$tmp/rejected.err") == *'updates are disabled'* ]] || fail 'no-update pin refusal'
PATH=$saved_path

mkdir -- lock-bin
mkfifo -- lock-events
(
    trap - EXIT HUP INT TERM
    exec 9< "$tmp/lock-bin" 7<> lock-events
    flock -x 9
    (
        exec 9<&-
        flock() {
            printf 'waiting\n' >&7
            command flock "$@" && printf 'acquired\n' >&7
        }
        PATH="$tmp/wrapper-path" update_release "$release_repo" '' "$platform" "$tmp/lock-bin" 0 0 version
    ) > locked.out 2> locked.err &
    waiter=$!
    IFS= read -r -t 5 event <&7 && [[ $event == waiting ]] || fail 'concurrent run reached the lock'
    if IFS= read -r -t 0.2 event <&7; then
        fail 'concurrent run acquired a held lock'
    fi
    with_release_cleanup "$tmp/lock-bin" install_local_archive "$tmp/lock-workspace" "$archive" \
        "$release_repo" "$tag" "$published" "$platform"
    flock -u 9
    wait "$waiter"
    IFS= read -r -t 5 event <&7 || fail 'concurrent run acquired the lock'
    equal 'concurrent run acquired the lock after publication' acquired "$event"
    [[ ! -s locked.err ]] || fail 'fresh install avoids discovery while offline'
    equal 'concurrent run executes the fresh install' $'1\nversion' "$(< locked.out)"
)

mv -- "$binary" installed-binary
cp -- "$wrapper" "$binary"
chmod 0755 -- "$binary"
ln -s -- "$binary" wrapper-link
reject 'refuse to overwrite running wrapper via symlink' bash "$tmp/wrapper-link" --check-update
[[ $(< "$tmp/rejected.err") == *'Name the wrapper cyberkrill.sh or set CYBERKRILL_INSTALL_DIR'* ]] ||
    fail 'self-overwrite diagnostic'
cmp -- "$wrapper" "$binary"
pass 'self-overwrite diagnostic and original wrapper'
