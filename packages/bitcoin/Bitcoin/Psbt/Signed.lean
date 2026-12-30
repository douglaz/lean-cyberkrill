/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.Inspect

/-! # Whether a signed transaction is the one that was built

What a signer returns is compared with the PSBT that was built, and the hash type of each signature
it holds is read. A signature that does not cover the whole transaction lets others change it later.
Nothing here verifies a signature: a wrong one is refused by the network. -/

namespace Bitcoin.Psbt

/-! ## The same transaction -/

/-- The first difference between the transaction that was built and the signed one. -/
inductive Change where
  | version (built signed : UInt32)
  | inputCount (built signed : Nat)
  | outputCount (built signed : Nat)
  | outpoint (index : Nat) (built signed : OutPoint)
  | sequence (index : Nat) (built signed : UInt32)
  | amount (index : Nat) (built signed : UInt64)
  | script (index : Nat) (built signed : ByteArray)
  | locktime (built signed : UInt32)
  deriving Repr, DecidableEq

def firstInput : Nat → List TxInput → List TxInput → Option Change
  | index, a :: built, b :: signed =>
    if a.previousOutput ≠ b.previousOutput then
      some (.outpoint index a.previousOutput b.previousOutput)
    else if a.sequence ≠ b.sequence then some (.sequence index a.sequence b.sequence)
    else firstInput (index + 1) built signed
  | _, _, _ => none

def firstOutput : Nat → List TxOutput → List TxOutput → Option Change
  | index, a :: built, b :: signed =>
    if a.amount ≠ b.amount then some (.amount index a.amount b.amount)
    else if a.scriptPubKey ≠ b.scriptPubKey then some (.script index a.scriptPubKey b.scriptPubKey)
    else firstOutput (index + 1) built signed
  | _, _, _ => none

/-- The first difference in what a signer must leave alone: version, inputs, outputs and lock time.
Signature scripts are left out, since signing fills them. -/
def firstChange (built signed : Transaction) : Option Change :=
  if built.version ≠ signed.version then some (.version built.version signed.version)
  else if built.inputs.size ≠ signed.inputs.size then
    some (.inputCount built.inputs.size signed.inputs.size)
  else if built.outputs.size ≠ signed.outputs.size then
    some (.outputCount built.outputs.size signed.outputs.size)
  else (firstInput 0 built.inputs.toList signed.inputs.toList).or <|
    (firstOutput 0 built.outputs.toList signed.outputs.toList).or <|
    if built.locktime ≠ signed.locktime then some (.locktime built.locktime signed.locktime)
    else none

/-! ## The signatures -/

/-- A signature as it stands in a PSBT, a script or a witness, with its hash type byte. -/
inductive Signature where
  | ecdsa (bytes : ByteArray)
  | schnorr (bytes : ByteArray)
  deriving Repr, DecidableEq

/-- Whether the signature covers every input and output: hash type ALL (0x01), or for Schnorr also
the 64-byte form, which has no hash type byte and covers the same (BIP341). -/
def Signature.coversAll : Signature → Bool
  | .ecdsa bytes => bytes.data.back? == some 1
  | .schnorr bytes => bytes.size == 64 || bytes.size == 65 && bytes.data.back? == some 1

/-- The data of each opcode that pushes any, after the reversed `acc`. A push that runs past the end
stops the walk. `fuel` bounds the opcodes read. A loop, since a script can hold millions of them. -/
private def pushes : Nat → List ByteArray → List UInt8 → List ByteArray
  | fuel + 1, acc, op :: rest =>
    -- OP_PUSHDATA1, 2 and 4 give the length in the bytes that follow; below them the opcode is it.
    let width := match op with | 0x4c => 1 | 0x4d => 2 | 0x4e => 4 | _ => 0
    let length := if width ≠ 0 then CompactSize.decodeLE (rest.take width)
      else if op.toNat < 0x4c then op.toNat else 0
    let rest := rest.drop width
    let data := rest.take length
    if data.length < length then acc.reverse
    else pushes fuel (if data.isEmpty then acc else ⟨data.toArray⟩ :: acc) (rest.drop length)
  | _, acc, _ => acc.reverse

/-- The data a script pushes, in order. -/
def dataPushes (script : ByteArray) : List ByteArray :=
  pushes script.size [] script.data.toList

/-- A Taproot output: `OP_1` and a 32-byte push. -/
def isTaproot (script : ByteArray) : Bool :=
  script.size == 34 && script.data[0]? == some 0x51 && script.data[1]? == some 0x20

/-- Whether a witness, its annex aside, has the shape of a Taproot script spend: the last item is a
control block of leaf version 0xc0. No other spend can end so, because 0xc0 and 0xc1 start neither
a public key nor a witness script that can succeed. -/
private def isScriptPath (witness : List ByteArray) : Bool :=
  2 ≤ witness.length && witness.getLast?.any fun block =>
    validControlBlockSize block.size && block.data[0]?.any (· &&& 0xfe == 0xc0)

/-- The signatures in an input's final data. A Taproot key spend is the one witness item, the annex
aside. An ECDSA signature is any push or item that is strict DER and one more byte, a form consensus
requires of every ECDSA signature. Nothing is recognised in a Taproot script spend.

