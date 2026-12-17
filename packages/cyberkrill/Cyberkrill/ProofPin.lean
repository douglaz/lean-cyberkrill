/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.MoveUtxosProofs

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. Definitions a
statement depends on are pinned too where weakening them would weaken it. -/

namespace Cyberkrill
open Bitcoin

/-! ## Coin selection, fee and output of `onchain-move-utxos` -/

example : @MoveUtxos.sum = fun values => (values.map (·.2.msat)).sum := rfl

example : @MoveUtxos.order = fun values maximum => match maximum with
    | none => values.toList
    | some _ => values.toList.mergeSort (fun a b => a.2.msat ≥ b.2.msat) := rfl

example : type_of% @MoveUtxos.select_conserves = (∀ (values : Array (CoreRpc.Input × Amount))
    (cap : Option Amount), ∃ chosen rest, (chosen ++ rest).Perm values.toList ∧
      MoveUtxos.select values cap = ((chosen.map (·.1)).toArray, ⟨MoveUtxos.sum chosen⟩)) := rfl

example : type_of% @MoveUtxos.select_none_all = (∀ values : Array (CoreRpc.Input × Amount),
    MoveUtxos.select values none = (values.map (·.1), ⟨MoveUtxos.sum values.toList⟩)) := rfl

example : type_of% @MoveUtxos.select_some_threshold = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), ∃ n, n ≤ values.size ∧
      MoveUtxos.select values (some m) =
        ((((MoveUtxos.order values (some m)).take n).map (·.1)).toArray,
          ⟨MoveUtxos.sum ((MoveUtxos.order values (some m)).take n)⟩) ∧
      (∀ k < n, MoveUtxos.sum ((MoveUtxos.order values (some m)).take k) < m.msat) ∧
      (n < values.size →
        m.msat ≤ MoveUtxos.sum ((MoveUtxos.order values (some m)).take n))) := rfl

example : type_of% @MoveUtxos.select_some_empty_iff = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), (MoveUtxos.select values (some m)).1 = #[] ↔ values = #[] ∨ m.msat = 0) := rfl

example : type_of% @MoveUtxos.resolveFee_spec = (∀ (inputs : Nat) (feeRate fee : Option Amount)
    (a : Amount), MoveUtxos.resolveFee inputs feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee (Fee.estimateWeight inputs 1) rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000)) := rfl

example : type_of% @MoveUtxos.computeOutput_spec = (∀ total fee out : Amount,
    MoveUtxos.computeOutput total fee = .ok out ↔
      out.msat + fee.msat = total.msat ∧ 0 < out.msat) := rfl

end Cyberkrill
