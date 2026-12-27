/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import Bitcoin.FeeProofs
import Bitcoin.Psbt.InspectProofs
import Cyberkrill.MoveUtxos

/-! `onchain-move-utxos` sends everything it selects, less the fee, to one output. These theorems
are about the functions `MoveUtxos.fetch` calls between Core's answers and the new PSBT, and
about the PSBT it accepts from Core. -/
namespace Cyberkrill.MoveUtxos
open Bitcoin Bitcoin.Psbt

/-- The exact sum of the amounts in a list of inputs. -/
def sum (values : List (CoreRpc.Input × Amount)) : Nat := (values.map (·.2.msat)).sum

/-- Ordering neither drops, repeats nor invents an input. -/
theorem order_perm (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    (order values cap).Perm values.toList := by
  cases cap with
  | none => exact .refl _
  | some _ => exact List.mergeSort_perm _ _

/-- Under a threshold the largest inputs come first. -/
theorem order_descending (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    (order values (some m)).Pairwise (fun a b => a.2.msat ≥ b.2.msat) := by
  have h := List.pairwise_mergeSort (le := fun a b : CoreRpc.Input × Amount => a.2.msat ≥ b.2.msat)
    (fun _ _ _ hab hbc => by simp only [decide_eq_true_eq] at *; omega)
    (fun _ _ => by simp only [Bool.or_eq_true, decide_eq_true_eq]; omega) values.toList
  simpa [order] using h

private theorem sum_cons (x : CoreRpc.Input × Amount) (xs : List (CoreRpc.Input × Amount)) :
    sum (x :: xs) = x.2.msat + sum xs := by simp [sum]

private theorem sum_perm {xs ys : List (CoreRpc.Input × Amount)} (h : xs.Perm ys) : sum xs = sum ys :=
  (h.map _).sum_nat

/-- The selection loop from any starting point: it takes `n` inputs, stopping at the first
total that reaches the threshold. -/
private theorem loop (cap : Option Amount) (rest : List (CoreRpc.Input × Amount)) :
    ∀ (inputs : Array CoreRpc.Input) (total : Amount), ∃ n, n ≤ rest.length ∧
      (forIn (m := Id) rest (inputs, total) fun x s =>
        if cap.any (fun cap => cap.msat ≤ s.2.msat) then pure (ForInStep.done (s.1, s.2))
        else pure (ForInStep.yield (s.1.push x.1, ⟨s.2.msat + x.2.msat⟩))).run =
        (inputs ++ ((rest.take n).map (·.1)).toArray, ⟨total.msat + sum (rest.take n)⟩) ∧
      (∀ k < n, ∀ m, cap = some m → total.msat + sum (rest.take k) < m.msat) ∧
      (n < rest.length → ∃ m, cap = some m ∧ m.msat ≤ total.msat + sum (rest.take n)) := by
  induction rest with
  | nil => intro inputs total; exact ⟨0, by simp [sum]⟩
  | cons x rest ih =>
    intro inputs total
    by_cases stop : cap.any (fun cap => cap.msat ≤ total.msat) = true
    · refine ⟨0, by simp, by simp [stop, sum], by simp, fun _ => ?_⟩
      simpa [Option.any_eq_true, sum] using stop
    · obtain ⟨n, hn, result, below, reached⟩ := ih (inputs.push x.1) ⟨total.msat + x.2.msat⟩
      refine ⟨n + 1, by simpa using hn, ?_, ?_, ?_⟩
      · simp only [List.forIn_cons, stop]
        simpa [sum_cons, Nat.add_assoc] using result
      · intro k hk m hm
        cases k with
        | zero => simpa [hm, sum] using stop
        | succ k =>
          have := below k (by omega) m hm
          simp only [List.take_succ_cons, sum_cons] at *
          omega
      · intro h
        obtain ⟨m, hm, hle⟩ := reached (by simpa using h)
        refine ⟨m, hm, ?_⟩
        simp only [List.take_succ_cons, sum_cons] at *
        omega

private theorem select_take (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    ∃ n, n ≤ values.size ∧
      select (order values cap) cap = ((((order values cap).take n).map (·.1)).toArray,
        ⟨sum ((order values cap).take n)⟩) ∧
      (∀ k < n, ∀ m, cap = some m → sum ((order values cap).take k) < m.msat) ∧
      (n < values.size → ∃ m, cap = some m ∧ m.msat ≤ sum ((order values cap).take n)) := by
  have size : (order values cap).length = values.size := by simpa using (order_perm values cap).length_eq
  have h := loop cap (order values cap) #[] ⟨0⟩
  simp only [size, Nat.zero_add, Array.empty_append] at h
  simpa [select] using h

/-- Conservation: the offered inputs split into those selected and those left behind, each entry
used once, and the total is the exact sum of the amounts selected. -/
theorem select_conserves (values : Array (CoreRpc.Input × Amount)) (cap : Option Amount) :
    ∃ chosen rest, chosen.Sublist (order values cap) ∧ (chosen ++ rest).Perm values.toList ∧
      select (order values cap) cap = ((chosen.map (·.1)).toArray, ⟨sum chosen⟩) := by
  obtain ⟨n, _, result, _⟩ := select_take values cap
  exact ⟨_, (order values cap).drop n, List.take_sublist n _, by simpa using order_perm values cap,
    result⟩

/-- Without a threshold every input is spent, in the order given. -/
theorem select_none_all (values : Array (CoreRpc.Input × Amount)) :
    select (order values none) none = (values.map (·.1), ⟨sum values.toList⟩) := by
  obtain ⟨n, hn, result, _, reached⟩ := select_take values none
  have all : n = values.size := by
    by_cases h : n < values.size
    · simpa using reached h
    · omega
  subst all
  simpa [order, List.take_of_length_le, ← Array.toList_map] using result

/-- With a threshold the selection is the shortest prefix, largest first, whose total reaches it,
or every input when none does. The total is never cut down to the threshold. -/
theorem select_some_threshold (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    ∃ n, n ≤ values.size ∧
      select (order values (some m)) (some m) = ((((order values (some m)).take n).map (·.1)).toArray,
        ⟨sum ((order values (some m)).take n)⟩) ∧
      (∀ k < n, sum ((order values (some m)).take k) < m.msat) ∧
      (n < values.size → m.msat ≤ sum ((order values (some m)).take n)) := by
  obtain ⟨n, hn, result, below, reached⟩ := select_take values (some m)
  exact ⟨n, hn, result, fun k hk => below k hk m rfl, fun h => by simpa using reached h⟩

/-- A threshold above everything offered selects everything. -/
theorem select_some_all (values : Array (CoreRpc.Input × Amount)) (m : Amount)
    (h : sum values.toList < m.msat) : select (order values (some m)) (some m) =
      (((order values (some m)).map (·.1)).toArray, ⟨sum values.toList⟩) := by
  obtain ⟨n, hn, result, _, reached⟩ := select_some_threshold values m
  have perm := order_perm values (some m)
  have total := sum_perm perm
  have size : (order values (some m)).length = values.size := by simpa using perm.length_eq
  have split : sum (order values (some m)) = sum ((order values (some m)).take n) +
      sum ((order values (some m)).drop n) := by
    simp only [sum, ← List.sum_append_nat, ← List.map_append, List.take_append_drop]
  have all : n = values.size := by
    by_cases short : n < values.size
    · have := reached short
      omega
    · omega
  rw [result, List.take_of_length_le (by omega), total]

/-- A threshold selects nothing exactly when nothing is offered or it is zero. -/
theorem select_some_empty_iff (values : Array (CoreRpc.Input × Amount)) (m : Amount) :
    (select (order values (some m)) (some m)).1 = #[] ↔ values = #[] ∨ m.msat = 0 := by
  obtain ⟨n, hn, result, below, reached⟩ := select_some_threshold values m
  have size : (order values (some m)).length = values.size := by
    simpa using (order_perm values (some m)).length_eq
  have empty : (select (order values (some m)) (some m)).1 = #[] ↔ n = 0 := by
    rw [result, ← Array.size_eq_zero_iff]
    simp only [List.size_toArray, List.length_map, List.length_take]
    omega
  rw [empty, ← Array.size_eq_zero_iff]
  constructor
  · rintro rfl
    by_cases h : 0 < values.size
    · have := reached h
      simp only [List.take_zero, sum, List.map_nil, List.sum_nil] at this
      omega
    · omega
  · intro h
    by_cases pos : 0 < n
    · have := below 0 pos
      omega
    · omega

/-- The fee is the predicted one or the given one rounded down to a whole satoshi, and is refused
unless exactly one is given. -/
theorem resolveFee_spec (weight : Nat) (feeRate fee : Option Amount) (a : Amount) :
    resolveFee weight feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee weight rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000) := by
  cases feeRate <;> cases fee <;> simp [resolveFee, eq_comm]
  rename_i given
  constructor
  · rintro rfl
    exact ⟨_, rfl, by omega⟩
  · rintro ⟨s, rfl, _⟩
    congr 1
    omega

/-- Nothing is lost: output and fee add up to the selected total, the output is never empty, and
a fee that leaves nothing to send is refused. -/
theorem computeOutput_spec (total fee out : Amount) :
    computeOutput total fee = .ok out ↔ out.msat + fee.msat = total.msat ∧ 0 < out.msat := by
  cases out
  unfold computeOutput
  split
  · simp only [Except.ok.injEq, Amount.mk.injEq]
    omega
  · simp only [reduceCtorEq, false_iff]
    omega

/-! ## The coin an input spends -/

/-- Value and script come from the transaction whose double SHA-256 is the txid the input names, at
the index it names. -/
theorem spentOutput_spec {bytes : ByteArray} {input : CoreRpc.Input} {output : TxOutput}
    (h : spentOutput bytes input = some output) :
    ∃ previous point, parseTransaction bytes = .ok previous ∧
      PsbtCommands.outpoint input = some point ∧
      Sha256.sha256d (serializeTransaction previous.transaction) = point.txid ∧
      previous.transaction.outputs[point.index.toNat]? = some output := by
  simp only [spentOutput, Option.bind_eq_bind, Option.bind_eq_some_iff] at h
  obtain ⟨previous, parsed, point, named, spent⟩ := h
  have found := (spentOutput?_eq_some _ _ _).mp spent
  cases read : parseTransaction bytes with
  | error => rw [read] at parsed; cases parsed
  | ok other =>
    rw [read] at parsed
    cases parsed
    exact ⟨previous, point, rfl, named, found⟩

/-- The value and script of an input are either both the node's word in its `gettxout` answer, or both
those of an output of the transaction in its `getrawtransaction` answer, which `spentOutput_spec`
ties to the txid the input names. -/
theorem readPrevout_spec (input : CoreRpc.Input) (reply : PsbtCommands.InputReply) (amount : Amount)
    (script : ByteArray) :
    (∃ address, readPrevout input reply = .ok (amount, ⟨script, address⟩)) ↔ match reply with
      | .txout unspent => PsbtCommands.inputReplyAmount reply = .ok amount ∧
          hexField (scriptField unspent) = some script
      | .rawTx raw _ => ∃ bytes output, hexField raw = some bytes ∧
          spentOutput bytes input = some output ∧ amount = Amount.ofSats output.amount.toNat ∧
          script = output.scriptPubKey := by
  cases reply with
  | txout unspent =>
    unfold readPrevout
    cases value : PsbtCommands.inputReplyAmount (.txout unspent) <;>
      cases hex : hexField (scriptField unspent) <;>
      simp [value, hex, bind, Except.bind, pure, Except.pure, throw, throwThe, MonadExceptOf.throw]
  | rawTx raw vout =>
    unfold readPrevout
    cases hex : hexField raw with
    | none => simp [hex, throw, throwThe, MonadExceptOf.throw]
    | some bytes =>
      cases found : spentOutput bytes input <;>
        simp [hex, found, pure, Except.pure, throw, throwThe, MonadExceptOf.throw, eq_comm]

/-! ## The PSBT handed on -/

private theorem exact_ok {net : Option Address.Network} {inputs : Array CoreRpc.Input}
    {outputs : Array (String × Amount)} {psbt : String} {tx : Transaction} {fields : List InputFields}
    (h : PsbtCommands.exact net inputs outputs psbt = .ok (tx, fields)) :
    PsbtCli.inspect psbt = .ok (tx, fields) ∧ ∃ network request, net = some network ∧
      PsbtCommands.request network inputs outputs = some request ∧
      matchesRequest .exact request tx = true := by
  unfold PsbtCommands.exact PsbtCommands.inspected PsbtCommands.matched at h
  cases seen : PsbtCli.inspect psbt with
  | error e =>
    by_cases b : (Base64.decode psbt).isSome <;> simp [seen, b, bind, Except.bind] at h
  | ok pair =>
    obtain ⟨tx', fields'⟩ := pair
    by_cases b : (Base64.decode psbt).isSome
    · simp only [seen, b, bind, Except.bind, pure, Except.pure] at h
      by_cases same : Option.any (fun x => matchesRequest Mode.exact x tx')
          (net.bind fun x => PsbtCommands.request x inputs outputs) = true
      · simp [same] at h
        obtain ⟨rfl, rfl⟩ := h
        obtain ⟨request, ⟨network, known, asked⟩, fits⟩ :
            ∃ request, (∃ network, net = some network ∧
              PsbtCommands.request network inputs outputs = some request) ∧
              matchesRequest Mode.exact request tx' = true := by
          simpa [Option.any_eq_true, Option.bind_eq_some_iff] using same
        exact ⟨rfl, network, request, known, asked, fits⟩
      · simp [same] at h
    · simp [seen, b, bind, Except.bind] at h

private theorem accept_ok {net : Option Address.Network} {destination : String} {allow : Bool} {p : Plan}
    {psbt : String} {result : PsbtCommands.Result} (h : accept net destination allow p psbt = .ok result) :
    result = { psbt, feeSats := p.fee.msat / 1000, changePosition := .null } ∧
      ∃ tx fields, PsbtCommands.exact net p.selected #[(destination, p.output)] psbt = .ok (tx, fields) := by
  unfold accept at h
  cases seen : PsbtCommands.exact net p.selected #[(destination, p.output)] psbt with
  | error e => simp [seen, bind, Except.bind] at h
  | ok pair =>
    obtain ⟨tx, fields⟩ := pair
    simp only [seen, bind, Except.bind, pure, Except.pure] at h
    refine ⟨?_, tx, fields, rfl⟩
    cases checked : PsbtCommands.checkedTotalIn? tx fields with
    | error e => simp [checked] at h
    | ok opt =>
      cases opt with
      | none =>
        cases within : withinCeiling allow p.weight (p.fee.msat / 1000) <;> simp_all
      | some total =>
        by_cases same : total * 1000 = p.total.msat
        · cases within : withinCeiling allow p.weight (p.fee.msat / 1000) <;> simp_all
        · simp [checked, same, throw, throwThe, MonadExceptOf.throw] at h

private theorem choose_ok {values : Array (CoreRpc.Input × Amount)} {maximum : Option Amount}
    {selection : Array CoreRpc.Input × Amount} (h : choose values maximum = .ok selection) :
    PsbtCommands.distinct (values.map (·.1)) = true ∧
      (∀ entry ∈ values.toList, entry.2.msat % 1000 = 0) ∧
      select (order values maximum) maximum = selection := by
  unfold choose at h
  by_cases d : PsbtCommands.distinct (values.map (·.1)) = true
  · by_cases whole : values.toList.all (fun entry => entry.2.msat % 1000 == 0) = true
    · have allWhole : ∀ entry ∈ values.toList, entry.2.msat % 1000 = 0 := by
        intro entry mem
        simpa using List.all_eq_true.mp whole entry mem
      refine ⟨d, allWhole, ?_⟩
      by_cases empty : (select (order values maximum) maximum).fst.isEmpty = true
      · simp [d, whole, empty, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at h
      · simpa [d, whole, empty, bind, Except.bind, pure, Except.pure] using h
    · simp [d, whole, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at h
  · simp [d, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at h

private theorem plan_ok {selection : Array CoreRpc.Input × Amount} {weight : Nat}
    {feeRate fee : Option Amount} {p : Plan} (h : plan selection weight feeRate fee = .ok p) :
    selection = (p.selected, p.total) ∧
      resolveFee weight feeRate fee = .ok p.fee ∧ computeOutput p.total p.fee = .ok p.output := by
  rcases selection with ⟨selected, total⟩
  cases settled : resolveFee weight feeRate fee with
  | error _ => simp [plan, settled, bind, Except.bind] at h
  | ok paid =>
    cases sent : computeOutput total paid with
    | error _ => simp [plan, settled, sent, bind, Except.bind] at h
    | ok out =>
      simp [plan, settled, sent, bind, Except.bind, pure, Except.pure] at h
      subst p
      exact ⟨rfl, rfl, sent⟩

private theorem map_of_filterMap {α β : Type} (f : α → Option β) :
    ∀ l : List α, (l.filterMap f).length = l.length → l.map f = (l.filterMap f).map some
  | [], _ => rfl
  | a :: l, h => by
    cases fa : f a with
    | none =>
      have := List.length_filterMap_le f l
      simp [fa] at h
      omega
    | some b =>
      simp only [List.filterMap_cons, fa, List.length_cons, Nat.add_right_cancel_iff] at h
      simp [fa, map_of_filterMap f l h]

/-- Conservation through the PSBT. When `plan` settles what to spend and `accept` hands on the
node's PSBT, it has locktime zero and final input sequences. Every chosen input is in whole
satoshis, the transaction spends exactly those chosen inputs in order and each with a distinct
outpoint, and its one output and the fee reported add up to exactly the values that `plan` was given
for those chosen inputs. -/
theorem accept_conserves {values : Array (CoreRpc.Input × Amount)} {maximum feeRate fee : Option Amount}
    {selection : Array CoreRpc.Input × Amount} {weight : Nat} {p : Plan}
    {net : Option Address.Network} {destination : String} {allow : Bool} {psbt : String}
    {result : PsbtCommands.Result}
    (chosenInputs : choose values maximum = .ok selection)
    (planned : plan selection weight feeRate fee = .ok p)
    (accepted : accept net destination allow p psbt = .ok result) :
    ∃ tx fields chosen rest,
      PsbtCli.inspect psbt = .ok (tx, fields) ∧ result.psbt = psbt ∧
      tx.locktime = 0 ∧ (∀ input ∈ tx.inputs.toList, input.sequence = 0xffffffff) ∧
      chosen.Sublist (order values maximum) ∧ (chosen ++ rest).Perm values.toList ∧
      (∀ entry ∈ chosen, entry.2.msat % 1000 = 0) ∧
      chosen.map (fun entry => PsbtCommands.outpoint entry.1) = (outpoints tx).map some ∧
      (outpoints tx).Nodup ∧ tx.outputs.size = 1 ∧
      (totalOut tx + result.feeSats) * 1000 = sum chosen := by
  obtain ⟨apart, allWhole, tookSelection⟩ := choose_ok chosenInputs
  obtain ⟨plannedSelection, settled, sent⟩ := plan_ok planned
  obtain ⟨rfl, tx, fields, node⟩ := accept_ok accepted
  obtain ⟨seen, network, request, -, asked, fits⟩ := exact_ok node
  obtain ⟨chosen, rest, sub, perm, took⟩ := select_conserves values maximum
  obtain ⟨locktime, sequences, spent, paid⟩ := (matchesRequest_spec .exact request tx).mp fits
  rw [tookSelection, plannedSelection, Prod.mk.injEq] at took
  obtain ⟨selected, total⟩ := took
  refine ⟨tx, fields, chosen, rest, seen, rfl, locktime, sequences, sub, perm,
    fun entry mem => allWhole entry ((order_perm values maximum).subset (sub.subset mem)), ?_⟩
  simp only [PsbtCommands.request, Option.ite_none_right_eq_some, Option.some.injEq] at asked
  obtain ⟨⟨every, one⟩, rfl⟩ := asked
  simp only [selected, List.size_toArray, List.length_map] at every spent
  cases script : Address.decodeScript network destination with
  | error _ => simp [script] at one
  | ok script' =>
    by_cases whole : p.output.msat % 1000 = 0
    · simp only [script, whole, List.filterMap_cons, ite_true, List.filterMap_nil] at paid
      have single := List.perm_singleton.mp paid
      refine ⟨?_, ?_, ?_, ?_⟩
      · rw [spent]
        simpa [List.map_map, Function.comp_def] using
          map_of_filterMap PsbtCommands.outpoint (chosen.map (·.1)) (by simpa using every)
      · rw [spent]
        have all : ((values.toList.map (·.1)).filterMap PsbtCommands.outpoint).Nodup := by
          simpa [PsbtCommands.distinct] using apart
        have ordered := ((order_perm values maximum).map (·.1)).filterMap PsbtCommands.outpoint
        exact List.Nodup.sublist ((sub.map (·.1)).filterMap PsbtCommands.outpoint)
          (ordered.nodup_iff.mpr all)
      · simpa [payments] using congrArg List.length single
      · have amounts : totalOut tx = p.output.msat / 1000 := by
          simpa [payments, totalOut, List.map_map, Function.comp_def] using
            congrArg (fun l => (l.map (·.2)).sum) single
        have feeWhole : p.fee.msat % 1000 = 0 := by
          rcases (resolveFee_spec _ _ _ _).mp settled with ⟨rate, -, -, h⟩ | ⟨given, s, -, -, h, -⟩
          · rw [h]
            exact Fee.estimateFee_whole_sat _ _
          · rw [h]
            simp [Amount.ofSats]
        have conserved := ((computeOutput_spec _ _ _).mp sent).1
        rw [total] at conserved
        simp only at conserved ⊢
        rw [amounts]
        omega
    · simp [script, whole] at one

/-! ## Witnesses, checked by the kernel

Ties keep the order given, a threshold may be overshot, and one out of reach takes everything.
The sort does not reduce by `decide`, so the selections are rewritten instead. -/

open scoped DecideExcept

private def offered : Array (CoreRpc.Input × Amount) := #[
  ({ txid := "a", vout := 0 }, ⟨2000⟩), ({ txid := "b", vout := 1 }, ⟨1000⟩),
  ({ txid := "c", vout := 2 }, ⟨2000⟩)]

private def selected (cap : Option Amount) : Array Nat × Nat :=
  let (inputs, total) := select (order offered cap) cap
  (inputs.map (·.vout), total.msat)

private theorem offered_order (m : Amount) : order offered (some m) =
    [({ txid := "a", vout := 0 }, ⟨2000⟩), ({ txid := "c", vout := 2 }, ⟨2000⟩),
      ({ txid := "b", vout := 1 }, ⟨1000⟩)] := by
  simp [order, offered, List.mergeSort, List.MergeSort.Internal.splitInTwo]

example : selected none = (#[0, 1, 2], 5000) := by simp [selected, select, order, offered]
example : selected (some ⟨0⟩) = (#[], 0) := by simp [selected, select, offered_order]
example : selected (some ⟨2000⟩) = (#[0], 2000) := by simp [selected, select, offered_order]
example : selected (some ⟨3000⟩) = (#[0, 2], 4000) := by simp [selected, select, offered_order]
example : selected (some ⟨6000⟩) = (#[0, 2, 1], 5000) := by simp [selected, select, offered_order]
example : sum offered.toList < 6000 ∧ ¬ sum offered.toList < 5000 := by decide

-- A refused script lookup leaves the size unknown; a lost connection or a time limit is reported.
example : ([.rpc (some (-18)) none, .http 500, .http 404].all CoreRpc.Error.refusedByCore &&
    [.timeout, .transport, .malformed, .http 401, .http 503].all (!CoreRpc.Error.refusedByCore ·)) = true := by decide

private def unspent (value : Lean.JsonNumber) (script : List (String × Lean.Json)) :
    Option (Nat × List UInt8) :=
  (readPrevout { txid := "", vout := 0 } (.txout (.mkObj [("value", .num value),
    ("scriptPubKey", .mkObj script)]))).toOption.map fun (amount, prevout) =>
      (amount.msat, prevout.script.data.toList)

-- 2 satoshis are read exactly; half a satoshi and an answer without the script are refused.
example : unspent ⟨2, 8⟩ [("hex", .str "51")] = some (2000, [0x51]) ∧
    unspent ⟨5, 9⟩ [("hex", .str "51")] = none ∧ unspent ⟨2, 8⟩ [] = none := by decide +kernel

example : resolveFee 438 (some ⟨1150⟩) none = .ok ⟨127000⟩ := by decide
example : resolveFee 438 none (some ⟨1999⟩) = .ok ⟨1000⟩ := by decide
example : resolveFee 438 none none = .error (.onchain "missingFee: Specify either --fee-rate or --fee") ∧
    resolveFee 438 (some ⟨1000⟩) (some ⟨1000⟩) =
      .error (.onchain "feeConflict: Specify only one fee method") := by decide

example : computeOutput ⟨5000⟩ ⟨4000⟩ = .ok ⟨1000⟩ := by decide
example : computeOutput ⟨5000⟩ ⟨5000⟩ =
    .error (.onchain "insufficientFunds: Selected total must exceed the fee") ∧
    (computeOutput ⟨5000⟩ ⟨6000⟩).isOk = false := by decide

/-! Two coins worth 5000 and 3000 sat moved for a fee of 1000 sat. The PSBTs are written out
here: one pays the 7000 sat planned to the destination, the other one satoshi more. -/

private def coins : Array (CoreRpc.Input × Amount) := #[
  ({ txid := "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", vout := 0 }, ⟨5000000⟩),
  ({ txid := "a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2", vout := 1 }, ⟨3000000⟩)]

private def handed (values : Array (CoreRpc.Input × Amount)) (psbt : String) : Except Error (Nat × Nat) := do
  let selection ← choose values none
  let planned ← plan selection 710 none (some ⟨1000000⟩)
  let result ← accept (some .regtest) "bcrt1qq5zs2pg9q5zs2pg9q5zs2pg9q5zs2pg9ajutfp" false planned psbt
  return (planned.total.msat, result.feeSats)

private def honest : String :=
  "cHNidP8BAHsCAAAAAqGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhAAAAAAD/////oqKioqKioqKioqKioqKioqKioqKioqKioqKioqKioqIBAAAAAP////8BWBsAAAAAAAAWABQFBQUFBQUFBQUFBQUFBQUFBQUFBQAAAAAAAAAA"

private def altered : String :=
  "cHNidP8BAHsCAAAAAqGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhoaGhAAAAAAD/////oqKioqKioqKioqKioqKioqKioqKioqKioqKioqKioqIBAAAAAP////8BWRsAAAAAAAAWABQFBQUFBQUFBQUFBQUFBQUFBQUFBQAAAAAAAAAA"

example : handed coins honest = .ok (8000000, 1000) := by decide +kernel
example : handed coins altered = .error PsbtCommands.mismatch := by decide +kernel
example : handed (coins ++ coins) honest = .error PsbtCommands.duplicateInput := by decide +kernel

private def fractionalCoins : Array (CoreRpc.Input × Amount) := #[
  ({ txid := "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", vout := 0 }, ⟨500500⟩),
  ({ txid := "a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2", vout := 1 }, ⟨500500⟩)]

example : ((choose fractionalCoins none).map fun _ => ()) = .error .wholeSatRequired := by decide +kernel

end Cyberkrill.MoveUtxos
