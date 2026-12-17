/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin

namespace BitcoinTests.FeeTests

private def check (name : String) (ok : Bool) : IO Unit :=
  unless ok do throw <| IO.userError s!"assertion failed: {name}"

private def checks (name : String) (pinned : Nat) (cases : Array (String × Bool)) : IO Unit := do
  check s!"{name} count" (cases.size == pinned)
  for (label, ok) in cases do check s!"{name} {label}" ok
  IO.println s!"{name}: {cases.size}/{pinned}"

private def getOk {ε α : Type} (name : String) (value : Except ε α) : IO α :=
  match value with
  | .ok result => pure result
  | .error _ => throw <| IO.userError s!"assertion failed: {name}"

private def feeSats (weight : Nat) (rate : String) : IO (Option Nat) := do
  let rate ← getOk s!"fee rate {rate} parses" (Bitcoin.Amount.parseInput rate)
  pure (Bitcoin.Amount.toSats? (Bitcoin.Fee.estimateFee weight rate))

/-- Hand-checked literals. For fees 1, 3, 6 and 7 cyberkrill's binary64 arithmetic gives
126, 18446744073709551615, 9007199254740992 and 9007199254740996 instead. -/
def run : IO Unit := do
  let mut shapes := #[]
  for (inputs, outputs, weight, vbytes) in #[(0, 1, 164, 41), (1, 1, 438, 110),
      (2, 2, 834, 209), (5, 1, 1526, 382)] do
    let actual := Bitcoin.Fee.estimateWeight inputs outputs
    shapes := shapes.push (s!"({inputs},{outputs})",
      actual == weight && Bitcoin.Fee.vbytes actual == vbytes)
  checks "fee shapes" 4 shapes
  let mut fees := #[]
  for (weight, rate, sats) in #[
      (Bitcoin.Fee.estimateWeight 1 1, "1.15sats", 127),
      (Bitcoin.Fee.estimateWeight 2 2, "0.5sat", 105),
      (Bitcoin.Fee.estimateWeight 253 1, "18446744073709551615msat", 318169441783342346256),
      (0, "100sats", 0), (4, "0msat", 0),
      (36028797018963972, "1sat", 9007199254740993),
      (36028797018963980, "1sat", 9007199254740995)] do
    fees := fees.push (s!"{weight} WU at {rate}", (← feeSats weight rate) == some sats)
  checks "fees" 7 fees

end BitcoinTests.FeeTests
