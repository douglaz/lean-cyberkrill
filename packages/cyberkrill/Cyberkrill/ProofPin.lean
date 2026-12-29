/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpcProofs
import Cyberkrill.DcaReportProofs
import Cyberkrill.DescriptorProofs
import Cyberkrill.FiatProofs
import Cyberkrill.FrozenkrillProofs
import Cyberkrill.Invite
import Cyberkrill.Ecash
import Cyberkrill.GenerateInvoiceProofs
import Cyberkrill.InvoiceJsonProofs
import Cyberkrill.MoveUtxosProofs
import Cyberkrill.TimeoutProofs
import Cyberkrill.FetchConfigProofs
import Cyberkrill.PriceFeedProofs
import Cyberkrill.PsbtCommandsProofs
import Cyberkrill.AugurProofs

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

example : type_of% @MoveUtxos.resolveFee_spec = (∀ (weight : Nat) (feeRate fee : Option Amount)
    (a : Amount), MoveUtxos.resolveFee weight feeRate fee = .ok a ↔
      (∃ rate, feeRate = some rate ∧ fee = none ∧
        a = Fee.estimateFee weight rate) ∨
      (∃ given s, feeRate = none ∧ fee = some given ∧ a = Amount.ofSats s ∧
        s * 1000 ≤ given.msat ∧ given.msat < (s + 1) * 1000)) := rfl

example : type_of% @MoveUtxos.computeOutput_spec = (∀ total fee out : Amount,
    MoveUtxos.computeOutput total fee = .ok out ↔
      out.msat + fee.msat = total.msat ∧ 0 < out.msat) := rfl

example : type_of% @PsbtCommands.spentOutput_spec = (∀ {bytes : ByteArray} {input : CoreRpc.Input}
    {output : TxOutput}, PsbtCommands.spentOutput bytes input = some output →
    ∃ previous point, parseTransaction bytes = .ok previous ∧
      PsbtCommands.outpoint input = some point ∧
      Sha256.sha256d (serializeTransaction previous.transaction) = point.txid ∧
      previous.transaction.outputs[point.index.toNat]? = some output) := rfl

example : type_of% @MoveUtxos.readPrevout_spec = (∀ (reply : PsbtCommands.InputReply)
    (amount : Amount) (script : ByteArray),
    (∃ address, MoveUtxos.readPrevout reply = .ok (amount, ⟨script, address⟩)) ↔ match reply with
      | .txout unspent => PsbtCommands.inputReplyAmount reply = .ok amount ∧
          PsbtCommands.hexField (MoveUtxos.scriptField unspent) = some script
      | .rawTx raw input => ∃ bytes output, PsbtCommands.hexField raw = some bytes ∧
          PsbtCommands.spentOutput bytes input = some output ∧
          amount = Amount.ofSats output.amount.toNat ∧ script = output.scriptPubKey) := rfl

example : type_of% @MoveUtxos.accept_conserves = (∀ {values : Array (CoreRpc.Input × Amount)}
    {maximum feeRate fee : Option Amount} {selection : Array CoreRpc.Input × Amount}
    {weight : Nat} {p : MoveUtxos.Plan} {net : Option Address.Network}
    {destination : String} {allow : Bool} {psbt : String} {result : MoveUtxos.Result},
    MoveUtxos.choose values maximum = .ok selection →
    MoveUtxos.plan selection weight feeRate fee = .ok p →
    MoveUtxos.accept net destination allow p psbt = .ok result →
    ∃ tx fields chosen rest, PsbtCli.inspect psbt = .ok (tx, fields) ∧ result.psbt = psbt ∧
      PsbtCommands.SignsAll fields ∧
      tx.locktime = 0 ∧ (∀ input ∈ tx.inputs.toList, input.sequence = 0xffffffff) ∧
      chosen.Sublist (MoveUtxos.order values maximum) ∧ (chosen ++ rest).Perm values.toList ∧
      (∀ entry ∈ chosen, entry.2.msat % 1000 = 0) ∧
      chosen.map (fun entry => PsbtCommands.outpoint entry.1) = (Psbt.outpoints tx).map some ∧
      (Psbt.outpoints tx).Nodup ∧ tx.outputs.size = 1 ∧
      (Psbt.totalOut tx + result.feeSats) * 1000 = MoveUtxos.sum chosen ∧
      result.outputSats = Psbt.totalOut tx ∧ result.selectedSats * 1000 = MoveUtxos.sum chosen) := rfl

