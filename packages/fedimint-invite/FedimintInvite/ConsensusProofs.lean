/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Consensus

namespace FedimintInvite

open Bitcoin.CompactSize in
theorem readBigSize_writeBigSize {value : Nat} (bound : value < 2 ^ 64)
    (rest : List UInt8) :
    readBigSize (writeBigSize value ++ rest) = .ok (value, rest) := by
  unfold writeBigSize
  rw [Nat.mod_eq_of_lt bound]
  by_cases small : value < 253
  · have m : value % 256 = value := Nat.mod_eq_of_lt (by omega)
    simp [small, readBigSize, m]
  · have wide (w : Nat) (fits : value < 256 ^ w) :
        (unsignedLE w value).reverse.length = w ∧
        decodeLE (unsignedLE w value).reverse.reverse = value := by
      simp [unsignedLE_length, decodeLE_unsignedLE, Nat.mod_eq_of_lt fits]
    by_cases two : value ≤ 65535
    · obtain ⟨len, dec⟩ := wide 2 (by omega)
      simp only [List.reverse_reverse] at dec
      simp [small, two, readBigSize, len, dec]
    · by_cases four : value ≤ 4294967295
      · obtain ⟨len, dec⟩ := wide 4 (by omega)
        simp only [List.reverse_reverse] at dec
        simp [small, two, four, readBigSize, len, dec]
      · obtain ⟨len, dec⟩ := wide 8 (by omega)
        simp only [List.reverse_reverse] at dec
        simp [small, two, four, readBigSize, len, dec]

theorem string_utf8_roundTrip (s : String) : String.fromUTF8? s.toUTF8 = some s := by
  simp only [String.toUTF8_eq_toByteArray, String.fromUTF8?]
  simp only [dite_eq_left s.isValidUTF8]
  rfl

theorem sortGuardians_eq (guardians : List Guardian)
    (sortedUnique : guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat)) :
    sortGuardians guardians = guardians := by
  apply List.mergeSort_of_pairwise
  exact sortedUnique.imp (fun h => by simpa using Nat.le_of_lt h)

end FedimintInvite
