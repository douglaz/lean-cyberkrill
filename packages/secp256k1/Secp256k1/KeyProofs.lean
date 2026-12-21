/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.Operations
import Init.Omega

namespace Secp256k1

attribute [local irreducible] parityRoot rootCandidate

theorem liftX_iff (x parity : Nat) (q : Affine) :
    liftX x parity = some q ↔ q = ⟨x, parityRoot x parity⟩ ∧ q.onCurve ∧ q.y % 2 = parity := by
  unfold liftX
  dsimp only
  split
  · rename_i valid
    constructor
    · intro h
      cases Option.some.inj h
      exact ⟨rfl, valid⟩
    · rintro ⟨rfl, _⟩
      rfl
  · rename_i invalid
    simp only [reduceCtorEq, false_iff]
    rintro ⟨rfl, valid⟩
    exact invalid valid

theorem parseUncompressed_iff (key : ByteArray) (point : Affine) :
    parseUncompressed key = some point ↔
      point = ⟨sec1X key, sec1Y key⟩ ∧ point.onCurve := by
  unfold parseUncompressed
  dsimp only
  split
  · rename_i valid
    constructor
    · intro h
      cases Option.some.inj h
      exact ⟨rfl, valid⟩
    · rintro ⟨rfl, _⟩
      rfl
  · rename_i invalid
    simp only [reduceCtorEq, false_iff]
    rintro ⟨rfl, valid⟩
    exact invalid valid

theorem parseStrict_iff (key : ByteArray) (q : Affine) :
    parseStrict key = some q ↔
      (compressedFormat key ∧ q = ⟨sec1X key, parityRoot (sec1X key) (sec1Tag key % 2)⟩ ∧
        q.onCurve ∧ q.y % 2 = sec1Tag key % 2) ∨
      (uncompressedFormat key ∧ q = ⟨sec1X key, sec1Y key⟩ ∧ q.onCurve) := by
  unfold parseStrict
  by_cases c : compressedFormat key
  · have notU : ¬uncompressedFormat key := by
      intro u
      have a := c.1
      have b := u.1
      omega
    simp [c, notU, liftX_iff]
  · by_cases u : uncompressedFormat key <;> simp [c, u, parseUncompressed_iff]

theorem isValidPubkey_iff (key : ByteArray) :
    isValidPubkey key = true ↔
      (compressedFormat key ∧
        (⟨sec1X key, parityRoot (sec1X key) (sec1Tag key % 2)⟩ : Affine).onCurve ∧
        parityRoot (sec1X key) (sec1Tag key % 2) % 2 = sec1Tag key % 2) ∨
      (uncompressedFormat key ∧ (⟨sec1X key, sec1Y key⟩ : Affine).onCurve) := by
  unfold isValidPubkey
  rw [Option.isSome_iff_exists]
  constructor
  · rintro ⟨point, h⟩
    rcases (parseStrict_iff key point).mp h with ⟨c, rfl, facts⟩ | ⟨u, rfl, facts⟩
    · exact Or.inl ⟨c, facts⟩
    · exact Or.inr ⟨u, facts⟩
  · rintro (⟨c, facts⟩ | ⟨u, facts⟩)
    · exact ⟨_, (parseStrict_iff key _).mpr (Or.inl ⟨c, rfl, facts⟩)⟩
    · exact ⟨_, (parseStrict_iff key _).mpr (Or.inr ⟨u, rfl, facts⟩)⟩

theorem pubkey_refuses_hybrid (key : ByteArray) (tag : sec1Tag key = 6 ∨ sec1Tag key = 7) :
    isValidPubkey key = false := by
  apply Bool.eq_false_iff.mpr
  intro h
  rcases (isValidPubkey_iff key).mp h with ⟨c, _⟩ | ⟨u, _⟩
  · have tagValue := c.2
    omega
  · have tagValue := u.2
    omega

theorem pubkey_refuses_length (key : ByteArray) (short : key.size ≠ 33) (long : key.size ≠ 65) :
    isValidPubkey key = false := by
  apply Bool.eq_false_iff.mpr
  intro h
  rcases (isValidPubkey_iff key).mp h with ⟨c, _⟩ | ⟨u, _⟩
  · exact short c.1
  · exact long u.1

