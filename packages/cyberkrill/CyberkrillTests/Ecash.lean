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

/-- Runs commands whose file writers only count. Nothing here reaches a network or Bitcoin Core. -/
private structure Naming where
  opened : IO.Ref Nat
  services : Services

private def Naming.new : IO Naming := do
  let opened ← IO.mkRef 0
  return { opened, services := { productionServices with
    writeFile := fun _ _ => opened.modify (· + 1)
    writeOrdinaryFile := fun _ _ _ => opened.modify (· + 1)
    writeSecretFile := fun _ _ _ => opened.modify (· + 1)
    lnurlRequest := fun _ => pure (.error (.transport 7 ""))
    configRequest := fun _ => pure (.error (.transport 7 ""))
    dca := {
      client := fun _ => throw (IO.userError "unexpected Core client")
      call := fun _ _ _ => throw (IO.userError "unexpected Core call")
      request := fun _ => throw (IO.userError "unexpected request")
      home := pure none }
    listUtxos := fun _ _ _ => pure (.error .invalidResult)
    psbt := fun _ _ _ => pure (.error .invalidArguments)
    move := fun _ _ _ => pure (.error .invalidArguments) } }

/-- The command fails, makes no file and prints nothing of the path. `named` asks for the error about
the name. `fm-decode-ecash` may warn first, when it has read the text. -/
private def Naming.refused (n : Naming) (label input : String) (args : List String) (named := true) :
    IO Unit := do
  let (code, out, err) ← runCase { n.services with readStdin := pure input } args
  let message := Error.ecashName.message ++ "\n"
  check s!"{label}: {args.head!} makes no file" (code == 1 && out.isEmpty && (← n.opened.get) == 0)
  check s!"{label}: {args.head!} says why" (!named || err == message ||
    (args.head? == some "fm-decode-ecash" && err == EcashCli.warning ++ message))

private def Naming.allowed (n : Naming) (label input : String) (args : List String) : IO Unit := do
  n.opened.set 0
  let (code, out, err) ← runCase { n.services with readStdin := pure input } args
  check s!"{label}: {args.head!} makes its file" (code == 0 && out.isEmpty &&
    (← n.opened.get) == 1 && !err.contains Error.ecashName.message)
  n.opened.set 0

/-- Every command that names a file or a folder after an argument. -/
private def writers (path : String) : List (List String) :=
  [["fm-decode-ecash", "-o", path], ["fm-decode-ecash", s!"--output={path}"],
    ["fm-decode-invite", "-o", path], ["fm-encode-invite", "-", "-o", path],
    ["fm-fetch-config", "fed1", "-o", path], ["generate-mnemonic", "-o", path],
    ["decode-uri", "-o", path], ["ln-decode-invoice", s!"-o{path}"], ["ln-decode-offer", "-o", path],
    ["ln-decode-lnurl", "-o", path], ["ln-encode-invoice", "-", "-k", "00", "-o", path],
    ["ln-generate-invoice", "a@a.example", "1sat", "-o", path], ["onchain-decode-psbt", "-o", path],
    ["onchain-list-utxos", "--addresses", "a", "-o", path],
    ["onchain-create-psbt", "--inputs", "a:0", "--outputs", "a:1", "-o", path],
    ["onchain-create-psbt", "--inputs", "a:0", "--outputs", "a:1", "--psbt-output", path],
    ["onchain-create-funded-psbt", "--outputs", "a:1", "--psbt-output", path],
    ["onchain-move-utxos", "--inputs", "a:0", "--destination", "a", "--psbt-output", path],
    ["onchain-dca-report", "--descriptor", "a", "-o", path],
    ["onchain-dca-report", "--descriptor", "a", "--cache-dir", path]]

/-- Text in the other Base64 alphabet, and without its padding. -/
private def swapped (text : String) : String :=
  (text.map fun c => if c == '+' then '-' else if c == '/' then '_' else c).replace "=" ""

