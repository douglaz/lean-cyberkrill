/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import FedimintInvite.EcashSearch
import FedimintInvite.Proofs

/-! # Witnesses for prefixed text and ecash, checked by the kernel

Fedimint publishes no complete example of either ecash format, and one would be money. These payloads
are filler bytes written here. Each refusal differs from an accepted payload in one thing only. -/

namespace FedimintInvite.EcashVectors

open Ecash
open scoped Bitcoin.DecideExcept

/-- Eight symbols for five bytes, least significant bits first: `1` is the lowest bit of the first
byte, `g` its fifth. The second group is short. -/
example : (Base32.encodePrefixed [1, 0, 0, 0, 0x80, 0xff]).toList = "fedimint1000000gv7".toList := by
  decide +kernel
example : Base32.decodePrefixed "FEDIMINT1000000GV7".toList = some [1, 0, 0, 0, 0x80, 0xff] := by
  decide +kernel
/-- Fedimint drops what is left over at the end: non-zero bits, or a symbol of its own. -/
example : ∀ text ∈ ["fedimintv7", "fedimintvv", "fedimintv7v"],
    Base32.decodePrefixed text.toList = some [0xff] := by decide +kernel
example : ∀ text ∈ ["fedimintv7w", "fedimintv=", "fedimin", "fed1mint00", ""],
    Base32.decodePrefixed text.toList = none := by decide +kernel

private def federation : List UInt8 := List.replicate 32 0x11
private def signature : List UInt8 := List.replicate 48 0x33
private def key : List UInt8 := List.replicate 32 0x22
private def noteV1 (key := key) : List UInt8 := signature ++ key
private def noteV2 (exponent : UInt8) (key := key) : List UInt8 := exponent :: key ++ signature

private def fourBytes : RawPart := ⟨1, federation.take 4⟩
private def notes (held : List Held) : RawPart := ⟨0, writeNotes held⟩
private def some3 : RawPart := notes [⟨1, [noteV1]⟩, ⟨1024, [noteV1, noteV1]⟩]
private def invite (id := federation) (guardians : List UInt8 := [1, 0, 2, 0x68, 0x69]) : RawPart :=
  ⟨2, guardians ++ id⟩
private def secret : RawPart := ⟨3, [2, 0x68, 0x69]⟩
private def mint : RawPart := ⟨0, federation⟩

private def v1 : Decoded where
  version := .v1
  federationId := none
  federationPrefix := "11111111"
  unit := 0
  tiers := [⟨1, 1⟩, ⟨1024, 2⟩]
  total := 2049
  invite := false
  apiSecret := false
  unknownParts := 0

private def v2 : Decoded :=
  { v1 with version := .v2, federationId := some (hex federation) }

private def v2Parts : List RawPart := [mint, ⟨1, noteV2 10⟩, ⟨1, noteV2 0⟩, ⟨1, noteV2 10⟩]

example : decodeBytes (writeParts [fourBytes, some3]) = .ok v1 := by decide +kernel
example : decodeBytes (writeParts [fourBytes, some3, invite, secret, ⟨9, [1, 2, 3]⟩]) =
    .ok { v1 with federationId := some (hex federation), invite := true, apiSecret := true,
                  unknownParts := 1 } := by decide +kernel
example : decodeBytes (writeParts v2Parts) = .ok v2 := by decide +kernel
example : decodeBytes (writeParts (v2Parts ++ [invite, secret, ⟨4, [42]⟩, ⟨5, []⟩])) =
    .ok { v2 with unit := 42, invite := true, apiSecret := true, unknownParts := 1 } := by
  decide +kernel

/-- Each reader refuses the other's payload. -/
example : (decodeV1 v2Parts).toOption = none ∧ (decodeV2 [fourBytes, some3]).toOption = none := by
  decide +kernel

example : ∀ refused ∈ ([
    ([some3], .noFederation),
    ([fourBytes], .noNotes),
    ([fourBytes, notes []], .noNotes),
    ([fourBytes, notes [⟨1, []⟩]], .noNotes),
    ([fourBytes, some3, invite (0x12 :: federation.drop 1)], .federationMismatch),
    ([fourBytes, some3, invite (guardians := [0])], .noGuardian),
    ([fourBytes, notes [⟨2, [noteV1]⟩, ⟨1, [noteV1]⟩]], .denominationOrder),
    ([fourBytes, notes [⟨1, [noteV1]⟩, ⟨1, [noteV1]⟩]], .denominationOrder),
    ([fourBytes, notes [⟨1, [noteV1 (List.replicate 32 0)]⟩]], .spendKey),
    ([fourBytes, notes [⟨1, [noteV1 (List.replicate 32 0xff)]⟩]], .spendKey),
    ([fourBytes, notes [⟨2 ^ 63, [noteV1, noteV1]⟩]], .amountRange),
    ([⟨1, federation.take 3⟩, some3], .length),
    ([fourBytes, some3, ⟨3, [1, 0xff]⟩], .utf8),
    ([fourBytes, some3, ⟨3, [2, 0x68, 0x69, 0]⟩], .trailing),
    ([mint], .truncated),
    ([mint, ⟨1, noteV2 64⟩], .denominationRange),
    ([mint, ⟨1, noteV2 63⟩, ⟨1, noteV2 63⟩], .amountRange),
    ([⟨1, noteV2 0⟩], .noFederation),
    ([mint, ⟨1, noteV2 0 (List.replicate 32 0)⟩], .spendKey),
    ([mint, ⟨1, noteV2 0⟩, invite (0x12 :: federation.drop 1)], .federationMismatch)] :
      List (List RawPart × PartError)),
    decodeBytes (writeParts refused.1) = .error refused.2 := by decide +kernel

