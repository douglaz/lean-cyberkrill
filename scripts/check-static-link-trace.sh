#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
set -euo pipefail
export LC_ALL=C

[[ $# == 2 ]] || { echo "usage: check-static-link-trace.sh <trace> <toolchain OpenSSL lib directory>" >&2; exit 2; }
trace=$1
openssl_dir=$2
legacy='lib(secp256k1|lck_http|lck_secp|curl|idn2|unistring|nghttp[^/[:space:]()]*|ngtcp2[^/[:space:]()]*|ssh2|psl|zstd|brotli[^/[:space:]()]*|z)[.]a'
openssl='lib(ssl|crypto)[.]a'

# Each extracted member as "archive<TAB>member", in either of GNU ld's trace formats.
members=$(awk '
    match($0, /^\([^)]*\.a\)/) {
        print substr($0, 2, RLENGTH - 2) "\t" substr($0, RLENGTH + 1)
        next
    }
    match($0, /\.a\(/) {
        member = substr($0, RSTART + 3)
        sub(/\)$/, "", member)
        print substr($0, 1, RSTART + 1) "\t" member
    }
' "$trace")
echo "Archives the static link took members from, with the number of members:"
cut -f1 <<<"$members" | sort | uniq -c
if grep -E "(^|/)($legacy|$openssl)"$'\t' <<<"$members" >&2; then
    echo "forbidden archive member in static link trace" >&2
    exit 1
fi
archives=$(cut -f1 <<<"$members" | sort -u)
grep -Eq '(^|/)liblck_native\.a$' <<<"$archives" ||
    { echo "no member of liblck_native.a was linked" >&2; exit 1; }
count=$(awk 'NF {n++} END {print n+0}' <<<"$archives")
[[ $count == 12 ]] ||
    { echo "the static link took members from $count archives, expected 12" >&2; exit 1; }

# Lean's -lssl and -lcrypto resolve to these two paths. GNU ld prints both bare paths
# even with zero members extracted. Every other mention of a denied archive fails.
raw_legacy="(^|[/[:space:]()])$legacy([[:space:]()]|$)"
raw_openssl="(^|[/[:space:]()])$openssl([[:space:]()]|$)"
awk -v legacy="$raw_legacy" -v openssl="$raw_openssl" -v dir="$openssl_dir" '
    $0 == dir "/libssl.a" || $0 == dir "/libcrypto.a" {
        print "Unused toolchain archive: " $0
        next
    }
    $0 ~ legacy || $0 ~ openssl {
        print "forbidden archive in raw static link trace: " $0 > "/dev/stderr"
        failed = 1
    }
    END { exit failed }
' "$trace"
echo "Forbidden archive members: 0"
