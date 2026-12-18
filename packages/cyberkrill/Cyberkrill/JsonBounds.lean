/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lean.Data.Json

/-! # Limits on service JSON before it is parsed

`Lean.Json.parse` recurses once for each level of nesting and expands a number's power of ten.
`bounded` reads the text first, one character at a time and in constant stack, and refuses
nesting of 128 levels or more and any number token beyond `numberBounded`. It does not check that
the text is JSON; the parser does that afterwards. -/

namespace Cyberkrill.JsonBounds

/-- The characters a JSON number is written with. -/
def numberChar (c : Char) : Bool :=
  c.isDigit || c == 'e' || c == 'E' || c == '+' || c == '-' || c == '.'

/-- The number a run of decimal digits spells. -/
def decimal (digits : List Char) : Nat :=
  digits.foldl (fun n c => 10 * n + (c.toNat - '0'.toNat)) 0

/-- What stands before the exponent mark of a number token. -/
def coefficient (token : List Char) : List Char := token.takeWhile (fun c => c != 'e' && c != 'E')

/-- The exponent of a number token after its mark, less one sign and its leading zeros. -/
def exponentDigits (token : List Char) : List Char :=
  let exponent := (token.dropWhile (fun c => c != 'e' && c != 'E')).drop 1
  let unsigned := match exponent with
    | '+' :: rest | '-' :: rest => rest
    | _ => exponent
  unsigned.dropWhile (· == '0')

/-- A number token of at most 2048 characters, with at most 1024 digits before its exponent
mark and an exponent of at most four digits and at most 1024. -/
def numberBounded (token : List Char) : Bool :=
  token.length ≤ 2048 && ((coefficient token).filter Char.isDigit).length ≤ 1024 &&
    (exponentDigits token).length ≤ 4 && decimal (exponentDigits token) ≤ 1024

/-- Where the reader is in the text. -/
inductive Mode where
  /-- Outside any string or number. -/
  | value
  /-- Inside a string. -/
  | string
  /-- Directly after a backslash inside a string. -/
  | escape
  /-- Inside a number, with its characters so far, last first. -/
  | number (token : List Char)

/-- One character outside a string and a number: a quote opens a string, a digit or a minus
sign a number, and a bracket or a brace changes the nesting, which stays below 128. -/
def outside (depth : Nat) (c : Char) : Option (Mode × Nat) :=
  if c == '"' then some (.string, depth)
  else if c == '-' || c.isDigit then some (.number [c], depth)
  else if c == '[' || c == '{' then if depth + 1 < 128 then some (.value, depth + 1) else none
  else if c == ']' || c == '}' then if depth = 0 then none else some (.value, depth - 1)
  else some (.value, depth)

/-- The mode and nesting after one more character, or `none` to refuse the text. A number ends
at the first character that cannot be part of one, and must then be within the limits. -/
def step (mode : Mode) (depth : Nat) (c : Char) : Option (Mode × Nat) :=
  match mode with
  | .value => outside depth c
  | .string =>
    some (if c == '\\' then .escape else if c == '"' then .value else .string, depth)
  | .escape => some (.string, depth)
  | .number token =>
    if numberChar c then some (.number (c :: token), depth)
    else if numberBounded token.reverse then outside depth c else none

/-- Whether the text may end here: a number that ends the text is within the limits. -/
def finish : Mode → Bool
  | .number token => numberBounded token.reverse
  | _ => true

/-- Read the remaining text from a mode and a nesting depth. -/
def scan (mode : Mode) (depth : Nat) : List Char → Bool
  | [] => finish mode
  | c :: rest =>
    match step mode depth c with
    | some (mode, depth) => scan mode depth rest
    | none => false

/-- Whether a text keeps within the limits on numbers and nesting. -/
def bounded (text : String) : Bool := scan .value 0 text.toList

/-- A JSON text read only when it keeps within the limits on numbers and nesting. Every reader
of a file or of a node's reply goes through this, so that no number is expanded into a power
of ten beyond 10^1024 and no value is nested 128 levels deep. -/
def parseText (text : String) : Except String Lean.Json :=
  if bounded text then Lean.Json.parse text else .error "JSON bounds"

/-- The least magnitude binary64 rounds to infinity: halfway between its largest finite value
and 2^1024. -/
def overflow : Nat := 2 ^ 1024 - 2 ^ 970

/-- A number inside binary64's finite range, compared exactly. -/
def finite (n : Lean.JsonNumber) : Bool := n.mantissa.natAbs < overflow * 10 ^ n.exponent

mutual
/-- Whether every number in a value is inside binary64's finite range. -/
def finiteNumbers : Lean.Json → Bool
  | .num n => finite n
  | .arr ⟨values⟩ => finiteValues values
  | .obj ⟨⟨fields⟩⟩ => finiteFields fields
  | _ => true

/-- The same for the elements of an array, in constant stack in its length. -/
def finiteValues : List Lean.Json → Bool
  | [] => true
  | value :: values => if finiteNumbers value then finiteValues values else false

/-- The same for the values of an object. -/
def finiteFields : Std.DTreeMap.Internal.Impl String (fun _ => Lean.Json) → Bool
  | .leaf => true
  | .inner _ _ value left right =>
    finiteNumbers value && finiteFields left && finiteFields right
end

/-- A service's JSON text of at most one mebibyte, read only when it keeps within the limits:
valid UTF-8, bounded numbers and nesting, and every number finite in binary64. -/
def parse (bytes : ByteArray) : Except String Lean.Json :=
  if bytes.size ≤ 1048576 then
    match String.fromUTF8? bytes with
    | none => .error "UTF-8"
    | some text =>
      if bounded text then
        match Lean.Json.parse text with
        | .error _ => .error "JSON parse"
        | .ok value => if finiteNumbers value then .ok value else .error "numeric range"
      else .error "JSON bounds"
  else .error "bytes"

end Cyberkrill.JsonBounds
