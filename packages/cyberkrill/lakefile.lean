/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL

package cyberkrill where
  version := v!"1.2.0"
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
require «http-rust» from ".." / "http-rust"
require Cli from ".lake" / "packages" / "Cli"

/-- The private-file writer `Cyberkrill.PrivateOutput` calls is in http-rust's native library:
an executable links one Rust static library at most. -/
lean_lib Cyberkrill

@[default_target]
lean_exe cyberkrill where
  root := `Main

lean_lib CyberkrillTestSupport where
  globs := #[.submodules `CyberkrillTests]

/-- The Local suite needs `bitcoind`, `bitcoin-cli`, `bitcoin-augur-server`, `curl`, `setpriv`
and GNU coreutils on `PATH`. `lake test` builds it and never runs it.
Not a default target: `lake check` loads every default root at once, and each
executable root defines `main`. -/
lean_exe «cyberkrill-local-suite» where
  root := `CyberkrillTests.LocalSuite

/-- The Live suite: needs `bitcoind`, `bitcoin-cli` and GNU `timeout` on `PATH` and reaches the
public internet. `lake test` builds it and never runs it. -/
lean_exe «cyberkrill-live-suite» where
  root := `CyberkrillTests.LiveSuite

/-- The modules both suites import. Lake builds the suites side by side, and each would write these
modules' files while the other links them. Waiting here means both suites find them finished. -/
target suiteModules pkg : Unit := do
  for name in [`CyberkrillTests.Process, `CyberkrillTests.Regtest] do
    let some module := pkg.findModule? name | error s!"no module {name}"
    discard (← module.oExport.fetch).await
  return .nil

@[test_driver]
lean_exe CyberkrillTests where
  extraDepTargets := #[`cyberkrill, `suiteModules]
  needs := #[`@/«cyberkrill-local-suite»:exe, `@/«cyberkrill-live-suite»:exe]
