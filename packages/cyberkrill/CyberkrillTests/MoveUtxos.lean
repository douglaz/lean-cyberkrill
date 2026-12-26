/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import HttpRustTestSupport

namespace CyberkrillTests
open Lean Cyberkrill Bitcoin

def moveBoundaries : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    price := fun _ _ => throw (IO.userError "unexpected price request")
    writeOrdinaryFile := fun _ _ => events.modify (· ++ ["json"])
    coreClient := fun _ => do
      events.modify (· ++ ["client"])
      throw (IO.userError "unexpected Core client")
    move := fun _ _ _ => do
      events.modify (· ++ ["move"])
      throw (IO.userError "unexpected move") }
  for (name, extras, error) in [
      ("missing-fee", [], "missingFee:"),
      ("missing-before-network", ["--network", "bad"], "missingFee:"),
      ("network-before-backend", ["--fee", "1sat", "--network", "bad", "--wallet-file", "x"], "invalidNetwork:"),
      ("floor", ["--fee", "1sat", "--max-amount", "0.1sat"], "lessThanOneSat:"),
      ("typed-fee", ["--fee", "bare"], "feeUnitRequired:"),
      ("typed-maximum", ["--max-amount", "broken"], "invalidNumber:"),
      ("fee-exclusive", ["--fee-rate", "1sat", "--fee", "1sat"], "invalidArguments:")] do
    events.set []
    let (status, out, err) ← runCase services
      (["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "-o", "json"] ++ extras)
    check ("move runtime ordering " ++ name) (status == 1 && out.isEmpty && err.startsWith error &&
      (← events.get).isEmpty)

  for (extra, error) in [
      (["--wallet-file", "unread"], "unsupportedWalletFile:"),
      (["--wallet-file", "unread", "--bitcoin-dir", "unused"], "unsupportedWalletFile:"),
      (["--descriptor", "ignored", "--bitcoin-dir", "unused"], "unsupportedBackend:")] do
    events.set []
    let (status, out, err) ← runCase services
      (["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "--fee", "1sat", "-o", "json"] ++ extra)
    check ("move backend refusal " ++ error) (status == 1 && out.isEmpty && err.startsWith error &&
      (← events.get).isEmpty)
  for (value, index, expected) in [
      ("{\"vout\":[{\"n\":9,\"value\":0.00000001},{}]}", 0, some 1000),
      ("{\"txid\":false,\"vout\":[{}, {\"value\":0.00000002}]}", 1, some 2000),
      ("{\"vout\":[{}]}", 0, none),
      ("{\"vout\":[{\"value\":-1}]}", 0, none),
      ("{\"vout\":[{\"value\":0.000000000001}]}", 0, none),
      ("{\"vout\":[]}", 0, none)] do
    let raw ← getOk "move synthetic JSON" (Json.parse value)
    check "move narrow requested value" ((PsbtCommands.requestedValue raw index).toOption.map (·.msat) == expected)
  for value in ["1,23USD", "1e500USD"] do
    let parsed := parseCommand ["onchain-move-utxos", "--max-amount", value, "--help"]
    check "move malformed fiat before help" (match parsed with | .error (.amount .invalidNumber) => true | _ => false)
  IO.println "move argument ordering and amount lookup checks passed"

def moveScriptLookups : IO Unit := do
  let txid := fun tag => String.ofList (List.replicate 64 tag)
  let fetch := fun value script => ("getrawtransaction", Json.mkObj [("result",
    Json.mkObj [("vout", .arr #[Json.mkObj [("value", toJson (value : Nat)),
      ("scriptPubKey", Json.mkObj [("hex", .str script), ("address", .str "script-address")])]])])])
  let scriptHash := "a914" ++ String.ofList (List.replicate 40 '1') ++ "87"
  let p2wpkh := "0014" ++ String.ofList (List.replicate 40 '2')
  let wrongScript := ("getaddressinfo", Json.mkObj [("result", Json.mkObj [("hex", .str p2wpkh)])])
  let create := ("createpsbt", Json.mkObj [("error", Json.mkObj [("message", .str "reached createpsbt")])])
  let script := toJson [fetch 1 scriptHash, wrongScript, fetch 1 scriptHash, create,
    fetch 2 p2wpkh, fetch 1 scriptHash, create]
  HttpRustTestSupport.withEndpoint false (script := some script.compress) fun endpoint => do
    let address := (Address.encodeScript .regtest ((Hex.decode p2wpkh).getD ByteArray.empty)).toOption.getD ""
    let run := fun more => runCase productionServices
      (["onchain-move-utxos", "--rpc-url", endpoint.url ++ "/script",
        "--rpc-user", "user", "--rpc-password", "password", "--network", "regtest",
        "--destination", address, "--inputs", s!"{txid 'a'}:0"] ++ more)
    let (status, out, err) ← run ["--fee-rate", "3sats"]
    check s!"wrong revealed script: {err}" (status == 1 && out.isEmpty &&
      err.startsWith s!"unknownInputSize: Cannot predict the size of input {txid 'a'}:0; give the total with --fee")
    for (name, flags) in [
        ("absolute fee skips script lookup", ["--fee", "500sats"]),
        ("unselected script hash skips lookup",
          ["--fee-rate", "3sats", "--inputs", s!"{txid 'b'}:0", "--max-amount", "2btc"])] do
      let (status, out, err) ← run flags
      check s!"{name}: {err}" (status == 1 && out.isEmpty &&
        err == "rpcError: Core rejected the request: reached createpsbt\n")

end CyberkrillTests
