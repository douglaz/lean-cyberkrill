/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Descriptor

namespace Cyberkrill.Descriptor

/-- Text that opens and closes no selector. -/
def Plain (text : List Char) : Prop := ∀ c ∈ text, c ≠ '<' ∧ c ≠ '>'

/-- The text that parts stand for, each selector as BIP 389 writes it. -/
def Parts.written (parts : Parts) : List Char :=
  parts.head ++ parts.selectors.flatMap fun (elements, text) =>
    '<' :: [';'].intercalate elements ++ '>' :: text

/-- `parts` is the reading of a descriptor, checksum aside, that has selectors and in which every
selector holds `count` path numbers, two or more. -/
structure Reads (descriptor : String) (parts : Parts) (count : Nat) : Prop where
  text : parts.written = body descriptor
  multipath : parts.selectors ≠ []
  many : 2 ≤ count
  plain : Plain parts.head ∧ ∀ selector ∈ parts.selectors, Plain selector.2
  numbers : ∀ selector ∈ parts.selectors,
    selector.1.length = count ∧ ∀ element ∈ selector.1, pathNumber element = true

private def Bare (element : List Char) : Prop := ∀ c ∈ element, c ≠ '<' ∧ c ≠ '>' ∧ c ≠ ';'

private def Parts.Clean (parts : Parts) : Prop :=
  Plain parts.head ∧ ∀ selector ∈ parts.selectors,
    Plain selector.2 ∧ selector.1 ≠ [] ∧ ∀ element ∈ selector.1, Bare element

private def Reader.written : Reader → List Char
  | .text parts => parts.written
  | .selector element later after => [';'].intercalate (element :: later) ++ '>' :: after.written

private def Reader.Clean : Reader → Prop
  | .text parts => parts.Clean
  | .selector element later after => (∀ e ∈ element :: later, Bare e) ∧ after.Clean

private theorem intercalate_cons (c : Char) (element : List Char) (later : List (List Char)) :
    [';'].intercalate ((c :: element) :: later) = c :: [';'].intercalate (element :: later) := by
  cases later <;> simp [List.intercalate, List.intersperse]

private theorem intercalate_next (element : List Char) (later : List (List Char)) :
    [';'].intercalate ([] :: element :: later) = ';' :: [';'].intercalate (element :: later) := by
  cases later <;> simp [List.intercalate, List.intersperse]

private theorem step_sound {c : Char} {r r' : Reader} (ok : step c (some r) = some r')
    (clean : r.Clean) : r'.written = c :: r.written ∧ r'.Clean := by
  cases r with
  | text parts =>
    simp only [step] at ok
    split at ok
    · subst c
      cases ok
      refine ⟨by simp [Reader.written, List.intercalate], ?_, clean⟩
      simp [Bare]
    · split at ok
      · cases ok
      · cases ok
        refine ⟨by simp [Reader.written, Parts.written], ?_, clean.2⟩
        intro d member
        rcases List.mem_cons.mp member with rfl | member
        · exact ⟨by assumption, by assumption⟩
        · exact clean.1 d member
  | selector element later after =>
    simp only [step] at ok
    split at ok
    · subst c
      cases ok
      refine ⟨by simp [Reader.written, Parts.written], by simp [Plain], ?_⟩
      intro selector member
      rcases List.mem_cons.mp member with rfl | member
      · exact ⟨clean.2.1, by simp, clean.1⟩
      · exact clean.2.2 selector member
    · split at ok
      · cases ok
      · split at ok
        · subst c
          cases ok
          refine ⟨by simp only [Reader.written, intercalate_next, List.cons_append], ?_, clean.2⟩
          intro e member
          rcases List.mem_cons.mp member with rfl | member
          · simp [Bare]
          · exact clean.1 e member
        · cases ok
          refine ⟨by simp only [Reader.written, intercalate_cons, List.cons_append], ?_, clean.2⟩
          intro e member
          rcases List.mem_cons.mp member with rfl | member
          · intro d inside
            rcases List.mem_cons.mp inside with rfl | inside
            · exact ⟨by assumption, by assumption, by assumption⟩
            · exact clean.1 element (by simp) d inside
          · exact clean.1 e (List.mem_cons_of_mem _ member)

private abbrev scan (text : List Char) : Option Reader :=
  text.foldr step (some (.text ⟨[], []⟩))

