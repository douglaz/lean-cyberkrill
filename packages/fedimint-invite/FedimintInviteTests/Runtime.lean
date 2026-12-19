/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Codec
import FedimintInvite.FederationId
import Lean.Data.Json

namespace FedimintInviteTests
open Lean FedimintInvite

deriving instance BEq for Except

private def check (label : String) (condition : Bool) : IO Unit :=
  unless condition do throw (IO.userError ("assertion failed: " ++ label))

private def bytes (hex : String) : ByteArray := (Bitcoin.Hex.decode hex).getD ByteArray.empty

private def inviteOfJson (j : Json) : Except String Invite := do
  let guardians ← (← j.getObjValAs? (Array Json) "guardians").toList.mapM fun g => do
    let peer ← g.getObjValAs? Nat "peer_id"
    return (⟨UInt16.ofNat peer, ← g.getObjValAs? String "url"⟩ : Guardian)
  return ⟨← j.getObjValAs? String "federation_id", guardians,
    ← j.getObjValAs? (Option String) "api_secret"⟩

/-- The published invite strings, in both directions. -/
private def primary : IO Unit := do
  let source ← IO.FS.readFile "test-data/primary.json"
  let rows ← IO.ofExcept (do (← Json.parse source).getArr?)
  check "primary count" (rows.size == 3)
  for row in rows do
    let s ← IO.ofExcept (row.getObjValAs? String "encoded")
    let inv ← IO.ofExcept (do inviteOfJson (← row.getObjVal? "decoded"))
    check "primary decoded fields" (decode s == .ok inv)
    check "primary encoded string" (encode inv == .ok s)
  IO.println "primary vectors: 3/3"

private def zeroId : String := String.ofList (List.replicate 64 '0')
/-- The federation part for `zeroId`: tag, length 32, bytes. -/
private def federation : String := "0120" ++ zeroId
/-- The guardian part for peer 0 at `hi`: tag, length 4, url, peer. -/
private def guardian : String := "0004026869" ++ "00"
private def simple (guardians : List Guardian := [⟨0, "hi"⟩]) (secret : Option String := none) : Invite :=
  ⟨zeroId, guardians, secret⟩

/-- Consensus bytes written by hand from the part layout. The reader is as lax as
the reference: wider BigSize values, trailing bytes and unknown parts are accepted. -/
private def consensus : IO Unit := do
  let accepted : List (String × String × Invite) := [
    ("plain", "02" ++ guardian ++ federation, simple),
    ("secret", "03" ++ guardian ++ federation ++ "0203" ++ "6f6c64", simple (secret := some "old")),
    ("last secret", "04" ++ guardian ++ federation ++ "02036f6c64" ++ "02036e6577",
      simple (secret := some "new")),
    ("last federation", "03" ++ guardian ++ "0120" ++ String.ofList (List.replicate 64 '1') ++ federation,
      simple),
    ("wide count", "fd0002" ++ guardian ++ federation, simple),
    ("wide url length", "020006fd0002686900" ++ federation, simple),
    ("wide peer", "020006026869fd0000" ++ federation, simple),
    ("peer truncated to 16 bits", "020008026869fe00010000" ++ federation, simple),
    ("unknown part stops", "03" ++ guardian ++ federation ++ "09ff", simple),
    ("trailing bytes", "02" ++ guardian ++ federation ++ "ffff", simple),
    ("guardians sorted by peer", "04" ++ "0003016102" ++ "0003016200" ++ "0003016301" ++ federation,
      simple [⟨0, "b"⟩, ⟨1, "c"⟩, ⟨2, "a"⟩]),
    ("duplicate peers keep wire order", "04" ++ "0003016101" ++ "0003017800" ++ "0003016201" ++ federation,
      simple [⟨0, "x"⟩, ⟨1, "a"⟩, ⟨1, "b"⟩])]
  for (name, hex, inv) in accepted do check ("consensus " ++ name) (decodeConsensus (bytes hex) == .ok inv)
  let refused : List (String × String × Error) := [
    ("empty", "", .truncatedBigSize 1 0), ("count", "fd", .truncatedBigSize 2 0),
    ("count 4", "fe0000", .truncatedBigSize 4 2), ("count 8", "ff00000000000000", .truncatedBigSize 8 7),
    ("missing part", "02" ++ guardian, .unexpectedPart 1),
    ("missing federation", "01" ++ guardian, .missingFederation),
    ("unknown part first", "0309" ++ guardian ++ federation, .missingFederation),
    ("no guardian", "01" ++ federation, .noGuardian),
    ("short federation", "01011f" ++ zeroId, .federationLength 31),
    ("federation overrun", "01012000", .overrun .federation 32 1),
    ("url overrun", "0100020561", .overrun .url 5 1),
    ("secret overrun", "01020561", .overrun .secret 5 1),
    ("url UTF-8", "02000301ff00" ++ federation, .invalidUtf8 .url),
    ("secret UTF-8", "03" ++ guardian ++ federation ++ "0201ff", .invalidUtf8 .secret),
    ("guardian length", "02" ++ "0000026869" ++ "00" ++ federation, .guardianLength 0 4)]
  for (name, hex, error) in refused do
    let actual := decodeConsensus (bytes hex)
    unless actual == .error error do
      throw (IO.userError s!"assertion failed: consensus {name}: {repr actual}")
  IO.println s!"consensus bytes: {accepted.length} accepted, {refused.length} refused"

