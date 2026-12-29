/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.PsbtCommands
import Std.Data.HashMap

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

/-- The fee at the predicted weight, or a given fee rounded down to a whole satoshi.
Exactly one of the two must be present. -/
def resolveFee (weight : Nat) (feeRate fee : Option Amount) : Except Error Amount :=
  match feeRate, fee with
  | some rate, none => .ok (Fee.estimateFee weight rate)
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
  weight : Nat

def emptySelection : Error := .onchain "emptySelection: No UTXOs selected"

/-- Refuse duplicates and fractional satoshis before choosing what to spend. -/
def choose (values : Array (CoreRpc.Input × Amount)) (maximum : Option Amount) :
    Except Error (Array CoreRpc.Input × Amount) := do
  unless PsbtCommands.distinct (values.map (·.1)) do throw PsbtCommands.duplicateInput
  unless values.toList.all (fun entry => entry.2.msat % 1000 == 0) do throw .wholeSatRequired
  let (selected, total) := select (order values maximum) maximum
  if selected.isEmpty then throw emptySelection
  return (selected, total)

def plan (selection : Array CoreRpc.Input × Amount) (weight : Nat) (feeRate fee : Option Amount) :
    Except Error Plan := do
  let (selected, total) := selection
  let fee ← resolveFee weight feeRate fee
  return { selected, total, fee, output := ← computeOutput total fee, weight }

def withinCeiling (allowHighFee : Bool) (weight feeSats : Nat) : Except Error Unit :=
  if !allowHighFee && feeSats > Fee.ceilingRate * Fee.vbytes weight then .error PsbtCommands.feeTooHigh
  else .ok ()

/-- The command's answer: beside the PSBT and its fee, what the selected coins are worth together and what
the destination gets of it. -/
structure Result extends PsbtCommands.Result where
  selectedSats : Nat
  outputSats : Nat

def Result.json (result : Result) (quote : Option Augur.Quote := none) : Json :=
  (result.toResult.json quote).setObjVal! "selected_total_sats" (toJson result.selectedSats)
    |>.setObjVal! "output_sats" (toJson result.outputSats)

/-- The command's answer once the node's PSBT spends exactly the selected inputs, in order, to
the destination alone, for exactly the planned amount. A PSBT that carries its inputs' values
must agree on their total. -/
def accept (net : Option Address.Network) (destination : String) (allowHighFee : Bool)
    (plan : Plan) (psbt : String) : Except Error Result := do
  let (tx, fields) ← PsbtCommands.exact net plan.selected #[(destination, plan.output)] psbt
  match ← PsbtCommands.checkedTotalIn? tx fields with
  | some total => unless total * 1000 = plan.total.msat do throw PsbtCommands.feeMismatch
  | none => pure ()
  withinCeiling allowHighFee plan.weight (plan.fee.msat / 1000)
  return {
    psbt, feeSats := plan.fee.msat / 1000, changePosition := .null
    selectedSats := plan.total.msat / 1000, outputSats := plan.output.msat / 1000 }

/-- The warning for a selection worth more than `--max-amount`. -/
def maxAmountExceeded (maximum : Option Amount) (selectedSats : Nat) : Option String := do
  let cap ← maximum
  guard (cap.msat < selectedSats * 1000)
  return s!"maxAmountExceeded: The selected coins are worth {selectedSats} sat, above the --max-amount of " ++
    s!"{cap.msat / 1000} sat, and all of it is sent, less the fee"

/-- The warning for an output below the default dust limit of its script. -/
def outputBelowDust (script : ByteArray) (outputSats : Nat) : Option String := do
  let limit := Fee.dustLimit script
  guard (outputSats < limit)
  return s!"outputBelowDust: The output of {outputSats} sat is below {limit} sat, the dust limit for the " ++
    "destination in Bitcoin Core's default settings, so most nodes do not pass the transaction on"

structure Prevout where
  script : ByteArray
  address : Option String

/-- The `scriptPubKey` object of an output as Core shows it. -/
def scriptField (output : Json) : Json := (output.getObjVal? "scriptPubKey").toOption.getD .null

private def scriptAddress (output : Json) : Option String :=
  ((scriptField output).getObjValAs? String "address").toOption

private def outputAddress (raw : Json) (index : Nat) : Option String := do
  scriptAddress (← (← (raw.getObjValAs? (Array Json) "vout").toOption)[index]?)

/-- What an input is worth and its script. A `gettxout` answer is taken at the node's word. From a
`getrawtransaction` answer both come from the serialized transaction, never from the decoded fields
beside it. The address only serves to ask the wallet for a script, which is checked in turn. -/
def readPrevout : PsbtCommands.InputReply → Except Error (Amount × Prevout)
  | .txout unspent => do
    let amount ← PsbtCommands.inputReplyAmount (.txout unspent)
    let some script := PsbtCommands.hexField (scriptField unspent) |
      throw (.onchain CoreRpc.Error.invalidResult.message)
    return (amount, ⟨script, scriptAddress unspent⟩)
  | .rawTx raw input => do
    let output ← PsbtCommands.rawOutput raw input
    return (Amount.ofSats output.amount.toNat, ⟨output.scriptPubKey, outputAddress raw input.vout⟩)

