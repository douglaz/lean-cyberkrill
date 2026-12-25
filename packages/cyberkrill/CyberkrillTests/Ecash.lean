/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import FedimintInvite.EcashProofs

/-! `fm-decode-ecash`, and prefixed invites in `fm-decode-invite`. The ecash is filler bytes. -/

namespace CyberkrillTests
open Cyberkrill Lean FedimintInvite

private def federation : List UInt8 := List.replicate 32 0x11
private def key : List UInt8 := List.replicate 32 0xa7
private def signature : List UInt8 := List.replicate 48 0xc9
private def noteV1 : List UInt8 := signature ++ key
private def fourBytes : RawPart := ⟨1, federation.take 4⟩
private def notes (held : List Ecash.Held) : RawPart := ⟨0, Ecash.writeNotes held⟩
private def invitePart (id := federation) : RawPart := ⟨2, [1, 0] ++ stringBytes "wss://a.example/" ++ id⟩
private def secretPart : RawPart := ⟨3, stringBytes "hush-hush"⟩
private def v1 : List RawPart :=
  [fourBytes, notes [⟨1, [noteV1]⟩, ⟨1024, [noteV1, noteV1]⟩], invitePart, secretPart]
private def v2 (unit : List RawPart := []) : List RawPart :=
  [⟨0, federation⟩, ⟨1, 10 :: key ++ signature⟩, ⟨1, 3 :: key ++ signature⟩] ++ unit

private def prefixed (parts : List RawPart) : String := Base32.encodePrefixed (writeParts parts)
private def base64 (parts : List RawPart) : String :=
  Bitcoin.Base64.encode ⟨(writeParts parts).toArray⟩

private def ecashRun (input : String) : IO (UInt32 × String × String) :=
  runCase { productionServices with readStdin := pure input } ["fm-decode-ecash"]

/-- No eight characters of the input, and none of the forms a key, a signature or the API secret
could be printed in. -/
private def quiet (input printed : String) : Bool :=
  let chars := input.toList
  ["a7a7", "A7A7", "c9c9", "C9C9", "167, 167", "201, 201", "hush"].all (!printed.contains ·) &&
    (List.range (chars.length - 7)).all fun start =>
      !printed.contains (String.ofList ((chars.drop start).take 8))

private def ecashReports : IO Unit := do
  let id := "\"" ++ String.ofList (List.replicate 64 '1') ++ "\""
  let common := "\"federation_id_prefix\":\"11111111\""
  let first := "{\"version\":1," ++ common ++ ",\"federation_id\":" ++ id ++
    ",\"unit\":\"bitcoin\",\"total\":2049,\"total_msat\":2049,\"total_sats\":2.049,\"note_count\":3," ++
    "\"notes\":[{\"denomination\":1,\"count\":1},{\"denomination\":1024,\"count\":2}]," ++
    "\"has_invite\":true,\"has_api_secret\":true,\"unknown_parts\":0}"
  let second := fun (unit : String) (msat sats : String) => "{\"version\":2," ++ common ++
    ",\"federation_id\":" ++ id ++ ",\"unit\":" ++ unit ++ ",\"total\":1032,\"total_msat\":" ++ msat ++
    ",\"total_sats\":" ++ sats ++ ",\"note_count\":2," ++
    "\"notes\":[{\"denomination\":8,\"count\":1},{\"denomination\":1024,\"count\":1}]," ++
    "\"has_invite\":false,\"has_api_secret\":false,\"unknown_parts\":0}"
  for (name, input, expected) in [
      ("v1 prefixed", prefixed v1 ++ "\n", first), ("v1 Base64", base64 v1, first),
      ("v2", prefixed v2, second "\"bitcoin\"" "1032" "1.032"),
      ("v2 other unit", prefixed (v2 [⟨4, [42]⟩]), second "42" "null" "null")] do
    let (code, out, err) ← ecashRun input
    check s!"ecash {name}" (code == 0 && err == EcashCli.warning &&
      (← getOk "ecash JSON" (Json.parse out)) == (← getOk "expected JSON" (Json.parse expected)))
    check s!"ecash {name} quiet" (quiet input (out ++ err))
  let (_, out, _) ← ecashRun (prefixed (v1.take 2))
  let json ← getOk "ecash JSON" (Json.parse out)
  check "ecash without an invite" (json.getObjValD "federation_id" == .null &&
    json.getObjValD "federation_id_prefix" == .str "11111111")

