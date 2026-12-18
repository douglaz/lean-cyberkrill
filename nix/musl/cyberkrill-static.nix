# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The `cyberkrill` binary linked statically against musl, for the v1 release (plan.md section 3,
# "Static musl release task"). `nix build .#cyberkrill-static` builds it; it is a package and not
# a check, so `nix flake check` never builds it.
#
# Lake builds the app with the musl toolchain (./lean-musl.nix) and its `musl-static-cc` as
# LEAN_CC. `STATIC_LINK=1` makes the secp256k1 and http-curl lakefiles name the static archives
# of libsecp256k1 and libcurl, and libcurl's own dependencies, from `CURL_STATIC_DEPS`. OpenSSL is
# not among those: the toolchain's link flags end in `-lssl -lcrypto`, and `musl-static-cc` puts
# exactly one static OpenSSL on the search path, the one libcurl was built against. The build
# prints the link line and the archives the link took members from, checks that the binary holds
# exactly one OpenSSL (scripts/check-one-openssl.sh --static), and runs it once.
#
# The libraries come from nixpkgs' pkgsStatic: musl, built static. Nix store paths compiled into
# them as text (OpenSSL's configuration directory, the public suffix list's source path, the
# path of Lean's header in assertion messages) are blanked with nuke-refs: the binary refers to
# no store path, so it runs where there is no /nix.
{ pkgs, leanMusl, lean4-cli, src, version }:
let
  inherit (pkgs) lib;
  s = pkgs.pkgsStatic;
  opensslLibDir = "${lib.getLib s.openssl}/lib";
  glibcOut = builtins.unsafeDiscardStringContext (toString pkgs.stdenv.cc.libc);
  glibcStaticOut = builtins.unsafeDiscardStringContext (toString pkgs.stdenv.cc.libc.static);

  # libcurl's dependencies, the libraries `pkg-config --static --libs libcurl` names besides
  # OpenSSL and libc, in link order: each archive comes after every archive that uses it.
  curlDeps = [
    { name = "nghttp3"; pkg = s.nghttp3; }
    { name = "ngtcp2_crypto_ossl"; pkg = s.ngtcp2; }
    { name = "ngtcp2"; pkg = s.ngtcp2; }
    { name = "nghttp2"; pkg = s.nghttp2; }
    { name = "ssh2"; pkg = s.libssh2; }
    { name = "psl"; pkg = s.libpsl; }
    { name = "idn2"; pkg = s.libidn2; }
    { name = "unistring"; pkg = s.libunistring; }
    { name = "zstd"; pkg = s.zstd; }
    { name = "brotlidec"; pkg = s.brotli; }
    { name = "brotlicommon"; pkg = s.brotli; }
    { name = "z"; pkg = s.zlib; }
  ];
  archive = dep: "${lib.getLib dep.pkg}/lib/lib${dep.name}.a";