private theorem scan_sound (text : List Char) {r : Reader} (ok : scan text = some r) :
    r.written = text ∧ r.Clean := by
  induction text generalizing r with
  | nil =>
    cases ok
    simp [Reader.written, Parts.written, Reader.Clean, Parts.Clean, Plain]
  | cons c rest ih =>
    simp only [scan, List.foldr_cons] at ok
    cases before : scan rest with
    | none => simp [before, step] at ok
    | some r₀ =>
      rw [show List.foldr step _ rest = _ from before] at ok
      obtain ⟨written, clean⟩ := ih before
      obtain ⟨now, clean⟩ := step_sound ok clean
      exact ⟨by rw [now, written], clean⟩

private theorem scan_text {text rest : List Char} {parts : Parts} (plain : Plain text)
    (after : scan rest = some (.text parts)) :
    scan (text ++ rest) = some (.text ⟨text ++ parts.head, parts.selectors⟩) := by
  induction text with
  | nil => simpa using after
  | cons c tail ih =>
    have known := ih fun d member => plain d (List.mem_cons_of_mem _ member)
    have marks := plain c (by simp)
    simp only [scan, List.cons_append, List.foldr_cons] at known ⊢
    simp [known, step, marks.1, marks.2]

private theorem scan_element {element rest e₀ : List Char} {later : List (List Char)} {after : Parts}
    (bare : Bare element) (ok : scan rest = some (.selector e₀ later after)) :
    scan (element ++ rest) = some (.selector (element ++ e₀) later after) := by
  induction element with
  | nil => simpa using ok
  | cons c tail ih =>
    have known := ih fun d member => bare d (List.mem_cons_of_mem _ member)
    have marks := bare c (by simp)
    simp only [scan, List.cons_append, List.foldr_cons] at known ⊢
    simp [known, step, marks.1, marks.2.1, marks.2.2]

private theorem scan_elements {element rest : List Char} {later : List (List Char)} {after : Parts}
    (bare : ∀ e ∈ element :: later, Bare e) (ok : scan rest = some (.text after)) :
    scan ([';'].intercalate (element :: later) ++ '>' :: rest) =
      some (.selector element later after) := by
  induction later generalizing element with
  | nil =>
    have closed : scan ('>' :: rest) = some (.selector [] [] after) := by
      simp only [scan, List.foldr_cons] at ok ⊢
      simp [ok, step]
    simpa [List.intercalate] using scan_element (bare element (by simp)) closed
  | cons next later ih =>
    have known := ih (element := next) fun e member => bare e (List.mem_cons_of_mem _ member)
    have separated : scan (';' :: ([';'].intercalate (next :: later) ++ '>' :: rest)) =
        some (.selector [] (next :: later) after) := by
      simp only [scan, List.foldr_cons] at known ⊢
      simp [known, step]
    have whole := scan_element (bare element (by simp)) separated
    simpa [List.intercalate, List.intersperse] using whole

private theorem read_written {parts : Parts} (clean : parts.Clean) :
    read parts.written = some parts := by
  suffices known : ∀ selectors : List (List (List Char) × List Char),
      (∀ s ∈ selectors, Plain s.2 ∧ s.1 ≠ [] ∧ ∀ e ∈ s.1, Bare e) →
      scan (selectors.flatMap fun (elements, text) =>
        '<' :: [';'].intercalate elements ++ '>' :: text) = some (.text ⟨[], selectors⟩) by
    have whole := scan_text clean.1 (known parts.selectors clean.2)
    simp only [List.append_nil] at whole
    simp only [read, Parts.written]
    rw [show List.foldr step (some (.text ⟨[], []⟩)) _ = _ from whole]
  intro selectors
  induction selectors with
  | nil => intro _; rfl
  | cons selector rest ih =>
    intro all
    obtain ⟨elements, text⟩ := selector
    obtain ⟨plain, some, bare⟩ := all (elements, text) (by simp)
    have tail := scan_text plain (ih fun s member => all s (List.mem_cons_of_mem _ member))
    obtain ⟨element, later, rfl⟩ := List.exists_cons_of_ne_nil some
    have inside := scan_elements bare tail
    simp only [scan, List.flatMap_cons, List.cons_append, List.foldr_cons, List.append_assoc] at inside ⊢
    simp [inside, step]

private theorem read_spec (text : List Char) (parts : Parts) :
    read text = some parts ↔ parts.written = text ∧ parts.Clean := by
  constructor
  · intro ok
    unfold read at ok
    split at ok
    · rename_i found scanned
      cases ok
      exact scan_sound text scanned
    · cases ok
  · rintro ⟨rfl, clean⟩
    exact read_written clean

