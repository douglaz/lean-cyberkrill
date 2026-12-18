/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.TimeoutFlags
import Bitcoin.DecideExcept

/-! # A time limit from the command line is never zero

The HTTP client reads a limit of zero as no limit at all. `parseTimeoutMs_spec` says exactly
which texts give a limit and what that limit is, so no spelling of `--timeout` or
`--connect-timeout` can switch a deadline off, and none wraps past 32 bits on its way to the
client. -/

namespace Cyberkrill.TimeoutFlags
open Bitcoin.DecideExcept

private theorem takeWhile_all {p : Char → Bool} (cs : List Char) :
    ∀ c ∈ cs.takeWhile p, p c = true := by
  induction cs with
  | nil => simp
  | cons head rest ih =>
    intro c mem
    rw [List.takeWhile_cons] at mem
    split at mem
    · rcases List.mem_cons.mp mem with rfl | tail
      · assumption
      · exact ih c tail
    · simp at mem

private theorem scale_not_digit {suffix : List Char} {unit : Nat} (h : scale suffix = some unit) :
    suffix.takeWhile Char.isDigit = [] ∧ suffix.dropWhile Char.isDigit = suffix := by
  unfold scale at h
  split at h
  · exact ⟨rfl, rfl⟩
  · exact ⟨by decide, by decide⟩
  · exact ⟨by decide, by decide⟩
  · simp at h

/-- `parseTimeoutMs` accepts exactly a nonempty run of digits followed by nothing, `s` or
`ms`, whose value in milliseconds is between one and 3,600,000, and returns that value. -/
theorem parseTimeoutMs_spec (text : String) (ms : Nat) :
    parseTimeoutMs text = .ok ms ↔ ∃ digits suffix unit,
      text.toList = digits ++ suffix ∧ digits ≠ [] ∧ (∀ c ∈ digits, c.isDigit = true) ∧
      scale suffix = some unit ∧ ms = decimal digits * unit ∧ 1 ≤ ms ∧ ms ≤ 3600000 := by
  constructor
  · intro h
    unfold parseTimeoutMs at h
    split at h
    · rename_i unit found
      dsimp only at h
      split at h
      · simp at h
      · rename_i within
        simp only [Bool.or_eq_true, List.isEmpty_iff, beq_iff_eq, decide_eq_true_eq, not_or,
          Nat.not_lt] at within
        simp only [Except.ok.injEq] at h
        refine ⟨_, _, unit, (List.takeWhile_append_dropWhile (p := Char.isDigit)).symm, within.1.1,
          takeWhile_all _, found, h.symm, ?_, ?_⟩ <;> omega
    · simp at h
  · rintro ⟨digits, suffix, unit, shape, nonempty, allDigits, found, rfl, positive, within⟩
    obtain ⟨taken, dropped⟩ := scale_not_digit found
    unfold parseTimeoutMs
    rw [shape, List.takeWhile_append_of_pos allDigits, List.dropWhile_append_of_pos allDigits,
      taken, dropped, List.append_nil, found]
    have : (digits.isEmpty || decimal digits * unit == 0 || decimal digits * unit > 3600000) =
        false := by
      simp only [Bool.or_eq_false_iff, List.isEmpty_eq_false_iff, beq_eq_false_iff_ne,
        decide_eq_false_iff_not, Nat.not_lt]
      exact ⟨⟨nonempty, by omega⟩, within⟩
    simp [this]

/-- Every refusal is the one named error. -/
theorem parseTimeoutMs_refused (text : String) (h : ∀ ms, parseTimeoutMs text ≠ .ok ms) :
    parseTimeoutMs text = .error invalid := by
  unfold parseTimeoutMs at *
  split
  · dsimp only at *
    split
    · rfl
    · rename_i found _
      simp only [found] at h
      split at h
      · contradiction
      · exact absurd rfl (h _)
  · rfl

/-- An accepted limit reaches the HTTP client unchanged, and is never its zero. -/
theorem parseTimeoutMs_client {text : String} {ms : Nat} (h : parseTimeoutMs text = .ok ms) :
    ms.toUInt32.toNat = ms ∧ ms.toUInt32 ≠ 0 := by
  obtain ⟨_, _, _, _, _, _, _, _, positive, within⟩ := (parseTimeoutMs_spec text ms).mp h
  have same : ms.toUInt32.toNat = ms := by
    rw [Nat.toUInt32, UInt32.toNat_ofNat']
    exact Nat.mod_eq_of_lt (by omega)
  refine ⟨same, fun zero => ?_⟩
  rw [zero] at same
  simp at same
  omega

/-! ## Witnesses: accepted and refused durations -/

example : parseTimeoutMs "500ms" = .ok 500 ∧ parseTimeoutMs "10s" = .ok 10000 ∧
    parseTimeoutMs "10" = .ok 10000 ∧ parseTimeoutMs "1ms" = .ok 1 ∧
    parseTimeoutMs "3600" = .ok 3600000 ∧ parseTimeoutMs "3600000ms" = .ok 3600000 ∧
    parseTimeoutMs "007s" = .ok 7000 := by decide

example : ∀ text ∈ ["", "0", "0s", "0ms", "000", "-1", "+1", "1.5s", "1e3", "ms", "s", "10 s",
    " 10", "10S", "10m", "10sec", "3601", "3601s", "3600001ms", "99999999999999999999",
    "4294967296ms", "4294967297", "inf", "nan"], parseTimeoutMs text = .error invalid := by decide

end Cyberkrill.TimeoutFlags
