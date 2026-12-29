/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.PriceFeed
import Cyberkrill.FiatProofs

namespace Cyberkrill.PriceFeed

private theorem le_refl (a : Exact) : a.le a = true := by simp [Exact.le]

private theorem le_trans {a b c : Exact} (den : 0 < b.denominator)
    (ab : a.le b = true) (bc : b.le c = true) : a.le c = true := by
  simp only [Exact.le, decide_eq_true_eq] at *
  apply Nat.le_of_mul_le_mul_right _ den
  calc
    a.numerator * c.denominator * b.denominator =
        a.numerator * b.denominator * c.denominator := by ac_rfl
    _ ≤ b.numerator * a.denominator * c.denominator := Nat.mul_le_mul_right _ ab
    _ = b.numerator * c.denominator * a.denominator := by ac_rfl
    _ ≤ c.numerator * b.denominator * a.denominator := Nat.mul_le_mul_right _ bc
    _ = c.numerator * a.denominator * b.denominator := by ac_rfl

private theorem le_total (a b : Exact) : (a.le b || b.le a) = true := by
  simp only [Exact.le, Bool.or_eq_true, decide_eq_true_eq]
  exact Nat.le_total _ _

private theorem quote_le {a b : Quote} (h : quoteLE a b = true) : a.price.le b.price = true := by
  simp only [quoteLE, Exact.lt, Exact.equal, Bool.or_eq_true, Bool.and_eq_true,
    decide_eq_true_eq, beq_iff_eq, Exact.le] at *
  exact h.elim Nat.le_of_lt (fun h => Nat.le_of_eq h.1)

private theorem quote_trans {a b c : Quote}
    (ha : 0 < a.price.denominator) (hb : 0 < b.price.denominator) (hc : 0 < c.price.denominator)
    (ab : quoteLE a b = true) (bc : quoteLE b c = true) : quoteLE a c = true := by
  have ac := le_trans hb (quote_le ab) (quote_le bc)
  have cross := (decide_eq_true_eq.mp ac)
  change a.price.numerator * c.price.denominator ≤ c.price.numerator * a.price.denominator at cross
  rcases Nat.lt_or_eq_of_le cross with less | eq
  · simp [quoteLE, Exact.lt, less]
  · have ca : c.price.le a.price = true := by simp [Exact.le, eq]
    have ba := le_trans hc (quote_le bc) ca
    have cb := le_trans ha ca (quote_le ab)
    simp only [quoteLE, Exact.lt, Exact.equal, Bool.or_eq_true, Bool.and_eq_true,
      decide_eq_true_eq, beq_iff_eq, Exact.le] at *
    refine .inr ⟨eq, Std.le_trans (b := b.source) ?_ ?_⟩
    · exact ab.elim (fun lt => (Nat.not_lt_of_ge ba lt).elim) (·.2)
    · exact bc.elim (fun lt => (Nat.not_lt_of_ge cb lt).elim) (·.2)

private theorem quote_total (a b : Quote) : (quoteLE a b || quoteLE b a) = true := by
  simp only [quoteLE, Exact.lt, Exact.equal, Bool.or_eq_true, Bool.and_eq_true,
    decide_eq_true_eq, beq_iff_eq]
  rcases Nat.lt_trichotomy (a.price.numerator * b.price.denominator)
    (b.price.numerator * a.price.denominator) with less | eq | greater
  · exact .inl (.inl less)
  · exact (Std.le_total (a := a.source) (b := b.source)).elim
      (fun h => .inl (.inr ⟨eq, h⟩)) (fun h => .inr (.inr ⟨eq.symm, h⟩))
  · exact .inr (.inl greater)

