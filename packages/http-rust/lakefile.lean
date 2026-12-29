/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL
open System (FilePath)

package «http-rust» where
  version := v!"1.8.1"
  description := "HTTP(S) client over Rust's ureq and rustls"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

/-- The marshalling shim between Lean objects and the Rust functions. -/
target ffiShim (pkg) : FilePath := do
  let src ← inputFile (pkg.dir / "lean_ffi.c") true
  buildO (pkg.buildDir / "c" / "lean_ffi.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-fPIC", "-Wall", "-Wextra", "-Werror"] (← getLeanCc)

/-- The Rust static library, from `LCK_NATIVE_LIB_DIR`: `liblck_http.a`, or `liblck_native.a`
when the Lake workspace also holds secp256k1. An executable links one Rust static library at most,
so a build with both packages takes the archive that carries both (secp256k1's lakefile picks the
same one). Its hash is part of the trace, so a rebuilt library relinks every executable. -/
target rustLib : Dynlib := do
  let dir ← match ← IO.getEnv "LCK_NATIVE_LIB_DIR" with
    | some d => pure d
    | none => match ← IO.getEnv "HTTP_RUST_LIB_DIR" with
      | some d => pure d
      | none => error "LCK_NATIVE_LIB_DIR (or HTTP_RUST_LIB_DIR) is missing; build inside nix develop"
  let name := if (← findPackageByName? `secp256k1).isSome then "lck_native" else "lck_http"
  let path := FilePath.mk dir / s!"lib{name}.a"
  unless ← path.pathExists do
    error s!"the Rust static library is missing: {path}"
  return (← inputBinFile path).map fun path => { name, path }

@[default_target]
lean_lib HttpRust where
  moreLinkObjs := #[ffiShim]
  moreLinkLibs := #[rustLib]

/-- Keeps OpenSSL out of an executable; see the C file. It is for executables only: a program that
builds on a library here may use OpenSSL. -/
target noOpenssl (pkg) : FilePath := do
  let src ← inputFile (pkg.dir / ".." / "no_openssl.c") true
  buildO (pkg.buildDir / "c" / "no_openssl.o") src #[] #["-fPIC", "-Wall", "-Wextra", "-Werror"]
    (← getLeanCc)

@[test_driver]
lean_exe HttpRustTests where
  moreLinkObjs := #[noOpenssl]

lean_lib HttpRustTestSupport