/-! ## The invoice `ln-generate-invoice` hands on -/

example : type_of% @GenerateInvoice.verifyInvoice_spec = (∀ (now : Nat) (amount : Amount) (metadata : String)
    (parts : Lightning.Bolt11.Parts), GenerateInvoice.verifyInvoice now amount metadata parts = true ↔
      now < parts.timestamp + parts.expiry.toNat + GenerateInvoice.clockSlack ∧
        parts.hrp.amount = some amount ∧
        parts.description = some (.inr (Sha256.sha256String metadata).bytes)) := rfl

example : type_of% @GenerateInvoice.staysSecure_spec = (∀ (secured : Bool) (url : String) (now : Bool),
    GenerateInvoice.staysSecure secured url = .ok now ↔ ∃ parts,
      Lightning.Lnurl.parseUrl (GenerateInvoice.beforeQuery url) = .ok parts ∧
      (parts.scheme = "https" ∧ now = true ∨
        parts.scheme ≠ "https" ∧ secured = false ∧ now = false)) := rfl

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

/-! ## Ecash in the name of the file `fm-decode-ecash` writes -/

example : @EcashCli.normalized = fun text =>
    (text.toList.filter (!FedimintInvite.whiteSpace ·)).map fun c =>
      if c = '-' then '+' else if c = '_' then '/' else if c = '\u212a' then 'k' else c.toLower := rfl

example : type_of% @EcashCli.sharesRun_iff = (∀ (path input : String),
    EcashCli.sharesRun path input = true ↔ ∃ run : List Char, run.length = 16 ∧
      run <:+: EcashCli.normalized path ∧ run <:+: EcashCli.normalized input) := rfl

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

/-! ## The branches of a multipath descriptor -/

namespace Descriptor

example : @Plain = fun text => ∀ c ∈ text, c ≠ '<' ∧ c ≠ '>' := rfl

example : @Parts.written = fun parts => parts.head ++ parts.selectors.flatMap fun (elements, text) =>
    '<' :: [';'].intercalate elements ++ '>' :: text := rfl

example : @Parts.branch = fun parts i => parts.head ++ parts.selectors.flatMap fun (elements, text) =>
    elements.getD i [] ++ text := rfl

example : @body = fun descriptor => descriptor.toList.takeWhile (· != '#') := rfl

example (descriptor : String) (parts : Parts) (count : Nat) : Reads descriptor parts count ↔
    parts.written = body descriptor ∧ parts.selectors ≠ [] ∧ 2 ≤ count ∧
      (Plain parts.head ∧ ∀ selector ∈ parts.selectors, Plain selector.2) ∧
      ∀ selector ∈ parts.selectors,
        selector.1.length = count ∧ ∀ element ∈ selector.1, pathNumber element = true :=
  ⟨fun ⟨a, b, c, d, e⟩ => ⟨a, b, c, d, e⟩, fun ⟨a, b, c, d, e⟩ => ⟨a, b, c, d, e⟩⟩

example : type_of% @branches_spec = (∀ (descriptor : String) (result : Array String),
    branches descriptor = .ok result ↔
      (Plain (body descriptor) ∧ result = #[descriptor]) ∨
      ∃ parts count, Reads descriptor parts count ∧
        result = ((List.range count).map fun i => String.ofList (parts.branch i)).toArray) := rfl

example : type_of% @branch_plain = (∀ {descriptor : String} {parts : Parts} {count i : Nat}
    (_reads : Reads descriptor parts count) (_inRange : i < count), Plain (parts.branch i)) := rfl

example : type_of% @changeBranch_spec = (∀ (descriptor change : String),
    changeBranch descriptor = .ok (some change) ↔
      ∃ parts, Reads descriptor parts 2 ∧ change = String.ofList (parts.branch 1)) := rfl

example : type_of% @changeBranch_none = (∀ (descriptor : String),
    changeBranch descriptor = .ok none ↔ Plain (body descriptor)) := rfl

end Descriptor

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
      decodeValue value = .error (.rpc (error.getObjValAs? Int "code").toOption
        (error.getObjValAs? String "message").toOption)) := rfl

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

