/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Std.Data.String.ToNat
import Bitcoin.DecideExcept
import Cyberkrill.Frozenkrill

/-! `onchain-list-utxos --wallet-file` takes its descriptors from a frozenkrill export. These
theorems are about the functions `Frozenkrill.parse` runs on the export's text and on the value
`Lean.Json` read from it. -/
namespace Cyberkrill.Frozenkrill
open Lean JsonText

private theorem getNat?_eq_ok_iff (j : Json) (n : Nat) : j.getNat? = .ok n ↔ j = .num ⟨n, 0⟩ := by
  unfold Json.getNat?
  split
  · simp only [pure, Except.pure, Except.ok.injEq, Json.num.injEq, JsonNumber.mk.injEq, and_true]
    exact ⟨fun h => h ▸ rfl, fun h => Int.ofNat.inj h⟩
  · rename_i other
    simp only [throw, throwThe, MonadExceptOf.throw, reduceCtorEq, false_iff]
    rintro rfl
    exact other n rfl

/-- A version or an index is a natural number of at most 32 bits, and nothing else. -/
theorem u32_spec (j : Json) (n : Nat) :
    u32 j = .ok n ↔ j.getNat? = .ok n ∧ n ≤ 4294967295 := by
  unfold u32
  cases h : j.getNat? with
  | error e => simp [bind, Except.bind]
  | ok m =>
    simp only [bind, Except.bind, Except.ok.injEq]
    split
    · simp only [pure, Except.pure, Except.ok.injEq]
      constructor
      · rintro rfl; exact ⟨rfl, ‹_›⟩
      · exact fun h => h.1
    · simp only [throw, throwThe, MonadExceptOf.throw, reduceCtorEq, false_iff]
      rintro ⟨rfl, _⟩
      contradiction

/-- The only accepted value is the number written `n`, with no sign, fraction or exponent. -/
theorem u32_eq_ok_iff (j : Json) (n : Nat) :
    u32 j = .ok n ↔ j = .num ⟨n, 0⟩ ∧ n ≤ 4294967295 := by
  rw [u32_spec, getNat?_eq_ok_iff]

/-- A run of digits read as a number, as `singlesig` reads what `firstMultisig` returns. -/
private theorem toNat?_ofList_digits {ds : List Char} (nonempty : ds ≠ [])
    (all : ∀ c ∈ ds, digit c = true) :
    (String.ofList ds).toNat? = some (Nat.ofDigitChars 10 ds 0) := by
  have isDigit : ∀ c ∈ ds, c.isDigit = true := fun c mem => by
    have := all c mem
    simp only [digit, Bool.and_eq_true, decide_eq_true_eq] at this
    simp only [Char.isDigit, Bool.and_eq_true, decide_eq_true_eq]
    exact this
  rw [String.toNat?_eq_some_ofDigitChars (String.isNat_of_isDigit (by simpa using nonempty)
    (by simpa using isDigit))]
  congr 2
  simp only [String.toList_ofList]
  exact List.filter_eq_self.mpr fun c mem => by
    have := isDigit c mem
    simp only [bne_iff_ne, ne_eq]
    rintro rfl
    simp [Char.isDigit] at this

/-- The signature type is single only for `singlesig` in any letter case, and multiple only for
the first `m of n` with `0 < m ≤ n ≤ 15`. Everything else is refused. -/
theorem singlesig_spec (value : String) (single : Bool) :
    singlesig value = .ok single ↔
      (single = true ∧ value.toLower = "singlesig") ∨
      (single = false ∧ value.toLower ≠ "singlesig" ∧ ∃ m n a b,
        firstMultisig value.toLower.toList = some (m, n) ∧ m.toNat? = some a ∧ n.toNat? = some b ∧
        0 < a ∧ a ≤ b ∧ b ≤ 15) := by
  unfold singlesig
  by_cases lower : value.toLower = "singlesig"
  · simp [lower, pure, Except.pure]
  · simp only [beq_iff_eq, lower, ↓reduceIte, bind, Except.bind, ne_eq, not_false_eq_true, true_and,
      and_false, false_or]
    cases found : firstMultisig value.toLower.toList with
    | none => simp [throw, throwThe, MonadExceptOf.throw]
    | some pair =>
      obtain ⟨m, n⟩ := pair
      simp only [Option.some.injEq, Prod.mk.injEq]
      cases hm : m.toNat? with
      | none =>
        simp only [throw, throwThe, MonadExceptOf.throw, reduceCtorEq, false_iff]
        rintro ⟨_, _, _, _, _, ⟨rfl, rfl⟩, ha, _⟩
        simp [hm] at ha
      | some a =>
        cases hn : n.toNat? with
        | none =>
          simp only [throw, throwThe, MonadExceptOf.throw, reduceCtorEq, false_iff]
          rintro ⟨_, _, _, _, _, ⟨rfl, rfl⟩, _, hb, _⟩
          simp [hn] at hb
        | some b =>
          simp only [Bool.and_eq_true, decide_eq_true_eq]
          split
          · rename_i bounds
            simp only [pure, Except.pure, Except.ok.injEq]
            constructor
            · rintro rfl
              exact ⟨rfl, m, n, a, b, ⟨rfl, rfl⟩, hm, hn, by omega⟩
            · exact fun h => h.1.symm
          · rename_i bounds
            simp only [throw, throwThe, MonadExceptOf.throw, reduceCtorEq, false_iff]
            rintro ⟨_, _, _, a', b', ⟨rfl, rfl⟩, ha, hb, _⟩
            rw [hm] at ha
            rw [hn] at hb
            simp only [Option.some.injEq] at ha hb
            omega

