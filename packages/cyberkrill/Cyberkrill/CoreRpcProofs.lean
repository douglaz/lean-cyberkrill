/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpc

/-! Every on-chain command talks to Bitcoin Core through `Client.call`. These theorems are about
the functions it runs on what it sends and on what comes back: the cookie, the request body,
the response, and the amounts in both directions. `Lean.Json.parse` itself cannot be reasoned
about, so the response theorems say what happens for each answer it can give. -/
namespace Cyberkrill.CoreRpc
open Lean Bitcoin

/-! ## The response -/

private theorem mapError_eq_ok {ε ε' α : Type} (f : ε → ε') (x : Except ε α) (a : α) :
    x.mapError f = .ok a ↔ x = .ok a := by
  cases x <;> simp [Except.mapError]

/-- A parsed response gives a result only as an object with no `error` other than null and
with a `result` field, whose value it is. -/
theorem decodeValue_spec (value result : Json) :
    decodeValue value = .ok result ↔ ∃ members, value = .obj members ∧
      (∀ error, value.getObjVal? "error" = .ok error → error = .null) ∧
      value.getObjVal? "result" = .ok result := by
  constructor
  · intro h
    unfold decodeValue at h
    cases value with
    | obj members =>
      simp only [bind, Except.bind, Except.mapError, Json.getObj?, pure, Except.pure] at h
      refine ⟨members, rfl, ?_, ?_⟩
      · intro error field
        rw [field] at h
        cases error <;> simp [Json.isNull, throw, throwThe, MonadExceptOf.throw] at h ⊢
      · cases field : (Json.obj members).getObjVal? "error" with
        | error e =>
          rw [field] at h
          exact (mapError_eq_ok _ _ _).mp h
        | ok error =>
          rw [field] at h
          cases error <;> simp only [Json.isNull, ↓reduceIte, Bool.false_eq_true,
            reduceCtorEq, throw, throwThe, MonadExceptOf.throw] at h
          exact (mapError_eq_ok _ _ _).mp h
    | _ =>
      simp [bind, Except.bind, Except.mapError, Json.getObj?, throw, throwThe,
        MonadExceptOf.throw] at h
  · rintro ⟨members, rfl, quiet, found⟩
    unfold decodeValue
    simp only [bind, Except.bind, Except.mapError, Json.getObj?, pure, Except.pure, found]
    cases field : (Json.obj members).getObjVal? "error" with
    | error _ => rfl
    | ok error =>
      have := quiet error field
      subst this
      rfl

/-- A value that is not an object is refused as malformed. -/
theorem decodeValue_malformed (value : Json) (other : ∀ members, value ≠ .obj members) :
    decodeValue value = .error .malformed := by
  cases value with
  | obj members => exact absurd rfl (other members)
  | _ => rfl

/-- An `error` field that is not null is always refused, even beside a `result`. -/
theorem decodeValue_rpc (value error : Json) (field : value.getObjVal? "error" = .ok error)
    (present : error ≠ .null) :
    decodeValue value = .error (.rpc (error.getObjValAs? Int "code").toOption) := by
  cases value with
  | obj members =>
    unfold decodeValue
    simp only [bind, Except.bind, Except.mapError, Json.getObj?, pure, Except.pure, field]
    cases error <;> simp_all [Json.isNull, throw, throwThe, MonadExceptOf.throw]
  | _ => simp [Json.getObjVal?, throw, throwThe, MonadExceptOf.throw] at field

/-- Without a `result` field the response is refused, not read as an empty result. -/
theorem decodeValue_missingResult (value : Json) (members : Std.TreeMap.Raw String Json compare)
    (object : value = .obj members)
    (quiet : ∀ error, value.getObjVal? "error" = .ok error → error = .null)
    (absent : ∀ result, value.getObjVal? "result" ≠ .ok result) :
    decodeValue value = .error .missingResult := by
  subst object
  unfold decodeValue
  simp only [bind, Except.bind, Except.mapError, Json.getObj?, pure, Except.pure]
  cases found : (Json.obj members).getObjVal? "result" with
  | ok result => exact absurd found (absent result)
  | error _ =>
    cases field : (Json.obj members).getObjVal? "error" with
    | error _ => rfl
    | ok error =>
      have := quiet error field
      subst this
      rfl

