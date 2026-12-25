/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Ecash
import Cyberkrill.Amounts
import Lean.Data.Json

/-! `fm-decode-ecash`. The text is money, so nothing here takes any of it further than the decoder:
the report is made from `Decoded`, which has no key, signature or API secret to print. -/

namespace Cyberkrill.EcashCli
open Lean FedimintInvite

/-- Printed to stderr once for every text that is read, accepted or not. -/
def warning : String :=
  "[fm-decode-ecash] warning: whoever holds this ecash text can spend it, so keep it private. " ++
  "Decoding does not show that the notes are genuine, unspent or issued by the federation they name.\n"

/-- Amounts are msat when the unit is Bitcoin. Another unit has no value in msat or sats. -/
def report (d : Ecash.Decoded) : Json :=
  let bitcoin := d.unit = 0
  .mkObj [
    ("version", match d.version with | .v1 => 1 | .v2 => 2),
    ("federation_id", toJson d.federationId),
    ("federation_id_prefix", d.federationPrefix),
    ("unit", if bitcoin then "bitcoin" else toJson d.unit),
    ("total", toJson d.total),
    ("total_msat", if bitcoin then toJson d.total else .null),
    ("total_sats", if bitcoin then .num ⟨d.total, 3⟩ else .null),
    ("note_count", toJson (d.tiers.map (·.count)).sum),
    ("notes", .arr (d.tiers.map fun tier => .mkObj [
      ("denomination", toJson tier.amount), ("count", toJson tier.count)]).toArray),
    ("has_invite", d.invite),
    ("has_api_secret", d.apiSecret),
    ("unknown_parts", toJson d.unknownParts)]

def decode (text : String) : Except Error String :=
  ((Ecash.decode text).mapError .ecash).map fun decoded => (report decoded).pretty

end Cyberkrill.EcashCli