/-- Every refusal prints the warning, one fixed reason and nothing of the input. -/
private def ecashRefusals : IO Unit := do
  let zeroKey := signature ++ List.replicate 32 0
  let cases : List (String × PartError) := [
    (prefixed v1 ++ "\u001b[31m!", .encoding), (base64 v1 ++ "*", .encoding),
    (prefixed (v1.take 2 ++ [invitePart (0x12 :: federation.drop 1)]), .federationMismatch),
    (prefixed [fourBytes, secretPart], .noNotes), (prefixed (v1.drop 1 |>.take 1), .noFederation),
    (prefixed [fourBytes, notes [⟨1, [noteV1, zeroKey]⟩]], .spendKey),
    (prefixed [fourBytes, notes [⟨2 ^ 63, [noteV1, noteV1]⟩]], .amountRange),
    (prefixed ([⟨0, federation⟩, ⟨1, 64 :: key ++ signature⟩]), .denominationRange),
    (Base32.encodePrefixed ((writeParts v1).dropLast), .truncated),
    (Base32.encodePrefixed (writeParts v1 ++ key), .trailing),
    (prefixed (v1 ++ [⟨3, stringBytes "hush-hush" ++ key⟩]), .trailing),
    (prefixed v1 ++ "".pushn ' ' maxTextBytes, .tooLong)]
  for (input, reason) in cases do
    let (code, out, err) ← ecashRun input
    check s!"ecash refusal {reason.message}" (code == 1 && out.isEmpty &&
      err == EcashCli.warning ++ (Error.ecash reason).message ++ "\n")
    check s!"ecash refusal quiet {reason.message}" (quiet input.trimAscii.toString err)

/-- Ecash given as an argument is refused before anything is read, in fixed words. -/
private def ecashArguments : IO Unit := do
  let input := prefixed v2
  let untouched := { productionServices with
    readStdin := throw (IO.userError "read"), readFile := fun _ => throw (IO.userError "read") }
  for args in [[input], ["--", input], ["--file", "x", input], ["-o", "x", input], ["--ecash", input],
      ["-o", input], [s!"--output={base64 v1}"],
      [s!"--ecash={input}"], ["-" ++ input], ["--file"], ["--file", "x", "--file", input]] do
    let (code, out, err) ← runCase untouched ("fm-decode-ecash" :: args)
    check "ecash argument" (code == 1 && out.isEmpty && quiet input err &&
      [Error.ecashArguments.message ++ "\n", Error.invalidArguments.message ++ "\n"].contains err)
  let (code, out, err) ← runCase untouched ["fm-decode-ecash", input]
  check "ecash argument reason" (code == 1 && out.isEmpty &&
    err == Error.ecashArguments.message ++ "\n")
  -- A file name is not printed either: it may be ecash given in the wrong place.
  let (code, out, err) ← runCase productionServices ["fm-decode-ecash", "--file", input]
  check "ecash as a file name" (code == 1 && out.isEmpty && err == Error.inputFailure.message ++ "\n")

