# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
{ pkgs, cyberkrillStatic, gmpStatic, leanMusl, lean4-cli, cargoDeps }:
let
  name = "cyberkrill-v${cyberkrillStatic.version}-x86_64-linux-static";
  inherit (pkgs) pkgsStatic;
  gcc = pkgsStatic.stdenv.cc.cc;
  musl = pkgsStatic.stdenv.cc.libc;
  rustc = pkgsStatic.buildPackages.rustc;
in
assert gmpStatic.version == "6.3.0";
assert (gmpStatic.patches or [ ]) == [ ];
pkgs.runCommand "${name}-release-bundle" {
  nativeBuildInputs = [ pkgs.gnutar pkgs.gzip pkgs.xz ];
  allowedReferences = [ ];
} ''
  umask 022
  bundle=${name}
  licenses="$bundle/licenses"
  third_party="$licenses/third-party"
  mkdir -p "$out" "$third_party"
  install -m755 ${cyberkrillStatic}/bin/cyberkrill "$out/$bundle"
  install -m755 "$out/$bundle" "$bundle/cyberkrill"
  install -m644 ${../LICENSE-MIT} "$bundle/LICENSE-MIT"
  install -m644 ${../LICENSE-APACHE} "$bundle/LICENSE-APACHE"
  install -m644 ${../THIRD-PARTY-NOTICES.md} "$bundle/THIRD-PARTY-NOTICES.md"
  install -m644 ${../docs/RELEASE-NOTICES.txt} "$bundle/RELEASE-NOTICES.txt"

  install -m644 ${gmpStatic.src} "$out/gmp-6.3.0.tar.xz"
  tar -xJOf "$out/gmp-6.3.0.tar.xz" gmp-6.3.0/COPYINGv3 > "$licenses/GPL-3.0.txt"
  tar -xJOf "$out/gmp-6.3.0.tar.xz" gmp-6.3.0/COPYING.LESSERv3 > "$licenses/LGPL-3.0.txt"

  mkdir -p "$third_party/gcc"
  tar -xOf ${gcc.src} gcc-${gcc.version}/COPYING3 > "$third_party/gcc/COPYING3"
  tar -xOf ${gcc.src} gcc-${gcc.version}/COPYING.RUNTIME > "$third_party/gcc/COPYING.RUNTIME"

  install -Dm644 ${leanMusl.unwrapped.src}/LICENSE "$third_party/lean/LICENSE"
  install -Dm644 ${leanMusl.mimallocSrc}/LICENSE "$third_party/mimalloc/LICENSE"
  install -Dm644 ${leanMusl.cadicalSrc}/LICENSE "$third_party/cadical/LICENSE"
  install -Dm644 ${lean4-cli}/LICENSE "$third_party/lean4-cli/LICENSE"
  install -Dm644 ${pkgsStatic.libuv.src}/LICENSE "$third_party/libuv/LICENSE"
  install -Dm644 ${pkgsStatic.libuv.src}/LICENSE-extra "$third_party/libuv/LICENSE-extra"
  awk '{ print } /\*\// { exit }' ${pkgsStatic.libuv.src}/include/uv/tree.h > "$third_party/libuv/LICENSE-tree"
  awk '{ print } /\*\// { exit }' ${pkgsStatic.libuv.src}/src/inet.c > "$third_party/libuv/LICENSE-inet"
  tar -xzOf ${musl.src} musl-${musl.version}/COPYRIGHT > "$third_party/COPYRIGHT-musl"
  rust_root=rustc-${rustc.version}-src
  tar -xzf ${rustc.src} "$rust_root/LICENSE-MIT" "$rust_root/LICENSE-APACHE" \
    "$rust_root/library/compiler-builtins/LICENSE.txt"
  install -Dm644 "$rust_root/LICENSE-MIT" "$third_party/rust/LICENSE-MIT"
  install -Dm644 "$rust_root/LICENSE-APACHE" "$third_party/rust/LICENSE-APACHE"
  install -Dm644 "$rust_root/library/compiler-builtins/LICENSE.txt" "$third_party/rust/LICENSE-compiler-builtins"
  install -Dm644 ${../packages/sha256/Sha256/LICENSE-MIT} "$third_party/lean4-hash/LICENSE-MIT"
  install -m644 ${../packages/bitcoin/Bitcoin/LICENSE-miniscript} "$third_party/LICENSE-miniscript"
  install -m644 ${../packages/bitcoin/Bitcoin/LICENSE-bip39} "$third_party/LICENSE-bip39"
  install -m644 ${../packages/bitcoin/Bitcoin/LICENSE-bips} "$third_party/LICENSE-bips"
  install -m644 ${../packages/bitcoin/Bitcoin/LICENSE-bitcoin-core} "$third_party/LICENSE-bitcoin-core"
  install -m644 ${../packages/bitcoin/Bitcoin/LICENSE-psbt-bips} "$third_party/LICENSE-psbt-bips"
  install -m644 ${../packages/fedimint-invite/FedimintInvite/LICENSE-fedimint} "$third_party/LICENSE-fedimint"
  install -m644 ${../packages/secp256k1/LICENSE-bip340} "$third_party/LICENSE-bip340"

  # Use the crate sources from the build's Cargo.lock. Windows crates do not contribute to this binary.
  shopt -s nullglob
  for crate in ${cargoDeps}/*/; do
    crate_name=$(basename "$crate")
    case "$crate_name" in windows-*) continue ;; windows_*) continue ;; esac
    notices=("$crate"{LICENSE*,COPYRIGHT*,NOTICE*})
    for notice in "''${notices[@]}"; do
      install -Dm644 "$notice" "$third_party/crates/$crate_name/$(basename "$notice")"
    done
  done

  tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf "$bundle.tar" "$bundle"
  gzip -n -c "$bundle.tar" > "$out/$bundle.tar.gz"
  cd "$out"
  sha256sum "$bundle" "$bundle.tar.gz" gmp-6.3.0.tar.xz > SHA256SUMS
  sha256sum -c SHA256SUMS
''
