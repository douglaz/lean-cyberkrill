/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpcProofs
import Cyberkrill.FiatProofs
import Cyberkrill.FrozenkrillProofs
import Cyberkrill.InvoiceJsonProofs
import Cyberkrill.MoveUtxosProofs

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. Definitions a
statement depends on are pinned too where weakening them would weaken it. -/

namespace Cyberkrill
open Bitcoin

/-! ## Coin selection, fee and output of `onchain-move-utxos` -/

example : @MoveUtxos.sum = fun values => (values.map (·.2.msat)).sum := rfl

example : @MoveUtxos.order = fun values maximum => match maximum with
    | none => values.toList
    | some _ => values.toList.mergeSort (fun a b => a.2.msat ≥ b.2.msat) := rfl

example : type_of% @MoveUtxos.order_perm = (∀ (values : Array (CoreRpc.Input × Amount))
    (cap : Option Amount), (MoveUtxos.order values cap).Perm values.toList) := rfl

example : type_of% @MoveUtxos.order_descending = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), (MoveUtxos.order values (some m)).Pairwise (fun a b => a.2.msat ≥ b.2.msat)) := rfl

example : type_of% @MoveUtxos.select_conserves = (∀ (values : Array (CoreRpc.Input × Amount))
    (cap : Option Amount), ∃ chosen rest, chosen.Sublist (MoveUtxos.order values cap) ∧
      (chosen ++ rest).Perm values.toList ∧
      MoveUtxos.select (MoveUtxos.order values cap) cap =
        ((chosen.map (·.1)).toArray, ⟨MoveUtxos.sum chosen⟩)) := rfl

example : type_of% @MoveUtxos.select_none_all = (∀ values : Array (CoreRpc.Input × Amount),
    MoveUtxos.select (MoveUtxos.order values none) none =
      (values.map (·.1), ⟨MoveUtxos.sum values.toList⟩)) := rfl

example : type_of% @MoveUtxos.select_some_threshold = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), ∃ n, n ≤ values.size ∧
      MoveUtxos.select (MoveUtxos.order values (some m)) (some m) =
        ((((MoveUtxos.order values (some m)).take n).map (·.1)).toArray,
          ⟨MoveUtxos.sum ((MoveUtxos.order values (some m)).take n)⟩) ∧
      (∀ k < n, MoveUtxos.sum ((MoveUtxos.order values (some m)).take k) < m.msat) ∧
      (n < values.size →
        m.msat ≤ MoveUtxos.sum ((MoveUtxos.order values (some m)).take n))) := rfl

example : type_of% @MoveUtxos.select_some_empty_iff = (∀ (values : Array (CoreRpc.Input × Amount))
    (m : Amount), (MoveUtxos.select (MoveUtxos.order values (some m)) (some m)).1 = #[] ↔
      values = #[] ∨ m.msat = 0) := rfl

example : type_of% @MoveUtxos.resolveFee_spec = (∀ (inputs : Nat) (feeRate fee : Option Amount)
    (a : Amount), MoveUtxos.resolveFee inputs feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee (Fee.estimateWeight inputs 1) rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000)) := rfl

example : type_of% @MoveUtxos.computeOutput_spec = (∀ total fee out : Amount,
    MoveUtxos.computeOutput total fee = .ok out ↔
      out.msat + fee.msat = total.msat ∧ 0 < out.msat) := rfl

/-! ## Fiat conversion -/

example : type_of% @Exact.round_spec = (∀ {a : Exact}, 0 < a.denominator →
    2 * a.round * a.denominator ≤ 2 * a.numerator + a.denominator ∧
      2 * a.numerator + a.denominator < 2 * (a.round + 1) * a.denominator) := rfl

example : type_of% @Exact.div_spec = (∀ {a b : Exact}, 0 < a.denominator → 0 < b.numerator →
    0 < (a.div b).denominator ∧ (a.div b).numerator * (a.denominator * b.numerator) =
      a.numerator * b.denominator * (a.div b).denominator) := rfl

