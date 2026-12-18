/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import Cyberkrill.Fiat

/-! Fiat amounts become millisatoshis through exact fractions. `convertFiat` is what
`convert-amount`, fiat `--outputs` and a fiat `--max-amount` run on a supplied quote. -/
namespace Cyberkrill

namespace Exact

theorem ofRatio_pos_den {d : Nat} (n : Nat) (h : 0 < d) : 0 < (ofRatio n d).denominator :=
  Nat.div_pos (Nat.le_of_dvd h (Nat.gcd_dvd_right n d)) (Nat.gcd_pos_of_pos_right n h)

/-- Reducing a fraction keeps its value. -/
theorem ofRatio_eq (n d : Nat) : (ofRatio n d).numerator * d = n * (ofRatio n d).denominator := by
  show n / n.gcd d * d = n * (d / n.gcd d)
  rw [Nat.div_mul_right_comm (Nat.gcd_dvd_left n d), Nat.mul_div_assoc n (Nat.gcd_dvd_right n d)]

theorem add_spec {a b : Exact} (ha : 0 < a.denominator) (hb : 0 < b.denominator) :
    0 < (a.add b).denominator ∧ (a.add b).numerator * (a.denominator * b.denominator) =
      (a.numerator * b.denominator + b.numerator * a.denominator) * (a.add b).denominator :=
  ⟨ofRatio_pos_den _ (Nat.mul_pos ha hb), ofRatio_eq _ _⟩

theorem mul_spec {a b : Exact} (ha : 0 < a.denominator) (hb : 0 < b.denominator) :
    0 < (a.mul b).denominator ∧ (a.mul b).numerator * (a.denominator * b.denominator) =
      a.numerator * b.numerator * (a.mul b).denominator :=
  ⟨ofRatio_pos_den _ (Nat.mul_pos ha hb), ofRatio_eq _ _⟩

theorem div_spec {a b : Exact} (ha : 0 < a.denominator) (hb : 0 < b.numerator) :
    0 < (a.div b).denominator ∧ (a.div b).numerator * (a.denominator * b.numerator) =
      a.numerator * b.denominator * (a.div b).denominator :=
  ⟨ofRatio_pos_den _ (Nat.mul_pos ha hb), ofRatio_eq _ _⟩

/-- Rounding goes to the nearest whole number, with an exact half going up. -/
theorem round_spec {a : Exact} (h : 0 < a.denominator) :
    2 * a.round * a.denominator ≤ 2 * a.numerator + a.denominator ∧
      2 * a.numerator + a.denominator < 2 * (a.round + 1) * a.denominator := by
  have pos : 0 < 2 * a.denominator := by omega
  have low := Nat.div_mul_le_self (2 * a.numerator + a.denominator) (2 * a.denominator)
  have high := Nat.lt_mul_div_succ (2 * a.numerator + a.denominator) pos
  simp only [round]
  grind

theorem lt_irrefl (a : Exact) : a.lt a = false := by simp [lt]

theorem lt_asymm {a b : Exact} (h : a.lt b = true) : b.lt a = false := by
  simp only [lt, decide_eq_true_eq, decide_eq_false_iff_not] at *
  omega

theorem lt_trans {a b c : Exact} (hab : a.lt b = true) (hbc : b.lt c = true) : a.lt c = true := by
  simp only [lt, decide_eq_true_eq] at *
  have ha : 0 < a.denominator := Nat.pos_of_mul_pos_left (Nat.zero_lt_of_lt hab)
  have h1 := Nat.mul_le_mul_right c.denominator (Nat.le_of_lt hab)
  have h2 := Nat.mul_lt_mul_of_pos_right hbc ha
  exact Nat.lt_of_mul_lt_mul_right (a := b.denominator) (by grind)

end Exact

/-- `q` is `n / d` rounded to the nearest whole number, with an exact half going up. -/
def HalfUp (q n d : Nat) : Prop := 2 * q * d ≤ 2 * n + d ∧ 2 * n + d < 2 * (q + 1) * d

