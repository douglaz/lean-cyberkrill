/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Augur
import Cyberkrill.CoreRpc

namespace Cyberkrill.Augur
open Lean

private theorem roundUp_bounds (n d : Nat) (positive : 0 < d) :
    n ≤ roundUp n d * d ∧ roundUp n d * d < n + d := by
  have eq := Nat.div_add_mod n d
  have rem := Nat.mod_lt n positive
  unfold roundUp
  by_cases zero : n % d = 0
  · simp [zero, Nat.mul_comm (n / d) d]
    omega
  · simp [zero, Nat.add_mul, Nat.mul_comm (n / d) d]
    omega

private theorem roundedMsat_bounds (value : Decimal) (msat : Nat)
    (ok : roundedMsat value = .ok msat) :
    value.numerator ≤ msat * value.denominator ∧
      msat * value.denominator < value.numerator + value.denominator := by
  obtain ⟨n, power⟩ := value
  by_cases zero : n = 0
  · simp [roundedMsat, zero] at ok
  · cases power with
    | ofNat k =>
      by_cases small : k ≤ 19
      · by_cases range : n * 10 ^ k ≤ 18446744073709551615
        · have eq : n * 10 ^ k = msat := by simpa [roundedMsat, boundedRate, zero, small, range] using ok
          simp [Decimal.numerator, Decimal.denominator, eq]
        · simp [roundedMsat, boundedRate, zero, small, range] at ok
      · simp [roundedMsat, zero, small] at ok
    | negSucc k =>
      by_cases small : k < maxAnswerBytes
      · by_cases range : roundUp n (10 ^ (k + 1)) ≤ 18446744073709551615
        · have eq : roundUp n (10 ^ (k + 1)) = msat := by
            simpa [roundedMsat, boundedRate, zero, small, range] using ok
          simpa [Decimal.numerator, Decimal.denominator, eq] using
            roundUp_bounds n (10 ^ (k + 1)) (Nat.pow_pos (by decide))
        · simp [roundedMsat, boundedRate, zero, small, range] at ok
      · by_cases tiny : n < coefficientLimit
        · have eq : 1 = msat := by simpa [roundedMsat, zero, small, tiny] using ok
          have lt : n < 10 ^ (k + 1) := Nat.lt_of_lt_of_le tiny
            (Nat.pow_le_pow_right (by decide : 0 < 10)
              (Nat.le_trans (Nat.le_of_not_gt small) (Nat.le_succ k)))
          have strict : 10 ^ (k + 1) < n + 10 ^ (k + 1) :=
            Nat.lt_add_of_pos_left (Nat.pos_of_ne_zero zero)
          rw [← eq]
          simpa [Decimal.numerator, Decimal.denominator] using And.intro (Nat.le_of_lt lt) strict
        · simp [roundedMsat, zero, small, tiny] at ok

private theorem bind_ok {α β : Type} {x : Except Error α} {f : α → Except Error β} {v : β}
    (ok : (x >>= f) = .ok v) : ∃ a, x = .ok a ∧ f a = .ok v := by
  cases x with
  | error e => cases ok
  | ok a => exact ⟨a, rfl, ok⟩

private theorem unique_present {value : Json} {key label : String} {field : Json}
    (ok : unique value key label = .ok field) :
    PriceFeed.preparedFields value key = [field] := by
  unfold unique at ok
  split at ok
  · rename_i eq
    cases ok
    exact eq
  · contradiction
  · contradiction

private theorem selected_present {answer : Answer} {request : Request} {token : String}
    (ok : selectedRate answer request = .ok token) :
    ∃ estimates target probabilities confidence rate,
      PriceFeed.preparedFields answer.body "estimates" = [estimates] ∧
      PriceFeed.preparedFields estimates (toString request.blocks) = [target] ∧
      PriceFeed.preparedFields target "probabilities" = [probabilities] ∧
      PriceFeed.preparedFields probabilities request.confidence.key = [confidence] ∧
      PriceFeed.preparedFields confidence "fee_rate" = [rate] ∧
      PriceFeed.preparedNumber answer.numbers rate = some token := by
  unfold selectedRate at ok
  obtain ⟨estimates, he, ok⟩ := bind_ok ok
  obtain ⟨target, ht, ok⟩ := bind_ok ok
  obtain ⟨probabilities, hp, ok⟩ := bind_ok ok
  obtain ⟨confidence, hc, ok⟩ := bind_ok ok
  obtain ⟨rate, hr, ok⟩ := bind_ok ok
  cases hn : PriceFeed.preparedNumber answer.numbers rate with
  | none => simp [hn] at ok
  | some text =>
    have eq : text = token := by simpa [hn, pure, Except.pure] using ok
    exact ⟨estimates, target, probabilities, confidence, rate, unique_present he,
      unique_present ht, unique_present hp, unique_present hc, unique_present hr, eq ▸ hn⟩

