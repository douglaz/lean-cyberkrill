/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Amounts
import Cyberkrill.JsonText
import Lean

namespace Cyberkrill.InvoiceJson
open Lean JsonText

/-- What a scalar token is, as far as these schemas look. -/
inductive Kind where
  | string
  | number
  | other
  deriving DecidableEq

/-- Lexical numbers and repeated keys: `Lean.Json`'s value erases positive exponents, which the
reference rejects for typed unsigned fields, and its parser cannot be used in the proof that a
known struct field is not repeated. A scalar keeps its kind and its token; a string's token includes the quotes. -/
abbrev Syntax := JsonText.Syntax (Kind × List Char)

/-- A scalar that is not a string: `true`, `false`, `null` or a number, as `Lean.Json` reads
them. Anything else is refused. -/
def scalar (token : List Char) : Option (Kind × List Char) :=
  if token == "true".toList || token == "false".toList || token == "null".toList then
    some (.other, token)
  else if number token == some [] then some (.number, token)
  else none

def parseSyntax (cs : List Char) : Option (Syntax × Rest (skip cs).length) :=
  JsonText.parseSyntax (fun token => (tokenString token).map fun _ => (.string, token)) scalar cs

def digits (literal : List Char) : Bool :=
  !literal.isEmpty && literal.all (fun c => '0' ≤ c && c ≤ '9')

def structLength (actual expected : Nat) : Bool := actual == expected

def structFields (value : Syntax) (known : List String) :
    Except Error (List (String × Syntax)) := do
  match value with
  | .object fields validKeys =>
    unless validKeys do throw .invalidInvoiceJson
    return fields
  | .array values =>
    unless structLength values.length known.length do throw .invalidInvoiceJson
    return known.zip values
  | _ => throw .invalidInvoiceJson

mutual
/-- No string at or below this value holds a lone surrogate escape, and no key does. The value
parser replaces one; Serde refuses it where it reads a string. -/
def stringsValid : Syntax → Bool
  | .atom (.string, literal) => validStringChars literal
  | .atom _ => true
  | .object fields validKeys => validKeys && fieldsValid fields
  | .array values => valuesValid values

def fieldsValid : List (String × Syntax) → Bool
  | [] => true
  | (_, value) :: rest => stringsValid value && fieldsValid rest

def valuesValid : List Syntax → Bool
  | [] => true
  | value :: rest => stringsValid value && valuesValid rest
end

/-- The lexical rules for one field of a struct: no lone surrogate where Serde reads a string,
and only digits where it reads an unsigned integer. -/
def fieldValid (known numbers : List String) (field : String × Syntax) : Bool :=
  (!(known.contains field.1 && field.1 != "routes" && field.1 != "fees") || stringsValid field.2) &&
    (!numbers.contains field.1 ||
      match field.2 with
      | .atom (.number, literal) => digits literal
      | _ => true)

/-- A struct: no known field twice, and every field within the lexical rules. -/
def checkObject (value : Syntax) (known numbers : List String) :
    Except Error (List (String × Syntax)) := do
  let fields ← structFields value known
  let names := fields.map (·.1) |>.filter (known.contains ·)
  unless names.eraseDups.length == names.length do throw .invalidInvoiceJson
  unless fields.all (fieldValid known numbers) do throw .invalidInvoiceJson
  return fields

/-- A unit enum is a string, or one valid key holding another; no other object is. -/
def enumSyntax : Syntax → Bool
  | .object [(_, value)] true => enumSyntax value
  | .object _ _ => false
  | _ => true

def invoiceFields : List String :=
  ["network", "amount_msats", "timestamp", "timestamp_millis", "payment_hash",
    "payment_secret", "features", "description", "description_hash", "destination", "expiry_seconds",
    "min_final_cltv_expiry", "fallback_addresses", "routes"]

def invoiceNumbers : List String :=
  ["amount_msats", "timestamp_millis", "expiry_seconds", "min_final_cltv_expiry"]

