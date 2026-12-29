#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The mechanical half of the proof bar (AGENTS.md). Run it from anywhere inside the
# development shell; `nix flake check` runs it too.
#
#   check-proof-bar.sh           every check
#   check-proof-bar.sh source    only the source checks, with no library build
set -euo pipefail
export LC_ALL=C
cd -P "$(dirname "$0")/.."

packages=(sha256 secp256k1 bitcoin lightning fedimint-invite http-rust cyberkrill)
allowlist=scripts/proof-bar-allowlist.txt
mode=${1:-all}
[[ $# -le 1 && ( $mode == all || $mode == source ) ]] || {
    echo 'usage: check-proof-bar.sh [source]' >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
failed=0
fail() { echo "FAIL: $*" >&2; failed=1; }

find packages -name .lake -prune -o -name '*.lean' -print | sort > "$work/files"
[[ -s $work/files ]] || { echo 'no Lean sources found' >&2; exit 2; }

# Only these test targets may use native evaluation.
tests='^packages/[^/]+/((Bitcoin|Cyberkrill|FedimintInvite|HttpRust|Lightning|Secp256k1|Sha256)Tests(/[A-Za-z0-9_/]+)?|HttpRustTestSupport)[.]lean$'

echo '== forbidden constructs against the allow-list'
mapfile -t files < "$work/files"
awk -v tests="$tests" '
    BEGIN {
        word = "partial|unsafe[A-Za-z]*|implemented_by|extern|csimp|bv_decide|axiom|sorry|sorryAx" \
            "|admit|skipKernelTC|ofReduceBool|ofReduceNat|trustCompiler"
        edge = "[^A-Za-z0-9_\047]"
    }
    function endFile() {
        if (!comment && !level) return
        print "unterminated comment or literal in " name > "/dev/stderr"
        bad = 1
        exit 1
    }
    function hit(line) {
        sub(/^[[:space:]]+/, "", line)
        sub(/[[:space:]]+$/, "", line)
        print FILENAME "\t" line
    }
    FNR == 1 {
        endFile()
        name = FILENAME
        previous = ""
        test = FILENAME ~ tests
    }
    {
        # Keep interpolation terms as code. A stack tracks their braces and any literals inside.
        out = ""
        for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            two = substr($0, i, 2)
            mode = modes[level]
            if (mode == "raw") {
                if (substr($0, i, length(closeRaw[level])) == closeRaw[level]) {
                    i += length(closeRaw[level]) - 1
                    level--
                }
            } else if (mode == "string" || mode == "interpolation") {
                if (c == "\\") i++
                else if (c == "\"") level--
                else if (mode == "interpolation" && c == "{") {
                    modes[++level] = "term"
                    braces[level] = 1
                    out = out "{"
                }
            } else if (two == "/-") {
                comment++
                i++
                out = out " "
            } else if (comment) {
                if (two == "-/") { comment--; i++ }
            } else if (two == "--") break
            else if (c == "\047" && match(substr($0, i), /^\047(\\.|[\300-\377][\200-\277]+|[^\047\\])\047/)) {
                i += RLENGTH - 1
                out = out "\""
            } else if (substr($0, i, 2) == "«" && match(substr($0, i + 2), /»/)) {
                out = out " " substr($0, i + 2, RSTART - 1) " "
                i += RSTART + 2
            } else if (c == "r" && (i == 1 || substr($0, i-1, 1) ~ edge) &&
                       match(substr($0, i), /^r#*"/)) {
                modes[++level] = "raw"
                closeRaw[level] = "\"" substr($0, i + 1, RLENGTH - 2)
                i += RLENGTH - 1
                out = out "\""
            } else if (c == "\"") {
                modes[++level] = (i > 2 && substr($0, i-2, 2) ~ /[A-Za-z]!/) ? "interpolation" : "string"
                out = out "\""
            } else {
                out = out c
                if (mode == "term") {
                    if (c == "{") braces[level]++
                    if (c == "}" && --braces[level] == 0) level--
                }
            }
        }

        if (out ~ /^[[:space:]]*$/) next
        text = " " out " "
        # These constructs permit comments and line breaks between their tokens.
        pattern = edge "(maxHeartbeats[[:space:]]+0([xXoObB]0)?0*(" edge "|$)|Fact[[:space:]]*\\()"
        matched = text ~ (edge "(" word ")" edge) ||
            text ~ (edge "(exact|apply|simp|simp_all|dsimp|rw|decide)\\?") ||
            (!test && text ~ (edge "(native_decide|native)" edge))
        if ((previous " " text) ~ pattern || matched) hit($0)
        previous = ""
        if (match(text, edge "(maxHeartbeats|Fact)[[:space:]]*$")) previous = substr(text, RSTART)
    }
    END { if (!bad) endFile() }' "${files[@]}" | sort > "$work/hits"
awk '!/^#/ && NF' "$allowlist" | sort > "$work/allowed"
comm -23 "$work/hits" "$work/allowed" > "$work/unlisted"
comm -13 "$work/hits" "$work/allowed" > "$work/stale"
while IFS= read -r line; do fail "not on the allow-list: $line"; done < "$work/unlisted"
while IFS= read -r line; do fail "stale allow-list entry: $line"; done < "$work/stale"
echo "$(wc -l < "$work/hits") listed constructs in $(wc -l < "$work/files") files"

# Ask Lean to parse and resolve import headers using the app workspace's source path.
# Traverse only this project's modules, keeping the visited set keyed by source path.
echo '== every library module is reached from the app'
src_path=$(cd packages/cyberkrill && lake env printenv LEAN_SRC_PATH)
queue=(packages/cyberkrill/Main.lean)
declare -A reached=(["${queue[0]}"]=1)
for ((i = 0; i < ${#queue[@]}; i++)); do
    file=${queue[i]}
    if [[ $file =~ $tests ]]; then
        fail "test module imported by the app: $file"
    fi
    LEAN_SRC_PATH=$src_path lean --src-deps "$file" > "$work/imports"
    while IFS= read -r dep; do
        [[ $dep == "$PWD"/packages/* && $dep != */.lake/* ]] || continue
        dep=${dep#"$PWD"/}
        [[ -z ${reached[$dep]+yes} ]] || continue
        reached[$dep]=1
        queue+=("$dep")
    done < "$work/imports"
done
for file in "${files[@]}"; do
    [[ ${reached[$file]+yes} || $file =~ $tests || $file == */lakefile.lean ]] ||
        fail "not imported by the app: $file"
done

if [[ $mode == source || $failed != 0 ]]; then
    [[ $failed == 0 ]] && echo 'proof bar, source checks: PASS'
    exit "$failed"
fi

# This also elaborates the statement pins, the witnesses and the kernel vectors.
echo '== warning-free build'
for package in "${packages[@]}"; do
    (cd "packages/$package" && lake build --wfail) || fail "build: $package"
done
[[ $failed == 0 ]] || exit 1

echo '== core lints'
for package in "${packages[@]}"; do
    modules=()
    [[ $package != cyberkrill ]] || modules=(Main Cyberkrill)
    (cd "packages/$package" && lake lint --builtin-lint "${modules[@]}") || fail "lint: $package"
done

# One replay from the app covers every module reached above, and core. The default
# bubblewrap sandbox binds only the package directory, so it cannot see the path
# dependencies; the sources here are our own.
echo '== kernel replay and axioms'
if (cd packages/cyberkrill && lake check --inadvisably-no-sandbox) > "$work/replay" 2>&1; then
    cat "$work/replay"
    grep -q 'kernel accepts' "$work/replay" || fail 'kernel replay: no verdict in the output'
    # Lake prints a single comma-separated line, followed by the kernel step.
    # Reject a split report instead of accepting just the names on its first line.
    awk '
        after {
            if ($0 != "Running Lean default kernel on solution") bad = 1
            after = 0
        }
        /^Uses axioms:/ {
            found++
            after = 1
            if (!sub(/^Uses axioms: /, "")) bad = 1
            n = split($0, names, ", ")
            if (!n) bad = 1
            for (i = 1; i <= n; i++)
                if (names[i] !~ /^(propext|Classical[.]choice|Quot[.]sound)$/) bad = 1
        }
        END { exit (found != 1 || after || bad) }
    ' "$work/replay" || fail 'kernel replay: missing or unexpected axioms'
else
    cat "$work/replay"
    fail 'kernel replay'
fi

[[ $failed == 0 ]] && echo 'proof bar: PASS'
exit "$failed"