private theorem accept_details {answer : Answer} {request : Request} {now : Int}
    {expected : String} {quote : Quote} (ok : accept answer request now expected = .ok quote) :
    checkStale answer = .ok () ∧ networkText answer = .ok expected ∧ quote.network = expected ∧
    expected ∈ ["main", "test", "testnet4", "signet", "regtest"] ∧
    (∃ raw time, PriceFeed.preparedFields answer.body "mempool_update_time" = [raw] ∧
      PriceFeed.preparedString raw = some quote.mempoolUpdateTime ∧
      timestampMs quote.mempoolUpdateTime = some time ∧ now - time ≤ 300000 ∧ time - now ≤ 120000) ∧
    selectedRate answer request = .ok quote.serverRate ∧
    quote.blocks = request.blocks ∧ quote.confidence = request.confidence ∧
    (∃ decimal, rateDecimal quote.serverRate = some decimal ∧ roundedMsat decimal = .ok quote.rate.msat) := by
  unfold accept at ok
  cases hs : checkStale answer with
  | error _ => simp [hs, bind, Except.bind] at ok
  | ok passed =>
    cases passed
    simp only [hs, bind, Except.bind] at ok
    cases hc : networkText answer with
    | error _ => simp [hc] at ok
    | ok chain =>
      simp only [hc] at ok
      split at ok
      · rename_i valid
        have ⟨same, member⟩ : chain = expected ∧ chain ∈ ["main", "test", "testnet4", "signet", "regtest"] := by
          simpa using valid
        subst chain
        cases ht : unique answer.body "mempool_update_time" "Mempool update time" with
        | error _ => simp [ht] at ok
        | ok raw =>
          simp only [ht] at ok
          cases hx : PriceFeed.preparedString raw with
          | none => simp [hx] at ok
          | some stamp =>
            cases hm : timestampMs stamp with
            | none => simp [hx, hm] at ok
            | some time =>
              simp only [hx, hm, Option.bind_some, Option.map_some] at ok
              split at ok
              · contradiction
              · rename_i old
                split at ok
                · contradiction
                · rename_i future
                  cases hr : selectedRate answer request with
                  | error _ => simp [hr] at ok
                  | ok token =>
                    simp only [hr] at ok
                    cases hd : rateDecimal token with
                    | none => simp [hd] at ok
                    | some decimal =>
                      simp only [hd] at ok
                      cases ha : roundedMsat decimal with
                      | error _ => simp [ha] at ok
                      | ok msat =>
                        simp [ha, pure, Except.pure] at ok
                        subst quote
                        exact ⟨rfl, rfl, rfl, member,
                          ⟨raw, time, unique_present ht, hx, hm, by omega, by omega⟩,
                          rfl, rfl, rfl, decimal, hd, ha⟩
      · contradiction

/-- If the command has a quote, the exact server number scaled to msat/vB lies
at or below the used rate, and strictly less than one msat/vB below it. -/
theorem accept_rounds_up {answer : Answer} {request : Request} {now : Int}
    {expected : String} {quote : Quote} (ok : accept answer request now expected = .ok quote) :
    ∃ decimal, rateDecimal quote.serverRate = some decimal ∧
      decimal.numerator ≤ quote.rate.msat * decimal.denominator ∧
      quote.rate.msat * decimal.denominator < decimal.numerator + decimal.denominator := by
  obtain ⟨_, _, _, _, _, _, _, _, decimal, parsed, rounded⟩ := accept_details ok
  exact ⟨decimal, parsed, roundedMsat_bounds decimal quote.rate.msat rounded⟩

private theorem stale_present {answer : Answer} (ok : checkStale answer = .ok ()) :
    staleAllowed answer := by
  unfold checkStale at ok
  unfold staleAllowed
  split at ok
  · exact Or.inl (by assumption)
  · exact Or.inr (by assumption)
  · contradiction

private theorem network_present {answer : Answer} {chain : String}
    (ok : networkText answer = .ok chain) :
    ∃ raw, PriceFeed.preparedFields answer.body "network" = [raw] ∧
      PriceFeed.preparedString raw = some chain := by
  unfold networkText at ok
  split at ok
  · contradiction
  · rename_i field eq
    cases hs : PriceFeed.preparedString field with
    | none => simp [hs] at ok
    | some text =>
      simp [hs, pure, Except.pure] at ok
      exact ⟨field, eq, hs.trans (congrArg some ok)⟩
  · contradiction