private theorem sortedOn {α : Type} (xs : List α) (le : α → α → Bool) (P : α → Prop)
    (valid : ∀ x ∈ xs, P x)
    (trans : ∀ a b c, P a → P b → P c → le a b → le b c → le a c)
    (total : ∀ a b, le a b || le b a) : (xs.mergeSort le).Pairwise (fun a b => le a b = true) := by
  let attached := xs.attach.map (fun a => (⟨a.val, valid a.val a.property⟩ : Subtype P))
  let cmp : Subtype P → Subtype P → Bool := fun a b => le a.val b.val
  have sorted := List.pairwise_mergeSort (le := cmp)
    (fun a b c => trans _ _ _ a.property b.property c.property)
    (fun a b => total a.val b.val) attached
  have erased : (attached.map Subtype.val) = xs := by simp [attached, List.map_map]
  have ordered : ((attached.mergeSort cmp).map Subtype.val).Pairwise
      (fun a b => le a b = true) := List.pairwise_map.mpr sorted
  rw [List.map_mergeSort (s := le) (by intros; rfl), erased] at ordered
  exact ordered

private theorem mean_bounds {a b : Exact} (ha : 0 < a.numerator ∧ 0 < a.denominator)
    (hb : 0 < b.numerator ∧ 0 < b.denominator) (ab : a.le b = true) :
    0 < (mean a b).numerator ∧ 0 < (mean a b).denominator ∧
      a.le (mean a b) = true ∧ (mean a b).le b = true := by
  let x := a.numerator * b.denominator
  let y := b.numerator * a.denominator
  let d := 2 * (a.denominator * b.denominator)
  let m := mean a b
  have hd : 0 < d := Nat.mul_pos (by decide) (Nat.mul_pos ha.2 hb.2)
  have den : 0 < m.denominator := Exact.ofRatio_pos_den _ hd
  have ratio : m.numerator * d = (x + y) * m.denominator := Exact.ofRatio_eq _ _
  have xPos : 0 < x := Nat.mul_pos ha.1 hb.2
  have xy : x ≤ y := decide_eq_true_eq.mp ab
  have num : 0 < m.numerator := Nat.pos_of_mul_pos_right
    (ratio ▸ Nat.mul_pos (show 0 < x + y by omega) den)
  refine ⟨num, den, ?_, ?_⟩
  · apply decide_eq_true_eq.mpr
    apply Nat.le_of_mul_le_mul_right _ (Nat.mul_pos (by decide : 0 < 2) hb.2)
    change a.numerator * m.denominator * (2 * b.denominator) ≤
      m.numerator * a.denominator * (2 * b.denominator)
    calc
      _ = (2 * x) * m.denominator := by dsimp [x]; ac_rfl
      _ ≤ (x + y) * m.denominator := Nat.mul_le_mul_right _ (by omega)
      _ = m.numerator * d := ratio.symm
      _ = _ := by dsimp [d]; ac_rfl
  · apply decide_eq_true_eq.mpr
    apply Nat.le_of_mul_le_mul_right _ (Nat.mul_pos (by decide : 0 < 2) ha.2)
    change m.numerator * b.denominator * (2 * a.denominator) ≤
      b.numerator * m.denominator * (2 * a.denominator)
    calc
      _ = m.numerator * d := by dsimp [d]; ac_rfl
      _ = (x + y) * m.denominator := ratio
      _ ≤ (2 * y) * m.denominator := Nat.mul_le_mul_right _ (by omega)
      _ = _ := by dsimp [y]; ac_rfl

private theorem sorted_le {xs : List Exact} (sorted : xs.Pairwise (fun a b => a.le b = true))
    {i j : Nat} (hi : i < xs.length) (hj : j < xs.length) (ij : i ≤ j) :
    xs[i].le xs[j] = true := by
  rcases Nat.lt_or_eq_of_le ij with lt | rfl
  · exact List.pairwise_iff_getElem.mp sorted _ _ hi hj lt
  · exact le_refl _

