/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin
import BitcoinTests.PsbtVectors

namespace BitcoinTests.PsbtTests

open Bitcoin Bitcoin.CompactSize Bitcoin.Psbt PsbtVectors

deriving instance BEq for Except

def bytes (xs : List Nat) : ByteArray := ⟨(xs.map UInt8.ofNat).toArray⟩

/-- Synthetic encodings for routing and same-point checks, not curve fixtures. -/
def compressedKey : ByteArray := bytes (2 :: List.replicate 32 17)
def hybridKey : ByteArray := bytes (6 :: (List.replicate 32 17 ++ List.replicate 32 18))

/-- Shape-only stand-in: strict SEC1 lengths/prefixes, rejecting compressed
x = 5; x-only keys reject wrong lengths and x = 5; DER rejects empty and
31-prefixed bytes. Compression accepts matching hybrids and retains x.
It makes no on-curve claim and accepts every pinned published valid vector. -/
def testCapability : PubkeyCapability where
  isValidPubkey key :=
    (key.size == 33 && (key[0]! == 2 || key[0]! == 3) &&
      key.extract 1 33 != bytes (List.replicate 31 0 ++ [5])) ||
    (key.size == 65 && key[0]! == 4)
  compressPubkey key :=
    if key.size == 33 && (key[0]! == 2 || key[0]! == 3) then some key
    else if key.size == 65 &&
        (key[0]! == 4 || key[0]!.toNat == 6 + key[64]!.toNat % 2) then
      some ((bytes [2 + key[64]!.toNat % 2]) ++ key.extract 1 33)
    else none
  isValidXOnlyPubkey key := key.size == 32 && key != bytes (List.replicate 31 0 ++ [5])
  isValidDerSignature sig := !sig.isEmpty && sig[0]! != 0x31

/-- Distinct, input-sensitive 20-byte stand-ins, available to later tests. -/
def testHashes : PreimageHashes where
  ripemd160 value := (Sha256.hash ((bytes [160]) ++ value)).extract 0 20
  hash160 value := (Sha256.hash ((bytes [192]) ++ value)).extract 0 20

private def check (name : String) (ok : Bool) : IO Unit :=
  unless ok do throw <| IO.userError s!"assertion failed: {name}"

private def getOk {ε α : Type} [Repr ε] (name : String) (x : Except ε α) : IO α :=
  match x with
  | .ok a => pure a
  | .error e => throw <| IO.userError s!"assertion failed: {name}: {repr e}"

def hex (s : String) : ByteArray := (Bitcoin.Hex.decode s).getD ByteArray.empty

private def parse := Psbt.parse testCapability testHashes
private def decode := Psbt.decode testCapability testHashes
private def parseText := Psbt.parseBase64 testCapability testHashes

private def roundTrip (name : String) (raw : String) (encoded : String) : IO Unit := do
  let p ← getOk (name ++ " parse") (parse (hex raw))
  check (name ++ " serialize") (p.serialize == hex raw)
  check (name ++ " base64 encode") (p.toBase64 == encoded)
  check (name ++ " base64 parse") (parseText encoded == .ok p)

private def invalidSet (name : String) (count : Nat) (vs : List (String × String × String)) : IO Unit := do
  check (name ++ " count") (vs.length == count)
  for i in [:vs.length] do
    let (_, raw, encoded) := vs[i]!
    check s!"{name} hex {i}" (!(parse (hex raw)).isOk)
    check s!"{name} base64 {i}" (!(parseText encoded).isOk)
  IO.println s!"{name}: {vs.length}/{count}"

private def validSet (name : String) (count : Nat) (vs : List (String × String × String)) : IO Unit := do
  check (name ++ " count") (vs.length == count)
  for i in [:vs.length] do
    let (_, raw, encoded) := vs[i]!
    roundTrip s!"{name} {i}" raw encoded
  IO.println s!"{name}: {vs.length}/{count}"

private def roles : IO Unit := do
  check "BIP174 roles count" (bip174Roles.length == 14)
  for i in [:bip174Roles.length] do
    let (_, raw, encoded) := bip174Roles[i]!
    if i == 7 then check "BIP174 roles network magic" (parse (hex raw) == .error .magic)
    else roundTrip s!"BIP174 roles {i}" raw encoded
  IO.println "BIP174 roles: 14/14"

