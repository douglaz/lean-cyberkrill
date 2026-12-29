/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpc
import Cyberkrill.Fiat
import Cyberkrill.Psbt
import Cyberkrill.Augur
import Bitcoin.Fee

namespace Cyberkrill.PsbtCommands
open Lean Bitcoin

structure Args where
  funded : Bool := false
  inputs : Array String := #[]
  outputs : String
  feeRate : Option Amount := none
  confTarget : Option Nat := none
  estimateMode : Option String := none
  augur : Option Augur.Request := none
  descriptor : Option String := none
  walletFile : Option String := none
  rpc : RpcFlags := {}
  timeouts : TimeoutConfig := {}
  network : String := "mainnet"
  allowHighFee : Bool := false
  output : Option String := none
  psbtOutput : Option String := none

def unsigned32 (s : String) : Option Nat := do
  let digits := String.ofList (match s.toList with | '+' :: rest => rest | cs => cs)
  if digits.isEmpty || !digits.toList.all (fun c => '0' ≤ c && c ≤ '9') then none
  else
    let n ← digits.toNat?
    if n ≤ 4294967295 then some n else none

def descriptorLike (s : String) : Bool := s.contains '(' || s.contains '['

private def invalidOutput : Error := .onchain "invalidOutputs: Expected nonempty address:amount entries"

-- Rust's candidate scan excludes vertical tab; its final suffix trim is Unicode.
private def asciiSpace (c : Char) : Bool := [' ', '\t', '\r', '\n', '\x0c'].contains c
private def asciiDigit (c : Char) : Bool := '0' ≤ c && c ≤ '9'
private def asciiLetter (c : Char) : Bool := ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z')

-- Find the prospective fiat number once after each colon, before validating
-- grouping. Commas within that span belong to the same output entry. Four
-- letters suffice to distinguish a three-letter unit from a longer suffix.
private def fiatNumberEnd (remaining : List Char) : Option Nat := Id.run do
  let spaces := (remaining.takeWhile asciiSpace).length
  let number := remaining.drop spaces |>.takeWhile (fun c => asciiDigit c || c == '.' || c == ',')
  unless number.any asciiDigit do return none
  let afterNumber := remaining.drop (spaces + number.length)
  let unit := afterNumber.dropWhile asciiSpace |>.take 4 |>.takeWhile asciiLetter
  unless unit.length == 3 do return none
  let tail := afterNumber.dropWhile asciiSpace |>.drop unit.length |>.dropWhile Amount.rustWhitespace
  unless tail.isEmpty || tail.head? == some ',' do return none
  return some (spaces + number.length)

def splitOutputs (s : String) : Array String := Id.run do
  let mut entries := #[]
  let mut current := []
  let mut remaining := s.toList
  let mut index := 0
  let mut protectedUntil := 0
  for c in remaining do
    remaining := remaining.drop 1
    if c == ',' && !(index < protectedUntil) then
      entries := entries.push (String.ofList current.reverse)
      current := []
      protectedUntil := 0
    else
      current := c :: current
      if c == ':' then
        protectedUntil := (fiatNumberEnd remaining).map (index + 1 + ·) |>.getD 0
    index := index + 1
  return entries.push (String.ofList current.reverse)

/-- Shared exact fiat grammar, independent of the output-list scanner. -/
def fiatValid (s : String) : Bool := (parseFiat s).isOk

/-- Parse every entry, then validate every Bitcoin amount before any quote.
Destinations keep their last-colon spelling until the Core-facing check. -/
def prepareOutputs (s : String) : Except Error (Array (String × (Amount ⊕ FiatAmount))) := do
  let mut parsed := #[]
  for entry in splitOutputs s do
    let parts := (Amount.trimInput entry).splitOn ":"
    unless parts.length ≥ 2 do throw invalidOutput
    let address := Amount.trimInput (String.intercalate ":" (parts.take (parts.length - 1)))
    let value := Amount.trimInput parts.getLast!
    if address.isEmpty then throw invalidOutput
    let amount ← parseBitcoinOrFiat value
    parsed := parsed.push (address, amount)
  for (_, value) in parsed do
    if let .inl value := value then let _ ← exactWholeSat value
  return parsed

def duplicateOutput : Error :=
  .onchain "duplicateOutput: A recipient is given more than once; give each one its total amount"

