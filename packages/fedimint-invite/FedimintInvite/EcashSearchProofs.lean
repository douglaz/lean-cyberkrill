/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.EcashProofs
import FedimintInvite.EcashSearch

/-! # Every text the ecash decoder accepts is found inside other text -/

namespace FedimintInvite.Ecash

open Bitcoin.CompactSize Base32

/-! ## Prefixed text: more characters after the end only add bytes -/

private theorem unsignedLE_prefix (m k v x : Nat) :
    unsignedLE m v <+: unsignedLE (m + k) (v + 256 ^ m * x) := by
  induction m generalizing v with
  | zero => simp [unsignedLE]
  | succ m ih =>
    have low : UInt8.ofNat (v + 256 ^ (m + 1) * x) = UInt8.ofNat v := by
      apply UInt8.toNat.inj
      rw [UInt8.toNat_ofNat', UInt8.toNat_ofNat', Nat.pow_succ, Nat.mul_right_comm,
        Nat.add_mul_mod_self_right]
    have high : (v + 256 ^ (m + 1) * x) / 256 = v / 256 + 256 ^ m * x := by
      rw [Nat.pow_succ, Nat.mul_right_comm, Nat.add_mul_div_right _ _ (by decide)]
    rw [Nat.add_right_comm, unsignedLE, unsignedLE, low, high]
    exact List.prefix_cons_inj _ |>.mpr (ih _)

private theorem ofDigits_append (first more : List Nat) :
    ofDigits (first ++ more) = ofDigits first + 32 ^ first.length * ofDigits more := by
  induction first with
  | nil => simp [ofDigits]
  | cons d ds ih =>
    rw [List.cons_append, ofDigits, ofDigits, ih, List.length_cons, Nat.pow_succ, Nat.mul_add,
      Nat.mul_comm (32 ^ _) 32, Nat.mul_assoc, Nat.add_assoc]

private theorem decodeGroup_prefix (first more : List Nat) :
    decodeGroup first <+: decodeGroup (first ++ more) := by
  have whole : 32 ^ first.length =
      256 ^ (5 * first.length / 8) * 2 ^ (5 * first.length % 8) := by
    rw [show 32 = 2 ^ 5 from rfl, show 256 = 2 ^ 8 from rfl, ← Nat.pow_mul, ← Nat.pow_mul,
      ← Nat.pow_add, Nat.div_add_mod]
  have size : 5 * (first ++ more).length / 8 =
      5 * first.length / 8 + (5 * (first ++ more).length / 8 - 5 * first.length / 8) := by
    rw [List.length_append]; omega
  unfold decodeGroup
  rw [size, ofDigits_append, whole, Nat.mul_assoc]
  exact unsignedLE_prefix _ _ _ _

private theorem decodeGroups_acc (fuel : Nat) (symbols : List Nat) (acc : Array UInt8) :
    acc.toList <+: decodeGroups fuel symbols acc := by
  induction fuel generalizing symbols acc with
  | zero => simp [decodeGroups]
  | succ fuel ih =>
    cases symbols with
    | nil => simp [decodeGroups]
    | cons s ss =>
      exact List.IsPrefix.trans (by simp) (ih _ _)

private theorem decodeGroups_prefix (fuel larger : Nat) (symbols more : List Nat) (acc : Array UInt8)
    (enough : (symbols ++ more).length ≤ larger) :
    decodeGroups fuel symbols acc <+: decodeGroups larger (symbols ++ more) acc := by
  induction fuel generalizing symbols acc larger with
  | zero => simpa [decodeGroups] using decodeGroups_acc _ _ _
  | succ fuel ih =>
    cases symbols with
    | nil => simpa [decodeGroups] using decodeGroups_acc _ _ _
    | cons s ss =>
      cases larger with
      | zero => simp at enough
      | succ larger =>
        rw [List.cons_append, decodeGroups, decodeGroups, ← List.cons_append]
        dsimp only
        by_cases long : 8 ≤ (s :: ss).length
        · rw [List.take_append_of_le_length long, List.drop_append_of_le_length long]
          refine ih _ _ _ ?_
          simp only [List.length_append, List.length_drop] at enough long ⊢
          omega
        · have short := Nat.le_of_not_le long
          rw [List.drop_eq_nil_of_le short, List.take_of_length_le short]
          refine List.IsPrefix.trans ?_ (decodeGroups_acc _ _ _)
          have fewer : ((s :: ss) ++ more).take 8 = (s :: ss) ++ more.take (8 - (s :: ss).length) := by
            rw [List.take_append, List.take_of_length_le short]
          rw [fewer]
          have group := decodeGroup_prefix (s :: ss) (more.take (8 - (s :: ss).length))
          rw [List.cons_append] at group ⊢
          cases fuel <;> simpa [decodeGroups] using group

