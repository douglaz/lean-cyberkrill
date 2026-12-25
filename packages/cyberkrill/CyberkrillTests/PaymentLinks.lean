/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

private def sameJson (name : String) (args : List String) (expected : String) : IO Unit := do
  let (code, out, err) ← runCase productionServices args
  let expected ← getOk s!"{name}: expected JSON" (Json.parse expected)
  unless code == 0 && err.isEmpty && (Json.parse out).toOption == some expected do
    throw (IO.userError s!"{name}: {code} {err}{out}")

/-- Every field an offer can hold, in made-up records. The keys are from BOLT #12's `offers-test.json`
(lightning/bolts contributors, CC-BY-4.0). -/
private def richOffer : IO String := do
  let a ← hex "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619"
  let b ← hex "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c"
  let main ← hex "6fe28c0ab6f1b372c1a6a246ae63f74f931e8365e15a089c68d6190000000000"
  let list := fun (bytes : ByteArray) => bytes.data.toList
  let path := list a ++ list b ++ [2] ++ list a ++ [0, 2, 0xca, 0xfe] ++ list b ++ [0, 0]
  let viaChannel := [1, 0, 0, 0, 0, 0, 1, 0, 2] ++ list a ++ [1] ++ list b ++ [0, 1, 7]
  return offerText [⟨2, list main ++ List.replicate 32 0x11⟩, ⟨4, [0xde, 0xad]⟩,
    ⟨6, list "USD".toUTF8⟩, ⟨8, [0x30, 0x39]⟩, ⟨10, list "Two \"cafés\"".toUTF8⟩, ⟨12, [2]⟩,
    ⟨14, [0x70, 0xdb, 0xd8, 0x80]⟩, ⟨16, path ++ viaChannel⟩, ⟨18, list "Example shop".toUTF8⟩,
    ⟨20, [5]⟩, ⟨22, list b⟩, ⟨33, [1, 2]⟩, ⟨1000000001, []⟩]
where
  offerText (records : List Lightning.Bolt12.Record) : String :=
    "lno1" ++ String.ofList ((Bitcoin.Bech32.convertbits8to5
      ⟨(Lightning.Bolt12.encodeRecords records).toArray⟩).map Bitcoin.Bech32.charOf)

private def richOfferJson : String := r#"{
  "chains": ["6fe28c0ab6f1b372c1a6a246ae63f74f931e8365e15a089c68d6190000000000",
    "1111111111111111111111111111111111111111111111111111111111111111"],
  "metadata": "dead", "currency": "USD", "amount": 12345, "description": "Two \"cafés\"",
  "features": "02", "absolute_expiry_seconds": 1893456000, "absolute_expiry": "2030-01-01T00:00:00Z",
  "paths": [
    {"first_node_id": {"node_id": "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619"},
      "first_path_key": "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c",
      "hops": [
        {"blinded_node_id": "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619",
          "encrypted_recipient_data": "cafe"},
        {"blinded_node_id": "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c",
          "encrypted_recipient_data": ""}]},
    {"first_node_id": {"direction": 1, "short_channel_id": 65538},
      "first_path_key": "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619",
      "hops": [
        {"blinded_node_id": "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c",
          "encrypted_recipient_data": "07"}]}],
  "issuer": "Example shop", "quantity_max": 5,
  "issuer_id": "0324653eac434488002cc06bbfb7f10fe18991e35f9fe4302dbea6d2353dc0ab1c",
  "unknown_odd": [{"type": 33, "value": "0102"}, {"type": 1000000001, "value": ""}]}"#

/-- `ln-decode-offer` prints every field under its own name. -/
def offerReport : IO Unit := do
  sameJson "offer report" ["ln-decode-offer", ← richOffer] richOfferJson

