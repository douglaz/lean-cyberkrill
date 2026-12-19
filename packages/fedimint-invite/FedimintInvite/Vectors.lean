/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import FedimintInvite.Proofs
import FedimintInvite.FederationId

/-! # Published vectors and witnesses, checked by the kernel

The BigSize values are extracted and reformatted from Appendix A of
https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/01-messaging.md
(lightning/bolts contributors, CC-BY-4.0).
The invite is the first in `test-data/primary.json`, whose source is in the README there.
The endpoints that hash to its federation ID are those its guardians serve in `client_config`. -/

namespace FedimintInvite.Vectors

open scoped Bitcoin.DecideExcept

private def bigSizes : List (Nat × List UInt8) := [
  (0, [0x00]), (252, [0xfc]), (253, [0xfd, 0x00, 0xfd]), (65535, [0xfd, 0xff, 0xff]),
  (65536, [0xfe, 0x00, 0x01, 0x00, 0x00]), (4294967295, [0xfe, 0xff, 0xff, 0xff, 0xff]),
  (4294967296, [0xff, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]),
  (18446744073709551615, [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff])]

example : ∀ v ∈ bigSizes, writeBigSize v.1 = v.2 ∧ readBigSize v.2 = .ok (v.1, []) := by
  decide +kernel

/-- BOLT #1's truncated encodings. Its non-minimal ones are accepted here, as Fedimint does. -/
example : ∀ v ∈ ([([], 1, 0), ([0xfd], 2, 0), ([0xfd, 0x00], 2, 1), ([0xfe], 4, 0),
    ([0xfe, 0xff, 0xff], 4, 2), ([0xff], 8, 0), ([0xff, 0xff, 0xff, 0xff, 0xff], 8, 4)] :
      List (List UInt8 × Nat × Nat)),
    readBigSize v.1 = .error (.truncatedBigSize v.2.1 v.2.2) := by decide +kernel

private def published : String :=
  "fed11qgqzxgthwden5te0v9cxjtnzd96xxmmfdckhqunfde3kjurvv4ejucm0d5hsqqfqkggx3jz0tvfv5n7lj0e7" ++
    "gs7nh47z06ry95x4963wfh8xlka7a80su3952t"

private def federation : ByteArray := (Bitcoin.Hex.decode
  "b21068c84f5b12ca4fdf93f3e443d3bd7c27e8642d0d52ea2e4dce6fdbbee9df").getD default

private def invite : Invite :=
  ⟨Bitcoin.Hex.encode federation, [⟨0, "wss://api.bitcoin-principles.com/"⟩], none⟩

example : decode published = .ok invite := by decide +kernel
example : encode invite = .ok published := by decide +kernel

/-- `invite_roundTrip` applies to the published invite. -/
example (s : String) (success : encode invite = .ok s) : decode s = .ok invite :=
  invite_roundTrip invite federation (by decide +kernel) rfl (by decide) (by decide) (by decide)
    (by decide +kernel) (by decide +kernel) (by decide) s success

/-- Without a guardian the round trip does not hold. -/
example : (encodeConsensus { invite with guardians := [] } >>= decodeConsensus) =
    .error .noGuardian := by decide +kernel
example : encode { invite with federationId := "00" } = .error (.federationLength 1) := by
  decide +kernel
example : decode (published ++ "q") = .error (.bech32 .checksumMismatch) := by
  decide +kernel
example : decode "lnbc1qqqqqq" = .error .prefix := by decide +kernel

/-- The `api_endpoints` of the same federation, as its guardians publish them in their
`client_config`. Their hash is the federation ID of the published invite above. -/
private def endpoints : List PeerUrl := [
  ⟨0, "wss://api.bitcoin-principles.com/", "Guardian 1"⟩,
  ⟨1, "wss://api.bitcoinprinciples.xyz/", "Guardian 4"⟩,
  ⟨2, "wss://api.bitcoinprinciples.net/", "Guardian 3"⟩,
  ⟨3, "wss://api.bitcoinprinciples.dev/", "guardian 2"⟩]

example : federationIdOf endpoints = some invite.federationId := by decide +kernel
/-- The map's order, not the order the entries arrive in, is what is hashed. -/
example : federationIdOf endpoints.reverse = some invite.federationId := by decide +kernel
/-- A renamed guardian is another federation. -/
example : federationIdOf (endpoints.set 3 ⟨3, "wss://api.bitcoinprinciples.dev/", "Guardian 2"⟩) ≠
    some invite.federationId := by decide +kernel
/-- Two entries for one peer are no map. -/
example : federationIdOf (endpoints ++ [⟨1, "wss://api.bitcoinprinciples.xyz/", "Guardian 4"⟩]) =
    none := by decide +kernel

end FedimintInvite.Vectors