/-- A second part of a kind is checked and then ignored: the first one counts. Notes are the exception
in v2, where each is a part of its own. -/
example : decodeBytes (writeParts [fourBytes, some3, invite, ⟨1, federation.take 4⟩,
      notes [⟨4, [noteV1]⟩], invite (0x12 :: federation.drop 1)]) =
    .ok { v1 with federationId := some (hex federation), invite := true } := by decide +kernel
example : decodeBytes (writeParts [fourBytes, some3, ⟨1, [0x12, 0x11, 0x11, 0x11]⟩]) = .ok v1 := by
  decide +kernel
example : decodeBytes (writeParts (v2Parts ++ [⟨4, [42]⟩, ⟨4, [7]⟩, ⟨0, 0x12 :: federation.drop 1⟩])) =
    .ok { v2 with unit := 42 } := by decide +kernel
example : decodeBytes (writeParts [fourBytes, some3, notes [⟨2, [noteV1]⟩, ⟨1, [noteV1]⟩]]) =
    .error .denominationOrder := by decide +kernel

/-- In v2 an invite without a guardian does not count, whichever federation it names. -/
example : decodeBytes (writeParts (v2Parts ++ [invite (0x12 :: federation.drop 1) [0]])) = .ok v2 ∧
    decodeBytes (writeParts (v2Parts ++ [invite (0x12 :: federation.drop 1) [0], invite])) =
      .ok { v2 with invite := true } := by decide +kernel

/-- The largest totals that fit. -/
example : (decodeBytes (writeParts [fourBytes, notes [⟨2 ^ 64 - 1, [noteV1]⟩]])).toOption.map
    (·.total) = some (2 ^ 64 - 1) := by decide +kernel
example : (decodeBytes (writeParts [mint, ⟨1, noteV2 63⟩])).toOption.map (·.total) =
    some (2 ^ 63) := by decide +kernel

/-- Framing: a cut payload, one with a byte too many, and a count in more bytes than it needs. -/
example : parseParts [1, 9, 2, 0xaa] = .error .truncated ∧
    parseParts [1, 9, 0, 0xaa] = .error .trailing ∧
    parseParts [0xfd, 0, 1, 9, 0] = .error .nonMinimal ∧
    parseParts [1, 9, 1, 0xaa] = .ok [⟨9, [0xaa]⟩] := by decide +kernel

private def oneNote : List Char :=
  (Bitcoin.Base64.encode ⟨(writeParts [fourBytes, notes [⟨4, [noteV1]⟩]]).toArray⟩).toList

/-- `holdsEcash_of_decode` applies to this text. -/
example : (Ecash.decode (String.ofList oneNote)).isOk = true := by decide +kernel

/-- Cut ecash is found once a spend key has begun, here in the 61st byte, and not before. `lake test`
has the other forms of the text, and text that is not ecash. -/
example : holdsEcash ("a-" ++ String.ofList (oneNote.take 82)) = true ∧
    holdsEcash ("a-" ++ String.ofList (oneNote.take 81)) = false := by decide +kernel

private def guardian : Guardian := ⟨300, "wss://a/"⟩
private def sample (secret : Option String) : Invite :=
  ⟨hex federation, [⟨0, "ws://b/"⟩, guardian], secret⟩

/-- `prefixed_roundTrip` applies, with and without a secret. -/
example (secret : Option String) (either : secret = none ∨ secret = some "s") :
    decode (encodePrefixedInvite (sample secret) ⟨federation.toArray⟩) = .ok (sample secret) := by
  rcases either with rfl | rfl <;>
    exact prefixed_roundTrip _ ⟨federation.toArray⟩ (by decide +kernel) rfl (by decide)
      (by decide) (by decide +kernel) (by decide +kernel) (by decide +kernel) (by decide +kernel)
      (by decide +kernel)

example : inviteOfParts [⟨1, federation⟩] = .error .noGuardian ∧
    inviteOfParts [⟨0, guardianData guardian⟩] = .error .noFederation ∧
    inviteOfParts [⟨0, stringBytes "a" ++ writeBigSize 65536⟩, ⟨1, federation⟩] = .error .peer := by
  decide +kernel

end FedimintInvite.EcashVectors