/-- Any status outside 200 to 299 is refused with that status, whatever the body says. -/
theorem decodeResponse_http (response : HttpCurl.Response)
    (status : ¬(200 ≤ response.status ∧ response.status < 300)) :
    decodeResponse response = .error (.http response.status) := by
  have outside : (decide (response.status ≥ 200) && decide (response.status < 300)) = false := by
    simpa using status
  simp [decodeResponse, outside, throw, throwThe, MonadExceptOf.throw, bind, Except.bind]

/-- A body that is not UTF-8 or not JSON is refused as malformed. -/
theorem decodeResponse_malformed (response : HttpCurl.Response)
    (status : 200 ≤ response.status ∧ response.status < 300)
    (bad : ∀ body value, String.fromUTF8? response.body = some body →
      Json.parse body ≠ .ok value) :
    decodeResponse response = .error .malformed := by
  have inRange : (decide (response.status ≥ 200) && decide (response.status < 300)) = true := by
    simpa using status
  unfold decodeResponse
  simp only [bind, Except.bind, throw, throwThe, MonadExceptOf.throw, inRange, ↓reduceIte]
  cases utf8 : String.fromUTF8? response.body with
  | none => rfl
  | some body =>
    cases parsed : Json.parse body with
    | error e => simp [parsed, Except.mapError]
    | ok value => exact absurd parsed (bad body value utf8)

/-- A 2xx body that parses is judged by `decodeValue` alone. -/
theorem decodeResponse_parsed (response : HttpCurl.Response) (body : String) (value : Json)
    (status : 200 ≤ response.status ∧ response.status < 300)
    (utf8 : String.fromUTF8? response.body = some body) (parsed : Json.parse body = .ok value) :
    decodeResponse response = decodeValue value := by
  have inRange : (decide (response.status ≥ 200) && decide (response.status < 300)) = true := by
    simpa using status
  unfold decodeResponse
  simp [bind, Except.bind, inRange, utf8, parsed, Except.mapError]

/-- A result is returned only for a 2xx status and a body that is UTF-8 and a JSON object with
no `error` other than null and with a `result` field, whose value it is. -/
theorem decodeResponse_spec (response : HttpCurl.Response) (result : Json) :
    decodeResponse response = .ok result ↔
      (200 ≤ response.status ∧ response.status < 300) ∧ ∃ body value members,
        String.fromUTF8? response.body = some body ∧ Json.parse body = .ok value ∧
        value = .obj members ∧
        (∀ error, value.getObjVal? "error" = .ok error → error = .null) ∧
        value.getObjVal? "result" = .ok result := by
  constructor
  · intro h
    by_cases status : 200 ≤ response.status ∧ response.status < 300
    · refine ⟨status, ?_⟩
      cases utf8 : String.fromUTF8? response.body with
      | none =>
        rw [decodeResponse_malformed response status (by simp [utf8])] at h
        cases h
      | some body =>
        cases parsed : Json.parse body with
        | error e =>
          rw [decodeResponse_malformed response status (fun body' value utf8' => by
            rw [utf8] at utf8'
            cases utf8'
            simp [parsed])] at h
          cases h
        | ok value =>
          rw [decodeResponse_parsed response body value status utf8 parsed] at h
          obtain ⟨members, object, rest⟩ := (decodeValue_spec value result).mp h
          exact ⟨body, value, members, rfl, parsed, object, rest⟩
    · rw [decodeResponse_http response status] at h
      cases h
  · rintro ⟨status, body, value, members, utf8, parsed, object, rest⟩
    rw [decodeResponse_parsed response body value status utf8 parsed]
    exact (decodeValue_spec value result).mpr ⟨members, object, rest⟩

/-! `Lean.Json.parse` does not reduce in the kernel, so the witnesses start from the value it
returns. -/

