/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Bech32Codec
import Bitcoin.ConvertBits

namespace Lightning.Bolt12

open Bitcoin.Bech32

private def removeJoins : List Char → List Char → Bool → Option (List Char)
  | [], acc, false => some acc.reverse
  | [], _, true => none
  | c :: tail, acc, joined =>
    if c == '+' && !acc.isEmpty && !joined then removeJoins tail acc true
    else if joined && (c.isWhitespace || c.toNat == 11 || c.toNat == 12) then
      removeJoins tail acc true
    else if c.isAlpha || c.isDigit then removeJoins tail (c :: acc) false
    else none

/-- The data symbols of 65535 bytes, the largest message BOLT #1 allows. An invoice request
repeats every offer field, so a longer offer can never be used. -/
def maxDataSymbols : Nat := 104856

/-- Normalize case and the printed continuations, then check the lno prefix, length and padding. -/
def decodePayload (text : String) : Except String (List UInt8) := do
  let some chars := removeJoins text.toList [] false | throw "invalid BOLT12 continuation or character"
  if chars.any Char.isLower && chars.any Char.isUpper then throw "mixed BOLT12 case"
  match chars.map Char.toLower with
  | 'l' :: 'n' :: 'o' :: '1' :: data =>
    if data.length > maxDataSymbols then throw "BOLT12 offer is too long"
    let some symbols := data.mapM Bitcoin.Bech32.readChar | throw "invalid BOLT12 data character"
    let payload ← (convertbits5to8 symbols).mapError fun e => s!"invalid BOLT12 padding: {repr e}"
    pure payload.data.toList
  | _ => throw "expected lno1 BOLT12 offer"

structure Record where
  type : Nat
  value : List UInt8
  deriving DecidableEq

def bigEndian (bytes : List UInt8) : Nat :=
  bytes.foldl (fun acc b => 256 * acc + b.toNat) 0

private def writeBigEndian (width value : Nat) : List UInt8 :=
  (List.range width).reverse.map fun i => UInt8.ofNat (value / 256^i)

def encodeBigSize (value : Nat) : List UInt8 :=
  if value < 0xfd then [UInt8.ofNat value]
  else if value < 0x10000 then 0xfd :: writeBigEndian 2 value
  else if value < 0x100000000 then 0xfe :: writeBigEndian 4 value
  else 0xff :: writeBigEndian 8 value

/-- Measures only the bytes taken, so reading many short fields stays linear. -/
def takeExact (count : Nat) (bytes : List UInt8) : Except String (List UInt8 × List UInt8) :=
  let value := bytes.take count
  if value.length = count then .ok (value, bytes.drop count)
  else .error "truncated BOLT12 field"

private def readWide (tag : UInt8) (width : Nat) (bytes : List UInt8) :
    Except String (Nat × List UInt8) := do
  let (digits, rest) ← takeExact width bytes
  let value := bigEndian digits
  if encodeBigSize value == tag :: digits then pure (value, rest)
  else throw "non-minimal BOLT12 BigSize"

def readBigSize : List UInt8 → Except String (Nat × List UInt8)
  | [] => .error "truncated BOLT12 BigSize"
  | tag :: tail =>
    if tag < 0xfd then .ok (tag.toNat, tail)
    else if tag == 0xfd then readWide tag 2 tail
    else if tag == 0xfe then readWide tag 4 tail
    else readWide tag 8 tail

def Record.encode (record : Record) : List UInt8 :=
  encodeBigSize record.type ++ encodeBigSize record.value.length ++ record.value

def encodeRecords (records : List Record) : List UInt8 := records.flatMap Record.encode

/-- Why records with a repeated or out-of-order type are refused. -/
def orderError : String := "BOLT12 record types are not strictly increasing"

private def readRecords (previous : Option Nat) : Nat → List UInt8 → Except String (List Record)
  | _, [] => .ok []
  | 0, _ :: _ => .error "truncated BOLT12 stream"
  | fuel + 1, byte :: tail => do
    let (type, afterType) ← readBigSize (byte :: tail)
    if (previous.any (type ≤ ·)) then throw orderError
    let (size, afterSize) ← readBigSize afterType
    let (value, rest) ← takeExact size afterSize
    let records ← readRecords (some type) fuel rest
    pure (⟨type, value⟩ :: records)

def parseRecords (payload : List UInt8) : Except String (List Record) :=
  readRecords none payload.length payload

