/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

/-! What `onchain-decode-psbt` shows, and what the PSBT commands accept from a node, on PSBTs
written out here and serialized by the library. No service is involved. -/

namespace CyberkrillTests
open Lean Cyberkrill Bitcoin Bitcoin.Psbt

private def script (tag : UInt8) : ByteArray := ⟨#[0x00, 0x14] ++ Array.replicate 20 tag⟩
private def pay (sats : Nat) (tag : UInt8) : TxOutput := ⟨UInt64.ofNat sats, script tag⟩
private def spend (txid : ByteArray) (index : Nat) : TxInput :=
  { previousOutput := ⟨txid, UInt32.ofNat index⟩, sequence := 0xffffffff }
private def txid (tag : UInt8) : ByteArray := ⟨Array.replicate 32 tag⟩

/-- A version 0 PSBT of a transaction, with these records in its input maps. -/
private def psbtText (tx : Transaction) (inputs : List KeyValueMap) : String :=
  Psbt.toBase64 {
    global := [⟨recordKey KeyType.globalUnsignedTx, serializeTransaction tx⟩]
    inputs, outputs := tx.outputs.toList.map fun _ => [] }

private def witness (output : TxOutput) : Record :=
  ⟨recordKey KeyType.inWitnessUtxo, serializeTxOutput output⟩
private def previous (tx : Transaction) : Record :=
  ⟨recordKey KeyType.inNonWitnessUtxo, serializeTransaction tx⟩

/-- The decoder's totals and fee, with each input's value. -/
private def shown (psbt : String) : IO (Json × Json × Json × List Json) := do
  let value ← getOk "decoded PSBT" (Json.parse (← getOk "PSBT decodes" (PsbtCli.decode psbt .regtest)))
  let field := fun name => (value.getObjVal? name).toOption.getD (.str "absent")
  let inputs := (field "inputs").getArr?.toOption.getD #[]
  return (field "total_input_value", field "total_output_value", field "fee",
    inputs.toList.map fun input => (input.getObjVal? "value_sats").toOption.getD .null)

def signerDecode : IO Unit := do
  let coin := txid 1
  -- Outputs above the inputs: no fee, where a truncated subtraction printed 0.
  let over := psbtText ⟨2, #[spend coin 0], #[pay 6000 2], 0⟩ [[witness (pay 5000 1)]]
  check "decode: an overspending PSBT has no fee" ((← shown over) == (5000, 6000, .null, [5000]))
  -- Totals past 64 bits are exact.
  let big := 18446744073709551615
  let wide := psbtText ⟨2, #[spend coin 0, spend coin 1], #[pay 1 2], 0⟩
    [[witness (pay big 1)], [witness (pay 2 1)]]
  check "decode: inputs past 64 bits are summed exactly"
    ((← shown wide) == (toJson (big + 2), 1, toJson (big + 1), [toJson big, 2]))
  let paid := psbtText ⟨2, #[spend coin 0], #[pay big 2, pay 2 3], 0⟩ [[witness (pay 5000 1)]]
  check "decode: outputs past 64 bits are summed exactly"
    ((← shown paid) == (5000, toJson (big + 2), .null, [5000]))
  -- A previous transaction counts only under the identifier the input names.
  let funding : Transaction := ⟨2, #[spend (txid 9) 0], #[pay 7000 1, pay 9000 1], 0⟩
  let honest := fun (records : List Record) =>
    psbtText ⟨2, #[spend funding.txid 1], #[pay 8000 2], 0⟩ [records]
  check "decode: a previous transaction under its own identifier gives the value"
    ((← shown (honest [previous funding])) == (9000, 8000, 1000, [9000]) &&
      (← shown (honest [previous funding, witness (pay 9000 1)])) == (9000, 8000, 1000, [9000]))
  let forged := psbtText ⟨2, #[spend coin 1], #[pay 8000 2], 0⟩ [[previous funding]]
  check "decode: a previous transaction under another identifier gives no value"
    ((← shown forged) == (.null, 8000, .null, [.null]))
  check "decode: a witness output that disagrees with the previous transaction gives no value"
    ((← shown (honest [previous funding, witness (pay 9001 1)])) == (.null, 8000, .null, [.null]) &&
      (← shown (honest [previous funding, witness (pay 9000 3)])) == (.null, 8000, .null, [.null]))
  IO.println "decoded values, totals and fee: 6/6"

