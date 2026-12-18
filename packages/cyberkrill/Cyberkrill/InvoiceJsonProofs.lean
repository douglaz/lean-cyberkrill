/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.DecideExcept
import Cyberkrill.InvoiceJson

/-! `ln-encode-invoice` signs what a JSON file says and `fm-encode-invite` encodes one. These
theorems are about the checks both run on the file's text before `Lean.Json`'s value is used,
and the two readers that turn Serde's struct and enum forms into fields. -/
namespace Cyberkrill.InvoiceJson
open Lean JsonText

/-- What follows a value is shorter than the text it started at, so scanning ends. -/
theorem parseSyntax_consumes {cs : List Char} {value : Syntax} {rest : Rest (skip cs).length}
    (_ : parseSyntax cs = some (value, rest)) : rest.1.length < (skip cs).length := rest.2

/-- An unsigned integer is written with digits only: no sign, fraction or exponent. -/
theorem digits_spec (literal : List Char) :
    digits literal = true ↔ literal ≠ [] ∧ ∀ c ∈ literal, '0' ≤ c ∧ c ≤ '9' := by
  simp [digits]

/-- A struct is an object with valid key escapes, or an array with one value for every
declared field, in order. Nothing else is one. -/
theorem structFields_spec (value : Syntax) (known : List String)
    (fields : List (String × Syntax)) :
    structFields value known = .ok fields ↔
      value = .object fields true ∨
      ∃ values, value = .array values ∧ values.length = known.length ∧ fields = known.zip values := by
  unfold structFields
  cases value with
  | atom v => simp [throw, throwThe, MonadExceptOf.throw]
  | object fs validKeys =>
    cases validKeys <;>
      simp [throw, throwThe, MonadExceptOf.throw, bind, Except.bind, pure, Except.pure]
  | array vs =>
    simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
      structLength, beq_iff_eq, reduceCtorEq, false_or, Syntax.array.injEq]
    split
    · rename_i arity
      constructor
      · intro h
        cases h
        exact ⟨vs, rfl, arity, rfl⟩
      · rintro ⟨_, rfl, _, rfl⟩
        rfl
    · rename_i arity
      simp only [reduceCtorEq, false_iff]
      rintro ⟨_, rfl, same, _⟩
      exact arity same

/-- A struct passes only if no known field is written twice and every field keeps the lexical
rules: strings without lone surrogates, unsigned integers in digits. -/
theorem checkObject_spec (value : Syntax) (known numbers : List String)
    (fields : List (String × Syntax)) :
    checkObject value known numbers = .ok fields ↔
      structFields value known = .ok fields ∧
      ((fields.map (·.1)).filter (known.contains ·)).Nodup ∧
      ∀ field ∈ fields, fieldValid known numbers field = true := by
  unfold checkObject
  cases shape : structFields value known with
  | error e => simp [bind, Except.bind]
  | ok fs =>
    simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
      beq_iff_eq, eraseDups_length_eq_iff, Except.ok.injEq]
    split
    · rename_i nodup
      split
      · rename_i all
        constructor
        · intro h
          cases h
          exact ⟨rfl, nodup, List.all_eq_true.mp all⟩
        · rintro ⟨rfl, _⟩
          rfl
      · rename_i all
        simp only [reduceCtorEq, false_iff]
        rintro ⟨rfl, _, valid⟩
        exact all (List.all_eq_true.mpr valid)
    · rename_i nodup
      simp only [reduceCtorEq, false_iff]
      rintro ⟨rfl, found, _⟩
      exact nodup found

/-- In an unsigned field a number passes only when written with digits alone. -/
theorem fieldValid_number {known numbers : List String} {key : String} {literal : List Char}
    (valid : fieldValid known numbers (key, .atom (.number, literal)) = true)
    (unsigned : key ∈ numbers) : digits literal = true := by
  simp only [fieldValid, Bool.and_eq_true, Bool.or_eq_true] at valid
  rcases valid.2 with skipped | plain
  · simp [unsigned] at skipped
  · exact plain

/-- Below a known field, other than the two that are checked hop by hop, no string holds a lone
surrogate. -/
theorem fieldValid_strings {known numbers : List String} {key : String} {value : Syntax}
    (valid : fieldValid known numbers (key, value) = true) (listed : key ∈ known)
    (notRoutes : key ≠ "routes") (notFees : key ≠ "fees") : stringsValid value = true := by
  simp only [fieldValid, Bool.and_eq_true, Bool.or_eq_true] at valid
  rcases valid.1 with skipped | strings
  · simp [listed, notRoutes, notFees] at skipped
  · exact strings

