/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Hex
import Bitcoin.Base64Proofs
import Bitcoin.CompactSizeProofs
import Bitcoin.AmountText
import Bitcoin.Base58Check
import Bitcoin.Bech32Codec
import Bitcoin.ConvertBits
import Bitcoin.Address
import Bitcoin.Psbt.Proofs
import Bitcoin.Psbt.SamePoint
import Bitcoin.Psbt.InspectProofs
import Bitcoin.Psbt.SignedProofs
import Bitcoin.TransactionProofs
import Bitcoin.Bip39
import Bitcoin.Slip132
import Bitcoin.FeeProofs
import Bitcoin.PaymentUri

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. Definitions a
statement depends on are pinned too where weakening them would weaken it. -/

namespace Bitcoin

example : type_of% @Hex.decode_encode = (∀ b : ByteArray, Hex.decode (Hex.encode b) = some b) := rfl

/-! ## Base64 -/

example : type_of% @Base64.decode_encode = (∀ b : ByteArray,
    Base64.decode (Base64.encode b) = some b) := rfl

example : type_of% @Base64.encode_of_decode = (∀ (s : String) (b : ByteArray),
    Base64.decode s = some b → Base64.encode b = s) := rfl

/-! ## CompactSize -/

example : type_of% @CompactSize.readCompactSize_compactSize = (∀ {value : Nat}, value < 2 ^ 64 →
    ∀ rest : List UInt8, CompactSize.readCompactSize (CompactSize.compactSize value ++ rest) =
      .ok (value, rest)) := rfl

example : type_of% @CompactSize.readCompactSize_ok = (∀ {bytes rest : List UInt8} {value : Nat},
    CompactSize.readCompactSize bytes = .ok (value, rest) →
      bytes = CompactSize.compactSize value ++ rest ∧ value < 2 ^ 64) := rfl

/-! ## Amounts -/

example : type_of% @Amount.ofDecimal_iff = (∀ (d : Amount.Decimal) (k : Nat) (a : Amount),
    Amount.ofDecimal d k = some a ↔ a.msat * 10 ^ d.exponent = d.mantissa * 10 ^ k) := rfl

example : type_of% @Amount.parseBtc_exact = (∀ (s : String) (a : Amount), Amount.parseBtc s = some a →
    ∃ d, Amount.parseDecimal s = some d ∧ a.msat * 10 ^ d.exponent = d.mantissa * 10 ^ 11) := rfl

example : type_of% @Amount.parseBtc_submsat = (∀ (s : String) (d : Amount.Decimal),
    Amount.parseDecimal s = some d → ¬ 10 ^ d.exponent ∣ d.mantissa * 10 ^ 11 →
      Amount.parseBtc s = none) := rfl

example : type_of% @Amount.parseBtc_printBtc = (∀ a : Amount,
    Amount.parseBtc (Amount.printBtc a) = some a) := rfl

example : type_of% @Amount.parseSats_printSats = (∀ a : Amount,
    Amount.parseSats (Amount.printSats a) = some a) := rfl

/-! ## Base58Check and bech32 -/

example : type_of% @Base58.base58CheckDecode_encode = (∀ p : ByteArray,
    Base58.base58CheckDecode (Base58.base58CheckEncode p) = .ok p) := rfl

example : type_of% @Base58.base58CheckDecode_sound = (∀ (s : String) (p : ByteArray),
    Base58.base58CheckDecode s = .ok p →
      Base58.base58Decode s = some (p ++ (Sha256.sha256d p).extract 0 4)) := rfl

example : type_of% @Bech32.decode_encode = (∀ (limit : Nat) (hrp : String)
    (data : List Bech32.Symbol) (v : Bech32.Variant), hrp ≠ "" →
    (∀ c ∈ hrp.toList, 33 ≤ c.toNat ∧ c.toNat ≤ 126) → (∀ c ∈ hrp.toList, c.isUpper = false) →
    hrp.length ≤ 83 → hrp.length + data.length + 7 ≤ limit →
      Bech32.decode limit (Bech32.encode hrp data v) = .ok (hrp, data, v)) := rfl

