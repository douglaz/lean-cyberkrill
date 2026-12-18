/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

/-- Amount syntax is settled before any quote is requested: a refused fiat spelling
and every Bitcoin spelling leave the price service untouched. -/
def fiatBoundaries : IO Unit := do
  let calls ← IO.mkRef (0 : Nat)
  let services := { productionServices with price := fun _ _ => do
    calls.modify (· + 1)
    throw (IO.userError "unexpected price request") }
  for input in ["+1USD", "-1USD", ".5USD", "5.USD", "1,23USD", "-bad1usd", "1.2.3USD"] do
    let (status, out, err) ← runCase services ["convert-amount", "--", input]
    check s!"invalid fiat before fetch {input}" (status == 1 && out.isEmpty && !err.isEmpty)
  for input in [".5", "5.", "+5msat", "+0.5btc", "+0.5", "-0", "-0.0btc", "-0.000sat", "0.5000sat"] do
    let (status, out, err) ← runCase services ["convert-amount", "--", input]
    check s!"Bitcoin spelling without fetch {input}" (status == 0 && !out.isEmpty && err.isEmpty)
  check "amount syntax never requests a price" ((← calls.get) == 0)
  IO.println "fiat boundaries: 7 refusals and 9 Bitcoin spellings without a price request"

end CyberkrillTests
