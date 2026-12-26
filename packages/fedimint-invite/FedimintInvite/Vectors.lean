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
Fedimint's own invite is from `fedimint-core/src/invite_code/tests.rs`
(https://github.com/fedimint/fedimint @ 46f40f4fb5f33825b021f7ae2b4d04c1c0051fef, MIT).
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

/-- BOLT #1's truncated encodings. Its non-minimal ones are refused by `readMinimal`. -/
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

/-- An invite without a guardian or a whole federation ID is not written. -/
example : encode { invite with guardians := [] } = .error (.payload .noGuardian) := by decide +kernel
example : encode { invite with federationId := "" } = .error (.federationLength 0) := by
  decide +kernel
example : encode { invite with federationId := "00" } = .error (.federationLength 1) := by
  decide +kernel
example : decode (published ++ "q") = .error (.bech32 .checksumMismatch) := by
  decide +kernel
example : decode "lnbc1qqqqqq" = .error (.bech32 .checksumMismatch) := by decide +kernel

private def fedimints : String :=
  "fed11qgqpu8rhwden5te0vejkg6tdd9h8gepwd4cxcumxv4jzuen0duhsqqfqh6nl7sgk72caxfx8khtfnn8y436q3nhyr" ++
    "kev3qp8ugdhdllnh86qmp42pm"
private def fedimintsFederation : ByteArray := (Bitcoin.Hex.decode
  "bea7ff4116f2b1d324c7b5d699cce4ac7408cee41db2c88027e21b76fff3b9f4").getD default
private def fedimintsInvite : Invite :=
  ⟨Bitcoin.Hex.encode fedimintsFederation, [⟨0, "wss://fedimintd.mplsfed.foo/"⟩], none⟩

private theorem encode_fedimints : encode fedimintsInvite = .ok fedimints := by decide +kernel
example : decode fedimints = .ok fedimintsInvite :=
  invite_roundTrip _ fedimintsFederation (by decide +kernel) rfl (by decide) (by decide)
    (by decide) (by decide +kernel) (by decide +kernel) (by decide) _ encode_fedimints

/-! ## The payload, part by part

Synthetic payloads in Fedimint's format. Each part is its number, its length and its data. -/

private def ones : List UInt8 := List.replicate 32 0x11
private def twos : List UInt8 := List.replicate 32 0x22
private def onesId : String := Bitcoin.Hex.encode ⟨ones.toArray⟩
/-- Peer 0 at `a`. -/
private def guardianA : List UInt8 := [0, 3, 1, 0x61, 0]
private def id1 : List UInt8 := [1, 32] ++ ones
/-- The secret `key`: the part holds four bytes, the text's length and the text. -/
private def key : List UInt8 := [2, 4, 3, 0x6b, 0x65, 0x79]
/-- The same secret as the Reference writes it, without the text's length. -/
private def oldKey : List UInt8 := [2, 3, 0x6b, 0x65, 0x79]

private def read (count : UInt8) (parts : List UInt8) : Except Error Invite :=
  decodeConsensus ⟨(count :: parts).toArray⟩

/-- A secret, read and written. -/
example : read 3 (guardianA ++ id1 ++ key) = .ok ⟨onesId, [⟨0, "a"⟩], some "key"⟩ ∧
    encodeConsensus ⟨onesId, [⟨0, "a"⟩], some "key"⟩ =
      .ok ⟨(3 :: (guardianA ++ id1 ++ key)).toArray⟩ := by decide +kernel
example : read 3 (guardianA ++ id1 ++ oldKey) = .error (.payload .secret) := by decide +kernel

/-- An unknown part is skipped, and the parts after it still count. -/
example : read 4 (guardianA ++ [9, 2, 0xaa, 0xbb] ++ id1 ++ key) =
    .ok ⟨onesId, [⟨0, "a"⟩], some "key"⟩ := by decide +kernel
/-- One whose length runs past the end is not. -/
example : read 3 (guardianA ++ id1 ++ [9, 2, 0xaa]) = .error (.payload .truncated) := by
  decide +kernel

/-- The first federation ID and the first secret count. -/
example : read 5 (guardianA ++ id1 ++ [1, 32] ++ twos ++ key ++ [2, 2, 1, 0x6e]) =
    .ok ⟨onesId, [⟨0, "a"⟩], some "key"⟩ := by decide +kernel
/-- The last guardian for a peer id counts. -/
example : mergeGuardians [⟨0, "a"⟩, ⟨0, "b"⟩, ⟨1, "c"⟩] = [⟨0, "b"⟩, ⟨1, "c"⟩] := by
  rw [mergeGuardians, sortGuardians, List.mergeSort_of_pairwise (by decide)]
  decide
/-- A repeated part is checked although it does not count. -/
example : read 4 (guardianA ++ id1 ++ key ++ oldKey) = .error (.payload .secret) ∧
    read 3 (guardianA ++ id1 ++ [1, 1, 0]) = .error (.payload .length) := by decide +kernel

/-- Nothing may be missing or left over, and lengths are minimal. -/
example : read 1 guardianA = .error (.payload .noFederation) ∧
    read 1 id1 = .error (.payload .noGuardian) ∧
    read 2 (guardianA ++ id1 ++ [0]) = .error (.payload .trailing) ∧
    read 2 ([0, 0xfd, 0, 3, 1, 0x61, 0] ++ id1) = .error (.payload .nonMinimal) := by decide +kernel

/-- `invite_roundTrip` applies to an invite with a secret. -/
example (s : String) (success : encode ⟨onesId, [⟨0, "a"⟩], some "key"⟩ = .ok s) :
    decode s = .ok ⟨onesId, [⟨0, "a"⟩], some "key"⟩ :=
  invite_roundTrip _ ⟨ones.toArray⟩ (by decide +kernel) rfl (by decide) (by decide) (by decide)
    (by decide +kernel) (by decide +kernel) (by decide +kernel) s success

/-- `decode_sameReader` applies to a payload that is accepted and to one that is refused. -/
example : ∀ row ∈ [(key, true), (oldKey, false)],
    let bytes := 3 :: (guardianA ++ id1 ++ row.1)
    bytes.length ≤ 632 ∧ (Base32.encodePrefixed bytes).utf8ByteSize ≤ maxTextBytes ∧
      (decode (Base32.encodePrefixed bytes)).isOk = row.2 := by
  decide +kernel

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
