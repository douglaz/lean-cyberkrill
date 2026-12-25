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

/-- No command makes a file whose name holds ecash, whatever stands around it. The file writers here
fail the test when they are called. -/
private def ecashNames : IO Unit := do
  let opened ← IO.mkRef 0
  let services := { productionServices with
    writeFile := fun _ _ => opened.modify (· + 1)
    openOrdinaryFile := fun _ => do opened.modify (· + 1); return fun _ => pure () }
  let refused := fun (name input : String) (args : List String) => do
    let (code, out, err) ← runCase { services with readStdin := pure input } args
    -- The warning comes first when the text was read, and `fm-decode-ecash` is the only one to print it.
    let message := Error.ecashName.message ++ "\n"
    check s!"ecash in a file name: {name}" (code == 1 && out.isEmpty && (← opened.get) == 0 &&
      (err == message || (args.head? == some "fm-decode-ecash" && err == EcashCli.warning ++ message)))
  let around := fun (text : String) => [text, text ++ ".json", "./" ++ text, "reports/2026/" ++ text ++ ".a.txt"]
  -- Refused from the path alone, with other input and with every command that writes a file.
  let whole := (around (prefixed v1) ++ around (prefixed v2) ++ around (base64 v1) ++
    ["report-" ++ prefixed v2 ++ "_x.json", "x/" ++ (prefixed v1).toUpper])
  for path in whole do
    for args in [["fm-decode-ecash", "-o", path], ["fm-decode-ecash", s!"--output={path}"],
        ["fm-decode-invite", "-o", path], ["fm-encode-invite", "-", "-o", path],
        ["fm-fetch-config", "fed1", "-o", path], ["generate-mnemonic", "-o", path],
        ["decode-uri", "-o", path], ["ln-decode-invoice", s!"-o{path}"],
        ["onchain-create-psbt", "--inputs", "a:0", "--outputs", "a:1", "--psbt-output", path]] do
      refused s!"{args.head!}" "other" args
  -- A piece of the input is enough, glued to other letters or not.
  for input in [prefixed v1, prefixed v2, base64 v1] do
    let piece := ((input.drop 30).take 16).toString
    let spread := (input.take 60).toString ++ "\n" ++ (input.drop 60).toString
    for path in ["report" ++ piece, s!"a/{piece}/b.json", piece.toUpper, "x" ++ input ++ "x.json",
        (input.take 16).toString, (input.takeEnd 16).toString, spread ++ ".json",
        input.map fun c => if c == '/' then '_' else c] do
      refused "a piece" spread ["fm-decode-ecash", "-o", path]
      for command in ["fm-decode-invite", "ln-decode-offer"] do
        refused s!"a piece, {command}" spread [command, "-o", path]
      refused "a piece, fm-fetch-config" "" ["fm-fetch-config", input, "-o", path]
    let short := (piece.take 15).toString
    for path in ["report.json", "./fedimint/ecash-2026-12-25.json", "/srv/Fedimint_reports/ecash v2/total.json",
        short ++ ".json", "fedimint", "-", "a/../b"] do
      let (code, _, err) ← runCase { services with readStdin := pure input } ["fm-decode-ecash", "-o", path]
      check s!"ordinary report name" (code == 0 && err == EcashCli.warning && (← opened.get) == 1)
      opened.set 0
  -- An invite is no secret of this kind, so its report may still be named after it.
  let .ok invite := FedimintInvite.encode ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], none⟩
    | throw (IO.userError "assertion failed: invite fixture")
  let (code, _, _) ← runCase services ["fm-decode-invite", invite, "-o", invite ++ ".json"]
  check "a report named after an invite" (code == 0 && (← opened.get) == 1)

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

/-- The longest accepted text, through the command. No time limit: how long this takes depends on the
machine. A walk that starts again for each character of the path or the input would not finish. -/
private def ecashLongest : IO Unit := do
  let text := prefixed (⟨0, federation⟩ :: List.replicate 7895 ⟨1, 10 :: key ++ signature⟩)
  let full := text ++ "".pushn '\n' (maxTextBytes - text.utf8ByteSize)
  let (code, out, _) ← ecashRun full
  let folders := String.join (List.replicate 1000 "ab/")
  let (named, _, _) ← runCase { productionServices with
    readStdin := pure full, writeFile := fun _ _ => pure () } ["fm-decode-ecash", "-o", folders ++ "report"]
  check "longest ecash" (named == 0 && full.utf8ByteSize == maxTextBytes && code == 0 &&
    ((Json.parse out).toOption.map (·.getObjValD "note_count")) == some (toJson 7895))
  let (code, _, err) ← ecashRun (full ++ "\n")
  check "ecash over the limit" (code == 1 && err.endsWith ((Error.ecash .tooLong).message ++ "\n"))
  IO.println s!"longest ecash: {full.utf8ByteSize} bytes"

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
  ecashReports; ecashRefusals; ecashArguments; ecashNames; ecashFiles; ecashLongest; prefixedInvites

end CyberkrillTests