example : type_of% @Bech32.decode_sound = (∀ (limit : Nat) (s hrp : String)
    (data : List Bech32.Symbol) (v : Bech32.Variant), Bech32.decode limit s = .ok (hrp, data, v) →
    ∃ chk, chk.length = 6 ∧
      Bech32.lower s = hrp ++ "1" ++ String.ofList ((data ++ chk).map Bech32.charOf) ∧
      Bech32.verifyChecksum v hrp (data ++ chk) = true) := rfl

example : type_of% @Bech32.convertbits5to8_convertbits8to5 = (∀ b : ByteArray,
    Bech32.convertbits5to8 (Bech32.convertbits8to5 b) = .ok b) := rfl

/-! ## Addresses -/

example : Address.validProgram = fun version program =>
    version ≤ 16 ∧ 2 ≤ program.size ∧ program.size ≤ 40 ∧
      (version = 0 → program.size = 20 ∨ program.size = 32) := rfl

example : type_of% @Address.witness_string_roundtrip = (∀ (net : Address.Network) (version : Nat)
    (program : ByteArray), Address.validProgram version program → ∃ text,
      Address.encodeScript net (Address.witnessScript version program) = .ok text ∧
      Address.decodeScript net text = .ok (Address.witnessScript version program)) := rfl

example : type_of% @Address.p2pkh_string_roundtrip = (∀ (net : Address.Network) (hash : ByteArray),
    hash.size = 20 → ∃ text, Address.encodeScript net (Address.p2pkhScript hash) = .ok text ∧
      ((Address.decodeLegacy text).bind (Address.requireNetwork net)).map Address.Value.toScript =
        .ok (Address.p2pkhScript hash)) := rfl

example : type_of% @Address.p2sh_string_roundtrip = (∀ (net : Address.Network) (hash : ByteArray),
    hash.size = 20 → ∃ text, Address.encodeScript net (Address.p2shScript hash) = .ok text ∧
      ((Address.decodeLegacy text).bind (Address.requireNetwork net)).map Address.Value.toScript =
        .ok (Address.p2shScript hash)) := rfl

/-! ## Transactions and PSBT -/

example : type_of% @Transaction.WellFormed.mk = (∀ {tx : Transaction}
    {witnesses : List (List ByteArray)},
    (∀ input ∈ tx.inputs, input.previousOutput.txid.size = 32) →
    (∀ input ∈ tx.inputs, input.scriptSig.size < 2 ^ 64) →
    (∀ output ∈ tx.outputs, output.scriptPubKey.size < 2 ^ 64) →
    (∀ stack ∈ witnesses, ∀ item ∈ stack, item.size < 2 ^ 64) →
    tx.inputs.size < 2 ^ 64 → tx.outputs.size < 2 ^ 64 →
    (∀ stack ∈ witnesses, stack.length < 2 ^ 64) → witnesses.length = tx.inputs.size →
    (tx.inputs.size > 0 ∨ tx.outputs.size = 0) → tx.WellFormed witnesses) := rfl

example : type_of% @parseTransaction_serializeWitnessTransaction = (∀ (tx : Transaction)
    (witnesses : List (List ByteArray)), tx.WellFormed witnesses →
    parseTransaction (serializeWitnessTransaction tx witnesses) =
      .ok ⟨tx, if witnesses.all List.isEmpty then tx.inputs.toList.map (fun _ => []) else witnesses⟩) := rfl

example : @Psbt.valid = fun cap hashes p => p.WellFormed ∧ ∃ d, p.decode cap hashes = .ok d := rfl

example : @Psbt.Psbt.WellFormed = fun p =>
    ((∀ r ∈ p.global, 0 < r.key.size ∧ r.key.size < 2 ^ 64 ∧ r.value.size < 2 ^ 64) ∧
      (p.global.map Psbt.Record.key).Nodup) ∧
    (∀ m ∈ p.inputs, (∀ r ∈ m, 0 < r.key.size ∧ r.key.size < 2 ^ 64 ∧ r.value.size < 2 ^ 64) ∧
      (m.map Psbt.Record.key).Nodup) ∧
    ∀ m ∈ p.outputs, (∀ r ∈ m, 0 < r.key.size ∧ r.key.size < 2 ^ 64 ∧ r.value.size < 2 ^ 64) ∧
      (m.map Psbt.Record.key).Nodup := rfl

