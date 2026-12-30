/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.Fields

/-! # What a PSBT spends, pays and leaves as its fee

A signer is shown amounts taken from the PSBT itself. These functions give an input a value
only when the PSBT justifies it, add values as natural numbers, and compare the transaction
being signed with what was asked for. Nothing here executes a script or checks a signature. -/

namespace Bitcoin.Psbt

/-- The output of `previous` that `input` spends: present only when the double-SHA-256
identifier of `previous` is the one the input names and its index is in range. -/
def spentOutput? (input : TxInput) (previous : Transaction) : Option TxOutput :=
  if previous.txid = input.previousOutput.txid then
    previous.outputs[input.previousOutput.index.toNat]?
  else none

/-- The satoshis an input spends, when the PSBT justifies them. A previous transaction must be
the one the input names. A witness output stands alone only without one; given both, they must
agree on the amount and the script. -/
def inputValue? (input : TxInput) (fields : InputFields) : Option Nat :=
  match fields.nonWitnessUtxo, fields.witnessUtxo with
  | none, none => none
  | none, some output => some output.amount.toNat
  | some previous, none => (spentOutput? input previous).map (·.amount.toNat)
  | some previous, some output =>
    (spentOutput? input previous).bind fun spent =>
      if spent.amount = output.amount ∧ spent.scriptPubKey = output.scriptPubKey then
        some output.amount.toNat
      else none

/-- The value of each input, in order. -/
def inputValues (tx : Transaction) (inputs : List InputFields) : List (Option Nat) :=
  List.zipWith inputValue? tx.inputs.toList inputs

/-- `total` and the sum of the values, when every one is present. -/
def sumFrom (total : Nat) : List (Option Nat) → Option Nat
  | [] => some total
  | none :: _ => none
  | some value :: rest => sumFrom (total + value) rest

/-- The sum of the values, when every one is present. -/
def sumAll (values : List (Option Nat)) : Option Nat := sumFrom 0 values

/-- The satoshis the inputs spend: present only when each input has its own fields and a
justified value. The sum is exact, with no 64-bit reduction. -/
def totalIn? (tx : Transaction) (inputs : List InputFields) : Option Nat :=
  if tx.inputs.size = inputs.length then sumAll (inputValues tx inputs) else none

/-- The satoshis the outputs pay, as an exact sum. -/
def totalOut (tx : Transaction) : Nat := (tx.outputs.toList.map (·.amount.toNat)).sum

/-- The fee: present only when every input value is justified and the inputs cover the outputs. -/
def fee? (tx : Transaction) (inputs : List InputFields) : Option Nat :=
  match totalIn? tx inputs with
  | some total => if totalOut tx ≤ total then some (total - totalOut tx) else none
  | none => none

/-- Whether no input carries a `witness_utxo` or `non_witness_utxo` record, with one field map per
input. -/
def noInputUtxos (tx : Transaction) (inputs : List InputFields) : Bool :=
  tx.inputs.size == inputs.length &&
    inputs.all fun fields => fields.nonWitnessUtxo.isNone && fields.witnessUtxo.isNone

/-- The outpoints a transaction spends, in order. -/
def outpoints (tx : Transaction) : List OutPoint := tx.inputs.toList.map (·.previousOutput)

/-- What a transaction pays, in order: each output's script and satoshis. -/
def payments (tx : Transaction) : List (ByteArray × Nat) :=
  tx.outputs.toList.map fun output => (output.scriptPubKey, output.amount.toNat)

/-- What was asked of the node: the outpoints to spend, and each script with its satoshis. -/
structure Request where
  inputs : List OutPoint
  outputs : List (ByteArray × Nat)

/-- How a zero-locktime transaction must follow its request. -/
inductive Mode where
  /-- Exactly the requested inputs, in order and with final sequences, and exactly the requested
  outputs. -/
  | exact
  /-- The node funded the transaction: it may add inputs, and one output at `position`, which
  pays `change` when a change script was asked for. Without a position it adds no output. -/
  | funded (change : Option ByteArray) (position : Option Nat)

/-- Whether a zero-locktime transaction is what was asked for. Outputs are compared as a
multiset, since the node chooses their order. -/
def matchesRequest (mode : Mode) (request : Request) (tx : Transaction) : Bool :=
  tx.locktime == 0 && match mode with
  | .exact =>
    tx.inputs.toList.all (fun input => input.sequence == 0xffffffff) &&
      outpoints tx == request.inputs && decide ((payments tx).Perm request.outputs)
  | .funded change position =>
    decide (outpoints tx).Nodup &&
      request.inputs.all (fun point => (outpoints tx).contains point) &&
      match position with
      | none => decide ((payments tx).Perm request.outputs)
      | some index =>
        match (payments tx)[index]? with
        | none => false
        | some extra =>
          decide (((payments tx).eraseIdx index).Perm request.outputs) &&
            change.all (fun script => decide (extra.1 = script))

end Bitcoin.Psbt
