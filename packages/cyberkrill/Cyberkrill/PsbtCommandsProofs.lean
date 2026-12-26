/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.PsbtCommands

namespace Cyberkrill.PsbtCommands

open Bitcoin Lean

private theorem inspected_spec {text : String} {tx : Transaction} {fields : List Psbt.InputFields} :
    inspected text = .ok (tx, fields) ↔
      (Base64.decode text).isSome = true ∧ PsbtCli.inspect text = .ok (tx, fields) := by
  unfold inspected
  by_cases valid : (Base64.decode text).isSome <;> simp [valid, bind, Except.bind]

private theorem ceiling_spec (allow : Bool) (tx : Transaction) (fee : Nat) :
    withinCeiling allow tx fee = .ok () ↔
      (allow = false → Fee.aboveCeiling fee tx.inputs.size tx.outputs.size = false) := by
  cases allow <;> cases high : Fee.aboveCeiling fee tx.inputs.size tx.outputs.size <;>
    simp [withinCeiling, high]

/-- Creation reports the fee implied by the transaction and honors the fee ceiling. -/
theorem created_spec (allow : Bool) (tx : Transaction) (total : Nat) (text : String)
    (result : Result) :
    created allow tx total text = .ok result ↔
      result.psbt = text ∧ result.changePosition = .null ∧
      Psbt.totalOut tx + result.feeSats = total ∧
      (allow = false → Fee.aboveCeiling result.feeSats tx.inputs.size tx.outputs.size = false) := by
  unfold created
  by_cases enough : Psbt.totalOut tx ≤ total
  · simp only [enough, ite_true, bind, Except.bind, pure, Except.pure]
    cases pass : withinCeiling allow tx (total - Psbt.totalOut tx) with
    | error e =>
      simp only [reduceCtorEq, false_iff]
      intro h
      have fee : result.feeSats = total - Psbt.totalOut tx := by omega
      have ok := (ceiling_spec allow tx _).2 (fee ▸ h.2.2.2)
      rw [pass] at ok
      cases ok
    | ok accepted =>
      cases accepted
      have guarded := (ceiling_spec allow tx _).1 pass
      simp only [Except.ok.injEq]
      constructor
      · rintro rfl
        exact ⟨rfl, rfl, by dsimp; omega, guarded⟩
      · rcases result with ⟨psbt, fee, position⟩
        rintro ⟨rfl, rfl, sum, -⟩
        congr
        change Psbt.totalOut tx + fee = total at sum
        omega
  · simp [enough, bind, Except.bind, show ∀ n, Psbt.totalOut tx + n ≠ total from by
      intro n
      omega]

theorem created_insufficient (allow : Bool) (tx : Transaction) (total : Nat) (text : String)
    (low : total < Psbt.totalOut tx) :
    created allow tx total text = .error (.onchain "insufficientFunds: Outputs exceed the inputs") := by
  simp [created, show ¬ Psbt.totalOut tx ≤ total by omega, bind, Except.bind, throw, throwThe, MonadExceptOf.throw]

theorem created_highFee (tx : Transaction) (total fee : Nat) (text : String)
    (sum : Psbt.totalOut tx + fee = total)
    (high : Fee.aboveCeiling fee tx.inputs.size tx.outputs.size = true) :
    created false tx total text = .error feeTooHigh := by
  simp [created, show Psbt.totalOut tx ≤ total by omega,
    show total - Psbt.totalOut tx = fee by omega, withinCeiling, high, bind, Except.bind]

/-- A returned PSBT parses and spends exactly the inputs and outputs requested. -/
theorem exact_spec (net : Option Address.Network) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (text : String) (tx : Transaction)
    (fields : List Psbt.InputFields) :
    exact net inputs outputs text = .ok (tx, fields) ↔
      (Base64.decode text).isSome = true ∧ PsbtCli.inspect text = .ok (tx, fields) ∧
      (net.bind (request · inputs outputs)).any (Psbt.matchesRequest .exact · tx) = true := by
  unfold exact
  cases seen : inspected text with
  | error e =>
    simp only [bind, Except.bind, reduceCtorEq, false_iff]
    rintro ⟨valid, parsed, -⟩
    have impossible := (inspected_spec).2 ⟨valid, parsed⟩
    rw [seen] at impossible
    cases impossible
  | ok pair =>
    obtain ⟨actual, actualFields⟩ := pair
    obtain ⟨valid, parsed⟩ := inspected_spec.mp seen
    simp only [bind, Except.bind, pure, Except.pure, valid, parsed, true_and, Except.ok.injEq,
      Prod.mk.injEq]
    by_cases same : (net.bind (request · inputs outputs)).any
        (Psbt.matchesRequest .exact · actual) = true
    · simp [matched, same, and_assoc]
      rintro rfl rfl
      exact same
    · simp [matched, same]
      rintro rfl rfl
      simpa using same