private def reply (error : Json) : Json :=
  Json.mkObj [("result", .str "cHNidP8="), ("error", error), ("id", .str "cyberkrill")]

example : decodeValue (reply .null) = .ok (.str "cHNidP8=") :=
  (decodeValue_spec _ _).mpr ⟨_, rfl, fun _ field => (Except.ok.inj field).symm, rfl⟩
example : decodeValue (Json.mkObj [("result", .num 1)]) = .ok (.num 1) :=
  (decodeValue_spec _ _).mpr ⟨_, rfl, fun _ field => (by
    have : (Except.error _ : Except String Json) = .ok _ := field
    cases this), rfl⟩
example : decodeValue (reply (Json.mkObj [("code", .num (-4))])) = .error (.rpc (some (-4))) :=
  decodeValue_rpc _ (Json.mkObj [("code", .num (-4))]) rfl (by simp [Json.mkObj])
example : decodeValue (reply (.str "busy")) = .error (.rpc none) :=
  decodeValue_rpc _ (.str "busy") rfl (by simp)
example : decodeValue (Json.mkObj [("error", .null)]) = .error .missingResult :=
  decodeValue_missingResult _ _ rfl (fun _ field => (Except.ok.inj field).symm)
    (fun _ field => by
      have : (Except.error _ : Except String Json) = .ok _ := field
      cases this)