example : type_of% @Psbt.Psbt.roundtrip = (∀ (cap : Psbt.PubkeyCapability)
    (hashes : Psbt.PreimageHashes) (p : Psbt.Psbt), Psbt.valid cap hashes p →
      Psbt.Psbt.parse cap hashes p.serialize = .ok p) := rfl

example : type_of% @Psbt.Psbt.unique_of_parse = (∀ {cap : Psbt.PubkeyCapability}
    {hashes : Psbt.PreimageHashes} {bytes : ByteArray} {p : Psbt.Psbt},
    Psbt.Psbt.parse cap hashes bytes = .ok p →
      p.global.Unique ∧ (∀ m ∈ p.inputs, m.Unique) ∧ ∀ m ∈ p.outputs, m.Unique) := rfl

example : type_of% @Psbt.Psbt.no_trailing_data = (∀ {cap : Psbt.PubkeyCapability}
    {hashes : Psbt.PreimageHashes} {bytes extra : ByteArray} {p q : Psbt.Psbt},
    Psbt.Psbt.parse cap hashes bytes = .ok p → Psbt.Psbt.parse cap hashes (bytes ++ extra) = .ok q →
      extra = ByteArray.empty) := rfl

example : type_of% @Psbt.parseChecked_eq = (∀ (cap : Psbt.PubkeyCapability)
    (hashes : Psbt.PreimageHashes) (text : String), Psbt.parseChecked cap hashes text = (do
      let p ← Psbt.Psbt.parseBase64 cap hashes text
      p.checkBip32SamePoint cap
      p.decode cap hashes)) := rfl

/-! ## Reading loops

These equations, with an empty result for a count of zero, determine each loop on every input. -/

example : type_of% @CompactSize.readMany_succ = (∀ {α : Type} (decoder : CompactSize.Decoder α)
    (count : Nat) (bytes : List UInt8), CompactSize.readMany decoder (count + 1) bytes = (do
      let (item, rest) ← decoder bytes
      let (items, rest) ← CompactSize.readMany decoder count rest
      return (item :: items, rest))) := rfl

example : type_of% @Psbt.decodeMaps_succ = (∀ (count : Nat) (bytes : List UInt8),
    Psbt.decodeMaps (count + 1) bytes = (do
      let (map, rest) ← Psbt.decodeMap bytes
      let (maps, rest) ← Psbt.decodeMaps count rest
      return (map :: maps, rest))) := rfl

/-! ## PSBT inspection -/

example : @Psbt.inputValues = fun tx inputs =>
    List.zipWith Psbt.inputValue? tx.inputs.toList inputs := rfl

example : @Psbt.totalOut = fun tx => (tx.outputs.toList.map (·.amount.toNat)).sum := rfl

example : @Psbt.outpoints = fun tx => tx.inputs.toList.map (·.previousOutput) := rfl

example : @Psbt.payments = fun tx =>
    tx.outputs.toList.map fun output => (output.scriptPubKey, output.amount.toNat) := rfl

example : type_of% @Psbt.inputValue?_nonWitnessUtxo = (∀ (input : TxInput)
    (fields : Psbt.InputFields) (previous : Transaction), fields.nonWitnessUtxo = some previous →
    ∀ value : Nat, Psbt.inputValue? input fields = some value ↔
      ∃ spent, Sha256.sha256d (serializeTransaction previous) = input.previousOutput.txid ∧
        previous.outputs[input.previousOutput.index.toNat]? = some spent ∧
        value = spent.amount.toNat ∧
        ∀ output, fields.witnessUtxo = some output →
          output.amount = spent.amount ∧ output.scriptPubKey = spent.scriptPubKey) := rfl