private def validDefinition (name : String) (count : Nat)
    (vs : List (String × String × String)) : IO Unit := do
  check (name ++ " valid count") (vs.length == count)
  for i in [:vs.length] do
    let raw := hex vs[i]!.2.1
    let p ← getOk s!"{name} valid framing {i}" (decodePsbtWith globalCounts raw.data.toList)
    check s!"{name} valid bytes {i}" (p.serialize == raw)
    check s!"{name} valid WellFormed {i}" (decide p.WellFormed)
    check s!"{name} valid decode {i}" (p.decode testCapability testHashes).isOk
    check s!"{name} valid definition {i}" (decide (valid testCapability testHashes p))
  IO.println s!"{name} valid: {vs.length}/{count}"

private def locktimes : IO Unit := do
  check "BIP370 locktimes count" (bip370Locktimes.length == 10)
  for i in [:bip370Locktimes.length] do
    let (_, raw, encoded, expected) := bip370Locktimes[i]!
    let p ← getOk s!"locktime parse {i}" (parse (hex raw))
    let d ← getOk s!"locktime decode {i}" (decode p)
    check s!"locktime determine {i}"
      ((determineLocktime d.global.fallbackLocktime d.inputs).map UInt32.toNat == expected)
    check s!"locktime base64 {i}" (Base64.decode encoded == some (hex raw))
    match d.unsignedTransaction, expected with
    | .ok tx, some n => check s!"locktime transaction {i}" (tx.locktime.toNat == n)
    | .error e, none =>
      check s!"locktime incompatible {i}"
        (e == .invalidUnsignedTransaction "incompatible input locktimes")
    | _, _ => check s!"locktime transaction {i}" false
  IO.println "BIP370 locktimes: 10/10"

private def exactError (vs : List (String × String × String)) (i : Nat) (expected : PsbtError) : Bool :=
  match parse (hex vs[i]!.2.1) with
  | .error e => e == expected
  | .ok _ => false

private def base : IO Psbt := getOk "synthetic base" (parse (hex bip174Valid[0]!.2.1))

private def withInput (p : Psbt) (rs : List Record) : Psbt :=
  { p with inputs := [rs] }

private def bip32 (output : Bool) (key : ByteArray) : Record :=
  { key := recordKey (if output then KeyType.outBip32Derivation else KeyType.inBip32Derivation) key
    value := bytes [0, 0, 0, 0] }

private def withKeys (p : Psbt) (output : Bool) (keys : List ByteArray) : Psbt :=
  if output then { p with inputs := [[]], outputs := [keys.map (bip32 true), []] }
  else { p with inputs := [keys.map (bip32 false)] }

private def preimage (kind : Nat) (hash : ByteArray → ByteArray)
    (hashes : PreimageHashes := testHashes) (cases : List Bool := [true, false]) : IO Unit := do
  check s!"preimage {kind} count" (cases.length == 2)
  let p ← base
  let value := bytes [0, 1, 2, 3]
  let digest := hash value
  let key := recordKey kind digest
  for good in cases do
    let record := withInput p [{ key, value := if good then value else value.set! 0 1 }]
    let result := Psbt.parse testCapability hashes record.serialize
    if good then check s!"preimage {kind} accepted" result.isOk
    else
      check s!"preimage {kind} mismatch"
        (result == .error (.invalidValue "input" kind "preimage does not match hash"))
  IO.println s!"preimage {kind}: {cases.length}/2"

private def hybrid (output : Bool) : IO Unit := do
  let p := withKeys (← base) output [hybridKey]
  let parsed ← getOk "hybrid parse" (parse p.serialize)
  check s!"hybrid {output} raw serialization" (parsed.serialize == p.serialize)
  let d ← getOk "hybrid decode" (decode parsed)
  let keys := if output then d.outputs[0]!.bip32Derivation else d.inputs[0]!.bip32Derivation
  check s!"hybrid {output} raw decoded" (keys.map (·.1) == [hybridKey])
  IO.println s!"hybrid {output}: 2/2"

