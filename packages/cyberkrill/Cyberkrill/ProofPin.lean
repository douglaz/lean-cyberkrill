/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpcProofs
import Cyberkrill.DcaReportProofs
import Cyberkrill.FiatProofs
import Cyberkrill.FrozenkrillProofs
import Cyberkrill.GenerateInvoiceProofs
import Cyberkrill.InvoiceJsonProofs
import Cyberkrill.MoveUtxosProofs
import Cyberkrill.TimeoutProofs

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

example : type_of% @MoveUtxos.accept_conserves = (∀ {values : Array (CoreRpc.Input × Amount)}
    {maximum feeRate fee : Option Amount} {p : MoveUtxos.Plan} {net : Option Address.Network}
    {destination : String} {allow : Bool} {psbt : String} {result : PsbtCommands.Result},
    MoveUtxos.plan values maximum feeRate fee = .ok p →
    MoveUtxos.accept net destination allow p psbt = .ok result →
    ∃ tx fields chosen rest, PsbtCli.inspect psbt = .ok (tx, fields) ∧ result.psbt = psbt ∧
      chosen.Sublist (MoveUtxos.order values maximum) ∧ (chosen ++ rest).Perm values.toList ∧
      chosen.map (fun entry => PsbtCommands.outpoint entry.1) = (Psbt.outpoints tx).map some ∧
      (Psbt.outpoints tx).Nodup ∧ tx.outputs.size = 1 ∧
      (Psbt.totalOut tx + result.feeSats) * 1000 = MoveUtxos.sum chosen) := rfl

/-! ## The invoice `ln-generate-invoice` hands on -/

example : type_of% @GenerateInvoice.verifyInvoice_spec = (∀ (amount : Amount) (metadata : String)
    (parts : Lightning.Bolt11.Parts), GenerateInvoice.verifyInvoice amount metadata parts = true ↔
      parts.hrp.amount = some amount ∧
        parts.description = some (.inr (Sha256.sha256String metadata).bytes)) := rfl

example : type_of% @GenerateInvoice.accepted_verified = (∀ {address : String} {amount : Amount}
    {comment : Option String} {pay : Lightning.LnurlPayRequest} {response answer : Lean.Json},
    GenerateInvoice.accepted address amount comment pay response = .ok answer →
    ∃ reply invoice, Lightning.LnurlPayCallback.fromJson response = .ok reply ∧
      LightningCli.parseInvoice reply.pr = .ok invoice ∧
      GenerateInvoice.verifyInvoice amount pay.metadata invoice.toParts = true) := rfl

/-! ## Fiat conversion -/

example : type_of% @Exact.round_spec = (∀ {a : Exact}, 0 < a.denominator →
    2 * a.round * a.denominator ≤ 2 * a.numerator + a.denominator ∧
      2 * a.numerator + a.denominator < 2 * (a.round + 1) * a.denominator) := rfl

example : type_of% @Exact.div_spec = (∀ {a b : Exact}, 0 < a.denominator → 0 < b.numerator →
    0 < (a.div b).denominator ∧ (a.div b).numerator * (a.denominator * b.numerator) =
      a.numerator * b.denominator * (a.div b).denominator) := rfl

example : @HalfUp = fun q n d => 2 * q * d ≤ 2 * n + d ∧ 2 * n + d < 2 * (q + 1) * d := rfl

example : @Floor = fun q n d => q * d ≤ n ∧ n < (q + 1) * d := rfl

example : (∀ n d msat, Settles .millisat n d msat = HalfUp msat n d) ∧
    (∀ n d msat, Settles .wholeSat n d msat = ∃ s, msat = 1000 * s ∧ HalfUp s n (1000 * d)) ∧
    (∀ n d msat, Settles .floorSat n d msat = ∃ s, msat = 1000 * s ∧ Floor s n (1000 * d)) :=
  ⟨fun _ _ _ => rfl, fun _ _ _ => rfl, fun _ _ _ => rfl⟩

example : type_of% @convertFiat_iff = (∀ (fiat : FiatAmount) (currency : String) (price : Exact)
    (prec : FiatConversionPrecision) (res : Amount),
    convertFiat fiat currency price prec = .ok res ↔
      currency = fiat.currency ∧ 0 < price.numerator ∧ 0 < price.denominator ∧
      0 < fiat.amount.denominator ∧ res.msat ≤ 18446744073709551615 ∧
      (fiat.amount.numerator ≠ 0 → 0 < res.msat) ∧
      Settles prec (fiat.amount.numerator * price.denominator * 100000000000)
        (fiat.amount.denominator * price.numerator) res.msat ∧
      ∃ r, r ≤ 18446744073709551615 ∧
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
        firstMultisig value.toLower.toList = some (m, n) ∧ digitsNat m = some a ∧
        digitsNat n = some b ∧ 0 < a ∧ a ≤ b ∧ b ≤ 15)) := rfl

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

