/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

/-! # Multipath descriptors

BIP 389 lets one descriptor stand for several: branch `i` takes element `i` of every `<a;b;...>`
selector in it. `Descriptor.branches` is the only place where the commands expand them. It reads the
selectors alone, so Core must check the original text before a branch is used: a replacement can
turn a selector in the wrong place into a valid descriptor. -/

namespace Cyberkrill.Descriptor

/-- The addresses of a ranged descriptor that every command looks at, first and last index. A coin
that one command puts at one of them is found by all the others. -/
def window : Nat × Nat := (0, 1000)

inductive Error where
  | selector
  | lengths
  | changeBranch
  deriving BEq, Repr

def Error.message : Error → String
  | .selector => "invalidSelector: Expected each descriptor selector as <a;b>, with two or more path numbers"
  | .lengths => "selectorLengths: Every selector of a descriptor needs the same number of path numbers"
  | .changeBranch => "noChangeBranch: Only a descriptor with two branches says where change goes"

/-- A descriptor without its checksum: the text before the first selector, then each selector's
elements with the text that follows it. -/
structure Parts where
  head : List Char
  selectors : List (List (List Char) × List Char)

/-- The descriptor of one branch: element `i` in place of every selector. -/
def Parts.branch (parts : Parts) (i : Nat) : List Char :=
  parts.head ++ parts.selectors.flatMap fun (elements, text) => elements.getD i [] ++ text

/-- Where a scan from the right stands: in plain text, or inside a selector, with the element being
read, the elements after it and what follows the selector. -/
inductive Reader where
  | text (parts : Parts)
  | selector (element : List Char) (later : List (List Char)) (after : Parts)

def step (c : Char) : Option Reader → Option Reader
  | none => none
  | some (.text parts) =>
    if c = '>' then some (.selector [] [] parts)
    else if c = '<' then none
    else some (.text { parts with head := c :: parts.head })
  | some (.selector element later after) =>
    if c = '<' then some (.text ⟨[], (element :: later, after.head) :: after.selectors⟩)
    else if c = '>' then none
    else if c = ';' then some (.selector [] (element :: later) after)
    else some (.selector (c :: element) later after)

def read (body : List Char) : Option Parts :=
  match body.foldr step (some (.text ⟨[], []⟩)) with
  | some (.text parts) => some parts
  | _ => none

/-- A path number, `h` or `'` after it when hardened. Its range is left to Core. -/
def pathNumber (element : List Char) : Bool :=
  let digits := if element.getLast?.any (fun c => c = 'h' ∨ c = '\'') then element.dropLast else element
  !digits.isEmpty && digits.all Char.isDigit

/-- The text a checksum covers. -/
def body (descriptor : String) : List Char := descriptor.toList.takeWhile (· != '#')

/-- The descriptors a descriptor stands for: itself when it has no selector, otherwise one for each
branch, without the checksum, which covers only the original. -/
def branches (descriptor : String) : Except Error (Array String) :=
  match read (body descriptor) with
  | none => .error .selector
  | some ⟨_, []⟩ => .ok #[descriptor]
  | some parts@⟨_, (first, _) :: rest⟩ =>
    if !(parts.selectors.all fun (elements, _) => elements.length ≥ 2 && elements.all pathNumber) then
      .error .selector
    else if !(rest.all fun (elements, _) => elements.length == first.length) then .error .lengths
    else .ok ((List.range first.length).map fun i => String.ofList (parts.branch i)).toArray

/-- Where change goes: the second branch of a two-branch descriptor. A descriptor without a selector
names no change branch, and there is no agreed one among three or more. -/
def changeBranch (descriptor : String) : Except Error (Option String) :=
  (branches descriptor).bind fun found =>
    if found.size = 1 then .ok none
    else if found.size = 2 then .ok found[1]?
    else .error .changeBranch

end Cyberkrill.Descriptor