example : decimal [] = 0 := rfl

example (digits : List Char) (c : Char) :
    decimal (digits ++ [c]) + min c.toNat '0'.toNat = 10 * decimal digits + c.toNat := by
  simp only [decimal, List.foldl_append, List.foldl_cons, List.foldl_nil]
  omega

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
example : overflow + 2 ^ 970 = 2 ^ 1024 := rfl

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

example : @unpriced = fun utxos => utxos.filter (·.price.isNone) := rfl

example : @gain = fun current utxo => utxo.cost.map (utxo.amount * current - ·) := rfl

example : type_of% @ofNumber_exact = (∀ n : JsonNumber,
    ofNumber n * ((10 ^ n.exponent : Nat) : Rat) = (n.mantissa : Rat)) := rfl

example : type_of% @number?_spec = (∀ (value : Json) (r : Rat),
    number? value = some r ↔
      ∃ n, value = .num n ∧ JsonBounds.finite n = true ∧ r = ofNumber n) := rfl

example : type_of% @ofNumber_finite = (∀ n : JsonNumber, JsonBounds.finite n = true →
    -(JsonBounds.overflow : Rat) < ofNumber n ∧ ofNumber n < (JsonBounds.overflow : Rat)) := rfl

example : type_of% @metrics_totals = (∀ (utxos : List Utxo) (current : Rat),
    (metrics utxos current).totalBtc = total (utxos.map (·.amount)) ∧
    (metrics utxos current).totalInvested = total (utxos.map fun utxo => utxo.cost.getD 0) ∧
    (metrics utxos current).currentValue = total (utxos.map (·.amount)) * current ∧
    (metrics utxos current).currentPrice = current) := rfl

example : type_of% @metrics_profit_sum = (∀ (utxos : List Utxo) (current : Rat),
    (metrics utxos current).unrealizedProfit = total (utxos.filterMap (gain current))) := rfl

example : type_of% @metrics_unpriced_part = (∀ (utxos : List Utxo) (current : Rat),
    covered utxos + (metrics utxos current).unpricedBtc = (metrics utxos current).totalBtc ∧
    (metrics utxos current).unpricedCount = utxos.countP (·.price.isNone)) := rfl

example : type_of% @metrics_ignores_unpriced = (∀ (front rest : List Utxo) (utxo : Utxo)
    (current : Rat), utxo.price = none →
      (metrics (front ++ utxo :: rest) current).unrealizedProfit =
        (metrics (front ++ rest) current).unrealizedProfit ∧
      (metrics (front ++ utxo :: rest) current).profitPercentage =
        (metrics (front ++ rest) current).profitPercentage) := rfl

example : type_of% @metrics_all_priced = (∀ (utxos : List Utxo) (current : Rat),
    (∀ utxo ∈ utxos, utxo.price.isSome) →
      (metrics utxos current).unrealizedProfit =
        (metrics utxos current).currentValue - (metrics utxos current).totalInvested ∧
      (metrics utxos current).unpricedCount = 0 ∧ (metrics utxos current).unpricedBtc = 0) := rfl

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
      (metrics utxos current).unrealizedProfit = 0) := rfl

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
      ∃ cached, cachedPrice date currency bytes = .ok cached ∧
        (price - cached).num.natAbs * 10 ^ 24 ≤ (price - cached).den) := rfl

example : type_of% @scanResult_spec = (∀ (scan : Json) (tip : String) (entries : Array Json),
    scanResult scan = .ok (tip, entries) ↔
      (scan.getObjValAs? Bool "success").toOption = some true ∧
      (scan.getObjValAs? String "bestblock").toOption = some tip ∧
      (scan.getObjValAs? (Array Json) "unspents").toOption = some entries) := rfl

example : type_of% @mergeScans_same_tip = (∀ (tip : String) (first : Array Json)
    (rest : List (String × Array Json)) (merged : Array Json),
    mergeScans ((tip, first) :: rest) = .ok merged → ∀ p ∈ rest, p.1 = tip) := rfl