example : @HalfUp = fun q n d => 2 * q * d ≤ 2 * n + d ∧ 2 * n + d < 2 * (q + 1) * d := rfl

example : (∀ r msat, Settles .millisat r msat = (msat = r)) ∧
    (∀ r msat, Settles .wholeSat r msat =
      ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r + 500 ∧ r + 500 < (s + 1) * 1000) ∧
    (∀ r msat, Settles .floorSat r msat =
      ∃ s, msat = 1000 * s ∧ s * 1000 ≤ r ∧ r < (s + 1) * 1000) :=
  ⟨fun _ _ => rfl, fun _ _ => rfl, fun _ _ => rfl⟩

example : type_of% @convertFiat_iff = (∀ (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision) (res : Amount),
    convertFiat fiat currency price prec = .ok res ↔
      currency = fiat.currency ∧ 0 < price.numerator ∧ 0 < price.denominator ∧
      0 < fiat.amount.denominator ∧ res.msat ≤ 18446744073709551615 ∧
      (fiat.amount.numerator ≠ 0 → 0 < res.msat) ∧
      ∃ r, r ≤ 18446744073709551615 ∧ Settles prec r res.msat ∧
        HalfUp r (fiat.amount.numerator * price.denominator * 100000000000)
          (fiat.amount.denominator * price.numerator)) := rfl

example : type_of% @convertFiat_zero_fiat = (∀ (fiat : FiatAmount) (price : Exact)
    (prec : FiatConversionPrecision), fiat.amount.numerator = 0 → 0 < fiat.amount.denominator →
    0 < price.numerator → 0 < price.denominator →
      convertFiat fiat fiat.currency price prec = .ok ⟨0⟩) := rfl

/-! ## The frozenkrill export of `onchain-list-utxos --wallet-file` -/

namespace Frozenkrill
open Lean JsonText

example : type_of% @u32_spec = (∀ (j : Json) (n : Nat),
    u32 j = .ok n ↔ j.getNat? = .ok n ∧ n ≤ 4294967295) := rfl

example : type_of% @singlesig_spec = (∀ (value : String) (single : Bool),
    singlesig value = .ok single ↔
      (single = true ∧ value.toLower = "singlesig") ∨
      (single = false ∧ value.toLower ≠ "singlesig" ∧ ∃ m n a b,
        firstMultisig value.toLower.toList = some (m, n) ∧ m.toNat? = some a ∧
        n.toNat? = some b ∧ 0 < a ∧ a ≤ b ∧ b ≤ 15)) := rfl

example : type_of% @parseSyntax_consumes = (∀ {cs : List Char} {value : Syntax}
    {rest : Rest (skip cs).length}, parseSyntax cs = some (value, rest) →
      rest.1.length < (skip cs).length) := rfl

example : type_of% @checkObject_spec = (∀ (value : Syntax) (known : List String)
    (fields : List (String × Syntax)), checkObject value known = .ok fields ↔
      value = .object fields true ∧
      ((fields.map (·.1)).filter (known.contains ·)).Nodup ∧
      ∀ field ∈ fields, field.1 ∈ known → validAtom field.2 = true) := rfl

example : type_of% @checkSyntax_spec = (∀ (text : String) (single : Bool),
    checkSyntax text single = .ok () ↔ ∃ root rest fields,
      parseSyntax text.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      checkObject root (known single) = .ok fields ∧
      ∀ key values, (key, JsonText.Syntax.array values) ∈ fields →
        key = "receiving_addresses" ∨ key = "change_addresses" →
        ∀ item ∈ values, addressSyntax item = true) := rfl

example : type_of% @parse_rejects_wrong_wallet = (∀ (text : String) (j : Json),
    Json.parse (String.ofList (schemaNumbers text.toList)) = .ok j →
    string j "wallet" ≠ .ok "frozenkrill" → ∃ e, parse text = .error e) := rfl

