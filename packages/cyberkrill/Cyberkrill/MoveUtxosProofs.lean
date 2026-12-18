/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import Bitcoin.FeeProofs
import Cyberkrill.MoveUtxos

/-! `onchain-move-utxos` sends everything it selects, less the fee, to one output. These theorems
are about the functions `MoveUtxos.fetch` calls between Core's answers and the new PSBT. -/
namespace Cyberkrill.MoveUtxos
open Bitcoin

/-- The exact sum of the amounts in a list of inputs. -/
def sum (values : List (CoreRpc.Input × Amount)) : Nat := (values.map (·.2.msat)).sum

/-- Ordering neither drops, repeats nor invents an input. -/
theorem order_perm (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    (order values cap).Perm values.toList := by
  cases cap with
  | none => exact .refl _
  | some _ => exact List.mergeSort_perm _ _

/-- Under a threshold the largest inputs come first. -/
theorem order_descending (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    (order values (some m)).Pairwise (fun a b => a.2.msat ≥ b.2.msat) := by
  have h := List.pairwise_mergeSort (le := fun a b : CoreRpc.Input × Amount => a.2.msat ≥ b.2.msat)
    (fun _ _ _ hab hbc => by simp only [decide_eq_true_eq] at *; omega)
    (fun _ _ => by simp only [Bool.or_eq_true, decide_eq_true_eq]; omega) values.toList
  simpa [order] using h

private theorem sum_cons (x : CoreRpc.Input × Amount) (xs : List (CoreRpc.Input × Amount)) :
    sum (x :: xs) = x.2.msat + sum xs := by simp [sum]

private theorem sum_perm {xs ys : List (CoreRpc.Input × Amount)} (h : xs.Perm ys) : sum xs = sum ys :=
  (h.map _).sum_nat

/-- The selection loop from any starting point: it takes `n` inputs, stopping at the first
total that reaches the threshold. -/
private theorem loop (cap : Option Amount) (rest : List (CoreRpc.Input × Amount)) :
    ∀ (inputs : Array CoreRpc.Input) (total : Amount), ∃ n, n ≤ rest.length ∧
      (forIn (m := Id) rest (inputs, total) fun x s =>
        if cap.any (fun cap => cap.msat ≤ s.2.msat) then pure (ForInStep.done (s.1, s.2))
        else pure (ForInStep.yield (s.1.push x.1, ⟨s.2.msat + x.2.msat⟩))).run =
        (inputs ++ ((rest.take n).map (·.1)).toArray, ⟨total.msat + sum (rest.take n)⟩) ∧
      (∀ k < n, ∀ m, cap = some m → total.msat + sum (rest.take k) < m.msat) ∧
      (n < rest.length → ∃ m, cap = some m ∧ m.msat ≤ total.msat + sum (rest.take n)) := by
  induction rest with
  | nil => intro inputs total; exact ⟨0, by simp [sum]⟩
  | cons x rest ih =>
    intro inputs total
    by_cases stop : cap.any (fun cap => cap.msat ≤ total.msat) = true
    · refine ⟨0, by simp, by simp [stop, sum], by simp, fun _ => ?_⟩
      simpa [Option.any_eq_true, sum] using stop
    · obtain ⟨n, hn, result, below, reached⟩ := ih (inputs.push x.1) ⟨total.msat + x.2.msat⟩
      refine ⟨n + 1, by simpa using hn, ?_, ?_, ?_⟩
      · simp only [List.forIn_cons, stop]
        simpa [sum_cons, Nat.add_assoc] using result
      · intro k hk m hm
        cases k with
        | zero => simpa [hm, sum] using stop
        | succ k =>
          have := below k (by omega) m hm
          simp only [List.take_succ_cons, sum_cons] at *
          omega
      · intro h
        obtain ⟨m, hm, hle⟩ := reached (by simpa using h)
        refine ⟨m, hm, ?_⟩
        simp only [List.take_succ_cons, sum_cons] at *
        omega

private theorem select_take (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    ∃ n, n ≤ values.size ∧
      select (order values cap) cap = ((((order values cap).take n).map (·.1)).toArray,
        ⟨sum ((order values cap).take n)⟩) ∧
      (∀ k < n, ∀ m, cap = some m → sum ((order values cap).take k) < m.msat) ∧
      (n < values.size → ∃ m, cap = some m ∧ m.msat ≤ sum ((order values cap).take n)) := by
  have size : (order values cap).length = values.size := by simpa using (order_perm values cap).length_eq
  have h := loop cap (order values cap) #[] ⟨0⟩
  simp only [size, Nat.zero_add, Array.empty_append] at h
  simpa [select] using h

/-- Conservation: the offered inputs split into those selected and those left behind, each entry
used once, and the total is the exact sum of the amounts selected. -/
theorem select_conserves (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    ∃ chosen rest, chosen.Sublist (order values cap) ∧ (chosen ++ rest).Perm values.toList ∧
      select (order values cap) cap = ((chosen.map (·.1)).toArray, ⟨sum chosen⟩) := by
  obtain ⟨n, _, result, _⟩ := select_take values cap
  exact ⟨_, (order values cap).drop n, List.take_sublist n _, by simpa using order_perm values cap,
    result⟩

/-- Without a threshold every input is spent, in the order given. -/
theorem select_none_all (values : Array (CoreRpc.Input × Amount)) :
    select (order values none) none = (values.map (·.1), ⟨sum values.toList⟩) := by
  obtain ⟨n, hn, result, _, reached⟩ := select_take values none
  have all : n = values.size := by
    by_cases h : n < values.size
    · simpa using reached h
    · omega
  subst all
  simpa [order, List.take_of_length_le, ← Array.toList_map] using result

/-- With a threshold the selection is the shortest prefix, largest first, whose total reaches it,
or every input when none does. The total is never cut down to the threshold. -/
theorem select_some_threshold (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    ∃ n, n ≤ values.size ∧
      select (order values (some m)) (some m) = ((((order values (some m)).take n).map (·.1)).toArray,
        ⟨sum ((order values (some m)).take n)⟩) ∧
      (∀ k < n, sum ((order values (some m)).take k) < m.msat) ∧
      (n < values.size → m.msat ≤ sum ((order values (some m)).take n)) := by
  obtain ⟨n, hn, result, below, reached⟩ := select_take values (some m)
  exact ⟨n, hn, result, fun k hk => below k hk m rfl, fun h => by simpa using reached h⟩

/-- A threshold above everything offered selects everything. -/
theorem select_some_all (values : Array (CoreRpc.Input × Amount)) (m : Amount)
    (h : sum values.toList < m.msat) : select (order values (some m)) (some m) =
      (((order values (some m)).map (·.1)).toArray, ⟨sum values.toList⟩) := by
  obtain ⟨n, hn, result, _, reached⟩ := select_some_threshold values m
  have perm := order_perm values (some m)
  have total := sum_perm perm
  have size : (order values (some m)).length = values.size := by simpa using perm.length_eq
  have split : sum (order values (some m)) = sum ((order values (some m)).take n) +
      sum ((order values (some m)).drop n) := by
    simp only [sum, ← List.sum_append_nat, ← List.map_append, List.take_append_drop]
  have all : n = values.size := by
    by_cases short : n < values.size
    · have := reached short
      omega
    · omega
  rw [result, List.take_of_length_le (by omega), total]

/-- A threshold selects nothing exactly when nothing is offered or it is zero. -/
theorem select_some_empty_iff (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    (select (order values (some m)) (some m)).1 = #[] ↔ values = #[] ∨ m.msat = 0 := by
  obtain ⟨n, hn, result, below, reached⟩ := select_some_threshold values m
  have size : (order values (some m)).length = values.size := by
    simpa using (order_perm values (some m)).length_eq
  have empty : (select (order values (some m)) (some m)).1 = #[] ↔ n = 0 := by
    rw [result, ← Array.size_eq_zero_iff]
    simp only [List.size_toArray, List.length_map, List.length_take]
    omega
  rw [empty, ← Array.size_eq_zero_iff]
  constructor
  · rintro rfl
    by_cases h : 0 < values.size
    · have := reached h
      simp only [List.take_zero, sum, List.map_nil, List.sum_nil] at this
      omega
    · omega
  · intro h
    by_cases pos : 0 < n
    · have := below 0 pos
      omega
    · omega

/-- The fee is the predicted one or the given one rounded down to a whole satoshi, and is refused
unless exactly one is given. -/
theorem resolveFee_spec (inputs : Nat) (feeRate fee : Option Amount) (a : Amount) :
    resolveFee inputs feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee (Fee.estimateWeight inputs 1) rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000) := by
  cases feeRate <;> cases fee <;> simp [resolveFee, eq_comm]
  rename_i given
  constructor
  · rintro rfl
    exact ⟨_, rfl, by omega⟩
  · rintro ⟨s, rfl, _⟩
    congr 1
    omega

/-- Nothing is lost: output and fee add up to the selected total, the output is never empty, and
a fee that leaves nothing to send is refused. -/
theorem computeOutput_spec (total fee out : Amount) :
    computeOutput total fee = .ok out ↔ out.msat + fee.msat = total.msat ∧ 0 < out.msat := by
  cases out
  unfold computeOutput
  split
  · simp only [Except.ok.injEq, Amount.mk.injEq]
    omega
  · simp only [reduceCtorEq, false_iff]
    omega

/-! ## Witnesses, checked by the kernel

Ties keep the order given, a threshold may be overshot, and one out of reach takes everything.
The sort does not reduce by `decide`, so the selections are rewritten instead. -/

open scoped DecideExcept

private def offered : Array (CoreRpc.Input × Amount) := #[
  ({ txid := "a", vout := 0 }, ⟨2000⟩), ({ txid := "b", vout := 1 }, ⟨1000⟩),
  ({ txid := "c", vout := 2 }, ⟨2000⟩)]

private def selected (cap : Option Amount) : Array Nat × Nat :=
  let (inputs, total) := select (order offered cap) cap
  (inputs.map (·.vout), total.msat)

private theorem offered_order (m : Amount) : order offered (some m) =
    [({ txid := "a", vout := 0 }, ⟨2000⟩), ({ txid := "c", vout := 2 }, ⟨2000⟩),
      ({ txid := "b", vout := 1 }, ⟨1000⟩)] := by
  simp [order, offered, List.mergeSort, List.MergeSort.Internal.splitInTwo]

example : selected none = (#[0, 1, 2], 5000) := by simp [selected, select, order, offered]
example : selected (some ⟨0⟩) = (#[], 0) := by simp [selected, select, offered_order]
example : selected (some ⟨2000⟩) = (#[0], 2000) := by simp [selected, select, offered_order]
example : selected (some ⟨3000⟩) = (#[0, 2], 4000) := by simp [selected, select, offered_order]
example : selected (some ⟨6000⟩) = (#[0, 2, 1], 5000) := by simp [selected, select, offered_order]
example : sum offered.toList < 6000 ∧ ¬ sum offered.toList < 5000 := by decide

example : resolveFee 1 (some ⟨1150⟩) none = .ok ⟨127000⟩ := by decide
example : resolveFee 1 none (some ⟨1999⟩) = .ok ⟨1000⟩ := by decide
example : resolveFee 1 none none = .error (.onchain "missingFee: Specify either --fee-rate or --fee") ∧
    resolveFee 1 (some ⟨1000⟩) (some ⟨1000⟩) =
      .error (.onchain "feeConflict: Specify only one fee method") := by decide

example : computeOutput ⟨5000⟩ ⟨4000⟩ = .ok ⟨1000⟩ := by decide
example : computeOutput ⟨5000⟩ ⟨5000⟩ =
    .error (.onchain "insufficientFunds: Selected total must exceed the fee") ∧
    (computeOutput ⟨5000⟩ ⟨6000⟩).isOk = false := by decide

end Cyberkrill.MoveUtxos