example : type_of% @Psbt.inputValue?_witnessUtxo = (∀ (input : TxInput)
    (fields : Psbt.InputFields), fields.nonWitnessUtxo = none →
      Psbt.inputValue? input fields = fields.witnessUtxo.map (·.amount.toNat)) := rfl

example : type_of% @Psbt.noInputUtxos_spec = (∀ (tx : Transaction) (inputs : List Psbt.InputFields),
    Psbt.noInputUtxos tx inputs = true ↔ tx.inputs.size = inputs.length ∧
      ∀ fields ∈ inputs, fields.nonWitnessUtxo = none ∧ fields.witnessUtxo = none) := rfl

example : type_of% @Psbt.fee?_spec = (∀ (tx : Transaction) (inputs : List Psbt.InputFields)
    (fee : Nat), Psbt.fee? tx inputs = some fee ↔ tx.inputs.size = inputs.length ∧
      ∃ values : List Nat, Psbt.inputValues tx inputs = values.map some ∧
        fee + Psbt.totalOut tx = values.sum) := rfl

example : type_of% @Psbt.matchesRequest_spec = (∀ (mode : Psbt.Mode) (request : Psbt.Request)
    (tx : Transaction), Psbt.matchesRequest mode request tx = true ↔
      tx.locktime = 0 ∧ match mode with
      | .exact => (∀ input ∈ tx.inputs.toList, input.sequence = 0xffffffff) ∧
          Psbt.outpoints tx = request.inputs ∧ (Psbt.payments tx).Perm request.outputs
      | .funded change position =>
        (Psbt.outpoints tx).Nodup ∧ (∀ point ∈ request.inputs, point ∈ Psbt.outpoints tx) ∧
          match position with
          | none => (Psbt.payments tx).Perm request.outputs
          | some index => ∃ extra, (Psbt.payments tx)[index]? = some extra ∧
              ((Psbt.payments tx).eraseIdx index).Perm request.outputs ∧
              ∀ script, change = some script → extra.1 = script) := rfl

/-! ## Signed transactions -/

example : type_of% @Psbt.firstChange_eq_none = (∀ built signed : Transaction,
    Psbt.firstChange built signed = none ↔
      built.version = signed.version ∧ built.locktime = signed.locktime ∧
      built.inputs.toList.map (fun input => (input.previousOutput, input.sequence)) =
        signed.inputs.toList.map (fun input => (input.previousOutput, input.sequence)) ∧
      built.outputs.toList.map (fun output => (output.scriptPubKey, output.amount)) =
        signed.outputs.toList.map (fun output => (output.scriptPubKey, output.amount))) := rfl

example : type_of% @Psbt.Signature.coversAll_iff = (∀ signature : Psbt.Signature,
    signature.coversAll = true ↔ match signature with
      | .ecdsa bytes => ∃ der : ByteArray, bytes = der.push 1
      | .schnorr bytes => bytes.size = 64 ∨
          bytes.size = 65 ∧ ∃ rest : ByteArray, bytes = rest.push 1) := rfl

example : type_of% @Psbt.checkSigned_ok = (∀ (isDer : ByteArray → Bool)
    (built signed : Psbt.Filled) (reports : List Psbt.InputReport),
    Psbt.checkSigned isDer built signed = .ok reports ↔
      Psbt.firstChange built.transaction signed.transaction = none ∧
      (∀ entry ∈ built.inputs signed, ∀ a b, Psbt.inputValue? entry.1 entry.2.1 = some a →
        Psbt.inputValue? entry.1 entry.2.2 = some b → a = b) ∧
      reports = (built.inputs signed).map (fun (input, before, after) =>
        Psbt.inputReport isDer input before after) ∧
      (∃ report ∈ reports, report.progress ≠ .unsigned) ∧
      ∀ report ∈ reports, ∀ signature ∈ report.records ++ report.final,
        signature.coversAll = true) := rfl

example : Psbt.InputReport.signatures = fun report =>
    if report.progress = .final then report.final else report.records := rfl

/-! ## BIP39 and SLIP-132 -/