end Frozenkrill

/-! ## The invoice file of `ln-encode-invoice` and the invite file of `fm-encode-invite` -/

namespace InvoiceJson
open Lean JsonText

example : invoiceNumbers =
    ["amount_msats", "timestamp_millis", "expiry_seconds", "min_final_cltv_expiry"] := rfl

example : type_of% @parseSyntax_consumes = (∀ {cs : List Char} {value : Syntax}
    {rest : Rest (skip cs).length}, parseSyntax cs = some (value, rest) →
      rest.1.length < (skip cs).length) := rfl

example : type_of% @digits_spec = (∀ literal : List Char,
    digits literal = true ↔ literal ≠ [] ∧ ∀ c ∈ literal, '0' ≤ c ∧ c ≤ '9') := rfl

example : type_of% @structFields_spec = (∀ (value : Syntax) (known : List String)
    (fields : List (String × Syntax)), structFields value known = .ok fields ↔
      value = .object fields true ∨
      ∃ values, value = .array values ∧ values.length = known.length ∧
        fields = known.zip values) := rfl

example : type_of% @checkObject_spec = (∀ (value : Syntax) (known numbers : List String)
    (fields : List (String × Syntax)), checkObject value known numbers = .ok fields ↔
      structFields value known = .ok fields ∧
      ((fields.map (·.1)).filter (known.contains ·)).Nodup ∧
      ∀ field ∈ fields, fieldValid known numbers field = true) := rfl

example : type_of% @fieldValid_number = (∀ {known numbers : List String} {key : String}
    {literal : List Char}, fieldValid known numbers (key, .atom (.number, literal)) = true →
      key ∈ numbers → digits literal = true) := rfl

example : type_of% @validateSyntax_spec = (∀ input : String,
    validateSyntax input = .ok () ↔ ∃ root rest fields,
      parseSyntax input.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      checkObject root invoiceFields invoiceNumbers = .ok fields ∧
      ∀ field ∈ fields, invoiceField field = true) := rfl

example : type_of% @validateInviteSyntax_spec = (∀ input : String,
    validateInviteSyntax input = .ok () ↔ ∃ root rest fields,
      parseSyntax input.toList = some (root, rest) ∧ skip rest.1 = [] ∧
      structFields root inviteFields = .ok fields ∧
      ((fields.map (·.1)).filter (inviteFields.contains ·)).Nodup ∧
      ∀ field ∈ fields, inviteField field = true) := rfl

example : type_of% @structObject_spec = (∀ (value : Json) (fields : List String) (result : Json),
    structObject value fields = .ok result ↔
      (∃ members, value = .obj members ∧ result = value) ∨
      (∃ values, value = .arr values ∧ values.size = fields.length ∧
        result = Json.mkObj (fields.zip values.toList))) := rfl

example : type_of% @enumName_spec = (∀ (value : Json) (name : String),
    enumName value = .ok name ↔
      value = .str name ∨
        ∃ members, value = .obj members ∧ members.toList = [(name, .null)]) := rfl

end InvoiceJson

/-! ## Core's JSON-RPC: the cookie, the request body, the response and its amounts -/

namespace CoreRpc
open Lean

example : type_of% @decodeResponse_spec = (∀ (response : HttpCurl.Response) (result : Json),
    decodeResponse response = .ok result ↔
      (200 ≤ response.status ∧ response.status < 300) ∧ ∃ body value members,
        String.fromUTF8? response.body = some body ∧ Json.parse body = .ok value ∧
        value = .obj members ∧
        (∀ error, value.getObjVal? "error" = .ok error → error = .null) ∧
        value.getObjVal? "result" = .ok result) := rfl

example : type_of% @decodeResponse_http = (∀ response : HttpCurl.Response,
    ¬(200 ≤ response.status ∧ response.status < 300) →
      decodeResponse response = .error (.http response.status)) := rfl