/-- What follows a value is shorter than the text it started at, so scanning ends. -/
theorem parseSyntax_consumes {cs : List Char} {value : Syntax} {rest : Rest (skip cs).length}
    (_ : parseSyntax cs = some (value, rest)) : rest.1.length < (skip cs).length := rest.2

/-- A struct passes only as an object whose key escapes are valid, in which no known field is
written twice and no known field holds a string with a lone surrogate. -/
theorem checkObject_spec (value : Syntax) (known : List String) (fields : List (String × Syntax)) :
    checkObject value known = .ok fields ↔
      value = .object fields true ∧
      ((fields.map (·.1)).filter (known.contains ·)).Nodup ∧
      ∀ field ∈ fields, field.1 ∈ known → validAtom field.2 = true := by
  unfold checkObject
  cases value with
  | atom v => simp [throw, throwThe, MonadExceptOf.throw]
  | array vs => simp [throw, throwThe, MonadExceptOf.throw]
  | object fs validKeys =>
    cases validKeys with
    | false => simp [throw, throwThe, MonadExceptOf.throw, bind, Except.bind]
    | true =>
      simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
        ↓reduceIte, beq_iff_eq, eraseDups_length_eq_iff, Syntax.object.injEq, and_true]
      split
      · rename_i nodup
        split
        · rename_i all
          simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_eq_eq_not, Bool.not_true] at all
          simp only [Except.ok.injEq]
          constructor
          · rintro rfl
            refine ⟨rfl, nodup, fun field mem listed => ?_⟩
            rcases all field mem with absent | valid
            · simp [listed] at absent
            · exact valid
          · exact fun h => h.1
        · rename_i all
          simp only [reduceCtorEq, false_iff]
          rintro ⟨rfl, _, valid⟩
          apply all
          simp only [List.all_eq_true, Bool.or_eq_true, Bool.not_eq_eq_eq_not, Bool.not_true]
          intro field mem
          by_cases listed : field.1 ∈ known
          · exact .inr (valid field mem listed)
          · exact .inl (by simpa using listed)
      · rename_i nodup
        simp only [reduceCtorEq, false_iff]
        rintro ⟨rfl, found, _⟩
        exact nodup found

/-- A text passes only as one value with nothing but whitespace after it, whose root is a
struct of the chosen schema and whose address lists hold only valid entries. -/
theorem checkSyntax_spec (text : String) (single : Bool) :
    checkSyntax text single = .ok () ↔ ∃ root rest fields,
      parseSyntax text.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      checkObject root (known single) = .ok fields ∧
      ∀ key values, (key, JsonText.Syntax.array values) ∈ fields →
        key = "receiving_addresses" ∨ key = "change_addresses" →
        ∀ item ∈ values, addressSyntax item = true := by
  unfold checkSyntax
  cases parsed : parseSyntax text.toList with
  | none => simp [throw, throwThe, MonadExceptOf.throw]
  | some result =>
    obtain ⟨root, rest⟩ := result
    cases checked : checkObject root (known single) with
    | error e =>
      simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, checked]
      constructor
      · intro h
        split at h <;> simp at h
      · rintro ⟨_, _, _, same, _, ok, _⟩
        cases same
        rw [checked] at ok
        cases ok
    | ok fields =>
      simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
        List.isEmpty_iff, checked]
      constructor
      · intro h
        split at h
        · rename_i nothing
          split at h
          · rename_i all
            refine ⟨root, rest, fields, rfl, nothing, checked, fun key values mem named item inItem => ?_⟩
            have entry := List.all_eq_true.mp all (key, .array values) mem
            have listed : (key == "receiving_addresses" || key == "change_addresses") = true := by
              simpa using named
            simp only [listed, Bool.not_true, Bool.false_or] at entry
            exact List.all_eq_true.mp entry item inItem
          · simp at h
        · simp at h
      · rintro ⟨_, _, _, same, nothing, ok, entries⟩
        cases same
        rw [checked] at ok
        cases ok
        rw [ite_eq_left nothing, ite_eq_left]
        refine List.all_eq_true.mpr fun field mem => ?_
        obtain ⟨key, value⟩ := field
        by_cases named : key = "receiving_addresses" ∨ key = "change_addresses"
        · cases value with
          | array values =>
            simp only [Bool.or_eq_true, Bool.not_eq_eq_eq_not, Bool.not_true]
            exact .inr (List.all_eq_true.mpr (entries key values mem named))
          | _ => simp
        · have : (key == "receiving_addresses" || key == "change_addresses") = false := by
            simpa using named
          simp [this]

