/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Base64

/-! # Base64 round trips

`onchain-create-psbt`, `onchain-create-funded-psbt`, `onchain-move-utxos` and
`onchain-decode-psbt` read and write PSBTs as Base64. Decoding gives back every
byte encoded, and a decoded text is the one encoding of its bytes: no other
padding, padding bits, placement of `=` or extra character is accepted. -/

namespace Bitcoin.Base64

/-- The encoding group by group, written structurally. -/
private def chunks : List UInt8 → List Char
  | [] => []
  | [a] => encodeGroup [a]
  | [a, b] => encodeGroup [a, b]
  | a :: b :: c :: rest => encodeGroup [a, b, c] ++ chunks rest

/-! ## A single group -/

private theorem ascii {n : Nat} (h : n < 128) : (Char.ofNat n).toNat = n := by
  have valid : Char.isValidCharNat n := Or.inl (by omega)
  rw [Char.ofNat, dite_eq_left valid]
  exact UInt32.toNat_ofNatLT

private theorem value_symbol (v : Nat) : value (symbol v) = some (v % 64) := by
  unfold symbol
  dsimp only
  have h := Nat.mod_lt v (by decide : 0 < 64)
  split <;> (try split) <;> (try split) <;> (try split)
  all_goals
    unfold value
    dsimp only
    rw [ascii (by omega)]
    split <;> (try split) <;> (try split) <;> (try split) <;> (try split) <;>
      simp only [Option.some.injEq, reduceCtorEq] <;> omega

private theorem symbol_value {c : Char} {v : Nat} (h : value c = some v) :
    v < 64 ∧ symbol v = c := by
  unfold value at h
  dsimp only at h
  split at h <;> (try split at h) <;> (try split at h) <;> (try split at h) <;> (try split at h)
  all_goals try { cases h; done }
  all_goals
    injection h with eq
    subst v
    refine ⟨by omega, ?_⟩
    unfold symbol
    rw [Nat.mod_eq_of_lt (by omega)]
    dsimp only
    split <;> (try split) <;> (try split) <;> (try split)
    all_goals
      first
      | exfalso; omega
      | apply Char.toNat_inj.mp
        rw [ascii (by omega)]
        omega

private theorem value_pad : value '=' = none := by decide

private theorem symbol_ne_pad (v : Nat) : symbol v ≠ '=' := by
  intro h
  have hv := value_symbol v
  rw [h, value_pad] at hv
  cases hv

