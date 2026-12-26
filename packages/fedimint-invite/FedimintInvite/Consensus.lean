/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Hex
import Bitcoin.CompactSize
import Bitcoin.Bech32Codec
import FedimintInvite.PartError
import Init.Data.String.Lemmas
import Init.Data.List.Sort

namespace FedimintInvite

structure Guardian where
  peerId : UInt16
  url : String
  deriving Repr, DecidableEq, BEq

structure Invite where
  federationId : String
  guardians : List Guardian
  apiSecret : Option String
  deriving Repr, DecidableEq, BEq

/-- Why an invite was refused. Nothing here quotes the text, except a prefix that `message` leaves
out. -/
inductive Error where
  | truncatedBigSize (width available : Nat)
  | federationLength (length : Nat)
  | invalidHex
  | tooLong (length : Nat)
  | wrongHrp (actual : String)
  | wrongVariant
  | bech32 (error : Bitcoin.Bech32.DecodeError)
  | payload (error : PartError)
  deriving Repr, DecidableEq, BEq

def Error.message : Error → String
  | .truncatedBigSize _ _ => PartError.truncated.message
  | .federationLength _ => "the federation ID is not 32 bytes"
  | .invalidHex => "the federation ID is not hexadecimal"
  | .tooLong _ => "the invite is longer than the 1023 characters its format allows"
  | .wrongHrp _ | .bech32 .missingSeparator => "the text does not start as an invite does"
  | .wrongVariant => "the checksum is the older bech32 one, which Fedimint never writes"
  | .bech32 .checksumMismatch => "the checksum is wrong, so the text was mistyped or cut"
  | .bech32 .tooLong => "the text is longer than the 1023 characters its format allows"
  | .bech32 _ => "the text is not valid bech32m"
  | .payload .noGuardian => "it has no guardian address"
  | .payload error => error.message

open Bitcoin.CompactSize in
/-- Fedimint BigSize, big endian and minimal on write. Natural lengths cross
the reference's u64 boundary here; round-trip hypotheses bound each use. -/
def writeBigSize (n : Nat) : List UInt8 :=
  let value := n % 2 ^ 64
  if value < 253 then [UInt8.ofNat value]
  else if value ≤ 65535 then 0xfd :: (unsignedLE 2 value).reverse
  else if value ≤ 4294967295 then 0xfe :: (unsignedLE 4 value).reverse
  else 0xff :: (unsignedLE 8 value).reverse

open Bitcoin.CompactSize in
/-- Wider-than-minimal values are accepted; at most eight big-endian bytes. -/
def readBigSize : List UInt8 → Except Error (Nat × List UInt8)
  | [] => .error (.truncatedBigSize 1 0)
  | tag :: rest =>
    if tag.toNat < 253 then .ok (tag.toNat, rest)
    else
      let width := if tag.toNat = 253 then 2 else if tag.toNat = 254 then 4 else 8
      let (data, after) := rest.splitAt width
      if data.length = width then .ok (decodeLE data.reverse, after)
      else .error (.truncatedBigSize width data.length)

def stringBytes (s : String) : List UInt8 :=
  writeBigSize s.toUTF8.size ++ s.toUTF8.data.toList

def guardianData (g : Guardian) : List UInt8 :=
  stringBytes g.url ++ writeBigSize g.peerId.toNat

/-- Stable merge sort preserves wire order among equal peer ids. -/
def sortGuardians (guardians : List Guardian) : List Guardian :=
  guardians.mergeSort (fun g h => g.peerId.toNat ≤ h.peerId.toNat)

end FedimintInvite