private def samePoint (output : Bool) (keys : List ByteArray) (collision : Bool) : IO Unit := do
  let p := withKeys (← base) output keys
  let parsed ← getOk "same point parse remains separate" (parse p.serialize)
  let expected := if collision then
    .error (.duplicateBip32Point (if output then "output" else "input") hybridKey compressedKey)
    else .ok ()
  check s!"same point {output}/{keys.length}" (parsed.checkBip32SamePoint testCapability == expected)
  let checked := fun (raw : Psbt) => (parseChecked testCapability testHashes raw.toBase64).map (fun _ => ())
  check "combined point check" (checked p == expected)
  if collision && !output then
    let bad := { p with outputs := [[⟨recordKey KeyType.outAmount, .empty⟩], []] }
    check "later field before point collision" (checked bad == .error (.excludedField "output" KeyType.outAmount))

private def samePointSeparate (output : Bool) : IO Unit := do
  let p ← base
  let p ← if output then
      pure { p with inputs := [[]], outputs := [[bip32 true hybridKey], [bip32 true compressedKey]] }
    else do
      -- Use a published two-input transaction so framing also remains valid.
      let two ← getOk "two input base" (parse (hex bip174Valid[1]!.2.1))
      pure { two with inputs := [[bip32 false hybridKey], [bip32 false compressedKey]] }
  let parsed ← getOk "separate maps parse" (parse p.serialize)
  check s!"same point separate {output}" (parsed.checkBip32SamePoint testCapability == .ok ())
  IO.println s!"same point separate {output}: 1/1"

/-- Every published unsigned transaction and the published network transaction
read back to their own bytes and satisfy the round-trip theorem's hypothesis.
The one exception has outputs but no inputs: its zero input count reads as the
witness marker, so the witness-aware reader refuses it. -/
private def transactions : IO Unit := do
  let published := bip174Valid ++ bip174SignerFailures ++ bip371Valid ++ bip174Roles.eraseIdx 7
  let mut ambiguous := 0
  for i in [:published.length] do
    let p ← getOk s!"transaction source {i}" (parse (hex published[i]!.2.1))
    let some value := KeyValueMap.lookup p.global (bytes [0])
      | throw <| IO.userError s!"assertion failed: transaction {i} missing"
    let tx ← getOk s!"transaction {i}" (parseTransaction value false)
    check s!"transaction {i} roundtrip" (serializeTransaction tx.transaction == value)
    let again := parseTransaction (serializeWitnessTransaction tx.transaction tx.witnesses)
    if tx.transaction.inputs.isEmpty && !tx.transaction.outputs.isEmpty then
      ambiguous := ambiguous + 1
      check s!"transaction {i} ambiguous" (match again with
        | .error e => e == .truncated
        | .ok _ => false)
    else
      let read ← getOk s!"transaction {i} witness reader" again
      check s!"transaction {i} reread" (serializeTransaction read.transaction == value)
  check "transaction sources" (published.length == 33 && ambiguous == 1)
  let network := hex bip174Roles[7]!.2.1
  let tx ← getOk "network transaction" (parseTransaction network)
  check "network transaction witnesses" (tx.witnesses.any (!·.isEmpty))
  check "network transaction roundtrip"
    (serializeWitnessTransaction tx.transaction tx.witnesses == network)
  IO.println "published transactions: 34/34"

/-- The fee each published valid vector leaves, in satoshis: inputs less outputs where every
input carries its value. Bitcoin Core 31.1's `decodepsbt` reports the same for the BIP174 and
BIP371 rows, apart from a negative fee for the row that has outputs and no inputs. -/
private def fees (name : String) (vs : List (String × String × String))
    (expected : List (Option Nat)) : IO Unit := do
  check (name ++ " fee count") (vs.length == expected.length)
  for i in [:vs.length] do
    let d ← getOk s!"{name} fee decode {i}" (parse (hex vs[i]!.2.1) >>= decode)
    let tx ← getOk s!"{name} fee transaction {i}" d.unsignedTransaction
    check s!"{name} fee {i}" (fee? tx d.inputs == expected[i]!)
  IO.println s!"{name} fees: {vs.length}/{expected.length}"

/-- The first BIP174 vector with its previous transaction made richer: re-serialized by the
library, it still parses, and the input no longer has a value. -/
private def forged : IO Unit := do
  let p ← getOk "forged base" (parse (hex bip174Valid[0]!.2.1))
  let d ← getOk "forged base decode" (decode p)
  let tx ← getOk "forged transaction" d.unsignedTransaction
  let some previous := d.inputs.head?.bind (·.nonWitnessUtxo) | check "forged previous" false
  let outputs := previous.outputs.map fun output => { output with amount := output.amount + 100000000 }
  let record := serializeTransaction { previous with outputs }
  let inputs := p.inputs.map (·.insert (recordKey KeyType.inNonWitnessUtxo) record)
  let altered := { p with inputs }
  let again ← getOk "forged decode" (parse altered.serialize >>= decode)
  check "forged previous transaction gives no value and no fee"
    (fee? tx d.inputs == some 301 && inputValues tx again.inputs == [none] &&
      totalIn? tx again.inputs == none && fee? tx again.inputs == none)
  IO.println "forged previous transaction: 1/1"