private theorem mapM_some_append {α β : Type} (f : α → Option β) (first more : List α)
    {a b : List β} (one : first.mapM f = some a) (two : more.mapM f = some b) :
    (first ++ more).mapM f = some (a ++ b) := by
  rw [List.mapM_append, one, two]; rfl

private theorem mapM_isSome {α β : Type} (f : α → Option β) (xs : List α)
    (all : ∀ x ∈ xs, (f x).isSome) : ∃ ys, xs.mapM f = some ys := by
  induction xs with
  | nil => exact ⟨[], rfl⟩
  | cons x xs ih =>
    obtain ⟨y, hy⟩ := Option.isSome_iff_exists.mp (all x (by simp))
    obtain ⟨ys, hys⟩ := ih fun z hz => all z (by simp [hz])
    exact ⟨y :: ys, by rw [List.mapM_cons, hy, hys]; rfl⟩

private theorem isSome_of_mapM {α β : Type} (f : α → Option β) {xs : List α} {ys : List β}
    (ok : xs.mapM f = some ys) : ∀ x ∈ xs, (f x).isSome := by
  induction xs generalizing ys with
  | nil => simp
  | cons x xs ih =>
    rw [List.mapM_cons] at ok
    cases hx : f x with
    | none => rw [hx] at ok; simp at ok
    | some y =>
      cases hxs : xs.mapM f with
      | none => rw [hx, hxs] at ok; simp at ok
      | some zs =>
        intro z hz
        rcases List.mem_cons.mp hz with rfl | hz
        · simp [hx]
        · exact ih hxs z hz

private theorem base32Bytes_prefix {chars : List Char} {bytes : List UInt8}
    (ok : decodeChars chars = some bytes) (after : List Char) :
    bytes <+: base32Bytes (chars ++ after) := by
  unfold decodeChars at ok
  cases read : chars.mapM symbolValue? with
  | none => rw [read] at ok; simp at ok
  | some symbols =>
    rw [read] at ok
    obtain rfl : decodeGroups symbols.length symbols #[] = bytes := by simpa using ok
    obtain ⟨more, readMore⟩ := mapM_isSome symbolValue?
      (after.takeWhile fun c => (symbolValue? c).isSome) fun c hc => List.all_eq_true.mp List.all_takeWhile c hc
    have all : ∀ c ∈ chars, (symbolValue? c).isSome := isSome_of_mapM _ read
    rw [base32Bytes, List.takeWhile_append_of_pos all, decodeChars,
      mapM_some_append _ _ _ read readMore]
    exact decodeGroups_prefix _ _ _ _ _ (Nat.le_refl _)

/-! ## Base64 text, in the same way -/

private theorem searchBase64_first (a b c d : Char) (rest : List Char) :
    (searchBase64 (a :: b :: c :: d :: rest)).first =
      base64Group (a :: b :: c :: d :: rest) (searchBase64 rest).first := rfl

private def standard (c : Char) : Char := if c = '-' then '+' else if c = '_' then '/' else c

