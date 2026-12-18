/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lean
import Cyberkrill.JsonText
import Cyberkrill.JsonBounds

namespace Cyberkrill.Frozenkrill
open Lean JsonText

/-- Public descriptors only; all export fields are checked before returning them. -/
structure Wallet where
  receiving : String
  change : String
  deriving BEq, Repr

def required (j : Json) (key : String) : Except String Json := j.getObjVal? key
def string (j : Json) (key : String) : Except String String := do
  (← required j key).getStr?

def u32 (j : Json) : Except String Nat := do
  let n ← j.getNat?
  if n ≤ 4294967295 then return n else throw "u32"

def optional {α : Type} (j : Json) (key : String) (check : Json → Except String α) : Except String Unit := do
  match j.getObjVal? key with
  | .error _ | .ok .null => pure ()
  | .ok value => let _ ← check value; pure ()

def digit (c : Char) : Bool := '0' ≤ c && c ≤ '9'

-- JsonNumber can normalize an exponent-form number to an integer. Serde's
-- u32 reader still rejects that floating token, including negative zero. After validating the original
-- JSON, mask floating tokens with a type none of these schemas accepts. Quoted
-- strings and unknown fields retain their deserialization behavior.
def schemaNumbers (cs : List Char) (quoted escaped : Bool := false) : List Char :=
  match cs with
  | [] => []
  | c :: rest =>
    if quoted then
      c :: schemaNumbers rest (escaped || c != '"') (!escaped && c == '\\')
    else if c == '"' then c :: schemaNumbers rest true false
    else if h : digit c || c == '-' then
      let token := (c :: rest).takeWhile (fun c => digit c || ['-', '+', '.', 'e', 'E'].contains c)
      have accepted : (digit c || ['-', '+', '.', 'e', 'E'].contains c) = true := by
        cases hd : digit c <;> simp_all
      have : 0 < ((c :: rest).takeWhile
          (fun c => digit c || ['-', '+', '.', 'e', 'E'].contains c)).length := by
        simp only [List.takeWhile_cons, accepted, ↓reduceIte, List.length_cons, Nat.zero_lt_succ]
      let remaining := schemaNumbers ((c :: rest).drop token.length) false false
      (if token == "-0".toList || token.any (fun c => ['.', 'e', 'E'].contains c)
       then "false".toList else token) ++ remaining
    else c :: schemaNumbers rest false false
termination_by cs.length
decreasing_by all_goals simp only [List.length_cons, List.length_drop]; omega

def separator (cs : List Char) : List Char :=
  match cs with | ' ' :: rest | '-' :: rest => rest | _ => cs

-- Search left to right, retaining the first syntactic match even when its
-- numeric bounds fail. Each separator is at most one ASCII space or hyphen.
def firstMultisig : List Char → Option (List Char × List Char)
  | [] => none
  | c :: rest =>
    let cs := c :: rest
    let m := cs.takeWhile digit
    let afterM := separator (cs.drop m.length)
    let found := match afterM with
      | 'o' :: 'f' :: tail =>
        let n := (separator tail).takeWhile digit
        if m.isEmpty || n.isEmpty then none else some (m, n)
      | _ => none
    found.orElse fun _ => firstMultisig rest

/-- Decimal digits read onto `acc`; any other character refuses the whole run. -/
def digitsNatAux (acc : Nat) : List Char → Option Nat
  | [] => some acc
  | c :: rest => if digit c then digitsNatAux (acc * 10 + (c.toNat - '0'.toNat)) rest else none

/-- A nonempty run of decimal digits as a number; anything else is refused. -/
def digitsNat : List Char → Option Nat
  | [] => none
  | c :: rest => if digit c then digitsNatAux (c.toNat - '0'.toNat) rest else none

def singlesig (value : String) : Except String Bool := do
  let value := value.toLower
  if value == "singlesig" then return true
  let some (m, n) := firstMultisig value.toList | throw "sigtype"
  let some m := digitsNat m | throw "sigtype"
  let some n := digitsNat n | throw "sigtype"
  unless m ≤ 4294967295 && n ≤ 4294967295 && 0 < m && m ≤ n && n ≤ 15 do throw "sigtype"
  return false

