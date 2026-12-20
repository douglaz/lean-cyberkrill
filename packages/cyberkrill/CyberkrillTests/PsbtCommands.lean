/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill

def psbtBoundaries : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let base := { productionServices with
    price := fun _ _ => throw (IO.userError "unexpected price request")
    coreClient := fun _ => do events.modify (· ++ ["client"]); throw (IO.userError "unexpected Core client")
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      return fun _ => events.modify (· ++ ["json"])
    readFile := fun _ => throw (IO.userError "unexpected read")
    psbt := fun _ _ _ => throw (IO.userError "unexpected RPC") }
  for command in ["onchain-create-psbt", "onchain-create-funded-psbt"] do
    let common := [command, "--inputs", "synthetic:0", "--outputs", "destination:2sats,destination:1sat", "-o", "output"]
    for extra in [["--network", "bad"], ["--wallet-file", "unread"],
        ["--descriptor", "ignored", "--bitcoin-dir", "unused"]] do
      events.set []
      let (status, _, _) ← runCase base (common ++ extra)
      check "PSBT early truncate before execution refusal" (status == 1 && (← events.get) == ["open"])
      events.set []
      let services := { base with openOrdinaryFile := fun _ => do
        events.modify (· ++ ["open"]); throw (IO.userError "private-sentinel") }
      let (status, _, err) ← runCase services (common ++ extra)
      check "PSBT writer failure precedence" (status == 1 && err == "outputFailure: Cannot write output\n" &&
        (← events.get) == ["open"])
    for (outputs, error) in [
        ("destination:1,234.5e2USD", "invalidOutputs:"),
        ("destination:1msat,other:123,45,678INR", "wholeSatRequired:"),
        ("destination:1msat,other:1e5USD", "wholeSatRequired:"),
        ("destination:1e5USD,broken", "invalidOutputs:"),
        ("destination:123,45,678INR,broken", "invalidOutputs:"),
        ("destination:1e500USD", "invalidFiat:"),
        ("destination:1eUSD", "invalidNumber:"),
        ("destination:+1USD", "invalidFiat:"),
        ("destination:.5USD", "invalidFiat:"),
        ("destination:1.USD", "invalidFiat:"),
        ("destination:1,23USD", "invalidFiat:"),
        ("destination:1234,56,789INR", "invalidFiat:"),
        ("destination:1e5btc", "invalidNumber:")] do
      events.set []
      let (status, out, err) ← runCase base [command, "--inputs", "synthetic:0", "--outputs", outputs, "-o", "output"]
      check ("PSBT fiat classification/precedence " ++ outputs) (status == 1 && out.isEmpty && err.startsWith error &&
        (← events.get) == ["open"])
    for flags in [["--fee-rate", "0.00000001"], ["--bitcoin-dir", "unused", "--rpc-user", "private-sentinel"]] do
      events.set []
      let (status, _, _) ← runCase base (common ++ flags)
      check "PSBT parse refusal has no IO" (status == 1 && (← events.get).isEmpty)
  for value in ["0", "+0", "4294967295", "+0001"] do
    check "PSBT u32 accepts" ((PsbtCommands.unsigned32 value).isSome)
  for value in ["", " ", " 1", "1 ", "1_0", "++1", "+-1", "-1", "4294967296", "١"] do
    check "PSBT u32 refuses" ((PsbtCommands.unsigned32 value).isNone)
  let result := PsbtCommands.parseOutputs "destination:1msat,other:1USD"
  check "PSBT precision before fiat" (result matches .error .wholeSatRequired)
  check "PSBT parse entries before precision" (PsbtCommands.parseOutputs "destination:1msat,broken" matches .error (.onchain _))
  check "PSBT duplicate outputs add their amounts"
    ((PsbtCommands.parseOutputs "destination:2sats,destination:1sat").toOption ==
      some #[("destination", ⟨3000⟩)])
  for outputs in ["destination:1,234USD", "destination:1,234USD\u00a0",
      "destination:1,234USD\u2003,other:1sat"] do
    check "PSBT scanner accepts grouped fiat and trailing whitespace" (PsbtCommands.prepareOutputs outputs).isOk
  for outputs in ["d:1,000\x0bUSD", "destination:1,234\u00a0USD"] do
    check "PSBT scanner refuses embedded whitespace" (!(PsbtCommands.prepareOutputs outputs).isOk)
  IO.println "PSBT output scanner, argument and writer refusal checks passed"

end CyberkrillTests