private theorem decodeGroup_standard (last : Bool) (a b c d : Char) (tail : List Char)
    (after : List UInt8) {bytes : List UInt8}
    (ok : Bitcoin.Base64.decodeGroup last [standard a, standard b, standard c, standard d] = some bytes) :
    bytes <+: base64Group (a :: b :: c :: d :: tail) after ∧
      (last = false → base64Group (a :: b :: c :: d :: tail) after = bytes ++ after) := by
  have value (c : Char) : Bitcoin.Base64.value (standard c) = base64Value c := rfl
  have pad {c : Char} (same : standard c = '=') : base64Value c = none := by
    rw [← value, same]; decide
  simp only [Bitcoin.Base64.decodeGroup, value] at ok
  simp only [base64Group, List.head?_cons, List.tail_cons, Option.bind_some]
  cases ha : base64Value a with
  | none => simp [ha] at ok
  | some x =>
    cases hb : base64Value b with
    | none => simp [ha, hb] at ok
    | some y =>
      simp only [ha, hb, Option.bind_eq_bind, Option.bind_some] at ok
      by_cases hc : standard c = '='
      · rw [ite_eq_left hc] at ok
        split at ok
        · rename_i closed
          obtain rfl := Option.some.inj ok
          refine ⟨by simp [pad hc], fun more => ?_⟩
          simp [more] at closed
        · simp at ok
      · rw [ite_eq_right hc] at ok
        cases hz : base64Value c with
        | none => simp [hz] at ok
        | some z =>
          simp only [hz, Option.bind_some] at ok
          by_cases hd : standard d = '='
          · rw [ite_eq_left hd] at ok
            split at ok
            · rename_i closed
              obtain rfl := Option.some.inj ok
              refine ⟨by simp [pad hd], fun more => ?_⟩
              simp [more] at closed
            · simp at ok
          · rw [ite_eq_right hd] at ok
            cases hw : base64Value d with
            | none => simp [hw] at ok
            | some w =>
              simp only [hw, Option.bind_some, pure, Option.some.injEq] at ok
              subst ok
              exact ⟨⟨after, rfl⟩, fun _ => rfl⟩

private theorem base64Bytes_prefix (fuel : Nat) (chars : List Char) (acc : Array UInt8)
    {bytes : List UInt8}
    (ok : Bitcoin.Base64.decodeList.go fuel (chars.map standard) acc = some bytes)
    (after : List Char) :
    ∃ new, bytes = acc.toList ++ new ∧ new <+: (searchBase64 (chars ++ after)).first := by
  induction fuel generalizing chars acc with
  | zero => simp [Bitcoin.Base64.decodeList.go] at ok
  | succ fuel ih =>
    match chars with
    | [] => exact ⟨[], by simpa [Bitcoin.Base64.decodeList.go] using ok.symm, by simp⟩
    | [_] | [_, _] | [_, _, _] => simp [Bitcoin.Base64.decodeList.go, Bitcoin.Base64.decodeGroup] at ok
    | a :: b :: c :: d :: rest =>
      simp only [List.map_cons, Bitcoin.Base64.decodeList.go, List.drop_succ_cons, List.drop_zero,
        List.take_succ_cons, List.take_zero] at ok
      split at ok
      · simp at ok
      · rename_i group read
        obtain ⟨new, rfl, inside⟩ := ih rest _ ok
        have both := decodeGroup_standard _ a b c d (rest ++ after)
          (searchBase64 (rest ++ after)).first read
        refine ⟨group ++ new, by simp, ?_⟩
        simp only [List.cons_append, searchBase64_first]
        cases rest with
        | nil =>
          cases fuel with
          | zero => simp [Bitcoin.Base64.decodeList.go] at ok
          | succ fuel =>
            have : new = [] := by
              simpa [Bitcoin.Base64.decodeList.go] using Option.some.inj ok
            simpa [this] using both.1
        | cons r rs =>
          rw [both.2 (by simp)]
          exact (List.prefix_append_right_inj _).mpr inside

private theorem searchBase64_length (chars : List Char) :
    (searchBase64 chars).first.length ≤ chars.length ∧
    (searchBase64 chars).second.length ≤ chars.length - 1 ∧
    (searchBase64 chars).third.length ≤ chars.length - 2 ∧
    (searchBase64 chars).fourth.length ≤ chars.length - 3 := by
  induction chars with
  | nil => simp [searchBase64]
  | cons c rest ih =>
    obtain ⟨one, two, three, four⟩ := ih
    refine ⟨?_, by simpa [searchBase64] using one, by simp [searchBase64]; omega,
      by simp [searchBase64]; omega⟩
    simp only [searchBase64, base64Group]
    split
    · rename_i a b tail shape
      obtain ⟨rfl, rfl⟩ := List.cons.inj shape
      simp only [List.length_cons] at four ⊢
      split
      · split
        · simp
        · split
          · simp
          · rename_i w found
            have : 2 ≤ tail.length := by
              match tail with
              | [] | [_] => simp at found
              | _ :: _ :: _ => simp
            simp only [List.length_cons]
            omega
      · simp
    · simp

