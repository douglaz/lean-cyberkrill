/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.FiatProofs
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

example : type_of% @MoveUtxos.order_perm = (∀ (values : Array (CoreRpc.Input × Amount))
    (cap : Option Amount), (MoveUtxos.order values cap).Perm values.toList) := rfl

example : type_of% @MoveUtxos.order_descending = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), (MoveUtxos.order values (some m)).Pairwise (fun a b => a.2.msat ≥ b.2.msat)) := rfl

example : type_of% @MoveUtxos.select_conserves = (∀ (values : Array (CoreRpc.Input × Amount))
    (cap : Option Amount), ∃ chosen rest, chosen.Sublist (MoveUtxos.order values cap) ∧
      (chosen ++ rest).Perm values.toList ∧
      MoveUtxos.select (MoveUtxos.order values cap) cap =
        ((chosen.map (·.1)).toArray, ⟨MoveUtxos.sum chosen⟩)) := rfl

example : type_of% @MoveUtxos.select_none_all = (∀ values : Array (CoreRpc.Input × Amount),
    MoveUtxos.select (MoveUtxos.order values none) none =
      (values.map (·.1), ⟨MoveUtxos.sum values.toList⟩)) := rfl

example : type_of% @MoveUtxos.select_some_threshold = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), ∃ n, n ≤ values.size ∧
      MoveUtxos.select (MoveUtxos.order values (some m)) (some m) =
        ((((MoveUtxos.order values (some m)).take n).map (·.1)).toArray,
          ⟨MoveUtxos.sum ((MoveUtxos.order values (some m)).take n)⟩) ∧
      (∀ k < n, MoveUtxos.sum ((MoveUtxos.order values (some m)).take k) < m.msat) ∧
      (n < values.size →
        m.msat ≤ MoveUtxos.sum ((MoveUtxos.order values (some m)).take n))) := rfl

example : type_of% @MoveUtxos.select_some_empty_iff = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), (MoveUtxos.select (MoveUtxos.order values (some m)) (some m)).1 = #[] ↔
      values = #[] ∨ m.msat = 0) := rfl

example : type_of% @MoveUtxos.resolveFee_spec = (∀ (inputs : Nat) (feeRate fee : Option Amount)
    (a : Amount), MoveUtxos.resolveFee inputs feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee (Fee.estimateWeight inputs 1) rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000)) := rfl

example : type_of% @MoveUtxos.computeOutput_spec = (∀ total fee out : Amount,
    MoveUtxos.computeOutput total fee = .ok out ↔
      out.msat + fee.msat = total.msat ∧ 0 < out.msat) := rfl

/-! ## Fiat conversion -/

example : type_of% @Exact.round_spec = (∀ {a : Exact}, 0 < a.denominator →
    2 * a.round * a.denominator ≤ 2 * a.numerator + a.denominator ∧
      2 * a.numerator + a.denominator < 2 * (a.round + 1) * a.denominator) := rfl

example : type_of% @Exact.div_spec = (∀ {a b : Exact}, 0 < a.denominator → 0 < b.numerator →
    0 < (a.div b).denominator ∧ (a.div b).numerator * (a.denominator * b.numerator) =
      a.numerator * b.denominator * (a.div b).denominator) := rfl

example : @HalfUp = fun q n d => 2 * q * d ≤ 2 * n + d ∧ 2 * n + d < 2 * (q + 1) * d := rfl

example : (∀ r msat, Settles .millisat r msat = (msat = r)) ∧
    (∀ r msat, Settles .wholeSat r msat =
      ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r + 500 ∧ r + 500 < (s + 1) * 1000) ∧
    (∀ r msat, Settles .floorSat r msat =
      ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r ∧ r < (s + 1) * 1000) :=
  ⟨fun _ _ => rfl, fun _ _ => rfl, fun _ _ => rfl⟩

example : type_of% @convertFiat_iff = (∀ (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision) (res : Amount),
    convertFiat fiat currency price prec = .ok res ↔
      currency = fiat.currency ∧ 0 < price.numerator ∧ 0 < price.denominator ∧
      0 < fiat.amount.denominator ∧ res.msat ≤ 18446744073709551615 ∧
      (fiat.amount.numerator ≠ 0 → 0 < res.msat) ∧
      ∃ r, r ≤ 18446744073709551615 ∧ Settles prec r res.msat ∧
        HalfUp r (fiat.amount.numerator * price.denominator * 100000000000)
          (fiat.amount.denominator * price.numerator)) := rfl

example : type_of% @convertFiat_zero_fiat = (∀ (fiat : FiatAmount) (price : Exact)
    (prec : FiatConversionPrecision), fiat.amount.numerator = 0 → 0 < fiat.amount.denominator →
    0 < price.numerator → 0 < price.denominator →
      convertFiat fiat fiat.currency price prec = .ok ⟨0⟩) := rfl