theorem isValidXOnlyPubkey_iff (key : ByteArray) :
    isValidXOnlyPubkey key = true ↔
      key.size = 32 ∧ readBE key 0 32 < p ∧
      rootCandidate (readBE key 0 32) * rootCandidate (readBE key 0 32) % p =
        curveRhs (readBE key 0 32) := by
  simp [isValidXOnlyPubkey]

theorem isValidXOnlyPubkey_sound (key : ByteArray) (h : isValidXOnlyPubkey key = true) :
    key.size = 32 ∧ ∃ y, (⟨readBE key 0 32, y⟩ : Affine).onCurve := by
  obtain ⟨size, bound, square⟩ := (isValidXOnlyPubkey_iff key).mp h
  refine ⟨size, rootCandidate (readBE key 0 32), ?_⟩
  exact ⟨bound, rootCandidate_lt _, square⟩

theorem checkedCompressed_iff (encoded out : ByteArray) :
    checkedCompressed encoded = some out ↔
      encoded.size = 33 ∧ isValidPubkey encoded = true ∧ out = encoded := by
  unfold checkedCompressed
  split
  · rename_i valid
    simp [valid.1, valid.2, eq_comm]
  · rename_i invalid
    simp only [reduceCtorEq, false_iff]
    exact fun h => invalid ⟨h.1, h.2.1⟩

theorem compress_valid_identity (key : ByteArray) (size : key.size = 33)
    (valid : isValidPubkey key = true) : compressPubkey key = some key := by
  have c : compressedFormat key := by
    rcases (isValidPubkey_iff key).mp valid with ⟨c, _⟩ | ⟨u, _⟩
    · exact c
    · have otherSize := u.1
      omega
  simp only [compressPubkey, ite_eq_left c]
  exact (checkedCompressed_iff key key).mpr ⟨size, valid, rfl⟩

theorem compress_sound (key out : ByteArray) (h : compressPubkey key = some out) :
    out.size = 33 ∧ isValidPubkey out = true ∧ compressPubkey out = some out := by
  suffices valid : out.size = 33 ∧ isValidPubkey out = true from
    ⟨valid.1, valid.2, compress_valid_identity out valid.1 valid.2⟩
  unfold compressPubkey at h
  split at h
  · obtain ⟨size, valid, rfl⟩ := (checkedCompressed_iff key out).mp h
    exact ⟨size, valid⟩
  · split at h
    · obtain ⟨_, _, checked⟩ := Option.bind_eq_some_iff.mp h
      obtain ⟨size, valid, rfl⟩ := (checkedCompressed_iff _ _).mp checked
      exact ⟨size, valid⟩
    · contradiction

theorem compress_hybrid_iff (key out : ByteArray) (tag : sec1Tag key = 6 ∨ sec1Tag key = 7) :
    compressPubkey key = some out ↔
      hybridFormat key ∧ (⟨sec1X key, sec1Y key⟩ : Affine).onCurve ∧
        checkedCompressed ((ByteArray.empty.push (2 + (sec1Y key % 2).toUInt8)) ++
          key.extract 1 33) = some out := by
  have c : ¬compressedFormat key := fun h => by
    have tagValue := h.2
    omega
  have u : ¬uncompressedFormat key := fun h => by
    have tagValue := h.2
    omega
  unfold compressPubkey
  by_cases hybrid : hybridFormat key
  · by_cases point : (⟨sec1X key, sec1Y key⟩ : Affine).onCurve <;>
      simp [c, u, hybrid, parseUncompressed, point, Option.bind]
  · simp [c, u, hybrid]

theorem compress_refuses_hybrid_parity (key : ByteArray)
    (tag : sec1Tag key = 6 ∨ sec1Tag key = 7) (wrong : sec1Tag key % 2 ≠ sec1Y key % 2) :
    compressPubkey key = none := by
  have c : ¬compressedFormat key := fun h => by
    have tagValue := h.2
    omega
  have u : ¬uncompressedFormat key := fun h => by
    have tagValue := h.2
    omega
  have hybrid : ¬hybridFormat key := fun h => wrong h.2.2
  simp [compressPubkey, c, u, hybrid]

end Secp256k1
