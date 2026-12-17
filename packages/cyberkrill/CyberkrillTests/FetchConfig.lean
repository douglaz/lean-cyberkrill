/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

def fetchConfigOrdering : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      throw (IO.userError "synthetic open failure")
    configRequest := fun _ => do
      events.modify (· ++ ["network"])
      throw (IO.userError "unexpected network request") }
  let (status, out, err) ← runCase services ["fm-fetch-config", "malformed", "-o", "unused"]
  check "config writer before invite decode" (status == 1 && out.isEmpty && err.startsWith "outputFailure:")
  check "config no action before writer" ((← events.get) == ["open"])
  IO.println "config injected ordering: 2/2"

end CyberkrillTests
