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
  { previousOutput := ⟨txid, UInt32.ofNat index⟩, sequence := 0xfffffffd }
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

end CyberkrillTests
