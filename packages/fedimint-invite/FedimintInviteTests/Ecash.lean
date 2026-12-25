/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.EcashProofs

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

def run : IO Unit := do forms; sizes

end FedimintInviteTests.Ecash
