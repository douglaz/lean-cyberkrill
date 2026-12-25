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
    if inv.apiSecret.isNone then
      check "primary decoded fields" (decode s == .ok inv)
      check "primary encoded string" (encode inv == .ok s)
    else
      -- The Reference leaves out the secret's inner length, and Fedimint refuses its text.
      check "primary secret refused" (decode s == .error (.payload .secret))
      let text ← IO.ofExcept ((encode inv).mapError reprStr)
      check "primary secret written again" (text != s && decode text == .ok inv)
  IO.println "primary vectors: 3/3"

private def zeroId : String := String.ofList (List.replicate 64 '0')
/-- The federation part for `zeroId`: tag, length 32, bytes. -/
private def federation : String := "0120" ++ zeroId
/-- The guardian part for peer 0 at `hi`: tag, length 4, url, peer. -/
private def guardian : String := "0004026869" ++ "00"
private def simple (guardians : List Guardian := [⟨0, "hi"⟩]) (secret : Option String := none) : Invite :=
  ⟨zeroId, guardians, secret⟩

/-- Guardians out of order and repeated: the last one for each peer id, in peer order. -/
private def guardians : IO Unit := do
  let raw : List Guardian := [⟨2, "a"⟩, ⟨0, "b"⟩, ⟨1, "c"⟩, ⟨0, "d"⟩, ⟨1, "e"⟩, ⟨0, "f"⟩]
  check "repeated peers" ((encodeConsensus (simple raw) >>= decodeConsensus) ==
    .ok (simple [⟨0, "f"⟩, ⟨1, "e"⟩, ⟨2, "a"⟩]))
  IO.println "guardians: 1/1"

private def encoding : IO Unit := do
  check "encode bytes" (encodeConsensus (simple [⟨253, "λ"⟩] (some "")) ==
    .ok (bytes ("03" ++ "000602cebbfd00fd" ++ federation ++ "020100")))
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
  let accepted := [("plain", text), ("upper case", text.toUpper), ("white space", "\u0085 \t" ++ text ++ "\u2029\u3000"),
    ("nonzero padding", text (data := payload.dropLast ++ [payload.getLast! ||| 1])),
    ("extra symbol", text (data := payload ++ [31]))]
  for (name, s) in accepted do check ("wrapper " ++ name) (decode s == .ok simple)
  let refused : List (String × String × Error) := [
    ("mixed case", (text.dropEnd 1).toString ++ "Q", .bech32 .mixedCase),
    ("HRP", text "fed1x", .wrongHrp "fed1x"), ("variant", text (variant := .bech32), .wrongVariant),
    ("checksum", text ++ "q", .bech32 .checksumMismatch),
    ("truncated consensus", text (data := Bitcoin.Bech32.convertbits8to5 (bytes "02")),
      .payload .truncated)]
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
  primary; guardians; encoding; wrapper; boundary
  largeConsensus false
  largeConsensus true
  endpointOrder

end FedimintInviteTests