end DcaReport

namespace Augur

example : type_of% @accept_rounds_up = (∀ {answer : Answer} {request : Request} {now : Int}
    {expected : String} {quote : Quote}, accept answer request now expected = .ok quote →
    ∃ decimal, rateDecimal quote.serverRate = some decimal ∧
      decimal.coefficient * 10 ^ decimal.power.toNat ≤ quote.rate.msat * 10 ^ (-decimal.power).toNat ∧
      quote.rate.msat * 10 ^ (-decimal.power).toNat <
        decimal.coefficient * 10 ^ decimal.power.toNat + 10 ^ (-decimal.power).toNat) := rfl

example {answer : Answer} {request : Request} {now : Int} {expected : String} {quote : Quote}
    (ok : accept answer request now expected = .ok quote) :
    ∃ decimal, rateDecimal quote.serverRate = some decimal ∧
      ∀ rate : Nat, (decimal.numerator ≤ rate * decimal.denominator ∧
        rate * decimal.denominator < decimal.numerator + decimal.denominator) ↔ rate = quote.rate.msat := by
  obtain ⟨decimal, parsed, used⟩ := accept_rounds_up ok
  refine ⟨decimal, parsed, fun rate => ⟨?_, fun same => same.symm ▸ used⟩⟩
  intro bounds
  have ordered (a b : Nat) (lower : decimal.numerator ≤ b * decimal.denominator)
      (upper : a * decimal.denominator < decimal.numerator + decimal.denominator) : a ≤ b := by
    apply Nat.le_of_not_gt
    intro greater
    have order := Nat.mul_le_mul_right decimal.denominator (Nat.succ_le_of_lt greater)
    rw [Nat.succ_mul] at order
    omega
  exact Nat.le_antisymm (ordered rate quote.rate.msat used.1 bounds.2)
    (ordered quote.rate.msat rate bounds.1 used.2)

example : type_of% @accept_matches_request = (∀ {answer : Answer} {request : Request} {now : Int}
    {expected : String} {quote : Quote}, accept answer request now expected = .ok quote →
    (PriceFeed.preparedFields answer.body "stale" = [] ∨
      PriceFeed.preparedFields answer.body "stale" = [.bool false]) ∧
    quote.network = expected ∧ expected ∈ ["main", "test", "testnet4", "signet", "regtest"] ∧
    (∃ raw, PriceFeed.preparedFields answer.body "network" = [raw] ∧
      PriceFeed.preparedString raw = some expected) ∧
    (∃ raw time, PriceFeed.preparedFields answer.body "mempool_update_time" = [raw] ∧
      PriceFeed.preparedString raw = some quote.mempoolUpdateTime ∧
      timestampMs quote.mempoolUpdateTime = some time ∧ now - time ≤ 300000 ∧ time - now ≤ 120000) ∧
    quote.blocks = request.blocks ∧ quote.confidence = request.confidence ∧
    (∃ estimates target probabilities confidence rate,
      PriceFeed.preparedFields answer.body "estimates" = [estimates] ∧
      PriceFeed.preparedFields estimates (toString request.blocks) = [target] ∧
      PriceFeed.preparedFields target "probabilities" = [probabilities] ∧
      PriceFeed.preparedFields probabilities request.confidence.key = [confidence] ∧
      PriceFeed.preparedFields confidence "fee_rate" = [rate] ∧
      PriceFeed.preparedNumber answer.numbers rate = some quote.serverRate)) := rfl

example : type_of% @withinLimit_iff = (∀ (rate : Bitcoin.Amount) (estimate : Option Bitcoin.Amount),
    withinLimit rate estimate = true ↔
      rate.msat ≤ 10000 ∨ ∃ core, estimate = some core ∧ rate.msat ≤ 5 * core.msat) := rfl

example : type_of% @checkFeeMethods_conflict = (∀ (explicit secondary augur : Bool),
    checkFeeMethods explicit secondary augur = .error feeConflict ↔
      (explicit = true ∧ secondary = true) ∨ (explicit = true ∧ augur = true) ∨
        (secondary = true ∧ augur = true)) := rfl

