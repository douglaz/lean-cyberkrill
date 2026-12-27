/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.JsonText

namespace CyberkrillTests
open Cyberkrill Lean

def outputTokens : List String :=
  ["-w", "--words", "--seed", "-name", "-h", "--help", "--output", "-o", "--"]

/-- Each selector runs its own dispatch, so one refusal cannot mask another. -/
def outputRefusal (i : Nat) : IO Unit := do
  check "output refusal selector" (i < 18)
  let alias := if i < 9 then "-o" else "--output"
  let calls ← IO.mkRef 0
  let writes ← IO.mkRef 0
  let services := { productionServices with
    entropy := fun _ => do
      calls.modify (· + 1)
      -- Published all-zero 256-bit entropy; output is captured, never printed.
      return ByteArray.mk (Array.replicate 32 0)
    writeFile := fun _ _ => writes.modify (· + 1) }
  let (status, out, err) ← runCase services
    ["generate-mnemonic", alias, outputTokens[i % 9]!]
  -- Separate assertions identify every boundary property even on a selected run.
  check s!"output refusal {i} status" (status == 1)
  check s!"output refusal {i} stdout" out.isEmpty
  check s!"output refusal {i} error" (err == Error.invalidArguments.message ++ "\n")
  check s!"output refusal {i} entropy" ((← calls.get) == 0)
  check s!"output refusal {i} writes" ((← writes.get) == 0)

def outputEqualsCases : List (List String × String) :=
  [(["-o-name=a"], "-name=a"), (["-ofoo=bar"], "foo=bar"),
   (["-oordinary=name"], "ordinary=name"), (["-o-name=a=b"], "-name=a=b"),
   (["-o=-name=a"], "-name=a"), (["--output=-name=a"], "-name=a"),
   (["-o=foo=bar=baz"], "foo=bar=baz"), (["--output=foo=bar=baz"], "foo=bar=baz")]