/-- Ecash is refused from the path alone, whatever touches it. The signature here is spelled with the
characters in which the two Base64 alphabets differ. -/
private def ecashInPaths : IO Unit := do
  let n ← Naming.new
  let note := List.replicate 48 0xfb ++ key
  let slashed := base64 [fourBytes, notes [⟨4, [note]⟩]]
  check "both alphabets" (slashed.contains "+/v7" && slashed.endsWith "=" && (swapped slashed).contains "-_v7")
  for text in [prefixed v1, prefixed v2, (prefixed v1).toUpper, base64 v1, slashed, swapped slashed] do
    for (before, after) in [("", ""), ("reports/2026/", ".a.txt"), ("report-", ".json"), ("ecash", "backup.json"),
        ("fedimint", "0"), ("./A", "+/=")] do
      for args in writers (before ++ text ++ after) do n.refused "ecash in a path" "other" args
    -- The end may be missing, once a spend key has begun.
    for lost in [1, 2, 3, 40] do
      n.refused "cut ecash in a path" "" ["generate-mnemonic", "-o", s!"a{text.dropEnd lost}.json"]
  -- Other text can stand where the end was. Here it fills the second of two notes with a key that is zero.
  let twoNotes := base64 [fourBytes, notes [⟨1, [noteV1, noteV1]⟩]]
  let filled := (twoNotes.take 184).toString.pushn 'A' 46
  check "a filled note is no ecash" (match Ecash.decode (filled ++ "==") with
    | .error .spendKey => true
    | _ => false)
  n.refused "cut ecash and more text" "" ["generate-mnemonic", "-o", filled ++ ".json"]
  -- One part cannot be ecash: nothing names the federation.
  let onePart := Bitcoin.Base64.encode ⟨((writeParts [notes [⟨1, [noteV1]⟩]]).dropLast).toArray⟩
  n.allowed "a single part" "" ["generate-mnemonic", "-o", s!"report-{onePart.replace "/" "_"}.json"]
  let longest := "".pushn 'a' (EcashCli.maxPathBytes - 1)
  n.allowed "the longest path" "" ["generate-mnemonic", "-o", longest]
  for args in writers (longest ++ "a") do
    let (code, out, err) ← runCase n.services args
    check s!"a path no system opens: {args.head!}" (code == 1 && out.isEmpty &&
      err == Error.outputFailure.message ++ "\n" && (← n.opened.get) == 0)

/-- No file is named after a piece of an input that its reader refuses, nor of a secret. -/
private def inputsInPaths : IO Unit := do
  let n ← Naming.new
  for whole in [prefixed v1, prefixed v2, base64 v1] do
    let damaged := (whole.dropEnd 1).toString
    let piece := ((whole.drop 30).take 16).toString
    let spread := (whole.take 60).toString ++ "\n" ++ (whole.drop 60).toString
    for path in ["report" ++ piece, s!"a/{piece}/b.json", piece.toUpper, swapped piece,
        (damaged.takeEnd 16).toString, "x" ++ damaged ++ "x.json"] do
      for input in [whole, spread, damaged] do
        n.refused "a piece" input ["fm-decode-ecash", "-o", path]
        for command in ["fm-decode-invite", "ln-decode-offer", "ln-decode-invoice", "ln-decode-lnurl", "decode-uri"] do
          n.refused "a piece" input [command, "-o", path]
        n.refused "a piece" "" ["fm-fetch-config", input, "-o", path]
        n.refused "address" "" ["ln-generate-invoice", input, "1sat", "-o", path]
        n.refused "amount" "" ["ln-generate-invoice", "a@a.example", input, "-o", path]
        n.refused "comment" "" ["ln-generate-invoice", "a@a.example", "1sat", "-c", input, "-o", path]
        -- Bitcoin Core reads these, and the file waits for its answer.
        for args in [["onchain-list-utxos", "--addresses", input], ["onchain-list-utxos", "--descriptor", input],
            ["onchain-list-utxos", "--addresses", "a", "--network", input],
            ["onchain-create-psbt", "--inputs", input, "--outputs", "a:1"],
            ["onchain-create-psbt", "--inputs", "a:0", "--outputs", input],
            ["onchain-move-utxos", "--inputs", "a:0", "--fee", "1sat", "--destination", input]] do
          n.refused "text for Bitcoin Core" "" (args ++ ["-o", path]) (named := false)
        n.refused "ignored descriptor" "" ["onchain-create-psbt", "--inputs", "a:0", "--outputs", "a:1",
          "--descriptor", input, "-o", path]
  let secret := "0123456789abcdef0123456789abcdef"
  for args in [["ln-encode-invoice", "-", "-k", secret], ["ln-encode-invoice", "x", "--private-key-file", "-"],
      ["onchain-list-utxos", "--addresses", "a", "--rpc-user", "u", "--rpc-password", secret],
      ["onchain-dca-report", "--descriptor", "a", "--rpc-user", secret, "--rpc-password", "p"]] do
    let services := { n.services with readFile := fun _ => pure "{}" }
    { n with services }.refused "a secret" secret (args ++ ["-o", s!"x{secret}.json"])
  let walletFile := { n.services with readFile := fun _ => pure (base64 v1) }
  { n with services := walletFile }.refused "a wallet file" ""
    ["onchain-list-utxos", "--wallet-file", "w", "-o", ((base64 v1).drop 40).toString] (named := false)

