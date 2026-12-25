/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Ecash
import FedimintInvite.PartsProofs

namespace FedimintInvite.Ecash

/-! ## The payload's notes, as a writer lays them out -/

/-- v1 notes of one denomination. -/
structure Held where
  amount : Nat
  notes : List (List UInt8)

def writeHeld (held : Held) : List UInt8 :=
  writeBigSize held.amount ++ writeBigSize held.notes.length ++ held.notes.flatten

/-- What the notes part of a v1 payload holds. -/
def writeNotes (held : List Held) : List UInt8 :=
  writeBigSize held.length ++ held.flatMap writeHeld

/-- What each v1 note is worth, one entry for each note. -/
def amountsV1 (held : List Held) : List Nat :=
  held.flatMap fun h => h.notes.map fun _ => h.amount

/-- What each v2 note is worth: two to the power of its first byte. -/
def amountsV2 (parts : List RawPart) : List Nat :=
  (dataOf 1 parts).map fun note => 2 ^ (note.headD 0).toNat

def noteCount (decoded : Decoded) : Nat := (decoded.tiers.map (·.count)).sum

private theorem skipNotes_ok {n : Nat} {bytes rest : List UInt8}
    (read : skipNotes n bytes = .ok rest) :
    ∃ notes : List (List UInt8), bytes = notes.flatten ++ rest ∧ notes.length = n ∧
      ∀ note ∈ notes, note.length = 80 := by
  induction n generalizing bytes with
  | zero =>
    simp only [skipNotes, Except.ok.injEq] at read
    exact ⟨[], by simp [read], rfl, by simp⟩
  | succ n ih =>
    simp only [skipNotes] at read
    split at read
    · simp at read
    · rename_i note tail taken
      obtain ⟨rfl, size⟩ := takeBytes_ok_iff.mp taken
      split at read
      · obtain ⟨notes, rfl, count, sizes⟩ := ih read
        exact ⟨note :: notes, by simp, by simp [count], by simpa using ⟨size, sizes⟩⟩
      · simp at read

private theorem readTier_ok {last : Option Nat} {bytes rest : List UInt8} {tier : Tier}
    (read : readTier last bytes = .ok (tier, rest)) :
    ∃ held, bytes = writeHeld held ++ rest ∧ tier = ⟨held.amount, held.notes.length⟩ ∧
      ∀ note ∈ held.notes, note.length = 80 := by
  simp only [readTier, bind_ok_iff, Prod.exists, readMinimal_ok_iff] at read
  obtain ⟨amount, _, ⟨rfl, -⟩, read⟩ := read
  split at read
  · simp at read
  · simp only [bind_ok_iff, Prod.exists, readMinimal_ok_iff, pure, Except.pure, Except.ok.injEq,
      Prod.mk.injEq] at read
    obtain ⟨count, _, ⟨rfl, -⟩, _, skipped, rfl, rfl⟩ := read
    obtain ⟨notes, rfl, rfl, sizes⟩ := skipNotes_ok skipped
    exact ⟨⟨amount, notes⟩, by simp [writeHeld, List.append_assoc], rfl, sizes⟩

private theorem readTiers_ok {n : Nat} {last : Option Nat} {bytes : List UInt8} {acc : Array Tier}
    {tiers : List Tier} (read : readTiers n last bytes acc = .ok tiers) :
    ∃ held : List Held, bytes = held.flatMap writeHeld ∧ held.length = n ∧
      tiers = acc.toList ++ held.map (fun h => ⟨h.amount, h.notes.length⟩) ∧
      ∀ h ∈ held, ∀ note ∈ h.notes, note.length = 80 := by
  induction n generalizing last bytes acc with
  | zero =>
    simp only [readTiers] at read
    split at read
    · simp only [Except.ok.injEq] at read
      exact ⟨[], by simpa using by assumption, rfl, by simp [read], by simp⟩
    · simp at read
  | succ n ih =>
    simp only [readTiers] at read
    split at read
    · simp at read
    · rename_i tier rest first
      obtain ⟨h, rfl, rfl, sizes⟩ := readTier_ok first
      obtain ⟨held, rfl, rfl, rfl, all⟩ := ih read
      exact ⟨h :: held, by simp, by simp, by simp, by simpa using ⟨sizes, all⟩⟩

private theorem parseTiers_ok {bytes : List UInt8} {tiers : List Tier}
    (read : parseTiers bytes = .ok tiers) :
    ∃ held : List Held, bytes = writeNotes held ∧ tiers = held.map (fun h => ⟨h.amount, h.notes.length⟩) ∧
      ∀ h ∈ held, ∀ note ∈ h.notes, note.length = 80 := by
  simp only [parseTiers, bind_ok_iff, Prod.exists, readMinimal_ok_iff] at read
  obtain ⟨_, _, ⟨rfl, -⟩, read⟩ := read
  obtain ⟨held, rfl, rfl, rfl, sizes⟩ := readTiers_ok read
  exact ⟨held, rfl, by simp, sizes⟩

