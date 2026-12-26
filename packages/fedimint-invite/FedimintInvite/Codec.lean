/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Base32
import FedimintInvite.Parts
import Bitcoin.ConvertBits

namespace FedimintInvite

/-- Rust's Unicode White_Space property, used only at the outer boundary. -/
def whiteSpace (c : Char) : Bool :=
  let n := c.toNat
  (9 ≤ n && n ≤ 13) || n == 32 || n == 133 || n == 160 || n == 5760 ||
    (8192 ≤ n && n ≤ 8202) || [8232, 8233, 8239, 8287, 12288].contains n

def trimInput (s : String) : String :=
  String.ofList (s.toList.dropWhile whiteSpace |>.reverse.dropWhile whiteSpace |>.reverse)

/-- Validate the original checksum before regrouping, retaining raw payload symbols. Upper-case text
is read too. Fedimint also takes the older bech32 checksum, which it never writes; this reader does
not, so that an accepted text always carries a valid bech32m checksum. -/
def decodePayload (input : String) : Except Error (List Bitcoin.Bech32.Symbol) := do
  let (hrp, data, variant) ← (Bitcoin.Bech32.decode 1023 (trimInput input)).mapError .bech32
  if hrp ≠ "fed1" then .error (.wrongHrp hrp)
  else if variant ≠ .bech32m then .error .wrongVariant
  else .ok data

def isPrefixed (text : String) : Bool := (Base32.stripPrefix? text.toList).isSome

/-- The payload of Fedimint's prefixed text, which has no checksum. -/
def decodePrefixed (text : String) : Except PartError ByteArray :=
  if maxTextBytes < text.utf8ByteSize then .error .tooLong
  else match Base32.decodePrefixed text.toList with
    | none => .error .encoding
    | some bytes => .ok ⟨bytes.toArray⟩

/-- Either form of an invite: `fedimint…` or `fed1…`. One reader takes the payload of both. -/
def decode (input : String) : Except Error Invite := do
  let text := trimInput input
  let bytes ← if isPrefixed text then (decodePrefixed text).mapError .payload
    else (decodePayload input).map Bitcoin.Bech32.fesToBytesLax
  decodeConsensus bytes

def encode (inv : Invite) : Except Error String := do
  let bytes ← encodeConsensus inv
  let data := Bitcoin.Bech32.convertbits8to5 bytes
  let length := 4 + 1 + data.length + 6
  if length > 1023 then throw (.tooLong length)
  return Bitcoin.Bech32.encode "fed1" data .bech32m

end FedimintInvite
