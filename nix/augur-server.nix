# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
{ pkgs, src }:
pkgs.rustPlatform.buildRustPackage {
  pname = "bitcoin-augur-server";
  inherit src;
  version = (pkgs.lib.importTOML (src + "/Cargo.toml")).workspace.package.version;
  cargoLock.lockFile = src + "/Cargo.lock";
  cargoBuildFlags = [ "-p" "bitcoin-augur-server" "--bin" "bitcoin-augur-server" ];
  # The Local suite exercises the native server. The release's static linking
  # and link-time optimization are unnecessary for this build.
  CARGO_PROFILE_RELEASE_LTO = "false";
  CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
  CARGO_PROFILE_RELEASE_OPT_LEVEL = "1";
  doCheck = false;
}