def hopSyntax (hop : Syntax) : Bool :=
  match checkObject hop ["src_node_id", "short_channel_id", "fees", "cltv_expiry_delta",
      "htlc_minimum_msat", "htlc_maximum_msat"]
      ["short_channel_id", "cltv_expiry_delta", "htlc_minimum_msat", "htlc_maximum_msat"] with
  | .ok fields => fields.all fun field => field.1 != "fees" ||
      (checkObject field.2 ["base_msat", "proportional_millionths"]
        ["base_msat", "proportional_millionths"]).isOk
  | .error _ => false

/-- The rules below the invoice's own fields: enums, and every hop of every route. -/
def invoiceField (field : String × Syntax) : Bool :=
  (field.1 != "network" || enumSyntax field.2) &&
    (field.1 != "features" ||
      match field.2 with
      | .array values => values.all enumSyntax
      | _ => true) &&
    (field.1 != "routes" ||
      match field.2 with
      | .array routes => routes.all fun route =>
        match route with
        | .array hops => hops.all hopSyntax
        | _ => true
      | _ => true)

def validateSyntax (input : String) : Except Error Unit := do
  let some (root, rest) := parseSyntax input.toList | throw .invalidInvoiceJson
  unless (skip rest.1).isEmpty do throw .invalidInvoiceJson
  let fields ← checkObject root invoiceFields invoiceNumbers
  unless fields.all invoiceField do throw .invalidInvoiceJson

/-- Struct sequences have every declaration slot, including optional slots.
Objects keep their normal required/optional field rules. -/
def structObject (value : Json) (fields : List String) : Except Error Json := do
  match value with
  | .arr values =>
    unless structLength values.size fields.length do throw .invalidInvoiceJson
    return Json.mkObj (fields.zip values.toList)
  | .obj _ => return value
  | _ => throw .invalidInvoiceJson

def inviteFields : List String := ["federation_id", "guardians", "api_secret"]

def inviteField (field : String × Syntax) : Bool :=
  (!(field.1 == "federation_id" || field.1 == "api_secret") || stringsValid field.2) &&
    (field.1 != "guardians" ||
      match field.2 with
      | .array guardians => guardians.all fun guardian =>
        (checkObject guardian ["peer_id", "url"] ["peer_id"]).isOk
      | _ => true)

/-- Preserve serde's duplicate-field, integer-token and struct-sequence rules
before the value parser discards lexical spelling. -/
def validateInviteSyntax (input : String) : Except Error Unit := do
  let some (root, rest) := parseSyntax input.toList | throw .invalidInvoiceJson
  unless (skip rest.1).isEmpty do throw .invalidInvoiceJson
  let fields ← structFields root inviteFields
  let names := fields.map (·.1) |>.filter (inviteFields.contains ·)
  unless names.eraseDups.length == names.length do throw .invalidInvoiceJson
  unless fields.all inviteField do throw .invalidInvoiceJson

/-- Serde unit enums accept a string or a single-key object with null content. -/
def enumName (value : Json) : Except Error String := do
  if let .str s := value then return s
  let .ok obj := value.getObj? | throw .invalidInvoiceJson
  let [(name, .null)] := obj.toList | throw .invalidInvoiceJson
  return name

-- Rust char::is_whitespace uses Unicode White_Space, including non-ASCII
-- separators that Lean's ASCII JSON whitespace scanner must not consume.
private def timeSpace (c : Char) : Bool :=
  (9 ≤ c.toNat && c.toNat ≤ 13) || [0x20, 0x85, 0xA0, 0x1680,
    0x2028, 0x2029, 0x202F, 0x205F, 0x3000].contains c.toNat ||
    (0x2000 ≤ c.toNat && c.toNat ≤ 0x200A)

private def timeTrim (cs : List Char) : List Char := cs.dropWhile timeSpace

private def timeNumber (cs : List Char) (width : Nat) : Option (Nat × List Char) := do
  let ds := cs.take width |>.takeWhile (fun c => '0' ≤ c && c ≤ '9')
  if ds.isEmpty then none else
    return (← (String.ofList ds).toNat?, cs.drop ds.length)

private def timeComponent (cs : List Char) : Option (Nat × List Char) :=
  timeNumber (timeTrim cs) 2

private def timePunctuation (cs : List Char) (c : Char) : Option (List Char) := do
  let x :: rest := timeTrim cs | none
  if x == c then some rest else none

