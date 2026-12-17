/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

private def generateTo (path : String) : IO (UInt32 × String × String) := do
  let rows ← getOk "private output fixture" ((← load "../bitcoin/test-data/bip39-english-vectors.json").getArr?)
  let entropy ← bytes rows[0]! "entropy"
  runCase { productionServices with entropy := fun _ => pure entropy }
    ["generate-mnemonic", "-w", "12", "-o", path]

/-- Child entry: write published entropy through the production writer, printing no phrase. -/
def privateOutputChild (path : String) : IO UInt32 := return (← generateTo path).1

/-- The C writer creates owner-only files whatever the umask, and never touches an
existing leaf or follows a link. -/
def privateOutput : IO Unit := IO.FS.withTempDir fun dir => do
  let created := (dir / "created.json").toString
  let child ← IO.Process.output { cmd := "sh", args := #["-c",
    "umask 000; exec \"$0\" --private-output \"$1\"", (← IO.appPath).toString, created] }
  check "private output created" (child.exitCode == 0 && child.stdout.isEmpty && child.stderr.isEmpty)
  let mode ← IO.Process.output { cmd := "stat", args := #["-c", "%a", created] }
  check "private output mode under umask 000" (mode.stdout.trimAscii.toString == "600")
  let phrase ← getOk "private output JSON" (Json.parse (← IO.FS.readFile created))
  check "private output contents" ((phrase.getObjValAs? Nat "words").toOption == some 12)
  let existing := dir / "existing"
  IO.FS.writeFile existing "unchanged"
  IO.FS.createDir (dir / "directory")
  for (target, link) in [("existing", "link"), ("absent", "dangling")] do
    let made ← IO.Process.output { cmd := "ln", args := #["-s", target, (dir / link).toString] }
    check "private output link fixture" (made.exitCode == 0)
  for leaf in ["existing", "link", "dangling", "directory"] do
    let (status, out, err) ← generateTo (dir / leaf).toString
    check s!"private output refuses {leaf}" (status == 1 && out.isEmpty &&
      err == Error.outputPathExists.message ++ "\n")
  check "private output keeps existing contents" ((← IO.FS.readFile existing) == "unchanged")
  check "private output never follows a dangling link" (!(← (dir / "absent").pathExists))
  let (status, out, err) ← generateTo ((dir / "nul").toString ++ "\x00suffix")
  check "private output refuses NUL" (status == 1 && out.isEmpty && err == Error.outputFailure.message ++ "\n")
  check "private output NUL creates nothing" (!(← (dir / "nul").pathExists))
  IO.println "private output: owner-only creation, 4 existing-leaf refusals, NUL refusal"

end CyberkrillTests