/-- No file is named after an invite that holds an API secret, nor after the secret. -/
private def secretInvitesInPaths : IO Unit := do
  let n ← Naming.new
  let secret := "made-up API secret"
  let invite : Invite := ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], some secret⟩
  let fed1 ← getOk "invite with a secret" (FedimintInvite.encode invite)
  let json := InviteCli.render invite
  for text in [fed1, prefixed (inviteRawParts invite ⟨federation.toArray⟩)] do
    for path in [text ++ ".json", s!"a/{(text.drop 60).take 16}", "MADE-UP API SECRET"] do
      for command in ["fm-decode-invite", "fm-fetch-config"] do
        n.refused "an invite with a secret" "" [command, text, "-o", path]
  for path in [secret, s!"x{secret}.txt"] do
    for extra in [[], ["--skip-api-secret"]] do
      n.refused "the secret of an invite" json (["fm-encode-invite", "-", "-o", path] ++ extra)
  n.refused "the invite it writes" json ["fm-encode-invite", "-", "-o", fed1]
  -- The name may show what is left without the secret, and a secret under 16 characters is not found.
  let plain ← getOk "invite without a secret" (FedimintInvite.encode { invite with apiSecret := none })
  n.allowed "an invite without its secret" json ["fm-encode-invite", "-", "--skip-api-secret", "-o", plain]
  n.allowed "a short secret" (InviteCli.render { invite with apiSecret := some "short secret" })
    ["fm-encode-invite", "-", "-o", "short secret"]

/-- An input its reader accepts may give the report its name, and ordinary names pass. -/
private def ordinaryPaths : IO Unit := do
  let n ← Naming.new
  let short := (((prefixed v1).drop 30).take 15).toString
  for path in ["report.json", "./fedimint/ecash-2026-12-25.json", "/srv/Fedimint_reports/ecash v2/total.json",
      short ++ ".json", "fedimint", "-", "a/../b"] do
    n.allowed "ordinary name" (prefixed v1) ["fm-decode-ecash", "-o", path]
  let .ok invite := FedimintInvite.encode ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], none⟩
    | throw (IO.userError "assertion failed: invite fixture")
  let long := prefixed (inviteRawParts ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], none⟩ ⟨federation.toArray⟩)
  let rows ← getOk "BOLT rows" ((← load "../lightning/test-data/bolt11.json").getObjValAs? (Array Json) "valid")
  let invoice ← text rows[0]! "invoice"
  for (command, input) in [("fm-decode-invite", invite), ("fm-decode-invite", long),
      ("fm-decode-invite", long.toUpper), ("ln-decode-invoice", invoice),
      ("ln-decode-invoice", invoice.toUpper), ("decode-uri", s!"bitcoin:?lightning={invoice}")] do
    n.allowed "named after its input" "" [command, input, "-o", input ++ ".json"]
  for (args, reason) in [
      (["fm-fetch-config", invite, "-o", invite ++ ".json"], "fmAllGuardiansFailed: fmTransport"),
      (["ln-generate-invoice", "someone@wallet.example", "1sat", "-o", "someone@wallet.example.json"],
        "lnurlTransport:")] do
    let (code, out, err) ← runCase n.services args
    check s!"{args.head!}: a matching name reaches the request without writing"
      (code == 1 && out.isEmpty && err.startsWith reason && (← n.opened.get) == 0)
  let address := "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"
  let accepting := { n.services with listUtxos := fun _ _ _ => pure (.ok .null) }
  { n with services := accepting }.allowed "named after an address" ""
    ["onchain-list-utxos", "--addresses", address, "-o", address ++ ".json"]