/-- Each quote is anchored to exactly one answer for the requested target and
confidence, a fresh timestamp, and the named Bitcoin chain. -/
theorem accept_matches_request {answer : Answer} {request : Request} {now : Int}
    {expected : String} {quote : Quote} (ok : accept answer request now expected = .ok quote) :
    staleAllowed answer ∧ quote.network = expected ∧
    expected ∈ ["main", "test", "testnet4", "signet", "regtest"] ∧
    (∃ raw, PriceFeed.preparedFields answer.body "network" = [raw] ∧
      PriceFeed.preparedString raw = some expected) ∧
    (∃ raw time, PriceFeed.preparedFields answer.body "mempool_update_time" = [raw] ∧
      PriceFeed.preparedString raw = some quote.mempoolUpdateTime ∧
      timestampMs quote.mempoolUpdateTime = some time ∧ now - time ≤ 300000 ∧ time - now ≤ 120000) ∧
    quote.blocks = request.blocks ∧ quote.confidence = request.confidence ∧
    (∃ estimates target probabilities confidence rate,
      PriceFeed.preparedFields answer.body "estimates" = [estimates] ∧
      PriceFeed.preparedFields estimates (toString request.blocks) = [target] ∧
      PriceFeed.preparedFields target "probabilities" = [probabilities] ∧
      PriceFeed.preparedFields probabilities request.confidence.key = [confidence] ∧
      PriceFeed.preparedFields confidence "fee_rate" = [rate] ∧
      PriceFeed.preparedNumber answer.numbers rate = some quote.serverRate) := by
  obtain ⟨fresh, named, chain, valid, time, picked, blocks, confidence, _⟩ := accept_details ok
  exact ⟨stale_present fresh, chain, valid, network_present named, time, blocks, confidence, selected_present picked⟩

/-- A quote may set the fee exactly when it is at most 10 sat/vB, or Core has an estimate and the
quote is at most 5 times that. Both bounds are included. -/
theorem withinLimit_iff (rate : Bitcoin.Amount) (estimate : Option Bitcoin.Amount) :
    withinLimit rate estimate = true ↔
      rate.msat ≤ 10000 ∨ ∃ core, estimate = some core ∧ rate.msat ≤ 5 * core.msat := by
  cases estimate <;> simp [withinLimit]

example : withinLimit ⟨10000⟩ none = true ∧ withinLimit ⟨10001⟩ none = false := by decide
example : withinLimit ⟨10005⟩ (some ⟨2001⟩) = true ∧ withinLimit ⟨10006⟩ (some ⟨2001⟩) = false := by decide

-- Core's unit, written out: 1 BTC for 1000 vbytes is 100,000 sat for one, and its last digit is 1 msat.
example : (CoreRpc.feeRate (.num 1)).toOption = some (Bitcoin.Amount.ofSats 100000) := by decide
example : (CoreRpc.feeRate (.num ⟨1, 8⟩)).toOption = some ⟨1⟩ := by decide
example : (CoreRpc.feeRate (.num ⟨1, 9⟩)).toOption = none ∧ (CoreRpc.feeRate (.num (-1))).toOption = none := by
  decide

theorem checkFeeMethods_conflict (explicit secondary augur : Bool) :
    checkFeeMethods explicit secondary augur = .error feeConflict ↔
      (explicit = true ∧ secondary = true) ∨ (explicit = true ∧ augur = true) ∨
        (secondary = true ∧ augur = true) := by
  cases explicit <;> cases secondary <;> cases augur <;> simp [checkFeeMethods]

example : checkFeeMethods false false true = .ok () := rfl
example : checkFeeMethods true false true = .error feeConflict := rfl

-- What a number token means, written out: the digits without the point, and the power of ten in msat.
example : rateDecimal "0.1541" = some ⟨1541, -1⟩ := by decide
example : rateDecimal "1.54e-2" = some ⟨154, -1⟩ := by decide
example : rateDecimal "12.5E+3" = some ⟨125, 5⟩ := by decide
example : (roundedMsat ⟨1541, -1⟩).toOption = some 155 := by decide
example : roundedMsat ⟨0, 0⟩ = .error invalidRate := rfl

private def witnessAnswer : Answer :=
  let rate := Json.mkObj [("s7:fee_rate", .str "n0")]
  let probabilities := Json.mkObj [("s6:0.80", rate)]
  let target := Json.mkObj [("s5:probabilities", probabilities)]
  let estimates := Json.mkObj [("s4:6", target)]
  ⟨Json.mkObj [("s0:network", .str "s1:main"), ("s2:mempool_update_time", .str "s3:2026-08-30T12:00:00.000Z"),
    ("s3:estimates", estimates)], #["0.1541"]⟩

set_option maxRecDepth 4096 in
example : (accept witnessAnswer ⟨"", 6, .p80⟩ 1788091200000 "main").toOption.map
    (·.rate.msat) = some 155 := by cbv
example : (accept witnessAnswer ⟨"", 6, .p80⟩ 1788091200000 "signet").isOk = false := by cbv

end Cyberkrill.Augur
