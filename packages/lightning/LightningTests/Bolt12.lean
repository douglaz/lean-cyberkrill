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
      if v.valid then throw (IO.userError s!"{v.comment}: {e}")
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
      if v.valid then throw (IO.userError s!"{v.description}: {e}")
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
