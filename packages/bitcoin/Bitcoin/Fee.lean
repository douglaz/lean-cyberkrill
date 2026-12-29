/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Amount
import Bitcoin.Address
import Bitcoin.CompactSize
import Bitcoin.Ripemd160

/-! Transaction weight prediction and exact fee estimation. -/
namespace Bitcoin.Fee

structure InputSize where
  scriptSig : Nat
  /-- Serialized witness, including its item count and each item's length prefix. -/
  witness : Option Nat
  deriving DecidableEq

def compactLength (n : Nat) : Nat := (CompactSize.compactSize n).length
def vectorLength (n : Nat) : Nat := compactLength n + n

private def signatureLength : Nat := 72
private def signaturePush : Nat := 1 + signatureLength

def p2wpkhSize : InputSize :=
  ⟨0, some (compactLength 2 + vectorLength signatureLength + vectorLength 33)⟩

private def multisigCount : List UInt8 → Option (Nat × List UInt8)
  | 1 :: n :: rest =>
    if 17 ≤ n.toNat && n.toNat ≤ 20 then some (n.toNat, rest) else none
  | op :: rest =>
    if 0x51 ≤ op.toNat && op.toNat ≤ 0x60 then some (op.toNat - 0x50, rest) else none
  | [] => none

private def dropKey (length : UInt8) (rest : List UInt8) : Option (List UInt8) :=
  if (length == 33 || length == 65) && length.toNat ≤ rest.length then
    some (rest.drop length.toNat)
  else none

private def keyPush : List UInt8 → Option (List UInt8)
  | 0x4c :: n :: rest | 0x4d :: n :: 0 :: rest | 0x4e :: n :: 0 :: 0 :: 0 :: rest =>
    dropKey n rest
  | n :: rest => dropKey n rest
  | [] => none

private def matchMultisigKeys (required : Nat) : Nat → Nat → List UInt8 → Bool
  | fuel, count, bytes =>
    if required ≤ count && multisigCount bytes == some (count, [0xae]) then true
    else match fuel, keyPush bytes with
      | remaining + 1, some rest => matchMultisigKeys required remaining (count + 1) rest
      | _, _ => false

private def multisigSignatures (script : ByteArray) : Option Nat := do
  let (required, rest) ← multisigCount script.data.toList
  if matchMultisigKeys required 20 0 rest then some required else none

private def pushLength (n : Nat) : Nat :=
  n + if n < 76 then 1 else if n ≤ 255 then 2 else 3

private def witnessMultisig (hash : ByteArray) (revealed : Option ByteArray) : Option Nat := do
  let script ← revealed
  if Sha256.hash script != hash then none else do
    let required ← multisigSignatures script
    return compactLength (required + 2) + vectorLength 0 +
      required * vectorLength signatureLength + vectorLength script.size

/-- Predict standard unlocking data, checking revealed scripts against their commitments.
P2PKH uses a compressed key and Taproot uses the key path with the default hash type. -/
def inputSize (scriptPubKey : ByteArray) (redeemScript witnessScript : Option ByteArray := none) :
    Option InputSize :=
  match Address.fromScript .mainnet scriptPubKey with
  | .ok (.p2pkh ..) => some ⟨signaturePush + 1 + 33, none⟩
  | .ok (.p2sh _ hash) => do
    let redeem ← redeemScript
    if hash160 redeem != hash then none else
      match Address.fromScript .mainnet redeem with
      | .ok (.witness _ 0 program) =>
        if program.size == 20 then
          some ⟨pushLength redeem.size, p2wpkhSize.witness⟩
        else (witnessMultisig program witnessScript).map (⟨pushLength redeem.size, some ·⟩)
      | _ => do
        let required ← multisigSignatures redeem
        return ⟨1 + required * signaturePush + pushLength redeem.size, none⟩
  | .ok (.witness _ 0 program) =>
    if program.size == 20 then some p2wpkhSize
    else (witnessMultisig program witnessScript).map (⟨0, some ·⟩)
  | .ok (.witness _ 1 program) =>
    if program.size == 32 then some ⟨0, some (compactLength 1 + vectorLength 64)⟩ else none
  | .ok _ => none
  | .error _ =>
    match scriptPubKey.data.toList with
    | n :: rest =>
      if dropKey n rest == some [0xac] then some ⟨signaturePush, none⟩
      else (multisigSignatures scriptPubKey).map (fun required => ⟨1 + required * signaturePush, none⟩)
    | [] => none

/-- Serialized length of a transaction without witness data. -/
def strippedSize (inputs : List InputSize) (outputScripts : List Nat) : Nat :=
  4 + compactLength inputs.length +
    (inputs.map (fun input => 32 + 4 + vectorLength input.scriptSig + 4)).sum +
    compactLength outputScripts.length +
    (outputScripts.map (fun size => 8 + vectorLength size)).sum + 4

/-- BIP141 weight, including an empty witness stack for each legacy input in a witness transaction. -/
def transactionWeight (inputs : List InputSize) (outputScripts : List Nat) : Nat :=
  4 * strippedSize inputs outputScripts +
    if inputs.any (·.witness.isSome) then
      2 + (inputs.map (fun input => input.witness.getD (compactLength 0))).sum
    else 0

/-- Predict P2WPKH_MAX inputs and 22-byte output scripts, including count prefixes. -/
def estimateWeight (inputs outputs : Nat) : Nat :=
  let cs := fun n => (Bitcoin.CompactSize.compactSize n).length
  let scriptLength := 0
  let signatureLength := 72
  let publicKeyLength := 33
  let outputScriptLength := 22
  let scriptSize := scriptLength + cs scriptLength
  let witnessSize := signatureLength + cs signatureLength +
    publicKeyLength + cs publicKeyLength + cs 2
  let inputWeight := inputs * (4 * scriptSize + witnessSize + 4 * (32 + 4 + 4))
  let nonInputSize := 4 + cs inputs + cs outputs +
    outputs * (8 + outputScriptLength + cs outputScriptLength) + 4
  4 * nonInputSize + inputWeight + (if inputs > 0 then 2 else 0)

/-- Whole virtual bytes, rounding weight upward. -/
def vbytes (weight : Nat) : Nat := (weight + 3) / 4

/-- Whole-satoshi fee at a rate in msat/vB, rounded half up. The arithmetic is exact at every size. -/
def estimateFee (weight : Nat) (rate : Bitcoin.Amount) : Bitcoin.Amount :=
  Bitcoin.Amount.ofSats ((vbytes weight * rate.msat + 500) / 1000)

/-- Bitcoin Core's default ceiling on a fee rate, 0.10 BTC per 1000 virtual bytes, in satoshis
per virtual byte. -/
def ceilingRate : Nat := 10000

/-- Whether a fee in satoshis is above the ceiling for a transaction with this many inputs and
outputs, at its predicted size. -/
def aboveCeiling (feeSats inputs outputs : Nat) : Bool :=
  feeSats > ceilingRate * vbytes (estimateWeight inputs outputs)

/-- The least a spendable output may pay, in satoshis, for a node with Bitcoin Core's default settings to
pass its transaction on: 3 sat for each virtual byte of the output and of the input that would spend it. -/
def dustLimit (scriptPubKey : ByteArray) : Nat :=
  let input := match Address.fromScript .mainnet scriptPubKey with
    | .ok (.witness ..) => 67
    | _ => 148
  3 * (8 + vectorLength scriptPubKey.size + input)

end Bitcoin.Fee
