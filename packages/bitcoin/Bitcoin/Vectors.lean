/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.AddressVectors
import Bitcoin.Base58Vectors
import Bitcoin.Bech32Vectors
import Bitcoin.CoreAddressVectors
import Bitcoin.Address
import Bitcoin.AmountCli
import Bitcoin.Bip39
import Bitcoin.DecideExcept
import Bitcoin.Fee
import Bitcoin.Hex
import Bitcoin.Psbt.Proofs
import Bitcoin.Psbt.InspectProofs
import Bitcoin.Psbt.SignedProofs
import Bitcoin.Slip132
import Bitcoin.TransactionProofs

/-! # Published vectors and witnesses, checked by the kernel

Every example runs the library function itself. These are vectors, not general
theorems. They also show that each conditional theorem pinned in
`Bitcoin.ProofPin` has an input that meets its hypotheses and one that is refused. -/

namespace Bitcoin.Vectors

open scoped DecideExcept
open BitcoinTests

/-! ## CompactSize (Bitcoin serialization boundaries) -/

example : CompactSize.readCompactSize [0xfd, 0xfd, 0x00, 7] = .ok (253, [7]) := by decide
example : CompactSize.readCompactSize [0xfe, 0, 0, 1, 0] = .ok (65536, []) := by decide
example : CompactSize.readCompactSize [0xfd, 0xfc, 0x00] = .error .nonCanonicalCompactSize := by decide
example : CompactSize.readCompactSize [0xfe, 0, 0, 1] = .error .truncated := by decide

/-! ## Amounts -/

example : Amount.parseBtc "0.00000000001" = some ⟨1⟩ := by decide
example : Amount.parseBtc "20999999.9769" = some ⟨2099999997690000000⟩ := by decide
example : Amount.parseBtc "0.000000000001" = none := by decide
example : Amount.parseInput "-1sat" = .error .negative := by decide +kernel
example : Amount.parseInput "1e3" = .error .invalidNumber := by decide +kernel

/-! ## Bech32 and bech32m (BIP173, BIP350) -/

private def codec (v : Bech32.Variant) (s : String) : Bool :=
  match Bech32.decode 90 s with
  | .ok (hrp, data, variant) => variant == v && Bech32.encode hrp data v == Bech32.lower s
  | .error _ => false

example : ∀ s ∈ Bech32Vectors.bech32Valid, codec .bech32 s = true := by decide +kernel
example : ∀ s ∈ Bech32Vectors.bech32mValid, codec .bech32m s = true := by decide +kernel
example : ∀ s ∈ Bech32Vectors.bech32Invalid, (Bech32.decode 90 s).isOk = false := by decide +kernel
example : ∀ s ∈ Bech32Vectors.bech32mInvalid, (Bech32.decode 90 s).isOk = false := by decide +kernel

/-! ## Segwit addresses (BIP173, BIP350) -/

private def segwit (address script : String) : Bool :=
  let net := if (Bech32.lower address).startsWith "bc1" then .mainnet else .testnet
  match Hex.decode script with
  | none => false
  | some raw => (Address.decodeScript net address).toOption == some raw &&
      (Address.encodeScript net raw).toOption == some (Bech32.lower address)

example : ∀ v ∈ AddressVectors.bip350Valid, segwit v.1 v.2 = true := by decide +kernel
example : ∀ s ∈ AddressVectors.bip350Invalid,
    (Address.decode .mainnet s).isOk = false ∧ (Address.decode .testnet s).isOk = false := by
  decide +kernel

example : Address.validProgram 0 ⟨Array.replicate 20 0⟩ := by decide
example : ¬ Address.validProgram 0 ⟨Array.replicate 25 0⟩ := by decide

/-! ## Base58 and Base58Check (Bitcoin Core); the longer rows run in `lake test` -/

private def raw58 (hex encoded : String) : Bool :=
  (Hex.decode hex).any fun raw =>
    Base58.base58Encode raw == encoded && Base58.base58Decode encoded == some raw

example : ∀ v ∈ rawVectors.extract 0 13, raw58 v.1 v.2 = true := by decide +kernel
example : Base58.base58Decode "20g" = none := by decide +kernel