`taproot` says what the output being spent is known to be. When it is not known the witness's shape
decides: a coin that needs a signature and is spent by one witness item is a Taproot one. -/
def finalSignatures (isDer : ByteArray → Bool) (taproot : Option Bool) (scriptSig : ByteArray)
    (witness : List ByteArray) : List Signature :=
  let annex := 2 ≤ witness.length && witness.getLast?.any (·.data[0]? == some 0x50)
  let spend := if annex then witness.dropLast else witness
  let keySpend := match spend with
    | [item] => scriptSig.isEmpty && (item.size == 64 || item.size == 65)
    | _ => false
  if taproot.getD (scriptSig.isEmpty && (keySpend || isScriptPath spend)) then
    if keySpend then spend.map .schnorr else []
  else (dataPushes scriptSig ++ witness).filter (fun item =>
    !item.isEmpty && isDer (item.extract 0 (item.size - 1))) |>.map .ecdsa

/-- How far signing an input has come. -/
inductive Progress where
  | unsigned | partly | final
  deriving Repr, DecidableEq

/-- What the signed file holds for one input: the signatures in the PSBT's own records, and those
recognised in its final data. -/
structure InputReport where
  progress : Progress
  records : List Signature
  final : List Signature
  deriving Repr, DecidableEq

/-- The signatures that count for an input. Once it has final data only those in it do, since that is
what the network sees: a record beside it says nothing about final data that is not recognised. -/
def InputReport.signatures (report : InputReport) : List Signature :=
  if report.progress = .final then report.final else report.records

/-- The script of the output an input spends. Only the file that was built is taken at its word. The
signed one counts through a previous transaction that hashes to the identifier the input names, so
that whoever returned it cannot say what a coin is. -/
def spentScript? (input : TxInput) (built signed : InputFields) : Option ByteArray :=
  let proven := fun (fields : InputFields) =>
    (fields.nonWitnessUtxo.bind (spentOutput? input)).map (·.scriptPubKey)
  (proven built).or <| (proven signed).or <| built.witnessUtxo.map (·.scriptPubKey)

def inputReport (isDer : ByteArray → Bool) (input : TxInput) (built signed : InputFields) :
    InputReport :=
  let scriptSig := signed.finalScriptSig.getD ByteArray.empty
  let witness := signed.finalScriptWitness.getD []
  let records := signed.partialSigs.map (.ecdsa ·.2) ++
    (signed.tapKeySig.toList ++ signed.tapScriptSigs.map (·.2)).map .schnorr
  { progress := if !scriptSig.isEmpty || !witness.isEmpty then .final
      else if records.isEmpty then .unsigned else .partly
    records
    final := finalSignatures isDer ((spentScript? input built signed).map isTaproot) scriptSig witness }

/-! ## The whole check -/

/-- Why a signed transaction is refused. -/
inductive SignedRefusal where
  | changed (change : Change)
  | value (index built signed : Nat)
  | notSigned
  | notForAll (index : Nat) (signature : Signature)
  deriving Repr, DecidableEq

/-- A transaction and the fields of each of its inputs. -/
structure Filled where
  transaction : Transaction
  fields : List InputFields

/-- A raw transaction in the same form: its scripts and witnesses are final data. -/
def Filled.ofRaw (raw : WitnessTransaction) : Filled :=
  ⟨raw.transaction, raw.transaction.inputs.toList.zipWith (fun input witness =>
    { finalScriptSig := some input.scriptSig, finalScriptWitness := some witness }) raw.witnesses⟩

/-- Each input of the signed transaction with its fields in both files. -/
def Filled.inputs (built signed : Filled) : List (TxInput × InputFields × InputFields) :=
  let (before, after) := (built.fields.toArray, signed.fields.toArray)
  signed.transaction.inputs.toList.zipIdx.map fun (input, index) =>
    (input, before[index]?.getD {}, after[index]?.getD {})

/-- The first input to which both files justify a value, and not the same one. -/
def firstValueChange (inputs : List (TxInput × InputFields × InputFields)) : Option SignedRefusal :=
  inputs.zipIdx.findSome? fun ((input, before, after), index) =>
    match inputValue? input before, inputValue? input after with
    | some a, some b => if a = b then none else some (.value index a b)
    | _, _ => none

/-- The first signature, in a record or in final data, that leaves part of the transaction open. -/
def firstOpenSignature (reports : List InputReport) : Option SignedRefusal :=
  reports.zipIdx.findSome? fun (report, index) =>
    ((report.records ++ report.final).find? (!·.coversAll)).map (.notForAll index)

/-- Accept what a signer returned, with a report on each input, or give the first reason not to. -/
def checkSigned (isDer : ByteArray → Bool) (built signed : Filled) :
    Except SignedRefusal (List InputReport) :=
  let inputs := built.inputs signed
  let reports := inputs.map fun (input, before, after) => inputReport isDer input before after
  match firstChange built.transaction signed.transaction with
  | some change => .error (.changed change)
  | none => match (firstValueChange inputs).or <|
        if reports.all (·.progress == .unsigned) then some .notSigned else firstOpenSignature reports with
    | some refusal => .error refusal
    | none => .ok reports

end Bitcoin.Psbt
