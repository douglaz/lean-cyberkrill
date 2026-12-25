/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

/-- `decode-uri` accepts destinations only when at least one network fits all of them. The addresses
are BIP 173 and BIP 350 Published vectors, the offers and the invoice are BOLT ones. -/
def paymentLinkNetworks : IO Unit := do
  let offers ← getOk "BOLT 12 offers" ((← load "../lightning/test-data/offers-test.json").getArr?)
  let offer := fun name => do
    let some row := offers.find? (fun j => (j.getObjValAs? String "description").toOption == some name)
      | throw (IO.userError s!"assertion failed: BOLT 12 {name}")
    text row "bolt12"
  let mainOffer ← text offers[0]! "bolt12"
  let testOffer ← offer "for testnet"
  let bolt11 ← load "../lightning/test-data/bolt11.json"
  let rows ← getOk "BOLT n fields" (bolt11.getObjValAs? (Array Json) "nfields")
  let invoice ← text rows[0]! "invoice"
  let main := "BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4"
  let test := "tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7"
  for (uri, network, networks) in [
      (s!"bitcoin:{main}?lno={mainOffer}&lightning={invoice}", toJson "bitcoin", ["bitcoin"]),
      (s!"bitcoin:{test}", Json.null, ["testnet", "testnet4", "signet"]),
      (s!"bitcoin:{test}?lno={testOffer}", toJson "testnet", ["testnet"])] do
    let (code, out, err) ← runCase productionServices ["decode-uri", uri]
    let json ← getOk "payment link JSON" (Json.parse out)
    check s!"payment link {uri}" (code == 0 && err.isEmpty &&
      json.getObjValD "network" == network &&
      json.getObjValD "networks" == toJson networks)
  for (uri, key) in [
      (s!"bitcoin:{main}?tb={test}", "tb"), (s!"bitcoin:{main}?lno={testOffer}", "lno"),
      (s!"bitcoin:{test}?lno={mainOffer}", "lno"), (s!"bitcoin:{test}?lightning={invoice}", "lightning"),
      (s!"bitcoin:?lightning={invoice}&lno={testOffer}", "lno")] do
    let (code, out, err) ← runCase productionServices ["decode-uri", uri]
    check s!"payment link refusal {uri}" (code == 1 && out.isEmpty &&
      err.startsWith s!"network mismatch for {key}:")

end CyberkrillTests