example : ∀ v ∈ CoreAddressVectors.legacy.extract 0 2,
    (Address.decodeScript .mainnet v.1).map Hex.encode = .ok v.2.1 := by decide +kernel
example : Address.decode .testnet "1FsSia9rv4NeEwvJ2GvXrX7LyxYspbN2mo" = .error .networkMismatch := by
  decide +kernel
example : Address.decode .mainnet "1FsSia9rv4NeEwvJ2GvXrX7LyxYspbN2mp" =
    .error (.base58 .checksumMismatch) := by decide +kernel

/-! ## BIP39 (the published all-zero 128-bit row) -/

private def abandon (last : String) : List String := List.replicate 11 "abandon" ++ [last]

example : Bip39.entropyToMnemonic ⟨Array.replicate 16 0⟩ = .ok (abandon "about") := by decide +kernel
example : Bip39.mnemonicToEntropy (abandon "about") = .ok ⟨Array.replicate 16 0⟩ := by decide +kernel
example : Bip39.mnemonicToEntropy (abandon "abandon") = .error .badChecksum := by decide +kernel
example : Bip39.entropyToMnemonic ⟨Array.replicate 15 0⟩ = .error .badEntropyLength := by decide +kernel

/-! ## SLIP-132 (the BIP32 vector 1 master xpub)

The source and licence are in `test-data/bip32-public-vectors.json.provenance`. -/

private def xpub : String :=
  "xpub661MyMwAqRbcFtXgS5sYJABqqG9YLmC4Q1Rdap9gSE8NqtwybGhePY2gZ29ESFjqJoCu1Rupje8YtGqsefD265TMg7usUDFdp6W1EGMcet8"

example : (Slip132.decode xpub).map (·.1) = .ok .xpub := by decide +kernel
example : Slip132.convert xpub .xpub = .ok xpub := by decide +kernel
example : Slip132.convert "3QJmnh" .zpub = .error (.wrongLength 0) := by decide +kernel

/-! ## Transactions and PSBT -/

private def noCurve : Psbt.PubkeyCapability := ⟨fun _ => false, fun _ => none, fun _ => false, fun _ => false⟩
private def noHashes : Psbt.PreimageHashes := ⟨id, id⟩
private def spend : Transaction :=
  ⟨2, #[⟨⟨⟨Array.replicate 32 1⟩, 0⟩, ByteArray.empty, 0xffffffff⟩], #[⟨1000, ⟨#[0x51]⟩⟩], 0⟩
example : spend.WellFormed [[]] := by constructor <;> decide +kernel
example : ¬ spend.WellFormed [] := by
  intro h
  have count := h.witnessesLength
  simp [spend] at count

example : (parseTransaction ByteArray.empty).isOk = false := by decide +kernel