/-- Creation uses a stated total only if the PSBT justifies it, and treats absent
UTXO metadata differently from inconsistent or forged records. -/
theorem checkedTotalIn?_spec (tx : Transaction) (fields : List Psbt.InputFields) (total : Nat) :
    (checkedTotalIn? tx fields = .ok (some total) ↔ Psbt.totalIn? tx fields = some total) ∧
    (checkedTotalIn? tx fields = .ok none ↔
      Psbt.totalIn? tx fields = none ∧ Psbt.noInputUtxos tx fields = true) ∧
    (checkedTotalIn? tx fields = .error feeMismatch ↔
      Psbt.totalIn? tx fields = none ∧ Psbt.noInputUtxos tx fields = false) := by
  cases h : Psbt.totalIn? tx fields <;> cases absent : Psbt.noInputUtxos tx fields <;>
    simp [checkedTotalIn?, h, absent]

private def emptyTx : Transaction := { version := 2, inputs := #[], outputs := #[], locktime := 0 }

example : (created false emptyTx 0 "psbt").isOk = true := by decide +kernel
example : created false emptyTx 10000000 "psbt" = .error feeTooHigh := by rfl
example : checkedTotalIn? emptyTx [] = .ok (some 0) := by rfl
example : (exact none #[] #[] "").isOk = false := by decide +kernel

/-- A change position denotes no change or an actual output index. -/
theorem fundedPosition_spec (size : Nat) (idx : Int) (pos : Option Nat) :
    fundedPosition size idx = .ok pos ↔
      (idx = -1 ∧ pos = none) ∨
      (0 ≤ idx ∧ idx.toNat < size ∧ pos = some idx.toNat) := by
  unfold fundedPosition
  split
  · rename_i h
    subst idx
    simp [eq_comm]
  · rename_i neg
    split
    · simp_all [eq_comm]
    · rename_i bad
      constructor
      · intro h
        cases h
      · rintro (⟨h, _⟩ | ⟨nonneg, small, _⟩)
        · exact (neg h).elim
        · exact (bad ⟨nonneg, small⟩).elim

private theorem script_spec {net : Address.Network} {change : Option String} {script : Option ByteArray}
    (ok : fundedScript net change = .ok script) :
    (change = none ∧ script = none) ∨
      ∃ address bytes, change = some address ∧ script = some bytes ∧
        Address.decodeScript net address = .ok bytes := by
  cases change with
  | none => simpa [fundedScript, eq_comm] using ok
  | some address =>
    cases bytes : Address.decodeScript net address with
    | error err => simp [fundedScript, bytes, Except.map, Except.mapError] at ok
    | ok data =>
      have eq : some data = script := by
        simpa [fundedScript, bytes, Except.map, Except.mapError] using ok
      exact .inr ⟨address, data, rfl, eq.symm, bytes⟩

private theorem fee_bound {raw : Json} {fee : Nat} (ok : fundedFee raw = .ok fee) :
    fee ≤ 18446744073709551615 := by
  unfold fundedFee at ok
  simp only [bind, Except.bind, pure, Except.pure] at ok
  split at ok
  · cases ok
  · split at ok
    · cases ok
    · split at ok
      · cases ok
      · split at ok
        · rename_i bound
          cases ok
          exact bound
        · cases ok

/-- Funded creation checks the funded transaction against its request, including change,
and checks the node's fee against the input and output amounts. -/
theorem funded_spec (net : Option Address.Network) (allow : Bool) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (change : Option String) (raw : Json) (result : Result)
    (ok : funded net allow inputs outputs change raw = .ok result) :
    ∃ tx fields total network req script pos, ∃ idx : Int,
      net = some network ∧ raw.getObjValAs? String "psbt" = .ok result.psbt ∧
      PsbtCli.inspect result.psbt = .ok (tx, fields) ∧
      request network inputs outputs = some req ∧ Psbt.totalIn? tx fields = some total ∧
      fundedFee raw = .ok result.feeSats ∧ Psbt.totalOut tx + result.feeSats = total ∧
      result.feeSats ≤ 18446744073709551615 ∧
      (allow = false → Fee.aboveCeiling result.feeSats tx.inputs.size tx.outputs.size = false) ∧
      Psbt.matchesRequest (.funded script pos) req tx = true ∧
      ((change = none ∧ script = none) ∨ ∃ address bytes,
        change = some address ∧ script = some bytes ∧ Address.decodeScript network address = .ok bytes) ∧
      raw.getObjValAs? Int "changepos" = .ok idx ∧ result.changePosition = toJson idx ∧
      (idx = -1 ↔ pos = none) ∧
      (0 ≤ idx ∧ idx.toNat < tx.outputs.size ↔ pos = some idx.toNat) ∧
      ((idx = -1 ∧ pos = none) ∨
        (0 ≤ idx ∧ idx.toNat < tx.outputs.size ∧ pos = some idx.toNat)) := by
  unfold funded at ok
  cases psbt : raw.getObjValAs? String "psbt" with
  | error err => simp [psbt, Except.mapError, bind, Except.bind] at ok
  | ok text =>
    simp only [psbt, Except.mapError, bind, Except.bind, pure, Except.pure] at ok
    cases seen : inspected text with
    | error err => simp [seen] at ok
    | ok pair =>
      obtain ⟨tx, fields⟩ := pair
      simp only [seen] at ok
      cases paid : fundedFee raw with
      | error err => simp [paid] at ok
      | ok fee =>
        simp only [paid] at ok
        cases net with
        | none => simp [throw, throwThe, MonadExceptOf.throw] at ok
        | some network =>
          cases decoded : fundedScript network change with
          | error err => simp [decoded] at ok
          | ok script =>
            simp only [decoded] at ok
            cases rawPos : raw.getObjValAs? Int "changepos" with
            | error err => simp [rawPos] at ok
            | ok idx =>
              simp only [rawPos] at ok
              cases position : fundedPosition tx.outputs.size idx with
              | error err => simp [position] at ok
              | ok pos =>
                simp only [position] at ok
                by_cases matchReq : (request network inputs outputs).any
                    (Psbt.matchesRequest (.funded script pos) · tx) = true
                · simp only [matched, matchReq, ite_true] at ok
                  cases justified : Psbt.totalIn? tx fields with
                  | none => simp [justified, throw, throwThe, MonadExceptOf.throw] at ok
                  | some total =>
                    simp only [justified] at ok
                    by_cases sum : Psbt.totalOut tx + fee = total
                    · simp only [sum, ite_true] at ok
                      cases ceiling : withinCeiling allow tx fee with
                      | error err => simp [ceiling] at ok
                      | ok passed =>
                        cases passed
                        simp only [ceiling, Except.ok.injEq] at ok
                        subst result
                        obtain ⟨req, asked, fits⟩ : ∃ req, request network inputs outputs = some req ∧
                            Psbt.matchesRequest (.funded script pos) req tx = true := by
                          simpa [Option.any_eq_true] using matchReq
                        refine ⟨tx, fields, total, network, req, script, pos, idx, rfl, rfl,
                          (inspected_spec.mp seen).2, asked, justified, rfl, sum,
                          fee_bound paid, (ceiling_spec _ _ _).mp ceiling, fits,
                          script_spec decoded, rfl, rfl, ?_, ?_, (fundedPosition_spec _ _ _).mp position⟩
                        · rcases (fundedPosition_spec _ _ _).mp position with
                            ⟨rfl, rfl⟩ | ⟨nonneg, _, rfl⟩
                          · simp
                          · simp
                            omega
                        · rcases (fundedPosition_spec _ _ _).mp position with
                            ⟨rfl, rfl⟩ | ⟨nonneg, valid, rfl⟩
                          · simp
                          · simp [nonneg, valid]
                    · simp [sum, throw, throwThe, MonadExceptOf.throw] at ok
                · simp [matched, matchReq] at ok

/-- Core's decoded amount is retained exactly when it represents whole satoshis. -/
theorem rpcInputAmount_spec (value : Json) (amount : Amount) :
    rpcInputAmount value = .ok amount ↔ CoreRpc.amount value = .ok amount ∧
      amount.msat % 1000 = 0 := by
  unfold rpcInputAmount
  cases parsed : CoreRpc.amount value with
  | error err => simp [Except.mapError, bind, Except.bind]
  | ok a =>
    have : (a.msat % 1000 != 0) = true ↔ a.msat % 1000 ≠ 0 := by simp
    simp only [Except.mapError, bind, Except.bind, exactWholeSat, this]
    split
    · rename_i fractional
      simp only [reduceCtorEq, Except.ok.injEq, false_iff]
      rintro ⟨rfl, whole⟩
      exact fractional whole
    · rename_i whole
      simp only [Except.ok.injEq]
      constructor
      · rintro rfl
        exact ⟨rfl, Decidable.not_not.mp whole⟩
      · exact (·.1)

private theorem rpcInputAmount_whole {value : Json} {a : Amount}
    (h : rpcInputAmount value = .ok a) : a.msat % 1000 = 0 :=
  ((rpcInputAmount_spec value a).mp h).2

private theorem inputReplyAmount_whole {reply : InputReply} {a : Amount}
    (ok : inputReplyAmount reply = .ok a) : a.msat % 1000 = 0 := by
  cases reply with
  | txout unspent =>
    unfold inputReplyAmount at ok
    cases h : unspent.getObjVal? "value" with
    | error err => simp [h, Except.mapError, bind, Except.bind] at ok
    | ok value => exact rpcInputAmount_whole (by simpa [h, Except.mapError, bind, Except.bind] using ok)
  | rawTx raw vout =>
    unfold inputReplyAmount requestedValue requestedOutput at ok
    cases list : raw.getObjValAs? (Array Json) "vout" with
    | error err => simp [list, Except.mapError, bind, Except.bind] at ok
    | ok outputs =>
      cases atIndex : outputs[vout]? with
      | none =>
        simp [list, atIndex, Except.mapError, bind, Except.bind,
          throw, throwThe, MonadExceptOf.throw] at ok
      | some output =>
        cases read : output.getObjVal? "value" with
        | error err => simp [list, atIndex, read, Except.mapError, bind, Except.bind, pure, Except.pure] at ok
        | ok value =>
          exact rpcInputAmount_whole
            (by simpa [list, atIndex, read, Except.mapError, bind, Except.bind, pure, Except.pure] using ok)

theorem addInputReply_spec (total : Nat) (reply : InputReply) (out : Nat) :
    addInputReply total reply = .ok out ↔
      ∃ a, inputReplyAmount reply = .ok a ∧ a.msat % 1000 = 0 ∧ out = total + a.msat / 1000 := by
  unfold addInputReply
  cases h : inputReplyAmount reply with
  | error err => simp [bind, Except.bind]
  | ok amount =>
    simp [bind, Except.bind, pure, Except.pure, inputReplyAmount_whole h, eq_comm]

/-- Fractional values supplied by Core fail before addition. -/
theorem rpcInputAmount_fractional (value : Json) (amount : Amount)
    (read : CoreRpc.amount value = .ok amount) (fraction : amount.msat % 1000 ≠ 0) :
    rpcInputAmount value = .error .wholeSatRequired := by
  simp [rpcInputAmount, read, exactWholeSat, fraction, Except.mapError, bind, Except.bind]

private theorem foldInputReplies (replies : List InputReply) (initial total : Nat) :
    replies.foldlM addInputReply initial = .ok total ↔
      ∃ amounts : List Amount, replies.map inputReplyAmount = amounts.map Except.ok ∧
        (∀ amount ∈ amounts, amount.msat % 1000 = 0) ∧
        total = initial + (amounts.map (fun a => a.msat / 1000)).sum := by
  induction replies generalizing initial total with
  | nil =>
    constructor
    · intro h
      exact ⟨[], rfl, by simp, (Except.ok.inj h).symm.trans (Nat.add_zero _).symm⟩
    · rintro ⟨_ | ⟨_, _⟩, h, _, sum⟩
      · simpa [pure, Except.pure] using sum.symm
      · cases h
  | cons reply rest ih =>
    cases parsed : inputReplyAmount reply with
    | error err =>
      simp only [List.foldlM, addInputReply, parsed, bind, Except.bind, reduceCtorEq, false_iff]
      rintro ⟨_ | ⟨a, tail⟩, h, _, _⟩ <;> simp [parsed] at h
    | ok amount =>
      have whole := inputReplyAmount_whole parsed
      simp only [List.foldlM, addInputReply, parsed, bind, Except.bind, pure, Except.pure, ih]
      constructor
      · rintro ⟨amounts, same, all, sum⟩
        refine ⟨amount :: amounts, by simp [parsed, same], ?_, ?_⟩
        · simpa [whole] using all
        · simpa [Nat.add_assoc] using sum
      · rintro ⟨_ | ⟨a, tail⟩, h, all, sum⟩
        · simp at h
        · simp only [List.map_cons, parsed, List.cons.injEq, Except.ok.injEq] at h
          obtain ⟨rfl, same⟩ := h
          exact ⟨tail, same, fun value mem => all value (List.mem_cons_of_mem _ mem),
            by simpa [Nat.add_assoc] using sum⟩

/-- There is one exact whole-satoshi amount per input reply, and no rounding enters the sum. -/
theorem sumInputReplies_spec (replies : List InputReply) (total : Nat) :
    sumInputReplies replies = .ok total ↔
      ∃ amounts : List Amount, replies.map inputReplyAmount = amounts.map Except.ok ∧
        (∀ amount ∈ amounts, amount.msat % 1000 = 0) ∧
        total = (amounts.map (fun amount => amount.msat / 1000)).sum := by
  simpa [sumInputReplies] using foldInputReplies replies 0 total

private theorem collapseOutputs_push (parsed : Array (String × Amount)) (entry : String × Amount) :
    collapseOutputs (parsed.push entry) =
      ((collapseOutputs parsed).filter (fun output => output.1 != entry.1)).push entry := by
  simp [collapseOutputs, Array.forIn_pure_yield_eq_foldl]

private theorem outputsInduction {motive : Array (String × Amount) → Prop}
    (empty : motive #[]) (push : ∀ parsed entry, motive parsed → motive (parsed.push entry))
    (parsed : Array (String × Amount)) : motive parsed := by
  suffices reversed : ∀ l : List (String × Amount), motive l.reverse.toArray by
    simpa using reversed parsed.toList.reverse
  intro l
  induction l with
  | nil => exact empty
  | cons entry rest ih =>
    rw [List.reverse_cons, ← List.toArray_appendList]
    exact push rest.reverse.toArray entry ih

/-- The destination object for PSBT creation has at most one output per recipient. -/
theorem collapseOutputs_nodup (parsed : Array (String × Amount)) :
    ((collapseOutputs parsed).toList.map Prod.fst).Nodup := by
  induction parsed using outputsInduction with
  | empty => exact List.nodup_nil
  | push parsed entry ih =>
    rw [collapseOutputs_push, Array.toList_push, Array.toList_filter, List.map_append,
      List.nodup_append]
    refine ⟨?_, by simp, ?_⟩
    · exact (List.filter_sublist.map Prod.fst).nodup ih
    · rintro _ member _ last
      simp only [List.map_cons, List.map_nil, List.mem_singleton] at last
      subst last
      obtain ⟨output, kept, rfl⟩ := List.mem_map.mp member
      have different := (List.mem_filter.mp kept).2
      simpa using different

/-- Looking up a recipient in the destination object gives its last entry in the request,
or `none` if the recipient was absent. -/
theorem collapseOutputs_last (parsed : Array (String × Amount)) (address : String) :
    (collapseOutputs parsed).toList.find? (fun output => output.1 == address) =
      parsed.toList.findRev? (fun output => output.1 == address) := by
  induction parsed using outputsInduction with
  | empty => rfl
  | push parsed entry ih =>
    simp only [collapseOutputs_push, Array.toList_push, Array.toList_filter,
      List.findRev?_eq_find?_reverse, List.reverse_append, List.reverse_singleton,
      List.singleton_append, List.find?_append, List.find?_cons] at ih ⊢
    by_cases same : entry.1 = address
    · have removed :
          ((collapseOutputs parsed).toList.filter (fun output => output.1 != entry.1)).find?
            (fun output => output.1 == address) = none := by
        simp only [List.find?_eq_none, List.mem_filter, bne_iff_ne, beq_iff_eq, same]
        exact fun _ member => member.2
      rw [removed, beq_iff_eq.mpr same]
      rfl
    · have keepsMatches : (fun output : String × Amount =>
          decide ((output.1 != entry.1) = true ∧ (output.1 == address) = true)) =
          (fun output => output.1 == address) := by
        funext output
        by_cases matchAddress : output.1 = address
        · simp [matchAddress, Ne.symm same]
        · simp [matchAddress]
      simpa only [List.find?_filter, keepsMatches, beq_eq_false_iff_ne.mpr same,
        List.find?_nil, Option.or_none] using ih

/-- Distinct destinations keep all their amounts and their original order. -/
theorem collapseOutputs_distinct_eq (parsed : Array (String × Amount))
    (unique : (parsed.toList.map Prod.fst).Nodup) : collapseOutputs parsed = parsed := by
  induction parsed using outputsInduction with
  | empty => rfl
  | push parsed entry ih =>
    simp only [Array.toList_push, List.map_append, List.map_cons, List.map_nil,
      List.nodup_append] at unique
    rw [collapseOutputs_push, ih unique.1]
    congr 1
    apply Array.toList_inj.mp
    rw [Array.toList_filter, List.filter_eq_self]
    intro output member
    simpa using unique.2.2 output.1 (List.mem_map_of_mem member) entry.1 (by simp)

example : collapseOutputs #[("b", ⟨2000⟩), ("a", ⟨1000⟩)] =
    #[("b", ⟨2000⟩), ("a", ⟨1000⟩)] :=
  collapseOutputs_distinct_eq _ (by decide)

example : collapseOutputs #[("a", ⟨1000⟩), ("b", ⟨2000⟩), ("a", ⟨3000⟩)] =
    #[("b", ⟨2000⟩), ("a", ⟨3000⟩)] := by decide +kernel

theorem funded_refused (net : Option Address.Network) (allow : Bool) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (change : Option String) (raw : Json)
    (invalid : net = none ∨ ∃ text tx fields,
      raw.getObjValAs? String "psbt" = .ok text ∧ PsbtCli.inspect text = .ok (tx, fields) ∧
      ((raw.getObjValAs? Int "changepos").isOk = false ∨
        (∃ idx : Int, raw.getObjValAs? Int "changepos" = .ok idx ∧ idx ≠ -1 ∧
          (idx < 0 ∨ tx.outputs.size ≤ idx.toNat)) ∨ Psbt.totalIn? tx fields = none ∨
        ∃ total fee, Psbt.totalIn? tx fields = some total ∧ fundedFee raw = .ok fee ∧
          (Psbt.totalOut tx + fee ≠ total ∨
            allow = false ∧ Fee.aboveCeiling fee tx.inputs.size tx.outputs.size = true))) :
    (funded net allow inputs outputs change raw).isOk = false := by
  cases outcome : funded net allow inputs outputs change raw with
  | error _ => rfl
  | ok result =>
    obtain ⟨tx, fields, total, network, _, _, _, _, known, text, seen, _, justified,
      paid, sum, _, below, _, _, rawPos, _, _, _, position⟩ :=
      funded_spec net allow inputs outputs change raw result outcome
    exfalso
    rcases invalid with unknown | ⟨other, otherTx, otherFields, rawText, rawSeen, bad⟩
    · rw [known] at unknown
      cases unknown
    · obtain rfl := Except.ok.inj (text.symm.trans rawText)
      obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Except.ok.inj (seen.symm.trans rawSeen))
      rcases bad with missing | ⟨otherIdx, read, notSentinel, bounds⟩ | unjustified |
        ⟨otherTotal, fee, check, rawFee, wrong | ⟨forbidden, high⟩⟩
      · rw [rawPos] at missing
        cases missing
      · obtain rfl := Except.ok.inj (rawPos.symm.trans read)
        rcases position with ⟨sentinel, _⟩ | ⟨nonnegative, inRange, _⟩
        · exact notSentinel sentinel
        · omega
      · rw [justified] at unjustified
        cases unjustified
      · obtain rfl := Option.some.inj (justified.symm.trans check)
        obtain rfl := Except.ok.inj (paid.symm.trans rawFee)
        exact wrong sum
      · obtain rfl := Except.ok.inj (paid.symm.trans rawFee)
        exact Bool.noConfusion ((below forbidden).symm.trans high)

private def emptyPsbt : String := "cHNidP8BAAoAAAAAAAAAAAAAAA=="
private def emptyReply (idx : Int) : Json :=
  Json.mkObj [("psbt", .str emptyPsbt), ("fee", .num 0), ("changepos", toJson idx)]

example : (exact (some .regtest) #[] #[] emptyPsbt).isOk = true := by decide +kernel
example : (funded (some .regtest) false #[] #[] none (emptyReply (-1))).isOk = true := by
  decide +kernel
example : (funded (some .regtest) false #[] #[] none (emptyReply 0)).isOk = false := by
  decide +kernel
example : checkedTotalIn? emptyTx [{}] = .error feeMismatch := by rfl
example : sumInputReplies [.txout (Json.mkObj [("value", .num ⟨2, 8⟩)])] = .ok 2 := by rfl
example : sumInputReplies [.txout (Json.mkObj [("value", .num ⟨1, 9⟩)])] =
    .error .wholeSatRequired := by rfl

end Cyberkrill.PsbtCommands