example : type_of% @Bip39.mnemonicToEntropy_entropyToMnemonic = (∀ e : ByteArray,
    Bip39.validEntropyLength e.size → ∃ ws, Bip39.entropyToMnemonic e = .ok ws ∧
      ws.length = e.size * 3 / 4 ∧ Bip39.mnemonicToEntropy ws = .ok e) := rfl

example : type_of% @Bip39.entropyToMnemonic_mnemonicToEntropy = (∀ (ws : List String)
    (e : ByteArray), Bip39.mnemonicToEntropy ws = .ok e → Bip39.entropyToMnemonic e = .ok ws) := rfl

example : type_of% @Slip132.convert_roundtrip = (∀ (s s' : String) (v t : Slip132.Version)
    (body : ByteArray), Slip132.decode s = .ok (v, body) → Slip132.convert s t = .ok s' →
      Slip132.convert s' v = .ok s) := rfl

example : type_of% @Slip132.convert_payload = (∀ (s s' : String) (v t : Slip132.Version)
    (body : ByteArray), Slip132.decode s = .ok (v, body) → Slip132.convert s t = .ok s' →
      Base58.base58CheckDecode s' = .ok (Slip132.versionBytes t ++ body)) := rfl

/-! ## Fees -/

example : type_of% @Fee.vbytes_spec = (∀ weight : Nat,
    weight ≤ 4 * Fee.vbytes weight ∧ 4 * Fee.vbytes weight < weight + 4) := rfl

example : type_of% @Fee.estimateWeight_eq = (∀ inputs outputs : Nat,
    Fee.estimateWeight inputs outputs =
      4 * (4 + (CompactSize.compactSize inputs).length + (CompactSize.compactSize outputs).length +
        31 * outputs + 4) + (4 * 41 + 108) * inputs + if inputs > 0 then 2 else 0) := rfl

example : type_of% @Fee.strippedSize_eq_serializeTransaction = (∀ tx : Transaction,
    (∀ input ∈ tx.inputs.toList, input.previousOutput.txid.size = 32) →
    Fee.strippedSize (tx.inputs.toList.map (fun input => ⟨input.scriptSig.size, none⟩))
      (tx.outputs.toList.map (·.scriptPubKey.size)) = (serializeTransaction tx).size) := rfl

example : type_of% @Fee.transactionWeight_p2wpkh = (∀ inputs outputs : Nat,
    Fee.transactionWeight (List.replicate inputs Fee.p2wpkhSize) (List.replicate outputs 22) =
      Fee.estimateWeight inputs outputs) := rfl

example : type_of% @Fee.estimateFee_spec = (∀ (weight : Nat) (rate : Amount),
    let s := (Fee.estimateFee weight rate).msat / 1000
    Fee.estimateFee weight rate = Amount.ofSats s ∧
      s * 1000 ≤ Fee.vbytes weight * rate.msat + 500 ∧
      Fee.vbytes weight * rate.msat + 500 < (s + 1) * 1000) := rfl

example : type_of% @Fee.estimateFee_zero_iff = (∀ (weight : Nat) (rate : Amount),
    Fee.estimateFee weight rate = ⟨0⟩ ↔ Fee.vbytes weight * rate.msat < 500) := rfl

example : PaymentUri.maxSats = 2100000000000000 := rfl

example : type_of% @PaymentUri.parseAmount_iff = (∀ (text : String) (sats : Nat),
    PaymentUri.parseAmount text = some sats ↔
      sats ≤ PaymentUri.maxSats ∧ ∃ d, Amount.parseDecimal text = some d ∧
        sats * 10^d.exponent = d.mantissa * 10^8) := rfl

example : type_of% @PaymentUri.decode_noUnknownRequired = (∀ (text : String)
    (payment : PaymentUri.Payment), PaymentUri.decode text = .ok payment →
      ∃ body params, PaymentUri.parseUri text = .ok (body, params) ∧
        ∀ p ∈ params, p.key.startsWith "req-" = true → p.key = "req-pop") := rfl

end Bitcoin
