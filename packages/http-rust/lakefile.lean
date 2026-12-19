/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL
open System (FilePath)

package «http-rust» where
  version := v!"0.1.0"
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

/-- `liblck_http.a`, the static library `rust/` builds, from `HTTP_RUST_LIB_DIR`. Its hash is
part of the trace, so a rebuilt library relinks every executable. -/
target rustLib : Dynlib := do
  let some dir ← IO.getEnv "HTTP_RUST_LIB_DIR"
    | error "HTTP_RUST_LIB_DIR is missing; build inside nix develop"
  let path := FilePath.mk dir / "liblck_http.a"
  unless ← path.pathExists do
    error s!"the Rust static library is missing: {path}"
  return (← inputBinFile path).map fun path => { name := "lck_http", path }

@[default_target]
lean_lib HttpRust where
  moreLinkObjs := #[ffiShim]
  moreLinkLibs := #[rustLib]

@[test_driver]
lean_exe HttpRustTests

lean_lib HttpRustTestSupport