/-- An invoice file passes only as one value with nothing but whitespace after it, whose root
is the invoice struct and whose enums and route hops keep their own rules. -/
theorem validateSyntax_spec (input : String) :
    validateSyntax input = .ok () ↔ ∃ root rest fields,
      parseSyntax input.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      checkObject root invoiceFields invoiceNumbers = .ok fields ∧
      ∀ field ∈ fields, invoiceField field = true := by
  unfold validateSyntax
  cases parsed : parseSyntax input.toList with
  | none => simp [throw, throwThe, MonadExceptOf.throw]
  | some result =>
    obtain ⟨root, rest⟩ := result
    cases checked : checkObject root invoiceFields invoiceNumbers with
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
            exact ⟨root, rest, fields, rfl, nothing, checked, List.all_eq_true.mp all⟩
          · simp at h
        · simp at h
      · rintro ⟨_, _, _, same, nothing, ok, valid⟩
        cases same
        rw [checked] at ok
        cases ok
        rw [ite_eq_left nothing, ite_eq_left (List.all_eq_true.mpr valid)]

/-- An invite file passes only as one value with nothing but whitespace after it, whose root is
the invite struct with no field written twice and every guardian a struct of its own. -/
theorem validateInviteSyntax_spec (input : String) :
    validateInviteSyntax input = .ok () ↔ ∃ root rest fields,
      parseSyntax input.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      structFields root inviteFields = .ok fields ∧
      ((fields.map (·.1)).filter (inviteFields.contains ·)).Nodup ∧
      ∀ field ∈ fields, inviteField field = true := by
  unfold validateInviteSyntax
  cases parsed : parseSyntax input.toList with
  | none => simp [throw, throwThe, MonadExceptOf.throw]
  | some result =>
    obtain ⟨root, rest⟩ := result
    cases shape : structFields root inviteFields with
    | error e =>
      simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, shape]
      constructor
      · intro h
        split at h <;> simp at h
      · rintro ⟨_, _, _, same, _, ok, _⟩
        cases same
        rw [shape] at ok
        cases ok
    | ok fields =>
      simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
        List.isEmpty_iff, shape, beq_iff_eq, eraseDups_length_eq_iff]
      constructor
      · intro h
        split at h
        · rename_i nothing
          split at h
          · rename_i nodup
            split at h
            · rename_i all
              exact ⟨root, rest, fields, rfl, nothing, shape, nodup, List.all_eq_true.mp all⟩
            · simp at h
          · simp at h
        · simp at h
      · rintro ⟨_, _, _, same, nothing, ok, nodup, valid⟩
        cases same
        rw [shape] at ok
        cases ok
        rw [ite_eq_left nothing, ite_eq_left nodup, ite_eq_left (List.all_eq_true.mpr valid)]

/-- Serde reads a struct from an object, or from an array with exactly one value for every
declared field. A shorter or longer array and every other value are refused. -/
theorem structObject_spec (value : Json) (fields : List String) (result : Json) :
    structObject value fields = .ok result ↔
      (∃ members, value = .obj members ∧ result = value) ∨
      (∃ values, value = .arr values ∧ values.size = fields.length ∧
        result = Json.mkObj (fields.zip values.toList)) := by
  unfold structObject
  cases value with
  | arr values =>
    simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, pure, Except.pure,
      structLength, beq_iff_eq, reduceCtorEq, Json.arr.injEq]
    split
    · rename_i arity
      constructor
      · intro h
        cases h
        exact .inr ⟨values, rfl, arity, rfl⟩
      · rintro (⟨_, impossible, _⟩ | ⟨_, rfl, _, rfl⟩)
        · exact impossible.elim
        · rfl
    · rename_i arity
      simp only [reduceCtorEq, false_iff]
      rintro (⟨_, impossible, _⟩ | ⟨_, rfl, same, _⟩)
      · exact impossible.elim
      · exact arity same
  | obj members =>
    simp only [pure, Except.pure, Except.ok.injEq, Json.obj.injEq, exists_eq_left', reduceCtorEq,
      false_and, exists_false, or_false]
    exact eq_comm
  | _ => simp [throw, throwThe, MonadExceptOf.throw]

