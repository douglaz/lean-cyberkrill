/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

import Secp256k1.DerProofs
import Secp256k1.EcdsaProofs

namespace Secp256k1

-- BIP174 one-signature PSBT, with the sighash byte, in bip-0174.mediawiki.
-- Source: https://github.com/bitcoin/bips/tree/927b6de9915c9262615a6399de51b200f81e5aa4
-- BSD-2-Clause, extracted and reformatted; see ../../bitcoin/Bitcoin/LICENSE-psbt-bips.
private def partialSignature : ByteArray := ⟨#[
  0x30, 0x43, 0x02, 0x20, 0x04, 0x24, 0xb5, 0x8e, 0xff, 0xaa, 0xa6, 0x94,
  0xe1, 0x55, 0x9e, 0xa5, 0xc9, 0x3b, 0xbf, 0xd4, 0xa8, 0x90, 0x64, 0x22,
  0x40, 0x55, 0xcd, 0xf0, 0x70, 0xb6, 0x77, 0x14, 0x69, 0x44, 0x2d, 0x07,
  0x02, 0x1f, 0x5c, 0x8e, 0xb0, 0xfe, 0xa6, 0x51, 0x6d, 0x60, 0xb8, 0xac,
  0xb3, 0x3a, 0xd6, 0x4e, 0xde, 0x60, 0xe8, 0x78, 0x5b, 0xfb, 0x3a, 0xa9,
  0x4b, 0x99, 0xbd, 0xf8, 0x61, 0x51, 0xdb, 0x9a, 0x9a, 0x01]⟩

example : isValidDerSignature (partialSignature.extract 0 69) = true := by decide +kernel
example : isValidDerSignature partialSignature = false := by decide +kernel

private def paddedInteger : ByteArray := ⟨#[0x30, 7, 2, 2, 0, 1, 2, 1, 1]⟩

example : isValidDerSignature paddedInteger = false :=
  der_refuses_integer_padding paddedInteger 7 2 2 2 4
    (Or.inl ⟨by decide, by decide, rfl, rfl⟩) (Or.inl rfl)
    (Or.inl ⟨by decide, by decide, rfl, rfl⟩) (by decide)
    (Or.inl ⟨rfl, by decide⟩)

-- BIP340 public-key indices 0 and 5, extracted and reformatted.
-- Provenance and licence: ../bip340-public-keys.json.provenance and ../LICENSE-bip340.
private def validX : ByteArray :=
  bytes32 0xf9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9

private def invalidX : ByteArray :=
  bytes32 0xeefdea4cdb677750a420fee807eacf21eb9898ae79b9768766e4faa04a2d4a34

private def compressed (x : ByteArray) : ByteArray := (ByteArray.empty.push 2) ++ x

example : isValidXOnlyPubkey validX = true := by decide +kernel
example : isValidXOnlyPubkey invalidX = false := by decide +kernel
example : isValidPubkey (compressed validX) = true := by decide +kernel
example : isValidPubkey (compressed invalidX) = false := by decide +kernel
example : compressPubkey (compressed validX) = some (compressed validX) := by decide +kernel
example : compressPubkey (compressed invalidX) = none := by decide +kernel

private def generatorUncompressed : ByteArray :=
  (ByteArray.empty.push 4) ++ bytes32 generator.x ++ bytes32 generator.y

example : compressPubkey generatorUncompressed = some (encodeCompressed generator) :=
  (compress_uncompressed_iff _ _ (by decide +kernel) rfl).mpr
    ⟨by decide +kernel, ⟨by decide +kernel, by decide +kernel, by decide +kernel⟩,
      by decide +kernel⟩

private def offCurveUncompressed : ByteArray :=
  (ByteArray.empty.push 4) ++ bytes32 0 ++ bytes32 0

example : compressPubkey offCurveUncompressed = none := by
  cases h : compressPubkey offCurveUncompressed with
  | none => rfl
  | some out =>
    exact ((show ¬(⟨sec1X offCurveUncompressed, sec1Y offCurveUncompressed⟩ : Affine).onCurve
      from by decide +kernel) ((compress_uncompressed_iff _ _ (by decide +kernel) rfl).mp h).1).elim

example : isValidPubkey generatorUncompressed = true := by decide +kernel
example : isValidPubkey (generatorUncompressed.set! 0 6) = false := by decide +kernel
example : compressPubkey (generatorUncompressed.set! 0 6) = some (encodeCompressed generator) := by
  decide +kernel
example : compressPubkey (generatorUncompressed.set! 0 7) = none := by decide +kernel

example : (Jacobian.ofAffine generator).toAffine = some generator :=
  (Jacobian.toAffine_eq_some_iff _ _).mpr
    ⟨by decide +kernel, by decide +kernel, by decide +kernel, by decide +kernel⟩

example : (⟨0, 0, 1⟩ : Jacobian).toAffine = none :=
  (Jacobian.toAffine_eq_none_iff _).mpr (by decide +kernel)

-- With z = 0 and r = s = G.x, verification computes 0G + 1G and recovery gives G.
private def witnessHash : ByteArray := bytes32 0
private def witnessSignature : ByteArray := bytes32 generator.x ++ bytes32 generator.x
private def witnessKey : ByteArray := encodeCompressed generator

example : verify witnessHash witnessSignature witnessKey = true := by decide +kernel
example : verify witnessHash (bytes32 generator.x ++ bytes32 (n - generator.x)) witnessKey =
    false := by decide +kernel
example : recover witnessHash witnessSignature 0 = some witnessKey := by decide +kernel
example : recover witnessHash witnessSignature 4 = none := by decide +kernel

end Secp256k1
