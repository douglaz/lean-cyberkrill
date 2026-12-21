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

def CompressedEncoding (out : ByteArray) (x y : Nat) : Prop :=
  out.size = 33 ∧ out[0]! = (if y % 2 = 0 then 2 else 3) ∧
  bigEndian (out.extract 1 33) = x

private theorem compressed_prefix (y : Nat) :
    2 + (y % 2).toUInt8 = (if y % 2 = 0 then 2 else 3) := by
  by_cases even : y % 2 = 0
  · simp [even]
  · have odd : y % 2 = 1 := by omega
    simp [odd]

private theorem compressed_parts (y x : Nat) (payload : ByteArray)
    (size : payload.size = 32) (value : bigEndian payload = x) :
    CompressedEncoding ((ByteArray.empty.push (2 + (y % 2).toUInt8)) ++ payload) x y := by
  let header := ByteArray.empty.push (2 + (y % 2).toUInt8)
  have headerSize : header.size = 1 := rfl
  have first : 0 < header.size := by omega
  have length : (header ++ payload).size = 33 := by
    simp [headerSize, size]
  refine ⟨length, ?_, ?_⟩
  · change (header ++ payload)[0]! = _
    rw [getElem!_pos _ _ (by omega), ByteArray.getElem_append_left first,
      ← getElem!_pos header 0 first]
    change (ByteArray.empty.push (2 + (y % 2).toUInt8))[ByteArray.empty.size]! = _
    rw [ByteArray.getElem!_push_eq, compressed_prefix]
  · change bigEndian ((header ++ payload).extract 1 33) = x
    rw [ByteArray.extract_append_eq_right headerSize.symm (by omega), value]

theorem encodeCompressed_spec (q : Affine) (fits : q.x < 2 ^ 256) :
    CompressedEncoding (encodeCompressed q) q.x q.y := by
  obtain ⟨size, value⟩ := bytes32_spec q.x fits
  exact compressed_parts q.y q.x _ size value

private theorem foldBE_injective (len : Nat) (xs ys : Array UInt8)
    (sizeX : xs.size = len) (sizeY : ys.size = len)
    (value : xs.foldl (fun a b => a * 256 + b.toNat) 0 =
      ys.foldl (fun a b => a * 256 + b.toNat) 0) : xs = ys := by
  induction len generalizing xs ys with
  | zero => rw [Array.size_eq_zero_iff.mp sizeX, Array.size_eq_zero_iff.mp sizeY]
  | succ len ih =>
    obtain ⟨xs, x, rfl⟩ := Array.exists_push_of_size_eq_add_one sizeX
    obtain ⟨ys, y, rfl⟩ := Array.exists_push_of_size_eq_add_one sizeY
    simp only [Array.size_push, Nat.add_right_cancel_iff] at sizeX sizeY
    simp only [Array.foldl_push] at value
    have hx := x.toNat_lt
    have hy := y.toNat_lt
    rw [ih xs ys sizeX sizeY (by omega), UInt8.toNat_inj.mp (by omega : x.toNat = y.toNat)]

private theorem bigEndian_injective (xs ys : ByteArray) (size : xs.size = ys.size)
    (value : bigEndian xs = bigEndian ys) : xs = ys :=
  ByteArray.ext (foldBE_injective xs.size xs.data ys.data rfl size.symm value)

theorem CompressedEncoding.unique (a b : ByteArray) (x y : Nat)
    (ha : CompressedEncoding a x y) (hb : CompressedEncoding b x y) : a = b := by
  have same : a.extract 1 33 = b.extract 1 33 :=
    bigEndian_injective _ _ (by simp [ha.1, hb.1]) (ha.2.2.trans hb.2.2.symm)
  have splitKey (key : ByteArray) (len : key.size = 33) :
      key = (ByteArray.empty.push key[0]!) ++ key.extract 1 33 := by
    have bound : 0 < key.size := by omega
    have h := ByteArray.extract_eq_extract_append_extract (a := key) (i := 0) (k := key.size) 1
      (by decide) (by omega)
    rw [ByteArray.extract_zero_size, ByteArray.extract_add_one (by omega)] at h
    rw [getElem!_pos key 0 bound, ← len]
    exact h
  rw [splitKey a ha.1, splitKey b hb.1, ha.2.1, hb.2.1, same]

theorem compress_uncompressed_iff (key out : ByteArray) (size : key.size = 65)
    (tag : key[0]! = 4) :
    compressPubkey key = some out ↔
      (⟨sec1X key, sec1Y key⟩ : Affine).onCurve ∧
      CompressedEncoding out (sec1X key) (sec1Y key) ∧ isValidPubkey out = true := by
  have bound : 0 < key.size := by omega
  have tagNat : sec1Tag key = 4 := by
    simpa [sec1Tag, getElem?_pos key 0 bound, getElem!_pos key 0 bound] using
      congrArg UInt8.toNat tag
  have c : ¬compressedFormat key := fun h => by
    have s := h.1
    omega
  have u : uncompressedFormat key := ⟨size, tagNat⟩
  let encoded := (ByteArray.empty.push (2 + (sec1Y key % 2).toUInt8)) ++ key.extract 1 33
  have encoding : CompressedEncoding encoded (sec1X key) (sec1Y key) :=
    compressed_parts _ _ _ (by simp [size]) (readBE_extract key 1 32).symm
  simp only [compressPubkey, ite_eq_right c, u, true_or, ite_true, Option.bind_eq_some_iff]
  constructor
  · rintro ⟨q, parsed, checked⟩
    obtain ⟨rfl, curve⟩ := (parseUncompressed_iff key q).mp parsed
    obtain ⟨_, valid, rfl⟩ := (checkedCompressed_iff encoded out).mp checked
    exact ⟨curve, encoding, valid⟩
  · rintro ⟨curve, output, valid⟩
    have h := CompressedEncoding.unique _ _ _ _ output encoding
    subst out
    exact ⟨_, (parseUncompressed_iff key _).mpr ⟨rfl, curve⟩,
      (checkedCompressed_iff encoded encoded).mpr ⟨encoding.1, valid, rfl⟩⟩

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