/-- `--file` and `-o` with real files. The report never replaces a file, the ecash least of all. -/
private def ecashFiles : IO Unit := do
  let input := prefixed v2 ++ "\n"
  IO.FS.withTempDir fun dir => do
    let source := (dir / "ecash").toString
    let target := (dir / "report").toString
    IO.FS.writeFile source input
    let (code, out, err) ← runCase productionServices ["fm-decode-ecash", "--file", source]
    check "ecash file" (code == 0 && !out.isEmpty && err == EcashCli.warning)
    let (code, silent, err) ← runCase productionServices ["fm-decode-ecash", "--file", source, "-o", target]
    check "ecash report file" (code == 0 && silent.isEmpty && err == EcashCli.warning &&
      (← IO.FS.readFile target) == out)
    let mode ← IO.Process.output { cmd := "stat", args := #["-c", "%a", target] }
    check "ecash report mode" (mode.stdout == "600\n")
    for path in [source, target] do
      let before ← IO.FS.readFile path
      let (code, out, err) ← runCase productionServices ["fm-decode-ecash", "--file", source, "-o", path]
      check "ecash existing file" (code == 1 && out.isEmpty &&
        err == EcashCli.warning ++ Error.outputPathExists.message ++ "\n" &&
        (← IO.FS.readFile path) == before)
    IO.FS.writeFile source "fedimint!"
    let absent := (dir / "absent").toString
    let (code, _, _) ← runCase productionServices ["fm-decode-ecash", "--file", source, "-o", absent]
    check "refused ecash leaves no file" (code == 1 && !(← System.FilePath.pathExists absent))

/-- The longest accepted text, through the command. -/
private def ecashLongest : IO Unit := do
  let text := prefixed (⟨0, federation⟩ :: List.replicate 7895 ⟨1, 10 :: key ++ signature⟩)
  let full := text ++ "".pushn '\n' (maxTextBytes - text.utf8ByteSize)
  let start ← IO.monoMsNow
  let (code, out, _) ← ecashRun full
  let elapsed := (← IO.monoMsNow) - start
  check "longest ecash" (full.utf8ByteSize == maxTextBytes && code == 0 &&
    ((Json.parse out).toOption.map (·.getObjValD "note_count")) == some (toJson 7895))
  let (code, _, err) ← ecashRun (full ++ "\n")
  check "ecash over the limit" (code == 1 && err.endsWith ((Error.ecash .tooLong).message ++ "\n"))
  IO.println s!"longest ecash: {full.utf8ByteSize} bytes; {elapsed} ms"

/-- A prefixed invite prints what the same `fed1…` invite prints. A damaged one is refused, although
the address the fallback scan looks for is still in it. -/
private def prefixedInvites : IO Unit := do
  let invite : Invite := ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], some "s"⟩
  let raw := inviteRawParts invite ⟨federation.toArray⟩
  let text := prefixed raw
  let .ok fed1 := FedimintInvite.encode { invite with apiSecret := none }
    | throw (IO.userError "assertion failed: invite fixture")
  let plain ← runCase productionServices ["fm-decode-invite", prefixed (raw.take 2)]
  check "prefixed invite" (plain == (← runCase productionServices ["fm-decode-invite", fed1]) &&
    plain.1 == 0)
  let (code, out, _) ← runCase productionServices ["fm-decode-invite", text.toUpper ++ "\n"]
  check "prefixed invite fields" (code == 0 && out == InviteCli.render invite)
  let damaged := Base32.encodePrefixed ((writeParts raw).dropLast)
  check "the scan would find an address" ((InviteCli.fallback ⟨(writeParts raw).dropLast.toArray⟩).isOk)
  -- Ecash starts with the same prefix, so it can end up here by mistake.
  for (name, input) in [("damaged prefixed invite", damaged), ("v1 ecash", prefixed v1),
      ("v2 ecash", prefixed v2)] do
    for command in ["fm-decode-invite", "fm-fetch-config"] do
      let (code, out, err) ← runCase productionServices [command, input]
      check s!"{name} {command}" (code == 1 && out.isEmpty &&
        err == "invalidInvite: Invalid offline input\n")

def ecash : IO Unit := do
  ecashReports; ecashRefusals; ecashArguments; ecashFiles; ecashLongest; prefixedInvites

end CyberkrillTests
