/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.KeyProofs
import Init.Omega

namespace Secp256k1

attribute [local irreducible] parityRoot inverseCandidate

theorem Jacobian.toAffine_sound (q : Jacobian) (point : Affine) (h : q.toAffine = some point) :
    q.z ≠ 0 ∧ q.z * inverseCandidate q.z p % p = 1 ∧ point.onCurve := by
  unfold Jacobian.toAffine at h
  split at h
  · contradiction
  · rename_i nonzero
    dsimp only at h
    split at h
    · rename_i checked
      cases Option.some.inj h
      exact ⟨nonzero, checked⟩
    · contradiction

theorem verify_iff (hash signature key : ByteArray) :
    verify hash signature key = true ↔
      compactInputs hash signature ∧ scalarS signature ≤ n / 2 ∧
      scalarS signature * inverseCandidate (scalarS signature) n % n = 1 ∧
      ∃ q point, parseStrict key = some q ∧
        verifyPoint hash signature q (inverseCandidate (scalarS signature) n) = some point ∧
        point.x % n = scalarR signature := by
  unfold verify
  by_cases inputs : compactInputs hash signature ∧ scalarS signature ≤ n / 2
  · by_cases inverse : scalarS signature * inverseCandidate (scalarS signature) n % n = 1
    · cases parsed : parseStrict key with
      | none => simp [inputs.1, inputs.2, inverse]
      | some q =>
        cases computed : verifyPoint hash signature q (inverseCandidate (scalarS signature) n) with
        | none => simp [inputs.1, inputs.2, inverse, computed]
        | some point => simp [inputs.1, inputs.2, inverse, computed]
    · cases parsed : parseStrict key <;> simp [inputs.1, inputs.2, inverse]
  · rw [ite_eq_right inputs]
    simp only [Bool.false_eq_true, false_iff]
    exact fun h => inputs ⟨h.1, h.2.1⟩

theorem verify_refuses (hash signature key : ByteArray)
    (invalid : ¬compactInputs hash signature ∨ n / 2 < scalarS signature ∨
      isValidPubkey key = false) : verify hash signature key = false := by
  apply Bool.eq_false_iff.mpr
  intro h
  obtain ⟨inputs, low, _, q, _, parsed, _, _⟩ := (verify_iff hash signature key).mp h
  rcases invalid with bad | high | invalidKey
  · exact bad inputs
  · omega
  · simp [isValidPubkey, parsed] at invalidKey

theorem verify_sound (hash signature key : ByteArray) (h : verify hash signature key = true) :
    compactInputs hash signature ∧ scalarS signature ≤ n / 2 ∧
    ∃ si q point, scalarS signature * si % n = 1 ∧ parseStrict key = some q ∧
      (Jacobian.jointMul (digestScalar hash * si % n) (scalarR signature * si % n) q).toAffine =
        some point ∧ point.onCurve ∧ point.x % n = scalarR signature := by
  obtain ⟨inputs, low, inverse, q, point, parsed, computed, x⟩ := (verify_iff hash signature key).mp h
  exact ⟨inputs, low, _, q, point, inverse, parsed, computed,
    (Jacobian.toAffine_sound _ _ computed).2.2, x⟩

theorem recover_iff (hash signature : ByteArray) (recid : UInt8) (out : ByteArray) :
    recover hash signature recid = some out ↔
      compactInputs hash signature ∧ recid.toNat ≤ 3 ∧
      scalarR signature * inverseCandidate (scalarR signature) n % n = 1 ∧
      ∃ rPoint q, liftX (recoveryX signature recid) (recid.toNat % 2) = some rPoint ∧
        recoverPoint hash signature rPoint (inverseCandidate (scalarR signature) n) = some q ∧
        checkedCompressed (encodeCompressed q) = some out := by
  unfold recover
  by_cases inputs : compactInputs hash signature ∧ recid.toNat ≤ 3
  · simp only [inputs, ite_true, true_and, Option.bind_eq_some_iff]
    constructor
    · rintro ⟨rPoint, lifted, computed⟩
      split at computed
      · rename_i inverse
        simp only [Option.bind_eq_some_iff] at computed
        obtain ⟨q, recovered, checked⟩ := computed
        exact ⟨inverse, rPoint, q, lifted, recovered, checked⟩
      · contradiction
    · rintro ⟨inverse, rPoint, q, lifted, recovered, checked⟩
      refine ⟨rPoint, lifted, ?_⟩
      rw [ite_eq_left inverse]
      exact Option.bind_eq_some_iff.mpr ⟨q, recovered, checked⟩
  · rw [ite_eq_right inputs]
    simp only [reduceCtorEq, false_iff]
    exact fun h => inputs ⟨h.1, h.2.1⟩

theorem recover_sound (hash signature : ByteArray) (recid : UInt8) (out : ByteArray)
    (h : recover hash signature recid = some out) :
    compactInputs hash signature ∧ recid.toNat ≤ 3 ∧ out.size = 33 ∧ isValidPubkey out = true ∧
    ∃ ri rPoint q, rPoint.x = recoveryX signature recid ∧ rPoint.onCurve ∧
      rPoint.y % 2 = recid.toNat % 2 ∧ scalarR signature * ri % n = 1 ∧
      recoverPoint hash signature rPoint ri = some q ∧ q.onCurve ∧ out = encodeCompressed q := by
  obtain ⟨inputs, id, inverse, rPoint, q, lifted, computed, checked⟩ :=
    (recover_iff hash signature recid out).mp h
  obtain ⟨rfl, onCurve, parity⟩ := (liftX_iff _ _ _).mp lifted
  obtain ⟨size, valid, rfl⟩ := (checkedCompressed_iff _ _).mp checked
  exact ⟨inputs, id, size, valid, _, _, q, rfl, onCurve, parity, inverse, computed,
    (Jacobian.toAffine_sound _ _ computed).2.2, rfl⟩

theorem recover_refuses (hash signature : ByteArray) (recid : UInt8)
    (invalid : ¬compactInputs hash signature ∨ 3 < recid.toNat ∨ p ≤ recoveryX signature recid) :
    recover hash signature recid = none := by
  cases h : recover hash signature recid with
  | none => rfl
  | some out =>
    obtain ⟨inputs, id, _, _, _, rPoint, _, x, bounds, _, _, _, _, _⟩ :=
      recover_sound hash signature recid out h
    rcases invalid with bad | idTooHigh | xTooHigh
    · exact (bad inputs).elim
    · omega
    · have xValid := bounds.1
      omega

end Secp256k1