/-- The middle ranks and the exact median of a nonempty sorted list. -/
private theorem middle_spec (xs : List Exact) (nonempty : 0 < xs.length)
    (positive : ∀ x ∈ xs, 0 < x.numerator ∧ 0 < x.denominator)
    (sorted : xs.Pairwise (fun a b => a.le b = true)) :
    ∃ lo hi : Nat, ∃ a b m : Exact,
      2 * lo < xs.length ∧ xs.length ≤ 2 * lo + 2 ∧ hi = xs.length / 2 ∧
      xs[lo]? = some a ∧ xs[hi]? = some b ∧ medianSorted xs = some m ∧
      m = (if xs.length % 2 = 0 then mean a b else b) ∧
      0 < m.numerator ∧ 0 < m.denominator ∧ a.le m = true ∧ m.le b = true := by
  let lo := (xs.length - 1) / 2
  let hi := xs.length / 2
  have hlo : lo < xs.length := by dsimp [lo]; omega
  have hhi : hi < xs.length := by dsimp [hi]; omega
  have order : lo ≤ hi := by dsimp [lo, hi]; omega
  let a := xs[lo]
  let b := xs[hi]
  have pa := positive a (List.getElem_mem hlo)
  have pb := positive b (List.getElem_mem hhi)
  have aAt : xs[lo]? = some a := List.getElem?_eq_getElem hlo
  have bAt : xs[hi]? = some b := List.getElem?_eq_getElem hhi
  refine ⟨lo, hi, a, b, _, ?_, ?_, rfl, aAt, bAt, ?_, rfl, ?_⟩
  · dsimp [lo]; omega
  · dsimp [lo]; omega
  · unfold medianSorted
    rw [show xs.length / 2 = hi from rfl, bAt]
    rw [show (xs.length - 1) / 2 = lo from rfl, aAt]
    by_cases even : xs.length % 2 = 0 <;> simp [even, bind, Option.bind, pure]
  · by_cases even : xs.length % 2 = 0
    · simpa [even] using mean_bounds pa pb (sorted_le sorted hlo hhi order)
    · have identical : lo = hi := by dsimp [lo, hi]; omega
      have same : a = b := by simp [a, b, identical]
      simp only [even, ite_false, same]
      exact ⟨pb.1, pb.2, le_refl _, le_refl _⟩

theorem median_empty : median #[] = none := by simp [median, medianSorted, bind, Option.bind]

/-- The command uses the exact middle price (or the mean of two middle prices), so
sorting or averaging cannot select an extreme or round the price. -/
theorem median_spec (values : Array Exact) (nonempty : 0 < values.size)
    (positive : ∀ x ∈ values.toList, 0 < x.numerator ∧ 0 < x.denominator) :
    ∃ sorted : List Exact, ∃ lo hi : Nat, ∃ a b m : Exact,
      sorted.Perm values.toList ∧ sorted.Pairwise (fun x y => x.le y = true) ∧
      2 * lo < sorted.length ∧ sorted.length ≤ 2 * lo + 2 ∧ hi = sorted.length / 2 ∧
      sorted[lo]? = some a ∧ sorted[hi]? = some b ∧ median values = some m ∧
      m = (if sorted.length % 2 = 0 then mean a b else b) ∧
      0 < m.numerator ∧ 0 < m.denominator ∧ a.le m = true ∧ m.le b = true := by
  let sorted := values.toList.mergeSort Exact.le
  have perm : sorted.Perm values.toList := List.mergeSort_perm _ _
  have pairwise : sorted.Pairwise (fun x y => x.le y = true) :=
    sortedOn _ Exact.le (fun x => 0 < x.denominator) (fun x mem => (positive x mem).2)
      (fun _ _ _ _ hb _ => le_trans hb) le_total
  have size : 0 < sorted.length := by simpa [perm.length_eq] using nonempty
  obtain ⟨lo, hi, a, b, m, l, l', h, aAt, bAt, med, eq, pn, pd, low, high⟩ :=
    middle_spec sorted size (fun x mem => positive x (perm.mem_iff.mp mem)) pairwise
  exact ⟨sorted, lo, hi, a, b, m, perm, pairwise, l, l', h, aAt, bAt, med, eq, pn, pd, low, high⟩

