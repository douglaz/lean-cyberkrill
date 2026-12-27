/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lean.Data.Json

/-! Shared by the Local suite and the Live suite: run the built `cyberkrill` binary as a child
process and check what it prints. Nothing here imports the app, so a suite sees only what a
person at a shell would see. -/

namespace CyberkrillTests.Suite
open Lean

/-- A finished child process, with the command line that started it. -/
structure Run where
  cmd : String
  args : Array String
  exitCode : UInt32
  stdout : String
  stderr : String

/-- At most the first `limit` characters, with a mark when text was cut. -/
def clip (text : String) (limit : Nat := 2000) : String :=
  if text.length ≤ limit then text else String.ofList (text.toList.take limit) ++ " […]"

def Run.describe (r : Run) : String :=
  s!"$ {r.cmd} {String.intercalate " " r.args.toList}\nexit {r.exitCode}\n" ++
    s!"stdout: {clip r.stdout}\nstderr: {clip r.stderr}"

/-- Bound the command and its process group even while a reader is blocked on a pipe. -/
def run (cmd : String) (args : Array String) (seconds : Nat := 120) : IO Run := do
  let child ← IO.Process.spawn {
    cmd := "timeout", args := #["--kill-after=5s", toString seconds, cmd] ++ args
    stdin := .null, stdout := .piped, stderr := .piped }
  let (stdout, stderr) ← try
    let stdout ← IO.asTask child.stdout.readToEnd Task.Priority.dedicated
    let stderr ← child.stderr.readToEnd
    pure (← IO.ofExcept stdout.get, stderr)
  catch e =>
    -- timeout forwards SIGTERM to its process group and escalates after the grace period.
    try child.kill catch _ => pure ()
    let _ ← child.wait
    throw e
  return { cmd, args, exitCode := ← child.wait, stdout, stderr }

/-- Where the checks of one suite run are counted, and where the binary under test is. -/
structure Context where
  bin : String
  passed : IO.Ref Nat

/-- The binary named by `CYBERKRILL_BIN`, or else the one built beside this executable. -/
def Context.new : IO Context := do
  let bin ← match ← IO.getEnv "CYBERKRILL_BIN" with
    | some path => pure path
    | none => pure (((← IO.appPath).parent.getD ".") / "cyberkrill").toString
  unless ← System.FilePath.pathExists bin do
    throw (IO.userError s!"no cyberkrill binary at {bin}; set CYBERKRILL_BIN")
  return { bin, passed := ← IO.mkRef 0 }

def Context.cyberkrill (ctx : Context) (args : Array String) : IO Run := run ctx.bin args

def fail {α : Type} (name detail : String) : IO α :=
  throw (IO.userError s!"FAILED: {name}\n{detail}")

/-- Count a check that held, or stop with the detail that explains the one that did not. -/
def Context.expect (ctx : Context) (name : String) (ok : Bool) (detail : String := "") : IO Unit := do
  unless ok do fail name detail
  ctx.passed.modify (· + 1)
  IO.println s!"ok: {name}"

def json (name text : String) : IO Json :=
  match Json.parse text with
  | .ok value => pure value
  | .error e => fail name s!"not JSON ({e}): {clip text}"

def field (value : Json) (key : String) : IO Json :=
  match value.getObjVal? key with
  | .ok found => pure found
  | .error _ => fail s!"field {key}" value.compress

def str (value : Json) (key : String) : IO String := do
  match (← field value key).getStr? with
  | .ok text => pure text
  | .error _ => fail s!"string field {key}" value.compress

def nat (value : Json) (key : String) : IO Nat := do
  match (← field value key).getNat? with
  | .ok n => pure n
  | .error _ => fail s!"unsigned field {key}" value.compress

def int (value : Json) (key : String) : IO Int := do
  match (← field value key).getInt? with
  | .ok n => pure n
  | .error _ => fail s!"integer field {key}" value.compress

def bool (value : Json) (key : String) : IO Bool := do
  match (← field value key).getBool? with
  | .ok b => pure b
  | .error _ => fail s!"boolean field {key}" value.compress

def items (value : Json) (key : String) : IO (Array Json) := do
  match (← field value key).getArr? with
  | .ok values => pure values
  | .error _ => fail s!"array field {key}" value.compress

/-- Exactly one line, a warning of this name. -/
def warns (text name : String) : Bool :=
  text.startsWith s!"warning: {name}: " && text.endsWith "\n" && (text.splitOn "\n").length == 2

/-- A command that succeeded: exit 0, nothing on stderr but the named warning, and one JSON value on
stdout. -/
def Context.succeeds (ctx : Context) (name : String) (args : Array String)
    (warning : Option String := none) : IO Json := do
  let r ← ctx.cyberkrill args
  ctx.expect s!"{name}: exit 0{(warning.map (" and one warning, " ++ ·)).getD ""}"
    (r.exitCode == 0 && (warning.map (warns r.stderr)).getD r.stderr.isEmpty) r.describe
  json name r.stdout

/-- A refusal: exit 1, nothing on stdout, and the named error first on stderr. -/
def Context.refuses (ctx : Context) (name : String) (args : Array String) (error : String) : IO Unit := do
  let r ← ctx.cyberkrill args
  ctx.expect s!"{name}: refused with {error}"
    (r.exitCode == 1 && r.stdout.isEmpty && r.stderr.startsWith (error ++ ":")) r.describe

end CyberkrillTests.Suite
