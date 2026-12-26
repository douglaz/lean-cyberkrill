/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Fee
import Bitcoin.TransactionProofs

/-! Fee estimation: the predicted weight, the round up to virtual bytes and the round half up to
a whole satoshi. `onchain-create-psbt` and `onchain-move-utxos` run these functions. -/
namespace Bitcoin.Fee

/-- Virtual bytes are the weight divided by four, rounded up. -/
theorem vbytes_spec (weight : Nat) :
    weight ≤ 4 * vbytes weight ∧ 4 * vbytes weight < weight + 4 := by
  unfold vbytes
  omega

theorem vbytes_zero : vbytes 0 = 0 := rfl

theorem vbytes_mono {a b : Nat} (h : a ≤ b) : vbytes a ≤ vbytes b := by
  unfold vbytes
  omega

private theorem compactSize_length (n : Nat) : (CompactSize.compactSize n).length =
    if n < 253 then 1 else if n ≤ 65535 then 3 else if n ≤ 4294967295 then 5 else 9 := by
  unfold CompactSize.compactSize
  repeat' split
  all_goals simp [CompactSize.unsignedLE_length]

private theorem compactSize_length_mono {a b : Nat} (h : a ≤ b) :
    (CompactSize.compactSize a).length ≤ (CompactSize.compactSize b).length := by
  simp only [compactSize_length]
  repeat' split
  all_goals omega

/-- The whole prediction, in BIP141 weight units. Four per byte: version, locktime, both counts
and 31 bytes an output (amount, length prefix, 22-byte script). Each input is 41 such bytes
(outpoint, empty script, sequence) and 108 witness bytes (count, 72-byte signature, 33-byte key,
each with its length). The segwit marker and flag add two exactly when there is an input. -/
theorem estimateWeight_eq (inputs outputs : Nat) : estimateWeight inputs outputs =
    4 * (4 + (CompactSize.compactSize inputs).length + (CompactSize.compactSize outputs).length +
      31 * outputs + 4) + (4 * 41 + 108) * inputs + if inputs > 0 then 2 else 0 := by
  have zero : (CompactSize.compactSize 0).length = 1 := by decide
  have two : (CompactSize.compactSize 2).length = 1 := by decide
  have script : (CompactSize.compactSize 22).length = 1 := by decide
  have key : (CompactSize.compactSize 33).length = 1 := by decide
  have signature : (CompactSize.compactSize 72).length = 1 := by decide
  simp only [estimateWeight, zero, two, script, key, signature]
  omega

private theorem serializeInput_length (input : TxInput) (h : input.previousOutput.txid.size = 32) :
    (serializeTxInput input).size =
      32 + 4 + vectorLength input.scriptSig.size + 4 := by
  suffices (serializeTxInput input).data.toList.length =
      32 + 4 + vectorLength input.scriptSig.size + 4 by simpa using this
  simp [serializeTxInput, serializeOutPoint, CompactSize.serializeByteVector, vectorLength,
    compactLength, h, CompactSize.unsignedLE_length]
  omega

private theorem serializeOutput_length (output : TxOutput) :
    (serializeTxOutput output).size = 8 + vectorLength output.scriptPubKey.size := by
  suffices (serializeTxOutput output).data.toList.length =
      8 + vectorLength output.scriptPubKey.size by simpa using this
  simp [serializeTxOutput, CompactSize.serializeByteVector, vectorLength, compactLength,
    CompactSize.unsignedLE_length]

/-- The stripped size used for fees counts exactly the bytes of non-witness serialization. -/
theorem strippedSize_eq_serializeTransaction (tx : Transaction)
    (txids : ∀ input ∈ tx.inputs.toList, input.previousOutput.txid.size = 32) :
    strippedSize (tx.inputs.toList.map (fun input => ⟨input.scriptSig.size, none⟩))
      (tx.outputs.toList.map (·.scriptPubKey.size)) = (serializeTransaction tx).size := by
  have inputs : (tx.inputs.toList.map (fun i => (serializeTxInput i).size)) =
      tx.inputs.toList.map (fun i => 32 + 4 + vectorLength i.scriptSig.size + 4) := by
    apply List.map_congr_left
    exact fun i hi => serializeInput_length i (txids i hi)
  have length : (serializeTransaction tx).size = (serializeTransaction tx).data.toList.length := by simp
  rw [length, serializeTransaction_data]
  simp [strippedSize, compactLength, List.length_flatMap, List.map_map, Function.comp_def,
    inputs, serializeOutput_length, CompactSize.unsignedLE_length]
  omega