private theorem HalfUp.unique {q r n d : Nat} (hq : HalfUp q n d) (hr : HalfUp r n d) : q = r := by
  have h1 := Nat.lt_of_mul_lt_mul_right (Nat.lt_of_le_of_lt hq.1 hr.2)
  have h2 := Nat.lt_of_mul_lt_mul_right (Nat.lt_of_le_of_lt hr.1 hq.2)
  omega

/-- What each precision makes of a whole number `r` of millisatoshis. -/
def Settles : FiatConversionPrecision → Nat → Nat → Prop
  | .millisat, r, msat => msat = r
  | .wholeSat, r, msat => ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r + 500 ∧ r + 500 < (s + 1) * 1000
  | .floorSat, r, msat => ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r ∧ r < (s + 1) * 1000

/-- The millisatoshis computed for a quote are the exact quotient, rounded half up. -/
private theorem rounded_spec {fiat price : Exact} (hf : 0 < fiat.denominator)
    (hn : 0 < price.numerator) :
    HalfUp ((fiat.div price).mul ⟨100000000000, 1⟩).round
      (fiat.numerator * price.denominator * 100000000000) (fiat.denominator * price.numerator) := by
  obtain ⟨hy, ey⟩ := Exact.div_spec hf hn
  obtain ⟨hx, ex⟩ := Exact.mul_spec (b := ⟨100000000000, 1⟩) hy Nat.one_pos
  have hr := Exact.round_spec hx
  have hd := Nat.mul_pos hf hn
  generalize fiat.div price = y at *
  generalize y.mul _ = x at *
  generalize fiat.denominator * price.numerator = d at *
  generalize fiat.numerator * price.denominator = n at *
  have e : x.numerator * d = n * 100000000000 * x.denominator :=
    Nat.eq_of_mul_eq_mul_right hy (by grind)
  constructor
  · exact Nat.le_of_mul_le_mul_right (c := x.denominator)
      (by have := Nat.mul_le_mul_right d hr.1; grind) hx
  · exact Nat.lt_of_mul_lt_mul_right (a := x.denominator)
      (by have := Nat.mul_lt_mul_of_pos_right hr.2 hd; grind)

private theorem floor_iff (k msat : Nat) : 1000 * (k / 1000) = msat ↔
    ∃ s, msat = 1000 * s ∧ s * 1000 ≤ k ∧ k < (s + 1) * 1000 :=
  ⟨fun h => ⟨k / 1000, by omega⟩, fun ⟨_, h⟩ => by omega⟩

private theorem wholeSat_iff (r : Nat) (res : Bitcoin.Amount) : wholeSat ⟨r⟩ = .ok res ↔
    (r ≠ 0 → 0 < res.msat) ∧ Settles .wholeSat r res.msat := by
  have run : wholeSat ⟨r⟩ = if r != 0 && (r + 500) / 1000 == 0 then .error .lessThanOneSat
    else .ok (Bitcoin.Amount.ofSats ((r + 500) / 1000)) := rfl
  cases res
  simp only [run, Settles, ← floor_iff, Bitcoin.Amount.ofSats]
  split <;> simp at * <;> omega

private theorem floorSat_iff (r : Nat) (res : Bitcoin.Amount) : floorSat ⟨r⟩ = .ok res ↔
    (r ≠ 0 → 0 < res.msat) ∧ Settles .floorSat r res.msat := by
  have run : floorSat ⟨r⟩ = if r != 0 && r / 1000 == 0 then .error .lessThanOneSat
    else .ok (Bitcoin.Amount.ofSats (r / 1000)) := rfl
  cases res
  simp only [run, Settles, ← floor_iff, Bitcoin.Amount.ofSats]
  split <;> simp at * <;> omega