/-! ## The payload -/

private theorem readHeader_part {part : RawPart} (bounded : part.Bounded) (rest : List UInt8) :
    readHeader (writeRawPart part ++ rest) =
      some (part.variant, part.data.length, part.data ++ rest) := by
  unfold readHeader writeRawPart
  rw [List.append_assoc, List.append_assoc, readMinimal_ok_iff.mpr ⟨rfl, bounded.1⟩]
  simp only
  rw [readMinimal_ok_iff.mpr ⟨rfl, bounded.2⟩]

/-- What makes a part count: a v1 note, or the size and first byte of a v2 note. -/
private def Noted (part : RawPart) : Prop :=
  (part.variant = 0 ∧ holdsNotesV1 part.data = true) ∨
    (part.variant = 1 ∧ part.data.length = 81 ∧ (part.data.headD 0).toNat < 64)

private theorem prefixedReachesKey_parts (parts : List RawPart) (after : List UInt8)
    (bounded : ∀ part ∈ parts, part.Bounded) (noted : ∃ part ∈ parts, Noted part) :
    prefixedReachesKey parts.length (parts.flatMap writeRawPart ++ after) = true := by
  induction parts with
  | nil => simp at noted
  | cons part parts ih =>
    rw [List.length_cons, List.flatMap_cons, List.append_assoc, prefixedReachesKey,
      readHeader_part (bounded part (by simp))]
    simp only [List.take_left', List.drop_left', Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq]
    obtain ⟨found, mem, note⟩ := noted
    rcases List.mem_cons.mp mem with rfl | mem
    · refine .inl ?_
      rcases note with ⟨zero, notes⟩ | ⟨one, size, small⟩
      · exact .inl ⟨zero, by simp [reachesKeyV1, notes]⟩
      · refine .inr ⟨⟨⟨one, size⟩, ?_⟩, ?_⟩
        · match shape : found.data with
          | [] | [_] => simp [shape] at size
          | _ :: _ :: _ => simp
        · match shape : found.data with
          | [] => simp [shape] at size
          | _ :: _ => simpa [shape] using small
    · exact .inr (ih (fun p hp => bounded p (by simp [hp])) ⟨found, mem, note⟩)

