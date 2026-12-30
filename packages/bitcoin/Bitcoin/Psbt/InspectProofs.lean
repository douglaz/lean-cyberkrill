/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.Inspect

/-! What `onchain-decode-psbt` prints as values and fee, and what the PSBT commands accept from
the node, stated about the functions they call. -/

namespace Bitcoin.Psbt

theorem spentOutput?_eq_some (input : TxInput) (previous : Transaction) (spent : TxOutput) :
    spentOutput? input previous = some spent ↔
      Sha256.sha256d (serializeTransaction previous) = input.previousOutput.txid ∧
        previous.outputs[input.previousOutput.index.toNat]? = some spent := by
  unfold spentOutput? Transaction.txid
  split <;> simp_all

/-- A previous transaction gives an input a value only when its double-SHA-256 identifier is
the one the input names and the index is in range; a witness output beside it must carry the
same amount and script. A forged previous transaction therefore gives no value. -/
theorem inputValue?_nonWitnessUtxo (input : TxInput) (fields : InputFields)
    (previous : Transaction) (given : fields.nonWitnessUtxo = some previous) (value : Nat) :
    inputValue? input fields = some value ↔
      ∃ spent, Sha256.sha256d (serializeTransaction previous) = input.previousOutput.txid ∧
        previous.outputs[input.previousOutput.index.toNat]? = some spent ∧
        value = spent.amount.toNat ∧
        ∀ output, fields.witnessUtxo = some output →
          output.amount = spent.amount ∧ output.scriptPubKey = spent.scriptPubKey := by
  unfold inputValue?
  rw [given]
  cases witness : fields.witnessUtxo with
  | none =>
    simp only [Option.map_eq_some_iff, spentOutput?_eq_some, reduceCtorEq, false_imp_iff,
      implies_true, and_true]
    constructor
    · rintro ⟨spent, ⟨hash, index⟩, rfl⟩
      exact ⟨spent, hash, index, rfl⟩
    · rintro ⟨spent, hash, index, rfl⟩
      exact ⟨spent, ⟨hash, index⟩, rfl⟩
  | some output =>
    simp only [Option.bind_eq_some_iff, spentOutput?_eq_some, Option.some.injEq, forall_eq']
    constructor
    · rintro ⟨spent, ⟨hash, index⟩, result⟩
      split at result
      · rename_i agree
        exact ⟨spent, hash, index, by simp_all, agree.1.symm, agree.2.symm⟩
      · simp at result
    · rintro ⟨spent, hash, index, rfl, amount, script⟩
      exact ⟨spent, ⟨hash, index⟩, by simp [amount, script]⟩

/-- Without a previous transaction the value is the witness output's own amount, or none. -/
theorem inputValue?_witnessUtxo (input : TxInput) (fields : InputFields)
    (absent : fields.nonWitnessUtxo = none) :
    inputValue? input fields = fields.witnessUtxo.map (·.amount.toNat) := by
  unfold inputValue?
  rw [absent]
  cases fields.witnessUtxo <;> rfl

private theorem sumFrom_eq (start : Nat) (values : List (Option Nat)) :
    sumFrom start values = (sumAll values).map (start + ·) := by
  unfold sumAll
  induction values generalizing start with
  | nil => rfl
  | cons value rest ih =>
    cases value with
    | none => rfl
    | some value =>
      rw [sumFrom, sumFrom, ih (start + value), ih (0 + value), Option.map_map]
      exact congrArg (Option.map · _) (funext fun total => by simp only [Function.comp]; omega)

theorem sumAll_eq_some (values : List (Option Nat)) (total : Nat) :
    sumAll values = some total ↔ ∃ known : List Nat, values = known.map some ∧ total = known.sum := by
  induction values generalizing total with
  | nil =>
    simp only [sumAll, sumFrom, Option.some.injEq]
    constructor
    · rintro rfl
      exact ⟨[], rfl, rfl⟩
    · rintro ⟨known, shape, rfl⟩
      cases known <;> simp_all
  | cons value rest ih =>
    cases value with
    | none =>
      simp only [sumAll, sumFrom, reduceCtorEq, false_iff]
      rintro ⟨known, shape, _⟩
      cases known <;> simp at shape
    | some value =>
      rw [sumAll, sumFrom, sumFrom_eq, Nat.zero_add]
      simp only [Option.map_eq_some_iff, ih]
      constructor
      · rintro ⟨_, ⟨known, rfl, rfl⟩, rfl⟩
        exact ⟨value :: known, by simp⟩
      · rintro ⟨known, shape, rfl⟩
        cases known with
        | nil => simp at shape
        | cons first known =>
          simp only [List.map_cons, List.cons.injEq, Option.some.injEq] at shape
          exact ⟨known.sum, ⟨known, shape.2, rfl⟩, by simp [shape.1]⟩

/-- No input carries a previous transaction or a witness output, with one field map per input. -/
theorem noInputUtxos_spec (tx : Transaction) (inputs : List InputFields) :
    noInputUtxos tx inputs = true ↔ tx.inputs.size = inputs.length ∧
      ∀ fields ∈ inputs, fields.nonWitnessUtxo = none ∧ fields.witnessUtxo = none := by
  simp [noInputUtxos]

/-- A fee is shown exactly when every input has a justified value and the fee and the outputs
add up to the inputs, as natural numbers. An overspending transaction and an unjustified input
both give no fee, never zero. -/
theorem fee?_spec (tx : Transaction) (inputs : List InputFields) (fee : Nat) :
    fee? tx inputs = some fee ↔ tx.inputs.size = inputs.length ∧
      ∃ values : List Nat, inputValues tx inputs = values.map some ∧
        fee + totalOut tx = values.sum := by
  unfold fee? totalIn?
  by_cases sizes : tx.inputs.size = inputs.length
  · simp only [sizes, ite_true, true_and]
    cases known : sumAll (inputValues tx inputs) with
    | none =>
      simp only [reduceCtorEq, false_iff]
      rintro ⟨values, shape, _⟩
      have := (sumAll_eq_some _ values.sum).mpr ⟨values, shape, rfl⟩
      simp [known] at this
    | some total =>
      obtain ⟨values, shape, rfl⟩ := (sumAll_eq_some _ total).mp known
      have unique : ∀ other : List Nat, inputValues tx inputs = other.map some → other = values := by
        intro other same
        exact (List.map_inj_right (fun _ _ => Option.some.inj)).mp (same.symm.trans shape)
      constructor
      · intro result
        refine ⟨values, shape, ?_⟩
        by_cases covered : totalOut tx ≤ values.sum <;> simp [covered] at result
        omega
      · rintro ⟨other, same, balance⟩
        rw [unique other same] at balance
        have covered : totalOut tx ≤ values.sum := by omega
        simp only [covered, ite_true, Option.some.injEq]
        omega
  · simp [sizes]

/-- A transaction is accepted exactly when its locktime is zero and it follows the request.
In exact mode it spends the requested outpoints in order with final sequences and pays the
requested scripts and amounts. In funded mode the inputs are distinct outpoints containing
every requested outpoint, and the outputs are the requested ones, plus one more if a position
was reported, which pays the change script when one was asked for. -/
theorem matchesRequest_spec (mode : Mode) (request : Request) (tx : Transaction) :
    matchesRequest mode request tx = true ↔
      tx.locktime = 0 ∧ match mode with
      | .exact => (∀ input ∈ tx.inputs.toList, input.sequence = 0xffffffff) ∧
          outpoints tx = request.inputs ∧ (payments tx).Perm request.outputs
      | .funded change position =>
        (outpoints tx).Nodup ∧ (∀ point ∈ request.inputs, point ∈ outpoints tx) ∧
          match position with
          | none => (payments tx).Perm request.outputs
          | some index => ∃ extra, (payments tx)[index]? = some extra ∧
              ((payments tx).eraseIdx index).Perm request.outputs ∧
              ∀ script, change = some script → extra.1 = script := by
  cases mode with
  | exact =>
    simp only [matchesRequest, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq, List.all_eq_true,
      and_assoc]
  | funded change position =>
    cases position with
    | none => simp [matchesRequest, and_assoc]
    | some index =>
      cases extra : (payments tx)[index]? with
      | none => simp [matchesRequest, extra]
      | some extra =>
        cases change <;> simp [matchesRequest, extra, and_assoc]

end Bitcoin.Psbt
