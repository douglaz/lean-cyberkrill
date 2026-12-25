/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Base64
import FedimintInvite.Base32
import FedimintInvite.Codec
import FedimintInvite.Parts

/-! # Fedimint ecash

Both formats, as Fedimint reads them: v1 is `OOBNotes` in `fedimint-mint-client/src/lib.rs`, v2 is
`ECash` in `fedimint-mintv2-client/src/ecash.rs`
(https://github.com/fedimint/fedimint @ 46f40f4fb5f33825b021f7ae2b4d04c1c0051fef, MIT).

Ecash is money: a note holds the secret key that spends it. `Decoded` therefore has no field for a
spend key, a signature or an API secret, and `PartError` carries nothing from the input.

Decoding does not show that a note is genuine or unspent. Two of Fedimint's checks are left out: that
a signature is a point on its curve and that a guardian's address is a URL. -/

namespace FedimintInvite.Ecash

inductive Version where
  | v1
  | v2
  deriving Repr, DecidableEq

/-- Notes of one denomination, in msat or in the smallest part of another unit. -/
structure Tier where
  amount : Nat
  count : Nat
  deriving Repr, DecidableEq

structure Decoded where
  version : Version
  /-- In hex. Only v1 without an invite leaves it out. -/
  federationId : Option String
  /-- The first four bytes, in hex. -/
  federationPrefix : String
  /-- Fedimint's unit number. 0 is Bitcoin. -/
  unit : Nat
  /-- In increasing order, without empty ones. -/
  tiers : List Tier
  total : Nat
  invite : Bool
  apiSecret : Bool
  /-- Parts with a number this version of the format does not define. -/
  unknownParts : Nat
  deriving Repr, DecidableEq

/-- The order of secp256k1. A spend key is a non-zero number below it. -/
def curveOrder : Nat := 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141

def validSpendKey (key : List UInt8) : Bool :=
  let n := key.foldl (fun n byte => n * 256 + byte.toNat) 0
  0 < n && n < curveOrder

/-- A v1 note is a 48-byte signature and a 32-byte spend key. -/
def skipNotes : Nat → List UInt8 → Except PartError (List UInt8)
  | 0, bytes => .ok bytes
  | n + 1, bytes =>
    match takeBytes 80 bytes with
    | .error e => .error e
    | .ok (note, rest) =>
      if validSpendKey (note.drop 48) then skipNotes n rest else .error .spendKey

def readTier (last : Option Nat) (bytes : List UInt8) :
    Except PartError (Tier × List UInt8) := do
  let (amount, rest) ← readMinimal bytes
  if last.any (amount ≤ ·) then .error .denominationOrder
  else do
    let (count, rest) ← readMinimal rest
    let rest ← skipNotes count rest
    return (⟨amount, count⟩, rest)

def readTiers : Nat → Option Nat → List UInt8 → Array Tier → Except PartError (List Tier)
  | 0, _, bytes, acc => if bytes = [] then .ok acc.toList else .error .trailing
  | n + 1, last, bytes, acc =>
    match readTier last bytes with
    | .error e => .error e
    | .ok (tier, rest) => readTiers n (some tier.amount) rest (acc.push tier)

def parseTiers (bytes : List UInt8) : Except PartError (List Tier) := do
  let (n, rest) ← readMinimal bytes
  readTiers n none rest #[]

/-- The sum over the notes, refused when there are none or when it does not fit in 64 bits. -/
def tally (tiers : List Tier) : Except PartError Nat :=
  let total := (tiers.map fun tier => tier.amount * tier.count).sum
  if (tiers.map (·.count)).sum = 0 then .error .noNotes
  else if total < 2 ^ 64 then .ok total
  else .error .amountRange

def readExactly (n : Nat) (data : List UInt8) : Except PartError (List UInt8) :=
  if data.length = n then .ok data else .error .length

def skipGuardians : Nat → List UInt8 → Except PartError (List UInt8)
  | 0, bytes => .ok bytes
  | n + 1, bytes =>
    match (do let (_, rest) ← readPeer bytes; readText rest) with
    | .error e => .error e
    | .ok (_, rest) => skipGuardians n rest

/-- An invite inside ecash: how many guardians it lists, and its federation ID. -/
def readInvite (data : List UInt8) : Except PartError (Nat × List UInt8) := do
  let (guardians, rest) ← readMinimal data
  let rest ← skipGuardians guardians rest
  return (guardians, ← readExactly 32 rest)

def hex (bytes : List UInt8) : String := Bitcoin.Hex.encode ⟨bytes.toArray⟩

def first (missing : PartError) {α : Type} : List α → Except PartError α
  | [] => .error missing
  | value :: _ => .ok value

/-- The federation a v1 payload names: its ID when there is an invite, and the first four bytes. -/
def federationV1 : Option (List UInt8) → Option (Nat × List UInt8) →
    Except PartError (Option (List UInt8) × List UInt8)
  | none, none => .error .noFederation
  | some fourBytes, none => .ok (none, fourBytes)
  | fourBytes, some (guardians, id) =>
    if guardians = 0 then .error .noGuardian
    else if fourBytes.all (· = id.take 4) then .ok (some id, id.take 4)
    else .error .federationMismatch

/-- Every part is checked, but as in Fedimint only the first of each kind counts. -/
def decodeV1 (parts : List RawPart) : Except PartError Decoded := do
  let notes ← (dataOf 0 parts).mapM parseTiers
  let prefixes ← (dataOf 1 parts).mapM (readExactly 4)
  let invites ← (dataOf 2 parts).mapM readInvite
  let secrets ← (dataOf 3 parts).mapM readSecret
  let tiers ← first .noNotes notes
  let (id, fourBytes) ← federationV1 prefixes.head? invites.head?
  let total ← tally tiers
  return { version := .v1, federationId := id.map hex, federationPrefix := hex fourBytes, unit := 0,
           tiers := tiers.filter (·.count ≠ 0), total, invite := !invites.isEmpty,
           apiSecret := !secrets.isEmpty, unknownParts := parts.countP (3 < ·.variant) }

/-- A v2 note is worth a power of two: its exponent, a 32-byte spend key, a 48-byte signature. -/
def readNoteV2 (data : List UInt8) : Except PartError Nat := do
  let note ← readExactly 81 data
  let exponent := (note.headD 0).toNat
  if 64 ≤ exponent then .error .denominationRange
  else if validSpendKey ((note.drop 1).take 32) then .ok exponent
  else .error .spendKey

def readUnit (data : List UInt8) : Except PartError Nat := do
  let (unit, rest) ← readMinimal data
  if rest = [] then .ok unit else .error .trailing

def tiersOf (exponents : List Nat) : List Tier :=
  (List.range 64).map (fun exponent => ⟨2 ^ exponent, exponents.count exponent⟩)

/-- Fedimint's own reader leaves the last three rules to its caller: that a federation is named, that
there is a note, and that a usable invite is for that federation. -/
def decodeV2 (parts : List RawPart) : Except PartError Decoded := do
  let mints ← (dataOf 0 parts).mapM (readExactly 32)
  let exponents ← (dataOf 1 parts).mapM readNoteV2
  let invites ← (dataOf 2 parts).mapM readInvite
  let secrets ← (dataOf 3 parts).mapM readSecret
  let units ← (dataOf 4 parts).mapM readUnit
  let tiers := tiersOf exponents
  let total ← tally tiers
  let id ← first .noFederation mints
  let invite := invites.find? (·.1 ≠ 0)
  if invite.all (·.2 = id) then
    return { version := .v2, federationId := some (hex id), federationPrefix := hex (id.take 4),
             unit := units.headD 0, tiers := tiers.filter (·.count ≠ 0), total,
             invite := invite.isSome, apiSecret := !secrets.isEmpty,
             unknownParts := parts.countP (4 < ·.variant) }
  else .error .federationMismatch

/-- Both formats share the prefix, and nothing in the payload says which it is. Part 1 decides: four
bytes of the federation ID in v1, a whole note in v2. -/
def decodeBytes (bytes : List UInt8) : Except PartError Decoded := do
  let parts ← parseParts bytes
  if (dataOf 1 parts).any (·.length = 81) then decodeV2 parts else decodeV1 parts

/-- URL-safe or standard Base64, with padding. One text may not mix the two. -/
def decodeBase64 (chars : List Char) : Option (List UInt8) :=
  let urlSafe := chars.any fun c => c = '-' || c = '_'
  if urlSafe && chars.any (fun c => c = '+' || c = '/') then none
  else
    let standard := chars.map fun c => if c = '-' then '+' else if c = '_' then '/' else c
    (Bitcoin.Base64.decode (String.ofList standard)).map (·.data.toList)

/-- White space is dropped wherever it is, as Fedimint does for v1. Only v1 has a Base64 form. -/
def decode (input : String) : Except PartError Decoded :=
  if maxTextBytes < input.utf8ByteSize then .error .tooLong
  else
    let chars := input.toList.filter (!whiteSpace ·)
    match Base32.decodePrefixed chars with
    | some bytes => decodeBytes bytes
    | none =>
      match decodeBase64 chars with
      | some bytes => parseParts bytes >>= decodeV1
      | none => .error .encoding

end FedimintInvite.Ecash
