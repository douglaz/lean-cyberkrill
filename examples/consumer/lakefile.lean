/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL

/-! A project outside this repository's packages that uses the four pure libraries, as another
Lean project would. It needs no C library and no environment variable. -/

package consumer where
  version := v!"1.0.0-rc1"
  license := "MIT OR Apache-2.0"
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩, ⟨`warningAsError, true⟩]

require sha256 from ".." / ".." / "packages" / "sha256"
require bitcoin from ".." / ".." / "packages" / "bitcoin"
require lightning from ".." / ".." / "packages" / "lightning"
require «fedimint-invite» from ".." / ".." / "packages" / "fedimint-invite"

@[default_target]
lean_exe consumer where
  root := `Main