/-- A conversion requires a usable quote in the amount's currency. The exact quotient in
millisatoshis is rounded half up, then adjusted to the requested precision. Both rounded amounts
must fit in 64 bits, and nonzero fiat must produce a positive result. -/
theorem convertFiat_iff (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision) (res : Bitcoin.Amount) :
    convertFiat fiat currency price prec = .ok res ↔
      currency = fiat.currency ∧ 0 < price.numerator ∧ 0 < price.denominator ∧
      0 < fiat.amount.denominator ∧ res.msat ≤ 18446744073709551615 ∧
      (fiat.amount.numerator ≠ 0 → 0 < res.msat) ∧
      ∃ r, r ≤ 18446744073709551615 ∧ Settles prec r res.msat ∧
        HalfUp r (fiat.amount.numerator * price.denominator * 100000000000)
          (fiat.amount.denominator * price.numerator) := by
  by_cases hc : currency = fiat.currency
  case neg => simp [convertFiat, hc]
  by_cases hv : price.numerator = 0 ∨ price.denominator = 0 ∨ fiat.amount.denominator = 0
  case pos =>
    simp only [convertFiat, hc, hv, bne_self_eq_false, Bool.or_eq_true, beq_iff_eq, or_assoc]
    simp
    omega
  have hn : 0 < price.numerator := by omega
  have hp : 0 < price.denominator := by omega
  have hf : 0 < fiat.amount.denominator := by omega
  have spec := rounded_spec (price := price) hf hn
  simp only [convertFiat, hc, hv, bne_self_eq_false, Bool.or_eq_true, beq_iff_eq, or_assoc]
  generalize ((fiat.amount.div price).mul ⟨100000000000, 1⟩).round = q at *
  have unique : ∀ r, HalfUp r (fiat.amount.numerator * price.denominator * 100000000000)
      (fiat.amount.denominator * price.numerator) ↔ r = q :=
    fun r => ⟨fun h => h.unique spec, fun h => h ▸ spec⟩
  have none : fiat.amount.numerator = 0 → q = 0 := by
    intro h
    refine spec.unique ⟨by simp [h], ?_⟩
    have := Nat.mul_pos hf hn
    simp only [h, Nat.zero_mul, Nat.mul_zero, Nat.zero_add]
    omega
  have bounded : ∀ m : Except Error Bitcoin.Amount, (m.bind fun result =>
      if result.msat > 18446744073709551615 then
        .error (.onchain "Converted fiat amount is outside the supported range")
      else .ok result) = .ok res ↔ m = .ok res ∧ res.msat ≤ 18446744073709551615 := by
    intro m
    cases m with
    | error => simp [Except.bind]
    | ok v =>
      by_cases h : v.msat > 18446744073709551615
      · simp only [Except.bind, h, ite_true, reduceCtorEq, false_iff, Except.ok.injEq]
        rintro ⟨rfl, _⟩
        omega
      · simp only [Except.bind, h, ite_false, Except.ok.injEq]
        constructor
        · rintro rfl
          exact ⟨rfl, by omega⟩
        · exact (·.1)
  simp only [unique, hn, hp, hf, true_and, exists_eq_right_right, Bool.false_eq_true,
    ite_false]
  by_cases big : q > 18446744073709551615
  · simp only [big, ite_true, reduceCtorEq, false_iff]
    omega
  by_cases lost : (fiat.amount.numerator != 0 && q == 0) = true
  · simp only [big, lost, ite_true, ite_false, reduceCtorEq, false_iff]
    simp only [Bool.and_eq_true, bne_iff_ne, beq_iff_eq] at lost
    rintro ⟨_, kept, _, settles⟩
    have := kept lost.1
    cases prec <;> simp only [Settles] at settles <;> omega
  simp only [big, lost, ite_false]
  simp only [Bool.and_eq_true, bne_iff_ne, beq_iff_eq] at lost
  cases prec
  · cases res
    simp only [Bool.false_eq_true, ite_false, bounded, Except.ok.injEq, Settles,
      Bitcoin.Amount.mk.injEq]
    omega
  all_goals
    simp only [Bool.false_eq_true, ite_false, bounded, wholeSat_iff, floorSat_iff]
    constructor
    · rintro ⟨⟨pos, settles⟩, le⟩
      exact ⟨le, fun h => pos (by omega), by omega, settles⟩
    · rintro ⟨le, pos, _, settles⟩
      exact ⟨⟨fun h => pos (by omega), settles⟩, le⟩