private def timeOffset (cs : List Char) : Option Int := do
  let cs := timeTrim cs
  if cs.head? == some 'Z' || cs.head? == some 'z' then
    if (timeTrim cs.tail).isEmpty then return 0 else none
  else if (String.ofList (cs.take 3)).toLower == "utc" then
    if (timeTrim (cs.drop 3)).isEmpty then return 0 else none
  else
    let sign :: rest := cs | none
    unless ['+', '-', '−'].contains sign do none
    let (hours, rest') ← timeNumber rest 2
    unless rest.length - rest'.length == 2 && hours < 24 do none
    let rest := rest'.dropWhile fun c => c == ':' || timeSpace c
    let (minutes, tail) ← timeNumber rest 2
    unless rest.length - tail.length == 2 && minutes < 60 && (timeTrim tail).isEmpty do none
    let offset : Int := .ofNat (hours * 3600 + minutes * 60)
    return if sign == '+' then offset else -offset

/-- Days from 1970-01-01 to a date of the Gregorian calendar, counted in eras of 400 years from March. -/
def daysSinceEpoch (year : Int) (month day : Nat) : Int :=
  let y := if month ≤ 2 then year - 1 else year
  let yearOfEra := y.emod 400
  let dayOfYear := (153 * ((month + 9) % 12) + 2) / 5 + day - 1
  y.ediv 400 * 146097 + yearOfEra * 365 + yearOfEra.ediv 4 - yearOfEra.ediv 100 + dayOfYear - 719468

/-- Milliseconds since 1970 for a time in Chrono 0.4.42's relaxed FromStr grammar and local/UTC date
ranges; what is below a millisecond is cut. See format/parse.rs and scan.rs at that version; this
parser adds no date or JSON dependency. -/
def timestampMillis (input : String) : Option Int := do
  let chars := timeTrim input.toList
  let signed := ['+', '-'].contains (chars.headD ' ')
  let negative := chars.head? == some '-'
  let (year, rest) ← timeNumber (if signed then chars.tail else chars)
    (if signed then chars.length else 4)
  -- Chrono's signed scanner first checks the positive magnitude as i64.
  if year > 9223372036854775807 then none else do
    let year : Int := if negative then -(.ofNat year) else .ofNat year
    unless -262143 ≤ year && year ≤ 262142 do none
    let rest ← timePunctuation rest '-'
    let (month, rest) ← timeComponent rest
    let rest ← timePunctuation rest '-'
    let (day, rest) ← timeComponent rest
    let separator :: rest := rest | none
    unless ['T', 't', ' '].contains separator do none
    let (hour, rest) ← timeComponent rest
    let rest ← timePunctuation rest ':'
    let (minute, rest) ← timeComponent rest
    let rest ← timePunctuation rest ':'
    let (second, rest) ← timeComponent rest
    let leap := year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    let days := if month == 2 then (if leap then 29 else 28)
      else if [4, 6, 9, 11].contains month then 30 else 31
    unless 1 ≤ month && month ≤ 12 && 1 ≤ day && day ≤ days &&
        hour < 24 && minute < 60 && second ≤ 60 do none
    let (fraction, rest) ← if rest.head? == some '.' then do
      let ds := rest.tail.takeWhile fun c => '0' ≤ c && c ≤ '9'
      if ds.isEmpty then none
      else pure (← (String.ofList ((ds ++ ['0', '0']).take 3)).toNat?, rest.drop (ds.length + 1))
      else some (0, rest)
    let offset ← timeOffset rest
    -- Leap seconds are represented by second 59 plus excess nanoseconds.
    -- Offsets are below one day, so only the two endpoint dates can cross
    -- Chrono's UTC date range after conversion from a valid local date.
    let utc : Int := .ofNat (hour * 3600 + minute * 60 + min second 59) - offset
    if year == -262143 && month == 1 && day == 1 && utc < 0 then none
    else if year == 262142 && month == 12 && day == 31 && utc ≥ 86400 then none
    else some ((daysSinceEpoch year month day * 86400 + utc) * 1000 + (if second == 60 then 1000 else 0) + fraction)

end Cyberkrill.InvoiceJson
