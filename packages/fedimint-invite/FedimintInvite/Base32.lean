/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.CompactSize

/-! # Fedimint's prefixed text

`fedimint` followed by lower-case base32hex, as `fedimint-core/src/base32.rs` writes it
(https://github.com/fedimint/fedimint @ 46f40f4fb5f33825b021f7ae2b4d04c1c0051fef, MIT). It is not
RFC 4648: each byte gives its least significant bits first. There is no checksum.

Upper-case text is read too. Up to seven bits can be left over at the end, or a whole symbol that
completes no byte. Like Fedimint, the reader drops them whatever they hold. -/

namespace FedimintInvite.Base32

open Bitcoin.CompactSize

def alphabet : List Char := "0123456789abcdefghijklmnopqrstuv".toList

def symbol (value : Nat) : Char := alphabet.getD value '0'

/-- A symbol's value, in either case. Fedimint lower-cases Unicode text first, which also turns the
Kelvin sign (U+212A) into `k`. -/
def symbolValue? (c : Char) : Option Nat :=
  let n := c.toNat
  if 48 ≤ n ∧ n ≤ 57 then some (n - 48)
  else if 97 ≤ n ∧ n ≤ 118 then some (n - 87)
  else if 65 ≤ n ∧ n ≤ 86 then some (n - 55)
  else if n = 0x212A then some 20
  else none

/-- `count` base-32 digits, least significant first. -/
def digits : Nat → Nat → List Nat
  | 0, _ => []
  | count + 1, value => value % 32 :: digits count (value / 32)

def ofDigits : List Nat → Nat
  | [] => 0
  | digit :: rest => digit + 32 * ofDigits rest

/-- Up to eight symbols hold up to five whole bytes. -/
def decodeGroup (symbols : List Nat) : List UInt8 :=
  unsignedLE (5 * symbols.length / 8) (ofDigits symbols)

/-- Eight symbols at a time into an accumulator, so long text neither recurses deeply nor is
measured again for each group. -/
def decodeGroups : Nat → List Nat → Array UInt8 → List UInt8
  | fuel + 1, first :: rest, acc =>
    let symbols := first :: rest
    decodeGroups fuel (symbols.drop 8) (acc ++ decodeGroup (symbols.take 8))
  | _, _, acc => acc.toList

def decodeChars (chars : List Char) : Option (List UInt8) := do
  let symbols ← chars.mapM symbolValue?
  return decodeGroups symbols.length symbols #[]

def prefixChars : List Char := "fedimint".toList

/-- The text after the prefix, which is read in either case. -/
def stripPrefix? (chars : List Char) : Option (List Char) :=
  if (chars.take 8).map Char.toLower = prefixChars then some (chars.drop 8) else none

def decodePrefixed (chars : List Char) : Option (List UInt8) :=
  (stripPrefix? chars).bind decodeChars

/-- Up to five bytes take as many symbols as cover their bits. -/
def encodeGroup (bytes : List UInt8) : List Nat :=
  digits ((8 * bytes.length + 4) / 5) (decodeLE bytes)

def encodeGroups : Nat → List UInt8 → List Nat
  | fuel + 1, first :: rest =>
    let bytes := first :: rest
    encodeGroup (bytes.take 5) ++ encodeGroups fuel (bytes.drop 5)
  | _, _ => []

/-- What Fedimint writes for these bytes. -/
def encodePrefixed (bytes : List UInt8) : String :=
  String.ofList (prefixChars ++ (encodeGroups bytes.length bytes).map symbol)

private theorem digits_length (count value : Nat) : (digits count value).length = count := by
  induction count generalizing value with
  | zero => rfl
  | succ count ih => simp [digits, ih]

private theorem digits_lt (count value : Nat) : ∀ d ∈ digits count value, d < 32 := by
  induction count generalizing value with
  | zero => simp [digits]
  | succ count ih =>
    intro d hd
    simp only [digits, List.mem_cons] at hd
    rcases hd with rfl | hd
    · omega
    · exact ih _ d hd

private theorem ofDigits_digits (count value : Nat) :
    ofDigits (digits count value) = value % 32 ^ count := by
  induction count generalizing value with
  | zero => simp [digits, ofDigits, Nat.mod_one]
  | succ count ih => rw [digits, ofDigits, ih, Nat.pow_succ', Nat.mod_mul]

private theorem group_roundTrip (bytes : List UInt8) :
    decodeGroup (encodeGroup bytes) = bytes := by
  unfold decodeGroup encodeGroup
  have count : 5 * ((8 * bytes.length + 4) / 5) / 8 = bytes.length := by omega
  have bound : decodeLE bytes < 32 ^ ((8 * bytes.length + 4) / 5) := by
    refine Nat.lt_of_lt_of_le (decodeLE_lt bytes) ?_
    rw [show 256 = 2 ^ 8 from rfl, show 32 = 2 ^ 5 from rfl, ← Nat.pow_mul, ← Nat.pow_mul]
    exact Nat.pow_le_pow_right (by decide) (by omega)
  rw [digits_length, count, ofDigits_digits, Nat.mod_eq_of_lt bound, unsignedLE_decodeLE]

private theorem encodeGroup_ne_nil (bytes : List UInt8) (nonempty : bytes ≠ []) :
    encodeGroup bytes ≠ [] := by
  intro h
  have := congrArg List.length h
  have pos := List.length_pos_iff.mpr nonempty
  rw [encodeGroup, digits_length, List.length_nil] at this
  omega

private theorem groups_roundTrip (n : Nat) (bytes : List UInt8) (enough : bytes.length ≤ n)
    (fuel : Nat) (room : (encodeGroups n bytes).length ≤ fuel) (acc : Array UInt8) :
    decodeGroups fuel (encodeGroups n bytes) acc = acc.toList ++ bytes := by
  induction n generalizing bytes fuel acc with
  | zero =>
    have : bytes = [] := List.eq_nil_of_length_eq_zero (by omega)
    subst this
    cases fuel <;> simp [encodeGroups, decodeGroups]
  | succ n ih =>
    cases bytes with
    | nil => cases fuel <;> simp [encodeGroups, decodeGroups]
    | cons b bs =>
      let all := b :: bs
      have step : encodeGroups (n + 1) all =
          encodeGroup (all.take 5) ++ encodeGroups n (all.drop 5) := rfl
      have some : encodeGroup (all.take 5) ≠ [] := encodeGroup_ne_nil _ (by simp [all])
      have split : (encodeGroups (n + 1) all).take 8 = encodeGroup (all.take 5) ∧
          (encodeGroups (n + 1) all).drop 8 = encodeGroups n (all.drop 5) := by
        rw [step]
        by_cases long : 5 ≤ all.length
        · have len : (encodeGroup (all.take 5)).length = 8 := by
            rw [encodeGroup, digits_length, List.length_take]; omega
          exact ⟨List.take_left' len, List.drop_left' len⟩
        · have empty : all.drop 5 = [] := List.drop_eq_nil_iff.mpr (by omega)
          have none : encodeGroups n ([] : List UInt8) = [] := by cases n <;> rfl
          have len : (encodeGroup (all.take 5)).length ≤ 8 := by
            rw [encodeGroup, digits_length, List.length_take]; omega
          rw [empty, none, List.append_nil]
          exact ⟨List.take_of_length_le len, List.drop_eq_nil_iff.mpr len⟩
      change decodeGroups fuel (encodeGroups (n + 1) all) acc = acc.toList ++ all
      change (encodeGroups (n + 1) all).length ≤ fuel at room
      obtain ⟨s, ss, shape⟩ : ∃ s ss, encodeGroups (n + 1) all = s :: ss := by
        cases h : encodeGroups (n + 1) all with
        | nil => rw [step] at h; exact absurd (List.append_eq_nil_iff.mp h).1 some
        | cons s ss => exact ⟨s, ss, rfl⟩
      cases fuel with
      | zero => rw [shape] at room; simp at room
      | succ fuel =>
        rw [shape, decodeGroups, ← shape, split.1, split.2,
          group_roundTrip, ih _ ?_ _ ?_]
        · simp [List.append_assoc, List.take_append_drop]
        · have : all.length = bs.length + 1 := rfl
          simp only [List.length_cons] at enough
          rw [List.length_drop]; omega
        · have pos := List.length_pos_iff.mpr some
          rw [step, List.length_append] at room
          omega

private theorem symbolValue_symbol :
    ∀ value : Fin 32, symbolValue? (symbol value) = some value.val := by decide

private theorem encodeGroups_lt (n : Nat) (bytes : List UInt8) :
    ∀ d ∈ encodeGroups n bytes, d < 32 := by
  induction n generalizing bytes with
  | zero => simp [encodeGroups]
  | succ n ih =>
    cases bytes with
    | nil => simp [encodeGroups]
    | cons b bs =>
      intro d hd
      rcases List.mem_append.mp hd with h | h
      · exact digits_lt _ _ d h
      · exact ih _ d h

private theorem symbols_roundTrip (values : List Nat) (small : ∀ d ∈ values, d < 32) :
    (values.map symbol).mapM symbolValue? = some values := by
  induction values with
  | nil => rfl
  | cons v vs ih =>
    have head := symbolValue_symbol ⟨v, small v (by simp)⟩
    simp only [List.map_cons, List.mapM_cons]
    rw [show symbolValue? (symbol v) = some v from head, ih fun d hd => small d (by simp [hd])]
    rfl

/-- What Fedimint writes for any bytes is read back as those bytes. -/
theorem decodePrefixed_encodePrefixed (bytes : List UInt8) :
    decodePrefixed (encodePrefixed bytes).toList = some bytes := by
  have strip : stripPrefix? (prefixChars ++ (encodeGroups bytes.length bytes).map symbol) =
      some ((encodeGroups bytes.length bytes).map symbol) := by
    unfold stripPrefix?
    rw [List.take_left' (by decide), List.drop_left' (by decide), ite_eq_left (by decide)]
  rw [encodePrefixed, String.toList_ofList, decodePrefixed, strip, Option.bind_some, decodeChars,
    symbols_roundTrip _ (encodeGroups_lt _ _)]
  simp [groups_roundTrip _ _ (Nat.le_refl _) _ (Nat.le_refl _)]

/-- One character outside the alphabet refuses the whole text. -/
theorem decodeChars_none (chars : List Char) (c : Char) (mem : c ∈ chars)
    (bad : symbolValue? c = none) : decodeChars chars = none := by
  have : chars.mapM symbolValue? = none := by
    induction chars with
    | nil => simp at mem
    | cons d ds ih =>
      rw [List.mapM_cons]
      rcases List.mem_cons.mp mem with rfl | h
      · simp [bad]
      · simp [ih h]
  simp [decodeChars, this]

end FedimintInvite.Base32
