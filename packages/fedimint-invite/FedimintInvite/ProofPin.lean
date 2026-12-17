/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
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
    (∀ s ∈ inv.apiSecret, s.toUTF8.size < 2 ^ 64) →
      (encodeConsensus inv >>= decodeConsensus) = .ok inv) := rfl

example : type_of% @invite_roundTrip = (∀ (inv : Invite) (federation : ByteArray),
    federation.size = 32 → inv.federationId = Bitcoin.Hex.encode federation → inv.guardians ≠ [] →
    inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat) →
    inv.guardians.length + 1 + inv.apiSecret.toList.length < 2 ^ 64 →
    (∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64) →
    (∀ g ∈ inv.guardians, (guardianData g).length < 2 ^ 64) →
    (∀ s ∈ inv.apiSecret, s.toUTF8.size < 2 ^ 64) →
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

end FedimintInvite
