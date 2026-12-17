/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
namespace CyberkrillTests
open Cyberkrill Lean

/-- Every published English vector through the real dispatch, to stdout and to a file. -/
def mnemonicVectors : IO Unit := do
  let rows ← getOk "English rows" ((← load "../bitcoin/test-data/bip39-english-vectors.json").getArr?)
  for i in [:rows.size] do
    let entropy ← bytes rows[i]! "entropy"
    let phrase ← text rows[i]! "mnemonic"
    let words := (phrase.splitOn " ").length
    let requested ← IO.mkRef ([] : List Nat)
    let services := { productionServices with entropy := fun n => do
      requested.modify (n :: ·)
      return entropy }
    let args := ["generate-mnemonic", "--words", toString words]
    let (status, stdout, stderr) ← runCase services args
    check s!"mnemonic status {i}" (status == 0 && stderr.isEmpty && (← requested.get) == [entropy.size])
    check s!"mnemonic value {i}" ((Json.parse stdout).toOption == some (Json.mkObj
      [("mnemonic", toJson phrase), ("words", toJson words), ("entropy_bits", toJson (entropy.size * 8))]))
    IO.FS.withTempDir fun dir => do
      let path := dir / "mnemonic.json"
      let (status, out, err) ← runCase services (args ++ ["--output", path.toString])
      check s!"mnemonic file {i}" (status == 0 && out.isEmpty && err.isEmpty &&
        (← IO.FS.readFile path) == stdout)
    if words == 24 then
      check s!"mnemonic default 24 {i}" ((← runCase services ["generate-mnemonic"]) == (0, stdout, ""))
  counted "mnemonic published vectors" rows.size 24

def wordCountRejections : IO Unit := do
  let invalid := ["1_2", "1_5", "1_8", "2_1", "2_4", "", "+", "++12", "+1_2",
    " 12", "12 ", "１２", "12.0", "4294967296", "0", "13", "-12"]
  counted "mnemonic word-count rejections" invalid.length 17
  for i in [:invalid.length] do
    let calls ← IO.mkRef 0
    let services := { productionServices with entropy := fun _ => do
      calls.modify (· + 1)
      -- Published all-zero 128-bit entropy; never draw fresh bytes on this path.
      return ByteArray.mk (Array.replicate 16 0) }
    let (status, out, err) ← runCase services ["generate-mnemonic", "-w", invalid[i]!]
    check s!"word-count rejection before entropy {i}" (status == 1 && out.isEmpty &&
      err == Error.invalidWordCount.message ++ "\n" && (← calls.get) == 0)

def mnemonicErrors : IO Unit := do
  counted "mnemonic boundary paths" 6 6
  let calls ← IO.mkRef 0
  let throwing := { productionServices with entropy := fun _ => do
    calls.modify (· + 1); throw (IO.userError "sensitive-sentinel") }
  let (status, out, err) ← runCase throwing ["generate-mnemonic", "-w", "11"]
  check "mnemonic validate before entropy" (status == 1 && out.isEmpty &&
    (← calls.get) == 0 && err == Error.invalidWordCount.message ++ "\n")
  let (status, out, err) ← runCase throwing ["generate-mnemonic"]
  check "mnemonic entropy error" (status == 1 && out.isEmpty && err == Error.entropyFailure.message ++ "\n")
  let short := { productionServices with entropy := fun _ => pure ByteArray.empty }
  let (status, out, err) ← runCase short ["generate-mnemonic"]
  check "mnemonic short read" (status == 1 && out.isEmpty && err == Error.shortEntropy.message ++ "\n")
  let published ← getOk "English rows" ((← load "../bitcoin/test-data/bip39-english-vectors.json").getArr?)
  counted "existing English" published.size 24
  let e ← bytes published[0]! "entropy"
  let services := { productionServices with entropy := fun _ => pure e }
  IO.FS.withTempDir fun dir => do
    let (status, out, err) ← runCase services ["generate-mnemonic", "-w", "12", "-o", (dir / "missing" / "child").toString]
    check "mnemonic file failure secret free" (status == 1 && out.isEmpty && err == Error.outputFailure.message ++ "\n")
  let errors ← IO.mkRef ""
  let status ← runWith version { services with
    stdout := fun _ => throw (IO.userError "sensitive-sentinel")
    stderr := fun s => errors.modify (· ++ s) } ["generate-mnemonic", "-w", "12"]
  check "mnemonic stdout failure secret free" (status == 1 && (← errors.get) == Error.outputFailure.message ++ "\n")
  let outputPath ← IO.mkRef ""
  let (status, out, err) ← runCase { services with writeFile := fun path _ => outputPath.set path }
    ["generate-mnemonic", "-w", "12", "--output=-name"]
  check "mnemonic output path preservation" (status == 0 && out.isEmpty && err.isEmpty &&
    (← outputPath.get) == "-name")
end CyberkrillTests
