/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill Bitcoin

def moveOrdering : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    price := fun _ => pure { price := .error "priceUnavailable:", diagnostics := "" }
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      return fun _ => events.modify (· ++ ["json"])
    coreClient := fun _ => do
      events.modify (· ++ ["client"])
      pure { url := "injected" }
    move := fun _ _ _ => do
      events.modify (· ++ ["move"])
      pure (.error (.onchain "unexpectedMove")) }
  for (name, extras, error, expected) in [
      ("missing-fee", [], "missingFee:", ["open"]),
      ("missing-before-network", ["--network", "bad"], "missingFee:", ["open"]),
      ("network-before-backend", ["--fee", "1sat", "--network", "bad", "--wallet-file", "x"], "invalidNetwork:", ["open"]),
      ("fiat", ["--fee", "1sat", "--max-amount", "100USD"], "priceUnavailable:", ["open"]),
      ("fiat-exponent", ["--fee", "1sat", "--max-amount", "1,234.5e2USD"], "priceUnavailable:", ["open"]),
      ("floor", ["--fee", "1sat", "--max-amount", "0.1sat"], "lessThanOneSat:", ["open"]),
      ("typed-fee", ["--fee", "bare"], "feeUnitRequired:", []),
      ("typed-maximum", ["--max-amount", "broken"], "invalidNumber:", []),
      ("fee-exclusive", ["--fee-rate", "1sat", "--fee", "1sat"], "invalidArguments:", [])] do
    events.set []
    let (status, out, err) ← runCase services
      (["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "-o", "json"] ++ extras)
    check ("move runtime ordering " ++ name) (status == 1 && out.isEmpty && err.startsWith error &&
      (← events.get) == expected)

def moveInjected : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let base := { productionServices with
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      return fun _ => events.modify (· ++ ["json"])
    coreClient := fun flags => do
      check "move RPC flags retained" (flags.url == "injected")
      events.modify (· ++ ["client"])
      pure { url := flags.url }
    move := fun client args maximum => do
      check "move supplied client" (client.url == "injected")
      check "move inputs/destination/fee" (args.inputs == #["a:0", "b:1"] &&
        args.destination == "destination" && args.fee.map (·.msat) == some 1500)
      check "move floored maximum" (maximum.map (·.msat) == some 1000)
      events.modify (· ++ ["move"])
      pure (.ok { psbt := "injected-result", feeSats := 1, changePosition := .null })
    writeOrdinaryFile := fun _ value => do
      check "move raw original" (value == "injected-result")
      events.modify (· ++ ["raw"]) }
  let common := ["onchain-move-utxos", "--inputs", "a:0", "--inputs=b:1",
    "--destination", "destination", "--fee", "1.5sat", "--max-amount=1.999sat",
    "--rpc-url", "injected", "-o", "json", "--psbt-output=raw"]
  let mut count := 0
  for (name, extra, error) in [
      ("success", [], ""),
      ("ignored-descriptor", ["--descriptor", "ignored"], ""),
      ("network", ["--network", "bad"], "invalidNetwork:"),
      ("wallet", ["--wallet-file", "unread"], "unsupportedWalletFile:"),
      ("wallet-directory", ["--wallet-file", "unread", "--bitcoin-dir", "unused"], "unsupportedWalletFile:"),
      ("bdk", ["--descriptor", "ignored", "--bitcoin-dir", "unused"], "unsupportedBackend:")] do
    events.set []
    let (status, out, err) ← runCase base (common ++ extra)
    let observed ← events.get
    check ("move injected " ++ name) (out.isEmpty &&
      if error.isEmpty then status == 0 && err.isEmpty &&
        observed == ["open", "client", "move", "raw", "json"]
      else status == 1 && err.startsWith error && observed == ["open"])
    count := count + 1
    events.set []
    let failed := { base with openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"]); throw (IO.userError "private-sentinel") }
    let (status, out, err) ← runCase failed (common ++ extra)
    check ("move open precedence " ++ name) (status == 1 && out.isEmpty &&
      err == "outputFailure: Cannot write output\n" && (← events.get) == ["open"])
    count := count + 1
  for (name, services, expected) in [
      ("raw", { base with writeOrdinaryFile := fun _ _ => do
        events.modify (· ++ ["raw"]); throw (IO.userError "private-sentinel") },
        ["open", "client", "move", "raw"]),
      ("json", { base with openOrdinaryFile := fun _ => do
        events.modify (· ++ ["open"])
        return fun _ => do events.modify (· ++ ["json"]); throw (IO.userError "private-sentinel") },
        ["open", "client", "move", "raw", "json"]),
      ("client", { base with coreClient := fun _ => do
        events.modify (· ++ ["client"]); throw (IO.userError "private-sentinel") },
        ["open", "client"])] do
    events.set []
    let (status, out, err) ← runCase services common
    check ("move failure " ++ name) (status == 1 && out.isEmpty && !err.isEmpty &&
      (err.splitOn "private-sentinel").length == 1 && (← events.get) == expected)
    count := count + 1
  moveOrdering
  count := count + 9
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
    count := count + 1
  for (value, index, expected) in [
      ("{\"vout\":[{\"n\":9,\"value\":0.00000001},{}]}", 0, some 1000),
      ("{\"txid\":false,\"vout\":[{}, {\"value\":0.00000002}]}", 1, some 2000),
      ("{\"vout\":[{}]}", 0, none),
      ("{\"vout\":[{\"value\":-1}]}", 0, none),
      ("{\"vout\":[{\"value\":0.000000000001}]}", 0, none),
      ("{\"vout\":[]}", 0, none)] do
    let raw ← getOk "move synthetic JSON" (Json.parse value)
    check "move narrow requested value" ((MoveUtxos.requestedValue raw index).toOption.map (·.msat) == expected)
    count := count + 1
  for value in ["1,23USD", "1e500USD"] do
    let parsed := parseCommand ["onchain-move-utxos", "--max-amount", value, "--help"]
    check "move malformed fiat before help" (match parsed with | .error (.amount .invalidNumber) => true | _ => false)
    count := count + 1
  counted "move injection/selection/lookup" count 38

end CyberkrillTests
