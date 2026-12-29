/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.SamePoint
import Bitcoin.Psbt.Inspect
import Bitcoin.Address
import FedimintInvite.Codec
import Cyberkrill.Capabilities
import Cyberkrill.Amounts
import Lean

namespace Cyberkrill.PsbtCli
open Lean Bitcoin Bitcoin.Psbt

def network (input : String) : Except Error Address.Network :=
  match input.toLower with
  | "mainnet" | "bitcoin" => .ok .mainnet
  | "testnet" => .ok .testnet
  | "signet" => .ok .signet
  | "regtest" => .ok .regtest
  | _ => .error (.offline "invalidNetwork")

private def networkText : Address.Network → String
  | .mainnet => "bitcoin" | .testnet => "testnet" | .signet => "signet" | .regtest => "regtest"

private def parseError : PsbtError → Error
  | .base64 => .offline "psbtBase64"
  | .decode _ => .offline "psbtFraming"
  | .magic => .offline "psbtMagic"
  | .duplicateKey _ => .offline "psbtDuplicateKey"
  | .duplicateBip32Point scope _ _ => .offline ("psbtDuplicatePoint:" ++ scope)
  | .trailingData => .offline "psbtTrailingData"
  | .invalidKey scope kind reason => .offline s!"psbtInvalidKey:{scope}:{kind}:{reason}"
  | .invalidValue scope kind reason => .offline s!"psbtInvalidValue:{scope}:{kind}:{reason}"
  | .unsupportedVersion _ => .offline "psbtVersion"
  | .missingField scope kind => .offline s!"psbtMissingField:{scope}:{kind}"
  | .excludedField scope kind => .offline s!"psbtExcludedField:{scope}:{kind}"
  | .mapCount => .offline "psbtMapCount"
  | .invalidUnsignedTransaction reason => .offline ("psbtTransaction:" ++ reason)

/-- Every app consumer uses this boundary, retaining the pure codec's raw keys. -/
def parse (input : String) : Except Error DecodedPsbt := do
  let psbt ← (Psbt.parseBase64 pubkeys preimageHashes (FedimintInvite.trimInput input)).mapError parseError
  let _ ← (psbt.checkBip32SamePoint pubkeys).mapError parseError
  (psbt.decode pubkeys preimageHashes).mapError parseError

private def btc (sats : Nat) : Json :=
  -- JsonNumber stores an exact decimal coefficient and exponent, never Float.
  .num ⟨Int.ofNat sats, 8⟩

/-- A signature hash type in hex, with two digits at least. -/
def hashTypeHex (type : UInt32) : String :=
  let digits := Nat.toDigits 16 type.toNat
  "0x" ++ (if digits.length < 2 then "0" else "") ++ String.ofList digits

/-- The standard name of a signature hash type, for the types that have one. -/
def hashTypeName (type : UInt32) : Option String :=
  match type.toNat with
  | 0x00 => some "DEFAULT" | 0x01 => some "ALL" | 0x02 => some "NONE" | 0x03 => some "SINGLE"
  | 0x81 => some "ALL|ANYONECANPAY" | 0x82 => some "NONE|ANYONECANPAY"
  | 0x83 => some "SINGLE|ANYONECANPAY" | _ => none

/-- A signature hash type for a message: its name, if any, and its value. -/
def hashTypeText (type : UInt32) : String :=
  ((hashTypeName type).map fun name => s!"{name} ({hashTypeHex type})").getD (hashTypeHex type)

/-- The transaction a PSBT signs, with the fields of each of its inputs. -/
def inspect (input : String) : Except Error (Transaction × List InputFields) := do
  let decoded ← parse input
  return (← decoded.unsignedTransaction.mapError parseError, decoded.inputs)

/-- Values, totals and the fee come from `Bitcoin.Psbt.Inspect`: an input has a value only
when the PSBT justifies it, the totals are exact, and the fee is absent unless every input
has a value and the inputs cover the outputs. -/
def decode (input : String) (net : Address.Network) : Except Error String := do
  let (tx, fields) ← inspect input
  let inputs := ((tx.inputs.toList.zip fields).zipIdx.map fun ((input, fields), index) =>
    Json.mkObj ([("index", toJson index),
      ("txid", toJson (Hex.encode ⟨input.previousOutput.txid.data.toList.reverse.toArray⟩)),
      ("vout", toJson input.previousOutput.index.toNat), ("sequence", toJson input.sequence.toNat)] ++
      (match inputValue? input fields with
        | some value => [("value_sats", toJson value), ("value_btc", btc value)]
        | none => []) ++
      (fields.sighashType.map fun type =>
        [("sighash_type", toJson ((hashTypeName type).getD (hashTypeHex type)))]).getD [] ++
      if fields.partialSigs.isEmpty then [] else [("signatures", toJson fields.partialSigs.length)]))
  let outputs := tx.outputs.toList.zipIdx.map fun (output, index) => Json.mkObj [
    ("index", toJson index), ("value_sats", toJson output.amount.toNat),
    ("value_btc", btc output.amount.toNat), ("script_pubkey", toJson (Hex.encode output.scriptPubKey)),
    ("address", toJson (Address.encodeScript net output.scriptPubKey).toOption)]
  return (Json.mkObj [("network", toJson (networkText net)), ("version", toJson tx.signedVersion),
    ("locktime", toJson tx.locktime.toNat), ("input_count", toJson tx.inputs.size),
    ("output_count", toJson tx.outputs.size), ("inputs", toJson inputs), ("outputs", toJson outputs),
    ("total_input_value", toJson (totalIn? tx fields)),
    ("total_output_value", toJson (totalOut tx)),
    ("fee", toJson (fee? tx fields))]).pretty

end Cyberkrill.PsbtCli