/-! ## Sums -/

private theorem tally_ok {tiers : List Tier} {total : Nat} (ok : tally tiers = .ok total) :
    total = (tiers.map fun t => t.amount * t.count).sum ∧ total < 2 ^ 64 ∧
      (tiers.map (·.count)).sum ≠ 0 := by
  simp only [tally] at ok
  split at ok
  · simp at ok
  · split at ok
    · simp only [Except.ok.injEq] at ok
      exact ⟨ok.symm, ok ▸ by assumption, by assumption⟩
    · simp at ok

private theorem sum_filter_count (tiers : List Tier) :
    ((tiers.filter (·.count ≠ 0)).map (·.count)).sum = (tiers.map (·.count)).sum := by
  induction tiers with
  | nil => rfl
  | cons t ts ih =>
    by_cases empty : t.count = 0
    · rw [List.filter_cons_of_neg (by simp [empty]), ih]; simp [empty]
    · rw [List.filter_cons_of_pos (by simp [empty])]; simp only [List.map_cons, List.sum_cons, ih]

private theorem sum_const (amount : Nat) (notes : List (List UInt8)) :
    (notes.map fun _ => amount).sum = amount * notes.length := by
  induction notes with
  | nil => simp
  | cons _ _ ih => simp only [List.map_cons, List.sum_cons, ih, List.length_cons, Nat.mul_succ]; omega

private theorem sums_v1 (held : List Held) :
    ((held.map fun h => (⟨h.amount, h.notes.length⟩ : Tier)).map fun t => t.amount * t.count).sum =
      (amountsV1 held).sum ∧
    ((held.map fun h => (⟨h.amount, h.notes.length⟩ : Tier)).map (·.count)).sum =
      (amountsV1 held).length := by
  induction held with
  | nil => exact ⟨rfl, rfl⟩
  | cons h hs ih =>
    simp only [amountsV1, List.map_cons, List.sum_cons, List.flatMap_cons, List.sum_append,
      List.length_append, List.length_map, sum_const] at ih ⊢
    omega

private theorem sum_single (range : List Nat) (f : Nat → Nat) (x : Nat) (once : range.count x = 1) :
    (range.map fun e => if x = e then f e else 0).sum = f x := by
  induction range with
  | nil => simp at once
  | cons e es ih =>
    simp only [List.map_cons, List.sum_cons]
    by_cases same : x = e
    · subst same
      have gone : es.count x = 0 := by simpa using once
      have zero : (es.map fun e => if x = e then f e else 0).sum = 0 := by
        have absent := List.count_eq_zero.mp gone
        clear once ih gone
        induction es with
        | nil => rfl
        | cons e es ih =>
          simp only [List.mem_cons, not_or] at absent
          simp only [List.map_cons, List.sum_cons, ih absent.2, ite_eq_right absent.1]
      simp [zero]
    · rw [ite_eq_right same, ih (by simpa [List.count_cons, Ne.symm same] using once)]
      omega

private theorem sum_add (range : List Nat) (f g : Nat → Nat) :
    (range.map fun e => f e + g e).sum = (range.map f).sum + (range.map g).sum := by
  induction range with
  | nil => rfl
  | cons e es ih => simp only [List.map_cons, List.sum_cons, ih]; omega

private theorem sums_v2 (weight : Nat → Nat) (exponents : List Nat)
    (small : ∀ e ∈ exponents, e < 64) :
    ((List.range 64).map fun e => weight e * exponents.count e).sum =
      (exponents.map weight).sum := by
  induction exponents with
  | nil =>
    simp only [List.count_nil, Nat.mul_zero, List.map_nil, List.sum_nil]
    decide
  | cons x xs ih =>
    have step : (fun e => weight e * (x :: xs).count e) =
        fun e => weight e * xs.count e + if x = e then weight e else 0 := by
      funext e
      rw [List.count_cons]
      by_cases same : x = e <;> simp [same, Nat.mul_add]
    rw [step, sum_add, ih fun e he => small e (by simp [he]), sum_single _ _ _ ?_]
    · simp only [List.map_cons, List.sum_cons]; omega
    · rw [List.count_range, ite_eq_left (small x (by simp))]