/-- What an accepted conversion guarantees. -/
theorem convertFiat_sound {fiat : FiatAmount} {currency : String} {price : Exact}
    {prec : FiatConversionPrecision} {res : Bitcoin.Amount}
    (h : convertFiat fiat currency price prec = .ok res) :
    currency = fiat.currency ∧ 0 < price.numerator ∧ 0 < price.denominator ∧
      0 < fiat.amount.denominator ∧ res.msat ≤ 18446744073709551615 ∧
      (fiat.amount.numerator ≠ 0 → 0 < res.msat) ∧
      ∃ r, r ≤ 18446744073709551615 ∧ Settles prec r res.msat ∧
        HalfUp r (fiat.amount.numerator * price.denominator * 100000000000)
          (fiat.amount.denominator * price.numerator) :=
  (convertFiat_iff ..).mp h

/-- A quote in another currency is never used. -/
theorem convertFiat_currency_mismatch (fiat : FiatAmount) {currency : String} (price : Exact)
    (prec : FiatConversionPrecision) (h : currency ≠ fiat.currency) :
    (convertFiat fiat currency price prec).isOk = false := by
  cases run : convertFiat fiat currency price prec with
  | error => rfl
  | ok res => exact absurd (convertFiat_sound run).1 h

/-- A zero price, or a zero denominator from a quote or an amount, is refused, not divided by. -/
theorem convertFiat_zero_price (fiat : FiatAmount) (currency : String) {price : Exact}
    (prec : FiatConversionPrecision)
    (h : price.numerator = 0 ∨ price.denominator = 0 ∨ fiat.amount.denominator = 0) :
    (convertFiat fiat currency price prec).isOk = false := by
  cases run : convertFiat fiat currency price prec with
  | error => rfl
  | ok res =>
    have := convertFiat_sound run
    omega

/-- A fiat amount worth less than half a millisatoshi is refused, not turned into nothing. -/
theorem convertFiat_sub_msat (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision) (some : fiat.amount.numerator ≠ 0)
    (h : 2 * (fiat.amount.numerator * price.denominator * 100000000000) <
      fiat.amount.denominator * price.numerator) :
    (convertFiat fiat currency price prec).isOk = false := by
  cases run : convertFiat fiat currency price prec with
  | error => rfl
  | ok res =>
    obtain ⟨_, _, _, _, _, pos, r, _, settles, low, _⟩ := convertFiat_sound run
    have zero : r = 0 := by
      apply Nat.eq_zero_of_not_pos
      intro hr
      have := Nat.mul_le_mul_right (fiat.amount.denominator * price.numerator) (show 2 ≤ 2 * r by omega)
      omega
    have := pos some
    subst zero
    cases prec <;> simp only [Settles] at settles <;> omega

/-- An amount worth more than 64 bits of millisatoshis is refused. -/
theorem convertFiat_overflow (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision)
    (h : 2 * 18446744073709551616 * (fiat.amount.denominator * price.numerator) ≤
      2 * (fiat.amount.numerator * price.denominator * 100000000000) +
        fiat.amount.denominator * price.numerator) :
    (convertFiat fiat currency price prec).isOk = false := by
  cases run : convertFiat fiat currency price prec with
  | error => rfl
  | ok res =>
    obtain ⟨_, _, _, _, _, _, r, le, _, _, high⟩ := convertFiat_sound run
    have := Nat.mul_le_mul_right (fiat.amount.denominator * price.numerator)
      (show 2 * (r + 1) ≤ 2 * 18446744073709551616 by omega)
    omega