/-- An accepted export names frozenkrill, has passed the syntax check for its own signature
type, carries a 32-bit version, and yields the two descriptors of that signature type. -/
theorem parseValue_ok (text : String) (j : Json) (w : Wallet) (h : parseValue text j = .ok w) :
    string j "wallet" = .ok "frozenkrill" ∧ ∃ sigtype single,
      string j "sigtype" = .ok sigtype ∧ singlesig sigtype = .ok single ∧
      checkSyntax text single = .ok () ∧
      (∃ version n, required j "version" = .ok version ∧ u32 version = .ok n) ∧
      string j (if single then "singlesig_receiving_output_descriptor"
        else "receiving_output_descriptor") = .ok w.receiving ∧
      string j (if single then "singlesig_change_output_descriptor"
        else "change_output_descriptor") = .ok w.change := by
  unfold parseValue at h
  simp only [bind, Except.bind, pure, Except.pure, throw, throwThe, MonadExceptOf.throw] at h
  split at h
  · simp at h
  · rename_i name wallet
    split at h
    · rename_i frozen
      have named := beq_iff_eq.mp frozen
      subst named
      split at h; · cases h
      split at h; · cases h
      split at h; · cases h
      rename_i sigtype hsigtype
      split at h; · cases h
      rename_i single hsingle
      split at h; · cases h
      rename_i hsyntax
      split at h; · cases h
      rename_i version hversion
      split at h; · cases h
      rename_i n hn
      split at h; · cases h
      split at h; · cases h
      split at h; · cases h
      split at h
      · rename_i isSingle
        subst isSingle
        split at h; · cases h
        split at h; · cases h
        rename_i receiving hreceiving
        split at h; · cases h
        rename_i change hchange
        cases h
        exact ⟨wallet, sigtype, true, hsigtype, hsingle, hsyntax, ⟨version, n, hversion, hn⟩,
          hreceiving, hchange⟩
      · rename_i notSingle
        have isMulti : single = false := by simpa using notSingle
        subst isMulti
        split at h; · cases h
        rename_i receiving hreceiving
        split at h; · cases h
        rename_i change hchange
        cases h
        exact ⟨wallet, sigtype, false, hsigtype, hsingle, hsyntax, ⟨version, n, hversion, hn⟩,
          hreceiving, hchange⟩
    · simp at h

/-- An export whose `wallet` field is not `frozenkrill` is refused, whatever else it holds. -/
theorem parse_rejects_wrong_wallet (text : String) (j : Json)
    (read : Json.parse (String.ofList (schemaNumbers text.toList)) = .ok j)
    (wrong : string j "wallet" ≠ .ok "frozenkrill") : ∃ e, parse text = .error e := by
  cases result : parse text with
  | error e => exact ⟨e, rfl⟩
  | ok w =>
    unfold parse at result
    simp only [bind, Except.bind, read] at result
    split at result
    · cases result
    · exact absurd (parseValue_ok text j w result).1 wrong

/-! ## Witnesses, checked by the kernel

Numbers: only a plain natural number of at most 32 bits is a version or an index. -/

open scoped Bitcoin.DecideExcept

example : u32 (.num ⟨4294967295, 0⟩) = .ok 4294967295 := by decide
example : (u32 (.num ⟨4294967296, 0⟩)).isOk = false ∧ (u32 (.num ⟨-1, 0⟩)).isOk = false ∧
    (u32 (.num ⟨15, 1⟩)).isOk = false ∧ (u32 (.str "1")).isOk = false := by decide

/-! Signature types. `String.toNat?` does not reduce in the kernel, so the multisig cases go
through `singlesig_spec`. -/

private theorem two : "2".toNat? = some 2 :=
  toNat?_ofList_digits (ds := ['2']) (by decide) (by decide)

