/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.EcashProofs
import FedimintInvite.EcashSearch

/-! Ecash as text, and the size limit. The payload rules are in `FedimintInvite.EcashVectors`. Every
note here is filler bytes. -/

namespace FedimintInviteTests.Ecash
open FedimintInvite FedimintInvite.Ecash

private def check (label : String) (condition : Bool) : IO Unit :=
  unless condition do throw (IO.userError ("assertion failed: " ++ label))

private def federation : List UInt8 := List.replicate 32 0x11
/-- `0xfb` and `0xff` put `+`, `/`, `-` and `_` in the Base64 forms. -/
private def noteV1 : List UInt8 := List.replicate 48 0xfb ++ List.replicate 32 0x3f
private def noteV2 : List UInt8 := 10 :: List.replicate 32 0x22 ++ List.replicate 48 0x33
private def fourBytes : RawPart := ⟨1, federation.take 4⟩
private def payloadV1 (count : Nat) : List UInt8 :=
  writeParts [fourBytes, ⟨0, writeNotes [⟨1024, List.replicate count noteV1⟩]⟩]
private def payloadV2 (count : Nat) : List UInt8 :=
  writeParts (⟨0, federation⟩ :: List.replicate count ⟨1, noteV2⟩)

private def base64 (bytes : List UInt8) : String := Bitcoin.Base64.encode ⟨bytes.toArray⟩
private def urlSafe (text : String) : String :=
  text.map fun c => if c = '+' then '-' else if c = '/' then '_' else c

private def summary (text : String) : Except PartError (Version × Nat × Nat) :=
  (Ecash.decode text).map fun d => (d.version, d.total, noteCount d)
private def gives (text : String) (expected : Except PartError (Version × Nat × Nat)) : Bool :=
  match summary text, expected with
  | .ok a, .ok b => a = b
  | .error a, .error b => a = b
  | _, _ => false

private def forms : IO Unit := do
  let v1 := Base32.encodePrefixed (payloadV1 3)
  let v2 := Base32.encodePrefixed (payloadV2 3)
  let standard := base64 (payloadV1 3)
  let url := urlSafe standard
  check "the Base64 forms differ" (standard.contains '+' && url.contains '-' && standard != url)
  let spaced := fun (s : String) => "\n" ++ (s.take 11).toString ++ " \t\u00a0\r\n" ++
    (s.drop 11).toString ++ "\u3000\n"
  for (name, text) in [("prefixed", v1), ("upper case", v1.toUpper), ("standard", standard),
      ("URL-safe", url), ("spaced", spaced v1), ("spaced Base64", spaced url)] do
    check s!"v1 {name}" (gives text (.ok (.v1, 3072, 3)))
  for (name, text) in [("prefixed", v2), ("spaced", spaced v2)] do
    check s!"v2 {name}" (gives text (.ok (.v2, 3072, 3)))
  for (name, text, error) in [
      ("mixed alphabets", (standard.map fun c => if c = '+' then '-' else c), PartError.encoding),
      ("padding", "AQ==", .truncated), ("no padding", "AQ", .encoding),
      ("a byte too many", base64 (payloadV1 3 ++ [0]), .trailing),
      ("cut", base64 ((payloadV1 3).dropLast), .truncated),
      ("empty", "", .truncated), ("prefix alone", "fedimint", .truncated),
      ("an invite", "fed11qgqzxgthwden5te0v9cxjtnzd96xxmmfdckhqunfde3kjurvv4ejucm0d5hsq", .encoding),
      ("v2 as Base64", base64 (payloadV2 3), .truncated)] do
    check s!"refused {name}" (gives text (.error error))
  IO.println "ecash text: 8 accepted, 9 refused"

/-- Fills accepted text with white space up to `size` bytes. -/
private def padded (text : String) (size : Nat) : String :=
  text ++ "".pushn '\n' (size - text.utf8ByteSize)

