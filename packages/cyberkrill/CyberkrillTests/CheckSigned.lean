/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import BitcoinTests.PsbtVectors
import CyberkrillTests.Support

/-! `onchain-check-signed` on the published BIP174 and BIP371 vectors, some of which are signed forms
of another, and on transactions written out here. The signatures written here have the right form and
sign nothing: the command says that it does not verify them. -/

namespace CyberkrillTests
open Lean Cyberkrill Bitcoin Bitcoin.Psbt BitcoinTests.PsbtVectors

private def bytesOf (count : Nat) (tag : UInt8) : ByteArray := ⟨Array.replicate count tag⟩
private def keyHash (tag : UInt8) : ByteArray := ⟨#[0x00, 0x14] ++ Array.replicate 20 tag⟩
private def spend (tag : UInt8) (index sequence : UInt32) : TxInput :=
  { previousOutput := ⟨bytesOf 32 tag, index⟩, sequence }
/-- A strict DER encoding of two small integers, with a hash type. -/
private def der (hashType : UInt8) : ByteArray := ⟨#[0x30, 6, 2, 1, 1, 2, 1, 1, hashType]⟩
private def built : Transaction :=
  ⟨2, #[spend 1 0 0xfffffffd, spend 2 1 0xffffffff], #[⟨5000, keyHash 5⟩, ⟨1000, keyHash 6⟩], 0⟩

private def psbt (tx : Transaction) (inputs : List KeyValueMap) : String :=
  Psbt.toBase64 {
    global := [⟨recordKey KeyType.globalUnsignedTx, serializeTransaction tx⟩]
    inputs, outputs := tx.outputs.toList.map fun _ => [] }
private def coin (sats : UInt64) (script : ByteArray) : Record :=
  ⟨recordKey KeyType.inWitnessUtxo, serializeTxOutput ⟨sats, script⟩⟩
private def raw (tx : Transaction) (witnesses : List (List ByteArray)) : String :=
  Hex.encode (serializeWitnessTransaction tx witnesses)

private def run (original signed : String) : IO (UInt32 × String × String) :=
  runCase productionServices ["onchain-check-signed", original, signed]

private def refuses (name original signed message : String) : IO Unit := do
  let (status, out, err) ← run original signed
  check s!"check-signed {name}: {err}" (status == 1 && out.isEmpty && err.startsWith message)