/-- No fiat is no bitcoin, at every precision. -/
theorem convertFiat_zero_fiat (fiat : FiatAmount) (price : Exact) (prec : FiatConversionPrecision)
    (zero : fiat.amount.numerator = 0) (hf : 0 < fiat.amount.denominator)
    (hn : 0 < price.numerator) (hp : 0 < price.denominator) :
    convertFiat fiat fiat.currency price prec = .ok ⟨0⟩ := by
  refine (convertFiat_iff ..).mpr ⟨rfl, hn, hp, hf, by simp, by simp [zero], 0, by simp, ?_, ?_⟩
  · cases prec <;> simp only [Settles] <;> exact ⟨0, by omega⟩
  · have := Nat.mul_pos hf hn
    simp only [HalfUp, zero]
    omega

/-! ## Witnesses, checked by the kernel -/

open scoped Bitcoin.DecideExcept

example : (Exact.mk 5 2).round = 3 ∧ (Exact.mk 7 3).round = 2 := by decide
/-- Without a denominator the bounds of `round_spec` fail, so `convertFiat` refuses one first. -/
example : (Exact.mk 1 0).round = 0 := by decide
example : (Exact.mk 1 2).lt ⟨2, 3⟩ = true ∧ (Exact.mk 2 3).lt ⟨1, 2⟩ = false := by decide

private def usd (numerator denominator : Nat) : FiatAmount := ⟨⟨numerator, denominator⟩, "USD"⟩

/-- One dollar at 64000 is 1562.5 sats: kept, rounded up, or rounded down. -/
example : convertFiat (usd 1 1) "USD" ⟨64000, 1⟩ .millisat = .ok ⟨1562500⟩ ∧
    convertFiat (usd 1 1) "USD" ⟨64000, 1⟩ .wholeSat = .ok ⟨1563000⟩ ∧
    convertFiat (usd 1 1) "USD" ⟨64000, 1⟩ .floorSat = .ok ⟨1562000⟩ := by decide +kernel
example : convertFiat (usd 0 1) "USD" ⟨64000, 1⟩ .wholeSat = .ok ⟨0⟩ := by decide +kernel
example : convertFiat (usd 1 200000000000) "USD" ⟨1, 1⟩ .millisat = .ok ⟨1⟩ ∧
    convertFiat (usd 18446744073709551615 100000000000) "USD" ⟨1, 1⟩ .millisat =
      .ok ⟨18446744073709551615⟩ := by decide +kernel

/-- A currency mismatch takes precedence over an invalid quote. -/
example : convertFiat (usd 1 1) "EUR" ⟨0, 0⟩ .millisat =
    .error (.onchain "BTC price currency mismatch: expected USD, got EUR") := by decide +kernel

example : convertFiat (usd 1 1) "USD" ⟨0, 1⟩ .millisat = .error (.onchain "Invalid BTC price") ∧
    convertFiat (usd 1 1) "USD" ⟨64000, 0⟩ .millisat = .error (.onchain "Invalid BTC price") := by
  decide +kernel
example : convertFiat (usd 1 0) "USD" ⟨64000, 1⟩ .millisat =
    .error (.onchain "Invalid BTC price") := by decide +kernel

example : convertFiat (usd 1 1000000000000) "USD" ⟨1, 1⟩ .millisat =
    .error (.onchain "Converted non-zero fiat amount is less than 1 msat") ∧
    convertFiat (usd 1 1000000000) "USD" ⟨1, 1⟩ .floorSat = .error .lessThanOneSat := by
  decide +kernel

example : convertFiat (usd 18446744073709551616 100000000000) "USD" ⟨1, 1⟩ .millisat =
    .error (.onchain "Converted fiat amount is outside the supported range") ∧
    convertFiat (usd 18446744073709551615 100000000000) "USD" ⟨1, 1⟩ .wholeSat =
      .error (.onchain "Converted fiat amount is outside the supported range") := by decide +kernel

end Cyberkrill