end Augur

namespace PsbtCommands
open Lean

example : type_of% @created_spec = (∀ (allow : Bool) (tx : Transaction) (total : Nat) (text : String)
    (result : Result),
    created allow tx total text = .ok result ↔
      result.psbt = text ∧ result.changePosition = .null ∧
      Psbt.totalOut tx + result.feeSats = total ∧
      (allow = false → Fee.aboveCeiling result.feeSats tx.inputs.size tx.outputs.size = false)) := rfl

example : type_of% @created_insufficient = (∀ (allow : Bool) (tx : Transaction) (total : Nat) (text : String)
    (_low : total < Psbt.totalOut tx),
    created allow tx total text = .error (.onchain "insufficientFunds: Outputs exceed the inputs")) := rfl

example : type_of% @created_highFee = (∀ (tx : Transaction) (total fee : Nat) (text : String)
    (_sum : Psbt.totalOut tx + fee = total)
    (_high : Fee.aboveCeiling fee tx.inputs.size tx.outputs.size = true),
    created false tx total text = .error feeTooHigh) := rfl

example : @SignsAll = fun fields =>
    ∀ input ∈ fields, ∀ type, input.sighashType = some type → type = 0 ∨ type = 1 := rfl

example : type_of% @exact_spec = (∀ (net : Option Address.Network) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (text : String) (tx : Transaction)
    (fields : List Psbt.InputFields),
    exact net inputs outputs text = .ok (tx, fields) ↔
      (Base64.decode text).isSome = true ∧ PsbtCli.inspect text = .ok (tx, fields) ∧ SignsAll fields ∧
      (net.bind (request · inputs outputs)).any (Psbt.matchesRequest .exact · tx) = true) := rfl

example : type_of% @checkedTotalIn?_spec = (∀ (tx : Transaction) (fields : List Psbt.InputFields) (total : Nat),
    (checkedTotalIn? tx fields = .ok (some total) ↔ Psbt.totalIn? tx fields = some total) ∧
    (checkedTotalIn? tx fields = .ok none ↔
      Psbt.totalIn? tx fields = none ∧ Psbt.noInputUtxos tx fields = true) ∧
    (checkedTotalIn? tx fields = .error feeMismatch ↔
      Psbt.totalIn? tx fields = none ∧ Psbt.noInputUtxos tx fields = false)) := rfl

example : type_of% @fundedPosition_spec = (∀ (size : Nat) (idx : Int) (pos : Option Nat),
    fundedPosition size idx = .ok pos ↔
      (idx = -1 ∧ pos = none) ∨
      (0 ≤ idx ∧ idx.toNat < size ∧ pos = some idx.toNat)) := rfl

example : type_of% @funded_spec = (∀ (net : Option Address.Network) (allow : Bool) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (change : Option String) (raw : Json) (result : Result)
    (_ok : funded net allow inputs outputs change raw = .ok result),
    ∃ tx fields total network req script pos, ∃ idx : Int,
      net = some network ∧ raw.getObjValAs? String "psbt" = .ok result.psbt ∧
      PsbtCli.inspect result.psbt = .ok (tx, fields) ∧ SignsAll fields ∧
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
        (0 ≤ idx ∧ idx.toNat < tx.outputs.size ∧ pos = some idx.toNat))) := rfl

example : type_of% @funded_refused = (∀ (net : Option Address.Network) (allow : Bool) (inputs : Array CoreRpc.Input)
    (outputs : Array (String × Amount)) (change : Option String) (raw : Json)
    (_invalid : net = none ∨ ∃ text tx fields,
      raw.getObjValAs? String "psbt" = .ok text ∧ PsbtCli.inspect text = .ok (tx, fields) ∧
      (¬ SignsAll fields ∨ (raw.getObjValAs? Int "changepos").isOk = false ∨
        (∃ idx : Int, raw.getObjValAs? Int "changepos" = .ok idx ∧ idx ≠ -1 ∧
          (idx < 0 ∨ tx.outputs.size ≤ idx.toNat)) ∨ Psbt.totalIn? tx fields = none ∨
        ∃ total fee, Psbt.totalIn? tx fields = some total ∧ fundedFee raw = .ok fee ∧
          (Psbt.totalOut tx + fee ≠ total ∨
            allow = false ∧ Fee.aboveCeiling fee tx.inputs.size tx.outputs.size = true))),
    (funded net allow inputs outputs change raw).isOk = false) := rfl