/-- Literal equals bytes pass through the actual parser, dispatch and writer. -/
def outputEquals (i : Nat) : IO Unit := do
  check "output equals selector" (i < outputEqualsCases.length)
  let published ← getOk "output equals published rows"
    ((← load "../bitcoin/test-data/bip39-english-vectors.json").getArr?)
  counted "output equals published rows" published.size 24
  let entropy ← bytes published[0]! "entropy"
  let phrase ← text published[0]! "mnemonic"
  let expected := (Json.mkObj [("mnemonic", toJson phrase), ("words", toJson (12 : Nat)),
    ("entropy_bits", toJson (128 : Nat))]).compress ++ "\n"
  let calls ← IO.mkRef (#[] : Array Nat)
  let files ← IO.mkRef (#[] : Array (String × String))
  let (args, path) := outputEqualsCases[i]!
  let (status, out, err) ← runCase { productionServices with
    entropy := fun n => do
      calls.modify (·.push n)
      return entropy
    writeFile := fun p s => files.modify (·.push (p, s)) }
    (["generate-mnemonic", "-w", "12"] ++ args)
  check s!"output equals {i} status" (status == 0)
  check s!"output equals {i} stdout" out.isEmpty
  check s!"output equals {i} stderr" err.isEmpty
  check s!"output equals {i} exact path and JSON" ((← files.get) == #[(path, expected)])
  check s!"output equals {i} entropy size and calls" ((← calls.get) == #[16])

def outputEqualsAll : IO Unit := do
  counted "output attached equals paths" outputEqualsCases.length 8
  for i in [:outputEqualsCases.length] do outputEquals i

def outputBoundaries : IO Unit := do
  counted "output option-token refusals" (outputTokens.length * 2) 18
  for i in [:18] do outputRefusal i
  let missing := [["-o"], ["--output"]]
  let duplicates := [["-o", "a", "-o", "b"], ["-o", "a", "--output", "b"],
    ["--output=a", "-o", "b"], ["--output=a", "--output=b"]]
  counted "output missing values" missing.length 2
  counted "output duplicates" duplicates.length 4
  let calls ← IO.mkRef 0
  let writes ← IO.mkRef 0
  let services := { productionServices with
    entropy := fun _ => do
      calls.modify (· + 1)
      return ByteArray.mk (Array.replicate 32 0)
    writeFile := fun _ _ => writes.modify (· + 1) }
  for i in [:(missing ++ duplicates).length] do
    let (status, out, err) ← runCase services ("generate-mnemonic" :: (missing ++ duplicates)[i]!)
    check s!"output malformed {i}" (status == 1 && out.isEmpty &&
      err == Error.invalidArguments.message ++ "\n" && (← calls.get) == 0 && (← writes.get) == 0)
  -- Exact published phrase is read from the existing fixture, never recorded anew.
  let published ← getOk "output published rows" ((← load "../bitcoin/test-data/bip39-english-vectors.json").getArr?)
  counted "output published rows" published.size 24
  let entropy ← bytes published[0]! "entropy"
  let phrase ← text published[0]! "mnemonic"
  let expected := (Json.mkObj [("mnemonic", toJson phrase), ("words", toJson (12 : Nat)),
    ("entropy_bits", toJson (128 : Nat))]).compress ++ "\n"
  let controls := [(["-o", "ordinary.json"], "ordinary.json"),
    (["--output", "ordinary.json"], "ordinary.json"),
    (["-o", "-"], "-"), (["--output", "-"], "-"),
    (["--output=-name"], "-name"), (["-o=-name"], "-name"),
    (["-o-name"], "-name"), (["--output=--words"], "--words"),
    (["-o=--words"], "--words"), (["-o--words"], "--words"),
    (["--output= a=b \t"], " a=b \t"), (["-o", "a=b \t"], "a=b \t")]
  counted "output literal path controls" controls.length 12
  for i in [:controls.length] do
    let (args, path) := controls[i]!
    calls.set 0
    let files ← IO.mkRef (#[] : Array (String × String))
    let (status, out, err) ← runCase { services with
      entropy := fun n => do
        calls.modify (· + 1)
        check s!"output control {i} entropy size" (n == 16)
        return entropy
      writeFile := fun p s => files.modify (·.push (p, s)) }
      (["generate-mnemonic", "-w", "12"] ++ args)
    check s!"output control {i} routing" (status == 0 && out.isEmpty && err.isEmpty)
    check s!"output control {i} exact path and JSON" ((← files.get) == #[(path, expected)])
    check s!"output control {i} entropy calls" ((← calls.get) == 1)
  outputEqualsAll

private def ordinaryReportArgs : List String :=
  ["decode-uri", "bitcoin:?sp=payment&label=" ++ "".pushn 'x' 1600]

def ordinaryOutputChild (path : String) : IO UInt32 :=
  runWith version productionServices (ordinaryReportArgs ++ ["-o", path])

def ordinaryOutputFiles : IO Unit := IO.FS.withTempDir fun dir => do
  let (status, report, err) ← runCase productionServices ordinaryReportArgs
  check "ordinary output report exceeds the file size limit" (status == 0 && err.isEmpty &&
    report.utf8ByteSize > 1024)
  IO.FS.writeFile (dir / "expected") report
  let result ← IO.Process.output { cmd := "sh", args := #["-c", r#"
set -eux
cd "$1"
write() { "$0" --ordinary-output "$1"; }
printf old > limited
if (trap '' XFSZ; ulimit -f 1; write limited); then exit 1; fi
test "$(cat limited)" = old
for mask in 022 077; do
  (umask "$mask"; write "new-$mask")
  cmp expected "new-$mask"
done
test "$(stat -c %a new-022)" = 644
test "$(stat -c %a new-077)" = 600
umask 022
for mode in 600 640; do
  printf old > target
  chmod "$mode" target
  before=$(stat -c '%d:%i:%u:%g' target)
  ln -s target link
  write link
  test -L link
  test "$(stat -c %a target)" = "$mode"
  test "$(stat -c '%d:%i:%u:%g' target)" != "$before"
  test "$(stat -c '%u:%g' target)" = "${before#*:*:}"
  cmp expected target
  rm link
done
ln -s absent dangling
write dangling
test -L dangling
cmp expected absent
ln target hard
before=$(stat -c %i target)
write target
test "$(stat -c %i target)" = "$before"
cmp expected hard
mkdir shared-dir
# A sandbox may allow sticky directories and forbid setting setgid.
chmod 3700 shared-dir 2>/dev/null || chmod 1700 shared-dir
printf old > shared-dir/write-only
chmod 200 shared-dir/write-only
write shared-dir/write-only
test "$(stat -c %a shared-dir/write-only)" = 200
chmod 600 shared-dir/write-only
chmod 500 shared-dir
before=$(stat -c %i shared-dir/write-only)
write shared-dir/write-only
cmp expected shared-dir/write-only
if [ ! -w shared-dir ]; then
  test "$(stat -c %i shared-dir/write-only)" = "$before"
fi
chmod 700 shared-dir
long=$(printf '%0255d' 0)
write "./$long"
cmp expected "$long"
(
  odd=$(printf 'non-utf8-\377')
  trap 'rm -f -- raw-name-link "$odd"' EXIT
  printf old > "$odd"
  ln -s "$odd" raw-name-link
  write raw-name-link
  test -L raw-name-link
  cmp expected "$odd"
)
for path in . .. absent-dir/; do
  if write "$path"; then exit 1; fi
done
test ! -e absent-dir
if write /dev/full; then exit 1; fi
printf old > locked
chmod 400 locked
if [ ! -w locked ]; then
  if write locked; then exit 1; fi
  test "$(cat locked)" = old
fi
{ printf before; cat expected; printf after; } > expected-shared
for path in /dev/stdout /dev/fd/1 /proc/self/fd/1 shared; do
  { printf before; write "$path"; printf after; } > shared
  cmp expected-shared shared
  printf before > shared
  { write "$path"; printf after; } >> shared
  cmp expected-shared shared
done
printf before > shared
sh -c 'exec "$0" --ordinary-output /dev/stderr 1<shared 2>>shared' "$0"
{ printf before; cat expected; } | cmp - shared
for path in /dev/stderr /proc/self/fd/./2; do
  printf before > shared
  sh -c 'exec "$0" --ordinary-output "$1" 1<>shared 2>>shared' "$0" "$path"
  { printf before; cat expected; } | cmp - shared
done
test -z "$(find . -name '.cyberkrill-*.tmp' -print)"
mkdir collisions
printf old > collisions/target
collision_status=0
(cd collisions && sh -ec '
  n=0
  while [ "$n" -lt 128 ]; do
    : > ".cyberkrill-$$-$n.tmp"
    n=$((n + 1))
  done
  exec "$0" --ordinary-output target 2>../collision.err
' "$0") || collision_status=$?
test "$collision_status" = 1
test "$(cat collision.err)" = "outputFailure: Cannot write output"
test "$(cat collisions/target)" = old
"#, (← IO.appPath).toString, dir.toString] }
  check s!"ordinary writer file rules: {result.stderr}" (result.exitCode == 0 && result.stdout.isEmpty)
  let (status, _, err) ← runCase productionServices (ordinaryReportArgs ++ ["-o", (dir / "nul").toString ++ "\x00suffix"])
  check "ordinary writer refuses NUL" (status == 1 && err == Error.outputFailure.message ++ "\n" &&
    !(← (dir / "nul").pathExists))

/-- A new file for an invite with an API secret belongs to its owner alone, whatever the umask. No step
of the writer changes the mode of a new file, so it never was readable by others. Without a secret, and
for a file that exists, the mode is as it was. -/
def secretOutputFiles : IO Unit := IO.FS.withTempDir fun dir => do
  let rows ← getOk "invite rows" ((← load "../fedimint-invite/test-data/primary.json").getArr?)
  let json := (← getOk "invite JSON" (rows[1]!.getObjVal? "decoded")).compress
  let invite ← getOk "invite with a secret" (InviteCli.encode json false)
  IO.FS.writeFile (dir / "invite.json") json
  let result ← IO.Process.output { cmd := "sh", args := #["-c", r#"
set -eux
cd "$1"
decode() { "$0" --command fm-decode-invite "$1" -o "$2"; }
encode() { "$0" --command fm-encode-invite invite.json "$@"; }
mode() { test "$(stat -c %a "$1")" = "$2"; }
umask 000
decode "$2" decoded; mode decoded 600; grep -q api_secret decoded
encode -o encoded; mode encoded 600; test "$(cat encoded)" = "$2"
encode --skip-api-secret -o skipped; mode skipped 666
decode "$(cat skipped)" plain; mode plain 666
ln -s target dangling
encode -o dangling; mode target 600
chmod 640 target
encode -o target; mode target 640; test "$(cat target)" = "$2"
"#, (← IO.appPath).toString, dir.toString, invite] }
  check s!"files that hold an API secret: {result.stderr}" (result.exitCode == 0 && result.stdout.isEmpty)

/-- Failures injected at the request boundary, with the real writer and existing files. -/
def outputRequestFailures : IO Unit := IO.FS.withTempDir fun dir => do
  let invites ← getOk "published invites" ((← load "../fedimint-invite/test-data/primary.json").getArr?)
  let invite ← text invites[0]! "encoded"
  let report := (dir / "report").toString
  let raw := (dir / "raw").toString
  let services := { productionServices with
    configRequest := fun _ => pure (.error (.transport 7 ""))
    lnurlRequest := fun _ => pure (.error (.transport 7 ""))
    coreClient := fun _ => pure { url := "unused" }
    listUtxos := fun _ _ _ => pure (.error .transport)
    psbt := fun _ _ _ => pure (.error (.onchain CoreRpc.Error.transport.message))
    move := fun _ _ _ => pure (.error (.onchain CoreRpc.Error.transport.message)) }
  let psbt := ["--inputs", "input:0", "--outputs", "destination:1sat"]
  let rawFlag := ["--psbt-output", raw]
  IO.FS.writeFile report "old report"
  IO.FS.writeFile raw "old PSBT"
  for (args, reason) in [
      (["fm-fetch-config", invite], "fmAllGuardiansFailed: fmTransport"),
      (["ln-generate-invoice", "user@wallet.example", "1sat"], "lnurlTransport:"),
      (["onchain-list-utxos", "--addresses", "address"], "rpcTransport:"),
      ("onchain-create-psbt" :: psbt ++ rawFlag, "rpcTransport:"),
      ("onchain-create-funded-psbt" :: psbt ++ rawFlag, "rpcTransport:"),
      (["onchain-move-utxos", "--inputs", "input:0", "--destination", "address",
        "--fee", "1sat"] ++ rawFlag, "rpcTransport:")] do
    let (status, out, err) ← runCase services (args ++ ["-o", report])
    check s!"{args.head!}: request failure preserves files" (status == 1 && out.isEmpty &&
      err.startsWith reason && (← IO.FS.readFile report) == "old report" &&
      (← IO.FS.readFile raw) == "old PSBT")
  let ready := { services with psbt := fun _ _ _ => pure (.ok ⟨"new PSBT", 0, .null⟩) }
  let common := "onchain-create-psbt" :: psbt
  let (status, out, err) ← runCase ready (common ++ ["-o", report, "--psbt-output", "/dev/full"])
  check "raw PSBT failure leaves report alone" (status == 1 && out.isEmpty &&
    err == Error.outputFailure.message ++ "\n" && (← IO.FS.readFile report) == "old report")
  let (status, out, err) ← runCase ready (common ++ ["-o", "/dev/full"] ++ rawFlag)
  check "raw PSBT written before a report that fails" (status == 1 && out.isEmpty &&
    err == Error.outputFailure.message ++ "\n" && (← IO.FS.readFile raw) == "new PSBT")

/-- `-o` naming a file the command read, under any name, is refused and every file stays as it was.
The key is the BOLT #11 specification's published example and the PSBT is BIP174's. -/
def outputIsInput : IO Unit := IO.FS.withTempDir fun dir => do
  let path := fun (name : String) => (dir / name).toString
  let rows ← getOk "BOLT rows" ((← load "../lightning/test-data/bolt11.json").getObjValAs? (Array Json) "nfields")
  let (_, invoice, _) ← runCase productionServices ["ln-decode-invoice", ← text rows[0]! "invoice"]
  let invites ← getOk "published invites" ((← load "../fedimint-invite/test-data/primary.json").getArr?)
  let files := [("psbt", "cHNidP8BAAoAAAAAAAAAAAAAAA=="), ("invoice", invoice),
    ("key", "e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734"),
    ("invite", (← getOk "invite JSON" (invites[0]!.getObjVal? "decoded")).compress),
    ("wallet", frozenkrillText "frozenkrill" "0"), (".cookie", "user:password")]
  for (name, content) in files do IO.FS.writeFile (dir / name) content
  IO.setAccessRights (dir / "key") { user := { read := true } }
  IO.FS.hardLink (dir / "psbt") (dir / "hard")
  IO.FS.createDir (dir / "null")
  for (target, link) in [("psbt", "link"), ("/dev/null", "null/.cookie")] do
    discard <| IO.Process.run { cmd := "ln", args := #["-s", target, path link] }
  let services := { productionServices with listUtxos := fun _ _ _ => pure (.ok .null) }
  let unchanged := files.allM fun (name, content) => return (← IO.FS.readFile (dir / name)) == content
  let decode := ["onchain-decode-psbt", path "psbt"]
  let sign := ["ln-encode-invoice", path "invoice", "--private-key-file", path "key"]
  let list := ["onchain-list-utxos", "--addresses", "a", "--bitcoin-dir"]
  let cases := [(decode, "psbt"), (decode, "link"), (decode, "hard"), (decode, "null/../psbt"),
    (sign, "invoice"), (sign, "key"), (["fm-encode-invite", path "invite"], "invite"),
    (["onchain-list-utxos", "--wallet-file", path "wallet"], "wallet"), (list ++ [dir.toString], ".cookie")]
  for (args, output) in cases do
    let (status, out, err) ← runCase services (args ++ ["-o", path output])
    check s!"{args.head!}: output {output} is an input: {err}" (status == 1 && out.isEmpty &&
      err == Error.outputIsInput.message ++ "\n" && (← unchanged))
  let binary := ((← IO.appPath).withFileName "cyberkrill").toString
  let piped ← IO.Process.output { cmd := "sh", args := #["-c",
    "exec \"$0\" onchain-decode-psbt -o \"$1\" < \"$1\"", binary, path "psbt"] }
  check "output is the redirected standard input" (piped.exitCode == 1 && piped.stdout.isEmpty &&
    piped.stderr == Error.outputIsInput.message ++ "\n" && (← unchanged))
  let (status, _, err) ← runCase services (list ++ [path "null", "-o", "/dev/null"])
  check s!"a device may be both: {err}" (status == 0 && err.isEmpty)
  IO.FS.writeFile (dir / "other") "old"
  let (status, _, err) ← runCase services (decode ++ ["-o", path "other"])
  check "another existing file is replaced" (status == 0 && err.isEmpty && (← unchanged) &&
    (← IO.FS.readFile (dir / "other")).startsWith "{")
  counted "outputs that are inputs" (cases.length + 1) 10

end CyberkrillTests
