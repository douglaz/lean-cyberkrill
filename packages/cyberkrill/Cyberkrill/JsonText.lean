/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

/-! # JSON text

`Lean.Json` keeps neither the spelling of a number nor a lone UTF-16 surrogate, and its parser
cannot be reasoned about. The commands that need those facts read the text a second
time with the total functions here, each of which stops because the remaining input gets shorter.

`stringBody`, `number` and `value` follow `Lean.Json.Parser` (`strCore`, `num` and `anyCore`) step
by step, so they accept and refuse the same text, except that they leave three refusals to
`Lean.Json.parse`: an object with the same key twice, nesting deeper than 10000 levels, and a
positive exponent above 100000. -/

namespace Cyberkrill.JsonText

/-- What is left of an input of length `n` after a parser has consumed some of it. -/
abbrev Rest (n : Nat) := { rest : List Char // rest.length < n }

def skip (cs : List Char) : List Char := cs.dropWhile (fun c => [' ', '\t', '\r', '\n'].contains c)

theorem skip_length_le (cs : List Char) : (skip cs).length ≤ cs.length :=
  (List.dropWhile_sublist _).length_le

theorem length_lt_of_skip {cs rest : List Char} {c : Char} (h : skip cs = c :: rest) :
    rest.length < cs.length := by
  have := skip_length_le cs
  simp only [h, List.length_cons] at this
  omega

def hexDigit (c : Char) : Nat :=
  if '0' ≤ c && c ≤ '9' then c.toNat - '0'.toNat
  else c.toLower.toNat - 'a'.toNat + 10

/-- No lone UTF-16 surrogate escape. The value parser replaces one; where a schema asks for a
string the text is refused instead. Escape structure and hex digits are checked elsewhere. -/
def validStringChars : List Char → Bool
  | '\\' :: 'u' :: a :: b :: c :: d :: rest =>
    let unit := ((hexDigit a * 16 + hexDigit b) * 16 + hexDigit c) * 16 + hexDigit d
    if 0xD800 ≤ unit && unit ≤ 0xDBFF then
      match rest with
      | '\\' :: 'u' :: e :: f :: g :: h :: tail =>
        let low := ((hexDigit e * 16 + hexDigit f) * 16 + hexDigit g) * 16 + hexDigit h
        0xDC00 ≤ low && low ≤ 0xDFFF && validStringChars tail
      | _ => false
    else !(0xDC00 ≤ unit && unit ≤ 0xDFFF) && validStringChars rest
  | '\\' :: _ :: rest => validStringChars rest
  | _ :: rest => validStringChars rest
  | [] => true

/-- A string token whose opening quote has been read: the token, quotes included, and what
follows its closing quote. -/
def stringToken (cs : List Char) (acc : List Char := ['"']) : Option (List Char × List Char) :=
  match cs with
  | [] => none
  | '\\' :: c :: rest => stringToken rest (c :: '\\' :: acc)
  | '"' :: rest => some (('"' :: acc).reverse, rest)
  | c :: rest => stringToken rest (c :: acc)

theorem stringToken_length {cs acc token rest : List Char}
    (h : stringToken cs acc = some (token, rest)) : rest.length < cs.length := by
  fun_induction stringToken cs acc with
  | case1 => simp at h
  | case2 acc c rest ih => have := ih h; simp only [List.length_cons]; omega
  | case3 acc rest =>
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    simp [← h.2]
  | case4 acc c rest _ _ ih => have := ih h; simp only [List.length_cons]; omega

private def hex (c : Char) : Option Nat :=
  if '0' ≤ c && c ≤ '9' then some (c.toNat - '0'.toNat)
  else if 'a' ≤ c && c ≤ 'f' then some (c.toNat - 'a'.toNat + 10)
  else if 'A' ≤ c && c ≤ 'F' then some (c.toNat - 'A'.toNat + 10)
  else none

/-- The second half of a surrogate pair: `\uDC00` to `\uDFFF`, less its `d`. -/
private def lowSurrogate : List Char → Option (Nat × List Char)
  | '\\' :: 'u' :: d :: a :: b :: c :: rest =>
    match d == 'd' || d == 'D', hex a, hex b, hex c with
    | true, some a, some b, some c =>
      let low := (a * 16 + b) * 16 + c
      if low < 0xC00 then none else some (low, rest)
    | _, _, _, _ => none
  | _ => none

/-- One escape, after its backslash. A surrogate that is not half of a pair becomes U+FFFD. -/
def escape : List Char → Option (Char × List Char)
  | '\\' :: rest => some ('\\', rest)
  | '"' :: rest => some ('"', rest)
  | '/' :: rest => some ('/', rest)
  | 'b' :: rest => some ('\x08', rest)
  | 'f' :: rest => some ('\x0c', rest)
  | 'n' :: rest => some ('\n', rest)
  | 'r' :: rest => some ('\x0d', rest)
  | 't' :: rest => some ('\t', rest)
  | 'u' :: a :: b :: c :: d :: rest =>
    match hex a, hex b, hex c, hex d with
    | some a, some b, some c, some d =>
      let unit := ((a * 16 + b) * 16 + c) * 16 + d
      if unit < 0xD800 || 0xE000 ≤ unit then some (Char.ofNat unit, rest)
      else if 0xDC00 ≤ unit then some ('\ufffd', rest)
      else match lowSurrogate rest with
        | some (low, rest') =>
          some (Char.ofNat ((unit % 0x400) * 0x400 + low % 0x400 + 0x10000), rest')
        | none => some ('\ufffd', rest)
    | _, _, _, _ => none
  | _ => none

private theorem lowSurrogate_length {cs rest : List Char} {low : Nat}
    (h : lowSurrogate cs = some (low, rest)) : rest.length < cs.length := by
  unfold lowSurrogate at h
  split at h
  · split at h
    · dsimp only at h
      split at h
      · simp at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h
        simp only [← h.2, List.length_cons]
        omega
    · simp at h
  · simp at h

theorem escape_length {cs rest : List Char} {c : Char} (h : escape cs = some (c, rest)) :
    rest.length < cs.length := by
  unfold escape at h
  split at h
  case h_9 =>
    split at h
    · split at h
      · rename_i found
        have := lowSurrogate_length found
        dsimp only at h
        repeat' split at h
        all_goals
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          simp only [← h.2, List.length_cons]
          omega
      · dsimp only at h
        repeat' split at h
        all_goals
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          simp only [← h.2, List.length_cons]
          omega
    · simp at h
  case h_10 => simp at h
  all_goals
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    simp [← h.2]

/-- A string whose opening quote has been read: its value and what follows its closing quote. -/
def stringBody (cs : List Char) (acc : List Char := []) : Option (String × List Char) :=
  match cs with
  | [] => none
  | '"' :: rest => some (String.ofList acc.reverse, rest)
  | '\\' :: rest =>
    match h : escape rest with
    | some (c, rest') =>
      have := escape_length h
      stringBody rest' (c :: acc)
    | none => none
  | c :: rest => if 0x20 ≤ c.val then stringBody rest (c :: acc) else none
termination_by cs.length
decreasing_by all_goals simp only [List.length_cons]; omega

theorem stringBody_length {cs acc rest : List Char} {value : String}
    (h : stringBody cs acc = some (value, rest)) : rest.length < cs.length := by
  fun_induction stringBody cs acc with
  | case1 => simp at h
  | case2 acc rest =>
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    simp [← h.2]
  | case3 acc rest c rest' found _ ih =>
    have := ih h
    have := escape_length found
    simp only [List.length_cons]
    omega
  | case4 => simp at h
  | case5 acc c rest _ _ _ ih => have := ih h; simp only [List.length_cons]; omega
  | case6 => simp at h

/-- The string a token stands for. `Lean.Json.parse` gives the same answer for every token
`stringToken` returns. -/
def tokenString : List Char → Option String
  | '"' :: body =>
    match stringBody body with
    | some (value, []) => some value
    | _ => none
  | _ => none

def isDigit (c : Char) : Bool := '0' ≤ c && c ≤ '9'

/-- At most the platform's word size, which is never below 2^32. -/
private def fits (n : Nat) : Bool := n ≤ 4294967296 || n ≤ USize.size

private theorem dropWhile_length_le (p : Char → Bool) (cs : List Char) :
    (cs.dropWhile p).length ≤ cs.length := (List.dropWhile_sublist _).length_le

private def afterSign : List Char → List Char
  | '-' :: rest => rest
  | cs => cs

private def afterWhole : List Char → Option (List Char)
  | '0' :: rest => some rest
  | c :: rest => if '1' ≤ c && c ≤ '9' then some (rest.dropWhile isDigit) else none
  | [] => none

private def afterFraction : List Char → Option (List Char)
  | '.' :: rest =>
    let digits := rest.takeWhile isDigit
    if digits.isEmpty || !fits digits.length then none else some (rest.dropWhile isDigit)
  | cs => some cs

private def afterDigits (positive : Bool) (cs : List Char) : Option (List Char) :=
  let digits := cs.takeWhile isDigit
  if digits.isEmpty ||
      (positive && !fits (digits.foldl (fun n c => 10 * n + (c.toNat - '0'.toNat)) 0))
  then none else some (cs.dropWhile isDigit)

private def afterExponent : List Char → Option (List Char)
  | 'e' :: '-' :: rest | 'E' :: '-' :: rest => afterDigits false rest
  | 'e' :: '+' :: rest | 'E' :: '+' :: rest | 'e' :: rest | 'E' :: rest => afterDigits true rest
  | cs => some cs

/-- A number: what follows it. Like `Lean.Json`, it refuses a leading zero, a bare point, and a
count of decimals above the word size. A positive exponent above the word size is refused too. -/
def number (cs : List Char) : Option (List Char) :=
  ((afterWhole (afterSign cs)).bind afterFraction).bind afterExponent

private theorem afterSign_length (cs : List Char) : (afterSign cs).length ≤ cs.length := by
  unfold afterSign
  split <;> simp

private theorem afterWhole_length {cs rest : List Char} (h : afterWhole cs = some rest) :
    rest.length < cs.length := by
  unfold afterWhole at h
  split at h
  · simp only [Option.some.injEq] at h
    simp [← h]
  · rename_i tail _
    split at h
    · simp only [Option.some.injEq] at h
      have := dropWhile_length_le isDigit tail
      simp only [← h, List.length_cons]
      omega
    · simp at h
  · simp at h

private theorem afterDigits_length {cs rest : List Char} {positive : Bool}
    (h : afterDigits positive cs = some rest) : rest.length ≤ cs.length := by
  unfold afterDigits at h
  dsimp only at h
  split at h
  · simp at h
  · simp only [Option.some.injEq] at h
    simpa [← h] using dropWhile_length_le isDigit cs

private theorem afterFraction_length {cs rest : List Char} (h : afterFraction cs = some rest) :
    rest.length ≤ cs.length := by
  unfold afterFraction at h
  split at h
  · rename_i tail
    dsimp only at h
    split at h
    · simp at h
    · simp only [Option.some.injEq] at h
      have := dropWhile_length_le isDigit tail
      simp only [← h, List.length_cons]
      omega
  · simp only [Option.some.injEq] at h
    simp [h]

private theorem afterExponent_length {cs rest : List Char} (h : afterExponent cs = some rest) :
    rest.length ≤ cs.length := by
  unfold afterExponent at h
  split at h
  all_goals first
    | (have := afterDigits_length h; simp only [List.length_cons]; omega)
    | (simp only [Option.some.injEq] at h; simp [h])

theorem number_length {cs rest : List Char} (h : number cs = some rest) :
    rest.length < cs.length := by
  simp only [number, Option.bind_eq_some_iff] at h
  obtain ⟨_, ⟨_, whole, fraction⟩, exponent⟩ := h
  have := afterSign_length cs
  have := afterWhole_length whole
  have := afterFraction_length fraction
  have := afterExponent_length exponent
  omega

/-- Closes a goal that says the remaining input got shorter, from the facts in scope. -/
local macro "shorter" : tactic =>
  `(tactic| first | omega | (simp only [List.length_cons, List.length_drop] at *; omega))

mutual
/-- One value and the whitespace after it: what follows. -/
def value (cs : List Char) : Option (Rest cs.length) :=
  match cs with
  | '[' :: rest =>
    match h : skip rest with
    | ']' :: rest' =>
      have := length_lt_of_skip h
      have := skip_length_le rest'
      some ⟨skip rest', by shorter⟩
    | rest' =>
      have : rest'.length ≤ rest.length := h ▸ skip_length_le rest
      match elements rest' with
      | some ⟨after, _⟩ => some ⟨after, by shorter⟩
      | none => none
  | '{' :: rest =>
    match h : skip rest with
    | '}' :: rest' =>
      have := length_lt_of_skip h
      have := skip_length_le rest'
      some ⟨skip rest', by shorter⟩
    | rest' =>
      have : rest'.length ≤ rest.length := h ▸ skip_length_le rest
      match members rest' with
      | some ⟨after, _⟩ => some ⟨after, by shorter⟩
      | none => none
  | '"' :: rest =>
    match h : stringBody rest with
    | some (_, rest') =>
      have := stringBody_length h
      have := skip_length_le rest'
      some ⟨skip rest', by shorter⟩
    | none => none
  | 'f' :: 'a' :: 'l' :: 's' :: 'e' :: rest | 't' :: 'r' :: 'u' :: 'e' :: rest
  | 'n' :: 'u' :: 'l' :: 'l' :: rest =>
    have := skip_length_le rest
    some ⟨skip rest, by shorter⟩
  | cs =>
    match h : number cs with
    | some rest =>
      have := number_length h
      have := skip_length_le rest
      some ⟨skip rest, by shorter⟩
    | none => none
termination_by 2 * cs.length
decreasing_by all_goals shorter

/-- The values of an array after its bracket, up to its closing bracket. -/
def elements (cs : List Char) : Option (Rest cs.length) :=
  match value cs with
  | some ⟨']' :: rest, _⟩ =>
    have := skip_length_le rest
    some ⟨skip rest, by shorter⟩
  | some ⟨',' :: rest, _⟩ =>
    have := skip_length_le rest
    match elements (skip rest) with
    | some ⟨after, _⟩ => some ⟨after, by shorter⟩
    | none => none
  | _ => none
termination_by 2 * cs.length + 1
decreasing_by all_goals shorter

/-- The members of an object after its brace, up to its closing brace. -/
def members (cs : List Char) : Option (Rest cs.length) :=
  match cs with
  | '"' :: rest =>
    match h : stringBody rest with
    | some (_, afterKey) =>
      have := stringBody_length h
      match h' : skip afterKey with
      | ':' :: afterColon =>
        have := length_lt_of_skip h'
        have := skip_length_le afterColon
        match value (skip afterColon) with
        | some ⟨'}' :: after, _⟩ =>
          have := skip_length_le after
          some ⟨skip after, by shorter⟩
        | some ⟨',' :: after, _⟩ =>
          have := skip_length_le after
          match members (skip after) with
          | some ⟨after', _⟩ => some ⟨after', by shorter⟩
          | none => none
        | _ => none
      | _ => none
    | none => none
  | _ => none
termination_by 2 * cs.length + 1
decreasing_by all_goals shorter
end

/-- The syntax a schema check needs: every field occurrence in order, and whether the escapes
in an object's keys are valid. `α` is what the schema keeps of a string or scalar token. -/
inductive Syntax (α : Type) where
  | atom (value : α)
  | object (fields : List (String × Syntax α)) (validKeys : Bool)
  | array (values : List (Syntax α))

section
variable {α : Type} (string other : List Char → Option α)

mutual
/-- One value: its syntax and what follows. `string` reads a string token, quotes included, and
`other` any other token up to the next delimiter. -/
def parseSyntax (cs : List Char) : Option (Syntax α × Rest (skip cs).length) :=
  match h : skip cs with
  | '{' :: rest =>
    have := skip_length_le cs
    match parseObject rest [] true with
    | some (value, ⟨after, _⟩) => some (value, ⟨after, by shorter⟩)
    | none => none
  | '[' :: rest =>
    have := skip_length_le cs
    match parseArray rest [] with
    | some (value, ⟨after, _⟩) => some (value, ⟨after, by shorter⟩)
    | none => none
  | '"' :: rest =>
    match h' : stringToken rest with
    | some (token, after) =>
      have := stringToken_length h'
      (string token).map fun value => (.atom value, ⟨after, by shorter⟩)
    | none => none
  | tail =>
    let token := tail.takeWhile fun c => !([',', '}', ']', ' ', '\t', '\r', '\n'].contains c)
    if h' : token.isEmpty then none else
      have : 0 < token.length := List.length_pos_iff.mpr (by simpa using h')
      have : token.length ≤ tail.length := (List.takeWhile_sublist _).length_le
      (other token).map fun value => (.atom value, ⟨tail.drop token.length, by shorter⟩)
termination_by 2 * cs.length
decreasing_by all_goals (simp only [h] at *; shorter)

/-- The members of an object after its brace or a comma; the closing brace may only come
before the first member. A repeated key is kept, in order. -/
def parseObject (cs : List Char) (fields : List (String × Syntax α)) (validKeys : Bool) :
    Option (Syntax α × Rest cs.length) :=
  match h : skip cs with
  | '}' :: rest =>
    if fields.isEmpty then some (.object [] validKeys, ⟨rest, length_lt_of_skip h⟩) else none
  | '"' :: rest =>
    have := length_lt_of_skip h
    match h' : stringToken rest with
    | some (token, afterKey) =>
      have := stringToken_length h'
      match tokenString token, h₂ : skip afterKey with
      | some key, ':' :: afterColon =>
        have := length_lt_of_skip h₂
        have := skip_length_le afterColon
        match parseSyntax afterColon with
        | some (value, ⟨afterValue, _⟩) =>
          let fields := (key, value) :: fields
          let validKeys := validKeys && validStringChars token
          match h₃ : skip afterValue with
          | ',' :: after =>
            have := length_lt_of_skip h₃
            match parseObject after fields validKeys with
            | some (value, ⟨after', _⟩) => some (value, ⟨after', by shorter⟩)
            | none => none
          | '}' :: after =>
            have := length_lt_of_skip h₃
            some (.object fields.reverse validKeys, ⟨after, by shorter⟩)
          | _ => none
        | none => none
      | _, _ => none
    | none => none
  | _ => none
termination_by 2 * cs.length + 1
decreasing_by all_goals shorter

/-- The values of an array after its bracket or a comma; the closing bracket may only come
before the first value. -/
def parseArray (cs : List Char) (values : List (Syntax α)) : Option (Syntax α × Rest cs.length) :=
  match h : skip cs with
  | ']' :: rest =>
    if values.isEmpty then some (.array [], ⟨rest, length_lt_of_skip h⟩) else none
  | _ =>
    have := skip_length_le cs
    match parseSyntax cs with
    | some (value, ⟨afterValue, _⟩) =>
      match h' : skip afterValue with
      | ',' :: after =>
        have := length_lt_of_skip h'
        match parseArray after (value :: values) with
        | some (value, ⟨after', _⟩) => some (value, ⟨after', by shorter⟩)
        | none => none
      | ']' :: after =>
        have := length_lt_of_skip h'
        some (.array (value :: values).reverse, ⟨after, by shorter⟩)
      | _ => none
    | none => none
termination_by 2 * cs.length + 1
decreasing_by all_goals shorter
end

end

private theorem length_eraseDups_le {α : Type} [BEq α] [LawfulBEq α] (l : List α) :
    l.eraseDups.length ≤ l.length := by
  match l with
  | [] => simp
  | a :: as =>
    rw [List.eraseDups_cons]
    have := length_eraseDups_le (as.filter fun b => !b == a)
    have := List.length_filter_le (fun b => !b == a) as
    simp only [List.length_cons]
    omega
termination_by l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]
  omega

/-- The duplicate test of the schema checks: erasing duplicates keeps the length exactly when
there are none. -/
theorem eraseDups_length_eq_iff {α : Type} [BEq α] [LawfulBEq α] (l : List α) :
    l.eraseDups.length = l.length ↔ l.Nodup := by
  induction l with
  | nil => simp
  | cons a as ih =>
    rw [List.eraseDups_cons, List.nodup_cons]
    have short := length_eraseDups_le (as.filter fun b => !b == a)
    have filtered := List.length_filter_le (fun b => !b == a) as
    constructor
    · intro h
      simp only [List.length_cons] at h
      have all : as.filter (fun b => !b == a) = as :=
        List.filter_eq_self.mpr (List.length_filter_eq_length_iff.mp (by omega))
      rw [all] at h
      refine ⟨fun mem => ?_, ih.mp (by omega)⟩
      have := List.filter_eq_self.mp all a mem
      simp at this
    · rintro ⟨fresh, nodup⟩
      have all : as.filter (fun b => !b == a) = as :=
        List.filter_eq_self.mpr fun b mem => by
          simp only [Bool.not_eq_eq_eq_not, Bool.not_true, beq_eq_false_iff_ne, ne_eq]
          rintro rfl
          exact fresh mem
      rw [all, List.length_cons, List.length_cons, ih.mpr nodup]

/-- A `\u` escape passes only if it is no surrogate, or is a high surrogate with a low one
right behind it. -/
theorem validStringChars_escape (a b c d : Char) (rest : List Char) :
    validStringChars ('\\' :: 'u' :: a :: b :: c :: d :: rest) = true ↔
      let unit := ((hexDigit a * 16 + hexDigit b) * 16 + hexDigit c) * 16 + hexDigit d
      ((unit < 0xD800 ∨ 0xDFFF < unit) ∧ validStringChars rest = true) ∨
      ((0xD800 ≤ unit ∧ unit ≤ 0xDBFF) ∧ ∃ e f g h tail,
        rest = '\\' :: 'u' :: e :: f :: g :: h :: tail ∧
        0xDC00 ≤ ((hexDigit e * 16 + hexDigit f) * 16 + hexDigit g) * 16 + hexDigit h ∧
        ((hexDigit e * 16 + hexDigit f) * 16 + hexDigit g) * 16 + hexDigit h ≤ 0xDFFF ∧
        validStringChars tail = true) := by
  rw [validStringChars.eq_def]
  split
  case h_1 heq =>
    cases heq
    dsimp only
    split
    · rename_i high
      simp only [Bool.and_eq_true, decide_eq_true_eq] at high
      split
      · simp only [Bool.and_eq_true, decide_eq_true_eq]
        constructor
        · rintro ⟨⟨lo, hi⟩, valid⟩
          exact .inr ⟨high, _, _, _, _, _, rfl, lo, hi, valid⟩
        · rintro (⟨range, _⟩ | ⟨_, _, _, _, _, _, shape, lo, hi, valid⟩)
          · omega
          · cases shape
            exact ⟨⟨lo, hi⟩, valid⟩
      · rename_i other
        simp only [Bool.false_eq_true, false_iff]
        rintro (⟨range, _⟩ | ⟨_, e, f, g, h, tail, shape, _⟩)
        · omega
        · exact other e f g h tail shape
    · rename_i high
      simp only [Bool.and_eq_true, decide_eq_true_eq, not_and, Nat.not_le] at high
      simp only [Bool.and_eq_true, Bool.not_eq_eq_eq_not, Bool.not_true, Bool.and_eq_false_iff,
        decide_eq_false_iff_not, Nat.not_le]
      constructor
      · rintro ⟨low, valid⟩
        exact .inl ⟨by omega, valid⟩
      · rintro (⟨range, valid⟩ | ⟨range, _⟩)
        · exact ⟨by omega, valid⟩
        · omega
  all_goals first
    | (rename_i no heq; cases heq; exact (no _ _ _ _ _ rfl rfl).elim)
    | (rename_i no heq; cases heq; exact (no _ _ rfl rfl).elim)
    | (rename_i heq; cases heq)

end Cyberkrill.JsonText