private def unsigned : Psbt.Psbt := ⟨[⟨⟨#[0]⟩, serializeTransaction spend⟩], [[]], [[]]⟩

example : Psbt.valid noCurve noHashes unsigned := by decide +kernel
example : ¬ Psbt.valid noCurve noHashes { unsigned with inputs := [] } := by decide +kernel
example : (Psbt.Psbt.parse noCurve noHashes unsigned.serialize).isOk = true := by decide +kernel
example : Psbt.Psbt.parse noCurve noHashes (unsigned.serialize.push 0) = .error .trailingData := by
  decide +kernel

/-! ## PSBT inspection: values, totals, fee and the comparison with a request

Inputs written out here. The published BIP174, BIP370 and BIP371 vectors run in `lake test`. -/

section Inspect
open Psbt

private def pay (sats : UInt64) (tag : UInt8) : TxOutput := ⟨sats, ⟨#[0x00, 0x14, tag]⟩⟩
private def funding : Transaction := ⟨2, #[], #[pay 7000 1, pay 9000 2], 0⟩
private def spending (txid : ByteArray) (index : UInt32) : TxInput := ⟨⟨txid, index⟩, ByteArray.empty, 0xffffffff⟩
private def paying (inputs : Array TxInput) (outputs : Array TxOutput) : Transaction := ⟨2, inputs, outputs, 0⟩
private def witness (output : TxOutput) : InputFields := { witnessUtxo := some output }
private def whole (output : Option TxOutput := none) : InputFields :=
  { nonWitnessUtxo := some funding, witnessUtxo := output }

-- A previous transaction counts only under its own identifier, at an index it has, and only
-- when a witness output beside it says the same.
example : inputValue? (spending funding.txid 1) whole = some 9000 ∧
    inputValue? (spending funding.txid 1) (whole (some (pay 9000 2))) = some 9000 := by decide +kernel
example : inputValue? (spending ⟨Array.replicate 32 7⟩ 1) whole = none ∧
    inputValue? (spending funding.txid 2) whole = none ∧
    inputValue? (spending funding.txid 1) (whole (some (pay 9001 2))) = none ∧
    inputValue? (spending funding.txid 1) (whole (some (pay 9000 3))) = none ∧
    inputValue? (spending funding.txid 1) {} = none := by decide +kernel

-- A fee only when every input is justified and the outputs are covered; sums do not wrap.
private def one : Transaction := paying #[spending funding.txid 0] #[pay 6000 3]
example : fee? one [whole] = some 1000 ∧ totalIn? one [whole] = some 7000 ∧ totalOut one = 6000 := by
  decide +kernel
example : fee? (paying #[spending funding.txid 0] #[pay 7001 3]) [whole] = none ∧
    fee? one [{}] = none ∧ fee? one [] = none ∧ fee? one [whole, whole] = none := by decide +kernel
example : totalIn? (paying #[spending ⟨#[]⟩ 0, spending ⟨#[]⟩ 1] #[])
      [witness (pay 18446744073709551615 1), witness (pay 2 1)] = some 18446744073709551617 ∧
    totalOut (paying #[] #[pay 18446744073709551615 1, pay 2 1]) = 18446744073709551617 := by
  decide +kernel

-- The request: two outpoints, two payments. Outputs may come in either order.
private def first : OutPoint := ⟨⟨Array.replicate 32 1⟩, 0⟩
private def second : OutPoint := ⟨⟨Array.replicate 32 2⟩, 5⟩
private def asked : Request := ⟨[first, second], [(⟨#[0x00, 0x14, 1]⟩, 5000), (⟨#[0x00, 0x14, 2]⟩, 700)]⟩
private def answer (inputs : List OutPoint) (outputs : Array TxOutput) : Transaction :=
  paying (inputs.map fun point => spending point.txid point.index).toArray outputs

example : matchesRequest .exact asked (answer [first, second] #[pay 700 2, pay 5000 1]) = true := by
  decide +kernel
example :
    let tx := answer [first, second] #[pay 700 2, pay 5000 1]
    matchesRequest .exact asked { tx with locktime := 1 } = false ∧
    matchesRequest .exact asked { tx with inputs := #[spending first.txid first.index,
      { spending second.txid second.index with sequence := 0xfffffffd }] } = false := by
  decide +kernel
-- Refused: an added output, a changed amount, a swapped script, a missing output, inputs out of
-- order, an added input.
example : ∀ tx ∈ [answer [first, second] #[pay 5000 1, pay 700 2, pay 1 9],
      answer [first, second] #[pay 5000 1, pay 701 2],
      answer [first, second] #[pay 5000 1, pay 700 9],
      answer [first, second] #[pay 5000 1],
      answer [second, first] #[pay 5000 1, pay 700 2],
      answer [first, second, second] #[pay 5000 1, pay 700 2]],
    matchesRequest .exact asked tx = false := by decide +kernel

-- Funded: the node may add an input and one output, at the position it reports.
private def change : ByteArray := ⟨#[0x00, 0x14, 9]⟩
private def funded : Transaction := answer [second, ⟨⟨#[3]⟩, 1⟩, first] #[pay 5000 1, pay 42 9, pay 700 2]
example : matchesRequest (.funded (some change) (some 1)) asked funded = true ∧
    matchesRequest (.funded none (some 1)) asked funded = true ∧
    matchesRequest (.funded (some change) none) asked (answer [first, second] #[pay 700 2, pay 5000 1]) =
      true := by decide +kernel
example : matchesRequest (.funded none (some 1)) asked { funded with locktime := 1 } = false ∧
    matchesRequest (.funded none (some 1)) asked
      { funded with inputs := funded.inputs.map fun input => { input with sequence := 0xfffffffd } } =
      true := by decide +kernel
-- Refused: another position, no position, a position past the end, change to another script,
-- a requested input left out, two added outputs.
example : matchesRequest (.funded (some change) (some 0)) asked funded = false ∧
    matchesRequest (.funded (some change) none) asked funded = false ∧
    matchesRequest (.funded (some change) (some 3)) asked funded = false ∧
    matchesRequest (.funded (some ⟨#[0x51]⟩) (some 1)) asked funded = false ∧
    matchesRequest (.funded none (some 1)) asked (answer [second] #[pay 5000 1, pay 42 9, pay 700 2]) =
      false ∧
    matchesRequest (.funded none (some 1)) asked
      (answer [first, second] #[pay 5000 1, pay 42 9, pay 700 2, pay 1 8]) = false := by decide +kernel

-- A signed transaction: accepted as built, refused for each changed field, for a signature that leaves
-- something open, and when nothing is signed. The published signed vectors run in the app's `lake test`.
private def built : Transaction := answer [first, second] #[pay 5000 1, pay 700 2]
private def anyDer (_ : ByteArray) : Bool := true
private def signedAs (tx : Transaction) (hashType : UInt8) : Filled :=
  .ofRaw ⟨tx, [[], [⟨#[0x30, hashType]⟩]]⟩
example : firstChange built built = none ∧ checkSigned anyDer ⟨built, []⟩ (signedAs built 1) =
    .ok [⟨.unsigned, [], []⟩, ⟨.final, [], [.ecdsa ⟨#[0x30, 1]⟩]⟩] := by decide +kernel
example : firstChange built { built with version := 1 } = some (.version 2 1) ∧
    firstChange built { built with locktime := 1 } = some (.locktime 0 1) ∧
    firstChange built (answer [first, first] built.outputs) = some (.outpoint 1 second first) ∧
    firstChange built (answer [first] built.outputs) = some (.inputCount 2 1) ∧
    firstChange built { built with inputs := built.inputs.map ({ · with sequence := 5 }) } =
      some (.sequence 0 0xffffffff 5) ∧
    firstChange built (answer [first, second] #[pay 5000 1, pay 701 2]) = some (.amount 1 700 701) ∧
    firstChange built (answer [first, second] #[pay 5000 9, pay 700 2]) =
      some (.script 0 ⟨#[0x00, 0x14, 1]⟩ change) ∧
    firstChange built (answer [first, second] #[pay 5000 1]) = some (.outputCount 2 1) := by
  decide +kernel
example : checkSigned anyDer ⟨built, []⟩ (signedAs built 0x81) =
      .error (.notForAll 1 (.ecdsa ⟨#[0x30, 0x81]⟩)) ∧
    checkSigned anyDer ⟨built, []⟩ ⟨built, []⟩ = .error .notSigned ∧
    checkSigned anyDer ⟨built, []⟩ (signedAs { built with locktime := 1 } 1) =
      .error (.changed (.locktime 0 1)) := by decide +kernel

end Inspect

/-! ## Fees: the largest P2WPKH spend, then a half up, just under a half, and zero -/

example : Fee.estimateWeight 1 1 = 438 ∧ Fee.vbytes 438 = 110 := by decide
example : Fee.estimateFee 438 ⟨1150⟩ = Amount.ofSats 127 := by decide
example : Fee.estimateFee 4 ⟨1499⟩ = Amount.ofSats 1 := by decide
example : Fee.estimateFee 4 ⟨500⟩ = Amount.ofSats 1 := by decide
example : Fee.estimateFee 4 ⟨499⟩ = ⟨0⟩ := by decide

-- The ceiling for one input and one output, 110 virtual bytes at 10000 sat each.
example : Fee.aboveCeiling 1100000 1 1 = false ∧ Fee.aboveCeiling 1100001 1 1 = true := by decide

/-! ## Unlocking sizes (standard script templates and BIP141 weight) -/

private def key : Array UInt8 := #[0x21, 0x02] ++ Array.replicate 32 0
private def multi : ByteArray := ⟨#[0x52] ++ key ++ key ++ key ++ #[0x53, 0xae]⟩
private def wideMulti : ByteArray :=
  ⟨#[0x52] ++ (Array.replicate 8 key).foldl (· ++ ·) #[] ++ #[0x58, 0xae]⟩
private def program20 : ByteArray := ⟨Array.replicate 20 0⟩
private def wpkh : ByteArray := Address.witnessScript 0 program20
private def wsh : ByteArray := Address.witnessScript 0
  ((Hex.decode "0aaae698d9189c7507a84f8af3221be5ee8073b73d5dda419e971cb683ea4a3a").getD ByteArray.empty)
private def p2sh (hash : String) : ByteArray := Address.p2shScript ((Hex.decode hash).getD ByteArray.empty)
private def wrapWpkh : ByteArray := p2sh "67c10d4d1092750f0d3aa4aa7152f90da1e74248"
private def wrapMulti : ByteArray := p2sh "f92297ba22740f23e1d81836f0cab1c805e92b03"
private def wrapWide : ByteArray := p2sh "2f26f53067b874bd28303d030c799a06a4e64ded"
private def wrapWsh : ByteArray := p2sh "79d0e9bac78fe66a5912abd1fbbc0af68eeb2d66"

example : Fee.inputSize ⟨key ++ #[0xac]⟩ = some ⟨73, none⟩ := by decide
example : Fee.inputSize ⟨#[0x41, 0x04] ++ Array.replicate 64 0 ++ #[0xac]⟩ =
    some ⟨73, none⟩ := by decide
example : Fee.inputSize (Address.p2pkhScript program20) = some ⟨107, none⟩ := by decide
example : Fee.inputSize wpkh = some ⟨0, some 108⟩ := by decide
example : Fee.inputSize (Address.witnessScript 1 ⟨Array.replicate 32 1⟩) =
    some ⟨0, some 66⟩ := by decide
example : Fee.inputSize multi = some ⟨147, none⟩ := by decide
example : Fee.inputSize wrapWpkh (some wpkh) = some ⟨23, some 108⟩ := by decide +kernel
example : Fee.inputSize wrapMulti (some multi) = some ⟨254, none⟩ := by decide +kernel
example : Fee.inputSize wrapWide (some wideMulti) = some ⟨425, none⟩ := by decide +kernel
example : Fee.inputSize wsh none (some multi) = some ⟨0, some 254⟩ := by decide +kernel
example : Fee.inputSize wrapWsh (some wsh) (some multi) = some ⟨35, some 254⟩ := by decide +kernel
example : Fee.inputSize wrapMulti (some wpkh) = none ∧ Fee.inputSize wrapWpkh = none ∧
    Fee.inputSize wsh none (some ⟨#[0x51] ++ key ++ #[0x51, 0xae]⟩) = none := by decide +kernel
example : Fee.inputSize (multi ++ ⟨#[0]⟩) = none ∧
    Fee.inputSize ⟨#[0x52] ++ key ++ #[0x51, 0xae]⟩ = none := by decide

-- Bitcoin Core's default dust limits: P2PKH, P2SH, P2WPKH, P2WSH and P2TR.
example : [Address.p2pkhScript program20, wrapWpkh, wpkh, wsh,
    Address.witnessScript 1 ⟨Array.replicate 32 1⟩].map Fee.dustLimit = [546, 540, 294, 330, 330] := by
  decide +kernel

example : Fee.transactionWeight [⟨107, none⟩, ⟨0, some 108⟩] [34] = 1079 := by decide
set_option maxRecDepth 2048 in
example : Fee.transactionWeight (List.replicate 253 ⟨0, none⟩) (List.replicate 253 253) =
    308716 := by decide

end Bitcoin.Vectors
