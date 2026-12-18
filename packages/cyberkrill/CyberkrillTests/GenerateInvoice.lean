/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

def generateInvoiceOrdering : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let service := { productionServices with
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      throw (IO.userError "synthetic open failure")
    price := fun _ _ => do
      events.modify (· ++ ["price"])
      throw (IO.userError "unexpected price request")
    lnurlRequest := fun _ => do
      events.modify (· ++ ["network"])
      throw (IO.userError "unexpected network request") }
  for amount in ["invalid", "1USD", "1sat"] do
    events.set []
    let (status, out, err) ← runCase service ["ln-generate-invoice", "user@127.0.0.1:19443", amount, "-o", "unused"]
    check "LNURL output open precedence" (status == 1 && out.isEmpty && err.startsWith "outputFailure:")
    check "LNURL no action before writer" ((← events.get) == ["open"])
  IO.println "LNURL injected writer ordering: 3/3"

end CyberkrillTests
