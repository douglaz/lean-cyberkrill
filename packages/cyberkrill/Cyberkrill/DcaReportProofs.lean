/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.DcaReport

/-! # What `onchain-dca-report` computes

The report's figures are exact rationals. These theorems fix what they are: the profit is the sum
of the gains of exactly the coins with a known price, the coins without one are counted apart, the
average and the
percentage are never a division by nothing, a price or an amount is exactly the JSON number
that was read and lies inside binary64's finite range, and a service's JSON is parsed only
within the limits on size, numbers and nesting. -/

namespace Cyberkrill.JsonBounds

/-- The state after reading a prefix of a text, or `none` once it is refused. -/
def run (mode : Mode) (depth : Nat) : List Char → Option (Mode × Nat)
  | [] => some (mode, depth)
  | c :: rest =>
    match step mode depth c with
    | some (mode, depth) => run mode depth rest
    | none => none

theorem outside_depth {depth depth' : Nat} {c : Char} {mode : Mode}
    (h : outside depth c = some (mode, depth')) (bound : depth < 128) : depth' < 128 := by
  unfold outside at h
  repeat' split at h
  all_goals first
    | (simp only [Option.some.injEq, Prod.mk.injEq] at h; omega)
    | simp at h

/-- No step takes the nesting to 128. -/
theorem step_depth {mode mode' : Mode} {depth depth' : Nat} {c : Char}
    (h : step mode depth c = some (mode', depth')) (bound : depth < 128) : depth' < 128 := by
  unfold step at h
  split at h
  · exact outside_depth h bound
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; omega
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; omega
  · repeat' split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; omega
    · exact outside_depth h bound
    · simp at h

/-- A number is left only once it is within the limits. -/
theorem step_number {token : List Char} {depth : Nat} {c : Char} {next : Mode × Nat}
    (h : step (.number token) depth c = some next) (ended : numberChar c = false) :
    numberBounded token.reverse = true := by
  simp only [step, ended, Bool.false_eq_true, ite_false] at h
  split at h
  · assumption
  · simp at h

theorem scan_eq_run (mode : Mode) (depth : Nat) (text : List Char) :
    scan mode depth text = match run mode depth text with
      | some (mode, _) => finish mode
      | none => false := by
  induction text generalizing mode depth with
  | nil => rfl
  | cons c rest ih =>
    simp only [scan, run]
    cases step mode depth c with
    | none => rfl
    | some next => exact ih _ _

theorem run_append (mode : Mode) (depth : Nat) (front rest : List Char) :
    run mode depth (front ++ rest) = match run mode depth front with
      | some (mode, depth) => run mode depth rest
      | none => none := by
  induction front generalizing mode depth with
  | nil => rfl
  | cons c front ih =>
    simp only [List.cons_append, run]
    cases step mode depth c with
    | none => rfl
    | some next => exact ih _ _

theorem run_depth {mode mode' : Mode} {depth depth' : Nat} {text : List Char}
    (h : run mode depth text = some (mode', depth')) (bound : depth < 128) : depth' < 128 := by
  induction text generalizing mode depth with
  | nil =>
    simp only [run, Option.some.injEq, Prod.mk.injEq] at h
    omega
  | cons c rest ih =>
    simp only [run] at h
    split at h
    · rename_i stepped
      exact ih h (step_depth stepped bound)
    · simp at h

/-- In a text that is accepted, the reader is below 128 levels of nesting after every prefix. -/
theorem bounded_depth {text : String} {front rest : List Char} (accepted : bounded text = true)
    (parts : text.toList = front ++ rest) :
    ∃ mode depth, run .value 0 front = some (mode, depth) ∧ depth < 128 := by
  unfold bounded at accepted
  rw [scan_eq_run, parts, run_append] at accepted
  cases prefixRun : run .value 0 front with
  | none => simp [prefixRun] at accepted
  | some state => exact ⟨state.1, state.2, rfl, run_depth prefixRun (by omega)⟩

/-- In a text that is accepted, every number that another character ends is within the limits:
at most 2048 characters, 1024 digits before the exponent mark and an exponent up to 1024. -/
theorem bounded_number {text : String} {front rest token : List Char} {depth : Nat} {c : Char}
    (accepted : bounded text = true) (parts : text.toList = front ++ c :: rest)
    (reading : run .value 0 front = some (.number token, depth)) (ended : numberChar c = false) :
    numberBounded token.reverse = true := by
  unfold bounded at accepted
  rw [scan_eq_run, parts, run_append, reading] at accepted
  simp only [run] at accepted
  cases stepped : step (.number token) depth c with
  | none => simp [stepped] at accepted
  | some next => exact step_number stepped ended

/-- So is a number that ends the text. -/
theorem bounded_last_number {text : String} {token : List Char} {depth : Nat}
    (accepted : bounded text = true)
    (reading : run .value 0 text.toList = some (.number token, depth)) :
    numberBounded token.reverse = true := by
  unfold bounded at accepted
  rw [scan_eq_run, reading] at accepted
  exact accepted

/-- What `parse` returns was read from at most one mebibyte of UTF-8 that keeps within the
limits, and holds only finite numbers. -/
theorem parse_spec (bytes : ByteArray) (value : Lean.Json) :
    parse bytes = .ok value ↔ bytes.size ≤ 1048576 ∧ ∃ text, String.fromUTF8? bytes = some text ∧
      bounded text = true ∧ Lean.Json.parse text = .ok value ∧ finiteNumbers value = true := by
  unfold parse
  by_cases size : bytes.size ≤ 1048576
  · cases decoded : String.fromUTF8? bytes with
    | none => simp [size]
    | some text =>
      cases within : bounded text
      · simp [size, within]
      · cases parsed : Lean.Json.parse text with
        | error e => simp [size, within, parsed]
        | ok result =>
          cases finite : finiteNumbers result
          · simp [size, within, parsed, finite]
            intro same
            simp [← same, finite]
          · simp [size, within, parsed, finite]
            intro same
            rw [← same]
            exact finite
  · simp [size]

/-! Accepted and refused texts. -/

example : bounded "{\"a\":[1.5e-3,-2],\"b\":\"]]]\\\"}\"}" = true := by decide

example : bounded "1e1024" = true ∧ bounded "1e1025" = false ∧ bounded "1e00001024" = true ∧
    bounded "[1e99999]" = false ∧ bounded "]" = false := by decide

example : bounded (String.ofList (List.replicate 127 '[')) = true ∧
    bounded (String.ofList (List.replicate 128 '[')) = false := by decide +kernel

set_option exponentiation.threshold 1024 in
example : finite ⟨2 ^ 1024 - 2 ^ 970 - 1, 0⟩ = true ∧ finite ⟨2 ^ 1024 - 2 ^ 970, 0⟩ = false ∧
    finite ⟨-(2 ^ 1024), 0⟩ = false ∧ finite ⟨1, 400⟩ = true := by decide

end Cyberkrill.JsonBounds

namespace Cyberkrill.DcaReport
open Lean

/-! ## Numbers read from JSON -/

private theorem tenPow_pos (e : Nat) : (0 : Rat) < ((10 ^ e : Nat) : Rat) :=
  Rat.natCast_pos.mpr (Nat.pow_pos (by decide))

/-- The value read is exactly the JSON number: no rounding and no binary floating point. -/
theorem ofNumber_exact (n : JsonNumber) :
    ofNumber n * ((10 ^ n.exponent : Nat) : Rat) = (n.mantissa : Rat) := by
  unfold ofNumber
  exact Rat.div_mul_cancel (Rat.ne_of_gt (tenPow_pos n.exponent))

/-- A value is read from a JSON number inside binary64's finite range and from nothing else. -/
theorem number?_spec (value : Json) (r : Rat) :
    number? value = some r ↔
      ∃ n, value = .num n ∧ JsonBounds.finite n = true ∧ r = ofNumber n := by
  cases value with
  | num n =>
    constructor
    · intro read
      simp only [number?] at read
      split at read
      · rename_i finite
        exact ⟨n, rfl, finite, (Option.some.inj read).symm⟩
      · simp at read
    · rintro ⟨m, same, finite, exact⟩
      cases same
      simp [number?, finite, exact]
  | _ => simp [number?]

/-- A value that was read is strictly inside binary64's finite range. -/
theorem ofNumber_finite (n : JsonNumber) (finite : JsonBounds.finite n = true) :
    -(JsonBounds.overflow : Rat) < ofNumber n ∧ ofNumber n < (JsonBounds.overflow : Rat) := by
  have pos := tenPow_pos n.exponent
  have bound : n.mantissa.natAbs < JsonBounds.overflow * 10 ^ n.exponent := by
    simpa [JsonBounds.finite] using finite
  have upper : (n.mantissa : Rat) < ((JsonBounds.overflow * 10 ^ n.exponent : Nat) : Rat) := by
    rw [← Rat.intCast_natCast]
    exact Rat.intCast_lt_intCast.mpr (by omega)
  have lower : -((JsonBounds.overflow * 10 ^ n.exponent : Nat) : Rat) < (n.mantissa : Rat) := by
    rw [← Rat.intCast_natCast, ← Rat.intCast_neg]
    exact Rat.intCast_lt_intCast.mpr (by omega)
  rw [Rat.natCast_mul] at upper lower
  unfold ofNumber
  constructor
  · rw [Rat.lt_div_iff pos, Rat.neg_mul]
    exact lower
  · rw [Rat.div_lt_iff pos]
    exact upper

/-! ## The figures -/

theorem total_cons (value : Rat) (values : List Rat) :
    total (value :: values) = value + total values := rfl

theorem total_append (front rest : List Rat) : total (front ++ rest) = total front + total rest := by
  induction front with
  | nil => exact (Rat.zero_add _).symm
  | cons value front ih => rw [List.cons_append, total_cons, total_cons, ih, Rat.add_assoc]

/-- What a coin has gained: its value today less what it cost. A coin with no price for its
day has no known gain. -/
def gain (current : Rat) (utxo : Utxo) : Option Rat :=
  utxo.cost.map (utxo.amount * current - ·)

/-- The value today is all the bitcoin at today's price, and the invested total and the
bitcoin are the sums over the coins. -/
theorem metrics_totals (utxos : List Utxo) (current : Rat) :
    (metrics utxos current).totalBtc = total (utxos.map (·.amount)) ∧
    (metrics utxos current).totalInvested = total (utxos.map fun utxo => utxo.cost.getD 0) ∧
    (metrics utxos current).currentValue = total (utxos.map (·.amount)) * current ∧
    (metrics utxos current).currentPrice = current := ⟨rfl, rfl, rfl, rfl⟩

/-- The profit is the sum of the gains of exactly the coins with a known price: none of them is
counted twice or left out, and no other coin counts. -/
theorem metrics_profit_sum (utxos : List Utxo) (current : Rat) :
    (metrics utxos current).unrealizedProfit = total (utxos.filterMap (gain current)) := by
  show covered utxos * current - totalInvested utxos = _
  induction utxos with
  | nil => simp [covered, totalInvested, total]; grind
  | cons utxo rest ih =>
    cases known : utxo.price <;>
      simp only [covered, totalInvested, List.filter_cons, List.filterMap_cons, List.map_cons,
        total_cons, gain, Utxo.cost, known, Option.isSome_none, Option.isSome_some, Option.map_none,
        Option.map_some, Option.getD_none, Option.getD_some, Bool.false_eq_true, ite_true,
        ite_false] at ih ⊢ <;>
      rw [← ih] <;> grind

/-- The bitcoin with a known price and the bitcoin without one are all the bitcoin, and the coins
without one are counted. -/
theorem metrics_unpriced_part (utxos : List Utxo) (current : Rat) :
    covered utxos + (metrics utxos current).unpricedBtc = (metrics utxos current).totalBtc ∧
    (metrics utxos current).unpricedCount = utxos.countP (·.price.isNone) := by
  refine ⟨?_, List.countP_eq_length_filter.symm⟩
  show covered utxos + total ((unpriced utxos).map (·.amount)) = totalBtc utxos
  induction utxos with
  | nil => exact Rat.add_zero 0
  | cons utxo rest ih =>
    cases known : utxo.price <;>
      simp only [covered, unpriced, totalBtc, List.filter_cons, List.map_cons, total_cons, known,
        Option.isSome_none, Option.isSome_some, Option.isNone_none, Option.isNone_some,
        Bool.false_eq_true, ite_true, ite_false] at ih ⊢ <;>
      rw [← ih] <;> grind

/-- A coin without a price, wherever it stands, changes neither the profit nor the percentage. -/
theorem metrics_ignores_unpriced (front rest : List Utxo) (utxo : Utxo) (current : Rat)
    (unknown : utxo.price = none) :
    (metrics (front ++ utxo :: rest) current).unrealizedProfit =
      (metrics (front ++ rest) current).unrealizedProfit ∧
    (metrics (front ++ utxo :: rest) current).profitPercentage =
      (metrics (front ++ rest) current).profitPercentage := by
  have bitcoin : covered (front ++ utxo :: rest) = covered (front ++ rest) := by
    simp [covered, unknown]
  have invested : totalInvested (front ++ utxo :: rest) = totalInvested (front ++ rest) := by
    simp only [totalInvested, List.map_append, List.map_cons, total_append, total_cons, Utxo.cost,
      unknown, Option.map_none, Option.getD_none, Rat.zero_add]
  constructor <;> simp only [metrics, bitcoin, invested]

/-- With a price for every coin the profit is the value today less what was invested, and nothing
is counted apart. -/
theorem metrics_all_priced (utxos : List Utxo) (current : Rat)
    (known : ∀ utxo ∈ utxos, utxo.price.isSome) :
    (metrics utxos current).unrealizedProfit =
      (metrics utxos current).currentValue - (metrics utxos current).totalInvested ∧
    (metrics utxos current).unpricedCount = 0 ∧ (metrics utxos current).unpricedBtc = 0 := by
  have all : utxos.filter (·.price.isSome) = utxos := List.filter_eq_self.mpr known
  have none : unpriced utxos = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro utxo member
    simp [Option.isSome_iff_ne_none.mp (known utxo member)]
  refine ⟨?_, ?_, ?_⟩
  · simp only [metrics, covered, totalBtc, all]
  · simp only [metrics, none, List.length_nil]
  · simp only [metrics, none, List.map_nil]
    rfl

/-- The average cost is what was invested over the bitcoin with a known price, and zero when
there is none: never a division by zero. -/
theorem metrics_average (utxos : List Utxo) (current : Rat) :
    (0 < covered utxos →
      (metrics utxos current).averageCost * covered utxos = totalInvested utxos) ∧
    (¬ 0 < covered utxos → (metrics utxos current).averageCost = 0) := by
  constructor
  · intro positive
    simp only [metrics, positive, ite_true]
    exact Rat.div_mul_cancel (Rat.ne_of_gt positive)
  · intro none
    simp only [metrics, none, ite_false]

/-- The percentage is the profit over what was invested, times one hundred, and zero when
nothing was invested: never a division by zero. -/
theorem metrics_percentage (utxos : List Utxo) (current : Rat) :
    (0 < totalInvested utxos →
      (metrics utxos current).profitPercentage * totalInvested utxos =
        (metrics utxos current).unrealizedProfit * 100) ∧
    (¬ 0 < totalInvested utxos → (metrics utxos current).profitPercentage = 0) := by
  constructor
  · intro positive
    have nonzero := Rat.ne_of_gt positive
    simp only [metrics, positive, ite_true]
    grind
  · intro none
    simp only [metrics, none, ite_false]

/-- With no price for any coin, nothing was invested: the average, the percentage and the profit
are zero. -/
theorem metrics_unpriced (utxos : List Utxo) (current : Rat)
    (unpriced : ∀ utxo ∈ utxos, utxo.price = none) :
    (metrics utxos current).totalInvested = 0 ∧ (metrics utxos current).averageCost = 0 ∧
    (metrics utxos current).profitPercentage = 0 ∧
    (metrics utxos current).unrealizedProfit = 0 := by
  have invested : totalInvested utxos = 0 := by
    unfold totalInvested
    induction utxos with
    | nil => rfl
    | cons utxo rest ih =>
      have none := unpriced utxo (List.mem_cons_self ..)
      have others := ih fun utxo member => unpriced utxo (List.mem_cons_of_mem _ member)
      show utxo.cost.getD 0 + total (rest.map fun utxo => utxo.cost.getD 0) = 0
      rw [others]
      simp only [Utxo.cost, none, Option.map_none, Option.getD_none]
      exact Rat.add_zero 0
  have nothing : covered utxos = 0 := by
    have empty : utxos.filter (·.price.isSome) = [] := by
      apply List.filter_eq_nil_iff.mpr
      intro utxo member
      simp [unpriced utxo member]
    simp [covered, empty, total]
  have irreflexive : ¬ (0 : Rat) < 0 := by decide
  refine ⟨invested, ?_, ?_, ?_⟩
  · simp only [metrics, nothing, irreflexive, ite_false]
  · simp only [metrics, invested, irreflexive, ite_false]
  · simp only [metrics, invested, nothing]
    grind

/-! Numbers read and refused, and the figures of two coins of which one has a price. -/

example : number? (.num ⟨15, 1⟩) = some (3 / 2) ∧ number? (.num ⟨-7, 0⟩) = some (-7) := by
  decide +kernel

example : number? (.str "1.5") = none ∧ number? .null = none := by decide

private def coins : List Utxo := [
  { txid := "a", vout := 0, amount := 3 / 2, height := 1, time := none, date := "2024-01-01",
    price := some 20000 },
  { txid := "b", vout := 1, amount := 1 / 2, height := 2, time := none, date := "unknown" }]

example : (metrics coins 30000).totalBtc = 2 ∧ (metrics coins 30000).totalInvested = 30000 ∧
    (metrics coins 30000).averageCost = 20000 ∧ (metrics coins 30000).currentValue = 60000 ∧
    (metrics coins 30000).unrealizedProfit = 15000 ∧ (metrics coins 30000).profitPercentage = 50 ∧
    (metrics coins 30000).unpricedCount = 1 ∧ (metrics coins 30000).unpricedBtc = 1 / 2 := by
  decide +kernel

example : 0 < covered coins ∧ 0 < totalInvested coins := by decide +kernel

example : (∀ utxo ∈ coins.take 1, utxo.price.isSome) ∧ ¬ ∀ utxo ∈ coins, utxo.price.isSome := by decide

example : ¬ 0 < covered [] ∧ ¬ 0 < totalInvested (coins.drop 1) ∧
    (metrics (coins.drop 1) 30000).averageCost = 0 ∧
    (metrics (coins.drop 1) 30000).profitPercentage = 0 ∧
    (metrics (coins.drop 1) 30000).unrealizedProfit = 0 := by decide +kernel

/-- The day of four published times: the epoch, the genesis block, a leap day and the last
second a 32-bit block time can hold. -/
example : dateOfSeconds 0 = "1970-01-01" ∧ dateOfSeconds 1231006505 = "2009-01-03" ∧
    dateOfSeconds 951782400 = "2000-02-29" ∧ dateOfSeconds 4294967295 = "2106-02-07" ∧
    dateOfSeconds 253402300799 = "9999-12-31" ∧ dateOfSeconds 253402300800 = "unknown" := by
  decide

/-- `cachedPrice` refuses a file whose recorded `date` or case-insensitive `currency` does
not match the requested lookup key. -/
theorem cachedPrice_key (expectedDate expectedCurrency : String) (bytes : ByteArray)
    (price : Rat) (ok : cachedPrice expectedDate expectedCurrency bytes = .ok price) :
    ∃ value date currency,
      JsonBounds.parse bytes = .ok value ∧
      (value.getObjValAs? String "date").toOption = some date ∧
      date = expectedDate ∧
      (value.getObjValAs? String "currency").toOption = some currency ∧
      currency.toLower = expectedCurrency.toLower ∧
      (value.getObjVal? "price").toOption.bind number? = some price := by
  unfold cachedPrice at ok
  cases hb : JsonBounds.parse bytes with
  | error _ => simp [hb] at ok
  | ok value =>
    simp only [hb] at ok
    cases hd : (value.getObjValAs? String "date").toOption with
    | none => simp [hd] at ok
    | some date =>
      simp only [hd] at ok
      by_cases hdeq : (date == expectedDate) = true
      · simp only [hdeq, ↓reduceIte] at ok
        cases hc : (value.getObjValAs? String "currency").toOption with
        | none => simp [hc] at ok
        | some currency =>
          simp only [hc] at ok
          by_cases hceq : (currency.toLower == expectedCurrency.toLower) = true
          · simp only [hceq, ↓reduceIte] at ok
            cases hp : (value.getObjVal? "price").toOption.bind number? with
            | none => simp [hp] at ok
            | some p =>
              simp only [hp, Except.ok.injEq] at ok
              exact ⟨value, date, currency, rfl, hd, beq_iff_eq.mp hdeq, hc,
                beq_iff_eq.mp hceq, by rw [hp, ok]⟩
          · simp [hceq] at ok
      · simp [hdeq] at ok

/-- A cache entry read by a later report preserves both its key and its price to within
one unit at 24 fractional places. -/
theorem encodeCache_valid (currency date : String) (price : Rat) (bytes : ByteArray)
    (ok : encodeCache currency date price = some bytes) :
    ∃ cached, cachedPrice date currency bytes = .ok cached ∧
      (price - cached).num.natAbs * 10 ^ 24 ≤ (price - cached).den := by
  dsimp only [encodeCache, checkCache] at ok
  split at ok
  · rename_i cached parsed
    split at ok
    · rename_i close
      cases ok
      exact ⟨cached, parsed, decide_eq_true_eq.mp close⟩
    · cases ok
  · cases ok

theorem checkCache_refusesMismatch (currency date : String) (price cached : Rat) (bytes : ByteArray)
    (parsed : cachedPrice date currency bytes = .ok cached)
    (wrong : (price - cached).den < (price - cached).num.natAbs * 10 ^ 24) :
    checkCache currency date price bytes = none := by
  simp [checkCache, parsed, cachePriceClose, Nat.not_le_of_lt wrong]

example : cachePriceClose (1 / 3) (333333333333333333333333 / 1000000000000000000000000) = true := by
  decide +kernel
example : cachePriceClose 1 2 = false := by decide +kernel

/-- `scanResult` accepts a `scantxoutset` reply if and only if it completed (`success: true`)
and supplies a `bestblock` string and an `unspents` array. -/
theorem scanResult_spec (scan : Json) (tip : String) (entries : Array Json) :
    scanResult scan = .ok (tip, entries) ↔
      (scan.getObjValAs? Bool "success").toOption = some true ∧
      (scan.getObjValAs? String "bestblock").toOption = some tip ∧
      (scan.getObjValAs? (Array Json) "unspents").toOption = some entries := by
  unfold scanResult
  cases hs : (scan.getObjValAs? Bool "success").toOption with
  | none => simp
  | some b =>
    cases b with
    | false => simp
    | true =>
      cases ht : (scan.getObjValAs? String "bestblock").toOption with
      | none => simp
      | some t =>
        cases hu : (scan.getObjValAs? (Array Json) "unspents").toOption with
        | none => simp
        | some u => simp

/-- `mergeScans` never combines UTXOs from scans taken at different `bestblock` tips. -/
theorem mergeScans_same_tip (tip : String) (first : Array Json)
    (rest : List (String × Array Json)) (merged : Array Json)
    (ok : mergeScans ((tip, first) :: rest) = .ok merged) :
    ∀ p ∈ rest, p.1 = tip := by
  simp only [mergeScans] at ok
  by_cases h : rest.all (fun p => p.1 == tip) = true
  · intro p hp
    exact beq_iff_eq.mp (List.all_eq_true.mp h p hp)
  · simp [h] at ok

end Cyberkrill.DcaReport
