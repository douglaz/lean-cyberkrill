# Phase 3b (1 of 2): four-data-error proof feasibility

## Status

Phase 3b stopped at the finite check. A future proof must establish the target
below within the 600-second finite-check budget in `plan.md` §6.

## The unchanged target

For each variant, as claimed by [BIP173, Checksum](https://github.com/bitcoin/bips/blob/130b8e0fa7f30fa45532f080b87b8db27a79e46e/bip-0173.mediawiki#checksum)
and [BIP350](https://github.com/bitcoin/bips/blob/130b8e0fa7f30fa45532f080b87b8db27a79e46e/bip-0350.mediawiki),
for a string valid under variant v (bech32 or bech32m) whose data part is at most
89 characters, any substitution of 1 to 4 data characters yields a string that
variant v's checksum verification rejects. Both sources are pinned to
bitcoin/bips commit `130b8e0fa7f30fa45532f080b87b8db27a79e46e`.

Data characters are **all characters after the separator, including the six
checksum characters**. Substitutions use the bech32 charset, preserving HRP
and separator position. With `Symbol := BitVec 5`, the intended Lean
statement over the existing definitions is:

```lean
def changes (d d' : List Symbol) : Nat :=
  (List.zipWith (fun x y => x != y) d d').count true

theorem detect_four (v : Variant) (h : String) (d d' : List Symbol)
    (len : d.length = d'.length)
    (minimum : 6 ≤ d.length) (maximum : d.length ≤ 89)
    (valid : verifyChecksum v h d = true)
    (positive : 1 ≤ changes d d') (small : changes d d' ≤ 4) :
    verifyChecksum v h d' = false
```

The corollary is over the real `decode`: if `s` decodes with variant `v` and
its data part has at most 89 characters (in particular any `s` accepted with
address limit 90), and `t` differs in 1 to 4 data positions, each replaced by a
charset character with the HRP and separator position unchanged, then
`decode limit t` does not return variant `v`, using the same limit.
Positions are counted by differences between the charset indices of
`Char.toLower t[i]` and `Char.toLower s[i]`; all other positions agree.
The count uses lowercase charset indices rather than raw character differences.

The length-90 columns at distances 0, 14, 79 and 89 are dependent. The target
covers per-variant checksum verification for lengths at most 89.

## Reduction chain and proof obligations

All statements below other than `verifyChecksum_residue_eq` are proposed
proof obligations, **not checked theorems**. Definitions used to state the
obligations are directly over the existing `Symbol`, `polymodStep`, `polymod`,
`verifyChecksum`, `charOf`, `lower` and `decode`:

```lean
def L (e : List Symbol) : BitVec 30 :=
  (e.map (fun x => x.setWidth 30)).foldl polymodStep 0
def delta (d d' : List Symbol) : List Symbol := List.zipWith (· ^^^ ·) d d'
def weight (e : List Symbol) : Nat := (e.filter (· != 0)).length
def T (s : BitVec 30) : BitVec 30 := polymodStep s 0
def col (i : Nat) (x : Symbol) : BitVec 30 :=
  (List.replicate i (0 : BitVec 30)).foldl polymodStep (x.setWidth 30)
def columnSum (positions : List Nat) (coeffs : List Symbol) : BitVec 30 :=
  (List.zipWith col positions coeffs).foldl (· ^^^ ·) 0
def rendered (h : String) (d : List Symbol) : String :=
  h ++ "1" ++ String.ofList (d.map charOf)
```

1. **Decoder transport.** The proposed definitions below use the decoder's
   exact tail-first last-separator recursion and the real `lower` and `charOf`.
   The prefix is unchanged, including its case; only data charset indices
   count as edits. Wherever lowercase charset indices agree, the original
   characters agree exactly. Substitutions need not preserve letter case.

   ```lean
   -- The same tail-first recursion as the decoder's private splitLast.
   def dataParts : List Char → Option (List Char × List Char)
     | [] => none
     | c :: cs =>
       match dataParts cs with
       | some (h, d) => some (c :: h, d)
       | none => if c = '1' then some ([], cs) else none

   def dataLength (s : String) : Nat :=
     match dataParts s.toList with
     | none => 0
     | some (_, d) => d.length

   def DataEdits (s t : String) (k : Nat) : Prop :=
     ∃ h xs ys,
       dataParts s.toList = some (h, xs) ∧
       dataParts t.toList = some (h, ys) ∧
       xs.length = ys.length ∧
       (∀ c ∈ xs ++ ys, ∃ x : Symbol, c.toLower = charOf x) ∧
       (∀ p ∈ xs.zip ys, p.1.toLower = p.2.toLower → p.1 = p.2) ∧
       (List.zipWith (fun c c' => c != c')
         (lower (String.ofList xs)).toList
         (lower (String.ofList ys)).toList).count true = k
   ```

   The named transport obligation is:

   ```lean
   normalized_data_transport (hs : lower s = rendered h d)
     (ht : lower t = rendered h' d') (edits : DataEdits s t k) :
     h = h' ∧ d.length = d'.length ∧ changes d d' = k
   ```

   `decode_sound` supplies both decompositions and the two checksum verifications
   if both decodes return `v`. `chars_readChars`, `alphabet_inverse`,
   `alphabet_properties`, `splitLast_sound` and `splitLast_append` supply charset
   injectivity, lowercase stability and the last-separator decomposition. These
   helpers are currently private; a later proof would expose only the needed
   helpers without changing their statements. Charset symbols never equal the
   separator, so inserting them cannot move the last separator. The prefix
   lowercases identically in both strings. Each decoded data list here includes
   the six-symbol witness returned by `decode_sound`. It has length at least
   six. The supplied data-length bound gives at most 89. The final corollary is:

   ```lean
   decoder_detect_four (hs : decode limit s = .ok (h, payload, v))
     (edits : DataEdits s t k) (positive : 1 ≤ k) (small : k ≤ 4)
     (bound : dataLength s ≤ 89) :
     ∀ h' payload', decode limit t ≠ .ok (h', payload', v)
   ```

   Here `dataLength` is the suffix length after the real decoder's last
   separator. A failed decode already satisfies the conclusion; no acceptance
   assumption about `t` is added to the corollary. If `t` has mixed case,
   `decode` rejects it before checksum verification. Otherwise its lowercase
   decomposition supplies `ht` for `normalized_data_transport`; that obligation
   uses the shared prefix and lowercase charset injectivity, without a case
   preservation hypothesis.

2. **Acceptance to residue equality.** The delivered lemma is:

   ```lean
   theorem verifyChecksum_residue_eq (v : Variant) (hrp : String) (d d' : List Symbol)
       (valid : verifyChecksum v hrp d = true) (valid' : verifyChecksum v hrp d' = true) :
       polymod (hrpExpand hrp ++ d.map BitVec.toNat) =
         polymod (hrpExpand hrp ++ d'.map BitVec.toNat)
   ```

   It uses `beq_iff_eq` twice and transitivity through `v.constant`. It works
   for both variants and does not depend on the numeric value of their
   constants, generator constants, charset or HRP expansion. It is in
   `Bitcoin.Bech32Detection`, imported by `Bitcoin`. Existing definitions,
   theorem statements and visibility are unchanged.

3. **Affine cancellation and error weight.** The obligations are:

   ```lean
   polymod_prefix_delta (p : List Nat) (len : d.length = d'.length) :
     polymod (p ++ d.map BitVec.toNat) ^^^ polymod (p ++ d'.map BitVec.toNat) =
       L (delta d d')
   delta_weight (len : d.length = d'.length) :
     (delta d d').length = d.length ∧ weight (delta d d') = changes d d'
   residue_delta_zero (len : d.length = d'.length)
     (eq : polymod (p ++ d.map BitVec.toNat) =
       polymod (p ++ d'.map BitVec.toNat)) : L (delta d d') = 0
   ```

   Use `List.foldl_append` to process the identical HRP prefix once, then the
   existing `fold_linear` and `fold_split` to cancel the shared initial state.
   Both are currently private and would need to be exposed for a separate
   module. Prove that widening a five-bit XOR commutes with XOR using bit
   extensionality. `x ^^^ y = 0 ↔ x = y` gives the weight assertion by list
   induction. The variant constant has already canceled, so both variants
   share exactly the same `L`.

4. **Columns, shifting, and four slots.** The column distance is measured from
   the end of the data, not its beginning. The obligations are:

   ```lean
   step_input (s : BitVec 30) (x : Symbol) :
     polymodStep s (x.setWidth 30) = T s ^^^ x.setWidth 30
   L_columns (e : List Symbol) :
     L e = columnSum ((List.range e.length).reverse) e
   T_injective : Function.Injective T
   trailing_zero_cancel (e : List Symbol) (k : Nat) :
     L (e ++ List.replicate k 0) = 0 ↔ L e = 0
   four_slots (bound : e.length ≤ 89)
     (positive : 1 ≤ weight e) (small : weight e ≤ 4) (zero : L e = 0) :
     ∃ a b c : Nat, 0 < a ∧ a < b ∧ b < c ∧ c < 89 ∧
       ∃ w : List Symbol, w.length = 4 ∧ 1 ≤ weight w ∧
         columnSum [0,a,b,c] w = 0
   ```

   `step_linear`, the direct identity `polymodStep 0 x = x`, and list induction
   prove the column expansion. Each symbol is an XOR of five single bits;
   `step_linear` propagates this decomposition through each distance.
   To prove `T_injective`, reduce to a zero kernel using linearity. The low
   five output bits determine the high five input bits; split those five
   Boolean bits and check the 32 cases using core simplification. Then the
   shifted remaining 25 bits must vanish. This is a symbolic bit proof over
   the real step, not an injectivity assumption.

   Strip leading zeros using `polymodStep 0 0 = 0` and trailing zeros using
   injectivity. Divide out the smallest nonzero distance, preserving a zero
   residue and nonzero coefficients. The remaining support contains distance
   zero and at most three other distances below 89. Extend this support to
   four distinct positions within `0..88`, assigning coefficient zero to any
   added positions. This covers weights **1, 2, 3 and 4**, including lengths
   smaller than four. No hypothesis is added to the target.

5. **Binary elimination and its soundness.** For a row list `rs`, define
   `xorMasked rs m` by structural recursion: for the head row, XOR it into
   the result exactly when `m % 2 = 1`, then recurse with `m / 2`. The checker's
   generic soundness obligation is:

   ```lean
   independent_sound (rs : List Nat) (ok : independent rs [] = true) :
     ∀ m : Nat, m < 2 ^ rs.length → xorMasked rs m = 0 → m = 0
   ```

   Prove the `insertRow` invariant: rows have strictly decreasing pivot
   `Nat.log2`; elimination preserves the XOR span; successful insertion adds
   a nonzero pivot outside the old span. In the equal-pivot branch, XOR
   reduces the pivot strictly. In the greater-pivot branch, inserting before
   the old row preserves the order. In the smaller-pivot branch, recurse
   into the tail and preserve the head. A zero residual means dependence.
   Induct over insertion, then over `independent`. This links `true` to
   independence, rather than trusting an unproved enumeration routine.

   The checker can use a literal `table` generated once per file,
   together with the kernel-checked certificate
   `table_real : table = columns 90`. `checkSets` reads that table, so no
   unit recomputes the real columns. The generator's arithmetic is not trusted:
   the certificate equates every literal row to the real `polymodStep` columns.
   Rewrite by `table_real` in checker soundness before using these representation
   obligations:

   ```lean
   columns_length (n : Nat) : (columns n).length = n
   columns_entry (i j : Nat) (hi : i < 90) (hj : j < 5) :
     ((columns 90)[i]!).getD j 0 = (col i (BitVec.ofNat 5 (2^j))).toNat
   col_bits (i : Nat) (x : Symbol) :
     col i x = ((List.range 5).map (fun j =>
       if x.getLsbD j then col i (BitVec.ofNat 5 (2^j)) else 0)).foldl (· ^^^ ·) 0
   ```

   Prove every row is below `2^30`,
   and use `BitVec.toNat`'s XOR identity and injectivity to transport zero
   XORs between Nat rows and the real thirty-bit residues. Concatenating four
   five-row blocks corresponds to the twenty coefficient bits of four
   `Symbol`s. Consequently:

   ```lean
   checkSets_sound (ok : checkSets sets = true)
     (member : (a,b,c) ∈ sets) (bounds : 0 < a ∧ a < b ∧ b < c ∧ c < 90)
     (w : List Symbol) (len : w.length = 4)
     (zero : columnSum [0,a,b,c] w = 0) : weight w = 0
   ```

   This uses the standard `List.all` characterization and `independent_sound`.
   Structural recursion and Nat bit operations allow ordinary kernel
   reduction with `decide +kernel`. Neither `native_decide` nor `bv_decide`
   is needed: the kernel reduces the structural functions and Nat literals
   itself, without `Lean.ofReduceBool`. Mathlib is unnecessary.

6. **Exhaustiveness and the final finite fact.** Use 220 files, with one chunk
   theorem of at most 500 units per file, rather than one kernel reduction
   over the entire enumeration. Each file contains the same table certificate
   and the same checker definitions. There are 219 full
   chunks and a last chunk of 236 units; no shared module is used. The three nested structural ranges
   enumerate exactly `0 < a < b < c < 89`. Required assembly and coverage
   statements are:

   ```lean
   def triples (n : Nat) : List (Nat × Nat × Nat) :=
     (List.range n).flatMap fun c =>
       (List.range c).flatMap fun b =>
         (List.range b).filterMap fun a =>
           if 0 < a then some (a,b,c) else none

   def chunks : List (List (Nat × Nat × Nat)) :=
     (List.range 220).map fun i => ((triples 89).drop (500 * i)).take 500

   checkSets_append (xs ys : List (Nat × Nat × Nat)) :
     checkSets (xs ++ ys) = (checkSets xs && checkSets ys)
   chunks_cover : chunks.flatten = triples 89
   chunks_checked : ∀ xs ∈ chunks, checkSets xs = true
   all_checked : checkSets (triples 89) = true
   ```

   `all_checked` is an assembly proof using `chunks_cover`, `chunks_checked`
   and `checkSets_append`, not a single full-size `decide +kernel`.
   Each generated literal sample must also be certified equal to its specified
   `drop`/`take` chunk. Table and literal-list identity certificates must be carried
   across module boundaries when assembling the chunks. The enumeration's
   completeness statement is:

   ```lean
   triples_complete (ha : 0 < a) (hab : a < b) (hbc : b < c) (hc : c < 89) :
     (a,b,c) ∈ triples 89
   ```

   Prove this by range membership and `filterMap`/`flatMap` membership. Combine
   it with `four_slots` and `checkSets_sound` to establish the precise finite
   fact, still over the real `L`:

   ```lean
   finite_no_four_kernel : ∀ e : List Symbol,
     e.length ≤ 89 → 1 ≤ weight e → weight e ≤ 4 → L e ≠ 0
   ```

   Finally, assuming the edited checksum is true, the delivered residue lemma,
   affine cancellation and `delta_weight` yield a nonzero weight-1-to-4 error
   with zero `L`, contradicting this fact. Boolean case analysis gives the
   requested `false`, and step 1 gives the decoder corollary.

The reduction, checker soundness, exhaustiveness, table indices and chunk
assembly are still proof obligations.