example : type_of% @parseValue_ok = (∀ (text : String) (j : Json) (w : Wallet),
    parseValue text j = .ok w →
      string j "wallet" = .ok "frozenkrill" ∧ ∃ sigtype single,
        string j "sigtype" = .ok sigtype ∧ singlesig sigtype = .ok single ∧
        checkSyntax text single = .ok () ∧
        (∃ version n, required j "version" = .ok version ∧ u32 version = .ok n) ∧
        string j (if single then "singlesig_receiving_output_descriptor"
          else "receiving_output_descriptor") = .ok w.receiving ∧
        string j (if single then "singlesig_change_output_descriptor"
          else "change_output_descriptor") = .ok w.change) := rfl

example : type_of% @parseValue_rejects_wrong_wallet = (∀ (text : String) (j : Json),
    string j "wallet" ≠ .ok "frozenkrill" → ∃ e, parseValue text j = .error e) := rfl

end Frozenkrill

/-! ## The invoice file of `ln-encode-invoice` and the invite file of `fm-encode-invite` -/

namespace InvoiceJson
open Lean JsonText

example : invoiceNumbers =
    ["amount_msats", "timestamp_millis", "expiry_seconds", "min_final_cltv_expiry"] := rfl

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

example : type_of% @decodeValue_spec = (∀ value result : Json,
    decodeValue value = .ok result ↔ ∃ members, value = .obj members ∧
      (∀ error, value.getObjVal? "error" = .ok error → error = .null) ∧
      value.getObjVal? "result" = .ok result) := rfl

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

/-! ## Time limits chosen on the command line -/

namespace TimeoutFlags

example : @scale = fun suffix => match suffix with
    | [] | ['s'] => some 1000
    | ['m', 's'] => some 1
    | _ => none := rfl

example : @decimal = fun digits =>
    digits.foldl (fun n c => 10 * n + (c.toNat - '0'.toNat)) 0 := rfl

example : type_of% @parseTimeoutMs_spec = (∀ (text : String) (ms : Nat),
    parseTimeoutMs text = .ok ms ↔ ∃ digits suffix unit,
      text.toList = digits ++ suffix ∧ digits ≠ [] ∧ (∀ c ∈ digits, c.isDigit = true) ∧
      scale suffix = some unit ∧ ms = decimal digits * unit ∧ 1 ≤ ms ∧ ms ≤ 3600000) := rfl

example : type_of% @parseTimeoutMs_refused = (∀ text : String,
    (∀ ms, parseTimeoutMs text ≠ .ok ms) → parseTimeoutMs text = .error invalid) := rfl

example : type_of% @parseTimeoutMs_client = (∀ {text : String} {ms : Nat},
    parseTimeoutMs text = .ok ms → ms.toUInt32.toNat = ms ∧ ms.toUInt32 ≠ 0) := rfl

end TimeoutFlags

/-! ## Limits on service JSON -/

namespace JsonBounds
open Lean

example : @numberBounded = fun token =>
    decide (token.length ≤ 2048) && decide (((coefficient token).filter Char.isDigit).length ≤ 1024) &&
      decide ((exponentDigits token).length ≤ 4) && decide (decimal (exponentDigits token) ≤ 1024) := rfl

example : @finite = fun n => decide (n.mantissa.natAbs < overflow * 10 ^ n.exponent) := rfl

set_option exponentiation.threshold 1024 in
example : @overflow = 2 ^ 1024 - 2 ^ 970 := rfl