/-- What the unspent output says once the node has refused the transaction that made the coin. When
the node has no such output, or refuses this question too, the error is its first refusal, which also
names `gettxout` when the node's list of allowed calls leaves it out. Any other failure, such as the time
limit, is named itself. -/
def orUnspent (refusal : CoreRpc.Error) :
    Except CoreRpc.Error Json → Except Error PsbtCommands.InputReply
  | .ok unspent =>
    if (unspent.getObjVal? "value").isOk then .ok (.txout unspent) else .error (.onchain refusal.message)
  | .error failure =>
    .error (.onchain (if failure == .http 403 then s!"{refusal.message}; gettxout: {failure.message}"
      else if failure.refusedByCore then refusal.message else failure.message))

/-- What the node says of the coin an input spends: the transaction that made it, whose value and script
the txid vouches for, or else the unspent output, which a node without an index of transactions still
knows. -/
def previous (client : CoreRpc.Client) (input : CoreRpc.Input) :
    IO (Except Error PsbtCommands.InputReply) := do
  match ← client.call "getrawtransaction" #[.str input.txid, .bool true] with
  | .ok raw => return .ok (.rawTx raw input)
  | .error refusal =>
    if refusal.refused then
      return orUnspent refusal (← client.call "gettxout" #[.str input.txid, toJson input.vout, .bool true])
    return .error (.onchain refusal.message)

private def walletScript (client : CoreRpc.Client) (address : Option String) :
    ExceptT Error IO Json := do
  let some address := address | return .null
  match ← client.call "getaddressinfo" #[.str address] with
  | .ok raw => return raw
  | .error e => if e.refusedByCore then return .null else throw (.onchain e.message)

/-- Whether an output script shows only the hash of the script that unlocks it. -/
def hidesScript (script : ByteArray) : Bool :=
  match Address.fromScript .mainnet script with
  | .ok (.p2sh ..) => true
  | .ok (.witness _ 0 program) => program.size == 32
  | _ => false

/-- The size of a script-hash input, given what Core's wallet says about its address. A P2SH script
is in `hex` and a witness script inside it in `embedded.hex`; a P2WSH script is in `hex`. -/
def revealedSize (script : ByteArray) (info : Json) : Option Fee.InputSize :=
  match Address.fromScript .mainnet script with
  | .ok (.p2sh ..) =>
    Fee.inputSize script (PsbtCommands.hexField info)
      ((info.getObjVal? "embedded").toOption.bind PsbtCommands.hexField)
  | _ => Fee.inputSize script none (PsbtCommands.hexField info)

private def predictInput (client : CoreRpc.Client) (prevout : Prevout) (byRate : Bool) :
    ExceptT Error IO (Option Fee.InputSize) := do
  if byRate && hidesScript prevout.script then
    return revealedSize prevout.script (← walletScript client prevout.address)
  return Fee.inputSize prevout.script

/-- Expand and fetch every input before selection, retaining one supplied
client, exact values and the original lookup order. -/
def fetch (client : CoreRpc.Client) (args : Args) (maximum : Option Amount) :
    IO (Except Error Result) := ExceptT.run do
  let inputs ← ExceptT.mk (PsbtCommands.expand client args.inputs)
  let mut values := #[]
  let mut prevouts : Std.HashMap (String × Nat) Prevout := {}
  for input in inputs do
    let (amount, prevout) ← readPrevout (← ExceptT.mk (previous client input))
    values := values.push (input, amount)
    prevouts := prevouts.insert (input.txid, input.vout) prevout
  let selection ← choose values maximum
  let byRate := args.feeRate.isSome
  let mut sizes := []
  for input in selection.1 do
    let some prevout := prevouts[(input.txid, input.vout)]? |
      throw (.onchain CoreRpc.Error.invalidResult.message)
    let size ← predictInput client prevout byRate
    if byRate && size.isNone then
      throw (.onchain s!"unknownInputSize: Cannot predict the size of input {input.txid}:{input.vout}; give the total with --fee")
    sizes := size.getD Fee.p2wpkhSize :: sizes
  let net := (PsbtCli.network args.network).toOption
  let script := net.bind fun network => (Address.decodeScript network args.destination).toOption
  let outputSize := (script.map ByteArray.size).getD 22
  let planned ← plan selection (Fee.transactionWeight sizes [outputSize]) args.feeRate args.fee
  let psbt ← ExceptT.mk <| (client.createPsbt planned.selected #[(args.destination, planned.output)]).map
    (·.mapError (fun e => .onchain e.message))
  let result ← ExceptT.mk (pure (accept net args.destination args.allowHighFee planned psbt))
  for text in (maxAmountExceeded maximum result.selectedSats).toList ++
      (script.bind (outputBelowDust · result.outputSats)).toList do
    client.warn text
  return result

end Cyberkrill.MoveUtxos