/-- Made-up names from a fixed seed: 2,000 around ecash, whole or cut, of which none makes a file, and
2,000 of the kinds people use, of which none is refused. -/
private def randomPaths : IO Unit := do
  let n ← Naming.new
  let gen ← IO.mkRef (mkStdGen 20261225)
  let pick := fun (bound : Nat) => gen.modifyGet fun g => randNat g 0 (bound - 1)
  let chars := fun (alphabet : String) (count : Nat) => do
    let letters := alphabet.toList.toArray
    return String.ofList (← (List.range count).mapM fun _ => return letters[← pick letters.size]!)
  let bytes := fun (count : Nat) => (List.range count).mapM fun _ => return UInt8.ofNat (← pick 256)
  let base32 := "0123456789abcdefghijklmnopqrstuv"
  let letters := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  for i in [:2000] do
    let (spendKey, id, note) := (1 :: (← bytes 31), ← bytes 32, ← bytes 48)
    let (exponent, form, order, change, lost) := (← pick 40, i % 3, ← pick 2, ← pick 3, 1 + (← pick 8))
    let one := notes [⟨2 ^ exponent, [note ++ spendKey]⟩]
    let parts := if form == 0 then [⟨0, id⟩, ⟨1, UInt8.ofNat exponent :: spendKey ++ note⟩]
      else if order == 0 then [⟨1, id.take 4⟩, one] else [one, ⟨2, [1, 0, 1, 0x61, 0] ++ id⟩]
    let text := if form == 2 then base64 parts else prefixed parts
    let text := if change == 0 then text else if change == 1 then (text.dropEnd lost).toString
      else if form == 2 then swapped text else text.toUpper
    let path := (← chars (letters ++ "-_/. ") (← pick 40)) ++ text ++ (← chars (letters ++ "-_/. =") (← pick 40))
    n.refused s!"random ecash {i}" "" ["generate-mnemonic", "-o", "x" ++ path]
  for i in [:2000] do
    let hex := "0123456789abcdef"
    let name ← match i % 8 with
      | 0 => pure <| s!"20{← chars "0123456789" 2}-0{1 + (← pick 9)}-1{← pick 10}T{← chars "0123" 6}Z"
      | 1 => pure <| "-".intercalate (← [8, 4, 4, 4, 12].mapM (chars hex))
      | 2 => chars hex 64
      | 3 => pure <| "bc1p" ++ (← chars "qpzry9x8gf2tvdw0s3jn54khce6mua7l" 58)
      | 4 => pure <| "1" ++ (← chars "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz" 33)
      | 5 => pure <| "lnbc" ++ (← chars "qpzry9x8gf2tvdw0s3jn54khce6mua7l" 240)
      | 6 =>
        let url := "wss://" ++ (← chars base32 12) ++ ".example/"
        pure <| prefixed (inviteRawParts ⟨"", [⟨0, url⟩, ⟨1, url⟩], none⟩ ⟨(← bytes 32).toArray⟩)
      | _ => pure <| "/".intercalate (← (List.range 12).mapM fun _ => chars (letters ++ "-_ ") 20)
    n.allowed s!"random name {i}" "" ["generate-mnemonic", "-o", s!"reports/{name}.json"]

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

/-- Both text forms of an invite print the same, and both are refused when their contents are damaged,
although a guardian's address is still in them. -/
private def invites : IO Unit := do
  let invite : Invite := ⟨Ecash.hex federation, [⟨2, "wss://a.example/"⟩], some "s"⟩
  let raw := inviteRawParts invite ⟨federation.toArray⟩
  let fed1 := fun (payload : List UInt8) =>
    Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 ⟨payload.toArray⟩) .bech32m
  let text := prefixed raw
  check "invite text" ((FedimintInvite.encode invite).toOption == some (fed1 (writeParts raw)))
  for input in [text, text.toUpper ++ "\n", fed1 (writeParts raw), (fed1 (writeParts raw)).toUpper] do
    let (code, out, _) ← runCase productionServices ["fm-decode-invite", input]
    check "invite fields" (code == 0 && out == InviteCli.render invite)
  let damaged := (writeParts raw).dropLast
  -- Ecash starts with the same prefix, so it can end up here by mistake.
  for (name, input) in [("damaged prefixed invite", Base32.encodePrefixed damaged),
      ("damaged fed1 invite", fed1 damaged), ("v1 ecash", prefixed v1), ("v2 ecash", prefixed v2),
      ("a mistyped invite", fed1 (writeParts raw) ++ "q"), ("other text", "\x1b[31mlnbc1qqqqqq")] do
    for command in ["fm-decode-invite", "fm-fetch-config"] do
      let (code, out, err) ← runCase productionServices [command, input]
      check s!"{name} {command}: {err}" (code == 1 && out.isEmpty && err.startsWith "invalidInvite: " &&
        err.toList.all fun c => c == '\n' || 32 ≤ c.toNat && c.toNat < 127)
  let (_, _, err) ← runCase productionServices ["fm-decode-invite",
    prefixed (raw.take 2 ++ [⟨2, "old".toUTF8.data.toList⟩])]
  check "a secret written the old way" (err == "invalidInvite: " ++ PartError.secret.message ++ "\n")

def ecash : IO Unit := do
  ecashReports; ecashRefusals; ecashArguments; ecashInPaths; inputsInPaths; secretInvitesInPaths; ordinaryPaths; randomPaths; ecashFiles; ecashLongest; invites

end CyberkrillTests
