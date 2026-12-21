/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Secp256k1.Arithmetic

namespace Secp256k1

namespace Der

def byte (input : ByteArray) (atByte : Nat) : Nat := (input[atByte]?.getD 0).toNat

/-- X.690 definite minimal length, relating the first length byte to the payload start. -/
def LengthAt (input : ByteArray) (offset len body : Nat) : Prop :=
  (offset < input.size ∧ byte input offset < 128 ∧
    len = byte input offset ∧ body = offset + 1) ∨
  (128 < byte input offset ∧ byte input offset < 255 ∧
    body = offset + 1 + byte input offset % 128 ∧
    body ≤ input.size ∧ byte input (offset + 1) ≠ 0 ∧
    128 ≤ len ∧ len = readBE input (offset + 1) (byte input offset % 128))

/-- X.690 INTEGER payloads are nonempty and use the fewest signed octets. -/
def MinimalInteger (input : ByteArray) (body len : Nat) : Prop :=
  0 < len ∧
    (1 < len → (byte input body ≠ 0 ∨ 128 ≤ byte input (body + 1)) ∧
                (byte input body ≠ 255 ∨ byte input (body + 1) < 128))

instance (input : ByteArray) (body len : Nat) : Decidable (MinimalInteger input body len) := by
  unfold MinimalInteger
  infer_instance

def IntegerAt (input : ByteArray) (offset next : Nat) : Prop :=
  offset < input.size ∧ byte input offset = 2 ∧
    ∃ len body, LengthAt input (offset + 1) len body ∧
      MinimalInteger input body len ∧ next = body + len ∧ next ≤ input.size

/-- A SEQUENCE occupying the entire input, with exactly two primitive INTEGERs. -/
def Signature (input : ByteArray) : Prop :=
  0 < input.size ∧ byte input 0 = 48 ∧
    ∃ len body middle, LengthAt input 1 len body ∧ body + len = input.size ∧
      IntegerAt input body middle ∧ IntegerAt input middle input.size

def readLength (input : ByteArray) (offset : Nat) : Option (Nat × Nat) :=
  let first := byte input offset
  if offset < input.size ∧ first < 128 then some (first, offset + 1)
  else
    let count := first % 128
    let body := offset + 1 + count
    if 128 < first ∧ first < 255 ∧ body ≤ input.size ∧ byte input (offset + 1) ≠ 0 then
      let len := readBE input (offset + 1) count
      if 128 ≤ len then some (len, body) else none
    else none

def readInteger (input : ByteArray) (offset : Nat) : Option Nat :=
  if offset < input.size ∧ byte input offset = 2 then
    (readLength input (offset + 1)).bind fun (len, body) =>
      let next := body + len
      if MinimalInteger input body len ∧ next ≤ input.size then some next else none
  else none

def parse (input : ByteArray) : Option Unit :=
  if 0 < input.size ∧ byte input 0 = 48 then
    (readLength input 1).bind fun (len, body) =>
      if body + len = input.size then
        (readInteger input body).bind fun middle =>
          (readInteger input middle).bind fun next =>
            if next = input.size then some () else none
      else none
  else none

end Der

/-- Strict DER encoding of two signed INTEGERs, regardless of scalar range. -/
def isValidDerSignature (sig : @& ByteArray) : Bool := (Der.parse sig).isSome

end Secp256k1