/-- No recipient is named twice. Two spellings of one script on this network, such as bech32 in upper
and in lower case, are one recipient. Text that is no address there is compared as written. -/
def distinctRecipients (net : Address.Network) (outputs : Array String) : Bool :=
  let recipient := fun address : String => match Address.decodeScript net address with
    | .ok script => Sum.inl script
    | .error _ => .inr address
  decide (outputs.toList.map recipient).Nodup

private def rpc {α : Type} (action : IO (Except CoreRpc.Error α)) : IO (Except Error α) := do
  return (← action).mapError (fun e => .onchain e.message)

private def explicitInput (input : String) : Except Error CoreRpc.Input := do
  let [txid, index] := input.splitOn ":" |
    throw (.onchain "invalidInput: Expected txid:vout or descriptor")
  let some vout := unsigned32 index |
    throw (.onchain "invalidVout: Expected an unsigned 32-bit decimal")
  return { txid, vout }

def expand (client : CoreRpc.Client) (inputs : Array String) : IO (Except Error (Array CoreRpc.Input)) := do
  let mut result := #[]
  for input in inputs do
    let input := Amount.trimInput input
    if descriptorLike input then
      match ← rpc (client.listUnspentForDescriptor input) with
      | .error e => return .error e
      | .ok values =>
        for u in values do
          result := result.push { txid := u.txid, vout := u.vout }
    else
      match explicitInput input with
      | .ok point => result := result.push point
      | .error e => return .error e
  if result.isEmpty then return .error (.onchain "emptyInputs: No valid inputs after expansion")
  return .ok result

