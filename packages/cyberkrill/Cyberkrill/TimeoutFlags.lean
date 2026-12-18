/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cli
import Cyberkrill.Amounts

/-! # Time limits chosen on the command line

Every command that makes a request takes `--connect-timeout` and `--timeout`. A value is whole
milliseconds (`500ms`), whole seconds (`10s`) or a bare number of seconds (`10`), from one
millisecond to one hour. Zero is refused: the HTTP client reads zero as no limit. -/

namespace Cyberkrill

/-- The limits one invocation chose, in milliseconds. `none` keeps the command's own default. -/
structure TimeoutConfig where
  /-- From `--connect-timeout`: the limit for establishing each connection. -/
  connectMs : Option Nat := none
  /-- From `--timeout`: the limit for each whole request. -/
  totalMs : Option Nat := none
  deriving BEq, Repr, Inhabited

/-- The connect limit for a request: the chosen one, or else the command's default. -/
def TimeoutConfig.connect (timeouts : TimeoutConfig) (default : UInt32) : UInt32 :=
  (timeouts.connectMs.map Nat.toUInt32).getD default

/-- The whole-request limit for a request: the chosen one, or else the command's default. -/
def TimeoutConfig.total (timeouts : TimeoutConfig) (default : UInt32) : UInt32 :=
  (timeouts.totalMs.map Nat.toUInt32).getD default

namespace TimeoutFlags

/-- The number a run of decimal digits spells. -/
def decimal (digits : List Char) : Nat :=
  digits.foldl (fun n c => 10 * n + (c.toNat - '0'.toNat)) 0

/-- Milliseconds in one unit of a duration, by what follows its digits: nothing or `s` for
seconds, `ms` for milliseconds. -/
def scale : List Char → Option Nat
  | [] | ['s'] => some 1000
  | ['m', 's'] => some 1
  | _ => none

def invalid : Error := .onchain
  "invalidTimeout: Expected whole seconds (10 or 10s) or milliseconds (500ms), from 1ms to 3600s"

/-- The milliseconds of a duration between one millisecond and one hour, or `invalidTimeout`. -/
def parseTimeoutMs (text : String) : Except Error Nat :=
  let digits := text.toList.takeWhile Char.isDigit
  match scale (text.toList.dropWhile Char.isDigit) with
  | some unit =>
    let ms := decimal digits * unit
    if digits.isEmpty || ms == 0 || ms > 3600000 then .error invalid else .ok ms
  | none => .error invalid

/-- The two flags, with the defaults of the command that registers them in their help. -/
def flags (connectDefault totalDefault : String) : Array Cli.Flag := #[
  ⟨none, "connect-timeout", "Limit for connecting, for each request: 500ms, 10s or 10 (seconds), " ++
    s!"from 1ms to 3600s (default {connectDefault})", String⟩,
  ⟨none, "timeout", "Limit for each whole request: 500ms, 10s or 10 (seconds), " ++
    s!"from 1ms to 3600s (default {totalDefault})", String⟩]

/-- Whether an argument names one of the two flags. -/
def named (flag : String) : Bool := flag == "--connect-timeout" || flag == "--timeout"

/-- Read the two flags of a command that registers `flags`. -/
def ofParsed (p : Cli.Parsed) : Except Error TimeoutConfig := do
  let value := fun name => (p.flag? name).map (·.value)
  return {
    connectMs := ← (value "connect-timeout").mapM parseTimeoutMs
    totalMs := ← (value "timeout").mapM parseTimeoutMs }

end TimeoutFlags
end Cyberkrill
