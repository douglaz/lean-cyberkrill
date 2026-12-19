# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The `cyberkrill` binary linked statically against musl, for the v1 release (plan.md section 3,
# "Static musl release task"). `nix build .#cyberkrill-static` builds it; it is a package and not
# a check, so `nix flake check` never builds it.
#
# Lake builds the app with the musl toolchain (./lean-musl.nix) and its `musl-static-cc` as
# LEAN_CC. LCK_NATIVE_LIB_DIR points the secp256k1 and http-rust lakefiles at the musl build of
# the repository's Rust libraries (`lckNative`, the flake's lck-native-static: k256 for the curve,
# ureq, rustls and ring for HTTP(S)); with both packages in the workspace they both name
# liblck_native.a, the one Rust static library on the link line. No C curve, HTTP or TLS library
# is on it. The toolchain's own link flags still end in `-lssl -lcrypto`, and `musl-static-cc`
# keeps a static OpenSSL on the search path so they resolve; the link takes no member from either.
# The build prints the link line and the archives the link took members from, requires members
# of liblck_native.a and exactly 12 archives, refuses a member of libsecp256k1, the other two Rust
# archives, OpenSSL, libcurl or libcurl's former dependencies and any glibc path, checks the
# binary (scripts/check-native-deps.sh --static), and runs it once.
#
# The libraries come from nixpkgs' pkgsStatic: musl, built static. Nix store paths compiled into
# them as text (the path of Lean's header in assertion messages, for one) are blanked with
# nuke-refs: the binary refers to no store path, so it runs where there is no /nix.
{ pkgs, leanMusl, lean4-cli, lckNative, src, version }:
let
  glibcOut = builtins.unsafeDiscardStringContext (toString pkgs.stdenv.cc.libc);
  glibcStaticOut = builtins.unsafeDiscardStringContext (toString pkgs.stdenv.cc.libc.static);
  # Archives no member may come from: libsecp256k1, the two single-package Rust archives, OpenSSL,
  # and libcurl with every library it used to bring.
  refused = "secp256k1|lck_secp|lck_http|ssl|crypto|curl|idn2|unistring|nghttp2|nghttp3|ngtcp2[a-z_]*|ssh2|psl|zstd|brotli[a-z]*|z";
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "cyberkrill-static";
  inherit version src;

  nativeBuildInputs = [ leanMusl pkgs.nukeReferences pkgs.file pkgs.binutils pkgs.glibc.bin ];

  LEAN_CC = "${leanMusl}/bin/musl-static-cc";
  LCK_NATIVE_LIB_DIR = "${lckNative}/lib";

  # Nothing at run time: no glibc, no musl, no store path at all.
  allowedReferences = [ ];
  # The binary is installed as linked, symbols included: the native dependency check reads them.
  dontFixup = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    export LEAN_NUM_THREADS=$NIX_BUILD_CORES

    mkdir -p packages/cyberkrill/.lake/packages
    cp -r ${lean4-cli} packages/cyberkrill/.lake/packages/Cli
    chmod -R u+w packages/cyberkrill/.lake/packages/Cli
    (cd packages/cyberkrill && lake build --wfail cyberkrill)

    bin=packages/cyberkrill/.lake/build/bin/cyberkrill
    echo "Static link line: $LEAN_CC -o $bin @$bin.rsp, where $bin.rsp holds, the Lean module objects aside:"
    tr -d '"' < "$bin.rsp" | grep -vE '\.c\.o(\.export)?$'
    # The same link again, printing each archive member it takes. It must give the same bytes.
    "$LEAN_CC" -o "$TMPDIR/relinked" "@$bin.rsp" -Wl,--trace,--trace > "$TMPDIR/trace"
    cmp "$bin" "$TMPDIR/relinked"
    # Each member as "archive<TAB>member", from ld's "(archive)member" and "archive(member)" forms.
    awk '
      match($0, /^\([^)]*\.a\)/) { print substr($0, 2, RLENGTH - 2) "\t" substr($0, RLENGTH + 1); next }
      match($0, /\.a\(/) { print substr($0, 1, RSTART + 1) "\t" substr($0, RSTART + 3) }
    ' "$TMPDIR/trace" | sed 's/)$//' > "$TMPDIR/members"
    echo "Archives the static link took members from, with the number of members:"
    cut -f1 "$TMPDIR/members" | sort | uniq -c
    cut -f1 "$TMPDIR/members" | sort -u > "$TMPDIR/archives"
    grep -q '/liblck_native\.a$' "$TMPDIR/archives" || { echo "no member of liblck_native.a was linked" >&2; exit 1; }
    count=$(wc -l < "$TMPDIR/archives")
    [ "$count" = 12 ] || { echo "the static link took members from $count archives, not 12" >&2; exit 1; }
    if grep -Eq '(^|/)lib(${refused})\.a$' "$TMPDIR/archives"; then
      echo "the static link took members from libsecp256k1, a single-package Rust archive, OpenSSL, libcurl or a former libcurl dependency:" >&2
      awk -F '\t' '$1 ~ /(^|\/)lib(${refused})\.a$/' "$TMPDIR/members" >&2
      exit 1
    fi
    echo "Members from libsecp256k1, liblck_secp.a, liblck_http.a, OpenSSL, libcurl and its former dependencies: none"
    if grep -Eq '(/nix/store/[^/[:space:]]*-glibc-|${glibcOut}|${glibcStaticOut})' "$TMPDIR/trace"; then
      echo "glibc path appeared in static link trace:" >&2
      grep -E '(/nix/store/[^/[:space:]]*-glibc-|${glibcOut}|${glibcStaticOut})' "$TMPDIR/trace" >&2
      exit 1
    fi
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 packages/cyberkrill/.lake/build/bin/cyberkrill $out/bin/cyberkrill
    nuke-refs $out/bin/cyberkrill
    bash scripts/check-native-deps.sh --static $out/bin/cyberkrill
    $out/bin/cyberkrill version
    runHook postInstall
  '';

  meta = {
    description = "The cyberkrill command-line tool, statically linked against musl";
    platforms = [ "x86_64-linux" ];
    mainProgram = "cyberkrill";
  };
}
