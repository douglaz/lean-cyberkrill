/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.GenerateInvoice

/-! `ln-generate-invoice` hands on the invoice a service returns only when it is the one asked
for. This theorem is about the check `GenerateInvoice.fetchCallback` runs on the service's reply,
through `GenerateInvoice.accepted`, once the invoice's signature has been verified. -/
namespace Cyberkrill.GenerateInvoice
open Lightning.Bolt11

/-- The check passes exactly for a mainnet invoice that has not expired, whose amount is the amount asked
and whose description hash is the SHA-256 of the service's metadata. An invoice with no amount, with a
plain description or with neither is refused. -/
theorem verifyInvoice_spec (now : Nat) (amount : Bitcoin.Amount) (metadata : String) (parts : Parts) :
    verifyInvoice now amount metadata parts = true ↔
      parts.hrp.currency = .bc ∧ now < parts.timestamp + parts.expiry.toNat ∧
        parts.hrp.amount = some amount ∧
        parts.description = some (.inr (Sha256.sha256String metadata).bytes) := by
  simp [verifyInvoice]

/-! ## Witnesses, checked by the kernel

The BOLT #11 example "Now send $24 for an entire list of things (hashed)" (20 mBTC, description
text, and description hash) is extracted and reformatted from
https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/11-payment-encoding.md
(commit `191462825ae341f0a27098765c075f01ca9bc6c2`, path `11-payment-encoding.md`,
lightning/bolts contributors, CC-BY-4.0). -/

private def list : String :=
  "One piece of chocolate cake, one icecream cone, one pickle, one slice of swiss cheese, " ++
  "one slice of salami, one lollypop, one piece of cherry pie, one sausage, one cupcake, " ++
  "and one slice of watermelon"

private def hashed : Parts where
  hrp := { currency := .bc, rawAmount := some 20, multiplier := some .milli }
  timestamp := 1496314658
  fields := [.descriptionHash ⟨#[
    0x39, 0x25, 0xb6, 0xf6, 0x7e, 0x2c, 0x34, 0x00, 0x36, 0xed, 0x12, 0x09, 0x3d, 0xd4, 0x4e, 0x03,
    0x68, 0xdf, 0x1b, 0x6e, 0xa2, 0x6c, 0x53, 0xdb, 0xe4, 0x81, 0x1f, 0x58, 0xfd, 0x5d, 0xb8, 0xc1]⟩]

-- The invoice names no expiry, which means an hour.
example : verifyInvoice 1496318257 ⟨2000000000⟩ list hashed = true := by decide +kernel
example : verifyInvoice 1496318258 ⟨2000000000⟩ list hashed = false ∧
    verifyInvoice 0 ⟨2000000000⟩ list { hashed with hrp := { hashed.hrp with currency := .tb } } = false := by
  decide +kernel
example : verifyInvoice 0 ⟨1999999999⟩ list hashed = false ∧
    verifyInvoice 0 ⟨2000000001⟩ list hashed = false := by decide +kernel
example : verifyInvoice 0 ⟨2000000000⟩ (list ++ ".") hashed = false := by decide +kernel
example : verifyInvoice 0 ⟨2000000000⟩ list { hashed with fields := [.description list] } = false ∧
    verifyInvoice 0 ⟨2000000000⟩ list { hashed with hrp := { currency := .bc } } = false := by
  decide +kernel

end Cyberkrill.GenerateInvoice