private theorem wholeV1_parts (parts : List RawPart) (seen : Bool) (after : List UInt8)
    (bounded : ∀ part ∈ parts, part.Bounded) (small : ∀ part ∈ parts, part.data.length ≤ maxTextBytes)
    (noted : seen = true ∨ ∃ part ∈ parts, part.variant = 0 ∧ holdsNotesV1 part.data = true) :
    wholeV1 parts.length seen (parts.flatMap writeRawPart ++ after) = true := by
  induction parts generalizing seen with
  | nil => simpa [wholeV1] using noted
  | cons part parts ih =>
    rw [List.length_cons, List.flatMap_cons, List.append_assoc, wholeV1,
      readHeader_part (bounded part (by simp))]
    simp only [ite_eq_right (Nat.not_lt.mpr (small part (by simp))), List.take_left',
      List.drop_left', decide_true, Bool.true_and]
    refine ih _ (fun p hp => bounded p (by simp [hp])) (fun p hp => small p (by simp [hp])) ?_
    rcases noted with rfl | ⟨found, mem, zero, notes⟩
    · exact .inl rfl
    · rcases List.mem_cons.mp mem with rfl | mem
      · exact .inl (by simp [zero, notes])
      · exact .inr ⟨found, mem, zero, notes⟩

private theorem mem_dataOf {variant : Nat} {parts : List RawPart} {data : List UInt8}
    (mem : data ∈ dataOf variant parts) : ∃ part ∈ parts, part.variant = variant ∧ part.data = data := by
  simpa [dataOf, and_assoc] using mem

private theorem decodeV1_noted {parts : List RawPart} {decoded : Decoded}
    (ok : decodeV1 parts = .ok decoded) :
    ∃ part ∈ parts, part.variant = 0 ∧ holdsNotesV1 part.data = true := by
  simp only [decodeV1, bind_ok_iff, Prod.exists] at ok
  obtain ⟨notes, read, _, -, _, -, _, -, tiers, chosen, _, _, -, total, sum, -⟩ := ok
  cases notes with
  | nil => simp [first] at chosen
  | cons t ts =>
    obtain rfl := Except.ok.inj chosen
    obtain ⟨data, head, parsed⟩ :=
      (mapM_ok_of (P := fun data tiers => parseTiers data = .ok tiers) (fun _ _ ok => ok) read).2 _ _ rfl
    obtain ⟨part, mem, zero, rfl⟩ := mem_dataOf (List.mem_of_mem_head? head)
    refine ⟨part, mem, zero, ?_⟩
    have some := (tally_ok sum).2.2
    simp only [holdsNotesV1, parsed, Except.toOption, Option.any_some, List.any_eq_true,
      decide_eq_true_eq]
    refine Classical.byContradiction fun none => some ?_
    simp only [not_exists, not_and, Classical.not_not] at none
    exact List.sum_eq_zero_iff_forall_eq_nat.mpr fun n hn => by
      obtain ⟨tier, htier, rfl⟩ := List.mem_map.mp hn
      exact none tier htier

private theorem decodeV2_noted {parts : List RawPart} {decoded : Decoded}
    (ok : decodeV2 parts = .ok decoded) : ∃ part ∈ parts, Noted part := by
  have some := (decodeV2_total ok).2.2
  simp only [decodeV2, bind_ok_iff] at ok
  obtain ⟨_, -, _, read, -⟩ := ok
  cases notes : dataOf 1 parts with
  | nil => simp [notes] at some
  | cons note rest =>
    obtain ⟨part, mem, one, rfl⟩ := mem_dataOf (parts := parts) (variant := 1) (data := note) (by simp [notes])
    obtain ⟨exponent, size, rfl, small⟩ := (mapM_ok_of
      (P := fun data e => data.length = 81 ∧ e = (data.headD 0).toNat ∧ e < 64)
      (fun _ _ ok => readNoteV2_ok ok) read).1 part.data (by simp [notes])
    exact ⟨part, mem, .inr ⟨one, size, small⟩⟩

private theorem prefixedBegins_decode {bytes more : List UInt8} {decoded : Decoded}
    (ok : decodeBytes bytes = .ok decoded) (start : bytes <+: more) : prefixedBegins more = true := by
  obtain ⟨parts, read, either⟩ := decodeBytes_ok_iff.mp ok
  obtain ⟨rfl, count, bounded⟩ := parseParts_ok_iff.mp read
  obtain ⟨after, rfl⟩ := start
  rw [prefixedBegins, writeParts, List.append_assoc, readMinimal_ok_iff.mpr ⟨rfl, count⟩]
  refine prefixedReachesKey_parts parts after bounded ?_
  rcases either with v1 | v2
  · obtain ⟨part, mem, noted⟩ := decodeV1_noted v1
    exact ⟨part, mem, .inl noted⟩
  · exact decodeV2_noted v2

private theorem length_le_flatMap {parts : List RawPart} {part : RawPart} (mem : part ∈ parts) :
    part.data.length ≤ (parts.flatMap writeRawPart).length := by
  induction parts with
  | nil => simp at mem
  | cons p ps ih =>
    simp only [List.flatMap_cons, List.length_append]
    rcases List.mem_cons.mp mem with rfl | mem
    · simp only [writeRawPart, List.length_append]; omega
    · have := ih mem; omega

private theorem base64Begins_decode {bytes more : List UInt8} {parts : List RawPart}
    {decoded : Decoded} (read : parseParts bytes = .ok parts) (ok : decodeV1 parts = .ok decoded)
    (start : bytes <+: more) (small : bytes.length ≤ maxTextBytes) : base64Begins more = true := by
  obtain ⟨rfl, count, bounded⟩ := parseParts_ok_iff.mp read
  obtain ⟨after, rfl⟩ := start
  rw [base64Begins, writeParts, List.append_assoc, readMinimal_ok_iff.mpr ⟨rfl, count⟩]
  refine Bool.or_eq_true _ _ |>.mpr (.inr (wholeV1_parts parts _ after bounded ?_ (.inr (decodeV1_noted ok))))
  intro part mem
  have := length_le_flatMap mem
  rw [writeParts, List.length_append] at small
  omega

/-! ## The text -/

private theorem searchPrefixed_append (before chars : List Char)
    (found : searchPrefixed chars = true) : searchPrefixed (before ++ chars) = true := by
  induction before with
  | nil => exact found
  | cons c before ih => rw [List.cons_append, searchPrefixed, ih, Bool.or_true]

private theorem searchBase64_append (before chars : List Char)
    (found : base64Begins (searchBase64 chars).first = true) :
    (searchBase64 (before ++ chars)).found = true := by
  induction before with
  | nil =>
    cases chars with
    | nil => simp [searchBase64, base64Begins, readMinimal, readBigSize] at found
    | cons c rest =>
      simp only [searchBase64] at found
      simp only [List.nil_append, searchBase64, found, Bool.or_true]
  | cons c before ih => simp only [List.cons_append, searchBase64, ih, Bool.true_or]

private theorem stripPrefix_append {chars text : List Char} (marked : stripPrefix? chars = some text)
    (after : List Char) : stripPrefix? (chars ++ after) = some (text ++ after) := by
  unfold stripPrefix? at marked ⊢
  split at marked
  · rename_i same
    have long : 8 ≤ chars.length := by
      have := congrArg List.length same
      rw [List.length_map, List.length_take, show prefixChars.length = 8 from rfl] at this
      omega
    rw [List.take_append_of_le_length long, ite_eq_left same, List.drop_append_of_le_length long]
    simpa using marked
  · simp at marked

private theorem length_filter_le (text : String) (p : Char → Bool) :
    (text.toList.filter p).length ≤ text.utf8ByteSize := by
  refine Nat.le_trans (List.length_filter_le _ _) ?_
  induction text using String.push_induction with
  | empty => simp
  | push text c ih =>
    have := c.utf8Size_pos
    simp only [String.toList_push, List.length_append, List.length_singleton, String.utf8ByteSize_push]
    omega

/-- Every text that the decoder accepts is found, whatever stands before and after it. -/
theorem holdsEcash_of_decode {text : String} {decoded : Decoded} (ok : decode text = .ok decoded)
    (before after : String) : holdsEcash (before ++ text ++ after) = true := by
  unfold decode at ok
  split at ok
  · simp at ok
  · rename_i fits
    simp only [holdsEcash, String.toList_append, List.filter_append, List.append_assoc,
      Bool.or_eq_true]
    have length := length_filter_le text (!whiteSpace ·)
    generalize text.toList.filter (!whiteSpace ·) = chars at ok length
    generalize after.toList.filter (!whiteSpace ·) = after
    dsimp only at ok
    split at ok
    · rename_i bytes read
      refine .inl (searchPrefixed_append _ _ ?_)
      unfold Base32.decodePrefixed at read
      cases marked : stripPrefix? chars with
      | none => simp [marked] at read
      | some symbols =>
        rw [marked, Option.bind_some] at read
        have here := prefixedBegins_decode ok (base32Bytes_prefix read after)
        have mark := stripPrefix_append marked after
        cases both : chars ++ after with
        | nil => rw [both] at mark; simp [stripPrefix?, prefixChars] at mark
        | cons c rest =>
          rw [both] at mark
          simp only [searchPrefixed, mark, here, Bool.true_or]
    · split at ok
      · rename_i bytes read
        obtain ⟨parts, parsed, ok⟩ := bind_ok_iff.mp ok
        refine .inr (searchBase64_append _ _ ?_)
        have start : ∀ after, bytes <+: (searchBase64 (chars ++ after)).first := by
          intro after
          simp only [decodeBase64] at read
          split at read
          · simp at read
          · simp only [Bitcoin.Base64.decode, String.toList_ofList, Option.map_eq_some_iff] at read
            obtain ⟨whole, read, rfl⟩ := read
            simp only [Option.bind_eq_bind, Option.bind_eq_some_iff] at read
            obtain ⟨-, -, list, read, same⟩ := read
            obtain ⟨new, rfl, inside⟩ := base64Bytes_prefix _ chars _ read after
            obtain rfl := Option.some.inj same
            simpa using inside
        refine base64Begins_decode parsed ok (start after) ?_
        have := (start []).length_le
        rw [List.append_nil] at this
        have := (searchBase64_length chars).1
        omega
      · simp at ok

end FedimintInvite.Ecash
