/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL
open System (FilePath)

package «http-curl» where
  version := v!"0.1.0"
  description := "HTTP(S) client over libcurl"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

target curlShim (pkg) : FilePath := do
  let src ← inputFile (pkg.dir / "link_shim.c") true
  buildO (pkg.buildDir / "c" / "link_shim.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-fPIC"] (← getLeanCc)

/-- The archives a static libcurl needs after it on the link line, from `CURL_STATIC_DEPS`: their
paths, space-separated, in link order. OpenSSL is not among them: the toolchain's own
`-lssl -lcrypto` come last on the line and resolve to the one static OpenSSL. -/
def curlStaticDeps : FetchM (Array Dynlib) := do
  let some list ← IO.getEnv "CURL_STATIC_DEPS"
    | error "CURL_STATIC_DEPS is missing; STATIC_LINK=1 needs libcurl's static dependencies"
  (list.splitOn " ").filter (!·.isEmpty) |>.toArray.mapM fun entry => do
    let path := FilePath.mk entry
    let some stem := path.fileStem | error s!"not an archive path: {entry}"
    unless path.extension == some "a" && stem.startsWith "lib" && (← path.pathExists) do
      error s!"not an existing lib<name>.a archive: {entry}"
    return { name := (stem.drop 3).toString, path }

/-- The shared library, or with `STATIC_LINK=1` the static archive in the same directory and the
archives it needs, as the static build (`nix build .#cyberkrill-static`) links them. -/
target curlLib : Dynlib := do
  let some dir ← IO.getEnv "CURL_LIB_DIR"
    | error "CURL_LIB_DIR is missing; build inside nix develop"
  let static := (← IO.getEnv "STATIC_LINK") == some "1"
  let path := System.FilePath.mk dir / (if static then "libcurl.a" else "libcurl.so")
  unless ← path.pathExists do
    error s!"libcurl is missing: {path}"
  let deps ← if static then curlStaticDeps else pure #[]
  return Job.pure { name := "curl", path, deps }

-- Positive OpenSSL reference, linked with Lake's real executable-link machinery.
target opensslFixtureO (pkg) : FilePath := do
  let src ← inputFile (pkg.dir / "test" / "openssl_fixture.c") true
  buildO (pkg.buildDir / "c" / "openssl_fixture.o") src #[] #[] (← getLeanCc)

target opensslTwin (pkg) : FilePath := do
  buildLeanExe (pkg.binDir / "openssl-twin")
    #[← opensslFixtureO.fetch] #[← curlLib.fetch]

@[default_target]
lean_lib HttpCurl where
  moreLinkObjs := #[curlShim]
  moreLinkLibs := #[curlLib]

@[test_driver]
lean_exe HttpCurlTests

lean_lib HttpCurlTestSupport