in
# The static OpenSSL the toolchain links is pkgsStatic's, the one libcurl is built against.
assert builtins.elem opensslLibDir leanMusl.passthru.staticLibDirs;
pkgs.stdenvNoCC.mkDerivation {
  pname = "cyberkrill-static";
  inherit version src;

  nativeBuildInputs = [
    leanMusl pkgs.pkg-config-unwrapped pkgs.nukeReferences pkgs.file pkgs.binutils pkgs.glibc.bin
  ];

  LEAN_CC = "${leanMusl}/bin/musl-static-cc";
  STATIC_LINK = "1";
  SECP256K1_LIB_DIR = "${lib.getLib s.secp256k1}/lib";
  CURL_LIB_DIR = "${lib.getLib s.curl}/lib";
  CURL_STATIC_DEPS = toString (map archive curlDeps);
  # The headers the C shims include; the Lean header comes from the toolchain.
  C_INCLUDE_PATH = lib.makeSearchPath "include" [ (lib.getDev s.curl) (lib.getDev s.secp256k1) ];

  # Nothing at run time: no glibc, no musl, no store path at all.
  allowedReferences = [ ];
  # The binary is installed as linked, symbols included: the OpenSSL check reads them.
  dontFixup = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    export LEAN_NUM_THREADS=$NIX_BUILD_CORES

    # libcurl's pkg-config file, read through every package it propagates.
    pkgConfigPath() {
      local dir
      [ -z "''${seen[$1]:-}" ] || return 0
      seen[$1]=1
      for dir in "$1/lib/pkgconfig" "$1/share/pkgconfig"; do
        [ -d "$dir" ] && PKG_CONFIG_PATH="''${PKG_CONFIG_PATH:+$PKG_CONFIG_PATH:}$dir"
      done
      if [ -f "$1/nix-support/propagated-build-inputs" ]; then
        for dir in $(cat "$1/nix-support/propagated-build-inputs"); do pkgConfigPath "$dir"; done
      fi
    }
    declare -A seen=()
    PKG_CONFIG_PATH=
    pkgConfigPath ${lib.getDev s.curl}
    export PKG_CONFIG_PATH

    # CURL_STATIC_DEPS names exactly the libraries pkg-config names, OpenSSL and libc aside.
    named=$(pkg-config --static --libs-only-l libcurl | tr ' ' '\n' | sed -n 's/^-l//p' \
      | grep -vxE 'curl|ssl|crypto|dl|m' | sort -u)
    listed=$(for a in $CURL_STATIC_DEPS; do b=$(basename "$a" .a); echo "''${b#lib}"; done | sort -u)
    if [ "$named" != "$listed" ]; then
      echo "CURL_STATIC_DEPS and pkg-config disagree:" >&2
      diff <(echo "$named") <(echo "$listed") >&2 || true
      exit 1
    fi
    # The only OpenSSL on libcurl's search path is the toolchain's static one.
    for dir in $(pkg-config --static --libs-only-L libcurl | tr ' ' '\n' | sed -n 's/^-L//p'); do
      if [ -e "$dir/libssl.a" ] || [ -e "$dir/libcrypto.a" ]; then
        [ "$dir" = ${opensslLibDir} ] || { echo "libcurl names another OpenSSL: $dir" >&2; exit 1; }
      fi
    done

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
    echo "Archives the static link took members from, with the number of members:"
    sed -n 's/^(\([^)]*\.a\)).*/\1/p' "$TMPDIR/trace" | sort | uniq -c
    all_archives=$(awk '
      {
        for (i = 1; i <= NF; i++) {
          tok = $i
          if (substr(tok, 1, 1) == "(") {
            c = index(tok, ")")
            if (c > 2) tok = substr(tok, 2, c - 2)
            else continue
          } else {
            p = index(tok, "(")
            if (p > 1) tok = substr(tok, 1, p - 1)
          }
          if (tok ~ /\.a$/) print tok
        }
      }
    ' "$TMPDIR/trace" | sort -u)
    openssl_archives=$(printf '%s\n' "$all_archives" | grep -E '(^|/)lib(ssl|crypto)\.a$' || true)
    expected_openssl=$(printf '%s\n%s\n' "${opensslLibDir}/libcrypto.a" "${opensslLibDir}/libssl.a" | sort)
    if [ "$openssl_archives" != "$expected_openssl" ]; then
      echo "unexpected OpenSSL archives in link trace:" >&2
      printf '%s\n' "$openssl_archives" >&2
      echo "expected:" >&2
      printf '%s\n' "$expected_openssl" >&2
      exit 1
    fi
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
    bash scripts/check-one-openssl.sh --static $out/bin/cyberkrill ${s.openssl.version}
    $out/bin/cyberkrill version
    runHook postInstall
  '';

  passthru.opensslVersion = s.openssl.version;

  meta = {
    description = "The cyberkrill command-line tool, statically linked against musl";
    platforms = [ "x86_64-linux" ];
    mainProgram = "cyberkrill";
  };
}
