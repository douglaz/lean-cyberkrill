/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.ConsensusProofs
import FedimintInvite.Parts

namespace FedimintInvite

theorem bind_ok_iff {ε α β : Type} {x : Except ε α} {f : α → Except ε β} {b : β} :
    (x >>= f) = .ok b ↔ ∃ a, x = .ok a ∧ f a = .ok b := by
  cases x <;> simp [bind, Except.bind]

open Bitcoin.CompactSize in
private theorem readBigSize_lt {bytes rest : List UInt8} {n : Nat}
    (read : readBigSize bytes = .ok (n, rest)) : n < 2 ^ 64 := by
  unfold readBigSize at read
  split at read
  · simp at read
  · rename_i tag tail
    split at read
    · simp only [Except.ok.injEq, Prod.mk.injEq] at read
      omega
    · dsimp only at read
      generalize width : (if tag.toNat = 253 then 2 else if tag.toNat = 254 then 4 else 8) = w
        at read
      have small : w ≤ 8 := by
        rw [← width]
        split
        · decide
        · split <;> decide
      split at read
      · rename_i full
        simp only [Except.ok.injEq, Prod.mk.injEq] at read
        have bound := decodeLE_lt (tail.splitAt w).1.reverse
        rw [List.length_reverse, full, read.1] at bound
        exact Nat.lt_of_lt_of_le bound
          (Nat.le_trans (Nat.pow_le_pow_right (by decide) small) (by decide))
      · simp at read

theorem readMinimal_ok_iff {bytes rest : List UInt8} {n : Nat} :
    readMinimal bytes = .ok (n, rest) ↔ bytes = writeBigSize n ++ rest ∧ n < 2 ^ 64 := by
  constructor
  · intro read
    unfold readMinimal at read
    split at read
    · simp at read
    · rename_i m tail lax
      split at read
      · rename_i short
        simp only [Except.ok.injEq, Prod.mk.injEq] at read
        obtain ⟨rfl, rfl⟩ := read
        have bound := readBigSize_lt lax
        have split := (List.take_append_drop (writeBigSize m).length bytes).symm
        rw [short] at split
        rw [split, readBigSize_writeBigSize bound] at lax
        simp only [Except.ok.injEq, Prod.mk.injEq, true_and] at lax
        exact ⟨lax ▸ split, bound⟩
      · simp at read
  · rintro ⟨rfl, bound⟩
    simp [readMinimal, readBigSize_writeBigSize bound]

theorem takeBytes_ok_iff {bytes data rest : List UInt8} {n : Nat} :
    takeBytes n bytes = .ok (data, rest) ↔ bytes = data ++ rest ∧ data.length = n := by
  simp only [takeBytes, List.splitAt_eq]
  constructor
  · intro read
    split at read
    · simp only [Except.ok.injEq, Prod.mk.injEq] at read
      obtain ⟨rfl, rfl⟩ := read
      exact ⟨(List.take_append_drop n bytes).symm, by assumption⟩
    · simp at read
  · rintro ⟨rfl, rfl⟩
    simp

def RawPart.Bounded (part : RawPart) : Prop :=
  part.variant < 2 ^ 64 ∧ part.data.length < 2 ^ 64

private theorem readRawPart_ok_iff {bytes rest : List UInt8} {part : RawPart} :
    readRawPart bytes = .ok (part, rest) ↔
      bytes = writeRawPart part ++ rest ∧ part.Bounded := by
  simp only [readRawPart, bind_ok_iff, Prod.exists, readMinimal_ok_iff, takeBytes_ok_iff,
    pure, Except.pure, Except.ok.injEq, Prod.mk.injEq]
  constructor
  · rintro ⟨variant, _, ⟨rfl, small⟩, n, _, ⟨rfl, short⟩, data, _, ⟨rfl, rfl⟩, rfl, rfl⟩
    exact ⟨by simp [writeRawPart, List.append_assoc], small, short⟩
  · rintro ⟨rfl, small, short⟩
    exact ⟨part.variant, _, ⟨by rw [writeRawPart, List.append_assoc, List.append_assoc], small⟩,
      part.data.length, _, ⟨rfl, short⟩, part.data, rest, ⟨rfl, rfl⟩, rfl, rfl⟩

private theorem readRawParts_ok_iff {n : Nat} {bytes : List UInt8} {acc : Array RawPart}
    {parts : List RawPart} :
    readRawParts n bytes acc = .ok parts ↔ ∃ new, parts = acc.toList ++ new ∧ new.length = n ∧
      bytes = new.flatMap writeRawPart ∧ ∀ part ∈ new, part.Bounded := by
  induction n generalizing bytes acc with
  | zero =>
    simp only [readRawParts]
    constructor
    · intro read
      split at read
      · simp only [Except.ok.injEq] at read
        exact ⟨[], by simp [read], rfl, by assumption, by simp⟩
      · simp at read
    · rintro ⟨new, rfl, none, rfl, -⟩
      simp [List.eq_nil_of_length_eq_zero none]
  | succ n ih =>
    simp only [readRawParts]
    constructor
    · intro read
      split at read
      · simp at read
      · rename_i part rest first
        obtain ⟨rfl, bound⟩ := readRawPart_ok_iff.mp first
        obtain ⟨new, rfl, rfl, rfl, bounds⟩ := ih.mp read
        exact ⟨part :: new, by simp, by simp, by simp, by simpa using ⟨bound, bounds⟩⟩
    · rintro ⟨new, rfl, count, rfl, bounds⟩
      cases new with
      | nil => simp at count
      | cons part new =>
        rw [List.flatMap_cons, readRawPart_ok_iff.mpr ⟨rfl, bounds part (by simp)⟩]
        exact ih.mpr ⟨new, by simp, by simpa using count, rfl, fun p hp => bounds p (by simp [hp])⟩