example : decodeValue (.arr #[.str "cHNidP8="]) = .error .malformed :=
  decodeValue_malformed _ (by simp)
example : decodeResponse ⟨404, #[], (reply .null).compress.toUTF8⟩ = .error (.http 404) :=
  decodeResponse_http _ (by decide)
example : decodeResponse ⟨200, #[], ⟨#[0xff]⟩⟩ = .error .malformed :=
  decodeResponse_malformed _ (by decide) (fun _ _ utf8 => nomatch utf8)

/-! ## Amounts -/

/-- An amount is read only from a JSON number that is exactly that many millisatoshis of BTC. -/
theorem amount_spec (value : Json) (a : Amount) :
    amount value = .ok a ↔
      ∃ n, value = .num n ∧ (a.msat : Int) * 10 ^ n.exponent = n.mantissa * 10 ^ 11 := by
  cases value with
  | num n =>
    simp only [Json.num.injEq, exists_eq_left', ← Amount.ofJsonNumber_iff]
    unfold amount
    cases h : Amount.ofJsonNumber n <;>
      simp [h, throw, throwThe, MonadExceptOf.throw, pure, Except.pure]
  | _ => simp [amount, throw, throwThe, MonadExceptOf.throw]

/-- Every refusal is `invalidAmount`. -/
theorem amount_refused (value : Json) (refused : ∀ a, amount value ≠ .ok a) :
    amount value = .error .invalidAmount := by
  cases value with
  | num n =>
    cases h : Amount.ofJsonNumber n with
    | none => simp [amount, h, throw, throwThe, MonadExceptOf.throw]
    | some a => exact absurd (by simp [amount, h, pure, Except.pure]) (refused a)
  | _ => simp [amount, throw, throwThe, MonadExceptOf.throw]

/-- What the client writes for an amount, it reads back as the same amount. -/
theorem amount_amountJson_roundtrip (a : Amount) : amount (amountJson a) = .ok a := by
  rw [amount_spec]
  refine ⟨_, rfl, ?_⟩
  by_cases zero : a.msat = 0 <;> simp [zero]

/-- A value that is not a JSON number is no amount. -/
theorem amount_not_number (value : Json) (other : ∀ n, value ≠ .num n) :
    amount value = .error .invalidAmount :=
  amount_refused value fun a ok =>
    let ⟨n, number, _⟩ := (amount_spec value a).mp ok
    other n number

/-- A negative number is no amount. -/
theorem amount_negative (n : JsonNumber) (negative : n.mantissa < 0) :
    amount (.num n) = .error .invalidAmount := by
  refine amount_refused _ fun a ok => ?_
  obtain ⟨m, number, exact⟩ := (amount_spec _ a).mp ok
  cases number
  have lhs : (0 : Int) ≤ (a.msat : Int) * 10 ^ n.exponent :=
    Int.mul_nonneg (Int.natCast_nonneg _) (Int.pow_nonneg (by decide))
  have rhs : n.mantissa * 10 ^ 11 < 0 := Int.mul_neg_of_neg_of_pos negative (by decide)
  omega

/-- A number with a fraction of a millisatoshi is refused, never rounded. -/
theorem amount_submsat (n : JsonNumber) (fraction : (n.mantissa * 10 ^ 11) % 10 ^ n.exponent ≠ 0) :
    amount (.num n) = .error .invalidAmount := by
  refine amount_refused _ fun a ok => ?_
  obtain ⟨m, number, exact⟩ := (amount_spec _ a).mp ok
  cases number
  exact fraction (exact ▸ Int.mul_emod_left _ _)

example : amount (.num ⟨150000000, 8⟩) = .ok (Amount.ofSats 150000000) :=
  (amount_spec _ _).mpr ⟨_, rfl, by decide⟩
example : amount (.num ⟨1, 11⟩) = .ok ⟨1⟩ := (amount_spec _ _).mpr ⟨_, rfl, by decide⟩
example : amount (.str "1.5") = .error .invalidAmount := amount_not_number _ (by simp)
example : amount (.num ⟨-1, 0⟩) = .error .invalidAmount := amount_negative _ (by decide)
example : amount (.num ⟨1, 12⟩) = .error .invalidAmount := amount_submsat _ (by decide)

/-! ## The cookie -/

private theorem takeWhile_dropWhile_iff {α : Type} (p : α → Bool) (l before after : List α)
    (x : α) :
    l.takeWhile p = before ∧ l.dropWhile p = x :: after ↔
      l = before ++ x :: after ∧ (∀ a ∈ before, p a = true) ∧ p x = false := by
  constructor
  · rintro ⟨rfl, dropped⟩
    refine ⟨?_, List.all_eq_true.mp List.all_takeWhile, ?_⟩
    · rw [← dropped, List.takeWhile_append_dropWhile]
    · have := List.head_dropWhile_not p (l := l) (by simp [dropped])
      simpa [dropped] using this
  · rintro ⟨rfl, all, stop⟩
    rw [List.takeWhile_append_of_pos all, List.dropWhile_append_of_pos all,
      List.takeWhile_cons_of_neg (by simp [stop]), List.dropWhile_cons_of_neg (by simp [stop])]
    simp

/-- A cookie is accepted exactly when its trimmed text has a colon: the user is everything
before the first colon and the password everything after it, later colons included. -/
theorem parseCookie_spec (cookie user password : String) :
    parseCookie cookie = some (user, password) ↔
      ∃ name secret, cookieTrim cookie = name ++ ':' :: secret ∧ ':' ∉ name ∧
        user = String.ofList name ∧ password = String.ofList secret := by
  unfold parseCookie
  constructor
  · intro h
    cases dropped : (cookieTrim cookie).dropWhile (· != ':') with
    | nil => simp [dropped] at h
    | cons colon secret =>
      simp only [dropped, Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨split, all, stop⟩ :=
        (takeWhile_dropWhile_iff _ _ _ _ _).mp ⟨rfl, dropped⟩
      have : colon = ':' := by simpa using stop
      subst this
      exact ⟨_, secret, split, fun member => by simpa using all _ member, h.1.symm, h.2.symm⟩
  · rintro ⟨name, secret, split, absent, rfl, rfl⟩
    obtain ⟨taken, dropped⟩ := (takeWhile_dropWhile_iff (· != ':') _ name secret ':').mpr
      ⟨split, fun a member => by
        simp only [bne_iff_ne, ne_eq]
        rintro rfl
        exact absent member, by simp⟩
    simp [taken, dropped]

/-- A cookie with no colon is refused. -/
theorem parseCookie_none (cookie : String) :
    parseCookie cookie = none ↔ ':' ∉ cookieTrim cookie := by
  constructor
  · intro refused member
    cases dropped : (cookieTrim cookie).dropWhile (· != ':') with
    | nil =>
      have whole := List.takeWhile_append_dropWhile (p := (· != ':')) (l := cookieTrim cookie)
      rw [dropped, List.append_nil] at whole
      rw [← whole] at member
      simpa using List.all_eq_true.mp List.all_takeWhile ':' member
    | cons colon rest => simp [parseCookie, dropped] at refused
  · intro absent
    cases h : parseCookie cookie with
    | none => rfl
    | some pair =>
      obtain ⟨name, secret, split, _⟩ := (parseCookie_spec cookie pair.1 pair.2).mp h
      exact absurd (by simp [split]) absent

example : parseCookie "  __cookie__:abc:def\n" = some ("__cookie__", "abc:def") := by decide
example : parseCookie ":" = some ("", "") := by decide
example : parseCookie "__cookie__\n" = none := by decide

/-! ## The request body -/

private theorem wireValues_eq_map (values : List Json) :
    wireValues values = values.map wireJson := by
  induction values with
  | nil => rw [wireValues]; rfl
  | cons value values ih => rw [wireValues, ih]; rfl

private theorem wireFields_eq_map (fields : Std.DTreeMap.Internal.Impl String fun _ => Json) :
    wireFields fields = fields.map fun _ value => wireJson value := by
  induction fields with
  | leaf => rw [wireFields]; rfl
  | inner size key value left right ihl ihr => rw [wireFields, ihl, ihr]; rfl

/-- What a number becomes on the wire: zero in any spelling is `0`, anything else is itself. -/
theorem wireJson_num (n : JsonNumber) :
    wireJson (.num n) = if n.mantissa = 0 then .num 0 else .num n := by
  rw [wireJson]
  by_cases zero : n.mantissa = 0 <;> simp [zero]

/-- A zero with any exponent is sent as plain `0`. -/
theorem wireJson_zero_canonical (exponent : Nat) : wireJson (.num ⟨0, exponent⟩) = .num 0 := by
  rw [wireJson_num]
  rfl

/-- A number that is not zero is sent as written: no amount in a request changes. -/
theorem wireJson_preserves_nonzero (n : JsonNumber) (nonzero : n.mantissa ≠ 0) :
    wireJson (.num n) = .num n := by
  rw [wireJson_num, ite_eq_right]
  exact fun zero => absurd zero nonzero

/-- Strings, booleans and null are sent as written. -/
theorem wireJson_preserves_scalars :
    (∀ s, wireJson (.str s) = .str s) ∧ (∀ b, wireJson (.bool b) = .bool b) ∧
      wireJson .null = .null := by
  refine ⟨fun s => ?_, fun b => ?_, ?_⟩ <;> simp [wireJson]

/-- An array keeps its length and order; each element is rewritten on its own. -/
theorem wireJson_arr (values : Array Json) :
    wireJson (.arr values) = .arr (values.map wireJson) := by
  cases values with
  | mk values => rw [wireJson, wireValues_eq_map]; simp

/-- An object keeps every key; each value is rewritten on its own. -/
theorem wireJson_obj (fields : Std.TreeMap.Raw String Json compare) :
    wireJson (.obj fields) = .obj (fields.map fun _ value => wireJson value) := by
  obtain ⟨⟨fields⟩⟩ := fields
  rw [wireJson, wireFields_eq_map]
  rfl

private theorem get?_map (f : String → Json → Json)
    (fields : Std.DTreeMap.Internal.Impl String fun _ => Json) (key : String) :
    Std.DTreeMap.Internal.Impl.Const.get? (fields.map f) key =
      (Std.DTreeMap.Internal.Impl.Const.get? fields key).map (f key) := by
  induction fields with
  | leaf => rfl
  | inner size name value left right ihl ihr =>
    rw [Std.DTreeMap.Internal.Impl.map, Std.DTreeMap.Internal.Impl.Const.get?,
      Std.DTreeMap.Internal.Impl.Const.get?]
    cases order : compare key name with
    | lt => exact ihl
    | gt => exact ihr
    | eq => simp [Std.compare_eq_iff_eq.mp order]

private theorem getObjVal?_map (f : String → Json → Json)
    (fields : Std.TreeMap.Raw String Json compare) (key : String) :
    (Json.obj (fields.map f)).getObjVal? key =
      ((Json.obj fields).getObjVal? key).map (f key) := by
  obtain ⟨⟨fields⟩⟩ := fields
  have lookup := get?_map f fields key
  simp only [Json.getObjVal?, Std.TreeMap.Raw.get?, Std.TreeMap.Raw.map,
    Std.DTreeMap.Raw.Const.get?, Std.DTreeMap.Raw.map]
  rw [lookup]
  cases Std.DTreeMap.Internal.Impl.Const.get? fields key <;> rfl

/-- A field of the request holds what it held, rewritten: none is added, lost or moved. -/
theorem wireJson_getObjVal? (value : Json) (key : String) :
    (wireJson value).getObjVal? key = (value.getObjVal? key).map wireJson := by
  cases value with
  | obj fields => rw [wireJson_obj, getObjVal?_map]
  | arr values => rw [wireJson_arr]; rfl
  | num n => rw [wireJson_num]; split <;> rfl
  | _ => simp only [wireJson]; rfl

/-! ## The change position -/

/-- A response whose change position is written as an integer reaches the command unchanged. -/
theorem commandPosition_integer (body : String) (value : Json)
    (integer : positionInteger body = true) : commandPosition body value = value := by
  simp [commandPosition, integer]

/-- Whatever the response says about the change position, `psbt`, `fee` and every other field
reach the command as Core sent them. -/
theorem commandPosition_preserves_other_fields (body : String) (value : Json) (key : String)
    (other : key ≠ "changepos") :
    (commandPosition body value).getObjVal? key = value.getObjVal? key := by
  unfold commandPosition
  split
  · rfl
  · cases value with
    | obj fields =>
      simp only [getObjVal?_map]
      cases (Json.obj fields).getObjVal? key <;> simp [Except.map, other]
    | _ => rfl

/-- A change position that is not written as an integer reaches the command as null, and
an absent one stays absent. -/
theorem commandPosition_changepos (body : String) (value : Json)
    (other : positionInteger body = false) :
    (commandPosition body value).getObjVal? "changepos" =
      (value.getObjVal? "changepos").map fun _ => .null := by
  unfold commandPosition
  cases value with
  | obj fields =>
    simp only [other, Bool.false_eq_true, ↓reduceIte, getObjVal?_map]
    cases (Json.obj fields).getObjVal? "changepos" <;> simp [Except.map]
  | _ => simp [other, Json.getObjVal?, Except.map, throw, throwThe, MonadExceptOf.throw]

private theorem positionDigits_spec (negative : Bool) (cs rest : List Char) :
    positionDigits negative cs = some rest ↔ ∃ digits next tail,
      cs = digits ++ next :: tail ∧ digits ≠ [] ∧ (∀ c ∈ digits, JsonText.isDigit c = true) ∧
      next ∈ [' ', '\t', '\r', '\n', ',', '}'] ∧ (negative = true → digits ≠ ['0']) ∧
      rest = JsonText.skip (next :: tail) := by
  unfold positionDigits
  constructor
  · intro h
    dsimp only at h
    split at h
    · cases h
    · rename_i accepted
      cases dropped : cs.dropWhile JsonText.isDigit with
      | nil => simp [dropped] at h
      | cons next tail =>
        simp only [dropped] at h
        split at h
        · rename_i delimiter
          obtain ⟨split, all, _⟩ := (takeWhile_dropWhile_iff _ _ _ _ _).mp ⟨rfl, dropped⟩
          simp only [Bool.or_eq_true, List.isEmpty_iff, Bool.and_eq_true, beq_iff_eq,
            not_or, not_and] at accepted
          exact ⟨_, next, tail, split, accepted.1, all, by simpa using delimiter, accepted.2,
            (Option.some.inj h).symm⟩
        · cases h
  · rintro ⟨digits, next, tail, rfl, nonempty, all, delimiter, notZero, rfl⟩
    have stop : JsonText.isDigit next = false := by
      simp only [List.mem_cons, List.not_mem_nil, or_false] at delimiter
      rcases delimiter with rfl | rfl | rfl | rfl | rfl | rfl <;> decide
    obtain ⟨taken, dropped⟩ :=
      (takeWhile_dropWhile_iff JsonText.isDigit _ digits tail next).mpr ⟨rfl, all, stop⟩
    have accepted : (digits.isEmpty || (negative && digits == ['0'])) = false := by
      cases negative <;> simp_all
    simp only [taken, dropped, accepted, Bool.false_eq_true, ↓reduceIte]
    split
    · rfl
    · simp_all

/-- A change position counts as an integer only when written as digits, with an optional minus
sign, not `-0`, and followed by whitespace, a comma or a closing brace: never `1.0`, `1e0` or
`-0`, which Serde's `as_i64` refuses although `Lean.Json` reads them as integers. -/
theorem positionNumber_spec (cs rest : List Char) :
    positionNumber cs = some rest ↔ ∃ negative digits next tail,
      cs = (if negative then '-' :: digits else digits) ++ next :: tail ∧ digits ≠ [] ∧
      (∀ c ∈ digits, JsonText.isDigit c = true) ∧ next ∈ [' ', '\t', '\r', '\n', ',', '}'] ∧
      (negative = true → digits ≠ ['0']) ∧ rest = JsonText.skip (next :: tail) := by
  unfold positionNumber
  split
  · rename_i tail'
    rw [positionDigits_spec]
    constructor
    · rintro ⟨digits, next, tail, rfl, rest⟩
      exact ⟨true, digits, next, tail, rfl, rest⟩
    · rintro ⟨negative, digits, next, tail, shape, nonempty, all, rest⟩
      cases negative with
      | true =>
        simp only [↓reduceIte, List.cons_append, List.cons.injEq, true_and] at shape
        exact ⟨digits, next, tail, shape, nonempty, all, rest⟩
      | false =>
        obtain ⟨first, others, rfl⟩ := List.exists_cons_of_ne_nil nonempty
        simp only [Bool.false_eq_true, ↓reduceIte, List.cons_append, List.cons.injEq] at shape
        have := all first (by simp)
        rw [← shape.1] at this
        cases this
  · rename_i cs' notMinus
    rw [positionDigits_spec]
    constructor
    · rintro ⟨digits, next, tail, rfl, rest⟩
      exact ⟨false, digits, next, tail, rfl, rest⟩
    · rintro ⟨negative, digits, next, tail, shape, nonempty, all, rest⟩
      cases negative with
      | false => exact ⟨digits, next, tail, shape, nonempty, all, rest⟩
      | true =>
        simp only [↓reduceIte, List.cons_append] at shape
        exact absurd shape (notMinus _)

example : positionNumber "12,".toList = some [','] ∧ positionNumber "-1}".toList = some ['}'] := by
  decide
example : positionNumber "-0,".toList = none ∧ positionNumber "1.0,".toList = none ∧
    positionNumber "1e0,".toList = none ∧ positionNumber "1".toList = none := by decide

private def funded (position : String) : String :=
  "{\"result\":{\"psbt\":\"cHNidP8=\",\"fee\":0.00001,\"changepos\":" ++ position ++
    "},\"error\":null,\"id\":\"cyberkrill\"}\n"

example : positionInteger (funded "1") = true := by decide +kernel
example : positionInteger (funded "-1") = true := by decide +kernel
example : positionInteger (funded "1.0") = false := by decide +kernel
example : positionInteger (funded "1e0") = false := by decide +kernel
example : positionInteger (funded "-0") = false := by decide +kernel
example : positionInteger (funded "\"1\"") = false := by decide +kernel
example : positionInteger (funded "1" ++ "x") = false := by decide +kernel
example : positionInteger "{\"result\":{\"psbt\":\"cHNidP8=\"},\"error\":null}" = false := by
  decide +kernel
example : positionInteger "{\"result\":{\"changepos\":1,\"changepos\":1.0}}" = false := by
  decide +kernel

end Cyberkrill.CoreRpc
