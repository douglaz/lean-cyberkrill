-- Adapted from https://github.com/febyeji/lean-miniscript @ cb9bc5f2f80987ad18b696a9c660f90f4bc1b6bd, LeanMiniscript/Bitcoin/Base64.lean L1-79; MIT, see LICENSE-miniscript
namespace Bitcoin.Base64

/-! RFC4648 section 4 Base64 with mandatory padding. Decoding is strict: the
length must be a multiple of four, only the standard alphabet is accepted,
padding may appear only at the end, and unused low bits of the final group
must be zero, which makes accepted encodings canonical.

The executable contract is exercised by RFC4648 vectors, every byte value,
and strict rejection vectors in `Base64Examples`.
-/

def alphabet : Array Char :=
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toList.toArray

def symbol (value : Nat) : Char :=
  let i := value % 64
  Char.ofNat (if i < 26 then i + 65 else if i < 52 then i + 71
    else if i < 62 then i - 4 else if i = 62 then 43 else 47)

def encodeGroup : List UInt8 → List Char
  | [a] =>
    [symbol (a.toNat / 4), symbol (a.toNat % 4 * 16), '=', '=']
  | [a, b] =>
    [symbol (a.toNat / 4), symbol (a.toNat % 4 * 16 + b.toNat / 16),
      symbol (b.toNat % 16 * 4), '=']
  | a :: b :: c :: _ =>
    [symbol (a.toNat / 4), symbol (a.toNat % 4 * 16 + b.toNat / 16),
      symbol (b.toNat % 16 * 4 + c.toNat / 64), symbol (c.toNat % 64)]
  | [] => []

/-- Groups go into an accumulator, so the traversal is tail recursive and
large inputs do not grow the call stack. -/
def encodeList (fuel : Nat) (bytes : List UInt8) : List Char :=
  go fuel bytes #[]
where
  go : Nat → List UInt8 → Array Char → List Char
    | 0, _, acc => acc.toList
    | fuel + 1, bytes, acc =>
        match bytes with
        | [] => acc.toList
        | _ => go fuel (bytes.drop 3) (acc ++ encodeGroup (bytes.take 3))

def encode (bytes : ByteArray) : String :=
  String.ofList (encodeList bytes.size bytes.data.toList)

def value (char : Char) : Option Nat :=
  let n := char.toNat
  if 65 ≤ n ∧ n ≤ 90 then some (n - 65)
  else if 97 ≤ n ∧ n ≤ 122 then some (n - 71)
  else if 48 ≤ n ∧ n ≤ 57 then some (n + 4)
  else if n = 43 then some 62
  else if n = 47 then some 63
  else none

def decodeGroup (last : Bool) : List Char → Option (List UInt8)
  | [a, b, c, d] => do
    let x ← value a
    let y ← value b
    let first := UInt8.ofNat (x * 4 + y / 16)
    if c = '=' then
      if last && d == '=' && y % 16 == 0 then some [first] else none
    else do
      let z ← value c
      let second := UInt8.ofNat (y % 16 * 16 + z / 4)
      if d = '=' then
        if last && z % 4 == 0 then some [first, second] else none
      else do
        let w ← value d
        return [first, second, UInt8.ofNat (z % 4 * 64 + w)]
  | _ => none

/-- Tail recursive, like `encodeList`. -/
def decodeList (fuel : Nat) (chars : List Char) : Option (List UInt8) :=
  go fuel chars #[]
where
  go : Nat → List Char → Array UInt8 → Option (List UInt8)
    | 0, _, _ => none
    | fuel + 1, chars, acc =>
        match chars with
        | [] => some acc.toList
        | _ =>
            let rest := chars.drop 4
            match decodeGroup rest.isEmpty (chars.take 4) with
            | none => none
            | some group => go fuel rest (acc ++ group)

def decode (text : String) : Option ByteArray := do
  let chars := text.toList
  guard (chars.length % 4 == 0)
  let bytes ← decodeList (chars.length + 1) chars
  return ⟨bytes.toArray⟩

end Bitcoin.Base64
