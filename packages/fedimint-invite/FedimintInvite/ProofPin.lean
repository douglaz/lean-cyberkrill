/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.EcashSearchProofs
import FedimintInvite.Proofs

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. -/

namespace FedimintInvite

example : type_of% @readBigSize_writeBigSize = (∀ {value : Nat}, value < 2 ^ 64 → ∀ rest : List UInt8,
    readBigSize (writeBigSize value ++ rest) = .ok (value, rest)) := rfl

example : type_of% @consensus_roundTrip = (∀ (inv : Invite) (federation : ByteArray),
    federation.size = 32 → inv.federationId = Bitcoin.Hex.encode federation → inv.guardians ≠ [] →
    inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) →
    inv.guardians.length + 1 + inv.apiSecret.toList.length < 2 ^ 64 →
    (∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64) →
    (∀ g ∈ inv.guardians, (guardianData g).length < 2 ^ 64) →
    (∀ s ∈ inv.apiSecret, (stringBytes s).length < 2 ^ 64) →
      (encodeConsensus inv >>= decodeConsensus) = .ok inv) := rfl

example : type_of% @invite_roundTrip = (∀ (inv : Invite) (federation : ByteArray),
    federation.size = 32 → inv.federationId = Bitcoin.Hex.encode federation → inv.guardians ≠ [] →
    inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) →
    inv.guardians.length + 1 + inv.apiSecret.toList.length < 2 ^ 64 →
    (∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64) →
    (∀ g ∈ inv.guardians, (guardianData g).length < 2 ^ 64) →
    (∀ s ∈ inv.apiSecret, (stringBytes s).length < 2 ^ 64) →
      ∀ s : String, encode inv = .ok s → decode s = .ok inv) := rfl

example : type_of% @bech32m_roundTrip = (∀ data : List Bitcoin.Bech32.Symbol,
    4 + data.length + 7 ≤ 1023 →
      Bitcoin.Bech32.decode 1023 (Bitcoin.Bech32.encode "fed1" data .bech32m) =
        .ok ("fed1", data, .bech32m)) := rfl

example : type_of% @bech32m_fits_iff = (∀ bytes : ByteArray,
    (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m).length ≤ 1023 ↔
      bytes.size ≤ 632) := rfl

example : type_of% @bech32m_checksumSound = (∀ (input : String) (data : List Bitcoin.Bech32.Symbol),
    decodePayload input = .ok data →
      ∃ chk : List Bitcoin.Bech32.Symbol, chk.length = 6 ∧
        Bitcoin.Bech32.lower (trimInput input) = "fed1" ++ "1" ++
          String.ofList ((data ++ chk).map Bitcoin.Bech32.charOf) ∧
        Bitcoin.Bech32.verifyChecksum .bech32m "fed1" (data ++ chk) = true) := rfl

example : type_of% @Base32.decodePrefixed_encodePrefixed = (∀ bytes : List UInt8,
    Base32.decodePrefixed (Base32.encodePrefixed bytes).toList = some bytes) := rfl

example : type_of% @parseParts_ok_iff = (∀ {bytes : List UInt8} {parts : List RawPart},
    parseParts bytes = .ok parts ↔
      bytes = writeParts parts ∧ parts.length < 2 ^ 64 ∧ ∀ part ∈ parts, part.Bounded) := rfl

example : type_of% @decode_sameReader = (∀ bytes : ByteArray, bytes.size ≤ 632 →
    (Base32.encodePrefixed bytes.data.toList).utf8ByteSize ≤ maxTextBytes →
      decode (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m) =
        decode (Base32.encodePrefixed bytes.data.toList)) := rfl

example : type_of% @mergeGuardians_spec = (∀ guardians : List Guardian,
    (mergeGuardians guardians).Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) ∧
      ∀ g, g ∈ mergeGuardians guardians ↔
        (guardians.filter (·.peerId = g.peerId)).getLast? = some g) := rfl

example : type_of% @prefixed_roundTrip = (∀ (inv : Invite) (federation : ByteArray),
    federation.size = 32 → inv.federationId = Bitcoin.Hex.encode federation → inv.guardians ≠ [] →
    inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) →
    (inviteRawParts inv federation).length < 2 ^ 64 →
    (∀ part ∈ inviteRawParts inv federation, part.data.length < 2 ^ 64) →
    (∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64) →
    (∀ s ∈ inv.apiSecret, s.toUTF8.size < 2 ^ 64) →
    (encodePrefixedInvite inv federation).utf8ByteSize ≤ maxTextBytes →
      decode (encodePrefixedInvite inv federation) = .ok inv) := rfl

example : type_of% @ecash_decode_encodePrefixed = (∀ bytes : List UInt8,
    (Base32.encodePrefixed bytes).utf8ByteSize ≤ maxTextBytes →
      Ecash.decode (Base32.encodePrefixed bytes) = Ecash.decodeBytes bytes) := rfl

namespace Ecash

example : type_of% @decodeBytes_ok_iff = (∀ {bytes : List UInt8} {decoded : Decoded},
    decodeBytes bytes = .ok decoded ↔ ∃ parts, parseParts bytes = .ok parts ∧
      (decodeV1 parts = .ok decoded ∨ decodeV2 parts = .ok decoded)) := rfl

example : type_of% @formats_disjoint = (∀ {parts : List RawPart} {a b : Decoded},
    decodeV1 parts = .ok a → decodeV2 parts = .ok b → False) := rfl

example : type_of% @decodeV1_total = (∀ {parts : List RawPart} {decoded : Decoded},
    decodeV1 parts = .ok decoded → ∃ held, (dataOf 0 parts).head? = some (writeNotes held) ∧
      (∀ h ∈ held, ∀ note ∈ h.notes, note.length = 80) ∧
      decoded.total = (amountsV1 held).sum ∧ decoded.total < 2 ^ 64 ∧
      noteCount decoded = (amountsV1 held).length ∧ noteCount decoded ≠ 0) := rfl

example : type_of% @decodeV2_total = (∀ {parts : List RawPart} {decoded : Decoded},
    decodeV2 parts = .ok decoded →
      decoded.total = (amountsV2 parts).sum ∧ decoded.total < 2 ^ 64 ∧
      noteCount decoded = (dataOf 1 parts).length ∧ noteCount decoded ≠ 0) := rfl

example : type_of% @holdsEcash_of_decode = (∀ {text : String} {decoded : Decoded},
    decode text = .ok decoded →
      ∀ before after : String, holdsEcash (before ++ text ++ after) = true) := rfl

end Ecash

end FedimintInvite
