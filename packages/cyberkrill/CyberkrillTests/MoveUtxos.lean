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
    price := fun _ _ => throw (IO.userError "unexpected price request")
    writeOrdinaryFile := fun _ _ _ => events.modify (· ++ ["json"])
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
  -- Coins of 5 and 3 sat are worth more than 7 sat and no more than 8.
  for (cap, warned) in [(some 7999, true), (some 8000, false), (none, false)] do
    check s!"move warning above --max-amount {cap}"
      ((MoveUtxos.maxAmountExceeded (cap.map (⟨·⟩)) 8).any
        (·.startsWith "maxAmountExceeded: The selected coins are worth 8 sat, above the --max-amount of 7 sat") == warned)
  let hash := fun size => (⟨Array.replicate size 1⟩ : ByteArray)
  for (name, script, limit) in [("P2PKH", Address.p2pkhScript (hash 20), 546),
      ("P2SH", Address.p2shScript (hash 20), 540), ("P2WPKH", Address.witnessScript 0 (hash 20), 294),
      ("P2WSH", Address.witnessScript 0 (hash 32), 330), ("P2TR", Address.witnessScript 1 (hash 32), 330)] do
    check s!"move dust limit of {name}" ((MoveUtxos.outputBelowDust script limit).isNone &&
      (MoveUtxos.outputBelowDust script (limit - 1)).any (·.startsWith "outputBelowDust:"))
  for value in ["1,23USD", "1e500USD"] do
    let parsed := parseCommand ["onchain-move-utxos", "--max-amount", value, "--help"]
    check "move malformed fiat before help" (match parsed with | .error (.amount .invalidNumber) => true | _ => false)
  -- A script counts only when it has the hash the coin shows, whatever the node says.
  let bytes := fun text => (Hex.decode text).getD ByteArray.empty
  let nested := bytes "a91467c10d4d1092750f0d3aa4aa7152f90da1e7424887"
  let says := fun (hex : String) => Json.mkObj [("hex", .str hex)]
  let program := fun digit => "0014" ++ String.ofList (List.replicate 40 digit)
  for (name, info, expected) in [
      ("right", says (program '0'), some (⟨23, some 108⟩ : Fee.InputSize)),
      ("wrong", says (program '1'), none),
      ("misplaced", Json.mkObj [("embedded", says (program '0'))], none),
      ("missing", .null, none)] do
    check s!"move {name} revealed script" (MoveUtxos.revealedSize nested info == expected)
  -- The node calls a 2-sat Taproot coin a 9-BTC legacy one. The serialized transaction decides.
  let taproot := bytes ("5120" ++ String.ofList (List.replicate 64 '1'))
  let previous : Transaction := ⟨2, #[⟨⟨⟨Array.replicate 32 7⟩, 0⟩, .empty, 0⟩], #[⟨2, taproot⟩], 0⟩
  let txid := Hex.encode ⟨previous.txid.data.reverse⟩
  let answer := Json.mkObj [("hex", .str (Hex.encode (serializeTransaction previous))),
    ("vout", .arr #[Json.mkObj [("value", toJson (9 : Nat)), ("scriptPubKey", says "76a9")]])]
  for (name, id, index, expected) in [("own", txid, 0, some (2000, taproot)),
      ("other", String.ofList (List.replicate 64 'a'), 0, none), ("short", txid, 1, none)] do
    let reply := .rawTx answer { txid := id, vout := index }
    check s!"move {name} previous transaction" ((MoveUtxos.readPrevout reply).toOption.map
      (fun (amount, prevout) => (amount.msat, prevout.script)) == expected)
    check s!"create {name} previous transaction" ((PsbtCommands.inputReplyAmount reply).toOption.map (·.msat) ==
      expected.map (·.1))
  -- The first refusal stands unless the second question failed for a reason of its own.
  for (name, second, error) in [
      ("unknown coin", .ok .null, "rpcError:"), ("refused", .error (.rpc (some (-8)) (some "second")), "rpcError:"),
      ("not allowed", .error (.http 403), "rpcError:"), ("signed out", .error (.http 401), "rpcHttp: HTTP 401"),
      ("too slow", .error .timeout, "rpcTimeout:"), ("too large", .error (.tooLarge 9), "rpcTooLarge:")] do
    check s!"move {name} unspent output" (match MoveUtxos.orUnspent (.rpc (some (-5)) (some "first")) second with
      | .error e => e.message.startsWith error && (error != "rpcError:" || (e.message.splitOn "first").length == 2) &&
          (e.message.splitOn "gettxout: rpcHttp: HTTP 403").length == (if name == "not allowed" then 2 else 1)
      | .ok _ => false)
  IO.println "move argument ordering, warnings, amount lookup and revealed script checks passed"

end CyberkrillTests
