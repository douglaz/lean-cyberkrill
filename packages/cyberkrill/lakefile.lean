/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL

package cyberkrill where
  version := v!"0.1.0"
  description := "cyberkrill command-line tool"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

require sha256 from ".." / "sha256"
require secp256k1 from ".." / "secp256k1"
require bitcoin from ".." / "bitcoin"
require lightning from ".." / "lightning"
require «fedimint-invite» from ".." / "fedimint-invite"
require «http-curl» from ".." / "http-curl"
require Cli from ".lake" / "packages" / "Cli"

target privateOutputShim (pkg) : System.FilePath := do
  let src ← inputFile (pkg.dir / "private_output.c") true
  buildO (pkg.buildDir / "c" / "private_output.o") src
    #["-I", (← getLeanIncludeDir).toString] #["-fPIC", "-Wall", "-Wextra", "-Werror"] (← getLeanCc)

lean_lib Cyberkrill where
  moreLinkObjs := #[privateOutputShim]

@[default_target]
lean_exe cyberkrill where
  root := `Main

lean_exe linkspike where
  root := `LinkSpike

lean_lib CyberkrillTestSupport where
  globs := #[.submodules `CyberkrillTests]

/-- The Local suite: needs `bitcoind`, `bitcoin-cli`, and GNU coreutils on `PATH`. `lake test` builds it and
never runs it. Not a default target: `lake check` loads every default root at once, and each
executable root defines `main`. -/
lean_exe «cyberkrill-local-suite» where
  root := `CyberkrillTests.LocalSuite

/-- The Live suite: needs `bitcoind`, `bitcoin-cli` and GNU `timeout` on `PATH` and reaches the
public internet. `lake test` builds it and never runs it. -/
lean_exe «cyberkrill-live-suite» where
  root := `CyberkrillTests.LiveSuite

@[test_driver]
lean_exe CyberkrillTests where
  extraDepTargets := #[`cyberkrill]
  needs := #[`@/«cyberkrill-local-suite»:exe, `@/«cyberkrill-live-suite»:exe]