private theorem tiersOf_sums (exponents : List Nat) (small : ∀ e ∈ exponents, e < 64) :
    ((tiersOf exponents).map fun t => t.amount * t.count).sum =
      (exponents.map fun e => 2 ^ e).sum ∧
    ((tiersOf exponents).map (·.count)).sum = exponents.length := by
  have count := sums_v2 (fun _ => 1) _ small
  have ones : ∀ xs : List Nat, (xs.map fun _ => 1).sum = xs.length := by
    intro xs
    induction xs with
    | nil => rfl
    | cons _ _ ih => simp only [List.map_cons, List.sum_cons, ih, List.length_cons]; omega
  simp only [Nat.one_mul, ones] at count
  simp only [tiersOf, List.map_map, Function.comp_def]
  exact ⟨sums_v2 (fun e => 2 ^ e) _ small, count⟩

/-! ## What decoding establishes -/

private theorem mapM_ok_of {α β ε : Type} {f : α → Except ε β} {P : α → β → Prop}
    (each : ∀ x y, f x = .ok y → P x y) {xs : List α} {ys : List β} (ok : xs.mapM f = .ok ys) :
    (∀ x ∈ xs, ∃ y, P x y) ∧ ∀ y ys', ys = y :: ys' → ∃ x, xs.head? = some x ∧ P x y := by
  induction xs generalizing ys with
  | nil =>
    simp only [List.mapM_nil, pure, Except.pure, Except.ok.injEq] at ok
    subst ok
    simp
  | cons x xs ih =>
    simp only [List.mapM_cons, bind_ok_iff, pure, Except.pure, Except.ok.injEq] at ok
    obtain ⟨y, first, zs, rest, rfl⟩ := ok
    refine ⟨?_, ?_⟩
    · intro z hz
      rcases List.mem_cons.mp hz with rfl | hz
      · exact ⟨y, each _ _ first⟩
      · exact (ih rest).1 z hz
    · intro w ws eq
      obtain ⟨rfl, -⟩ := List.cons.inj eq
      exact ⟨x, rfl, each _ _ first⟩

private theorem readExactly_ok {n : Nat} {data out : List UInt8}
    (ok : readExactly n data = .ok out) : data.length = n ∧ out = data := by
  unfold readExactly at ok
  split at ok
  · exact ⟨by assumption, (Except.ok.inj ok).symm⟩
  · simp at ok

private theorem readNoteV2_ok {data : List UInt8} {exponent : Nat}
    (ok : readNoteV2 data = .ok exponent) :
    data.length = 81 ∧ exponent = (data.headD 0).toNat ∧ exponent < 64 := by
  simp only [readNoteV2, bind_ok_iff] at ok
  obtain ⟨_, whole, ok⟩ := ok
  obtain ⟨size, rfl⟩ := readExactly_ok whole
  split at ok
  · simp at ok
  · split at ok
    · have := Except.ok.inj ok
      exact ⟨size, this.symm, by omega⟩
    · simp at ok

private theorem readNotesV2_ok {datas : List (List UInt8)} {exponents : List Nat}
    (ok : datas.mapM readNoteV2 = .ok exponents) :
    exponents = datas.map (fun note => (note.headD 0).toNat) ∧ ∀ e ∈ exponents, e < 64 := by
  induction datas generalizing exponents with
  | nil =>
    simp only [List.mapM_nil, pure, Except.pure, Except.ok.injEq] at ok
    subst ok
    simp
  | cons data datas ih =>
    simp only [List.mapM_cons, bind_ok_iff, pure, Except.pure, Except.ok.injEq] at ok
    obtain ⟨e, first, es, rest, rfl⟩ := ok
    obtain ⟨-, rfl, small⟩ := readNoteV2_ok first
    obtain ⟨rfl, all⟩ := ih rest
    exact ⟨rfl, List.forall_mem_cons.mpr ⟨small, all⟩⟩

/-- The v1 total is the sum over the notes in the payload's first notes part, each counted once at
its own denomination, and it fits in 64 bits. -/
theorem decodeV1_total {parts : List RawPart} {decoded : Decoded}
    (ok : decodeV1 parts = .ok decoded) :
    ∃ held, (dataOf 0 parts).head? = some (writeNotes held) ∧
      (∀ h ∈ held, ∀ note ∈ h.notes, note.length = 80) ∧
      decoded.total = (amountsV1 held).sum ∧ decoded.total < 2 ^ 64 ∧
      noteCount decoded = (amountsV1 held).length ∧ noteCount decoded ≠ 0 := by
  simp only [decodeV1, bind_ok_iff, Prod.exists, pure, Except.pure, Except.ok.injEq] at ok
  obtain ⟨notes, read, _, -, _, -, _, -, tiers, chosen, _, _, -, total, sum, rfl⟩ := ok
  cases notes with
  | nil => simp [first] at chosen
  | cons t ts =>
    obtain rfl := Except.ok.inj chosen
    obtain ⟨data, head, held, rfl, rfl, sizes⟩ :=
      (mapM_ok_of (P := fun data tiers => ∃ held, data = writeNotes held ∧
        tiers = held.map (fun h => (⟨h.amount, h.notes.length⟩ : Tier)) ∧
        ∀ h ∈ held, ∀ note ∈ h.notes, note.length = 80) (fun _ _ => parseTiers_ok) read).2 _ _ rfl
    obtain ⟨rfl, fits, some⟩ := tally_ok sum
    rw [(sums_v1 held).2] at some
    simp only [noteCount, sum_filter_count, (sums_v1 held).2]
    exact ⟨held, head, sizes, (sums_v1 held).1, fits, rfl, some⟩