private theorem pathNumber_bare {element : List Char} (valid : pathNumber element = true) :
    element ≠ [] ∧ Bare element := by
  have digit : ∀ c : Char, c.isDigit = true → c ≠ '<' ∧ c ≠ '>' ∧ c ≠ ';' := by
    intro c is
    refine ⟨?_, ?_, ?_⟩ <;> rintro rfl <;> exact absurd is (by decide)
  rcases List.eq_nil_or_concat element with rfl | ⟨front, last, rfl⟩
  · simp [pathNumber] at valid
  · refine ⟨by simp, ?_⟩
    simp only [pathNumber, List.concat_eq_append, List.getLast?_append, List.getLast?_singleton,
      Option.some_or, Option.any_some, List.dropLast_concat] at valid
    intro c member
    rw [List.concat_eq_append, List.mem_append, List.mem_singleton] at member
    split at valid
    · rename_i hardened
      rcases member with member | rfl
      · exact digit c (List.all_eq_true.mp (Bool.and_eq_true_iff.mp valid).2 c member)
      · rcases of_decide_eq_true hardened with rfl | rfl <;> decide
    · exact digit c (List.all_eq_true.mp (Bool.and_eq_true_iff.mp valid).2 c (by simpa using member))

private theorem Reads.clean {descriptor : String} {parts : Parts} {count : Nat}
    (reads : Reads descriptor parts count) : parts.Clean := by
  refine ⟨reads.plain.1, fun selector member => ⟨reads.plain.2 selector member, ?_, ?_⟩⟩
  · intro empty
    have size := (reads.numbers selector member).1
    have := reads.many
    rw [empty, List.length_nil] at size
    omega
  · exact fun e inside => (pathNumber_bare ((reads.numbers selector member).2 e inside)).2

