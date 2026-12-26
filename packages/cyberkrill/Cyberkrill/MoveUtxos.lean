/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.PsbtCommands

namespace Cyberkrill.MoveUtxos
open Lean Bitcoin

structure Args where
  inputs : Array String
  destination : String
  feeRate : Option Amount := none
  fee : Option Amount := none
  augur : Option Augur.Request := none
  maxAmount : Option String := none
  descriptor : Option String := none
  walletFile : Option String := none
  rpc : RpcFlags := {}
  timeouts : TimeoutConfig := {}
  network : String := "mainnet"
  allowHighFee : Bool := false
  output : Option String := none
  psbtOutput : Option String := none

/-- Validate grammar during parsing; whole-sat flooring and fiat conversion are
runtime checks. Share grouped/finite fiat grammar with the creation commands
without applying their comma-separated output-entry scanner. -/
def validateMax (text : String) : Except Error Unit := do
  match parseAmount text with
  | .ok _ => return
  | .error e =>
    if PsbtCommands.fiatValid text then return else throw e

def maximum (text : String) : Except Error Amount := do
  floorSat (← parseAmount text)

/-- The order inputs are considered in: as given, or stably by descending amount under a threshold. -/
def order (values : Array (CoreRpc.Input × Amount)) (maximum : Option Amount) :
    List (CoreRpc.Input × Amount) :=
  match maximum with
  | none => values.toList
  | some _ => values.toList.mergeSort (fun a b => a.2.msat ≥ b.2.msat)

/-- Take inputs in order until an optional threshold is reached, never clamping the total. -/
def select (ordered : List (CoreRpc.Input × Amount)) (maximum : Option Amount) :
    Array CoreRpc.Input × Amount := Id.run do
  let mut inputs := #[]
  let mut total : Amount := ⟨0⟩
  for (input, value) in ordered do
    if maximum.any (fun cap => total.msat ≥ cap.msat) then break
    inputs := inputs.push input
    total := ⟨total.msat + value.msat⟩
  return (inputs, total)

/-- The fee for spending this many inputs to one output: predicted from a rate, or a given fee
rounded down to a whole satoshi. Exactly one of the two must be present. -/
def resolveFee (inputs : Nat) (feeRate fee : Option Amount) : Except Error Amount :=
  match feeRate, fee with
  | some rate, none => .ok (Fee.estimateFee (Fee.estimateWeight inputs 1) rate)
  | none, some fee => .ok (Amount.ofSats (fee.msat / 1000))
  | none, none => .error (.onchain "missingFee: Specify either --fee-rate or --fee")
  | some _, some _ => .error (.onchain "feeConflict: Specify only one fee method")

/-- The single output: everything selected, less the fee. -/
def computeOutput (total fee : Amount) : Except Error Amount :=
  if total.msat > fee.msat then .ok ⟨total.msat - fee.msat⟩
  else .error (.onchain "insufficientFunds: Selected total must exceed the fee")

/-- What the command asks the node to build. -/
structure Plan where
  selected : Array CoreRpc.Input
  total : Amount
  fee : Amount
  output : Amount

def emptySelection : Error := .onchain "emptySelection: No UTXOs selected"

/-- From what each input is worth: refuse an outpoint offered twice or a fractional-satoshi
input, select, settle the fee, and send the rest to the one output. -/
def plan (values : Array (CoreRpc.Input × Amount)) (maximum feeRate fee : Option Amount) :
    Except Error Plan := do
  unless PsbtCommands.distinct (values.map (·.1)) do throw PsbtCommands.duplicateInput
  unless values.toList.all (fun entry => entry.2.msat % 1000 == 0) do throw .wholeSatRequired
  let (selected, total) := select (order values maximum) maximum
  if selected.isEmpty then throw emptySelection
  let fee ← resolveFee selected.size feeRate fee
  return { selected, total, fee, output := ← computeOutput total fee }

/-- The command's answer once the node's PSBT spends exactly the selected inputs, in order, to
the destination alone, for exactly the planned amount. A PSBT that carries its inputs' values
must agree on their total. -/
def accept (net : Option Address.Network) (destination : String) (allowHighFee : Bool)
    (plan : Plan) (psbt : String) : Except Error PsbtCommands.Result := do
  let (tx, fields) ← PsbtCommands.exact net plan.selected #[(destination, plan.output)] psbt
  match ← PsbtCommands.checkedTotalIn? tx fields with
  | some total => unless total * 1000 = plan.total.msat do throw PsbtCommands.feeMismatch
  | none => pure ()
  PsbtCommands.withinCeiling allowHighFee tx (plan.fee.msat / 1000)
  return { psbt, feeSats := plan.fee.msat / 1000, changePosition := .null }

/-- Expand and fetch every input before selection, retaining one supplied
client, exact values and the original lookup order. -/
def fetch (client : CoreRpc.Client) (args : Args) (maximum : Option Amount) :
    IO (Except Error PsbtCommands.Result) := do
  let inputs ← match ← PsbtCommands.expand client args.inputs with
    | .error e => return .error e
    | .ok inputs => pure inputs
  let mut values := #[]
  for input in inputs do
    let raw ← match ← client.call "getrawtransaction" #[.str input.txid, .bool true] with
      | .error e => return .error (.onchain e.message)
      | .ok raw => pure raw
    match PsbtCommands.requestedValue raw input.vout with
    | .error e => return .error e
    | .ok amount => values := values.push (input, amount)
  let plan ← match plan values maximum args.feeRate args.fee with
    | .error e => return .error e
    | .ok plan => pure plan
  match ← client.createPsbt plan.selected #[(args.destination, plan.output)] with
  | .error e => return .error (.onchain e.message)
  | .ok psbt =>
    return accept (PsbtCli.network args.network).toOption args.destination args.allowHighFee plan psbt

end Cyberkrill.MoveUtxos