private theorem byte_eq {n : Nat} {a : UInt8} (h : n % 256 = a.toNat) : UInt8.ofNat n = a := by
  apply UInt8.toNat_inj.mp
  simpa [UInt8.toNat_ofNat'] using h

private theorem symbol_congr {a b : Nat} (h : a % 64 = b % 64) :
    symbol a = symbol b := by
  unfold symbol
  rw [h]

private theorem decode_one (a : UInt8) : decodeGroup true (encodeGroup [a]) = some [a] := by
  have ha := a.toNat_lt
  simp only [encodeGroup, decodeGroup, value_symbol, bind, Option.bind, ite_true]
  split
  · exact congrArg (fun b => some [b]) (byte_eq (by omega))
  · exfalso
    rename_i invalid
    apply invalid
    simp

private theorem decode_two (a b : UInt8) : decodeGroup true (encodeGroup [a, b]) = some [a, b] := by
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  simp only [encodeGroup, decodeGroup, value_symbol, symbol_ne_pad, bind, Option.bind, ite_false,
    ite_true]
  split
  · simp only [Option.some.injEq, List.cons.injEq, and_true]
    exact ⟨byte_eq (by omega), byte_eq (by omega)⟩
  · exfalso
    rename_i invalid
    apply invalid
    simp

private theorem decode_three (last : Bool) (a b c : UInt8) :
    decodeGroup last (encodeGroup [a, b, c]) = some [a, b, c] := by
  have ha := a.toNat_lt
  have hb := b.toNat_lt
  have hc := c.toNat_lt
  simp only [encodeGroup, decodeGroup, value_symbol, symbol_ne_pad, bind, Option.bind, pure,
    ite_false, Option.some.injEq, List.cons.injEq, and_true]
  exact ⟨byte_eq (by omega), byte_eq (by omega), byte_eq (by omega)⟩

private theorem decodeGroup_inv {last : Bool} {a b c d : Char} {group : List UInt8}
    (h : decodeGroup last [a, b, c, d] = some group) :
    encodeGroup group = [a, b, c, d] ∧
      (group.length = 3 ∨ last = true ∧ (group.length = 1 ∨ group.length = 2)) := by
  simp only [decodeGroup, bind, Option.bind, pure] at h
  cases va : value a with
  | none => simp [va] at h
  | some x =>
    cases vb : value b with
    | none => simp [va, vb] at h
    | some y =>
      obtain ⟨hx, sa⟩ := symbol_value va
      obtain ⟨hy, sb⟩ := symbol_value vb
      simp only [va, vb] at h
      by_cases pc : c = '='
      · subst c
        simp only [ite_true] at h
        split at h
        · rename_i pad
          simp only [Bool.and_eq_true, beq_iff_eq] at pad
          obtain ⟨⟨rfl, rfl⟩, zero⟩ := pad
          cases h
          refine ⟨?_, .inr ⟨rfl, .inl rfl⟩⟩
          simp only [encodeGroup, List.cons.injEq, and_true, ← sa, ← sb]
          constructor <;> apply symbol_congr <;> simp only [UInt8.toNat_ofNat'] <;> omega
        · cases h
      · simp only [pc, ite_false] at h
        cases vc : value c with
        | none => simp [vc] at h
        | some z =>
          obtain ⟨hz, sc⟩ := symbol_value vc
          simp only [vc] at h
          by_cases pd : d = '='
          · subst d
            simp only [ite_true] at h
            split at h
            · rename_i pad
              simp only [Bool.and_eq_true, beq_iff_eq] at pad
              obtain ⟨rfl, zero⟩ := pad
              cases h
              refine ⟨?_, .inr ⟨rfl, .inr rfl⟩⟩
              simp only [encodeGroup, List.cons.injEq, and_true, ← sa, ← sb, ← sc]
              refine ⟨?_, ?_, ?_⟩ <;> apply symbol_congr <;> simp only [UInt8.toNat_ofNat'] <;> omega
            · cases h
          · simp only [pd, ite_false] at h
            cases vd : value d with
            | none => simp [vd] at h
            | some w =>
              obtain ⟨hw, sd⟩ := symbol_value vd
              simp only [vd, Option.some.injEq] at h
              subst group
              refine ⟨?_, .inl rfl⟩
              simp only [encodeGroup, List.cons.injEq, and_true, ← sa, ← sb, ← sc, ← sd]
              refine ⟨?_, ?_, ?_, ?_⟩ <;> apply symbol_congr <;> simp only [UInt8.toNat_ofNat'] <;> omega

private theorem chunks_append_group {g tail : List UInt8}
    (full : g.length = 3 ∨ tail = [] ∧ (g.length = 1 ∨ g.length = 2)) :
    chunks (g ++ tail) = encodeGroup g ++ chunks tail := by
  rcases full with h | ⟨rfl, h | h⟩
  all_goals
    cases g with
    | nil => simp at h
    | cons a g =>
      cases g with
      | nil => simp_all [chunks]
      | cons b g =>
        cases g with
        | nil => simp_all [chunks]
        | cons c g => simp_all [chunks]

private theorem chunks_mod (bytes : List UInt8) : (chunks bytes).length % 4 = 0 := by
  fun_induction chunks bytes <;> simp_all [encodeGroup]
  omega

private theorem chunks_length (bytes : List UInt8) : bytes.length ≤ (chunks bytes).length := by
  fun_induction chunks bytes <;> simp_all [encodeGroup]
  omega

private theorem encode_go (fuel : Nat) (bytes : List UInt8) (acc : Array Char)
    (bound : bytes.length ≤ fuel) : encodeList.go fuel bytes acc = acc.toList ++ chunks bytes := by
  induction fuel generalizing bytes acc with
  | zero =>
    have : bytes = [] := List.eq_nil_of_length_eq_zero (by omega)
    simp [this, encodeList.go, chunks]
  | succ fuel ih =>
    match bytes with
    | [] => simp [encodeList.go, chunks]
    | [a] => simp [encodeList.go, ih, chunks]
    | [a, b] => simp [encodeList.go, ih, chunks]
    | a :: b :: c :: tail =>
      have room : tail.length ≤ fuel := by simp at bound; omega
      simp [encodeList.go, ih _ _ room, chunks, List.append_assoc]

private theorem decode_go (bytes : List UInt8) (fuel : Nat) (acc : Array UInt8)
    (bound : bytes.length < fuel) :
    decodeList.go fuel (chunks bytes) acc = some (acc.toList ++ bytes) := by
  fun_induction chunks bytes generalizing fuel acc
  case case1 =>
    cases fuel with
    | zero => omega
    | succ fuel => simp [decodeList.go]
  case case2 a =>
    obtain ⟨fuel, rfl⟩ := Nat.exists_eq_succ_of_ne_zero (show fuel ≠ 0 by omega)
    cases fuel with
    | zero => simp at bound
    | succ fuel =>
      simp only [decodeList.go, encodeGroup, List.drop_succ_cons, List.drop_zero,
        List.isEmpty_nil, List.take_succ_cons, List.take_zero] at *
      rw [← encodeGroup.eq_1, decode_one]
      simp
  case case3 a b =>
    obtain ⟨fuel, rfl⟩ := Nat.exists_eq_succ_of_ne_zero (show fuel ≠ 0 by omega)
    cases fuel with
    | zero => simp at bound
    | succ fuel =>
      simp only [decodeList.go, encodeGroup, List.drop_succ_cons, List.drop_zero,
        List.isEmpty_nil, List.take_succ_cons, List.take_zero]
      rw [← encodeGroup.eq_2, decode_two]
      simp
  case case4 a b c rest ih =>
    obtain ⟨fuel, rfl⟩ := Nat.exists_eq_succ_of_ne_zero (show fuel ≠ 0 by omega)
    have room : rest.length < fuel := by simp at bound; omega
    simp only [decodeList.go, encodeGroup, List.cons_append, List.nil_append,
      List.drop_succ_cons, List.drop_zero, List.take_succ_cons, List.take_zero]
    rw [← encodeGroup.eq_3 a b c [], decode_three]
    change decodeList.go fuel (chunks rest) (acc ++ [a, b, c]) = _
    rw [ih _ _ room]
    simp [List.append_assoc]

private theorem decode_go_inv (fuel : Nat) (chars : List Char) (acc : Array UInt8)
    (bytes : List UInt8) (h : decodeList.go fuel chars acc = some bytes) :
    ∃ tail, bytes = acc.toList ++ tail ∧ chunks tail = chars := by
  induction fuel generalizing chars acc bytes with
  | zero => simp [decodeList.go] at h
  | succ fuel ih =>
    match chars with
    | [] =>
      simp [decodeList.go] at h
      exact ⟨[], by simpa using h.symm, rfl⟩
    | [_] | [_, _] | [_, _, _] => simp [decodeList.go, decodeGroup] at h
    | a :: b :: c :: d :: rest =>
      simp only [decodeList.go, List.drop_succ_cons, List.drop_zero,
        List.take_succ_cons, List.take_zero] at h
      cases group : decodeGroup rest.isEmpty [a, b, c, d] with
      | none => simp [group] at h
      | some g =>
        simp only [group] at h
        obtain ⟨tail, eq, back⟩ := ih rest (acc ++ g) bytes h
        obtain ⟨code, len⟩ := decodeGroup_inv group
        have shape : g.length = 3 ∨ tail = [] ∧ (g.length = 1 ∨ g.length = 2) := by
          rcases len with full | ⟨last, short⟩
          · exact .inl full
          · have empty : rest = [] := List.isEmpty_iff.mp last
            have : tail = [] := List.eq_nil_of_length_eq_zero (by
              have size := chunks_length tail
              rw [back, empty] at size
              simpa using size)
            exact .inr ⟨this, short⟩
        refine ⟨g ++ tail, ?_, ?_⟩
        · simpa [List.append_assoc] using eq
        · simp [chunks_append_group shape, code, back]

/-- The PSBT Base64 codec preserves every byte of the original transaction data. -/
theorem decode_encode (b : ByteArray) : decode (encode b) = some b := by
  cases b with
  | mk data =>
    have length : data.toList.length ≤ data.size := by simp
    unfold decode encode encodeList decodeList
    simp only [ByteArray.size, encode_go _ _ _ length, List.nil_append,
      String.toList_ofList, chunks_mod, beq_self_eq_true, guard, ite_true, bind, Option.bind]
    have room : data.toList.length < (chunks data.toList).length + 1 :=
      Nat.lt_succ_of_le (chunks_length _)
    rw [decode_go _ _ _ room]
    simp [pure]

/-- Any PSBT Base64 text accepted by the command is already the canonical spelling
of its decoded bytes, including the final group's unused bits. -/
theorem encode_of_decode (s : String) (b : ByteArray) (h : decode s = some b) :
    encode b = s := by
  unfold decode decodeList at h
  by_cases valid : s.toList.length % 4 = 0
  · cases decoded : decodeList.go (s.toList.length + 1) s.toList #[] with
    | none => simp [guard, valid, decoded, bind, Option.bind] at h
    | some bytes =>
      have output : (⟨bytes.toArray⟩ : ByteArray) = b := by
        simpa [guard, valid, decoded, bind, Option.bind, pure] using h
      subst b
      obtain ⟨tail, eq, back⟩ := decode_go_inv _ _ _ _ decoded
      have : bytes = tail := by simpa using eq
      subst tail
      unfold encode encodeList
      simp only [ByteArray.size, List.size_toArray,
        encode_go _ _ _ (Nat.le_refl _), List.nil_append, back, String.ofList_toList]
  · simp [guard, valid, bind, Option.bind, failure] at h

example : decode "Zg==" = some ⟨#[102]⟩ := by decide +kernel
example : decode "Zh==" = none := by decide +kernel
example : decode "Zg==Zg==" = none := by decide +kernel
example : decode "Zg= " = none := by decide +kernel

end Bitcoin.Base64