example : @fundedFee = (fun raw => do
    let rawFee ← (raw.getObjVal? "fee").mapError (fun _ => Error.onchain CoreRpc.Error.invalidResult.message)
    let fee ← exactWholeSat (← (CoreRpc.amount rawFee).mapError (fun e => Error.onchain e.message))
    let feeSats := fee.msat / 1000
    if feeSats ≤ 18446744073709551615 then return feeSats
    throw (.onchain "invalidFee: Fee exceeds unsigned 64-bit satoshis")) := rfl

example : @inputReplyAmount = (fun
    | .txout unspent => do
      let value ← (unspent.getObjVal? "value").mapError
        (fun _ => Error.onchain CoreRpc.Error.invalidResult.message)
      rpcInputAmount value
    | .rawTx raw input => (rawOutput raw input).map fun output => .ofSats output.amount.toNat) := rfl

example : type_of% @addInputReply_spec = (∀ (total : Nat) (reply : InputReply) (out : Nat),
    addInputReply total reply = .ok out ↔
      ∃ a, inputReplyAmount reply = .ok a ∧ a.msat % 1000 = 0 ∧ out = total + a.msat / 1000) := rfl

example : type_of% @rpcInputAmount_spec = (∀ (value : Json) (amount : Amount),
    rpcInputAmount value = .ok amount ↔ CoreRpc.amount value = .ok amount ∧
      amount.msat % 1000 = 0) := rfl

example : type_of% @rpcInputAmount_fractional = (∀ (value : Json) (amount : Amount)
    (_read : CoreRpc.amount value = .ok amount) (_fraction : amount.msat % 1000 ≠ 0),
    rpcInputAmount value = .error .wholeSatRequired) := rfl

example : type_of% @sumInputReplies_spec = (∀ (replies : List InputReply) (total : Nat),
    sumInputReplies replies = .ok total ↔
      ∃ amounts : List Amount, replies.map inputReplyAmount = amounts.map Except.ok ∧
        (∀ amount ∈ amounts, amount.msat % 1000 = 0) ∧
        total = (amounts.map (fun amount => amount.msat / 1000)).sum) := rfl

end PsbtCommands

namespace PriceFeed
open Lean

example : @Exact.le = fun a b =>
    decide (a.numerator * b.denominator ≤ b.numerator * a.denominator) := rfl

example : @mean = fun a b =>
    Exact.ofRatio (a.numerator * b.denominator + b.numerator * a.denominator)
      (2 * (a.denominator * b.denominator)) := rfl

example : @quoteLE = fun a b =>
    a.price.lt b.price || (a.price.equal b.price && a.source ≤ b.source) := rfl

