/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL

package «fedimint-invite» where
  version := v!"1.1.0"
  description := "Fedimint invite codes and ecash"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

require bitcoin from ".." / "bitcoin"

@[default_target]
lean_lib FedimintInvite

lean_lib FedimintInviteTestSupport where
  roots := #[`FedimintInviteTests.Runtime, `FedimintInviteTests.Ecash]

@[test_driver]
lean_exe FedimintInviteTests