/-- The longest accepted text, and inputs of that size shaped to be slow. The times are printed and not
checked, because they depend on the machine. A quadratic reader would take hours. -/
private def sizes : IO Unit := do
  let timed := fun (name : String) (text : String) (ok : String → Bool) => do
    let start ← IO.monoMsNow
    check s!"size {name}" (ok text)
    IO.println s!"ecash/{name}: {text.utf8ByteSize} bytes; {(← IO.monoMsNow) - start} ms"
  let v1 := padded (Base32.encodePrefixed (payloadV1 8191)) maxTextBytes
  let v2 := padded (Base32.encodePrefixed (payloadV2 7895)) maxTextBytes
  check "size texts are full" (v1.utf8ByteSize == maxTextBytes && v2.utf8ByteSize == maxTextBytes)
  timed "v1 at the limit" v1 (gives · (.ok (.v1, 8191 * 1024, 8191)))
  timed "v2 at the limit" v2 (gives · (.ok (.v2, 7895 * 1024, 7895)))
  timed "over the limit" (v1 ++ "\n") (gives · (.error .tooLong))
  let tiers := writeParts [fourBytes, ⟨0, writeNotes ((List.range 110000).map (⟨·, []⟩))⟩]
  timed "empty denominations" (Base32.encodePrefixed tiers) (gives · (.error .noNotes))
  let parts := writeParts (fourBytes :: List.replicate 320000 ⟨9, []⟩)
  timed "unknown parts" (Base32.encodePrefixed parts) (gives · (.error .noNotes))
  let guardians := writeBigSize 320000 ++ List.replicate 640000 0
  timed "guardians" (Base32.encodePrefixed (writeParts [⟨2, guardians ++ federation⟩]))
    (gives · (.error .noNotes))
  timed "no known format" ("fedimint" ++ "".pushn '-' (maxTextBytes - 9) ++ "!") (gives · (.error .encoding))

/-- Ecash is found in other text, whole or cut inside its first spend key, and other text is not taken
for it. The last texts are as long as a path can be and full of starts that nearly are ecash. -/
private def search : IO Unit := do
  let v1 := payloadV1 3
  let url := urlSafe (base64 v1)
  for (name, text, start) in [("v1", Base32.encodePrefixed v1, 109), ("v2", Base32.encodePrefixed (payloadV2 3), 71),
      ("upper case", (Base32.encodePrefixed v1).toUpper, 109), ("standard", base64 v1, 84),
      ("URL-safe", url, 84), ("unpadded", url.replace "=" "", 84)] do
    for (before, after) in [("", ""), ("a/b-", ".json"), ("x", "0backup"), ("fedimint", "v")] do
      check s!"search {name}" (holdsEcash (before ++ text ++ after))
    for length in [start - 1, start, text.length - 1] do
      check s!"search {name} cut to {length}" (holdsEcash s!"a-{text.take length}." == decide (start ≤ length))
  -- Base64 that Fedimint would not write by default has to be whole. Prefixed text may be cut as well.
  let one := fun (amount : Nat) => (⟨0, writeNotes [⟨amount, [noteV1]⟩]⟩ : RawPart)
  let tiers := (List.range 65).map fun n => (⟨2 ^ n, if n == 0 then [noteV1] else []⟩ : Held)
  for (name, parts) in [("odd amount", [fourBytes, one 3]), ("unknown part", [⟨9, []⟩, one 1]),
      ("five parts", List.replicate 4 fourBytes ++ [one 1]), ("65 amounts", [fourBytes, ⟨0, writeNotes tiers⟩])] do
    let bytes := writeParts parts
    let cut := bytes.take (bytes.length - 10)
    check s!"search {name}" (holdsEcash (Base32.encodePrefixed cut) &&
      !holdsEcash (base64 cut) && (name == "65 amounts" || holdsEcash (base64 bytes)))
  let invite := Base32.encodePrefixed (writeParts [⟨0, guardianData ⟨0, "wss://a.example/"⟩⟩, ⟨1, federation⟩])
  for text in ["", "fedimint", "reports/2026-12-25/fedimint-ecash v2.json", invite, invite.toUpper,
      (url.drop 4).toString, base64 (payloadV2 3)] do
    check "search other text" (!holdsEcash text)
  let near := base64 (writeParts [fourBytes, ⟨0, writeNotes [⟨1024, List.replicate 30 noteV1⟩] ++ [0]⟩])
  let unknown := base64 ([0xfd, 0xff, 0xff] ++ (List.replicate 1500 [5, 0]).flatten)
  for (name, text) in [("prefixes", "fedimint"), ("one byte too many", near), ("large counts", "/"),
      ("unknown parts", unknown), ("small parts", base64 [252, 252, 0])] do
    let full := String.ofList ((List.replicate 4095 text.toList).flatten.take 4095)
    let start ← IO.monoMsNow
    check s!"search {name}" (!holdsEcash full)
    IO.println s!"ecash search/{name}: {full.length} characters; {(← IO.monoMsNow) - start} ms"

def run : IO Unit := do forms; search; sizes

end FedimintInviteTests.Ecash
