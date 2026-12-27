/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.Signed

/-! What `onchain-check-signed` accepts, stated about the functions it calls. -/

namespace Bitcoin.Psbt

private theorem firstInput_eq_none (index : Nat) (built signed : List TxInput)
    (sizes : built.length = signed.length) :
    firstInput index built signed = none ↔
      built.map (fun input => (input.previousOutput, input.sequence)) =
        signed.map (fun input => (input.previousOutput, input.sequence)) := by
  induction built generalizing index signed with
  | nil => cases signed <;> simp_all [firstInput]
  | cons a built ih =>
    cases signed with
    | nil => simp at sizes
    | cons b signed =>
      simp only [List.length_cons, Nat.add_right_cancel_iff] at sizes
      simp only [firstInput, List.map_cons, List.cons.injEq, Prod.mk.injEq]
      split
      · simp_all
      · split <;> simp_all

private theorem firstOutput_eq_none (index : Nat) (built signed : List TxOutput)
    (sizes : built.length = signed.length) :
    firstOutput index built signed = none ↔
      built.map (fun output => (output.scriptPubKey, output.amount)) =
        signed.map (fun output => (output.scriptPubKey, output.amount)) := by
  induction built generalizing index signed with
  | nil => cases signed <;> simp_all [firstOutput]
  | cons a built ih =>
    cases signed with
    | nil => simp at sizes
    | cons b signed =>
      simp only [List.length_cons, Nat.add_right_cancel_iff] at sizes
      simp only [firstOutput, List.map_cons, List.cons.injEq, Prod.mk.injEq]
      split
      · simp_all
      · split <;> simp_all

/-- No difference is found exactly when version, lock time, each input's outpoint and sequence, and
each output's script and satoshis are equal, in order and number. So a change in any of them is
always reported, and nothing else is. -/
theorem firstChange_eq_none (built signed : Transaction) :
    firstChange built signed = none ↔
      built.version = signed.version ∧ built.locktime = signed.locktime ∧
      built.inputs.toList.map (fun input => (input.previousOutput, input.sequence)) =
        signed.inputs.toList.map (fun input => (input.previousOutput, input.sequence)) ∧
      built.outputs.toList.map (fun output => (output.scriptPubKey, output.amount)) =
        signed.outputs.toList.map (fun output => (output.scriptPubKey, output.amount)) := by
  unfold firstChange
  by_cases version : built.version = signed.version
  · by_cases inputs : built.inputs.size = signed.inputs.size
    · by_cases outputs : built.outputs.size = signed.outputs.size
      · have first := firstInput_eq_none 0 built.inputs.toList signed.inputs.toList (by simpa)
        have second := firstOutput_eq_none 0 built.outputs.toList signed.outputs.toList (by simpa)
        simp only [version, inputs, outputs, ne_eq, not_true_eq_false, ite_false, true_and,
          Option.or_eq_none_iff, first, second, ite_not, ite_eq_left_iff, reduceCtorEq, imp_false,
          Decidable.not_not]
        exact ⟨fun ⟨a, b, c⟩ => ⟨c, a, b⟩, fun ⟨c, a, b⟩ => ⟨a, b, c⟩⟩
      · simp only [version, inputs, outputs, ne_eq, not_true_eq_false, not_false_eq_true, ite_false,
          ite_true, reduceCtorEq, false_iff]
        intro ⟨_, _, _, same⟩
        exact outputs (by simpa using congrArg List.length same)
    · simp only [version, inputs, ne_eq, not_true_eq_false, not_false_eq_true, ite_false, ite_true,
        reduceCtorEq, false_iff]
      intro ⟨_, _, same, _⟩
      exact inputs (by simpa using congrArg List.length same)
  · simp [version]

private theorem back?_eq_some (bytes : ByteArray) (byte : UInt8) :
    bytes.data.back? = some byte ↔ ∃ rest : ByteArray, bytes = rest.push byte := by
  constructor
  · intro last
    obtain ⟨rest, shape⟩ := Array.back?_eq_some_iff.mp last
    exact ⟨⟨rest⟩, by cases bytes; simp_all [ByteArray.push]⟩
  · rintro ⟨rest, rfl⟩
    simp [ByteArray.push]

