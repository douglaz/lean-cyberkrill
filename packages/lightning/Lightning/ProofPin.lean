/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lightning.Bolt11.AmountProofs
import Lightning.Bolt11.Proofs
import Lightning.Bolt12
import Lightning.Lnurl.Proofs

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. Definitions a
statement depends on are pinned too where weakening them would weaken it. -/

namespace Lightning

/-! ## BOLT11 fields and amounts -/

example : type_of% @Bolt11.decodeFields_encodeFields = (∀ (cap : Bolt11.Curve)
    (fields : List Bolt11.Field), (∀ field ∈ fields, Bolt11.RepresentableField cap field) →
      Bolt11.decodeFields cap (Bolt11.encodeFields fields) = .ok fields) := rfl

example : Bolt11.RepresentableHrp = fun hrp => match hrp.rawAmount with
    | none => hrp.multiplier = none
    | some n => n.toNat * (hrp.multiplier.map Bolt11.Multiplier.factor).getD 1000000000000 < 2 ^ 64 := rfl

example : type_of% @Bolt11.parseHrp_encodeHrp = (∀ hrp : Bolt11.Hrp, Bolt11.RepresentableHrp hrp →
    ∃ text, Bolt11.encodeHrp hrp = .ok text ∧ Bolt11.parseHrp text = .ok hrp) := rfl

example : type_of% @Bolt11.hrpFromMsat_exact = (∀ (currency : Bolt11.Currency) (a : Bitcoin.Amount),
    10 * a.msat < 2 ^ 64 → ∃ hrp, Bolt11.hrpFromMsat currency a = .ok hrp ∧ hrp.currency = currency ∧
      hrp.picoAmount = some (10 * a.msat) ∧ hrp.amount = some a) := rfl

example : type_of% @Bolt11.hrpFromMsat_overflow = (∀ (currency : Bolt11.Currency)
    (a : Bitcoin.Amount), 2 ^ 64 ≤ 10 * a.msat →
      Bolt11.hrpFromMsat currency a = .error .amountOverflow) := rfl

example : type_of% @Bolt11.checkPrecision_rejects = (∀ (hrp : Bolt11.Hrp) (pico : Nat),
    hrp.picoAmount = some pico → pico % 10 ≠ 0 →
      Bolt11.checkPrecision hrp = .error .impreciseAmount) := rfl

/-! ## BOLT11 signing hash and checksum -/

example : type_of% @Bolt11.decode_signingHash_spec = (∀ (cap : Bolt11.Curve) (s : String)
    (inv : Bolt11.Invoice), Bolt11.decode cap s = .ok inv →
      Bolt11.specHashFromString s = some inv.signingHash ∧
      Bolt11.checkSignature cap inv.toParts inv.signingHash inv.signature = .ok inv.payeeKey) := rfl

example : type_of% @Bolt11.encode_signingHash_spec = (∀ (inv : Bolt11.Invoice) (s : String),
    Bolt11.encode inv = .ok s → Bolt11.specHashFromString s = some inv.signingHash) := rfl

example : type_of% @Bolt11.sign_signingHash_spec = (∀ (cap : Bolt11.Curve) (parts : Bolt11.Parts)
    (s : String), Bolt11.sign cap parts = .ok s → ∃ hrp data signature,
      Bolt11.encodeData parts = .ok (hrp, data) ∧
      cap.sign (Bolt11.signingHash hrp data) = some signature ∧
      Bolt11.validSignature signature = true ∧
      s = Bitcoin.Bech32.encode hrp (data ++ Bitcoin.Bech32.convertbits8to5 signature) .bech32 ∧
      Bolt11.specHashFromString s = some (Bolt11.signingHash hrp data)) := rfl

example : type_of% @Bolt11.invoice_bech32_roundTrip = (∀ (parts : Bolt11.Parts) (hrp : String)
    (data : List Bolt11.Symbol) (signature : ByteArray), Bolt11.encodeData parts = .ok (hrp, data) →
    Bolt11.validSignature signature = true → hrp.length + data.length + 104 + 7 ≤ 7089 →
      Bitcoin.Bech32.decode 7089 (Bitcoin.Bech32.encode hrp
        (data ++ Bitcoin.Bech32.convertbits8to5 signature) .bech32) =
          .ok (hrp, data ++ Bitcoin.Bech32.convertbits8to5 signature, .bech32)) := rfl

example : type_of% @Bolt11.invoice_checksumSound = (∀ (cap : Bolt11.Curve) (s : String)
    (inv : Bolt11.Invoice), Bolt11.decode cap s = .ok inv → ∃ hrp data chk,
      Bitcoin.Bech32.decode 7089 s = .ok (hrp, data, .bech32) ∧ chk.length = 6 ∧
      Bitcoin.Bech32.lower s =
        hrp ++ "1" ++ String.ofList ((data ++ chk).map Bitcoin.Bech32.charOf) ∧
      Bitcoin.Bech32.verifyChecksum .bech32 hrp (data ++ chk) = true) := rfl

/-! ## LNURL -/

example : type_of% @Lnurl.bech32_roundTrip = (∀ (data : List Bitcoin.Bech32.Symbol)
    (v : Bitcoin.Bech32.Variant), 5 + data.length + 7 ≤ 1023 →
      Bitcoin.Bech32.decode 1023 (Bitcoin.Bech32.encode "lnurl" data v) = .ok ("lnurl", data, v)) := rfl

example : type_of% @Lnurl.bech32_checksumSound = (∀ (s : String)
    (data : List Bitcoin.Bech32.Symbol) (v : Bitcoin.Bech32.Variant),
    Bitcoin.Bech32.decode 1023 s = .ok ("lnurl", data, v) → ∃ chk, chk.length = 6 ∧
      Bitcoin.Bech32.lower s =
        "lnurl" ++ "1" ++ String.ofList ((data ++ chk).map Bitcoin.Bech32.charOf) ∧
      Bitcoin.Bech32.verifyChecksum v "lnurl" (data ++ chk) = true) := rfl

example : type_of% @Bolt12.decode_reencode = (∀ (curve : Bolt12.Curve) (text : String)
    (offer : Bolt12.Offer), Bolt12.decode curve text = .ok offer →
      Bolt12.decodePayload text = .ok (Bolt12.encodeRecords offer.records)) := rfl

example : type_of% @Bolt12.validate_iff = (∀ (curve : Bolt12.Curve) (records : List Bolt12.Record)
    (offer : Bolt12.Offer), Bolt12.validate curve records = .ok offer ↔
      records.Pairwise (fun a b => a.type < b.type) ∧
      records.mapM (Bolt12.parseField curve) = .ok offer.fields ∧ offer.records = records ∧
      (Bolt12.hasType records 8 = true → Bolt12.hasType records 10 = true) ∧
      (Bolt12.hasType records 6 = true → Bolt12.hasType records 8 = true) ∧
      (Bolt12.hasType records 6 = true ∨
        ∀ value, .amount value ∈ offer.fields → value ≤ Bolt12.maxMsat) ∧
      (Bolt12.hasType records 22 = true ∨ Bolt12.hasType records 16 = true)) := rfl

example : Bolt12.maxMsat = 21000000 * 100000000 * 1000 := by decide +kernel

end Lightning
