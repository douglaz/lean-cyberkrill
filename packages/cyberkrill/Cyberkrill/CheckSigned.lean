/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Psbt

/-! `onchain-check-signed`: whether what a signer returned is the transaction that was built, and
whether each signature it recognizes covers all of it. `Bitcoin.Psbt.checkSigned` decides; this module
reads the two texts and words the answer. No signature is verified. -/

namespace Cyberkrill.CheckSigned
open Lean Bitcoin Bitcoin.Psbt

/-- At most the first 64 bytes of a script as hex, with its length when it was cut. -/
private def scriptText (script : ByteArray) : String :=
  if script.isEmpty then "(empty)"
  else if script.size ≤ 64 then Hex.encode script
  else s!"{Hex.encode (script.extract 0 64)}... ({script.size} bytes)"

/-- Where two scripts part, when either is too long to be shown whole. -/
private def scriptsPart (built signed : ByteArray) : String :=
  if built.size ≤ 64 && signed.size ≤ 64 then "" else
    let same := (built.data.toList.zip signed.data.toList).takeWhile fun (a, b) => a == b
    s!"; they differ from byte {same.length}"

private def outpointText (point : OutPoint) : String :=
  s!"{Hex.encode ⟨point.txid.data.reverse⟩}:{point.index}"

def changeText : Change → String
  | .version built signed => s!"The version is {signed.toInt32} instead of {built.toInt32}"
  | .inputCount built signed => s!"The number of inputs is {signed} instead of {built}"
  | .outputCount built signed => s!"The number of outputs is {signed} instead of {built}"
  | .outpoint index built signed =>
    s!"Input {index} spends {outpointText signed} instead of {outpointText built}"
  | .sequence index built signed => s!"Input {index} has sequence {signed} instead of {built}"
  | .amount index built signed => s!"Output {index} pays {signed} sat instead of {built} sat"
  | .script index built signed =>
    s!"Output {index} pays script {scriptText signed} instead of {scriptText built}" ++
      scriptsPart built signed
  | .locktime built signed => s!"The lock time is {signed} instead of {built}"

private def hashTypeText (signature : Signature) : String :=
  let bytes := match signature with | .ecdsa bytes | .schnorr bytes => bytes
  match bytes.data.back?.getD 0 with
  | 0x02 => "NONE (0x02)" | 0x03 => "SINGLE (0x03)"
  | 0x81 => "ALL|ANYONECANPAY (0x81)" | 0x82 => "NONE|ANYONECANPAY (0x82)"
  | 0x83 => "SINGLE|ANYONECANPAY (0x83)"
  | other => "0x" ++ Hex.encode ⟨#[other]⟩

def refusalText : SignedRefusal → String
  | .changed change => "signedTransactionChanged: " ++ changeText change
  | .value index built signed =>
    s!"signedValueMismatch: Input {index} is worth {signed} sat in the signed PSBT and {built} sat in the original"
  | .notSigned => "notSigned: The second argument holds no signature this command recognizes; " ++
      "it may be the wrong file"
  | .notForAll index signature =>
    s!"signatureNotForAll: Input {index} has a signature of hash type {hashTypeText signature}, " ++
      "which lets others change the transaction; only ALL (0x01) covers all of it"

/-- Say which of the two arguments a reader refused. -/
private def named {α : Type} (name : String) (result : Except Error α) : Except Error α :=
  result.mapError fun error => .onchain s!"{error.message} ({name})"

private def readPsbt (name text : String) : Except Error Filled :=
  named name do
    let (transaction, fields) ← PsbtCli.inspect text
    return { transaction, fields }

/-- A raw transaction in hex, or else a PSBT. No text can be both: a PSBT starts with the bytes
`70736274ff`, so its Base64 starts with `cHNidP`, and `H` is not a hex digit. -/
private def readSigned (text : String) : Except Error Filled :=
  match Hex.decode (FedimintInvite.trimInput text) with
  | some bytes => match parseTransaction bytes with
    | .ok raw => .ok (.ofRaw raw)
    | .error _ => .error (.onchain
        "invalidTransaction: The signed transaction is not one whole raw transaction in hex")
  | none => readPsbt "the signed PSBT" text

private def progressText : Progress → String
  | .unsigned => "unsigned" | .partly => "partial" | .final => "final"

/-- The report on an accepted transaction. The fee comes from one file alone, the original first. -/
private def report (built signed : Filled) (inputs : List InputReport) : Json :=
  let fee := fun (file : Filled) => fee? file.transaction file.fields
  Json.mkObj [
    ("input_count", toJson inputs.length),
    ("output_count", toJson signed.transaction.outputs.size),
    ("inputs", toJson ((signed.transaction.inputs.toList.zip inputs).zipIdx.map
      fun ((input, found), index) => Json.mkObj [
        ("index", toJson index),
        ("txid", toJson (Hex.encode ⟨input.previousOutput.txid.data.reverse⟩)),
        ("vout", toJson input.previousOutput.index.toNat),
        ("status", .str (progressText found.progress)),
        ("signatures", toJson found.signatures.length),
        ("unrecognized_final_data", toJson (found.progress == Progress.final && found.signatures.isEmpty))])),
    ("all_inputs_have_signatures", toJson (inputs.all (!·.signatures.isEmpty))),
    ("signatures_verified", toJson false),
    ("fee", toJson ((fee built).or (fee signed)))]

def check (original signed : String) : Except Error String := do
  let built ← readPsbt "the original PSBT" original
  let signed ← readSigned signed
  let inputs ← (checkSigned Secp256k1.isValidDerSignature built signed).mapError
    (.onchain ∘ refusalText)
  return (report built signed inputs).pretty

end Cyberkrill.CheckSigned