def addresses (j : Json) (key : String) : Except String Unit := do
  for item in ← (← required j key).getArr? do
    -- Serde's struct visitor also accepts exactly three positional fields.
    let item ← match item with
      | .arr values => do
        unless values.size == 3 do throw "address arity"
        pure (Json.mkObj [("address", values[0]?.getD .null),
          ("derivation_path", values[1]?.getD .null), ("index", values[2]?.getD .null)])
      | _ => pure item
    let _ ← string item "address"
    optional item "derivation_path" Json.getStr?
    optional item "index" u32

/-- Every field occurrence in order, and for each string whether its UTF-16 escapes are
valid, until the selected schemas have checked them. Ignored values keep Serde's skip
behaviour: any other token counts as valid. -/
abbrev Syntax := JsonText.Syntax Bool

def parseSyntax (cs : List Char) : Option (Syntax × Rest (skip cs).length) :=
  JsonText.parseSyntax (fun token => some (validStringChars token)) (fun _ => some true) cs

/-- A string with a lone surrogate escape is the only value a schema refuses unread. -/
def validAtom : Syntax → Bool
  | .atom valid => valid
  | _ => true

/-- A struct: valid key escapes, no known field twice and no invalid string in a known field. -/
def checkObject (value : Syntax) (known : List String) :
    Except String (List (String × Syntax)) := do
  let .object fields validKeys := value | throw "object"
  unless validKeys do throw "field escape"
  let names := fields.map (·.1) |>.filter (known.contains ·)
  unless names.eraseDups.length == names.length do throw "duplicate field"
  unless fields.all (fun field => !known.contains field.1 || validAtom field.2) do
    throw "string escape"
  return fields

/-- An entry of an address list: three positional slots, or a struct. -/
def addressSyntax : Syntax → Bool
  | .array slots => slots.all validAtom
  | item => (checkObject item ["address", "derivation_path", "index"]).isOk

/-- The fields of the selected export schema. -/
def known (single : Bool) : List String :=
  ["wallet", "version", "sigtype", "script_type", "network",
    "receiving_addresses", "change_addresses"] ++
    (if single then ["master_fingerprint", "singlesig_xpub", "singlesig_derivation_path",
      "multisig_xpub", "multisig_derivation_path", "multisig_receiving_output_descriptor_key",
      "multisig_change_output_descriptor_key", "singlesig_receiving_output_descriptor",
      "singlesig_change_output_descriptor"] else ["receiving_output_descriptor", "change_output_descriptor"])

def checkSyntax (text : String) (single : Bool) : Except String Unit := do
  let some (root, rest) := parseSyntax text.toList | throw "syntax"
  unless (skip rest.1).isEmpty do throw "trailing data"
  let fields ← checkObject root (known single)
  unless fields.all (fun field =>
      !(field.1 == "receiving_addresses" || field.1 == "change_addresses") ||
        match field.2 with
        | .array values => values.all addressSyntax
        | _ => true) do throw "address escape"

/-- The checks on an export whose text, with its floating tokens masked, `Lean.Json` has read
as `j`. A reimplementation, with no copied code, of the export detector in
https://github.com/planktonlabs/frozenkrill at c6883ec2daf9886f96106815528b7052eecaf5b4
(`frozenkrill-core/src/wallet_export.rs`) and the Reference's two deserialization schemas
(`cyberkrill-core/src/frozenkrill.rs`). -/
def parseValue (text : String) (j : Json) : Except String Wallet := do
  unless (← string j "wallet") == "frozenkrill" do throw "wallet"
  optional j "version" u32
  optional j "sigtype" Json.getStr?
  let single ← singlesig (← string j "sigtype")
  checkSyntax text single
  let _ ← u32 (← required j "version")
  for key in ["script_type", "network"] do let _ ← string j key
  addresses j "receiving_addresses"
  addresses j "change_addresses"
  if single then
    for key in ["master_fingerprint", "singlesig_xpub", "singlesig_derivation_path",
        "multisig_xpub", "multisig_derivation_path", "multisig_receiving_output_descriptor_key",
        "multisig_change_output_descriptor_key"] do let _ ← string j key
    return {
      receiving := ← string j "singlesig_receiving_output_descriptor",
      change := ← string j "singlesig_change_output_descriptor" }
  else
    return {
      receiving := ← string j "receiving_output_descriptor",
      change := ← string j "change_output_descriptor" }

def parse (text : String) : Except String Wallet := do
  let _ ← JsonBounds.parseText text
  parseValue text (← Json.parse (String.ofList (schemaNumbers text.toList)))

end Cyberkrill.Frozenkrill