private def errorOf {α : Type} : Except PsbtError α → Option PsbtError
  | .ok _ => none
  | .error e => some e

/-- One record at a time: each supported field accepts its valid form and
refuses the named defect. These are the checks rust-bitcoin also applies. -/
private def records : IO Unit := do
  let badX := bytes (List.replicate 31 0 ++ [5])
  let goodX := bytes (List.replicate 32 17)
  let leaf := bytes (List.replicate 32 34)
  let schnorr (tail : List Nat) := bytes (List.replicate 64 51 ++ tail)
  let origin := bytes [0, 0, 0, 0]
  let input (kind : Nat) (key value : ByteArray) :=
    errorOf (decodeInput testCapability testHashes 0 [{ key := recordKey kind key, value }])
  let output (kind : Nat) (key value : ByteArray) :=
    errorOf (decodeOutput testCapability 0 [{ key := recordKey kind key, value }])
  let some unsigned := KeyValueMap.lookup (← base).global (bytes [0])
    | throw <| IO.userError "assertion failed: records base"
  let xpub (version : String) (depth : Nat) (point : ByteArray) :=
    let key := hex version ++ bytes (depth :: List.replicate 40 0) ++ point
    let p := withInput { global := [{ key := bytes [0], value := unsigned },
        { key := recordKey 1 key, value := origin }], inputs := [], outputs := [[], []] } []
    errorOf (parse p.serialize)
  let badPoint := bytes [2] ++ badX
  let none' := ByteArray.empty
  let sighash := "non-standard ECDSA sighash type"
  let tapSighash := "non-standard Taproot sighash type"
  let xonly := "invalid x-only public key"
  let cases : List (String × Option PsbtError × Option PsbtError) := [
    ("xpub", xpub "0488b21e" 0 compressedKey, none),
    ("tpub", xpub "043587cf" 0 compressedKey, none),
    ("xpub version", xpub "049d7cb2" 0 compressedKey,
      some (.invalidKey "global" 1 "invalid extended key version")),
    ("xpub depth", xpub "0488b21e" 1 compressedKey,
      some (.invalidValue "global" 1 "path length must match the extended key depth")),
    ("xpub point", xpub "0488b21e" 0 badPoint,
      some (.invalidKey "global" 1 "invalid extended key point")),
    ("partial sig", input 2 compressedKey (bytes [0x30, 1]), none),
    ("partial sig 0x83", input 2 compressedKey (bytes [0x30, 0x83]), none),
    ("partial sig sighash", input 2 compressedKey (bytes [0x30, 4]),
      some (.invalidValue "input" 2 sighash)),
    ("partial sig empty", input 2 compressedKey none',
      some (.invalidValue "input" 2 "empty ECDSA signature")),
    ("partial sig DER", input 2 compressedKey (bytes [0x31, 1]),
      some (.invalidValue "input" 2 "invalid DER signature")),
    ("tap key sig", input 19 none' (schnorr []), none),
    ("tap key sig 0x00", input 19 none' (schnorr [0]), none),
    ("tap key sig 0x83", input 19 none' (schnorr [0x83]), none),
    ("tap key sig sighash", input 19 none' (schnorr [4]),
      some (.invalidValue "input" 19 tapSighash)),
    ("tap script sig", input 20 (goodX ++ leaf) (schnorr []), none),
    ("tap script sig sighash", input 20 (goodX ++ leaf) (schnorr [4]),
      some (.invalidValue "input" 20 tapSighash)),
    ("tap script sig key", input 20 (badX ++ leaf) (schnorr []),
      some (.invalidKey "input" 20 xonly)),
    ("leaf script 0xc2", input 21 (bytes [0xc2] ++ goodX) (bytes [81, 0xc2]), none),
    ("leaf script odd", input 21 (bytes [0xc0] ++ goodX) (bytes [81, 0xc1]),
      some (.invalidValue "input" 21 "invalid leaf version")),
    ("leaf script annex", input 21 (bytes [0xc0] ++ goodX) (bytes [81, 0x50]),
      some (.invalidValue "input" 21 "invalid leaf version")),
    ("control block annex", input 21 (bytes [0x50] ++ goodX) (bytes [81, 0xc0]),
      some (.invalidKey "input" 21 "invalid control block leaf version")),
    ("control block key", input 21 (bytes [0xc0] ++ badX) (bytes [81, 0xc0]),
      some (.invalidKey "input" 21 "invalid control block internal key")),
    ("tap bip32 key", input 22 badX (bytes [0] ++ origin), some (.invalidKey "input" 22 xonly)),
    ("tap internal key", input 23 none' badX, some (.invalidValue "input" 23 xonly)),
    ("output internal key", output 5 none' badX, some (.invalidValue "output" 5 xonly)),
    ("output tap tree 0xc2", output 6 none' (bytes [0, 0xc2, 1, 81]), none),
    ("output tap tree annex", output 6 none' (bytes [0, 0x50, 1, 81]),
      some (.invalidValue "output" 6 "invalid leaf version")),
    ("output tap bip32 key", output 7 badX (bytes [0] ++ origin),
      some (.invalidKey "output" 7 xonly)),
    ("proprietary 1024", input 252 (bytes (1 :: 97 :: 0 :: List.replicate 1024 0)) none', none),
    ("proprietary 1025", input 252 (bytes (1 :: 97 :: 0 :: List.replicate 1025 0)) none',
      some (.invalidKey "input" 252 "proprietary key data exceeds 1024 bytes")),
    ("proprietary subtype", input 252 (bytes [1, 97, 0xfd, 1]) none',
      some (.invalidKey "input" 252 "malformed proprietary key"))]
  for (name, actual, expected) in cases do
    unless actual == expected do
      throw <| IO.userError s!"assertion failed: record {name}: got {repr actual}"
  for (key, error) in [([0xfd, 1], DecodeError.truncated), ([0xfd, 5, 0], .nonCanonicalCompactSize)] do
    check s!"record key type {key}" (errorOf (decodeInput testCapability testHashes 0
      [{ key := bytes key, value := none' }]) == some (.decode error))
  IO.println s!"PSBT records: {cases.length + 2}/33"

private def largeReads : IO Unit := do
  let n := 200000
  let tx : Transaction := ⟨2, #[⟨⟨⟨Array.replicate 32 0⟩, 0⟩, .empty, 0⟩], #[], 0⟩
  let witness := serializeWitnessTransaction tx [List.replicate n .empty]
  let parsed ← getOk "large witness" (parseTransaction witness)
  check "all witness items" (parsed.witnesses.head!.length == n)
  let many := { tx with outputs := Array.replicate 50000 ⟨1, .empty⟩ }
  let parsed ← getOk "many outputs" (parseTransaction (serializeTransaction many))
  check "all outputs" (parsed.transaction.outputs.size == many.outputs.size)
  let (maps, rest) ← getOk "many maps" (decodeMaps n (List.replicate n 0))
  check "all input maps" (maps.length == n && rest.isEmpty)
  let records := (List.range 30000).map fun i =>
    Record.mk (recordKey 240 ⟨(unsignedLE 4 i).toArray⟩) .empty
  let (read, rest) ← getOk "many records" (decodeMap (KeyValueMap.encode records))
  let fields ← getOk "unknown fields" (decodeInput testCapability testHashes 0 read)
  check "records in wire order" (rest.isEmpty && fields.unknown == records)
  let keys := (List.range 60000).map fun i => (⟨(2 :: unsignedLE 32 i).toArray⟩ : ByteArray)
  let origins := withKeys (← base) false keys
  check "distinct derivation points" (origins.checkBip32SamePoint testCapability).isOk
  let tree := Array.replicate 131072 (⟨#[17, 192, 0]⟩ : ByteArray)
  let leaves ← getOk "complete tree" (decodeTapTree (tree.foldl (· ++ ·) .empty))
  check "all tree leaves" (leaves.length == tree.size)
  let origin := ⟨(compactSize 20000).toArray⟩ ++ (⟨Array.replicate (32 * 20000 + 4 * 100001) 0⟩ : ByteArray)
  let source ← getOk "long origin" (decodeTapKeySource "input" 22 origin)
  check "hashes and derivation" (source.leafHashes.length == 20000 && source.source.path.length == 100000)

/-- Run in a process with an 8 MiB stack, where a walk that keeps one call per item aborts. -/
def longWalks : IO Unit := do
  let n := 1000000
  let script : ByteArray := ⟨#[2, 7, 8] ++ Array.replicate n 0x51 ++ #[0x4c, 1, 9, 3, 1]⟩
  check "a million opcodes" (dataPushes script == [hex "0708", hex "09"])
  check "a million values" (sumAll (List.replicate n (some 2)) == some (2 * n))

def run : IO Unit := do
  largeReads
  let child ← IO.Process.output {
    cmd := (← IO.appPath).toString
    args := #["--long-walks"]
    env := #[("LEAN_STACK_SIZE_KB", some "8192")] }
  check s!"long walks on a small stack: {child.stderr}" (child.exitCode == 0)
  let actions : List (String × IO Unit) := [
    ("BIP174 valid definition", validDefinition "BIP174 valid" 10 bip174Valid),
    ("BIP174 signer valid definition", validDefinition "BIP174 signer" 4 bip174SignerFailures),
    ("BIP370 valid definition", validDefinition "BIP370 valid" 14 bip370Valid),
    ("BIP371 valid definition", validDefinition "BIP371 valid" 6 bip371Valid),
    ("BIP174 invalid", invalidSet "BIP174 invalid" 20 bip174Invalid),
    ("BIP370 invalid", invalidSet "BIP370 invalid" 24 bip370Invalid),
    ("BIP371 invalid", invalidSet "BIP371 invalid" 11 bip371Invalid),
    ("BIP174 valid", validSet "BIP174 valid" 10 bip174Valid),
    ("BIP174 signer failures", validSet "BIP174 signer failures" 4 bip174SignerFailures),
    ("BIP370 valid", validSet "BIP370 valid" 14 bip370Valid),
    ("BIP371 valid", validSet "BIP371 valid" 6 bip371Valid),
    ("BIP174 fees", fees "BIP174" bip174Valid
      [some 301, none, some 301, some 90341, some 1013, some 10000, none, some 100000, some 0, none]),
    ("BIP370 fees", fees "BIP370" bip370Valid (none :: List.replicate 13 (some 141))),
    ("BIP371 fees", fees "BIP371" bip371Valid (List.replicate 6 (some 3000))),
    ("forged previous transaction", forged),
    ("BIP174 roles", roles), ("BIP370 locktimes", locktimes),
    ("transactions", transactions), ("records", records),
    ("network magic", check "network magic" (parse (hex bip174Roles[7]!.2.1) == .error .magic)),
    ("base64 syntax", check "base64 syntax" (parseText "?" == .error .base64)),
    ("invalid base64 bytes", do
      for i in [:bip174Invalid.length] do
        check s!"invalid base64 bytes {i}"
          (Base64.decode bip174Invalid[i]!.2.2 == some (hex bip174Invalid[i]!.2.1))
      IO.println "invalid base64 bytes: 20/20"),
    ("duplicate order", do
      let keys := [1, 2, 1, 2].flatMap fun k => [1, k, 0]
      check "rightmost duplicate" (decodeMap (keys ++ [0]) == .error (.duplicateKey (bytes [2])))
      check "framing before duplicates" (decodeMap keys == .error (.decode .truncated))),
    ("exact duplicate", check "exact duplicate" (exactError bip174Invalid 4 (.duplicateKey (hex "00")))),
    ("exact unsigned", check "exact unsigned" (exactError bip174Invalid 2
      (.invalidUnsignedTransaction "scriptSig must be empty"))),
    ("exact excluded", check "exact excluded" (exactError bip370Invalid 0 (.excludedField "global" 0))),
    ("exact missing", check "exact missing" (exactError bip370Invalid 14 (.missingField "global" 4))),
    ("exact signature", check "exact signature" (exactError bip371Invalid 1
      (.invalidValue "input" 19 "signature must be 64 or 65 bytes"))),
    ("exact control", check "exact control" (exactError bip371Invalid 9
      (.invalidKey "input" 21 "invalid control block size"))),
    ("sighash extra", check "sighash extra"
      (!(decodeInput testCapability testHashes 0 [⟨hex "0300", hex "01000000"⟩]).isOk)),
    ("sighash valid", check "sighash valid"
      ((decodeInput testCapability testHashes 0 [⟨hex "03", hex "01000000"⟩]).isOk)),
    ("map noncanonical", check "map noncanonical" (!(decodeMap [0xfd, 1, 0, 0, 0]).isOk)),
    ("map canonical", check "map canonical" (match decodeMap [1, 0, 0, 0] with
      | .ok (map, rest) => map == [⟨hex "00", ByteArray.empty⟩] && rest.isEmpty
      | .error _ => false)),
    ("key source", do
      let source : KeySource := { fingerprint := bytes [222, 173, 190, 239], path := [44, 0x80000000, 1] }
      check "key source" (decodeKeySource "input" 6 (encodeKeySource source) == .ok source)),
    ("tap key source", do
      let source : TapKeySource := {
        leafHashes := [bytes (List.replicate 32 17), bytes (List.replicate 32 34)]
        source := { fingerprint := bytes [222, 173, 190, 239], path := [44, 0x80000000, 1] } }
      check "tap key source" (decodeTapKeySource "input" 22 (encodeTapKeySource source) == .ok source)),
    ("tap tree", do
      let tree : List TapTreeLeaf := [{ depth := 0, leafVersion := 192, script := bytes [81] }]
      check "tap tree" (decodeTapTree (encodeTapTree tree) == .ok tree)),
    ("SHA256 preimage", preimage 11 Sha256.hash),
    ("HASH256 preimage", preimage 13 Sha256.sha256d),
    ("RIPEMD160 preimage", preimage 10 Bitcoin.ripemd160 preimageHashes [true, false]),
    ("HASH160 preimage", preimage 12 Bitcoin.hash160 preimageHashes [true, false]),
    ("hybrid input", hybrid false), ("hybrid output", hybrid true),
    ("hybrid partial", do
      let p := withInput (← base) [{ key := recordKey 2 hybridKey, value := bytes [48] }]
      check "hybrid partial rejected" (parse p.serialize == .error (.invalidKey "input" 2 "invalid public key"))),
    ("same input collision", samePoint false [hybridKey, compressedKey] true),
    ("same output collision", samePoint true [hybridKey, compressedKey] true),
    ("same input hybrid alone", samePoint false [hybridKey] false),
    ("same input compressed alone", samePoint false [compressedKey] false),
    ("same output hybrid alone", samePoint true [hybridKey] false),
    ("same output compressed alone", samePoint true [compressedKey] false),
    ("same input separate", samePointSeparate false), ("same output separate", samePointSeparate true),
    ("same invalid", do
      let p := withKeys (← base) false [bytes [2]]
      check "same invalid" (p.checkBip32SamePoint testCapability == .error (.invalidKey "input" 6 "invalid public key"))),
    ("same malformed", do
      let p := withInput (← base) [{ key := bytes [253], value := ByteArray.empty }]
      check "same malformed" (p.checkBip32SamePoint testCapability == .error (.decode .truncated))),
    ("same ignores partial", do
      let p := withInput (← base) ([hybridKey, compressedKey].map fun key =>
        { key := recordKey KeyType.inPartialSig key, value := bytes [48] })
      check "same ignores partial" (p.checkBip32SamePoint testCapability == .ok ())),
    ("same ignores global", do
      let p ← base
      let p := { p with global := [bip32 false hybridKey, bip32 false compressedKey] }
      check "same ignores global" (p.checkBip32SamePoint testCapability == .ok ())),
    ("trailing data", do
      let p ← base
      check "PSBT trailing data" (parse (p.serialize.push 0) == .error .trailingData)),
    ("surplus witness", do
      let unsigned ← match KeyValueMap.lookup (← base).global (bytes [0]) with
        | some value => getOk "surplus witness unsigned" (parseTransaction value false)
        | none => throw <| IO.userError "assertion failed: surplus witness unsigned"
      let tx := unsigned.transaction
      let witnesses := tx.inputs.toList.map (fun _ => []) ++ [[bytes [1]]]
      check "surplus witness legacy"
        (serializeWitnessTransaction tx witnesses == serializeTransaction tx))]
  for (_, action) in actions do action
  IO.println s!"PSBT checks: {actions.length}/{actions.length}"

end BitcoinTests.PsbtTests
