/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import LightningTests.Bolt11
import LightningTests.Bolt12
import LightningTests.Lnurl

def main : IO Unit := do
  LightningTests.Bolt11.run
  LightningTests.Bolt12.run
  LightningTests.Lnurl.run