def decodeRecords (text : String) : Except String (List Record) :=
  (decodePayload text).bind parseRecords

private theorem takeExact_spec (count : Nat) (bytes value rest : List UInt8)
    (h : takeExact count bytes = .ok (value, rest)) :
    value.length = count ∧ value ++ rest = bytes := by
  unfold takeExact at h
  dsimp only at h
  split at h
  · rename_i bound
    obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Except.ok.inj h)
    exact ⟨bound, List.take_append_drop count bytes⟩
  · contradiction

private theorem readWide_spec (tag : UInt8) (width : Nat) (bytes rest : List UInt8)
    (value : Nat) (h : readWide tag width bytes = .ok (value, rest)) :
    encodeBigSize value ++ rest = tag :: bytes := by
  cases ht : takeExact width bytes with
  | error e => simp [readWide, ht, bind, Except.bind] at h
  | ok pair =>
    obtain ⟨digits, suffix⟩ := pair
    have join := (takeExact_spec _ _ _ _ ht).2
    simp only [readWide, ht, bind, Except.bind] at h
    split at h
    · rename_i eq
      obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Except.ok.inj h)
      rw [beq_iff_eq.mp eq]
      simp [join]
    · contradiction

private theorem readBigSize_spec (bytes rest : List UInt8) (value : Nat)
    (h : readBigSize bytes = .ok (value, rest)) : encodeBigSize value ++ rest = bytes := by
  cases bytes with
  | nil => simp [readBigSize] at h
  | cons tag tail =>
    simp only [readBigSize] at h
    split at h
    · rename_i small
      obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Except.ok.inj h)
      have bound : tag.toNat < 0xfd := small
      simp [encodeBigSize, bound]
    · split at h
      · exact readWide_spec _ _ _ _ _ h
      · split at h <;> exact readWide_spec _ _ _ _ _ h

private theorem readRecords_spec (fuel : Nat) (previous : Option Nat) (bytes : List UInt8)
    (records : List Record) (h : readRecords previous fuel bytes = .ok records) :
    encodeRecords records = bytes := by
  induction fuel generalizing previous bytes records with
  | zero =>
    cases bytes <;> simp_all [readRecords, encodeRecords]
  | succ fuel ih =>
    cases bytes with
    | nil => simp_all [readRecords, encodeRecords]
    | cons tag tail =>
      cases ht : readBigSize (tag :: tail) with
      | error e => simp [readRecords, ht, bind, Except.bind] at h
      | ok typePair =>
        obtain ⟨type, afterType⟩ := typePair
        by_cases ordered : previous.any (type ≤ ·)
        · simp [readRecords, ht, ordered, bind, Except.bind] at h
        · cases hs : readBigSize afterType with
          | error e => simp [readRecords, ht, ordered, hs, bind, Except.bind] at h
          | ok sizePair =>
            obtain ⟨size, afterSize⟩ := sizePair
            cases hv : takeExact size afterSize with
            | error e => simp [readRecords, ht, ordered, hs, hv, bind, Except.bind] at h
            | ok valuePair =>
              obtain ⟨value, rest⟩ := valuePair
              cases hr : readRecords (some type) fuel rest with
              | error e => simp [readRecords, ht, ordered, hs, hv, hr, bind, Except.bind] at h
              | ok suffix =>
                simp [readRecords, ht, ordered, hs, hv, hr, bind, Except.bind, pure, Except.pure] at h
                subst records
                obtain ⟨length, join⟩ := takeExact_spec _ _ _ _ hv
                change (⟨type, value⟩ : Record).encode ++ encodeRecords suffix = tag :: tail
                rw [ih _ _ _ hr]
                simp only [Record.encode, length, List.append_assoc, join,
                  readBigSize_spec _ _ _ hs, readBigSize_spec _ _ _ ht]

/-- The records returned by the offer's wire parser reproduce every normalized payload byte. -/
theorem decodeRecords_reencode (text : String) (records : List Record)
    (h : decodeRecords text = .ok records) : decodePayload text = .ok (encodeRecords records) := by
  cases hp : decodePayload text with
  | error e => simp [decodeRecords, hp, Except.bind] at h
  | ok bytes =>
    have parsed : parseRecords bytes = .ok records := by simpa [decodeRecords, hp, Except.bind] using h
    rw [readRecords_spec _ _ _ _ parsed]

end Lightning.Bolt12
