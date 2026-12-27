/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lightning.Bolt12.Wire

namespace Lightning.Bolt12

structure Curve where
  isValidPubkey : ByteArray → Bool

inductive Introduction where
  | node (key : ByteArray)
  | channel (direction : UInt8) (shortChannelId : Nat)
  deriving DecidableEq

structure Hop where
  blindedNodeId : ByteArray
  encryptedRecipientData : ByteArray
  deriving DecidableEq

structure Path where
  firstNodeId : Introduction
  firstPathKey : ByteArray
  hops : List Hop
  deriving DecidableEq

inductive Field where
  | chains (hashes : List ByteArray)
  | metadata (data : ByteArray)
  | currency (code : String)
  | amount (value : Nat)
  | description (text : String)
  | features (bits : ByteArray)
  | absoluteExpiry (seconds : Nat)
  | paths (paths : List Path)
  | issuer (name : String)
  | quantityMax (quantity : Nat)
  | issuerId (key : ByteArray)
  | unknown (record : Record)
  deriving DecidableEq

structure Offer where
  records : List Record
  fields : List Field
  deriving DecidableEq

private def asBytes (bytes : List UInt8) : ByteArray := ⟨bytes.toArray⟩

private def point (curve : Curve) (raw : List UInt8) : Except String ByteArray := do
  let bytes := asBytes raw
  if bytes.size == 33 && (bytes[0]! == 2 || bytes[0]! == 3) && curve.isValidPubkey bytes then
    pure bytes
  else throw "invalid BOLT12 compressed point"

private def readPoint (curve : Curve) (bytes : List UInt8) :
    Except String (ByteArray × List UInt8) := do
  let (raw, rest) ← takeExact 33 bytes
  return (← point curve raw, rest)

private def readIntroduction (curve : Curve) (bytes : List UInt8) :
    Except String (Introduction × List UInt8) := do
  match bytes with
  | direction :: tail =>
    if direction == 0 || direction == 1 then
      let (scid, rest) ← takeExact 8 tail
      pure (.channel direction (bigEndian scid), rest)
    else
      let (key, rest) ← readPoint curve bytes
      pure (.node key, rest)
  | [] => throw "missing BOLT12 introduction node"

private def readHops (curve : Curve) : Nat → List UInt8 → Except String (List Hop × List UInt8)
  | 0, bytes => .ok ([], bytes)
  | count + 1, bytes => do
    let (key, afterKey) ← readPoint curve bytes
    let (length, afterLength) ← takeExact 2 afterKey
    let (data, afterData) ← takeExact (bigEndian length) afterLength
    let (hops, rest) ← readHops curve count afterData
    pure (⟨key, asBytes data⟩ :: hops, rest)

private def readPaths (curve : Curve) : Nat → List UInt8 → Except String (List Path)
  | _, [] => .ok []
  | 0, _ :: _ => .error "truncated BOLT12 paths"
  | fuel + 1, bytes@(_ :: _) => do
    let (node, afterNode) ← readIntroduction curve bytes
    let (key, afterKey) ← readPoint curve afterNode
    match afterKey with
    | count :: tail =>
      if count == 0 then throw "empty BOLT12 blinded path"
      let (hops, rest) ← readHops curve count.toNat tail
      let paths ← readPaths curve fuel rest
      pure (⟨node, key, hops⟩ :: paths)
    | [] => throw "missing BOLT12 blinded path hop count"

private def readChains : Nat → List UInt8 → Except String (List ByteArray)
  | _, [] => .ok []
  | 0, _ :: _ => .error "invalid BOLT12 chain hash length"
  | fuel + 1, bytes@(_ :: _) => do
    let (hash, rest) ← takeExact 32 bytes
    let hashes ← readChains fuel rest
    pure (asBytes hash :: hashes)

private def readTu64 (bytes : List UInt8) : Except String Nat :=
  if bytes.length > 8 || bytes.head? == some 0 then .error "invalid BOLT12 tu64"
  else .ok (bigEndian bytes)

/-- Unicode 16.0 intervals for BOLT #1's forbidden Cc, Cf, Cs, Co, Zl and Zp.
Surrogate code units are also refused by the UTF-8 decoder. -/
private def forbiddenChar (c : Char) : Bool :=
  let n := c.toNat
  ([(0, 0x1f), (0x7f, 0x9f), (0xad, 0xad), (0x600, 0x605), (0x61c, 0x61c),
    (0x6dd, 0x6dd), (0x70f, 0x70f), (0x890, 0x891), (0x8e2, 0x8e2),
    (0x180e, 0x180e), (0x200b, 0x200f), (0x2028, 0x202e), (0x2060, 0x2064),
    (0x2066, 0x206f), (0xd800, 0xf8ff), (0xfeff, 0xfeff), (0xfff9, 0xfffb),
    (0x110bd, 0x110bd), (0x110cd, 0x110cd), (0x13430, 0x1343f), (0x1bca0, 0x1bca3),
    (0x1d173, 0x1d17a), (0xe0001, 0xe0001), (0xe0020, 0xe007f),
    (0xf0000, 0xffffd), (0x100000, 0x10fffd)] : List (Nat × Nat)).any fun (lo, hi) =>
      lo ≤ n && n ≤ hi

