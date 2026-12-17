/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill Bitcoin

def moveBoundaries : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    price := fun _ => throw (IO.userError "unexpected price request")
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      return fun _ => events.modify (· ++ ["json"])
    coreClient := fun _ => do
      events.modify (· ++ ["client"])
      throw (IO.userError "unexpected Core client")
    move := fun _ _ _ => do
      events.modify (· ++ ["move"])
      throw (IO.userError "unexpected move") }
  for (name, extras, error, expected) in [
      ("missing-fee", [], "missingFee:", ["open"]),
      ("missing-before-network", ["--network", "bad"], "missingFee:", ["open"]),
      ("network-before-backend", ["--fee", "1sat", "--network", "bad", "--wallet-file", "x"], "invalidNetwork:", ["open"]),
      ("floor", ["--fee", "1sat", "--max-amount", "0.1sat"], "lessThanOneSat:", ["open"]),
      ("typed-fee", ["--fee", "bare"], "feeUnitRequired:", []),
      ("typed-maximum", ["--max-amount", "broken"], "invalidNumber:", []),
      ("fee-exclusive", ["--fee-rate", "1sat", "--fee", "1sat"], "invalidArguments:", [])] do
    events.set []
    let (status, out, err) ← runCase services
      (["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "-o", "json"] ++ extras)
    check ("move runtime ordering " ++ name) (status == 1 && out.isEmpty && err.startsWith error &&
      (← events.get) == expected)

  for (extra, error) in [
      (["--wallet-file", "unread"], "unsupportedWalletFile:"),
      (["--wallet-file", "unread", "--bitcoin-dir", "unused"], "unsupportedWalletFile:"),
      (["--descriptor", "ignored", "--bitcoin-dir", "unused"], "unsupportedBackend:")] do
    events.set []
    let (status, out, err) ← runCase services
      (["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "--fee", "1sat", "-o", "json"] ++ extra)
    check ("move backend refusal " ++ error) (status == 1 && out.isEmpty && err.startsWith error &&
      (← events.get) == ["open"])
  let values : Array (CoreRpc.Input × Amount) := #[
    ({ txid := "a", vout := 0 }, ⟨2000⟩), ({ txid := "b", vout := 1 }, ⟨1000⟩),
    ({ txid := "c", vout := 2 }, ⟨2000⟩)]
  for (cap, names, amount) in [
      (none, #["a", "b", "c"], 5000),
      (some (Amount.mk 0), #[], 0),
      (some ⟨1000⟩, #["a"], 2000),
      (some ⟨2000⟩, #["a"], 2000),
      (some ⟨3000⟩, #["a", "c"], 4000),
      (some ⟨6000⟩, #["a", "c", "b"], 5000)] do
    let (selected, total) := MoveUtxos.select values cap
    check "move stable exact selection" (selected.map (·.txid) == names && total.msat == amount)
  for (value, index, expected) in [
      ("{\"vout\":[{\"n\":9,\"value\":0.00000001},{}]}", 0, some 1000),
      ("{\"txid\":false,\"vout\":[{}, {\"value\":0.00000002}]}", 1, some 2000),
      ("{\"vout\":[{}]}", 0, none),
      ("{\"vout\":[{\"value\":-1}]}", 0, none),
      ("{\"vout\":[{\"value\":0.000000000001}]}", 0, none),
      ("{\"vout\":[]}", 0, none)] do
    let raw ← getOk "move synthetic JSON" (Json.parse value)
    check "move narrow requested value" ((MoveUtxos.requestedValue raw index).toOption.map (·.msat) == expected)
  for value in ["1,23USD", "1e500USD"] do
    let parsed := parseCommand ["onchain-move-utxos", "--max-amount", value, "--help"]
    check "move malformed fiat before help" (match parsed with | .error (.amount .invalidNumber) => true | _ => false)
  IO.println "move argument ordering, selection and amount lookup checks passed"

end CyberkrillTests