private def address (tag : UInt8) : String := (Address.encodeScript .regtest (script tag)).toOption.getD ""
private def coin (tag : UInt8) (vout : Nat) : CoreRpc.Input := { txid := Hex.encode (txid tag), vout }
private def refused {α : Type} (code : String) : Except Error α → Bool
  | .error e => e.message.startsWith (code ++ ":")
  | .ok _ => false
private def feeOf : Except Error PsbtCommands.Result → Option Nat
  | .ok result => some result.feeSats
  | .error _ => none
private def movedFee (result : Except Error MoveUtxos.Result) : Option Nat := feeOf (result.map (·.toResult))
private def isWholeSatError {α : Type} : Except Error α → Bool
  | .error .wholeSatRequired => true
  | _ => false
private def bare (tx : Transaction) : String := psbtText tx (tx.inputs.toList.map fun _ => [])

/-- What `onchain-create-psbt` and `onchain-create-funded-psbt` accept as the node's answer. -/
def signerNode : IO Unit := do
  let inputs := #[coin 0xa1 0, coin 0xa2 1]
  let outputs := #[(address 5, Amount.ofSats 4000), (address 6, Amount.ofSats 3000)]
  let spends := #[spend (txid 0xa1) 0, spend (txid 0xa2) 1]
  let honest : Transaction := ⟨2, spends, #[pay 3000 6, pay 4000 5], 0⟩
  let exact := fun net tx => PsbtCommands.exact net inputs outputs (bare tx)
  check "create: the transaction requested is accepted, its outputs in the node's order"
    (exact (some .regtest) honest).isOk
  check "create: any other transaction is refused"
    ([⟨2, spends, #[pay 3000 6, pay 4000 5, pay 1 7], 0⟩, ⟨2, spends, #[pay 2999 6, pay 4000 5], 0⟩,
      ⟨2, spends, #[pay 3000 7, pay 4000 5], 0⟩, ⟨2, spends, #[pay 4000 5], 0⟩,
      ⟨2, spends.reverse, honest.outputs, 0⟩, ⟨2, spends.push (spend (txid 0xa3) 0), honest.outputs, 0⟩,
      ⟨2, #[spend (txid 0xa1) 0, spend (txid 0xa2) 0], honest.outputs, 0⟩].all fun tx =>
        refused "psbtRequestMismatch" (exact (some .regtest) tx))
  check "create: addresses read for another network are refused"
    (refused "psbtRequestMismatch" (exact (some .mainnet) honest))
  check "create: an outpoint given twice is found under either spelling of its identifier"
    (PsbtCommands.distinct inputs &&
      !PsbtCommands.distinct (inputs.push { txid := (Hex.encode (txid 0xa1)).toUpper, vout := 0 }))
  let funding : Transaction := ⟨2, #[spend (txid 9) 0], #[pay 5000 1], 0⟩
  let honestTx : Transaction := ⟨2, #[spend funding.txid 0, spend (txid 0xa2) 1], #[pay 3000 6, pay 4000 5], 0⟩
  let inspectedTotal := fun tx recs =>
    (PsbtCommands.inspected (psbtText tx recs)).bind fun (tx2, fields) =>
      PsbtCommands.checkedTotalIn? tx2 fields
  check "create: invalid, contradictory or partial PSBT UTXO records are refused instead of falling back to RPC"
    ((inspectedTotal honest [[], []] matches .ok none) &&
      (inspectedTotal honest [[witness (pay 5000 1)], [witness (pay 3000 1)]] matches .ok (some 8000)) &&
      refused "psbtFeeMismatch" (inspectedTotal honest [[previous funding], [witness (pay 3000 1)]]) &&
      refused "psbtFeeMismatch" (inspectedTotal honestTx [[previous funding, witness (pay 5001 1)], [witness (pay 3000 1)]]) &&
      refused "psbtFeeMismatch" (inspectedTotal honest [[witness (pay 5000 1)], []]))
  check "create: the fee is what the inputs leave, and outputs above them are refused"
    (feeOf (PsbtCommands.created false honest 8000 "") == some 1000 &&
      refused "insufficientFunds" (PsbtCommands.created false honest 6999 ""))
  -- Two inputs and two outputs are predicted at 209 virtual bytes.
  check "create: a fee above 10000 sat/vB is refused unless allowed"
    (feeOf (PsbtCommands.created false honest 2097000 "") == some 2090000 &&
      refused "feeTooHigh" (PsbtCommands.created false honest 2097001 "") &&
      feeOf (PsbtCommands.created true honest 2097001 "") == some 2090001)
  -- 110 virtual bytes with a P2WPKH output, 122 with a P2TR one.
  let taproot : TxOutput := ⟨98900, ⟨#[0x51, 0x20] ++ Array.replicate 32 5⟩⟩
  check "create: the rate beside an ignored --fee-rate uses the outputs' real sizes"
    (([(pay 98900 5, "10 sat/vB at 110 vB"), (taproot, "9.016 sat/vB at 122 vB")] : List _).all
      fun (output, text) => ((PsbtCommands.feeRateIgnored
        ⟨2, #[spend (txid 0xa1) 0], #[output], 0⟩ 1100).splitOn s!"1100 sat, about {text} if").length == 2)
  -- A funded answer: one input and a change output added, at the position the node names.
  let more := (spends.push (spend (txid 0xa3) 0)).map
    fun input => { input with sequence := 0xfffffffd }
  let answer : Transaction := ⟨2, more, #[pay 4000 5, pay 2500 9, pay 3000 6], 0⟩
  let reply := fun (tx : Transaction) (first fee : Nat) (position : Int) => Json.mkObj [
    ("psbt", .str (psbtText tx ([first, 3000, 2000].take tx.inputs.size |>.map fun v => [witness (pay v 1)]))),
    ("fee", CoreRpc.amountJson (.ofSats fee)), ("changepos", toJson position)]
  let funded := fun allow change raw => PsbtCommands.funded (some .regtest) allow inputs outputs change raw
  check "funded: the requested outputs with one change output where the node says are accepted"
    (feeOf (funded false (some (address 9)) (reply answer 5000 500 1)) == some 500 &&
      feeOf (funded false none (reply answer 5000 500 1)) == some 500 &&
      feeOf (funded false none (reply ⟨2, more, #[pay 3000 6, pay 4000 5], 0⟩ 5000 3000 (-1))) == some 3000)
  check "funded: a second extra output, a misplaced or redirected change, a missing input or a changed amount is refused"
    ([funded false none (reply ⟨2, more, answer.outputs.push (pay 1 7), 0⟩ 5000 499 1),
      funded false none (reply answer 5000 500 0), funded false none (reply answer 5000 500 (-1)),
      funded false (some (address 8)) (reply answer 5000 500 1),
      funded false none (reply ⟨2, more.extract 1 3, answer.outputs, 0⟩ 3000 500 1),
      funded false none (reply ⟨2, more, #[pay 4001 5, pay 2499 9, pay 3000 6], 0⟩ 5000 500 1),
      PsbtCommands.funded (some .mainnet) false inputs outputs none (reply answer 5000 500 1)].all
        (refused "psbtRequestMismatch"))
  check "funded: a fee other than the one the PSBT pays, or one its values cannot show, is refused"
    (refused "psbtFeeMismatch" (funded false none (reply answer 5000 499 1)) &&
      refused "psbtFeeMismatch" (funded false none (reply answer 5000 501 1)) &&
      refused "psbtFeeMismatch" (funded false none (reply answer 4000 500 1)) &&
      refused "psbtFeeMismatch" (funded false none ((reply answer 5000 500 1).setObjVal! "psbt" (.str (bare answer)))))
  -- Three inputs and three outputs are predicted at 308 virtual bytes.
  check "funded: a repeated input outpoint in the node's PSBT is refused"
    (refused "psbtRequestMismatch"
      (funded false none (reply ⟨2, spends.push (spend (txid 0xa1) 0), answer.outputs, 0⟩ 5000 500 1)))
  check "funded: a fee above 10000 sat/vB is refused unless allowed"
    (feeOf (funded false none (reply answer 3084500 3080000 1)) == some 3080000 &&
      refused "feeTooHigh" (funded false none (reply answer 3084501 3080001 1)) &&
      feeOf (funded true none (reply answer 3084501 3080001 1)) == some 3080001)
  IO.println "node answers to the PSBT commands: 12/12"
  let noChange := { answer with outputs := honest.outputs }
  let zeroFee := reply noChange 2000 0 (-1)
  check "funded: an explicit zero fee is accepted" (feeOf (funded false none zeroFee) == some 0)
  let txoutWhole := Json.mkObj [("value", CoreRpc.amountJson ⟨500000⟩)]
  let rawTxWhole := Json.mkObj [("hex", .str (Hex.encode (serializeTransaction funding)))]
  let spent : CoreRpc.Input := { txid := Hex.encode ⟨funding.txid.data.reverse⟩, vout := 0 }
  check "create: whole-satoshi input replies sum cleanly"
    (match PsbtCommands.sumInputReplies [.txout txoutWhole, .rawTx rawTxWhole spent] with
      | .ok 5500 => true
      | _ => false)
  let halfSat := CoreRpc.amountJson ⟨500500⟩
  let txoutHalf := Json.mkObj [("value", halfSat)]
  let checks := [
    ("funded: a change index cannot wrap to 1",
      refused "psbtRequestMismatch" (funded false none (reply answer 5000 500 4294967297))),
    ("funded: a change index cannot wrap to -1",
      refused "psbtRequestMismatch" (funded false none (reply noChange 5000 3000 4294967295))),
    ("funded: a numeric change position outside i64 cannot default to -1",
      refused "psbtRequestMismatch" (funded false none (reply noChange 5000 3000 9223372036854775808))),
    ("funded: a cleared change position cannot stand for -1",
      refused "psbtRequestMismatch" (funded false none ((reply noChange 5000 3000 (-1)).setObjVal! "changepos" .null))),
    ("funded: a null fee cannot stand for zero",
      refused "rpcInvalidAmount" (funded false none (zeroFee.setObjVal! "fee" .null))),
    ("create: a changed locktime is refused",
      refused "psbtRequestMismatch" (exact (some .regtest) { honest with locktime := 1 })),
    ("create: a changed sequence is refused",
      refused "psbtRequestMismatch" (exact (some .regtest)
        { honest with inputs := spends.set! 1 { spends[1]! with sequence := 0xfffffffd } })),
    ("funded: a changed locktime is refused",
      refused "psbtRequestMismatch" (funded false none (reply { answer with locktime := 1 } 5000 500 1))),
    ("create: two 500.5-sat gettxout replies are refused individually",
      isWholeSatError (PsbtCommands.sumInputReplies [.txout txoutHalf, .txout txoutHalf])),
    ("move: two 500.5-sat inputs are refused individually by MoveUtxos.choose",
      isWholeSatError (MoveUtxos.choose #[(coin 0xa1 0, ⟨500500⟩), (coin 0xa2 1, ⟨500500⟩)] none))]
  for (name, passed) in checks do
    IO.println ((if passed then "PASS " else "FAIL ") ++ name)
  check "PSBT hand-off regressions" (checks.all (·.2))

private def absoluteMove (values : Array (CoreRpc.Input × Amount)) (fee : Nat) : Except Error MoveUtxos.Plan := do
  let selection ← MoveUtxos.choose values none
  MoveUtxos.plan selection (Fee.estimateWeight selection.1.size 1) none (some (Amount.ofSats fee))

/-- What `onchain-move-utxos` plans and accepts. -/
def signerMove : IO Unit := do
  let values := #[(coin 0xa1 0, Amount.ofSats 5000), (coin 0xa2 1, Amount.ofSats 3000)]
  let plan ← getOk "move plan" (absoluteMove values 1000)
  let spends := #[spend (txid 0xa1) 0, spend (txid 0xa2) 1]
  let accept := fun tx => MoveUtxos.accept (some .regtest) (address 5) false plan (bare tx)
  check "move: any other transaction is refused"
    ([⟨2, spends, #[pay 7000 6], 0⟩,
      ⟨2, spends, #[pay 6999 5, pay 1 5], 0⟩, ⟨2, spends.reverse, #[pay 7000 5], 0⟩,
      ⟨2, spends.push (spend (txid 0xa1) 0), #[pay 7000 5], 0⟩].all fun tx =>
        refused "psbtRequestMismatch" (accept tx))
  check "move: input values in the PSBT that are not the selected total are refused"
    (refused "psbtFeeMismatch" (MoveUtxos.accept (some .regtest) (address 5) false plan
      (psbtText ⟨2, spends, #[pay 7000 5], 0⟩ [[witness (pay 5000 1)], [witness (pay 3001 1)]])))
  let fundingMove : Transaction := ⟨2, #[spend (txid 9) 0], #[pay 5000 1], 0⟩
  let matchingCoin : CoreRpc.Input := { txid := Hex.encode ⟨fundingMove.txid.data.reverse⟩, vout := 0 }
  let matchingPlan ← getOk "move plan for matching txid"
    (absoluteMove #[(matchingCoin, Amount.ofSats 5000), (coin 0xa2 1, Amount.ofSats 3000)] 1000)
  let matchingSpends := #[spend fundingMove.txid 0, spend (txid 0xa2) 1]
  check "move: invalid, contradictory or partial PSBT UTXO records are refused instead of skipping fee validation"
    (refused "psbtFeeMismatch" (MoveUtxos.accept (some .regtest) (address 5) false plan
      (psbtText ⟨2, spends, #[pay 7000 5], 0⟩ [[previous fundingMove], [witness (pay 3000 1)]])) &&
      refused "psbtFeeMismatch" (MoveUtxos.accept (some .regtest) (address 5) false matchingPlan
        (psbtText ⟨2, matchingSpends, #[pay 7000 5], 0⟩ [[previous fundingMove, witness (pay 5001 1)], [witness (pay 3000 1)]])) &&
      refused "psbtFeeMismatch" (MoveUtxos.accept (some .regtest) (address 5) false plan
        (psbtText ⟨2, spends, #[pay 7000 5], 0⟩ [[witness (pay 5000 1)], []])))
  check "move: an outpoint offered twice is refused, not counted twice"
    (refused "duplicateInput" (MoveUtxos.choose (values ++ values.extract 0 1) none))
  -- Two inputs and one output are predicted at 178 virtual bytes.
  let rich := #[(coin 0xa1 0, Amount.ofSats 5000), (coin 0xa2 1, Amount.ofSats 2000000)]
  let costly := fun allow sats => do
    let plan ← absoluteMove rich sats
    MoveUtxos.accept (some .regtest) (address 5) allow plan (bare ⟨2, spends, #[pay (2005000 - sats) 5], 0⟩)
  check "move: a fee above 10000 sat/vB is refused unless allowed"
    (movedFee (costly false 1780000) == some 1780000 && refused "feeTooHigh" (costly false 1780001) &&
      movedFee (costly true 1780001) == some 1780001)
  let moved ← getOk "move result" (accept ⟨2, spends, #[pay 7000 5], 0⟩)
  check "move: the result names the selected total and the output" (moved.json == Json.mkObj [
    ("psbt", .str moved.psbt), ("fee_sats", 1000), ("change_position", .null),
    ("selected_total_sats", 8000), ("output_sats", 7000)])
  IO.println "move-utxos plan and acceptance: 6/6"

/-- The hash type a PSBT asks an input's signer for. All three commands take DEFAULT and ALL alone from a
node, and the decoder shows any. The first input carries no such field. -/
def signerHashTypes : IO Unit := do
  let values := #[(coin 0xa1 0, Amount.ofSats 5000), (coin 0xa2 1, Amount.ofSats 3000)]
  let (inputs, outputs) := (values.map (·.1), #[(address 5, Amount.ofSats 7000)])
  let plan ← getOk "hash type plan" (absoluteMove values 1000)
  for (type, name) in [(0x00, "DEFAULT"), (0x01, "ALL"), (0x02, "NONE"), (0x03, "SINGLE"),
      (0x81, "ALL|ANYONECANPAY"), (0x82, "NONE|ANYONECANPAY"), (0x83, "SINGLE|ANYONECANPAY"), (0x04, "0x04"),
      (0x101, "0x101")] do
    let psbt := psbtText ⟨2, #[spend (txid 0xa1) 0, spend (txid 0xa2) 1], #[pay 7000 5], 0⟩ [[witness (pay 5000 1)],
      [witness (pay 3000 1), ⟨recordKey KeyType.inSighashType, ⟨#[UInt8.ofNat type, UInt8.ofNat (type / 256), 0, 0]⟩⟩]]
    let reply := Json.mkObj [("psbt", .str psbt), ("fee", CoreRpc.amountJson (.ofSats 1000)), ("changepos", toJson (-1 : Int))]
    let judged := [(PsbtCommands.exact (some .regtest) inputs outputs psbt).map fun _ => (),
      (PsbtCommands.funded (some .regtest) false inputs outputs none reply).map fun _ => (),
      (MoveUtxos.accept (some .regtest) (address 5) false plan psbt).map fun _ => ()]
    check s!"hash type {name} from a node" (judged.all fun
      | .ok _ => type ≤ 1
      | .error e => 1 < type && e.message.startsWith "psbtSighashType: Input 1 " &&
          (e.message.splitOn (PsbtCli.hashTypeHex (.ofNat type))).length == 2)
    let decoded ← getOk "hash type JSON" (Json.parse (← getOk "hash type PSBT" (PsbtCli.decode psbt .regtest)))
    let shown ← getOk "decoded inputs" (decoded.getObjValAs? (Array Json) "inputs")
    check s!"hash type {name} decoded"
      (shown.map (fun input => (input.getObjValAs? String "sighash_type").toOption) == #[none, some name])

end CyberkrillTests