private def readText (bytes : List UInt8) : Except String String := do
  let some text := String.fromUTF8? (asBytes bytes) | throw "invalid BOLT12 UTF-8"
  if text.toList.any forbiddenChar then throw "forbidden Unicode character in BOLT12 text"
  pure text

/-- An ISO 4217 code is three capital letters. Anything else, `msat` for one, could pass for a
unit the offer does not use. -/
private def readCurrency (bytes : List UInt8) : Except String String := do
  let code ← readText bytes
  if code.length == 3 && code.toList.all Char.isUpper then pure code
  else throw "BOLT12 currency is not an ISO 4217 code"

/-- The lowest set even feature bit. BOLT #12 assigns none to offers. -/
private def unknownEvenFeature (bytes : List UInt8) : Option Nat := do
  let (byte, index) ← bytes.reverse.zipIdx.find? fun (byte, _) => byte &&& 0x55 != 0
  let bit ← [0, 2, 4, 6].find? byte.toNat.testBit
  pure (8 * index + bit)

def inOfferRange (type : Nat) : Bool :=
  (1 ≤ type && type ≤ 79) || (1000000000 ≤ type && type ≤ 1999999999)

/-- Check the type and its wire value. -/
def parseField (curve : Curve) (record : Record) : Except String Field := do
  let bytes := record.value
  match record.type with
  | 2 =>
    if bytes.isEmpty then throw "empty BOLT12 chains"
    .chains <$> readChains (bytes.length / 32 + 1) bytes
  | 4 => pure (.metadata (asBytes bytes))
  | 6 => .currency <$> readCurrency bytes
  | 8 =>
    let amount ← readTu64 bytes
    if amount == 0 then throw "zero BOLT12 amount"
    pure (.amount amount)
  | 10 => .description <$> readText bytes
  | 12 =>
    if bytes.head? == some 0 then throw "non-minimal BOLT12 features"
    if let some bit := unknownEvenFeature bytes then throw s!"unknown even BOLT12 feature bit {bit}"
    pure (.features (asBytes bytes))
  | 14 => .absoluteExpiry <$> readTu64 bytes
  | 16 =>
    if bytes.isEmpty then throw "empty BOLT12 paths"
    .paths <$> readPaths curve bytes.length bytes
  | 18 => .issuer <$> readText bytes
  | 20 => .quantityMax <$> readTu64 bytes
  | 22 => .issuerId <$> point curve bytes
  | type =>
    if !inOfferRange type then throw s!"BOLT12 offer field {type} outside permitted ranges"
    if type % 2 == 0 then throw s!"unknown even BOLT12 offer field {type}"
    pure (.unknown record)

def hasType (records : List Record) (type : Nat) : Bool :=
  records.any fun record => record.type == type

/-- BOLT #1 says of fields that encode amounts: "milli-satoshi amounts MUST be at most
`0x1d24b2dfac520000`", which is 21 million BTC. -/
def maxMsat : Nat := 0x1d24b2dfac520000

/-- An amount is in millisatoshi unless the offer names a currency. -/
private def msatInRange (records : List Record) (fields : List Field) : Bool :=
  hasType records 6 || fields.all fun field => match field with
    | .amount value => value ≤ maxMsat
    | _ => true

/-- Whether each record's type is above the one before it, so that none is repeated. -/
def increasing : List Record → Bool
  | first :: second :: rest => first.type < second.type && increasing (second :: rest)
  | _ => true

/-- Validate the order of the records and the parsed fields, including rules that depend on which
other fields occur. `decode` reads only records in order; a direct caller may pass any. -/
def validate (curve : Curve) (records : List Record) : Except String Offer := do
  if !increasing records then throw orderError
  let fields ← records.mapM (parseField curve)
  let has := hasType records
  if has 8 && !has 10 then throw "BOLT12 amount requires a description"
  if has 6 && !has 8 then throw "BOLT12 currency requires an amount"
  if !msatInRange records fields then throw "BOLT12 amount is over 21 million BTC, the BOLT #1 limit"
  if !has 22 && !has 16 then throw "BOLT12 offer requires an issuer id or blinded paths"
  pure ⟨records, fields⟩