/-- Whether an address has received in the loaded wallet, or holds a coin when Core refuses to say.
Any other failure is returned: an address nobody could ask about is not an unused one. -/
private def used (client : CoreRpc.Client) (address : String) : IO (Except CoreRpc.Error Bool) := do
  match ← client.getReceivedByAddress address with
  | .ok received => return .ok (received.msat > 0)
  | .error e =>
    unless e.refusedByCore do return .error e
    return (← client.listUnspent 0 9999999 (some #[address])).map (!·.isEmpty)

def changeAddressUnavailable : Error :=
  .onchain "changeAddressUnavailable: Every change address of the descriptor has been used"

/-- The first address that `used` denies, or why there is none. -/
def firstUnused (used : String → IO (Except CoreRpc.Error Bool)) :
    List String → IO (Except Error String)
  | [] => return .error changeAddressUnavailable
  | address :: rest => do
    match ← used address with
    | .error e => return .error (.onchain e.message)
    | .ok false => return .ok address
    | .ok true => firstUnused used rest

/-- The change branch of the first multipath descriptor among the inputs. Without one, Core's wallet
chooses the change address. -/
def changeBranch (inputs : Array String) : Except Error (Option String) := do
  for input in inputs do
    let input := Amount.trimInput input
    if descriptorLike input then
      if let some branch ← (Descriptor.changeBranch input).mapError (.onchain ·.message) then
        return some branch
  return none

def changeNotWatched : Error :=
  .onchain ("changeNotWatched: The wallet loaded in Core does not watch the change address of the " ++
    "descriptor, so it would never show the change; use the wallet that watches the descriptor")

/-- An address of the change branch: the first unused one, or the only one when the descriptor has no
`*`. There is always an address that the wallet watches or an error, never a silent choice by Core. An
address the wallet does not watch counts as unused, whatever it received. -/
def changeAddress (client : CoreRpc.Client) (branch : String) : IO (Except Error String) := ExceptT.run do
  let info ← ExceptT.mk (rpc (client.getDescriptorInfo branch))
  let addresses ← ExceptT.mk (rpc (client.deriveAddresses info.descriptor
    (if info.isRange then some Descriptor.window else none)))
  let address ← match info.isRange, addresses.toList with
    | false, address :: _ => pure address
    | _, addresses => ExceptT.mk (firstUnused (used client) addresses)
  unless CoreRpc.watched (← ExceptT.mk (rpc (client.call "getaddressinfo" #[.str address]))) do throw changeNotWatched
  return address

structure Result where
  psbt : String
  feeSats : Nat
  changePosition : Json

def Result.json (result : Result) (quote : Option Augur.Quote := none) : Json := Json.mkObj <| [
  ("psbt", .str result.psbt), ("fee_sats", toJson result.feeSats),
  ("change_position", result.changePosition)] ++ (quote.map (fun q => [("augur_quote", q.json)])).getD []

def mismatch : Error := .onchain "psbtRequestMismatch: The node's PSBT is not the transaction requested"
def feeMismatch : Error := .onchain "psbtFeeMismatch: The fee reported is not the fee the PSBT pays"
def feeTooHigh : Error :=
  .onchain "feeTooHigh: The fee rate is above 10000 sat/vB; --allow-high-fee accepts it"
def duplicateInput : Error := .onchain "duplicateInput: An input is given more than once"

/-- The outpoint an input names, in the byte order a transaction carries. -/
def outpoint (input : CoreRpc.Input) : Option OutPoint :=
  (Hex.decode input.txid).bind fun txid =>
    if txid.size = 32 ∧ input.vout < 4294967296 then
      some ⟨⟨txid.data.reverse⟩, UInt32.ofNat input.vout⟩
    else none

/-- No outpoint is named twice. An input that names none is left for the node to refuse. -/
def distinct (inputs : Array CoreRpc.Input) : Bool :=
  decide (inputs.toList.filterMap outpoint).Nodup

/-- Local checks for the descriptors among the inputs, before any request. -/
def validateDescriptors (funded : Bool) (inputs : Array String) : Except Error Unit := do
  for input in inputs.map Amount.trimInput do
    if descriptorLike input then
      let _ ← (Descriptor.branches input).mapError (.onchain ·.message)
  if funded then let _ ← changeBranch inputs

/-- Local checks for inputs before requesting a quote. Descriptor expansion still needs Core. -/
def validateExplicitInputs (inputs : Array String) : Except Error Unit := do
  let inputs ← ((inputs.map Amount.trimInput).filter (!descriptorLike ·)).mapM explicitInput
  unless inputs.all (fun input => (outpoint input).isSome) do
    throw (.onchain "invalidInput: Expected a 32-byte transaction id")
  unless distinct inputs do throw duplicateInput

/-- What was asked of the node, as a transaction carries it: every input as an outpoint and every
output as its script and whole satoshis. None when an input names no outpoint, an address is not
one of this network, or an amount is not whole satoshis. -/
def request (net : Address.Network) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) : Option Psbt.Request :=
  let points := inputs.toList.filterMap outpoint
  let payments := outputs.toList.filterMap fun (address, value) =>
    match Address.decodeScript net address with
    | .ok script => if value.msat % 1000 = 0 then some (script, value.msat / 1000) else none
    | .error _ => none
  if points.length = inputs.size ∧ payments.length = outputs.size then some ⟨points, payments⟩
  else none

/-- The first input whose hash type field asks the signer for anything but ALL (1) or DEFAULT (0), the
types that cover the whole transaction: its position and that type. -/
def openHashType (fields : List Psbt.InputFields) : Option (Nat × UInt32) :=
  fields.zipIdx.findSome? fun (input, index) =>
    input.sighashType.bind fun type => if type = 0 ∨ type = 1 then none else some (index, type)

/-- Refuse a PSBT that asks for a signature which leaves part of the transaction open. -/
def signsAll (fields : List Psbt.InputFields) : Except Error Unit :=
  match openHashType fields with
  | none => .ok ()
  | some (index, type) => .error (.onchain <| s!"psbtSighashType: Input {index} of the node's PSBT asks " ++
      s!"for a signature of hash type {PsbtCli.hashTypeText type}; only ALL (0x01) and DEFAULT (0x00) are accepted")

/-- The transaction a PSBT from the node signs, when no input asks for a signature that leaves part of it
open. The spelling the node sent is checked before the parser trims it. -/
def inspected (psbt : String) : Except Error (Transaction × List Psbt.InputFields) := do
  unless (Base64.decode psbt).isSome do throw (.offline "psbtBase64")
  let (tx, fields) ← PsbtCli.inspect psbt
  signsAll fields
  return (tx, fields)

/-- Refuse a transaction that is not the one requested. -/
def matched (mode : Psbt.Mode) (request : Option Psbt.Request) (tx : Transaction) : Except Error Unit :=
  if request.any (Psbt.matchesRequest mode · tx) then .ok () else .error mismatch

/-- Judge a quote by Core's answer for its target. For a target longer than its history allows Core answers
with its longest shorter one, and that estimate counts. What stopped Core from answering, such as the time
limit, is named itself. -/
def withinFeeLimit (quote : Augur.Quote) (answer : Except CoreRpc.Error CoreRpc.FeeEstimate) :
    Except Error Unit :=
  let refusal := fun core => Augur.feeLimit quote core
    "Use --fee-rate instead of the Augur flags, or accept this rate with --allow-high-fee"
  match answer with
  | .ok (.rate estimate blocks) =>
    if Augur.withinLimit quote.rate (some estimate) then .ok () else
      let target := if blocks == quote.blocks then "" else s!", which is for {blocks} blocks instead of {quote.blocks}"
      .error (refusal s!"and above 5 times Bitcoin Core's estimate of {Augur.satText estimate} sat/vB{target}")
  | .ok (.none reason) =>
    .error (refusal s!"and Bitcoin Core has no estimate to compare it with ({reason})")
  | .error failure =>
    .error (if failure.refused then
      refusal s!"and Bitcoin Core gave no estimate to compare it with ({failure.message})"
      else .onchain failure.message)

/-- Whether a quote may be used without `--allow-high-fee`. Core is asked only when the answer matters. -/
def checkFeeLimit (client : CoreRpc.Client) (quote : Augur.Quote) : IO (Except Error Unit) := do
  if Augur.withinLimit quote.rate none then return .ok ()
  return withinFeeLimit quote (← client.estimateSmartFee quote.blocks)

/-- The warning for a quote below the lowest rate the node's mempool takes. The answer can only warn, so
without one, whatever the reason, there is no warning and the command goes on. -/
def belowMempoolMinimum (quote : Augur.Quote) (answer : Except CoreRpc.Error Bitcoin.Amount) : Option String := do
  let minimum ← answer.toOption
  guard (quote.rate.msat < minimum.msat)
  return s!"belowMempoolMinimum: The server's rate of {Augur.satText quote.rate} sat/vB is below " ++
    s!"{Augur.satText minimum} sat/vB, the lowest this node's mempool takes, so the node may not pass " ++
    "the transaction on"

/-- Refuse a fee above the ceiling for the transaction's predicted size, unless allowed. -/
def withinCeiling (allowHighFee : Bool) (tx : Transaction) (feeSats : Nat) : Except Error Unit :=
  if !allowHighFee && Fee.aboveCeiling feeSats tx.inputs.size tx.outputs.size then .error feeTooHigh
  else .ok ()

/-- The transaction in the node's PSBT, when it has locktime zero and spends exactly the inputs
asked for, in order and with final sequences, to exactly the outputs asked for. -/
def exact (net : Option Address.Network) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (psbt : String) :
    Except Error (Transaction × List Psbt.InputFields) := do
  let (tx, fields) ← inspected psbt
  matched .exact (net.bind (request · inputs outputs)) tx
  return (tx, fields)

/-- The inputs' justified total when the PSBT carries every value, `none` when no input carries
any UTXO record, and `feeMismatch` when any UTXO record is forged, contradictory, or only
partially present. -/
def checkedTotalIn? (tx : Transaction) (fields : List Psbt.InputFields) :
    Except Error (Option Nat) :=
  match Psbt.totalIn? tx fields with
  | some total => .ok (some total)
  | none => if Psbt.noInputUtxos tx fields then .ok none else .error feeMismatch

/-- `onchain-create-psbt`'s answer: the fee is what inputs worth `total` satoshis leave after the
outputs. -/
def created (allowHighFee : Bool) (tx : Transaction) (total : Nat) (psbt : String) :
    Except Error Result := do
  unless Psbt.totalOut tx ≤ total do throw (.onchain "insufficientFunds: Outputs exceed the inputs")
  let feeSats := total - Psbt.totalOut tx
  withinCeiling allowHighFee tx feeSats
  return { psbt, feeSats, changePosition := .null }

/-- The warning for a `--fee-rate` given to `onchain-create-psbt`, with the fee the PSBT pays and about
what rate that is, rounded to a thousandth. The size takes the outputs as they are and every input as P2WPKH,
since the inputs' scripts are not always known here. -/
def feeRateIgnored (tx : Transaction) (feeSats : Nat) : String :=
  let inputs := List.replicate tx.inputs.size Fee.p2wpkhSize
  let vbytes := Fee.vbytes (Fee.transactionWeight inputs (tx.outputs.toList.map (·.scriptPubKey.size)))
  let rate : Amount := ⟨(feeSats * 1000 + vbytes / 2) / vbytes⟩
  "feeRateIgnored: --fee-rate sets no fee here. The command adds no change, so what the outputs leave is " ++
    s!"the fee: {feeSats} sat, about {Augur.satText rate} sat/vB at {vbytes} vB if every input is P2WPKH"

def fundedScript (net : Address.Network) : Option String → Except Error (Option ByteArray)
  | none => .ok none
  | some address => (Address.decodeScript net address).map some |>.mapError (fun _ => mismatch)

def fundedPosition (size : Nat) (position : Int) : Except Error (Option Nat) :=
  if position = -1 then .ok none
  else if 0 ≤ position ∧ position.toNat < size then .ok (some position.toNat)
  else .error mismatch

def fundedFee (raw : Json) : Except Error Nat := do
  let rawFee ← (raw.getObjVal? "fee").mapError (fun _ => Error.onchain CoreRpc.Error.invalidResult.message)
  let fee ← exactWholeSat (← (CoreRpc.amount rawFee).mapError (fun e => Error.onchain e.message))
  let feeSats := fee.msat / 1000
  if feeSats ≤ 18446744073709551615 then return feeSats
  throw (.onchain "invalidFee: Fee exceeds unsigned 64-bit satoshis")

/-- `onchain-create-funded-psbt`'s answer from the node's reply: the PSBT has locktime zero,
spends every input asked for, pays exactly the outputs asked for and at most one more, at the
change position the node names and to the change address when one was asked for. The PSBT
carries its inputs' values, and the fee the node reports is the fee they leave after the outputs. -/
def funded (net : Option Address.Network) (allowHighFee : Bool) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (change : Option String) (raw : Json) : Except Error Result := do
  let psbt ← (raw.getObjValAs? String "psbt").mapError (fun _ => Error.onchain CoreRpc.Error.invalidResult.message)
  let (tx, fields) ← inspected psbt
  let feeSats ← fundedFee raw
  let some net := net | throw mismatch
  let script ← fundedScript net change
  let changePosition ← (raw.getObjValAs? Int "changepos").mapError (fun _ => mismatch)
  let position ← fundedPosition tx.outputs.size changePosition
  matched (.funded script position) (request net inputs outputs) tx
  let some total := Psbt.totalIn? tx fields | throw feeMismatch
  unless Psbt.totalOut tx + feeSats = total do throw feeMismatch
  withinCeiling allowHighFee tx feeSats
  return { psbt, feeSats, changePosition := toJson changePosition }

/-- Decode an input value from Core and refuse fractional satoshis before it can enter a sum. -/
def rpcInputAmount (value : Json) : Except Error Amount := do
  let amount ← (CoreRpc.amount value).mapError (fun e => .onchain e.message)
  exactWholeSat amount

def hexField (raw : Json) : Option ByteArray :=
  (raw.getObjValAs? String "hex").toOption.bind Hex.decode

/-- The output an input spends, from a serialized transaction that has the txid it names. -/
def spentOutput (bytes : ByteArray) (input : CoreRpc.Input) : Option TxOutput := do
  let previous ← (parseTransaction bytes).toOption
  let point ← outpoint input
  Psbt.spentOutput? ⟨point, .empty, 0⟩ previous.transaction

/-- The output an input spends, from a `getrawtransaction` answer: from the serialized transaction, never
from the decoded fields beside it. -/
def rawOutput (raw : Json) (input : CoreRpc.Input) : Except Error TxOutput :=
  match (hexField raw).bind (spentOutput · input) with
  | some output => .ok output
  | none => .error (.onchain CoreRpc.Error.invalidResult.message)

/-- What the node says of the coin an input spends: its `gettxout` answer, or its `getrawtransaction`
answer with the input that names the output. -/
inductive InputReply where
  | txout (unspent : Json)
  | rawTx (raw : Json) (input : CoreRpc.Input)

/-- Validate each reply before it can enter the input total. -/
def inputReplyAmount : InputReply → Except Error Amount
  | .txout unspent => do
    let value ← (unspent.getObjVal? "value").mapError
      (fun _ => Error.onchain CoreRpc.Error.invalidResult.message)
    rpcInputAmount value
  | .rawTx raw input => (rawOutput raw input).map fun output => .ofSats output.amount.toNat

/-- Decode one input's Core RPC reply and add its whole-satoshi value to `total`. -/
def addInputReply (total : Nat) (reply : InputReply) : Except Error Nat := do
  let amount ← inputReplyAmount reply
  return total + amount.msat / 1000

/-- Decode and sum Core input-value replies in whole satoshis, refusing fractional satoshis
on any single reply before summing. -/
def sumInputReplies (replies : List InputReply) : Except Error Nat :=
  replies.foldlM addInputReply 0

/-- What the node says of the coin an input spends: from the unspent set, the mempool included, or
else the transaction that made it, which a spent coin needs and only a node that indexes transactions
can give. A node that refuses `gettxout`, also by HTTP 403 from its list of allowed calls, is asked for
the transaction too. -/
def coin (client : CoreRpc.Client) (input : CoreRpc.Input) : IO (Except Error InputReply) := do
  match ← client.call "gettxout" #[.str input.txid, toJson input.vout, .bool true] with
  | .ok unspent => if (unspent.getObjVal? "value").isOk then return .ok (.txout unspent)
  | .error e => unless e.refused do return .error (.onchain e.message)
  return (← rpc (client.call "getrawtransaction" #[.str input.txid, .bool true])).map (.rawTx · input)

/-- What the node says the inputs are worth together, in whole satoshis. -/
def inputTotal (client : CoreRpc.Client) (inputs : Array CoreRpc.Input) : IO (Except Error Nat) := do
  let mut replies : Array InputReply := #[]
  for input in inputs do
    let reply ← match ← coin client input with
      | .error e => return .error e
      | .ok reply => pure reply
    match inputReplyAmount reply with
    | .error e => return .error e
    | .ok _ => replies := replies.push reply
  return sumInputReplies replies.toList

/-- Expand, probe and submit using one supplied client, including its limits. Nothing is handed
on unless the node's PSBT is the transaction requested. -/
def fetch (client : CoreRpc.Client) (args : Args) (outputs : Array (String × Amount)) : IO (Except Error Result) := do
  let inputs ← match ← expand client args.inputs with
    | .error e => return .error e
    | .ok inputs => pure inputs
  unless distinct inputs do return .error duplicateInput
  if outputs.any (fun (address, _) => address.contains ':') then return .error invalidOutput
  -- The addresses are read for this network only once the node has answered.
  let net := (PsbtCli.network args.network).toOption
  if args.funded then
    let change ← match changeBranch args.inputs with
      | .error e => return .error e
      | .ok none => pure none
      | .ok (some branch) => match ← changeAddress client branch with
        | .error e => return .error e
        | .ok address => pure (some address)
    let options := (change.map (fun s => [("changeAddress", .str s)])).getD [] ++
      (args.confTarget.map (fun n => [("conf_target", toJson n)])).getD [] ++
      (args.estimateMode.map (fun s => [("estimate_mode", .str s)])).getD [] ++
      (args.feeRate.map (fun a => [("fee_rate", Json.num ⟨Int.ofNat a.msat, 3⟩)])).getD []
    match ← rpc (client.walletCreateFundedPsbtCommand inputs outputs options) with
    | .error e => return .error e
    | .ok raw => return funded net args.allowHighFee inputs outputs change raw
  else
    match ← rpc (client.createPsbt inputs outputs) with
    | .error e => return .error e
    | .ok psbt =>
      let (tx, fields) ← match exact net inputs outputs psbt with
        | .error e => return .error e
        | .ok inspected => pure inspected
      let total ← match checkedTotalIn? tx fields with
        | .error e => return .error e
        | .ok (some total) => pure total
        | .ok none => match ← inputTotal client inputs with
          | .error e => return .error e
          | .ok total => pure total
      let result := created args.allowHighFee tx total psbt
      if let (some _, .ok result) := (args.feeRate, result) then
        client.warn (feeRateIgnored tx result.feeSats)
      return result

end Cyberkrill.PsbtCommands