private theorem quotes_positive (quotes : Array Quote) :
    quotes.toList.all (fun q => q.price.numerator != 0 && q.price.denominator != 0) = true ↔
      ∀ q ∈ quotes.toList, 0 < q.price.numerator ∧ 0 < q.price.denominator := by
  rw [List.all_eq_true]
  simp only [Bool.and_eq_true, bne_iff_ne, Nat.pos_iff_ne_zero]

/-- An accepted aggregate returns the exact median and stays between the second-lowest
and second-highest prices, even with a single extreme quote. -/
theorem aggregate_spec (currency : String) (quotes : Array Quote) (p : Price)
    (ok : aggregate currency quotes = .ok p) :
    3 ≤ quotes.size ∧ (∀ q ∈ quotes.toList, 0 < q.price.numerator ∧ 0 < q.price.denominator) ∧
      p.currency = currency ∧ p.sources.toList.Perm quotes.toList ∧
      p.sources.toList.Pairwise (fun a b => quoteLE a b = true) ∧
      0 < p.price.numerator ∧ 0 < p.price.denominator ∧
      median (p.sources.map (·.price)) = some p.price ∧
      (∃ j low high, j + 2 = p.sources.size ∧ p.sources[1]? = some low ∧
        p.sources[j]? = some high ∧ low.price.le p.price = true ∧ p.price.le high.price = true) := by
  have quorum : 3 ≤ quotes.size := by
    by_cases h : 3 ≤ quotes.size
    · exact h
    · simp [aggregate, show quotes.size < 3 by omega, bind, Except.bind,
        throw, throwThe, MonadExceptOf.throw] at ok
  let sources := quotes.toList.mergeSort quoteLE
  let values := sources.map (·.price)
  have perm : sources.Perm quotes.toList := List.mergeSort_perm _ _
  have count : sources.length = quotes.size := by simpa using perm.length_eq
  have nonempty : 0 < values.length := by simp [values, count]; omega
  unfold aggregate at ok
  simp only [show ¬ quotes.size < 3 by omega, ite_false, bind, Except.bind] at ok
  split at ok
  · rename_i valid
    have positive := (quotes_positive quotes).mp valid
    have pairwise : sources.Pairwise (fun a b => quoteLE a b = true) :=
      sortedOn _ quoteLE (fun q => 0 < q.price.denominator) (fun q mem => (positive q mem).2)
        (fun _ _ _ => quote_trans) quote_total
    have sorted : values.Pairwise (fun a b => a.le b = true) :=
      List.pairwise_map.mpr (pairwise.imp quote_le)
    have pos : ∀ x ∈ values, 0 < x.numerator ∧ 0 < x.denominator := by
      intro x mem
      obtain ⟨quote, had, rfl⟩ := List.mem_map.mp mem
      exact positive quote (perm.mem_iff.mp had)
    obtain ⟨lo, hi, a, b, m, loRank, loRank', hiRank, aAt, bAt, middle, _, pn, pd, low, high⟩ :=
      middle_spec values nonempty pos sorted
    have med : median values.toArray = some m := by
      unfold median
      rw [List.toList_toArray, List.mergeSort_of_pairwise sorted]
      exact middle
    have middle' : median ((quotes.toList.mergeSort quoteLE).map (·.price)).toArray = some m := med
    simp [middle', pure, Except.pure] at ok
    subst p
    refine ⟨quorum, positive, rfl, by simpa using perm, by simpa using pairwise, pn, pd, ?_, ?_⟩
    · simpa using med
    let j := sources.length - 2
    have jAt : j < sources.length := by dsimp [j]; omega
    have first : 1 < sources.length := by omega
    have loAt : lo < values.length := by omega
    have hiAt : hi < values.length := by omega
    have vlo : 1 < values.length := by simpa [values] using first
    have vhi : j < values.length := by simpa [values] using jAt
    have aEq : values[lo] = a := by simpa [List.getElem?_eq_getElem loAt] using aAt
    have bEq : values[hi] = b := by simpa [List.getElem?_eq_getElem hiAt] using bAt
    have len : values.length = quotes.size := by simp [values, count]
    have before : 1 ≤ lo := by omega
    have after : hi ≤ j := by dsimp [j]; omega
    refine ⟨j, sources[1], sources[j], ?_, ?_, ?_, ?_, ?_⟩
    · simp [j]; omega
    · change sources.toArray[1]? = some sources[1]
      rw [List.getElem?_toArray]
      exact List.getElem?_eq_getElem first
    · change sources.toArray[j]? = some sources[j]
      rw [List.getElem?_toArray]
      exact List.getElem?_eq_getElem jAt
    · have step := sorted_le sorted vlo loAt before
      rw [aEq] at step
      exact le_trans (pos a (aEq ▸ List.getElem_mem loAt)).2 (by simpa [values] using step) low
    · have step := sorted_le sorted hiAt vhi after
      rw [bEq] at step
      exact le_trans (pos b (bEq ▸ List.getElem_mem hiAt)).2 high (by simpa [values] using step)
  · simp [throw, throwThe, MonadExceptOf.throw] at ok

theorem aggregate_quorum (currency : String) (quotes : Array Quote) (h : quotes.size < 3) :
    (aggregate currency quotes).isOk = false := by
  simp [aggregate, h, bind, Except.bind, throw, throwThe, MonadExceptOf.throw, Except.isOk, Except.toBool]

theorem aggregate_invalid (currency : String) (quotes : Array Quote)
    (h : ∃ q ∈ quotes.toList, q.price.numerator = 0 ∨ q.price.denominator = 0) :
    (aggregate currency quotes).isOk = false := by
  cases ok : aggregate currency quotes with
  | error _ => rfl
  | ok p =>
    obtain ⟨q, mem, zero⟩ := h
    have positive := (aggregate_spec currency quotes p ok).2.1 q mem
    omega

example : (median #[⟨1, 1⟩, ⟨3, 1⟩]).map Exact.numerator = some 2 := by
  have ordered : [⟨1, 1⟩, ⟨3, 1⟩].Pairwise (fun a b : Exact => a.le b = true) := by decide
  unfold median
  rw [show (#[⟨1, 1⟩, ⟨3, 1⟩] : Array Exact).toList = [⟨1, 1⟩, ⟨3, 1⟩] from rfl,
    List.mergeSort_of_pairwise ordered]
  rfl
example : (aggregate "USD" #[⟨"a", ⟨1, 1⟩⟩, ⟨"b", ⟨2, 1⟩⟩, ⟨"c", ⟨100, 1⟩⟩]).map
    (·.price) = .ok ⟨2, 1⟩ := by
  let quotes : List Quote := [⟨"a", ⟨1, 1⟩⟩, ⟨"b", ⟨2, 1⟩⟩, ⟨"c", ⟨100, 1⟩⟩]
  have ordered : quotes.Pairwise (fun a b => quoteLE a b = true) := by decide
  have orderEq := List.mergeSort_of_pairwise ordered
  have prices : (quotes.map (·.price)).Pairwise (fun a b => a.le b = true) :=
    List.pairwise_map.mpr (ordered.imp quote_le)
  have med : median (quotes.map (·.price)).toArray = some ⟨2, 1⟩ := by
    unfold median
    rw [List.toList_toArray, List.mergeSort_of_pairwise prices]
    simp [medianSorted, quotes, bind, Option.bind, pure]
  have med' : median #[⟨1, 1⟩, ⟨2, 1⟩, ⟨100, 1⟩] = some ⟨2, 1⟩ := med
  change (aggregate "USD" quotes.toArray).map (·.price) = .ok ⟨2, 1⟩
  simp [aggregate, quotes, orderEq, med', pure, Except.pure, Except.map]
example : (aggregate "USD" #[]).isOk = false := by decide +kernel
example : (aggregate "USD" #[⟨"a", ⟨1, 1⟩⟩, ⟨"b", ⟨0, 1⟩⟩, ⟨"c", ⟨100, 1⟩⟩]).isOk = false := by
  decide +kernel

end Cyberkrill.PriceFeed
