/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL
open System (FilePath)

package secp256k1 where
  version := v!"1.0.0-rc1"
  description := "secp256k1 over Rust's k256: pubkey parsing, ECDSA verify, recovery and signing"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

/-- The marshalling shim between Lean objects and the Rust functions. -/
target secpShim (pkg) : FilePath := do
  let src ← inputFile (pkg.dir / "link_shim.c") true
  buildO (pkg.buildDir / "c" / "link_shim.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-fPIC", "-Wall", "-Wextra", "-Werror"] (← getLeanCc)

/-- The Rust static library, from `LCK_NATIVE_LIB_DIR`: `liblck_secp.a`, or `liblck_native.a`
when the Lake workspace also holds http-rust. An executable links one Rust static library at most,
so a build with both packages takes the archive that carries both (http-rust's lakefile picks the
same one). Its hash is part of the trace, so a rebuilt library relinks every executable. -/
target rustLib : Dynlib := do
  let some dir ← IO.getEnv "LCK_NATIVE_LIB_DIR"
    | error "LCK_NATIVE_LIB_DIR is missing; build inside nix develop"
  let name := if (← findPackageByName? `«http-rust»).isSome then "lck_native" else "lck_secp"
  let path := FilePath.mk dir / s!"lib{name}.a"
  unless ← path.pathExists do
    error s!"the Rust static library is missing: {path}"
  return (← inputBinFile path).map fun path => { name, path }

@[default_target]
lean_lib Secp256k1 where
  moreLinkObjs := #[secpShim]
  moreLinkLibs := #[rustLib]

@[test_driver]
lean_exe Secp256k1Tests