/-- Serde reads a unit enum from a string, or from an object with one key whose value is null.
Two keys, or a value that is not null, are refused. -/
theorem enumName_spec (value : Json) (name : String) :
    enumName value = .ok name ↔
      value = .str name ∨ ∃ members, value = .obj members ∧ members.toList = [(name, .null)] := by
  unfold enumName
  cases value with
  | str s => simp [pure, Except.pure]
  | obj members =>
    simp only [Json.getObj?, pure, Except.pure, throw, throwThe,
      MonadExceptOf.throw, reduceCtorEq, false_or, Json.obj.injEq, exists_eq_left']
    split
    · rename_i only single
      simp [single, eq_comm]
    · rename_i other
      simp only [reduceCtorEq, false_iff]
      intro single
      exact other name single
  | _ => simp [Json.getObj?, throw, throwThe, MonadExceptOf.throw]

/-! ## Witnesses, checked by the kernel

Unsigned fields: digits pass; a sign, a fraction and an exponent do not, although `Lean.Json`
reads `1e3` and `-0` as whole numbers. -/

open scoped Bitcoin.DecideExcept

example : digits "1000".toList = true := by decide
example : digits "-0".toList = false ∧ digits "1.5".toList = false ∧
    digits "1e3".toList = false ∧ digits [] = false := by decide

example : validateSyntax ("{\"network\":\"bitcoin\",\"amount_msats\":1000," ++
    "\"description\":\"\\ud83d\\ude00\",\"x\":1,\"x\":2} ") = .ok () := by decide +kernel
example : validateSyntax "{\"amount_msats\":1.5}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"amount_msats\":1e3}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"amount_msats\":-0}" = .error .invalidInvoiceJson := by decide +kernel

/-! Trailing data, a repeated known field, a lone surrogate in a string or a key, and an enum
object with two keys are refused. -/

example : validateSyntax "{\"amount_msats\":1} x" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"amount_msats\":1,\"amount_msats\":1}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"description\":\"\\ud83d\"}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"\\ude00\":1}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"network\":{\"bitcoin\":null,\"testnet\":null}}" =
      .error .invalidInvoiceJson := by decide +kernel

/-! A struct written as an array needs one value for each of the fourteen fields, and a hop's
unsigned fields keep the digit rule. -/

example : validateSyntax ("[\"bitcoin\",1,\"t\",2,\"h\",\"s\",[],null,null,\"d\",3,4,[]," ++
    "[[{\"short_channel_id\":7,\"fees\":[1,2]}]]]") = .ok () := by decide +kernel
example : validateSyntax "[\"bitcoin\",1,\"t\",2,\"h\",\"s\",[],null,null,\"d\",3,4,[]]" =
      .error .invalidInvoiceJson ∧
    validateSyntax "{\"routes\":[[{\"short_channel_id\":7.0}]]}" = .error .invalidInvoiceJson ∧
    validateSyntax "{\"routes\":[[{\"fees\":[1]}]]}" = .error .invalidInvoiceJson := by
  decide +kernel

/-! The invite file. -/

example : validateInviteSyntax ("{\"federation_id\":\"ab\"," ++
    "\"guardians\":[{\"peer_id\":0,\"url\":\"u\"},[1,\"v\"]],\"api_secret\":null}") = .ok () := by
  decide +kernel
example : validateInviteSyntax "{\"guardians\":[{\"peer_id\":1e0}]}" = .error .invalidInvoiceJson ∧
    validateInviteSyntax "{\"federation_id\":\"a\",\"federation_id\":\"b\"}" =
      .error .invalidInvoiceJson ∧
    validateInviteSyntax "{\"federation_id\":\"\\ud83d\"}" = .error .invalidInvoiceJson ∧
    validateInviteSyntax "[\"ab\",[]]" = .error .invalidInvoiceJson ∧
    validateInviteSyntax "{} {}" = .error .invalidInvoiceJson := by decide +kernel

/-! Structs and enums read from the value. -/

example : structObject (.arr #[.num 1, .num 2]) ["a", "b"] =
    .ok (Json.mkObj [("a", .num 1), ("b", .num 2)]) := rfl
example : (structObject (.arr #[.num 1]) ["a", "b"]).isOk = false ∧
    (structObject (.arr #[.num 1, .num 2, .num 3]) ["a", "b"]).isOk = false ∧
    (structObject (.str "a") ["a"]).isOk = false := by decide

example : enumName (.str "bitcoin") = .ok "bitcoin" ∧
    enumName (Json.mkObj [("bitcoin", .null)]) = .ok "bitcoin" := by decide +kernel
example : enumName (Json.mkObj [("bitcoin", .null), ("testnet", .null)]) =
      .error .invalidInvoiceJson ∧
    enumName (Json.mkObj [("bitcoin", .bool true)]) = .error .invalidInvoiceJson ∧
    enumName (.num 1) = .error .invalidInvoiceJson := by decide +kernel

end Cyberkrill.InvoiceJson
