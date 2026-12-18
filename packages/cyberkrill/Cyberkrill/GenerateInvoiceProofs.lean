/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.GenerateInvoice

/-! `ln-generate-invoice` hands on the invoice a service returns only when it is the one asked
for. These theorems are about the check `GenerateInvoice.fetchCallback` runs on the service's
reply, through `GenerateInvoice.accepted`. -/
namespace Cyberkrill.GenerateInvoice
open Lean Lightning.Bolt11

/-- The check passes exactly for an invoice whose amount is the amount asked and whose
description hash is the SHA-256 of the service's metadata. An invoice with no amount, with a
plain description or with neither is refused. -/
theorem verifyInvoice_spec (amount : Bitcoin.Amount) (metadata : String) (parts : Parts) :
    verifyInvoice amount metadata parts = true ↔
      parts.hrp.amount = some amount ∧
        parts.description = some (.inr (Sha256.sha256String metadata).bytes) := by
  simp [verifyInvoice]

/-- An answer is given only for an invoice that passes the check. -/
theorem accepted_verified {address : String} {amount : Bitcoin.Amount} {comment : Option String}
    {pay : Lightning.LnurlPayRequest} {response answer : Json}
    (given : accepted address amount comment pay response = .ok answer) :
    ∃ reply invoice, Lightning.LnurlPayCallback.fromJson response = .ok reply ∧
      LightningCli.parseInvoice reply.pr = .ok invoice ∧
      verifyInvoice amount pay.metadata invoice.toParts = true := by
  unfold accepted at given
  cases read : Lightning.LnurlPayCallback.fromJson response with
  | error _ => simp [read, bind, Except.bind, Except.mapError] at given
  | ok reply =>
    cases parsed : LightningCli.parseInvoice reply.pr with
    | error _ => simp [read, parsed, bind, Except.bind, Except.mapError] at given
    | ok invoice =>
      refine ⟨reply, invoice, rfl, parsed, ?_⟩
      by_cases verified : verifyInvoice amount pay.metadata invoice.toParts = true
      · exact verified
      · simp [read, parsed, verified, bind, Except.bind, Except.mapError, throw, throwThe,
          MonadExceptOf.throw] at given

/-! ## Witnesses, checked by the kernel

The BOLT #11 example "Now send $24 for an entire list of things (hashed)": 20 mBTC, with the
description hash the specification prints for this list. -/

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

example : verifyInvoice ⟨2000000000⟩ list hashed = true := by decide +kernel
example : verifyInvoice ⟨1999999999⟩ list hashed = false ∧
    verifyInvoice ⟨2000000001⟩ list hashed = false := by decide +kernel
example : verifyInvoice ⟨2000000000⟩ (list ++ ".") hashed = false := by decide +kernel
example : verifyInvoice ⟨2000000000⟩ list { hashed with fields := [.description list] } = false ∧
    verifyInvoice ⟨2000000000⟩ list { hashed with hrp := { currency := .bc } } = false := by
  decide +kernel

end Cyberkrill.GenerateInvoice
