/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.Arithmetic

namespace Secp256k1

/-- Kept for compatibility with the former context-based binding. -/
def contextRoundTrip : IO Bool := pure true

def sec1X (key : @& ByteArray) : Nat := readBE key 1 32

def sec1Y (key : @& ByteArray) : Nat := readBE key 33 32

def sec1Tag (key : @& ByteArray) : Nat := (key[0]?.getD 0).toNat

def compressedFormat (key : @& ByteArray) : Prop :=
  key.size = 33 ∧ (sec1Tag key = 2 ∨ sec1Tag key = 3)

def uncompressedFormat (key : @& ByteArray) : Prop :=
  key.size = 65 ∧ sec1Tag key = 4

def hybridFormat (key : @& ByteArray) : Prop :=
  key.size = 65 ∧ (sec1Tag key = 6 ∨ sec1Tag key = 7) ∧ sec1Tag key % 2 = sec1Y key % 2

instance (key : ByteArray) : Decidable (compressedFormat key) := by
  unfold compressedFormat
  infer_instance

instance (key : ByteArray) : Decidable (uncompressedFormat key) := by
  unfold uncompressedFormat
  infer_instance

instance (key : ByteArray) : Decidable (hybridFormat key) := by
  unfold hybridFormat
  infer_instance

def parseUncompressed (key : @& ByteArray) : Option Affine :=
  let q : Affine := ⟨sec1X key, sec1Y key⟩
  if q.onCurve then some q else none

def parseStrict (key : @& ByteArray) : Option Affine :=
  if compressedFormat key then liftX (sec1X key) (sec1Tag key % 2)
  else if uncompressedFormat key then parseUncompressed key
  else none

/-- Accept 33-byte 02/03 and 65-byte 04 SEC1 points. -/
def isValidPubkey (key : @& ByteArray) : Bool := (parseStrict key).isSome

/-- BIP340 x-only key validation using the square-root candidate for p ≡ 3 mod 4. -/
def isValidXOnlyPubkey (key : @& ByteArray) : Bool :=
  let x := readBE key 0 32
  decide (key.size = 32 ∧ x < p ∧ rootCandidate x * rootCandidate x % p = curveRhs x)

def checkedCompressed (encoded : ByteArray) : Option ByteArray :=
  if encoded.size = 33 ∧ isValidPubkey encoded = true then some encoded else none

/-- Compress SEC1 points, including hybrid 06/07 inputs with the indicated y parity. -/
def compressPubkey (key : @& ByteArray) : Option ByteArray :=
  if compressedFormat key then checkedCompressed key
  else if uncompressedFormat key ∨ hybridFormat key then
    (parseUncompressed key).bind fun q =>
      checkedCompressed ((ByteArray.empty.push (2 + (q.y % 2).toUInt8)) ++ key.extract 1 33)
  else none

def scalarR (signature : @& ByteArray) : Nat := readBE signature 0 32

def scalarS (signature : @& ByteArray) : Nat := readBE signature 32 32

def digestScalar (hash : @& ByteArray) : Nat := readBE hash 0 32 % n

def compactInputs (hash signature : @& ByteArray) : Prop :=
  hash.size = 32 ∧ signature.size = 64 ∧
    0 < scalarR signature ∧ scalarR signature < n ∧
    0 < scalarS signature ∧ scalarS signature < n

instance (hash signature : ByteArray) : Decidable (compactInputs hash signature) := by
  unfold compactInputs
  infer_instance

def verifyPoint (hash signature : @& ByteArray) (key : Affine) (si : Nat) : Option Affine :=
  (Jacobian.jointMul (digestScalar hash * si % n) (scalarR signature * si % n) key).toAffine

/-- Verify a compact, low-S ECDSA signature against a strict SEC1 public key. -/
def verify (hash signature key : @& ByteArray) : Bool :=
  if compactInputs hash signature ∧ scalarS signature ≤ n / 2 then
    match parseStrict key with
    | none => false
    | some q =>
      let si := inverseCandidate (scalarS signature) n
      if scalarS signature * si % n = 1 then
        match verifyPoint hash signature q si with
        | none => false
        | some point => decide (point.x % n = scalarR signature)
      else false
  else false

def recoveryX (signature : @& ByteArray) (recid : UInt8) : Nat :=
  scalarR signature + if recid.toNat / 2 = 1 then n else 0

def negDigestScalar (hash : @& ByteArray) : Nat := (n - digestScalar hash) % n

theorem negDigestScalar_spec (hash : ByteArray) :
    negDigestScalar hash < n ∧ (negDigestScalar hash + digestScalar hash) % n = 0 := by
  have positive : 0 < n := by decide
  have bound : digestScalar hash < n := Nat.mod_lt _ positive
  have sum : n - digestScalar hash + digestScalar hash = n := by omega
  exact ⟨Nat.mod_lt _ positive, by rw [negDigestScalar, Nat.mod_add_mod, sum, Nat.mod_self]⟩

def recoverPoint (hash signature : @& ByteArray) (rPoint : Affine) (ri : Nat) : Option Affine :=
  (Jacobian.jointMul (negDigestScalar hash * ri % n)
    (scalarS signature * ri % n) rPoint).toAffine

def encodeCompressed (q : Affine) : ByteArray :=
  (ByteArray.empty.push (2 + (q.y % 2).toUInt8)) ++ bytes32 q.x

/-- Recover a compressed SEC1 key from a compact ECDSA signature, preserving high-S. -/
def recover (hash signature : @& ByteArray) (recid : UInt8) : Option ByteArray :=
  if compactInputs hash signature ∧ recid.toNat ≤ 3 then
    (liftX (recoveryX signature recid) (recid.toNat % 2)).bind fun rPoint =>
      let ri := inverseCandidate (scalarR signature) n
      if scalarR signature * ri % n = 1 then
        (recoverPoint hash signature rPoint ri).bind fun q =>
          checkedCompressed (encodeCompressed q)
      else none
  else none

end Secp256k1
