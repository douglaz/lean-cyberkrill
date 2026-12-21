/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.KeyProofs
import Init.Omega

namespace Secp256k1

attribute [local irreducible] parityRoot inverseCandidate

def Jacobian.AffineSpec (q : Jacobian) (point : Affine) : Prop :=
  q.z ≠ 0 ∧ point.onCurve ∧
  ∃ zi, q.z * zi % p = 1 ∧
    point.x = q.x * (zi * zi % p) % p ∧
    point.y = q.y * ((zi * zi % p) * zi % p) % p

theorem Jacobian.toAffine_eq_some_iff (q : Jacobian) (point : Affine) :
    q.toAffine = some point ↔
      let zi := inverseCandidate q.z p
      q.z ≠ 0 ∧ q.z * zi % p = 1 ∧
        point = ⟨q.x * (zi * zi % p) % p, q.y * ((zi * zi % p) * zi % p) % p⟩ ∧
        point.onCurve := by
  unfold Jacobian.toAffine
  dsimp only
  by_cases zero : q.z = 0
  · simp [zero]
  · rw [ite_eq_right zero]
    constructor
    · intro h
      split at h
      · rename_i checked
        cases Option.some.inj h
        exact ⟨zero, checked.1, rfl, checked.2⟩
      · contradiction
    · rintro ⟨_, inverse, rfl, onCurve⟩
      rw [ite_eq_left ⟨inverse, onCurve⟩]
      rfl

theorem Jacobian.toAffine_eq_none_iff (q : Jacobian) :
    q.toAffine = none ↔
      let zi := inverseCandidate q.z p
      let point : Affine := ⟨q.x * (zi * zi % p) % p, q.y * ((zi * zi % p) * zi % p) % p⟩
      ¬(q.z ≠ 0 ∧ q.z * zi % p = 1 ∧ point.onCurve) := by
  dsimp only
  constructor
  · intro refused ⟨nonzero, inverse, onCurve⟩
    have accepted := (Jacobian.toAffine_eq_some_iff q _).mpr ⟨nonzero, inverse, rfl, onCurve⟩
    rw [refused] at accepted
    contradiction
  · intro invalid
    cases result : q.toAffine with
    | none => rfl
    | some point =>
      obtain ⟨nonzero, inverse, rfl, onCurve⟩ := (Jacobian.toAffine_eq_some_iff q point).mp result
      exact (invalid ⟨nonzero, inverse, onCurve⟩).elim

theorem Jacobian.toAffine_sound (q : Jacobian) (point : Affine) (h : q.toAffine = some point) :
    Jacobian.AffineSpec q point := by
  obtain ⟨nonzero, inverse, rfl, onCurve⟩ := (Jacobian.toAffine_eq_some_iff q point).mp h
  exact ⟨nonzero, onCurve, _, inverse, rfl, rfl⟩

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
    ∃ si q projective point, scalarS signature * si % n = 1 ∧ parseStrict key = some q ∧
      Jacobian.JointSpec (digestScalar hash * si % n) (scalarR signature * si % n) q projective ∧
      Jacobian.AffineSpec projective point ∧ point.x % n = scalarR signature := by
  obtain ⟨inputs, low, inverse, q, point, parsed, computed, x⟩ := (verify_iff hash signature key).mp h
  exact ⟨inputs, low, _, q, _, point, inverse, parsed, Jacobian.jointMul_spec ..,
    Jacobian.toAffine_sound _ _ computed, x⟩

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
    compactInputs hash signature ∧ recid.toNat ≤ 3 ∧ isValidPubkey out = true ∧
    ∃ ri rPoint negZ projective q, rPoint.x = recoveryX signature recid ∧ rPoint.onCurve ∧
      rPoint.y % 2 = recid.toNat % 2 ∧ scalarR signature * ri % n = 1 ∧
      negZ < n ∧ (negZ + digestScalar hash) % n = 0 ∧
      Jacobian.JointSpec (negZ * ri % n) (scalarS signature * ri % n) rPoint projective ∧
      Jacobian.AffineSpec projective q ∧ CompressedEncoding out q.x q.y := by
  obtain ⟨inputs, id, inverse, rPoint, q, lifted, computed, checked⟩ :=
    (recover_iff hash signature recid out).mp h
  obtain ⟨rfl, onCurve, parity⟩ := (liftX_iff _ _ _).mp lifted
  obtain ⟨_, valid, rfl⟩ := (checkedCompressed_iff _ _).mp checked
  obtain ⟨negBound, negSum⟩ := negDigestScalar_spec hash
  have affine := Jacobian.toAffine_sound _ _ computed
  have fits : q.x < 2 ^ 256 := Nat.lt_trans affine.2.1.1 (by decide)
  exact ⟨inputs, id, valid, _, _, _, _, q, rfl, onCurve, parity, inverse, negBound, negSum,
    Jacobian.jointMul_spec .., affine, encodeCompressed_spec q fits⟩

theorem recover_refuses (hash signature : ByteArray) (recid : UInt8)
    (invalid : ¬compactInputs hash signature ∨ 3 < recid.toNat ∨ p ≤ recoveryX signature recid) :
    recover hash signature recid = none := by
  cases h : recover hash signature recid with
  | none => rfl
  | some out =>
    obtain ⟨inputs, id, _, _, rPoint, _, _, _, x, bounds, _⟩ :=
      recover_sound hash signature recid out h
    rcases invalid with bad | idTooHigh | xTooHigh
    · exact (bad inputs).elim
    · omega
    · have xValid := bounds.1
      omega

end Secp256k1