/-- `decode-uri` prints every part of a link, and reads the longest link it accepts. -/
def paymentLinkReport : IO Unit := do
  let bolt11 ← load "../lightning/test-data/bolt11.json"
  let rows ← getOk "BOLT n fields" (bolt11.getObjValAs? (Array Json) "nfields")
  let invoice ← text rows[0]! "invoice"
  let (_, invoiceJson, _) ← runCase productionServices ["ln-decode-invoice", invoice]
  let plain := richOffer.offerText [⟨8, [0x27, 0x10]⟩, ⟨10, [97]⟩,
    ⟨22, (← hex "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619").data.toList⟩]
  let main := "BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4"
  let second := "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
  let uri := s!"bitcoin:{main}?amount=0.0123&label=Caf%C3%A9+one&message=a%26b&req-pop=app%3aid&" ++
    s!"lightning={invoice}&lno={← richOffer}&LNO={plain}&bc={second}&sp=sp1q&pay=x%3dy&Extra=1&extra&flag="
  sameJson "payment link report" ["decode-uri", uri] (r#"{"network": "bitcoin", "networks": ["bitcoin"],
    "addresses": [""# ++ main ++ "\", \"" ++ second ++ r#""],
    "amount_sats": 1230000, "amount_btc": 0.0123, "label": "Café+one", "message": "a&b",
    "pop": {"value": "app:id", "required": true, "forbidden_scheme": false},
    "invoices": ["# ++ invoiceJson ++ r#"],
    "offers": ["# ++ richOfferJson ++ r#", {"currency": "msat", "amount": 10000, "description": "a",
      "issuer_id": "02eec7245d6b7d2ccb30380bfbe2a3648cd7a942653f5aa340edcea1f283686619"}],
    "opaque_instructions": [{"key": "sp", "value": "sp1q", "decoded": false},
      {"key": "pay", "value": "x=y", "decoded": false}],
    "unknown": [{"key": "extra", "value": "1"}, {"key": "extra", "value": null},
      {"key": "flag", "value": ""}]}"#)
  let keys := (Bitcoin.PaymentUri.maxLinkBytes - 13) / 2
  let longest := "bitcoin:?sp=" ++ String.join ("p" :: List.replicate keys "&a")
  let (code, out, _) ← runCase { productionServices with readStdin := pure longest } ["decode-uri"]
  check "longest payment link" (code == 0 && ((Json.parse out).toOption.bind fun json =>
    (json.getObjValAs? (Array Json) "unknown").toOption.map (·.size)) == some keys)

/-- `decode-uri` accepts destinations only when at least one network fits all of them. The addresses
are BIP 173 and BIP 350 Published vectors, the offers and the invoice are BOLT ones. -/
def paymentLinkNetworks : IO Unit := do
  let offers ← getOk "BOLT 12 offers" ((← load "../lightning/test-data/offers-test.json").getArr?)
  let offer := fun name => do
    let some row := offers.find? (fun j => (j.getObjValAs? String "description").toOption == some name)
      | throw (IO.userError s!"assertion failed: BOLT 12 {name}")
    text row "bolt12"
  let mainOffer ← text offers[0]! "bolt12"
  let testOffer ← offer "for testnet"
  let bolt11 ← load "../lightning/test-data/bolt11.json"
  let rows ← getOk "BOLT n fields" (bolt11.getObjValAs? (Array Json) "nfields")
  let invoice ← text rows[0]! "invoice"
  let main := "BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4"
  let test := "tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7"
  for (uri, network, networks) in [
      (s!"bitcoin:{main}?lno={mainOffer}&lightning={invoice}", toJson "bitcoin", ["bitcoin"]),
      (s!"bitcoin:{test}", Json.null, ["testnet", "testnet4", "signet"]),
      (s!"bitcoin:{test}?lno={testOffer}", toJson "testnet", ["testnet"])] do
    let (code, out, err) ← runCase productionServices ["decode-uri", uri]
    let json ← getOk "payment link JSON" (Json.parse out)
    check s!"payment link {uri}" (code == 0 && err.isEmpty &&
      json.getObjValD "network" == network &&
      json.getObjValD "networks" == toJson networks)
  for (uri, key) in [
      (s!"bitcoin:{main}?tb={test}", "tb"), (s!"bitcoin:{main}?lno={testOffer}", "lno"),
      (s!"bitcoin:{test}?lno={mainOffer}", "lno"), (s!"bitcoin:{test}?lightning={invoice}", "lightning"),
      (s!"bitcoin:?lightning={invoice}&lno={testOffer}", "lno")] do
    let (code, out, err) ← runCase productionServices ["decode-uri", uri]
    check s!"payment link refusal {uri}" (code == 1 && out.isEmpty &&
      err.startsWith s!"network mismatch for {key}:")

end CyberkrillTests
