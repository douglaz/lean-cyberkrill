#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

error() {
    printf 'cyberkrill.sh: %s\n' "$*" >&2
    return 1
}

detect_platform() {
    local os arch
    os=${1-$(uname -s)} && arch=${2-$(uname -m)} || return 1
    if [[ $os != Linux || $arch != x86_64 ]]; then
        error "Unsupported platform $os/$arch. The release requires Linux x86_64."
        return 1
    fi
    printf '%s\n' x86_64-linux-static
}

validate_tag() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && $1 != *..* ]]
}

parse_latest_release() {
    local info tag published_at
    if command -v jq >/dev/null; then
        info=$(jq -ers '
          if length == 1 and (.[0] | type == "array") then .[0] else error("expected a release array") end
          | first(.[] | select(type == "object" and .draft == false))
          | [.tag_name, .published_at]
          | select(all(.[]; type == "string" and (explode | all(. >= 32 and . <= 126))))
          | @tsv
        ') || return 1
    elif command -v python3 >/dev/null; then
        info=$(python3 -c '
import json
import sys

try:
    releases = json.load(sys.stdin)
    if not isinstance(releases, list):
        sys.exit(1)
    release = next(r for r in releases if isinstance(r, dict) and r.get("draft") is False)
    fields = [release["tag_name"], release["published_at"]]
    if not all(isinstance(f, str) and all(32 <= ord(c) <= 126 for c in f) for f in fields):
        sys.exit(1)
    print("\t".join(fields))
except (ValueError, KeyError, StopIteration):
    sys.exit(1)
        ') || return 1
    else
        error 'Install jq or python3 to discover releases, or set CYBERKRILL_RELEASE_TAG.'
        return 1
    fi

    IFS=$'\t' read -r tag published_at <<< "$info"
    validate_tag "$tag" || return 1
    [[ $published_at =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
    printf '%s\t%s\n' "$tag" "$published_at"
}

fetch_https() {
    curl -q --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL \
        --connect-timeout 10 --max-time 90 "$@"
}

get_latest_release_info() (
    set -o pipefail
    fetch_https -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/$1/releases" | parse_latest_release
)

verify_archive_sha256() {
    local archive=$1 sums=$2 name expected actual
    name=${archive##*/}
    if ! expected=$(LC_ALL=C ARCHIVE_NAME="$name" awk '
        BEGIN { name = ENVIRON["ARCHIVE_NAME"] }
        {
            # Recognize the target even when its hash or separator is malformed.
            tail = $0
            sub(/[[:space:]]+$/, "", tail)
            start = length(tail) - length(name) + 1
            if (start < 1 || substr(tail, start) != name) next
            if (start > 1 && substr(tail, start - 1, 1) !~ /[[:blank:]*]/) next
            hash = tolower(substr($0, 1, 64))
            separator = substr($0, 65, 2)
            if (hash !~ /^[0-9a-f]+$/ || substr($0, 67) != name ||
                (separator != "  " && separator != " *") ||
                (expected != "" && hash != expected)) {
                bad = 1
            } else {
                expected = hash
            }
        }
        END {
            if (bad || expected == "") exit 1
            print expected
        }
    ' "$sums"); then
        error "Missing, malformed or conflicting SHA256SUMS entry for $name."
        return 1
    fi

    if command -v sha256sum >/dev/null; then
        actual=$(sha256sum < "$archive") || return 1
    else
        actual=$(shasum -a 256 < "$archive") || return 1
    fi
    if [[ ${actual%% *} != "$expected" ]]; then
        error "SHA-256 mismatch for $name."
        return 1
    fi
}

check_archive_members() (
    set -o pipefail
    # GNU tar lists type, owner, size, date, time and escaped member name.
    LC_ALL=C tar --list --verbose --numeric-owner --full-time --quoting-style=escape \
        --file "$1" | LC_ALL=C awk -v root="$2" '
          NF != 6 || $1 !~ /^[-d]/ || $6 !~ /^[A-Za-z0-9._+\/-]+$/ ||
          index($6, root "/") != 1 || $6 ~ /\/([.]|[.][.])(\/|$)|\/\// { bad = 1 }
          END { exit (bad || NR == 0) }
        '
)

install_from_verified_archive() (
    local archive=$1 workspace=$2 install_dir=$3 tag=$4 marker=$5 platform=$6
    local root="cyberkrill-$tag-$platform" unpacked="$workspace/unpacked" stage notice
    local notices="$install_dir/.cyberkrill-notices"
    if ! check_archive_members "$archive" "$root"; then
        error 'Release archive contains an invalid member or could not be listed.'
        return 1
    fi
    mkdir -- "$unpacked" &&
        tar --extract --keep-old-files --no-same-owner --no-same-permissions \
            --file "$archive" --directory "$unpacked" || return 1
    root="$unpacked/$root"
    if [[ ! -f $root/cyberkrill || -L $root/cyberkrill ]]; then
        error 'Release archive is missing its regular cyberkrill executable.'
        return 1
    fi

    mkdir -p -- "$install_dir" || return 1
    # Serialize changes to the binary and its accompanying state in this directory.
    exec 9< "$install_dir" || return 1
    flock -x 9 || return 1
    if [[ -d $install_dir/.cyberkrill.version || -d $install_dir/.cyberkrill.last_check ]]; then
        error 'An installation state path is a directory.'
        return 1
    fi
    stage=$(mktemp -d -- "$install_dir/.cyberkrill-stage.XXXXXXXXXX") || return 1
    trap '
        if [[ -f $stage/cyberkrill ]]; then
            if [[ ! -d $stage/notices && -d $notices ]]; then
                mv -T -- "$notices" "$stage/notices"
            fi
            if [[ -e $stage/previous-notices || -L $stage/previous-notices ]]; then
                mv -T -- "$stage/previous-notices" "$notices"
            fi
        fi
        rm -rf -- "$stage"
    ' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    mkdir -m 0755 -- "$stage/notices" || return 1
    cp -- "$root/cyberkrill" "$stage/cyberkrill" &&
        chmod 0755 -- "$stage/cyberkrill" || return 1
    for notice in LICENSE-MIT LICENSE-APACHE THIRD-PARTY-NOTICES.md RELEASE-NOTICES.txt licenses; do
        if [[ -e $root/$notice ]]; then
            cp -R -- "$root/$notice" "$stage/notices/" || return 1
        fi
    done
    printf '%s\t%s\n' "$tag" "$marker" > "$stage/version" &&
        date +%s > "$stage/last_check" || return 1

    if [[ -e $notices || -L $notices ]]; then
        mv -T -- "$notices" "$stage/previous-notices" || return 1
    fi
    mv -T -- "$stage/notices" "$notices" &&
        mv -fT -- "$stage/cyberkrill" "$install_dir/cyberkrill" &&
        mv -fT -- "$stage/version" "$install_dir/.cyberkrill.version" &&
        mv -fT -- "$stage/last_check" "$install_dir/.cyberkrill.last_check"
)

download_and_install() (
    local repo=$1 tag=$2 marker=$3 platform=$4 install_dir=$5
    local workspace archive="cyberkrill-$tag-$platform.tar.gz"
    local url="https://github.com/$repo/releases/download/$tag"
    workspace=$(mktemp -d -- "${TMPDIR:-/tmp}/cyberkrill.XXXXXXXXXX") || return 1
    trap 'rm -rf -- "$workspace"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    # Ignore tar defaults supplied by the caller when handling downloaded files.
    unset TAR_OPTIONS

    fetch_https --output "$workspace/SHA256SUMS" "$url/SHA256SUMS" &&
        fetch_https --output "$workspace/$archive" "$url/$archive" &&
        verify_archive_sha256 "$workspace/$archive" "$workspace/SHA256SUMS" &&
        install_from_verified_archive "$workspace/$archive" "$workspace" "$install_dir" "$tag" "$marker" "$platform"
)

should_check_update() {
    local install_dir=$1 last now stamp="$1/.cyberkrill.last_check"
    [[ -f $install_dir/cyberkrill && -x $install_dir/cyberkrill ]] || return 0
    [[ -f $stamp && ! -L $stamp ]] && IFS= read -r last < "$stamp" || return 0
    [[ $last =~ ^[0-9]{1,10}$ ]] || return 0
    now=$(date +%s) || return 0
    last=$((10#$last))
    (( now < last || now - last >= 86400 ))
}

update_release() (
    local repo=$1 pin=$2 platform=$3 install_dir=$4 installed=$5 explicit=$6
    local LC_ALL=C info tag marker current='' stamp
    if [[ ! $repo =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$ || $repo == */. || $repo == */.. ]]; then
        error 'CYBERKRILL_REPO must be a GitHub owner/repository.'
        return 1
    fi
    if [[ -n $pin ]]; then
        tag=$pin marker=pinned
    else
        if ! info=$(get_latest_release_info "$repo"); then
            error 'Could not discover a published release.'
            return 1
        fi
        IFS=$'\t' read -r tag marker <<< "$info"
    fi

    if [[ $installed == 1 && -f $install_dir/.cyberkrill.version && ! -L $install_dir/.cyberkrill.version ]]; then
        IFS= read -r current < "$install_dir/.cyberkrill.version"
    fi
    if [[ $current == "$tag"$'\t'"$marker" || ( -n $pin && $current == "$tag"$'\t'* ) ]]; then
        stamp=$(mktemp -- "$install_dir/.cyberkrill-check.XXXXXXXXXX") || return 1
        trap 'rm -f -- "$stamp"' EXIT
        trap 'exit 129' HUP
        trap 'exit 130' INT
        trap 'exit 143' TERM
        date +%s > "$stamp" && mv -fT -- "$stamp" "$install_dir/.cyberkrill.last_check" || return 1
        if [[ $explicit == 1 ]]; then
            printf 'cyberkrill.sh: Already up to date (%s).\n' "$tag" >&2
        fi
    else
        download_and_install "$repo" "$tag" "$marker" "$platform" "$install_dir"
    fi
)

main() {
    local repo=${CYBERKRILL_REPO:-douglaz/lean-cyberkrill}
    local pin=${CYBERKRILL_RELEASE_TAG:-} no_update=${CYBERKRILL_NO_UPDATE:-0}
    local install_dir=${CYBERKRILL_INSTALL_DIR:-${HOME}/.local/bin}
    local explicit=0 installed=0 current='' platform script target candidate
    while (( $# )); do
        case $1 in
            --no-update) no_update=1; shift ;;
            --check-update) explicit=1; shift ;;
            --) shift; break ;;
            *) break ;;
        esac
    done

    platform=$(detect_platform) || return 1
    if [[ -n $pin ]] && ! validate_tag "$pin"; then
        error 'Invalid CYBERKRILL_RELEASE_TAG.'
        return 1
    fi
    # The caller's source is empty in stdin mode, even when this frame is named bash.
    if [[ -n ${BASH_SOURCE[1]:-} ]]; then
        script=$(realpath -e -- "${BASH_SOURCE[1]}") &&
            target=$(realpath -m -- "$install_dir/cyberkrill") || return 1
        if [[ $script == "$target" ]]; then
            error 'Name the wrapper cyberkrill.sh or set CYBERKRILL_INSTALL_DIR to a different directory.'
            return 1
        fi
        if [[ $explicit == 0 && -z $pin && -e ${script%/*}/.git ]]; then
            for candidate in "${script%/*}/result/bin/cyberkrill" \
                "${script%/*}/packages/cyberkrill/.lake/build/bin/cyberkrill"; do
                if [[ -f $candidate && -x $candidate ]]; then
                    exec "$candidate" "$@"
                fi
            done
        fi
    fi

    target="$install_dir/cyberkrill"
    if [[ -f $target && -x $target ]]; then
        installed=1
        if [[ -n $pin && -f $install_dir/.cyberkrill.version && ! -L $install_dir/.cyberkrill.version ]]; then
            IFS= read -r current < "$install_dir/.cyberkrill.version"
        fi
    fi
    if [[ $explicit == 1 || $installed == 0 ]] ||
        { [[ $no_update != 1 ]] &&
          { [[ -n $pin && $current != "$pin"$'\t'* ]] || should_check_update "$install_dir"; }; }; then
        if ! update_release "$repo" "$pin" "$platform" "$install_dir" "$installed" "$explicit"; then
            if [[ $explicit == 1 || $installed == 0 ]]; then
                error 'Release update failed.'
                return 1
            fi
            printf 'cyberkrill.sh: Warning: update failed. Running the installed binary.\n' >&2
        fi
    fi

    if [[ $explicit == 1 && $# == 0 ]]; then
        return 0
    fi
    exec "$target" "$@"
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
