/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Lightning

namespace Cyberkrill.PaymentLinks

open Lean Bitcoin.PaymentUri Lightning.Bolt12

private def hexJson (bytes : ByteArray) : Json := toJson (Bitcoin.Hex.encode bytes)

private def pathJson (path : Path) : Json :=
  let node := match path.firstNodeId with
    | .node key => Json.mkObj [("node_id", hexJson key)]
    | .channel direction scid => Json.mkObj [
      ("direction", toJson direction.toNat), ("short_channel_id", toJson scid)]
  Json.mkObj [("first_node_id", node), ("first_path_key", hexJson path.firstPathKey),
    ("hops", toJson (path.hops.map fun hop => Json.mkObj [
      ("blinded_node_id", hexJson hop.blindedNodeId),
      ("encrypted_recipient_data", hexJson hop.encryptedRecipientData)]))]

private def fieldJson : Field → List (String × Json)
  | .chains hashes => [("chains", toJson (hashes.map hexJson))]
  | .metadata data => [("metadata", hexJson data)]
  | .currency code => [("currency", toJson code)]
  | .amount value => [("amount", toJson value)]
  | .description text => [("description", toJson text)]
  | .features bits => [("features", hexJson bits)]
  | .absoluteExpiry seconds => [("absolute_expiry_seconds", toJson seconds),
      ("absolute_expiry", toJson (LightningCli.timestampText seconds))]
  | .paths paths => [("paths", toJson (paths.map pathJson))]
  | .issuer name => [("issuer", toJson name)]
  | .issuerId key => [("issuer_id", hexJson key)]
  | .quantityMax quantity => [("quantity_max", toJson quantity)]
  | .unknown _ => []

def offerJson (offer : Offer) : Json := Id.run do
  let mut fields := offer.fields.flatMap fieldJson
  if (hasType offer.records 8) && !(hasType offer.records 6) then
    fields := ("currency", toJson "msat") :: fields
  let odd := offer.fields.filterMap fun field => match field with
    | .unknown r => some (Json.mkObj [
      ("type", toJson r.type), ("value", hexJson ⟨r.value.toArray⟩)])
    | _ => none
  if !odd.isEmpty then fields := ("unknown_odd", toJson odd) :: fields
  return Json.mkObj fields

def parseOffer (input : String) : Except Error Offer :=
  (Lightning.Bolt12.decode bolt12Curve input).mapError Error.lightning

def decodeOffer (input : String) : Except Error String :=
  (parseOffer input).map fun offer => (offerJson offer).pretty

private def testNetworks : List String := ["testnet", "testnet4"]

private def addressNetworks : Bitcoin.Address.Value → List String
  | .p2pkh true _ | .p2sh true _ | .witness .mainnet .. => ["bitcoin"]
  | .p2pkh false _ | .p2sh false _ => testNetworks ++ ["signet", "regtest"]
  | .witness .testnets .. => testNetworks ++ ["signet"]
  | .witness .regtest .. => ["regtest"]

-- Genesis block hashes from Bitcoin Core, written in BOLT #12 wire byte order.
-- https://github.com/bitcoin/bitcoin/blob/9be056a8a72b624dae9623b2f7bded92c2a21c91/src/kernel/chainparams.cpp
-- MIT (Bitcoin Core developers), see Bitcoin/LICENSE-bitcoin-core. Reversed and reformatted.
private def chainName (hash : ByteArray) : String :=
  match Bitcoin.Hex.encode hash with
  | "6fe28c0ab6f1b372c1a6a246ae63f74f931e8365e15a089c68d6190000000000" => "bitcoin"
  | "43497fd7f826957108f4a30fd9cec3aeba79972084e90ead01ea330900000000" => "testnet"
  | "43f08bdab050e35b567c864b91f47f50ae725ae2de53bcfbbaf284da00000000" => "testnet4"
  | "f61eee3b63a380a477a063af32b2bbc97c9ff9f01f2c4225e973988108000000" => "signet"
  | "06226e46111a0b59caaf126043eb5bbf28c34f3a5e332a1fc7b2b73cf188910f" => "regtest"
  | other => "chain:" ++ other

private def offerNetworks (offer : Offer) : List String :=
  let chains := offer.fields.findSome? fun field => match field with
    | .chains hashes => some hashes
    | _ => none
  (chains.map fun hashes => (hashes.map chainName).eraseDups).getD ["bitcoin"]

private def intersect (key : String) (previous : Option (List String)) (nets : List String) :
    Except Error (Option (List String)) := do
  let shared := (previous.getD nets).filter nets.contains
  if shared.isEmpty then throw (.offline s!"network mismatch for {key}")
  pure (some shared)

private def callbackJson (callback : Callback) : Json := Json.mkObj [
  ("value", toJson callback.value), ("required", toJson callback.required),
  ("forbidden_scheme", toJson callback.forbiddenScheme)]

def decodeUri (input : String) : Except Error String := do
  let payment ← (Bitcoin.PaymentUri.decode input).mapError Error.offline
  let mut nets := payment.address.map fun dest => addressNetworks dest.address
  let mut addresses := payment.address.toArray.map Destination.text
  let mut invoices : Array Json := #[]
  let mut offers : Array Json := #[]
  let mut opaqueInstructions : Array Json := #[]
  for instruction in payment.instructions do
    match instruction with
    | .segwit key dest =>
      nets ← intersect key nets (addressNetworks dest.address)
      addresses := addresses.push dest.text
    | .lightning text =>
      let inv ← (LightningCli.parseInvoice text).mapError fun e => Error.offline s!"lightning: {e.message}"
      let currency := inv.toParts.hrp.currency
      let choices := if currency == .tb then testNetworks else [LightningCli.networkText currency]
      nets ← intersect "lightning" nets choices
      invoices := invoices.push (LightningCli.invoiceJsonValue inv)
    | .lno text =>
      let offer ← (parseOffer text).mapError fun e => Error.offline s!"lno: {e.message}"
      nets ← intersect "lno" nets (offerNetworks offer)
      offers := offers.push (offerJson offer)
    | .opaque key value =>
      opaqueInstructions := opaqueInstructions.push (Json.mkObj [
        ("key", toJson key), ("value", toJson value), ("decoded", toJson false)])
  let networks := nets.getD []
  let network := match networks with | [net] => some net | _ => none
  let unknown := payment.unknown.map fun p =>
    Json.mkObj [("key", toJson p.key), ("value", toJson p.value)]
  return (Json.mkObj [
    ("network", toJson network), ("networks", toJson networks), ("addresses", toJson addresses),
    ("amount_sats", toJson payment.amountSats),
    ("amount_btc", toJson (payment.amountSats.map fun n => Json.num ⟨Int.ofNat n, 8⟩)),
    ("label", toJson payment.label), ("message", toJson payment.message),
    ("pop", toJson (payment.callback.map callbackJson)),
    ("invoices", toJson invoices), ("offers", toJson offers),
    ("opaque_instructions", toJson opaqueInstructions), ("unknown", toJson unknown)]).pretty

end Cyberkrill.PaymentLinks