private theorem three : "3".toNat? = some 3 :=
  toNat?_ofList_digits (ds := ['3']) (by decide) (by decide)

example : singlesig "SingleSig" = .ok true := by decide +kernel
example : singlesig "2-of-3" = .ok false :=
  (singlesig_spec _ _).mpr (.inr ⟨rfl, by decide +kernel, "2", "3", 2, 3, by decide +kernel, two,
    three, by omega⟩)
example : (singlesig "multisig").isOk = false := by decide +kernel
example (single : Bool) : singlesig "3of2" ≠ .ok single := by
  intro accepted
  rcases (singlesig_spec _ _).mp accepted with ⟨_, lower⟩ | ⟨_, _, m, n, a, b, found, ha, hb, _⟩
  · exact absurd lower (by decide +kernel)
  · have first : firstMultisig "3of2".toLower.toList = some ("3", "2") := by decide +kernel
    rw [first] at found
    cases found
    rw [three] at ha
    rw [two] at hb
    cases ha
    cases hb
    omega

/-! Surrogate escapes: a pair passes, either half alone does not. -/

example : validStringChars "\"\\ud83d\\ude00\"".toList = true := by decide +kernel
example : validStringChars "\"\\ud83d\"".toList = false ∧
    validStringChars "\"\\ude00\"".toList = false ∧
    validStringChars "\"\\ud83d\\u0041\"".toList = false := by decide +kernel

/-! The syntax check: trailing data, a repeated known field and a lone surrogate in a key, a
known field or an address slot are refused; a repeated unknown field is not. -/

example : checkSyntax "{\"wallet\":\"frozenkrill\",\"x\":1,\"x\":2,\"network\":\"\\ud83d\\ude00\"} "
    false = .ok () := by decide +kernel
example : checkSyntax "{\"wallet\":\"frozenkrill\"} x" false = .error "trailing data" := by
  decide +kernel
example : checkSyntax "{\"wallet\":\"a\",\"wallet\":\"b\"}" false = .error "duplicate field" := by
  decide +kernel
example : checkSyntax "{\"network\":\"\\ud83d\"}" false = .error "string escape" := by
  decide +kernel
example : checkSyntax "{\"\\ud83d\":1}" false = .error "field escape" := by decide +kernel
example : checkSyntax "{\"receiving_addresses\":[[\"a\",\"\\ude00\",1]]}" true =
    .error "address escape" := by decide +kernel
example : checkSyntax "{\"wallet\":" false = .error "syntax" := by decide +kernel

/-! A whole export: accepted with its two descriptors, and refused under another name. -/

private def exportText (wallet : String) : String :=
  "{\"wallet\":\"" ++ wallet ++ "\",\"version\":0,\"sigtype\":\"singlesig\"," ++
  "\"script_type\":\"segwit-native\",\"network\":\"bitcoin\"," ++
  "\"receiving_addresses\":[{\"address\":\"a\",\"index\":0}],\"change_addresses\":[]," ++
  "\"master_fingerprint\":\"f\",\"singlesig_xpub\":\"x\",\"singlesig_derivation_path\":\"d\"," ++
  "\"multisig_xpub\":\"y\",\"multisig_derivation_path\":\"e\"," ++
  "\"multisig_receiving_output_descriptor_key\":\"k\"," ++
  "\"multisig_change_output_descriptor_key\":\"l\"," ++
  "\"singlesig_receiving_output_descriptor\":\"r\",\"singlesig_change_output_descriptor\":\"c\"}"

private def exportValue (wallet : String) : Json := Json.mkObj [
  ("wallet", .str wallet), ("version", .num 0), ("sigtype", .str "singlesig"),
  ("script_type", .str "segwit-native"), ("network", .str "bitcoin"),
  ("receiving_addresses", .arr #[Json.mkObj [("address", .str "a"), ("index", .num 0)]]),
  ("change_addresses", .arr #[]), ("master_fingerprint", .str "f"), ("singlesig_xpub", .str "x"),
  ("singlesig_derivation_path", .str "d"), ("multisig_xpub", .str "y"),
  ("multisig_derivation_path", .str "e"), ("multisig_receiving_output_descriptor_key", .str "k"),
  ("multisig_change_output_descriptor_key", .str "l"),
  ("singlesig_receiving_output_descriptor", .str "r"),
  ("singlesig_change_output_descriptor", .str "c")]

example : (parseValue (exportText "frozenkrill") (exportValue "frozenkrill")).toOption.map
    (fun w => (w.receiving, w.change)) = some ("r", "c") := by decide +kernel
example : (parseValue (exportText "other") (exportValue "other")).isOk = false := by
  decide +kernel

end Cyberkrill.Frozenkrill
