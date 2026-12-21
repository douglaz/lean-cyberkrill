/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.Der
import Init.Omega

namespace Secp256k1
namespace Der

theorem readLength_iff (input : ByteArray) (offset len body : Nat) :
    readLength input offset = some (len, body) ↔ LengthAt input offset len body := by
  unfold readLength LengthAt
  dsimp only
  split
  · rename_i short
    simp [short.1, short.2, show ¬128 < byte input offset by omega, eq_comm]
  · rename_i notShort
    have shortFalse : ¬(offset < input.size ∧ byte input offset < 128 ∧
        len = byte input offset ∧ body = offset + 1) := fun h => notShort ⟨h.1, h.2.1⟩
    simp only [shortFalse, false_or]
    split
    · rename_i long
      rcases long with ⟨first, last, fits, nonzero⟩
      split
      · rename_i minimal
        constructor
        · intro h
          cases Option.some.inj h
          exact ⟨first, last, rfl, fits, nonzero, minimal, rfl⟩
        · rintro ⟨_, _, rfl, _, _, _, rfl⟩
          rfl
      · rename_i notMinimal
        simp only [reduceCtorEq, false_iff]
        rintro ⟨_, _, _, _, _, minimum, rfl⟩
        exact notMinimal minimum
    · rename_i notLong
      simp only [reduceCtorEq, false_iff]
      rintro ⟨first, last, rfl, fits, nonzero, _, _⟩
      exact notLong ⟨first, last, fits, nonzero⟩

theorem readInteger_iff (input : ByteArray) (offset next : Nat) :
    readInteger input offset = some next ↔ IntegerAt input offset next := by
  unfold readInteger IntegerAt
  split
  · rename_i tag
    simp only [tag.1, tag.2, true_and, Option.bind_eq_some_iff]
    constructor
    · rintro ⟨⟨len, body⟩, bytes, result⟩
      refine ⟨len, body, (readLength_iff ..).mp bytes, ?_⟩
      split at result
      · rename_i bounds
        cases Option.some.inj result
        exact ⟨bounds.1, rfl, bounds.2⟩
      · contradiction
    · rintro ⟨len, body, lengthAt, minimal, rfl, fits⟩
      exact ⟨(len, body), (readLength_iff ..).mpr lengthAt, ite_eq_left ⟨minimal, fits⟩⟩
  · rename_i invalid
    simp only [reduceCtorEq, false_iff]
    exact fun h => invalid ⟨h.1, h.2.1⟩

theorem parse_iff (input : ByteArray) :
    parse input = some () ↔ Signature input := by
  unfold parse Signature
  split
  · rename_i tag
    simp only [tag.1, tag.2, true_and, Option.bind_eq_some_iff]
    constructor
    · rintro ⟨⟨len, body⟩, length, result⟩
      split at result
      · rename_i total
        simp only [Option.bind_eq_some_iff] at result
        obtain ⟨middle, first, next, second, endOfInput⟩ := result
        by_cases h : next = input.size
        · exact ⟨len, body, middle, (readLength_iff ..).mp length, total,
            (readInteger_iff ..).mp first, (readInteger_iff ..).mp (h ▸ second)⟩
        · simp [h] at endOfInput
      · contradiction
    · rintro ⟨len, body, middle, length, total, first, second⟩
      exact ⟨(len, body), (readLength_iff ..).mpr length, by
        simp only [total, ite_true, Option.bind_eq_some_iff]
        exact ⟨middle, (readInteger_iff ..).mpr first, input.size,
          (readInteger_iff ..).mpr second, ite_eq_left rfl⟩⟩
  · rename_i invalid
    simp only [reduceCtorEq, false_iff]
    exact fun h => invalid ⟨h.1, h.2.1⟩

theorem LengthAt.unique {input : ByteArray} {offset len body len' body' : Nat}
    (first : LengthAt input offset len body) (second : LengthAt input offset len' body') :
    len = len' ∧ body = body' :=
  Prod.mk.inj (Option.some.inj ((readLength_iff ..).mpr first |>.symm.trans
    ((readLength_iff ..).mpr second)))

end Der

theorem isValidDerSignature_iff (sig : ByteArray) :
    isValidDerSignature sig = true ↔ Der.Signature sig := by
  rw [← Der.parse_iff]
  cases h : Der.parse sig <;> simp [isValidDerSignature, h]

theorem der_refuses_empty (sig : ByteArray) (empty : sig.size = 0) :
    isValidDerSignature sig = false := by
  cases h : isValidDerSignature sig
  · rfl
  · have tag := ((isValidDerSignature_iff sig).mp h).1
    omega

theorem der_refuses_tag (sig : ByteArray) (tag : Der.byte sig 0 ≠ 48) :
    isValidDerSignature sig = false :=
  Bool.eq_false_iff.mpr fun h => tag ((isValidDerSignature_iff sig).mp h).2.1

theorem der_refuses_trailing (sig : ByteArray) (len body : Nat)
    (length : Der.LengthAt sig 1 len body) (trailing : body + len < sig.size) :
    isValidDerSignature sig = false := by
  apply Bool.eq_false_iff.mpr
  intro h
  obtain ⟨_, _, len', body', _, declared, total, _, _⟩ := (isValidDerSignature_iff sig).mp h
  obtain ⟨rfl, rfl⟩ := length.unique declared
  omega

theorem der_refuses_length_byte (sig : ByteArray)
    (bad : Der.byte sig 1 = 128 ∨ Der.byte sig 1 = 255) :
    isValidDerSignature sig = false := by
  apply Bool.eq_false_iff.mpr
  intro h
  obtain ⟨_, _, _, _, _, declared, _, _, _⟩ := (isValidDerSignature_iff sig).mp h
  rcases declared with short | long
  · have shortForm := short.2.1
    omega
  · have low := long.1
    have high := long.2.1
    omega

/-- Either INTEGER boundary from the encoding can be checked for redundant sign octets. -/
theorem der_refuses_integer_padding (sig : ByteArray) (len body offset intLen intBody : Nat)
    (outer : Der.LengthAt sig 1 len body)
    (atInteger : offset = body ∨ ∃ next, Der.IntegerAt sig body next ∧ offset = next)
    (inner : Der.LengthAt sig (offset + 1) intLen intBody) (long : 1 < intLen)
    (padding : (Der.byte sig intBody = 0 ∧ Der.byte sig (intBody + 1) < 128) ∨
      (Der.byte sig intBody = 255 ∧ 128 ≤ Der.byte sig (intBody + 1))) :
    isValidDerSignature sig = false := by
  apply Bool.eq_false_iff.mpr
  intro valid
  obtain ⟨_, _, _, _, middle, length, _, first, second⟩ := (isValidDerSignature_iff sig).mp valid
  obtain ⟨_, rfl⟩ := outer.unique length
  have current : ∃ next, Der.IntegerAt sig offset next := by
    rcases atInteger with rfl | ⟨next, first', rfl⟩
    · exact ⟨middle, first⟩
    · have equal := Option.some.inj
        (((Der.readInteger_iff ..).mpr first').symm.trans ((Der.readInteger_iff ..).mpr first))
      exact ⟨sig.size, equal.symm ▸ second⟩
  obtain ⟨_, _, _, _, _, length, minimal, _, _⟩ := current
  obtain ⟨rfl, rfl⟩ := inner.unique length
  have signs := minimal.2 long
  rcases padding with ⟨zero, small⟩ | ⟨ones, large⟩
  · rcases signs.1 with nonzero | high
    · exact nonzero zero
    · omega
  · rcases signs.2 with nonones | low
    · exact nonones ones
    · omega

end Secp256k1
