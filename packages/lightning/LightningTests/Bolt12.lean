/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lightning.Bolt12.Vectors

namespace LightningTests.Bolt12

open Lean Lightning.Bolt12

private structure FormatVector where
  comment : String
  valid : Bool
  string : String
  deriving FromJson

private structure RecordVector where
  type : Nat
  length : Nat
  hex : String
  deriving FromJson

private structure OfferVector where
  description : String
  valid : Bool
  bolt12 : String
  fields : Option (Array RecordVector)
  deriving FromJson

/-- Why each refused Published vector is refused. Seven of them break up before the rule they are
named after: the five on a malformed blinded path, and the types above 1999999999 and 1000000002.
Those two are written after `fd`, which announces two bytes, where `fe` is needed for four, so they are
read as types 30517 and 15258. `Lightning.Bolt12.Vectors` checks those rules directly. -/
private def reasons : List (String × String) :=
  let order := "BOLT12 record types are not strictly increasing"
  let short := "truncated BOLT12 field"
  let utf8 := "invalid BOLT12 UTF-8"
  [("Malformed: fields out of order", order),
    ("Malformed: unknown even TLV type 78", "unknown even BOLT12 offer field 72"),
    ("Malformed: empty", "BOLT12 offer requires an issuer id or blinded paths"),
    ("Malformed: truncated at type", "truncated BOLT12 BigSize"),
    ("Malformed: truncated in length", short), ("Malformed: truncated after length", short),
    ("Malformed: truncated in description", short), ("Malformed: invalid offer_chains length", short),
    ("Malformed: truncated currency UTF-8", utf8), ("Malformed: invalid currency UTF-8", utf8),
    ("Malformed: truncated description UTF-8", utf8), ("Malformed: invalid description UTF-8", utf8),
    ("Malformed: truncated offer_paths", short),
    ("Malformed: zero num_hops in blinded_path", order),
    ("Malformed: truncated onionmsg_hop in blinded_path", order),
    ("Malformed: bad first_node_id in blinded_path", order),
    ("Malformed: bad path_key in blinded_path", order),
    ("Malformed: bad blinded_node_id in onionmsg_hop", order),
    ("Malformed: truncated issuer UTF-8", utf8), ("Malformed: invalid issuer UTF-8", utf8),
    ("Malformed: invalid offer_issuer_id", "invalid BOLT12 compressed point"),
    ("Contains type >= 80", "BOLT12 offer field 80 outside permitted ranges"),
    ("Contains type > 1999999999", short), ("Contains unknown even type (1000000002)", short),
    ("Contains unknown feature 122", "unknown even BOLT12 feature bit 122"),
    ("Missing offer_description, but has offer_amount", "BOLT12 amount requires a description"),
    ("Missing offer_amount with offer_currency", "BOLT12 currency requires an amount"),
    ("Invalid: zero offer_amount", "zero BOLT12 amount"),
    ("Invalid: zero offer_amount with currency", "zero BOLT12 amount"),
    ("Missing offer_issuer_id and no offer_path", "BOLT12 offer requires an issuer id or blinded paths"),
    ("Second offer_path is empty", "empty BOLT12 blinded path"),
    ("offer_chains with zero entries", "empty BOLT12 chains"),
    ("Bech32 padding exceeds 4-bit limit",
      "invalid BOLT12 padding: Bitcoin.Bech32.PaddingError.excessPadding")]

private def load {α : Type} [FromJson α] (name : String) (count : Nat) : IO (Array α) := do
  let text ← IO.FS.readFile ("test-data/" ++ name)
  let vectors : Array α ← IO.ofExcept ((Json.parse text).bind fromJson?)
  unless vectors.size == count do throw (IO.userError s!"{name}: expected {count} vectors")
  pure vectors

def run : IO Unit := do
  let formats : Array FormatVector ← load "format-string-test.json" 12
  let some base := formats[0]? | throw (IO.userError "missing canonical BOLT12 format vector")
  let canonical ← IO.ofExcept (decodePayload base.string)
  for v in formats do
    match decodePayload v.string with
    | .ok data =>
      unless v.valid && data == canonical do throw (IO.userError v.comment)
    | .error e =>
      let reason := if v.comment == "Mixed case is invalid" then "mixed BOLT12 case"
        else "invalid BOLT12 continuation or character"
      if v.valid || e != reason then throw (IO.userError s!"{v.comment}: {e}")
  IO.println "BOLT12 format: 12/12"
  let offers : Array OfferVector ← load "offers-test.json" 53
  for v in offers do
    match decode Vectors.curve v.bolt12 with
    | .ok offer =>
      let records := offer.records.toArray.map fun rec =>
        (rec.type, rec.value.length, Bitcoin.Hex.encode ⟨rec.value.toArray⟩)
      let some fields := v.fields | throw (IO.userError s!"unexpectedly accepted: {v.description}")
      let expected := fields.map fun rec => (rec.type, rec.length, rec.hex)
      unless v.valid && records == expected do throw (IO.userError v.description)
    | .error e =>
      unless !v.valid && reasons.lookup v.description == some e do
        throw (IO.userError s!"{v.description}: {e}")
  IO.println "BOLT12 offers: 53/53"
  -- The longest offer the decoder reads, 65535 bytes, must not take quadratic time.
  let symbols := (Bitcoin.Bech32.convertbits8to5 ⟨(encodeRecords
    [⟨10, List.replicate 65496 97⟩, ⟨22, Vectors.issuer.data.toList⟩]).toArray⟩).map Bitcoin.Bech32.charOf
  let start ← IO.monoMsNow
  let some offer := (decode Vectors.curve ("lno1" ++ String.ofList symbols)).toOption
    | throw (IO.userError "refused the longest offer")
  unless symbols.length == maxDataSymbols && offer.records.length == 2 do
    throw (IO.userError "longest offer misread")
  unless (← IO.monoMsNow) - start < 10000 do throw (IO.userError "longest offer took over 10 seconds")
  unless decodePayload ("lno1" ++ String.ofList ('q' :: symbols)) matches .error "BOLT12 offer is too long" do
    throw (IO.userError "accepted an offer longer than the limit")

end LightningTests.Bolt12
