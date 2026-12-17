#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The mechanical half of the proof bar (AGENTS.md). Run it from anywhere inside the
# development shell; `nix flake check` runs it too.
#
#   check-proof-bar.sh           every check
#   check-proof-bar.sh source    only the source checks, which need no build
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."

packages=(sha256 secp256k1 bitcoin lightning fedimint-invite http-curl cyberkrill)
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

# Test-only sources: the test drivers, their modules, and the link check's program.
tests='(Tests|TestSupport|LinkSpike)(/|[.]lean$)'

# Print `file:line<TAB>code` with comments and string contents blanked, so that prose
# and literals never match.
code() {
    awk '
    function ended() {
        if (!depth && !string) return
        print "unterminated comment or string in " name > "/dev/stderr"; bad = 1; exit 1
    }
    FNR == 1 { ended(); name = FILENAME; depth = 0; string = 0 }
    {
        out = ""; n = length($0)
        for (i = 1; i <= n; i++) {
            c = substr($0, i, 1); two = substr($0, i, 2)
            if (string) {
                if (c == "\\") i++
                else if (c == "\"") { string = 0; out = out c }
            } else if (two == "/-") { depth++; i++ }
            else if (depth) { if (two == "-/") { depth--; i++; out = out " " } }
            else if (two == "--") break
            else if (substr($0, i, 3) == "\047\"\047") i += 2
            else if (substr($0, i, 4) == "\047\\\"\047") i += 3
            else { out = out c; if (c == "\"") string = 1 }
        }
        if (out !~ /^[ \t]*$/) printf "%s:%d\t%s\n", FILENAME, FNR, out
    }
    END { if (!bad) ended(); exit bad }' "$@"
}

echo '== forbidden constructs against the allow-list'
mapfile -t files < "$work/files"
code "${files[@]}" > "$work/code"
# A hit is recorded as `file<TAB>source line`, with the line trimmed.
awk -F '\t' -v tests="$tests" '
    BEGIN {
        word = "partial|unsafe[A-Za-z]*|implemented_by|extern|csimp|bv_decide|axiom|sorry|sorryAx" \
            "|admit|skipKernelTC|ofReduceBool|ofReduceNat|trustCompiler"
        native = "native_decide|native"
        edge = "[^A-Za-z0-9_]"
    }
    {
        place = $1; file = place; sub(/:[0-9]+$/, "", file)
        line = $0; sub(/^[^\t]*\t/, "", line)
        test = file ~ tests
        text = " " line " "
        if (text ~ (edge "(" word ")" edge) || text ~ /(exact|apply|simp|simp_all|dsimp|rw|decide)\?/ ||
            text ~ /maxHeartbeats[ \t]+0[^0-9]/ || text ~ /[^A-Za-z0-9_]Fact[ \t]*\(/ ||
            (!test && text ~ (edge "(" native ")" edge))) print place
    }' "$work/code" |
while IFS= read -r place; do
    file=${place%:*}
    printf '%s\t%s\n' "$file" "$(sed -n "${place##*:}p" "$file" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
done | sort > "$work/hits"
{ grep -v '^#' "$allowlist" || true; } | { grep . || true; } | sort > "$work/allowed"
while IFS= read -r line; do fail "not on the allow-list: $line"; done < <(comm -23 "$work/hits" "$work/allowed")
while IFS= read -r line; do fail "stale allow-list entry: $line"; done < <(comm -13 "$work/hits" "$work/allowed")
echo "$(wc -l < "$work/hits") listed constructs in $(wc -l < "$work/files") files"

# The build, the lints and the kernel replay see only what the app imports, so
# a library module outside that closure would be unchecked.
echo '== every library module is reached from the app'
awk -F '\t' '
    { place = $1; sub(/:[0-9]+$/, "", place); line = $2 }
    line ~ /^(public |private |meta )*import / {
        sub(/^(public |private |meta )*import (all )?/, "", line); sub(/[ \t]+$/, "", line)
        print place "\t" line
    }' "$work/code" > "$work/imports"
awk -F '\t' '
    function module(path) {
        sub(/^packages\/[^\/]*\//, "", path); sub(/\.lean$/, "", path); gsub("/", ".", path)
        return path
    }
    NR == FNR { deps[module($1)] = deps[module($1)] " " $2; next }
    { file[module($1)] = $1 }
    END {
        queue[1] = "Main"; seen["Main"] = 1; last = 1
        for (i = 1; i <= last; i++) {
            n = split(deps[queue[i]], next_, " ")
            for (j = 1; j <= n; j++) if (!(next_[j] in seen)) { seen[next_[j]] = 1; queue[++last] = next_[j] }
        }
        for (m in file) if (!(m in seen)) print file[m]
    }' "$work/imports" "$work/files" | sort > "$work/unreached"
while IFS= read -r file; do
    [[ $file =~ $tests ]] || [[ $file == */lakefile.lean ]] || fail "not imported by the app: $file"
done < "$work/unreached"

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
    module=()
    [[ $package != cyberkrill ]] || module=(Cyberkrill)
    (cd "packages/$package" && lake lint --builtin-lint "${module[@]}") || fail "lint: $package"
done

# One replay from the app covers every module reached above, and core. The default
# bubblewrap sandbox binds only the package directory, so it cannot see the path
# dependencies; the sources here are our own.
echo '== kernel replay and axioms'
if (cd packages/cyberkrill && lake check --inadvisably-no-sandbox) > "$work/replay" 2>&1; then
    cat "$work/replay"
    grep -q 'kernel accepts' "$work/replay" || fail 'kernel replay: no verdict in the output'
else
    cat "$work/replay"
    fail 'kernel replay'
fi

[[ $failed == 0 ]] && echo 'proof bar: PASS'
exit "$failed"