/-- The reader accepts exactly what the writer produces, so no two spellings give the same parts
and nothing in the payload is skipped. -/
theorem parseParts_ok_iff {bytes : List UInt8} {parts : List RawPart} :
    parseParts bytes = .ok parts ↔
      bytes = writeParts parts ∧ parts.length < 2 ^ 64 ∧ ∀ part ∈ parts, part.Bounded := by
  simp only [parseParts, bind_ok_iff, Prod.exists, readMinimal_ok_iff, readRawParts_ok_iff]
  constructor
  · rintro ⟨_, _, ⟨rfl, small⟩, new, rfl, rfl, rfl, bounds⟩
    simpa [writeParts] using ⟨small, bounds⟩
  · rintro ⟨rfl, small, bounds⟩
    exact ⟨_, _, ⟨rfl, small⟩, parts, by simp, rfl, rfl, bounds⟩

theorem readText_stringBytes (s : String) (bound : s.toUTF8.size < 2 ^ 64) (rest : List UInt8) :
    readText (stringBytes s ++ rest) = .ok (s, rest) := by
  have taken : takeBytes s.toUTF8.size (s.toUTF8.data.toList ++ rest) =
      .ok (s.toUTF8.data.toList, rest) := takeBytes_ok_iff.mpr ⟨rfl, by simp⟩
  unfold readText stringBytes
  rw [List.append_assoc, readMinimal_ok_iff.mpr ⟨rfl, bound⟩]
  simp only [bind, Except.bind, taken, Array.toArray_toList]
  rw [show String.fromUTF8? ⟨s.toUTF8.data⟩ = some s from string_utf8_roundTrip s]

private theorem readGuardian_guardianData (g : Guardian) (bound : g.url.toUTF8.size < 2 ^ 64) :
    readGuardian (guardianData g) = .ok g := by
  have small := g.peerId.toNat_lt
  have peer : readMinimal (writeBigSize g.peerId.toNat) = .ok (g.peerId.toNat, []) :=
    readMinimal_ok_iff.mpr ⟨by simp, by omega⟩
  simp only [readGuardian, guardianData, readText_stringBytes _ bound, readPeer, peer, bind,
    Except.bind]
  rw [ite_eq_left (by omega)]
  simp

private theorem readSecret_stringBytes (s : String) (bound : s.toUTF8.size < 2 ^ 64) :
    readSecret (stringBytes s) = .ok s := by
  have read := readText_stringBytes s bound []
  rw [List.append_nil] at read
  simp [readSecret, read, bind, Except.bind]

theorem mapM_ok {α β ε : Type} (f : β → Except ε α) (g : α → β) (xs : List α)
    (each : ∀ x ∈ xs, f (g x) = .ok x) : (xs.map g).mapM f = .ok xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    rw [List.map_cons, List.mapM_cons, each x (by simp), ih fun y hy => each y (by simp [hy])]
    rfl

theorem dataOf_map {α : Type} (wanted variant : Nat) (f : α → List UInt8) (xs : List α) :
    dataOf wanted (xs.map fun x => ⟨variant, f x⟩) = if variant = wanted then xs.map f else [] := by
  induction xs with
  | nil => simp [dataOf]
  | cons x xs ih =>
    unfold dataOf at ih ⊢
    by_cases same : variant = wanted <;> simp_all

theorem inviteOfParts_inviteRawParts (inv : Invite) (federation : ByteArray)
    (fedSize : federation.size = 32)
    (fedId : inv.federationId = Bitcoin.Hex.encode federation)
    (nonempty : inv.guardians ≠ [])
    (sortedUnique : inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat))
    (urlBound : ∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64)
    (secretBound : ∀ s ∈ inv.apiSecret, s.toUTF8.size < 2 ^ 64) :
    inviteOfParts (inviteRawParts inv federation) = .ok inv := by
  have split (variant : Nat) : dataOf variant (inviteRawParts inv federation) =
      dataOf variant (inv.guardians.map fun g => ⟨0, guardianData g⟩) ++
      dataOf variant [⟨1, federation.data.toList⟩] ++
      dataOf variant (inv.apiSecret.toList.map fun s => ⟨2, stringBytes s⟩) := by
    simp only [dataOf, inviteRawParts, List.filter_append, List.map_append]
  have guardians : dataOf 0 (inviteRawParts inv federation) = inv.guardians.map guardianData := by
    rw [split, dataOf_map, dataOf_map]; simp [dataOf]
  have federations : dataOf 1 (inviteRawParts inv federation) = [federation.data.toList] := by
    rw [split, dataOf_map, dataOf_map]; simp [dataOf]
  have secrets : dataOf 2 (inviteRawParts inv federation) =
      inv.apiSecret.toList.map stringBytes := by
    rw [split, dataOf_map, dataOf_map]; simp [dataOf]
  have id : [federation.data.toList].mapM readFederationId = .ok [inv.federationId] := by
    rw [List.mapM_cons, readFederationId, ite_eq_left (by simpa using fedSize), fedId]
    rfl
  unfold inviteOfParts
  rw [guardians, federations, secrets,
    mapM_ok _ _ _ fun g hg => readGuardian_guardianData g (urlBound g hg), id,
    mapM_ok _ _ _ fun s hs => readSecret_stringBytes s (secretBound s (by simpa using hs))]
  simp only [bind, Except.bind]
  rw [ite_eq_right nonempty, sortGuardians_eq _ sortedUnique]
  cases inv with | mk _ _ secret => cases secret <;> rfl

end FedimintInvite