private def sizingTransaction (idBytes : Nat) : Transaction :=
  ⟨2, #[⟨⟨⟨Array.replicate idBytes 0⟩, 0⟩, ⟨#[0]⟩, 0⟩], #[⟨1, ⟨#[0]⟩⟩], 0⟩

example : strippedSize [⟨1, none⟩] [1] = (serializeTransaction (sizingTransaction 32)).size ∧
    strippedSize [⟨1, none⟩] [1] ≠ (serializeTransaction (sizingTransaction 31)).size := by decide

/-- The script-based prediction agrees at every count with the P2WPKH-only estimate. -/
theorem transactionWeight_p2wpkh (inputs outputs : Nat) :
    transactionWeight (List.replicate inputs p2wpkhSize) (List.replicate outputs 22) =
      estimateWeight inputs outputs := by
  rw [estimateWeight_eq]
  have input : p2wpkhSize = ⟨0, some 108⟩ := rfl
  have empty : vectorLength 0 = 1 := rfl
  have output : vectorLength 22 = 23 := rfl
  cases inputs <;>
    simp [transactionWeight, strippedSize, input, empty, output, compactLength,
      List.sum_replicate_nat] <;> omega

/-- A predicted transaction never weighs nothing, so a positive rate is never multiplied by zero. -/
theorem estimateWeight_pos (inputs outputs : Nat) : estimateWeight inputs outputs > 0 := by
  rw [estimateWeight_eq]
  omega

theorem estimateWeight_mono_inputs {a b : Nat} (outputs : Nat) (h : a ≤ b) :
    estimateWeight a outputs ≤ estimateWeight b outputs := by
  have := compactSize_length_mono h
  simp only [estimateWeight_eq]
  repeat' split
  all_goals omega

theorem estimateWeight_mono_outputs {a b : Nat} (inputs : Nat) (h : a ≤ b) :
    estimateWeight inputs a ≤ estimateWeight inputs b := by
  have := compactSize_length_mono h
  simp only [estimateWeight_eq]
  omega

/-- The fee is a whole number of satoshis, the nearest one to size times rate, with an exact half
going up. These bounds admit one value. -/
theorem estimateFee_spec (weight : Nat) (rate : Amount) :
    let s := (estimateFee weight rate).msat / 1000
    estimateFee weight rate = Amount.ofSats s ∧
      s * 1000 ≤ vbytes weight * rate.msat + 500 ∧
      vbytes weight * rate.msat + 500 < (s + 1) * 1000 := by
  simp only [estimateFee, Amount.ofSats, Amount.mk.injEq]
  omega

theorem estimateFee_whole_sat (weight : Nat) (rate : Amount) :
    (estimateFee weight rate).msat % 1000 = 0 := by
  simp only [estimateFee, Amount.ofSats]
  omega

/-- The fee is zero exactly when size times rate is under half a satoshi. -/
theorem estimateFee_zero_iff (weight : Nat) (rate : Amount) :
    estimateFee weight rate = ⟨0⟩ ↔ vbytes weight * rate.msat < 500 := by
  simp only [estimateFee, Amount.ofSats, Amount.mk.injEq]
  omega

private theorem estimateFee_mono {a b : Nat} {r s : Amount}
    (h : vbytes a * r.msat ≤ vbytes b * s.msat) :
    (estimateFee a r).msat ≤ (estimateFee b s).msat := by
  simp only [estimateFee, Amount.ofSats]
  omega

theorem estimateFee_mono_weight {a b : Nat} (rate : Amount) (h : a ≤ b) :
    (estimateFee a rate).msat ≤ (estimateFee b rate).msat :=
  estimateFee_mono (Nat.mul_le_mul_right _ (vbytes_mono h))

theorem estimateFee_mono_rate (weight : Nat) {r s : Amount} (h : r.msat ≤ s.msat) :
    (estimateFee weight r).msat ≤ (estimateFee weight s).msat :=
  estimateFee_mono (Nat.mul_le_mul_left _ h)

end Bitcoin.Fee