attribute [local irreducible] tiersOf in
/-- The v2 total is the sum over the payload's notes, each worth two to the power of its first byte,
and it fits in 64 bits. -/
theorem decodeV2_total {parts : List RawPart} {decoded : Decoded}
    (ok : decodeV2 parts = .ok decoded) :
    decoded.total = (amountsV2 parts).sum ∧ decoded.total < 2 ^ 64 ∧
      noteCount decoded = (dataOf 1 parts).length ∧ noteCount decoded ≠ 0 := by
  simp only [decodeV2, bind_ok_iff] at ok
  obtain ⟨_, -, exponents, read, _, -, _, -, _, -, total, sum, _, -, ok⟩ := ok
  split at ok
  · obtain rfl := Except.ok.inj ok
    obtain ⟨rfl, small⟩ := readNotesV2_ok read
    obtain ⟨sumEq, fits, some⟩ := tally_ok sum
    rw [(tiersOf_sums _ small).1] at sumEq
    rw [(tiersOf_sums _ small).2, List.length_map] at some
    simp only [noteCount, sum_filter_count, (tiersOf_sums _ small).2, List.length_map]
    exact ⟨by rw [sumEq, amountsV2, List.map_map]; rfl, fits, trivial, some⟩
  · simp at ok

/-- No payload is both: v2 needs a part 1 of 81 bytes, and v1 refuses any that is not four. -/
theorem formats_disjoint {parts : List RawPart} {a b : Decoded}
    (v1 : decodeV1 parts = .ok a) (v2 : decodeV2 parts = .ok b) : False := by
  have some := (decodeV2_total v2).2.2
  simp only [decodeV1, bind_ok_iff] at v1
  obtain ⟨_, -, _, short, -⟩ := v1
  simp only [decodeV2, bind_ok_iff] at v2
  obtain ⟨_, -, _, long, -⟩ := v2
  have four := (mapM_ok_of (P := fun data _ => data.length = 4)
    (fun _ _ ok => (readExactly_ok ok).1) short).1
  have whole := (mapM_ok_of (P := fun data _ => data.length = 81)
    (fun _ _ ok => (readNoteV2_ok ok).1) long).1
  cases notes : dataOf 1 parts with
  | nil => simp [notes] at some
  | cons note rest =>
    obtain ⟨_, h4⟩ := four note (by simp [notes])
    obtain ⟨_, h81⟩ := whole note (by simp [notes])
    omega

/-- Choosing the format loses nothing: the command accepts what either reader accepts, and reports
what that reader does. -/
theorem decodeBytes_ok_iff {bytes : List UInt8} {decoded : Decoded} :
    decodeBytes bytes = .ok decoded ↔ ∃ parts, parseParts bytes = .ok parts ∧
      (decodeV1 parts = .ok decoded ∨ decodeV2 parts = .ok decoded) := by
  simp only [decodeBytes, bind_ok_iff]
  refine exists_congr fun parts => and_congr_right fun _ => ?_
  split
  · rename_i long
    refine ⟨.inr, fun h => h.resolve_left fun v1 => ?_⟩
    simp only [decodeV1, bind_ok_iff] at v1
    obtain ⟨_, -, _, short, -⟩ := v1
    obtain ⟨note, mem, size⟩ := List.any_eq_true.mp long
    obtain ⟨_, four⟩ := (mapM_ok_of (P := fun data _ => data.length = 4)
      (fun _ _ ok => (readExactly_ok ok).1) short).1 note mem
    simp only [decide_eq_true_eq] at size
    omega
  · rename_i short
    refine ⟨.inl, fun h => h.resolve_right fun v2 => ?_⟩
    have some := (decodeV2_total v2).2.2
    simp only [decodeV2, bind_ok_iff] at v2
    obtain ⟨_, -, _, long, -⟩ := v2
    cases notes : dataOf 1 parts with
    | nil => simp [notes] at some
    | cons note rest =>
      obtain ⟨_, whole⟩ := (mapM_ok_of (P := fun data _ => data.length = 81)
        (fun _ _ ok => (readNoteV2_ok ok).1) long).1 note (by simp [notes])
      exact short (List.any_eq_true.mpr ⟨note, by simp [notes], by simp [whole]⟩)

end FedimintInvite.Ecash