example : type_of% @decodeResponse_malformed = (∀ response : HttpCurl.Response,
    200 ≤ response.status ∧ response.status < 300 →
    (∀ body value, String.fromUTF8? response.body = some body → Json.parse body ≠ .ok value) →
      decodeResponse response = .error .malformed) := rfl

example : type_of% @decodeResponse_parsed = (∀ (response : HttpCurl.Response) (body : String)
    (value : Json), 200 ≤ response.status ∧ response.status < 300 →
    String.fromUTF8? response.body = some body → Json.parse body = .ok value →
      decodeResponse response = decodeValue value) := rfl

example : type_of% @decodeValue_malformed = (∀ value : Json,
    (∀ members, value ≠ .obj members) → decodeValue value = .error .malformed) := rfl

example : type_of% @decodeValue_rpc = (∀ value error : Json,
    value.getObjVal? "error" = .ok error → error ≠ .null →
      decodeValue value = .error (.rpc (error.getObjValAs? Int "code").toOption)) := rfl

example : type_of% @decodeValue_missingResult = (∀ (value : Json)
    (members : Std.TreeMap.Raw String Json compare), value = .obj members →
    (∀ error, value.getObjVal? "error" = .ok error → error = .null) →
    (∀ result, value.getObjVal? "result" ≠ .ok result) →
      decodeValue value = .error .missingResult) := rfl

example : type_of% @amount_spec = (∀ (value : Json) (a : Amount),
    amount value = .ok a ↔
      ∃ n, value = .num n ∧ (a.msat : Int) * 10 ^ n.exponent = n.mantissa * 10 ^ 11) := rfl

example : type_of% @amount_refused = (∀ value : Json,
    (∀ a, amount value ≠ .ok a) → amount value = .error .invalidAmount) := rfl

example : type_of% @amount_amountJson_roundtrip =
    (∀ a : Amount, amount (amountJson a) = .ok a) := rfl

example : type_of% @parseCookie_spec = (∀ cookie user password : String,
    parseCookie cookie = some (user, password) ↔
      ∃ name secret, cookieTrim cookie = name ++ ':' :: secret ∧ ':' ∉ name ∧
        user = String.ofList name ∧ password = String.ofList secret) := rfl

example : type_of% @parseCookie_none = (∀ cookie : String,
    parseCookie cookie = none ↔ ':' ∉ cookieTrim cookie) := rfl

example : type_of% @wireJson_num = (∀ n : JsonNumber,
    wireJson (.num n) = if n.mantissa = 0 then .num 0 else .num n) := rfl

example : type_of% @wireJson_arr = (∀ values : Array Json,
    wireJson (.arr values) = .arr (values.map wireJson)) := rfl

example : type_of% @wireJson_getObjVal? = (∀ (value : Json) (key : String),
    (wireJson value).getObjVal? key = (value.getObjVal? key).map wireJson) := rfl

example : type_of% @commandPosition_preserves_other_fields = (∀ (body : String) (value : Json)
    (key : String), key ≠ "changepos" →
      (commandPosition body value).getObjVal? key = value.getObjVal? key) := rfl

example : type_of% @commandPosition_changepos = (∀ (body : String) (value : Json),
    positionInteger body = false →
      (commandPosition body value).getObjVal? "changepos" =
        (value.getObjVal? "changepos").map fun _ => .null) := rfl

example : type_of% @positionNumber_spec = (∀ cs rest : List Char,
    positionNumber cs = some rest ↔ ∃ negative digits next tail,
      cs = (if negative then '-' :: digits else digits) ++ next :: tail ∧ digits ≠ [] ∧
      (∀ c ∈ digits, JsonText.isDigit c = true) ∧ next ∈ [' ', '\t', '\r', '\n', ',', '}'] ∧
      (negative = true → digits ≠ ['0']) ∧ rest = JsonText.skip (next :: tail)) := rfl

end CoreRpc