example : type_of% @median_empty = (median #[] = none) := rfl

example : type_of% @median_spec = (∀ (values : Array Exact) (_nonempty : 0 < values.size)
    (_positive : ∀ x ∈ values.toList, 0 < x.numerator ∧ 0 < x.denominator),
    ∃ sorted : List Exact, ∃ lo hi : Nat, ∃ a b m : Exact,
      sorted.Perm values.toList ∧ sorted.Pairwise (fun x y => x.le y = true) ∧
      2 * lo < sorted.length ∧ sorted.length ≤ 2 * lo + 2 ∧ hi = sorted.length / 2 ∧
      sorted[lo]? = some a ∧ sorted[hi]? = some b ∧ median values = some m ∧
      m = (if sorted.length % 2 = 0 then mean a b else b) ∧
      0 < m.numerator ∧ 0 < m.denominator ∧ a.le m = true ∧ m.le b = true) := rfl

example : type_of% @aggregate_spec = (∀ (currency : String) (quotes : Array Quote) (p : Price)
    (_ok : aggregate currency quotes = .ok p),
    3 ≤ quotes.size ∧ (∀ q ∈ quotes.toList, 0 < q.price.numerator ∧ 0 < q.price.denominator) ∧
      p.currency = currency ∧ p.sources.toList.Perm quotes.toList ∧
      p.sources.toList.Pairwise (fun a b => quoteLE a b = true) ∧
      0 < p.price.numerator ∧ 0 < p.price.denominator ∧
      median (p.sources.map (·.price)) = some p.price ∧
      (∃ j low high, j + 2 = p.sources.size ∧ p.sources[1]? = some low ∧
        p.sources[j]? = some high ∧ low.price.le p.price = true ∧ p.price.le high.price = true)) := rfl

example : type_of% @aggregate_quorum = (∀ (currency : String) (quotes : Array Quote) (_h : quotes.size < 3),
    (aggregate currency quotes).isOk = false) := rfl

example : type_of% @aggregate_invalid = (∀ (currency : String) (quotes : Array Quote)
    (_h : ∃ q ∈ quotes.toList, q.price.numerator = 0 ∨ q.price.denominator = 0),
    (aggregate currency quotes).isOk = false) := rfl

end PriceFeed

namespace FetchConfig
open Lean

example : @field = fun j key => (j.getObjVal? key).toOption := rfl

example : @string = fun j key => (field j key).bind (·.getStr?.toOption) := rfl

example : @peer? = fun text =>
    peerDigits (match text.toList with | '+' :: tail => tail | chars => chars) := rfl

example : @asciiDigit = fun
    | '0' => some 0 | '1' => some 1 | '2' => some 2 | '3' => some 3 | '4' => some 4
    | '5' => some 5 | '6' => some 6 | '7' => some 7 | '8' => some 8 | '9' => some 9
    | _ => none := rfl

example : @peerDigits = (fun digits =>
    if digits.isEmpty then none
    else do
      let values ← digits.mapM asciiDigit
      let significant := values.dropWhile (· == 0)
      if significant.length > 5 then none
      else
        let n := significant.foldl (fun total digit => total * 10 + digit) 0
        if n ≤ 65535 then some n else none) := rfl

example : @derivesId = fun rpc endpoints =>
    rpc || endpoints.getObj?.toOption.any (·.toList.any fun (_, value) => value.getObj?.isOk) := rfl

example : type_of% @peerUrl_spec = (∀ (key : String) (value : Json) (peer : FedimintInvite.PeerUrl),
    peerUrl key value = .ok peer ↔
      ∃ n url name, peer? key = some n ∧ n ≤ 65535 ∧
        string value "url" = some url ∧ string value "name" = some name ∧
        peer = ⟨UInt16.ofNat n, url, name⟩) := rfl

example : type_of% @peerUrls_spec = (∀ (endpoints : Json) (peers : List FedimintInvite.PeerUrl),
    peerUrls endpoints = .ok peers ↔
      ∃ members, endpoints.getObj? = .ok members ∧
        members.toList.map (fun (key, value) => peerUrl key value) = peers.map Except.ok) := rfl

example : type_of% @statedId_spec = (∀ (config : Json) (id : String) (stated : Bool),
    statedId config id = .ok stated ↔
      (field config "federation_id" = none ∧ stated = false) ∨
      (field config "federation_id" = some (.str id) ∧ stated = true)) := rfl

example : type_of% @validate_spec = (∀ (config : Json) (id : String) (rpc unverified : Bool),
    validate config id rpc = .ok unverified ↔
      ∃ endpoints,
        (field config "global").bind (field · "api_endpoints") = some endpoints ∧
        (field config "federation_id" = none ∨ field config "federation_id" = some (.str id)) ∧
        (derivesId rpc endpoints = true →
          ∃ peers, peerUrls endpoints = .ok peers ∧
            FedimintInvite.federationIdOf peers = some id ∧ unverified = false) ∧
        (unverified = true ↔ derivesId rpc endpoints = false ∧
          field config "federation_id" = none)) := rfl

example : type_of% @derivesId_rpc = (∀ (endpoints : Json),
    derivesId true endpoints = true) := rfl

example : type_of% @validate_missingEndpoints = (∀ (config : Json) (id : String) (rpc : Bool)
    (_h : (field config "global").bind (field · "api_endpoints") = none),
    validate config id rpc = .error (.onchain "fmMissingApiEndpoints")) := rfl

example : type_of% @validate_refusedStated = (∀ (config : Json) (id : String) (rpc : Bool) (stated : Json)
    (_h : field config "federation_id" = some stated) (_wrong : stated ≠ .str id),
    (validate config id rpc).isOk = false) := rfl

example : type_of% @validate_refusedImplied = (∀ (config endpoints : Json) (id : String) (rpc : Bool)
    (peers : List FedimintInvite.PeerUrl)
    (_h : (field config "global").bind (field · "api_endpoints") = some endpoints)
    (_derived : derivesId rpc endpoints = true) (_urls : peerUrls endpoints = .ok peers)
    (_mismatch : FedimintInvite.federationIdOf peers ≠ some id),
    (validate config id rpc).isOk = false) := rfl

example : type_of% @validate_duplicatePeers = (∀ (config endpoints : Json) (id : String) (rpc : Bool)
    (peers : List FedimintInvite.PeerUrl)
    (_h : (field config "global").bind (field · "api_endpoints") = some endpoints)
    (_derived : derivesId rpc endpoints = true) (_urls : peerUrls endpoints = .ok peers)
    (_duplicates : ¬ (peers.map (·.peerId)).Nodup),
    (validate config id rpc).isOk = false) := rfl

example : type_of% @redirected_authorization = (∀ (withSecret : Bool) (req : HttpRust.Request)
    (status : Nat) (next : String),
    (redirected withSecret req status next).headers.filter isAuthorization =
      if sameOrigin req.url next then req.headers.filter isAuthorization else #[]) := rfl

example : type_of% @redirected_referer = (∀ (req : HttpRust.Request) (status : Nat) (next : String),
    (redirected true req status next).headers.filter (·.1.toLower == "referer") = #[]) := rfl

example : type_of% @sameOrigin_iff = (∀ (a b : String),
    sameOrigin a b = true ↔ ∃ origin, origin? a = some origin ∧ origin? b = some origin) := rfl

example : type_of% @origin?_eq_some_iff = (∀ (url : String) (secure : Bool) (host : List Char) (port : Nat),
    origin? url = some (secure, host, port) ↔ ∃ name colon digits rest : List Char,
      url.toList = (if secure then "https://" else "http://").toList ++ (name ++ colon ++ digits ++ rest) ∧
      name ≠ [] ∧ (∀ c ∈ name, c.isAlphanum = true ∨ c ∈ ['-', '.', '_']) ∧
      (colon = [':'] ∨ colon = [] ∧ digits = []) ∧ (∀ c ∈ digits, c.isDigit = true) ∧
      (rest = [] ∨ ∃ c tail, rest = c :: tail ∧ c ∈ ['/', '?', '#']) ∧
      host = name.map Char.toLower ∧
      port = (if digits = [] then (if secure then 443 else 80) else Nat.ofDigitChars 10 digits 0) ∧
      port ≤ 65535) := rfl

example : type_of% @requestUrl_ok_iff = (∀ (guardian url sent : String) (withSecret : Bool),
    requestUrl guardian withSecret url = .ok sent ↔
      (∃ whole, Lightning.Lnurl.normalizeUrl url = .ok whole ∧ sent = (whole.splitOn "#").headD "") ∧
      (withSecret = true → ∃ own origin, Lightning.Lnurl.normalizeUrl (guardianUrl guardian) = .ok own ∧
        origin? own = some origin ∧ origin? sent = some origin)) := rfl

end FetchConfig

namespace DcaReport
open Lean

example : @cachePriceClose = fun price cached =>
    decide ((price - cached).num.natAbs * 10 ^ 24 ≤ (price - cached).den) := rfl

example : type_of% @checkCache_refusesMismatch = (∀ (currency date : String) (price cached : Rat) (bytes : ByteArray)
    (_parsed : cachedPrice date currency bytes = .ok cached)
    (_wrong : (price - cached).den < (price - cached).num.natAbs * 10 ^ 24),
    checkCache currency date price bytes = none) := rfl

end DcaReport