/-- Accepted, with these statuses, signature counts and fee, and each input's data recognized. -/
private def accepts (name original signed : String) (inputs : List (String × Nat)) (fee : Json)
    (unrecognized : Bool := false) : IO Unit := do
  let (status, out, err) ← run original signed
  check s!"check-signed {name}: {err}" (status == 0 && err.isEmpty)
  let report ← getOk "check-signed JSON" (Json.parse out)
  let field := fun (value : Json) name => (value.getObjVal? name).toOption.getD (.str "absent")
  let found := ((field report "inputs").getArr?.toOption.getD #[]).toList
  check s!"check-signed {name}: {out}"
    (found.map (fun input => (field input "status", field input "signatures")) ==
        inputs.map (fun (status, count) => (Json.str status, toJson count)) &&
      found.all (field · "unrecognized_final_data" == toJson unrecognized) &&
      field report "all_inputs_have_signatures" == toJson (inputs.all (·.2 > 0)) &&
      field report "signatures_verified" == toJson false && field report "fee" == fee)

def checkSignedPublished : IO Unit := do
  let role := fun (index : Nat) => bip174Roles[index]!.2.2
  let (creator, updater) := (role 0, role 1)
  let taproot := fun (index : Nat) => bip371Valid[index]!.2.2
  let accepted : List (String × String × String × List (String × Nat) × Json) := [
    ("BIP174 first signer", creator, role 3, [("partial", 1), ("partial", 1)], 10000),
    ("BIP174 second signer", creator, role 4, [("partial", 1), ("partial", 1)], 10000),
    ("BIP174 combiner", creator, role 5, [("partial", 2), ("partial", 2)], 10000),
    ("BIP174 finalizer", updater, role 6, [("final", 2), ("final", 2)], 10000),
    ("BIP174 extractor", updater, bip174Roles[7]!.2.1, [("final", 2), ("final", 2)], 10000),
    ("BIP174 extractor, no values", creator, bip174Roles[7]!.2.1, [("final", 2), ("final", 2)], .null),
    ("BIP371 key spend", taproot 0, taproot 1, [("partial", 1)], 3000),
    ("BIP371 script spend", taproot 3, taproot 5, [("partial", 3)], 3000)]
  for (name, original, signed, inputs, fee) in accepted do accepts name original signed inputs fee
  let refused := [("BIP174 updater", creator, updater, "notSigned:"),
    ("BIP371 another transaction", taproot 0, taproot 5, "signedTransactionChanged:")]
  for (name, original, signed, message) in refused do refuses name original signed message
  counted "check-signed on published vectors" (accepted.length + refused.length) 10

def checkSignedChanges : IO Unit := do
  let original := psbt built [[], []]
  let signed := fun (tx : Transaction) => raw tx (tx.inputs.toList.map fun _ => [der 1, bytesOf 33 2])
  accepts "the same transaction" original (signed built ++ "\n") [("final", 1), ("final", 1)] .null
  let shown := fun (tag : UInt8) => Hex.encode (bytesOf 32 tag)
  let long := ⟨5000, bytesOf 65 0x6a⟩
  let changes : List (Transaction × String) := [
    ({ built with version := 0xffffffff }, "The version is -1 instead of 2"),
    ({ built with locktime := 9 }, "The lock time is 9 instead of 0"),
    ({ built with inputs := #[spend 3 0 0xfffffffd, spend 2 1 0xffffffff] },
      s!"Input 0 spends {shown 3}:0 instead of {shown 1}:0"),
    ({ built with inputs := #[spend 1 0 0xfffffffd, spend 2 7 0xffffffff] },
      s!"Input 1 spends {shown 2}:7 instead of {shown 2}:1"),
    ({ built with inputs := built.inputs.reverse }, s!"Input 0 spends {shown 2}:1 instead of {shown 1}:0"),
    ({ built with inputs := #[spend 1 0 0xfffffffd, spend 2 1 0] }, "Input 1 has sequence 0 instead of 4294967295"),
    ({ built with inputs := built.inputs.push (spend 4 0 0) }, "The number of inputs is 3 instead of 2"),
    ({ built with outputs := #[⟨5000, keyHash 5⟩, ⟨2000, keyHash 6⟩] }, "Output 1 pays 2000 sat instead of 1000 sat"),
    ({ built with outputs := #[⟨5000, keyHash 7⟩, ⟨1000, keyHash 6⟩] },
      s!"Output 0 pays script {Hex.encode (keyHash 7)} instead of {Hex.encode (keyHash 5)}"),
    ({ built with outputs := #[long, ⟨1000, keyHash 6⟩] },
      s!"Output 0 pays script {Hex.encode (bytesOf 64 0x6a)}... (65 bytes) instead of {Hex.encode (keyHash 5)}" ++
        "; they differ from byte 0"),
    ({ built with outputs := built.outputs.pop }, "The number of outputs is 1 instead of 2")]
  for (tx, message) in changes do
    refuses message original (signed tx) s!"signedTransactionChanged: {message}\n"
  let valued := fun (sats : UInt64) records =>
    psbt built [[coin sats (keyHash 1)] ++ records, [coin 2000 (keyHash 2)]]
  let half := [⟨recordKey KeyType.inFinalScriptWitness, CompactSize.serializeWitness [der 1, bytesOf 33 2]⟩]
  accepts "one input of two" (valued 7000 []) (valued 7000 half) [("final", 1), ("unsigned", 0)] 3000
  refuses "another input value" (valued 7000 []) (valued 7001 half)
    "signedValueMismatch: Input 0 is worth 7001 sat in the signed PSBT and 7000 sat in the original"
  counted "check-signed refuses each change" (changes.length + 1) 12

/-- Signatures in final data and in a PSBT, for one input. -/
def checkSignedTypes : IO Unit := do
  let one := { built with inputs := #[spend 1 0 0] }
  let bare := psbt one [[]]
  let key := bytesOf 33 2
  let block : ByteArray := ⟨#[0xc1] ++ Array.replicate 32 7⟩
  let annex : ByteArray := ⟨#[0x50, 1]⟩
  let schnorr := bytesOf 64 9
  let legacy := fun (script : ByteArray) =>
    raw { one with inputs := #[{ one.inputs[0]! with scriptSig := script }] } [[]]
  let input := fun kind key value => psbt one [[⟨recordKey kind key, value⟩]]
  let point ← hex "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
  -- Each place a signature can stand, as a function of its hash type.
  let places : List (String × String × (UInt8 → String)) := [
    ("witness item", "final", fun t => raw one [[der t, key]]),
    ("multisig witness", "final", fun t => raw one [[⟨#[]⟩, der t, bytesOf 71 0x52]]),
    ("script push", "final", fun t => legacy (⟨#[9]⟩ ++ der t ++ ⟨#[33]⟩ ++ key)),
    ("OP_PUSHDATA1", "final", fun t => legacy (⟨#[0, 0x4c, 9]⟩ ++ der t)),
    ("OP_PUSHDATA2 after another opcode", "final", fun t => legacy (⟨#[0x61, 0x4d, 9, 0]⟩ ++ der t)),
    ("Taproot key spend", "final", fun t => raw one [[schnorr.push t]]),
    ("Taproot key spend with annex", "final", fun t => raw one [[schnorr.push t, annex]]),
    ("partial signature", "partial", fun t => input KeyType.inPartialSig point (der t)),
    ("Taproot key signature", "partial", fun t => input KeyType.inTapKeySig ⟨#[]⟩ (schnorr.push t)),
    ("Taproot script signature", "partial", fun t =>
      input KeyType.inTapScriptSig (point.extract 1 33 ++ bytesOf 32 3) (schnorr.push t))]
  for (name, status, signed) in places do
    accepts name bare (signed 1) [(status, 1)] .null
    for (hashType, text) in [((2 : UInt8), "NONE (0x02)"), (3, "SINGLE (0x03)"),
        (0x81, "ALL|ANYONECANPAY (0x81)"), (0x82, "NONE|ANYONECANPAY (0x82)"),
        (0x83, "SINGLE|ANYONECANPAY (0x83)")] do
      refuses s!"{name} of type {text}" bare (signed hashType)
        s!"signatureNotForAll: Input 0 has a signature of hash type {text},"
  refuses "an unknown type" bare (raw one [[der 0, key]]) "signatureNotForAll: Input 0 has a signature of hash type 0x00,"
  refuses "the second of two signatures" bare (raw one [[⟨#[]⟩, der 1, der 2, bytesOf 71 0x52]]) "signatureNotForAll:"
  accepts "the 64-byte form" bare (raw one [[schnorr]]) [("final", 1)] .null
  -- Final data without a signature that can be told: accepted, and said not to be recognized.
  accepts "a Taproot script spend" bare (raw one [[schnorr, bytesOf 34 0x20, block]]) [("final", 0)] .null true
  let script := fun (script : ByteArray) => psbt one [[coin 9000 script]]
  let final := fun witness =>
    (⟨recordKey KeyType.inFinalScriptWitness, CompactSize.serializeWitness witness⟩ : Record)
  -- A signature record beside such final data does not make up for it, and is checked all the same.
  let beside := fun hashType => psbt one [[final [schnorr.push 2, bytesOf 34 0x20, block],
    ⟨recordKey KeyType.inTapKeySig, schnorr.push hashType⟩]]
  accepts "a record beside a Taproot script spend" bare (beside 1) [("final", 0)] .null true
  refuses "an open record beside final data" bare (beside 2) "signatureNotForAll:"
  let program := bytesOf 32 4
  accepts "one item for a P2WSH coin" (script (⟨#[0, 32]⟩ ++ program)) (raw one [[schnorr]]) [("final", 0)] 3000 true
  accepts "one item for a Taproot coin" (script (⟨#[0x51, 32]⟩ ++ program)) (raw one [[schnorr]]) [("final", 1)] 3000
  -- The returned file cannot hide a signature by saying that the coin is of another kind.
  let hidden := fun coinScript witness => psbt one [[coin 9000 coinScript, final witness]]
  refuses "a Taproot spend called P2WSH" bare (hidden (⟨#[0, 32]⟩ ++ program) [schnorr.push 2]) "signatureNotForAll:"
  refuses "a P2WPKH spend called Taproot" bare (hidden (⟨#[0x51, 32]⟩ ++ program) [der 2, key]) "signatureNotForAll:"
  counted "check-signed places of a signature" places.length 10

/-- Where the two arguments come from, and what is said about one that cannot be read. -/
def checkSignedInputs : IO Unit := IO.FS.withTempDir fun dir => do
  let original := psbt built [[], []]
  let signed := raw built [[der 1, bytesOf 33 2], [der 1, bytesOf 33 2]]
  let (first, second, output) := ((dir / "built").toString, (dir / "signed").toString, (dir / "report").toString)
  IO.FS.writeFile first (original ++ "\n")
  IO.FS.writeFile second (signed ++ "\n")
  let binary := (dir / "binary").toString
  IO.FS.writeBinFile binary ⟨#[0x70, 0x73, 0x62, 0x74, 0xff]⟩
  let services := fun text => { productionServices with readStdin := pure text }
  let (_, expected, _) ← run original signed
  for (stdin, args) in [("", [first, second]), (original, ["-", second]), (signed, [first, "-"])] do
    let (status, out, err) ← runCase (services stdin) ("onchain-check-signed" :: args)
    check s!"check-signed reads {args}: {err}" (status == 0 && out == expected && !out.isEmpty)
  let (status, out, err) ← runCase productionServices ["onchain-check-signed", first, second, "-o", output]
  check s!"check-signed -o: {err}" (status == 0 && out.isEmpty && (← IO.FS.readFile output) == expected)
  let cases := [
    (["-", "-"], "stdinConflict:"), ([first], "invalidArguments:"), ([first, second, first], "invalidArguments:"),
    ([first, second, "-o", first], "outputIsInput:"), ([first, second, "-o", second], "outputIsInput:"),
    ([first, first, "-o", output], "notSigned:"),
    ([first, (signed.take 80).toString], "invalidTransaction:"),
    ([first, signed ++ "00"], "invalidTransaction:"),
    ([second, first], "psbtMagic: Invalid offline input (the original PSBT)"),
    ([first, "?"], "psbtBase64: Invalid offline input (the signed PSBT)"),
    ([binary, second], "inputFailure: Cannot read UTF-8 input (the original)"),
    ([first, binary], "inputFailure: Cannot read UTF-8 input (the signed transaction)")]
  for (args, error) in cases do
    let (status, out, err) ← runCase productionServices ("onchain-check-signed" :: args)
    check s!"check-signed {args} gives {error} {err}" (status == 1 && out.isEmpty && err.startsWith error &&
      (← IO.FS.readFile output) == expected && (← IO.FS.readFile first) == original ++ "\n" &&
      (← IO.FS.readFile second) == signed ++ "\n")
  let asked ← IO.mkRef false
  let services := { productionServices with readStdin := do asked.set true; return signed }
  let (_, _, err) ← runCase services ["onchain-check-signed", binary, "-"]
  check s!"check-signed names the original first: {err}" (!(← asked.get) &&
    err.startsWith "inputFailure: Cannot read UTF-8 input (the original)")
  counted "check-signed arguments" (cases.length + 5) 17

end CyberkrillTests