/-- The branches of a descriptor: the descriptor itself exactly when it opens and closes no
selector, and otherwise one text for each element, with element `i` of every selector in branch `i`
and all other text as it was. Nothing else is accepted. -/
theorem branches_spec (descriptor : String) (result : Array String) :
    branches descriptor = .ok result ↔
      (Plain (body descriptor) ∧ result = #[descriptor]) ∨
      ∃ parts count, Reads descriptor parts count ∧
        result = ((List.range count).map fun i => String.ofList (parts.branch i)).toArray := by
  constructor
  · intro ok
    unfold branches at ok
    split at ok
    · cases ok
    · rename_i head seen
      cases ok
      obtain ⟨written, clean⟩ := (read_spec _ _).mp seen
      refine .inl ⟨?_, rfl⟩
      rw [← written]
      simpa [Parts.written] using clean.1
    · rename_i head first after rest seen
      obtain ⟨written, clean⟩ := (read_spec _ _).mp seen
      split at ok
      · cases ok
      · rename_i numbers
        split at ok
        · cases ok
        · rename_i lengths
          cases ok
          simp only [Bool.not_eq_true', Bool.not_eq_false, List.all_eq_true, Bool.and_eq_true,
            decide_eq_true_eq, beq_iff_eq] at numbers lengths
          refine .inr ⟨_, first.length, ⟨written, by simp, (numbers (first, after) (by simp)).1,
            ⟨clean.1, fun s member => (clean.2 s member).1⟩, ?_⟩, rfl⟩
          intro s member
          refine ⟨?_, (numbers s member).2⟩
          rcases List.mem_cons.mp member with rfl | member
          · rfl
          · exact lengths s member
  · rintro (⟨plain, rfl⟩ | ⟨parts, count, reads, rfl⟩)
    · have seen : read (body descriptor) = some ⟨body descriptor, []⟩ :=
        (read_spec _ _).mpr ⟨by simp [Parts.written], plain, by simp⟩
      simp [branches, seen]
    · have seen := (read_spec _ _).mpr ⟨reads.text, reads.clean⟩
      obtain ⟨head, selectors⟩ := parts
      obtain ⟨⟨first, after⟩, rest, rfl⟩ := List.exists_cons_of_ne_nil reads.multipath
      have size : first.length = count := (reads.numbers (first, after) (by simp)).1
      have numbers : (((first, after) :: rest).all fun (elements, _) =>
          decide (elements.length ≥ 2) && elements.all pathNumber) = true := by
        simp only [List.all_eq_true, Bool.and_eq_true, decide_eq_true_eq]
        intro s member
        exact ⟨(reads.numbers s member).1 ▸ reads.many, (reads.numbers s member).2⟩
      have lengths : (rest.all fun (elements, _) => elements.length == count) = true := by
        simp only [List.all_eq_true, beq_iff_eq]
        intro s member
        exact (reads.numbers s (List.mem_cons_of_mem _ member)).1
      unfold branches
      rw [seen]
      simp only [numbers, size, lengths, Bool.not_true, Bool.false_eq_true, ite_false]

/-- No branch still holds a selector. -/
theorem branch_plain {descriptor : String} {parts : Parts} {count i : Nat}
    (reads : Reads descriptor parts count) (inRange : i < count) : Plain (parts.branch i) := by
  intro c member
  rcases List.mem_append.mp member with member | member
  · exact reads.plain.1 c member
  · obtain ⟨⟨elements, text⟩, selector, member⟩ := List.mem_flatMap.mp member
    rcases List.mem_append.mp member with member | member
    · have size := (reads.numbers _ selector).1
      simp only at size
      rw [List.getD_eq_getElem?_getD, List.getElem?_eq_getElem (by omega), Option.getD_some] at member
      have bare := (pathNumber_bare ((reads.numbers _ selector).2 _ (List.getElem_mem _))).2 c member
      exact ⟨bare.1, bare.2.1⟩
    · exact reads.plain.2 _ selector c member

/-- Change goes to element 1 of every selector, and only when every selector has two. -/
theorem changeBranch_spec (descriptor change : String) :
    changeBranch descriptor = .ok (some change) ↔
      ∃ parts, Reads descriptor parts 2 ∧ change = String.ofList (parts.branch 1) := by
  constructor
  · intro ok
    cases expanded : branches descriptor with
    | error e => simp [changeBranch, expanded, Except.bind] at ok
    | ok found =>
      simp only [changeBranch, expanded, Except.bind] at ok
      split at ok
      · cases ok
      · split at ok
        · rename_i two
          rcases (branches_spec _ _).mp expanded with ⟨_, rfl⟩ | ⟨parts, count, reads, rfl⟩
          · simp at two
          · simp only [List.size_toArray, List.length_map, List.length_range] at two
            subst two
            exact ⟨parts, reads, by simpa [List.range_succ, eq_comm] using ok⟩
        · cases ok
  · rintro ⟨parts, reads, rfl⟩
    have expanded := (branches_spec _ _).mpr (.inr ⟨parts, 2, reads, rfl⟩)
    simp [changeBranch, expanded, List.range_succ, Except.bind]

/-- The choice of the change address is left to Core exactly when the descriptor has no selector. -/
theorem changeBranch_none (descriptor : String) :
    changeBranch descriptor = .ok none ↔ Plain (body descriptor) := by
  constructor
  · intro ok
    cases expanded : branches descriptor with
    | error e => simp [changeBranch, expanded, Except.bind] at ok
    | ok found =>
      rcases (branches_spec _ _).mp expanded with ⟨plain, _⟩ | ⟨parts, count, reads, rfl⟩
      · exact plain
      · have many := reads.many
        simp only [changeBranch, expanded, Except.bind, List.size_toArray, List.length_map,
          List.length_range] at ok
        split at ok
        · omega
        · split at ok
          · rename_i two
            subst two
            simp [List.range_succ] at ok
          · cases ok
  · intro plain
    simp [changeBranch, (branches_spec _ _).mpr (.inl ⟨plain, rfl⟩), Except.bind]

example : (branches "wsh(sortedmulti(2,A/<0;1>/*,B/<2;3h>/*))#check").toOption =
    some #["wsh(sortedmulti(2,A/0/*,B/2/*))", "wsh(sortedmulti(2,A/1/*,B/3h/*))"] := by decide +kernel
example : (branches "wpkh(A/0/*)#check").toOption = some #["wpkh(A/0/*)#check"] := by decide +kernel
example : (branches "wsh(multi(1,A/<0;1>/*,B/<0;1;2>/*))").isOk = false := by decide +kernel
example : (branches "wpkh(A/<0;1/*)").isOk = false := by decide +kernel
example : (changeBranch "wsh(sortedmulti(2,A/<0;1>/*,B/<0;1>/*))").toOption =
    some (some "wsh(sortedmulti(2,A/1/*,B/1/*))") := by decide +kernel
example : (changeBranch "wpkh(A/<0;1;2>/*)").isOk = false := by decide +kernel

end Cyberkrill.Descriptor