example : type_of% @step_depth = (∀ {mode mode' : Mode} {depth depth' : Nat} {c : Char},
    step mode depth c = some (mode', depth') → depth < 128 → depth' < 128) := rfl

example : type_of% @bounded_depth = (∀ {text : String} {front rest : List Char},
    bounded text = true → text.toList = front ++ rest →
      ∃ mode depth, run .value 0 front = some (mode, depth) ∧ depth < 128) := rfl

example : type_of% @bounded_number = (∀ {text : String} {front rest token : List Char}
    {depth : Nat} {c : Char}, bounded text = true → text.toList = front ++ c :: rest →
      run .value 0 front = some (.number token, depth) → numberChar c = false →
      numberBounded token.reverse = true) := rfl

example : type_of% @bounded_last_number = (∀ {text : String} {token : List Char} {depth : Nat},
    bounded text = true → run .value 0 text.toList = some (.number token, depth) →
      numberBounded token.reverse = true) := rfl

example : type_of% @parse_spec = (∀ (bytes : ByteArray) (value : Json),
    parse bytes = .ok value ↔ bytes.size ≤ 1048576 ∧ ∃ text, String.fromUTF8? bytes = some text ∧
      bounded text = true ∧ Json.parse text = .ok value ∧ finiteNumbers value = true) := rfl

end JsonBounds

/-! ## The figures of `onchain-dca-report` -/

namespace DcaReport
open Lean

example : @ofNumber = fun n => (n.mantissa : Rat) / ((10 ^ n.exponent : Nat) : Rat) := rfl

example : @total = fun values => values.foldr (· + ·) 0 := rfl

example : @Utxo.cost = fun utxo => utxo.price.map (utxo.amount * ·) := rfl

example : @covered = fun utxos => total ((utxos.filter (·.price.isSome)).map (·.amount)) := rfl

example : @totalInvested = fun utxos => total (utxos.map fun utxo => utxo.cost.getD 0) := rfl

example : @gain = fun current utxo => utxo.amount * current - utxo.cost.getD 0 := rfl

example : type_of% @ofNumber_exact = (∀ n : JsonNumber,
    ofNumber n * ((10 ^ n.exponent : Nat) : Rat) = (n.mantissa : Rat)) := rfl

example : type_of% @number?_spec = (∀ (value : Json) (r : Rat),
    number? value = some r ↔
      ∃ n, value = .num n ∧ JsonBounds.finite n = true ∧ r = ofNumber n) := rfl

example : type_of% @ofNumber_finite = (∀ n : JsonNumber, JsonBounds.finite n = true →
    -(JsonBounds.overflow : Rat) < ofNumber n ∧ ofNumber n < (JsonBounds.overflow : Rat)) := rfl

example : type_of% @metrics_profit = (∀ (utxos : List Utxo) (current : Rat),
    (metrics utxos current).unrealizedProfit =
      (metrics utxos current).currentValue - (metrics utxos current).totalInvested) := rfl

example : type_of% @metrics_totals = (∀ (utxos : List Utxo) (current : Rat),
    (metrics utxos current).totalBtc = total (utxos.map (·.amount)) ∧
    (metrics utxos current).totalInvested = total (utxos.map fun utxo => utxo.cost.getD 0) ∧
    (metrics utxos current).currentValue = total (utxos.map (·.amount)) * current ∧
    (metrics utxos current).currentPrice = current) := rfl

example : type_of% @metrics_profit_sum = (∀ (utxos : List Utxo) (current : Rat),
    (metrics utxos current).unrealizedProfit = total (utxos.map (gain current))) := rfl

example : type_of% @metrics_average = (∀ (utxos : List Utxo) (current : Rat),
    (0 < covered utxos →
      (metrics utxos current).averageCost * covered utxos = totalInvested utxos) ∧
    (¬ 0 < covered utxos → (metrics utxos current).averageCost = 0)) := rfl

example : type_of% @metrics_percentage = (∀ (utxos : List Utxo) (current : Rat),
    (0 < totalInvested utxos →
      (metrics utxos current).profitPercentage * totalInvested utxos =
        (metrics utxos current).unrealizedProfit * 100) ∧
    (¬ 0 < totalInvested utxos → (metrics utxos current).profitPercentage = 0)) := rfl

example : type_of% @metrics_unpriced = (∀ (utxos : List Utxo) (current : Rat),
    (∀ utxo ∈ utxos, utxo.price = none) →
      (metrics utxos current).totalInvested = 0 ∧ (metrics utxos current).averageCost = 0 ∧
      (metrics utxos current).profitPercentage = 0 ∧
      (metrics utxos current).unrealizedProfit = (metrics utxos current).currentValue) := rfl

example : type_of% @cachedPrice_key = (∀ (expectedDate expectedCurrency : String)
    (bytes : ByteArray) (price : Rat),
    cachedPrice expectedDate expectedCurrency bytes = .ok price →
      ∃ value date currency,
        JsonBounds.parse bytes = .ok value ∧
        (value.getObjValAs? String "date").toOption = some date ∧
        date = expectedDate ∧
        (value.getObjValAs? String "currency").toOption = some currency ∧
        currency.toLower = expectedCurrency.toLower ∧
        (value.getObjVal? "price").toOption.bind number? = some price) := rfl

example : type_of% @encodeCache_valid = (∀ (currency date : String) (price : Rat)
    (bytes : ByteArray),
    encodeCache currency date price = some bytes →
      ∃ cached, cachedPrice date currency bytes = .ok cached) := rfl

example : type_of% @scanResult_spec = (∀ (scan : Json) (tip : String) (entries : Array Json),
    scanResult scan = .ok (tip, entries) ↔
      (scan.getObjValAs? Bool "success").toOption = some true ∧
      (scan.getObjValAs? String "bestblock").toOption = some tip ∧
      (scan.getObjValAs? (Array Json) "unspents").toOption = some entries) := rfl

example : type_of% @mergeScans_same_tip = (∀ (tip : String) (first : Array Json)
    (rest : List (String × Array Json)) (merged : Array Json),
    mergeScans ((tip, first) :: rest) = .ok merged → ∀ p ∈ rest, p.1 = tip) := rfl

end DcaReport