def decode (curve : Curve) (text : String) : Except String Offer :=
  (decodeRecords text).bind (validate curve)

private theorem msatInRange_iff (records : List Record) (fields : List Field) :
    msatInRange records fields = true ↔
      (hasType records 6 = true ∨ ∀ value, .amount value ∈ fields → value ≤ maxMsat) := by
  simp only [msatInRange, Bool.or_eq_true, List.all_eq_true]
  refine or_congr Iff.rfl ⟨fun h value mem => by simpa using h _ mem, fun h field mem => ?_⟩
  cases field <;> simp
  exact h _ mem

private theorem increasing_iff (records : List Record) :
    increasing records = true ↔ records.Pairwise (fun a b => a.type < b.type) := by
  induction records with
  | nil => simp [increasing]
  | cons first tail ih =>
    cases tail with
    | nil => simp [increasing]
    | cons second rest =>
      simp only [increasing, Bool.and_eq_true, decide_eq_true_eq, ih, List.pairwise_cons (a := first)]
      refine and_congr_left fun sorted => ⟨fun h record mem => ?_, fun h => h _ List.mem_cons_self⟩
      rcases List.mem_cons.mp mem with rfl | later
      · exact h
      · exact Nat.lt_trans h ((List.pairwise_cons.mp sorted).1 _ later)

/-- Accept exactly the records whose types strictly increase and that satisfy the per-record reader
rules, the three cross-field presence rules and the limit on a millisatoshi amount. This specifies
the actual validator: it refuses every other list, without saying which error it gives. -/
theorem validate_iff (curve : Curve) (records : List Record) (offer : Offer) :
    validate curve records = .ok offer ↔
      records.Pairwise (fun a b => a.type < b.type) ∧
      records.mapM (parseField curve) = .ok offer.fields ∧ offer.records = records ∧
      (hasType records 8 = true → hasType records 10 = true) ∧
      (hasType records 6 = true → hasType records 8 = true) ∧
      (hasType records 6 = true ∨ ∀ value, .amount value ∈ offer.fields → value ≤ maxMsat) ∧
      (hasType records 22 = true ∨ hasType records 16 = true) := by
  rw [← msatInRange_iff, ← increasing_iff]
  cases order : increasing records with
  | false => simp [validate, order, bind, Except.bind, throw, throwThe, MonadExceptOf.throw]
  | true =>
  cases hm : records.mapM (parseField curve) with
  | error e => simp [validate, order, hm, bind, Except.bind]
  | ok fields =>
    cases offer with
    | mk raw output =>
      have amount : (!(hasType records 8 && !hasType records 10)) = true ↔
          (hasType records 8 = true → hasType records 10 = true) := by
        cases hasType records 8 <;> cases hasType records 10 <;> decide
      have currency : (!(hasType records 6 && !hasType records 8)) = true ↔
          (hasType records 6 = true → hasType records 8 = true) := by
        cases hasType records 6 <;> cases hasType records 8 <;> decide
      have recipient : (!(!hasType records 22 && !hasType records 16)) = true ↔
          (hasType records 22 = true ∨ hasType records 16 = true) := by
        cases hasType records 22 <;> cases hasType records 16 <;> decide
      simp only [validate, order, hm, bind, Except.bind, Except.ok.injEq, Bool.not_eq_true'] at *
      rw [← amount, ← currency, ← recipient]
      by_cases same : fields = output
      · subst same
        cases msatInRange records fields <;>
          cases hasType records 8 && !hasType records 10 <;>
          cases hasType records 6 && !hasType records 8 <;>
          cases !hasType records 22 && !hasType records 16 <;>
          simp [Except.pure, pure, eq_comm]
      · cases msatInRange records fields <;>
          cases hasType records 8 && !hasType records 10 <;>
          cases hasType records 6 && !hasType records 8 <;>
          cases !hasType records 22 && !hasType records 16 <;>
          simp [Except.pure, pure, same]

/-- An accepted offer retains enough to re-encode the entire normalized payload,
including ignored odd fields. -/
theorem decode_reencode (curve : Curve) (text : String) (offer : Offer)
    (h : decode curve text = .ok offer) :
    decodePayload text = .ok (encodeRecords offer.records) := by
  cases hr : decodeRecords text with
  | error e => simp [decode, hr, Except.bind] at h
  | ok records =>
    have hv : validate curve records = .ok offer := by simpa [decode, hr, Except.bind] using h
    rw [(validate_iff _ _ _).mp hv |>.2.2.1]
    exact decodeRecords_reencode _ _ hr

end Lightning.Bolt12