/-- A signature is taken to cover the whole transaction exactly when its last byte is ALL (0x01), or
when it is a Schnorr signature of 64 bytes, which has no hash type byte. -/
theorem Signature.coversAll_iff (signature : Signature) :
    signature.coversAll = true ↔ match signature with
      | .ecdsa bytes => ∃ der : ByteArray, bytes = der.push 1
      | .schnorr bytes => bytes.size = 64 ∨
          bytes.size = 65 ∧ ∃ rest : ByteArray, bytes = rest.push 1 := by
  cases signature <;> simp [Signature.coversAll, back?_eq_some]

private theorem forall_zipIdx {α : Type} (entries : List α) (holds : α → Prop) :
    (∀ entry ∈ entries.zipIdx, holds entry.1) ↔ ∀ entry ∈ entries, holds entry := by
  constructor
  · intro all entry member
    rw [← List.zipIdx_map_fst 0 entries] at member
    obtain ⟨pair, inside, rfl⟩ := List.mem_map.mp member
    exact all pair inside
  · exact fun all pair inside => all pair.1 (List.fst_mem_of_mem_zipIdx inside)

private theorem firstValueChange_eq_none (inputs : List (TxInput × InputFields × InputFields)) :
    firstValueChange inputs = none ↔ ∀ entry ∈ inputs, ∀ a b,
      inputValue? entry.1 entry.2.1 = some a → inputValue? entry.1 entry.2.2 = some b → a = b := by
  rw [firstValueChange, List.findSome?_eq_none_iff, ← forall_zipIdx inputs]
  refine forall_congr' fun entry => forall_congr' fun _ => ?_
  obtain ⟨⟨input, before, after⟩, index⟩ := entry
  cases first : inputValue? input before <;> cases second : inputValue? input after <;>
    simp [first, second]

private theorem firstOpenSignature_eq_none (reports : List InputReport) :
    firstOpenSignature reports = none ↔
      ∀ report ∈ reports, ∀ signature ∈ report.records ++ report.final,
        signature.coversAll = true := by
  rw [firstOpenSignature, List.findSome?_eq_none_iff, ← forall_zipIdx reports]
  refine forall_congr' fun entry => forall_congr' fun _ => ?_
  simp [or_imp, forall_and]

/-- A signed transaction is accepted exactly when it is the transaction that was built, no input has
two justified values that differ, some input holds a signature record or final data, and every
signature recognised in it covers the whole transaction. -/
theorem checkSigned_ok (isDer : ByteArray → Bool) (built signed : Filled)
    (reports : List InputReport) :
    checkSigned isDer built signed = .ok reports ↔
      firstChange built.transaction signed.transaction = none ∧
      (∀ entry ∈ built.inputs signed, ∀ a b, inputValue? entry.1 entry.2.1 = some a →
        inputValue? entry.1 entry.2.2 = some b → a = b) ∧
      reports = (built.inputs signed).map (fun (input, before, after) =>
        inputReport isDer input before after) ∧
      (∃ report ∈ reports, report.progress ≠ .unsigned) ∧
      ∀ report ∈ reports, ∀ signature ∈ report.records ++ report.final,
        signature.coversAll = true := by
  have values := firstValueChange_eq_none (built.inputs signed)
  unfold checkSigned
  cases change : firstChange built.transaction signed.transaction with
  | some _ => simp
  | none =>
    simp only [true_and]
    rw [← values]
    generalize (built.inputs signed).map _ = found
    cases firstValueChange (built.inputs signed) with
    | some _ => simp
    | none =>
      simp only [Option.none_or, true_and]
      split
      · rename_i refusal reason
        simp only [reduceCtorEq, false_iff]
        rintro ⟨rfl, ⟨report, member, signed⟩, covers⟩
        split at reason
        · rename_i none
          exact signed (by simpa using List.all_eq_true.mp none report member)
        · simp [(firstOpenSignature_eq_none _).mpr covers] at reason
      · rename_i reason
        split at reason
        · simp at reason
        · rename_i some
          simp only [Except.ok.injEq]
          constructor
          · rintro rfl
            exact ⟨rfl, by simpa using some, (firstOpenSignature_eq_none _).mp reason⟩
          · exact fun accepted => accepted.1.symm

end Bitcoin.Psbt
