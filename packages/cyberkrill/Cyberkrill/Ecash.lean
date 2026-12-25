/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Ecash
import Cyberkrill.Amounts
import Lean.Data.Json
import Std.Data.HashSet.Lemmas

/-! `fm-decode-ecash`. The text is money, so nothing here takes any of it further than the decoder:
the report is made from `Decoded`, which has no key, signature or API secret to print. -/

namespace Cyberkrill.EcashCli
open Lean FedimintInvite

/-- Printed to stderr once for every text that is read, accepted or not. -/
def warning : String :=
  "[fm-decode-ecash] warning: whoever holds this ecash text can spend it, so keep it private. " ++
  "Decoding does not show that the notes are genuine, unspent or issued by the federation they name.\n"

/-- Amounts are msat when the unit is Bitcoin. Another unit has no value in msat or sats. -/
def report (d : Ecash.Decoded) : Json :=
  let bitcoin := d.unit = 0
  .mkObj [
    ("version", match d.version with | .v1 => 1 | .v2 => 2),
    ("federation_id", toJson d.federationId),
    ("federation_id_prefix", d.federationPrefix),
    ("unit", if bitcoin then "bitcoin" else toJson d.unit),
    ("total", toJson d.total),
    ("total_msat", if bitcoin then toJson d.total else .null),
    ("total_sats", if bitcoin then .num ⟨d.total, 3⟩ else .null),
    ("note_count", toJson (d.tiers.map (·.count)).sum),
    ("notes", .arr (d.tiers.map fun tier => .mkObj [
      ("denomination", toJson tier.amount), ("count", toJson tier.count)]).toArray),
    ("has_invite", d.invite),
    ("has_api_secret", d.apiSecret),
    ("unknown_parts", toJson d.unknownParts)]

def decode (text : String) : Except Error String :=
  ((Ecash.decode text).mapError .ecash).map fun decoded => (report decoded).pretty

/-! ## Ecash in the name of an output file

Everyone who can list a folder can read the names in it. -/

def isEcash (text : String) : Bool := (Ecash.decode text).isOk

/-- Whether a path is ecash, or holds a whole piece of it beside a folder, an extension or other
words. Prefixed ecash ends where its alphabet does. Base64 has `/` and `-` in its own. -/
def namesEcash (path : String) : Bool :=
  let pieces := fun (separator : Char → Bool) => (path.toList.splitOnP separator).map String.ofList
  (path :: pieces (fun c => (Base32.symbolValue? c).isNone) ++
    pieces (fun c => c = '/' || c = '.')).any isEcash

/-- What a comparison ignores: white space, letter case, and which of the two Base64 alphabets is used. -/
def normalized (text : String) : List Char :=
  (text.toList.filter (!whiteSpace ·)).map fun c =>
    if c = '-' then '+' else if c = '_' then '/' else c.toLower

/-- Far fewer characters than a spend key takes, and too many to be in an ordinary name by chance. -/
def runLength : Nat := 16

private def runs : List Char → List (List Char)
  | [] => []
  | c :: rest => (c :: rest).take runLength :: runs rest

private def anyRun (known : Std.HashSet (List Char)) : List Char → Bool
  | [] => false
  | c :: rest => known.contains ((c :: rest).take runLength) || anyRun known rest

/-- Whether a path and an input share a run of `runLength` characters. The input is walked once. -/
def sharesRun (path input : String) : Bool :=
  let known := Std.HashSet.ofList ((runs (normalized path)).filter (·.length = runLength))
  !known.isEmpty && anyRun known (normalized input)

private theorem mem_runs (run chars : List Char) (length : run.length = runLength) :
    run ∈ runs chars ↔ run <:+: chars := by
  induction chars with
  | nil =>
    simp only [runs, List.not_mem_nil, List.infix_nil, false_iff]
    rintro rfl
    exact absurd length (by decide)
  | cons c rest ih =>
    rw [runs, List.mem_cons, ih, List.infix_cons_iff, List.prefix_iff_eq_take, length]

private theorem anyRun_iff (known : Std.HashSet (List Char)) (chars : List Char) :
    anyRun known chars = true ↔ ∃ run ∈ runs chars, known.contains run = true := by
  induction chars with
  | nil => simp [anyRun, runs]
  | cons c rest ih => simp [anyRun, runs, ih]

/-- The check `fm-decode-ecash` makes before it creates the report: a path passes exactly when no
sixteen characters in a row of it are in the input, whatever else is in the path. -/
theorem sharesRun_iff (path input : String) :
    sharesRun path input = true ↔ ∃ run : List Char, run.length = 16 ∧
      run <:+: normalized path ∧ run <:+: normalized input := by
  have known (run : List Char) : (Std.HashSet.ofList
      ((runs (normalized path)).filter (·.length = runLength))).contains run = true ↔
        run.length = runLength ∧ run <:+: normalized path := by
    rw [Std.HashSet.contains_ofList, List.contains_iff_mem, List.mem_filter, decide_eq_true_iff]
    exact ⟨fun h => ⟨h.2, (mem_runs _ _ h.2).mp h.1⟩, fun h => ⟨(mem_runs _ _ h.1).mpr h.2, h.1⟩⟩
  simp only [sharesRun, Bool.and_eq_true, anyRun_iff]
  constructor
  · rintro ⟨_, run, mem, found⟩
    obtain ⟨length, inPath⟩ := (known run).mp found
    exact ⟨run, length, inPath, (mem_runs _ _ length).mp mem⟩
  · rintro ⟨run, length, inPath, inInput⟩
    have found := (known run).mpr ⟨length, inPath⟩
    refine ⟨?_, run, (mem_runs _ _ length).mpr inInput, found⟩
    rw [Bool.not_eq_true']
    exact Std.HashSet.isEmpty_eq_false_iff_exists_contains_eq_true.mpr ⟨run, found⟩

/-- The same check over lists, which the kernel can evaluate. -/
private theorem sharesRun_eq (path input : String) : sharesRun path input =
    (runs (normalized input)).any fun run =>
      run.length = 16 && (runs (normalized path)).contains run := by
  rw [Bool.eq_iff_iff, sharesRun_iff, List.any_eq_true]
  simp only [Bool.and_eq_true, decide_eq_true_iff, List.contains_iff_mem]
  constructor
  · rintro ⟨run, length, inPath, inInput⟩
    exact ⟨run, (mem_runs _ _ length).mpr inInput, length, (mem_runs _ _ length).mpr inPath⟩
  · rintro ⟨run, inInput, length, inPath⟩
    exact ⟨run, length, (mem_runs _ _ length).mp inPath, (mem_runs _ _ length).mp inInput⟩

/-- A folder, an extension, capitals and a line break do not hide the input. Fifteen characters pass. -/
example : sharesRun "./out/x-0123456789ABCDEF.json" "zz01234567\n89abcdefzz" = true ∧
    sharesRun "out/0123456789abcde.json" "zz0123456789abcdefzz" = false ∧
    sharesRun "fedimint/ecash-report.json" "fedimint0123456789abcdef" = false := by
  simp only [sharesRun_eq]
  decide +kernel

end Cyberkrill.EcashCli