private def encoding : IO Unit := do
  check "encode bytes" (encodeConsensus (simple [⟨253, "λ"⟩] (some "")) ==
    .ok (bytes ("03" ++ "000602cebbfd00fd" ++ federation ++ "0200")))
  check "encode keeps guardian order" (encodeConsensus (simple [⟨1, "a"⟩, ⟨0, "b"⟩]) ==
    .ok (bytes ("03" ++ "0003016101" ++ "0003016200" ++ federation)))
  let upper := String.ofList (List.replicate 64 'A')
  check "federation id case" ((encode { simple with federationId := upper }).toOption.bind
    (fun s => (decode s).toOption.map (·.federationId)) == some (Bitcoin.Bech32.lower upper))
  for (id, error) in [("a", Error.invalidHex), ("zz", .invalidHex), ("ab", .federationLength 1)] do
    check s!"federation id {id}" (encode { simple with federationId := id } == .error error)
  IO.println "encoding: 6/6"

private def wrapper : IO Unit := do
  let payload : List Bitcoin.Bech32.Symbol := Bitcoin.Bech32.convertbits8to5 (bytes ("02" ++ guardian ++ federation))
  let text (hrp : String := "fed1") (data := payload) (variant := Bitcoin.Bech32.Variant.bech32m) :=
    Bitcoin.Bech32.encode hrp data variant
  let accepted := [("plain", text), ("white space", "\u0085 \t" ++ text ++ "\u2029\u3000"),
    ("nonzero padding", text (data := payload.dropLast ++ [payload.getLast! ||| 1])),
    ("extra symbol", text (data := payload ++ [31]))]
  for (name, s) in accepted do check ("wrapper " ++ name) (decode s == .ok simple)
  let refused : List (String × String × Error) := [
    ("upper case", text.map Char.toUpper, .prefix),
    ("mixed case", (text.dropEnd 1).toString ++ "Q", .bech32 .mixedCase),
    ("HRP", text "fed1x", .wrongHrp "fed1x"), ("variant", text (variant := .bech32), .wrongVariant),
    ("checksum", text ++ "q", .bech32 .checksumMismatch),
    ("truncated consensus", text (data := Bitcoin.Bech32.convertbits8to5 (bytes "02")),
      .unexpectedPart 2)]
  for (name, s, error) in refused do
    let actual := decode s
    unless actual == .error error do
      throw (IO.userError s!"assertion failed: wrapper {name}: {repr actual}")
  IO.println s!"string wrapper: {accepted.length} accepted, {refused.length} refused"

/-- The string cap is 1023 characters, reached by 632 consensus bytes. -/
private def boundary : IO Unit := do
  let sized (url : Nat) := simple [⟨0, String.ofList (List.replicate url 'x')⟩]
  let overhead := ((encodeConsensus (sized 500)).toOption.map (·.size)).getD 0 - 500
  let at632 := sized (632 - overhead)
  check "boundary bytes" ((encodeConsensus at632).toOption.map (·.size) == some 632)
  check "boundary round trip" (((encode at632).toOption.map (·.length)) == some 1023 &&
    (encode at632).toOption.bind (fun s => (decode s).toOption) == some at632)
  let at633 := sized (633 - overhead)
  check "boundary encode cap" (encode at633 == .error (.tooLong 1024))
  let long := Bitcoin.Bech32.encode "fed1"
    (Bitcoin.Bech32.convertbits8to5 ((encodeConsensus at633).toOption.getD ByteArray.empty)) .bech32m
  check "boundary decode cap" (long.length == 1024 && decode long == .error (.bech32 .tooLong))
  IO.println "string cap: 1023 accepted, 1024 refused"

/-- Raw consensus decoding is not restricted to the string wrapper's size. -/
private def largeConsensus (descending : Bool) : IO Unit := do
  let count := 60000
  let ordered := (List.range count).map fun peer => (⟨UInt16.ofNat peer, ""⟩ : Guardian)
  let inv := simple (if descending then ordered.reverse else ordered)
  let label := if descending then "large/descending" else "large/ascending"
  let encoded ← IO.ofExcept ((encodeConsensus inv).mapError (fun e => reprStr e))
  let start ← IO.monoMsNow
  check (label ++ " exact fields") (decodeConsensus encoded == .ok { inv with guardians := ordered })
  let elapsed := (← IO.monoMsNow) - start
  IO.println s!"{label}: {count} guardians; {encoded.size} bytes; {elapsed} ms"
  check (label ++ " processing budget") (elapsed < 5000)

/-- Endpoints in any order come out in ascending peer order, as `List.mergeSort` orders them,
and in `n log n` steps: a guardian's reply of a mebibyte holds some tens of thousands. -/
private def endpointOrder : IO Unit := do
  let count := 40000
  let entry := fun (peer : Nat) => (⟨UInt16.ofNat peer, "wss://g/", "n"⟩ : PeerUrl)
  let ordered := (List.range count).map entry
  -- A fixed permutation: peers in the order of 7919 * i modulo the count.
  let scattered := (List.range count).map fun i => entry (7919 * i % count)
  for (label, entries) in [("descending", ordered.reverse), ("scattered", scattered)] do
    let start ← IO.monoMsNow
    let sorted := canonicalEndpoints entries
    check s!"endpoints {label} sorted" (sorted == some ordered &&
      sorted == some (entries.mergeSort (fun a b => a.peerId.toNat ≤ b.peerId.toNat)))
    let elapsed := (← IO.monoMsNow) - start
    check s!"endpoints {label} processing budget" (elapsed < 5000)
    IO.println s!"endpoints/{label}: {count} entries; {elapsed} ms"
  check "endpoints repeated peer" (canonicalEndpoints (ordered ++ [entry 5]) == none)
  check "endpoints empty" (canonicalEndpoints [] == some [])

def run : IO Unit := do
  primary; consensus; encoding; wrapper; boundary
  largeConsensus false
  largeConsensus true
  endpointOrder

end FedimintInviteTests
