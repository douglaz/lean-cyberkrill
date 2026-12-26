/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Ecash

/-! # Ecash inside other text

For text that others may see, such as the name of a file. Any text the decoder accepts is found
wherever it stands (`holdsEcash_of_decode`). So is ecash that has lost its end, when a spend key
has begun before the cut.

A piece without the beginning is not found: nothing tells it from other letters and digits. Nor is
Base64 in changed letter case, which stands for other bytes. -/

namespace FedimintInvite.Ecash

/-- Whether a v1 notes part that ends too early got as far as a spend key. `left` is what the part's
length leaves for these denominations, and has to be what their notes take. Base64 text has no mark
of its own, so there the denominations must also be powers of two, as they are by default. -/
def cutTiersReachKey (base64 : Bool) : Nat → Nat → List UInt8 → Bool
  | 0, _, _ => false
  | tiers + 1, left, bytes =>
    match readMinimal bytes with
    | .error _ => false
    | .ok (amount, rest) =>
      match readMinimal rest with
      | .error _ => false
      | .ok (count, rest) =>
        let left := left - (writeBigSize amount).length - (writeBigSize count).length
        if base64 && (64 ≤ tiers || 2 ^ amount.log2 ≠ amount) then false
        else if count = 0 then cutTiersReachKey base64 tiers left rest
        else 48 < rest.length && 80 * count ≤ left &&
          if tiers = 0 then left = 80 * count else 80 * count + 2 * tiers ≤ left

/-- Whether v1 notes are complete and there is at least one. -/
def holdsNotesV1 (data : List UInt8) : Bool :=
  (parseTiers data).toOption.any (·.any (·.count ≠ 0))

/-- Whether a part of `size` bytes holds a v1 note, given those of its bytes that are there. Text after
the cut can fill the part up to its size, so a part that is all there but broken is searched too. -/
def reachesKeyV1 (base64 : Bool) (size : Nat) (data : List UInt8) : Bool :=
  (data.length = size && holdsNotesV1 data) ||
    match readMinimal data with
    | .error _ => false
    | .ok (tiers, rest) => cutTiersReachKey base64 tiers (size - (writeBigSize tiers).length) rest

/-- A part's number, its size and what follows them. -/
def readHeader (bytes : List UInt8) : Option (Nat × Nat × List UInt8) :=
  match readMinimal bytes with
  | .error _ => none
  | .ok (variant, rest) =>
    match readMinimal rest with
    | .error _ => none
    | .ok (size, rest) => some (variant, size, rest)

/-- Whether one of this many parts, the last of which may be cut, holds a note of either format. -/
def prefixedReachesKey : Nat → List UInt8 → Bool
  | 0, _ => false
  | n + 1, bytes =>
    match readHeader bytes with
    | none => false
    | some (variant, size, rest) =>
      (variant = 0 && reachesKeyV1 false size (rest.take size)) ||
      (variant = 1 && size = 81 && !(rest.drop 1).isEmpty && (rest.headD 0).toNat < 64) ||
      prefixedReachesKey n (rest.drop size)

/-- Whether this many parts are all there and one of them holds v1 notes. -/
def wholeV1 : Nat → Bool → List UInt8 → Bool
  | 0, notes, _ => notes
  | n + 1, notes, bytes =>
    match readHeader bytes with
    | none => false
    | some (variant, size, rest) =>
      if maxTextBytes < size then false
      else
        let data := rest.take size
        data.length = size && wholeV1 n (notes || (variant = 0 && holdsNotesV1 data)) (rest.drop size)

/-- Whether parts that end too early got as far as a v1 note. Only the parts v1 defines count, because
nothing marks Base64 text as ecash, and most text would pass for a list of unknown parts. -/
def cutV1 : Nat → List UInt8 → Bool
  | 0, _ => false
  | n + 1, bytes =>
    match readHeader bytes with
    | none => false
    | some (variant, size, rest) =>
      if variant = 0 then size ≤ maxTextBytes && reachesKeyV1 true size (rest.take size)
      else (if variant = 1 then size = 4 else variant ≤ 3 && size ≤ maxTextBytes) &&
        cutV1 n (rest.drop size)

/-- Whether the bytes of prefixed text begin as ecash does, up to its first spend key at least. -/
def prefixedBegins (bytes : List UInt8) : Bool :=
  match readMinimal bytes with
  | .error _ => false
  | .ok (n, rest) => prefixedReachesKey n rest

/-- The same for the bytes of Base64 text: whole ecash, or cut ecash of two to four parts. v1 needs a part
for the notes and one that names the federation. -/
def base64Begins (bytes : List UInt8) : Bool :=
  match readMinimal bytes with
  | .error _ => false
  | .ok (n, rest) => (2 ≤ n && n ≤ 4 && cutV1 n rest) || wholeV1 n false rest

/-- The bytes of prefixed text, without the prefix, up to a character it does not use. -/
def base32Bytes (chars : List Char) : List UInt8 :=
  (Base32.decodeChars (chars.takeWhile fun c => (Base32.symbolValue? c).isSome)).getD []

def searchPrefixed : List Char → Bool
  | [] => false
  | c :: rest =>
    (match Base32.stripPrefix? (c :: rest) with
      | none => false
      | some text => prefixedBegins (base32Bytes text)) || searchPrefixed rest

/-- A character's value in either Base64 alphabet. -/
def base64Value (c : Char) : Option Nat :=
  Bitcoin.Base64.value (if c = '-' then '+' else if c = '_' then '/' else c)

/-- The bytes of Base64 text up to a character it does not use, given those from the fifth
character on. -/
def base64Group (chars : List Char) (after : List UInt8) : List UInt8 :=
  match chars with
  | a :: b :: rest =>
    match base64Value a, base64Value b with
    | some x, some y =>
      UInt8.ofNat (x * 4 + y / 16) ::
        match rest.head?.bind base64Value with
        | none => []
        | some z =>
          UInt8.ofNat (y % 16 * 16 + z / 4) ::
            match rest.tail.head?.bind base64Value with
            | none => []
            | some w => UInt8.ofNat (z % 4 * 64 + w) :: after
    | _, _ => []
  | _ => []

/-- The result of a search, and the bytes of the text read from its first, second, third and fourth
character. Each text is read once from the back, so no start decodes the rest again. -/
structure Base64Search where
  found : Bool := false
  first : List UInt8 := []
  second : List UInt8 := []
  third : List UInt8 := []
  fourth : List UInt8 := []

def searchBase64 : List Char → Base64Search
  | [] => {}
  | c :: rest =>
    let later := searchBase64 rest
    let bytes := base64Group (c :: rest) later.fourth
    ⟨later.found || base64Begins bytes, bytes, later.first, later.second, later.third⟩

/-- Whether ecash begins anywhere in a text. White space is dropped, as the decoder does. For `n`
characters there are at most `n` starts in either alphabet, and each start takes at most `n` steps. -/
def holdsEcash (text : String) : Bool :=
  let chars := text.toList.filter (!whiteSpace ·)
  searchPrefixed chars || (searchBase64 chars).found

end FedimintInvite.Ecash
