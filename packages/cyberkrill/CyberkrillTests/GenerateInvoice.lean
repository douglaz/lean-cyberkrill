/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

def generateInvoiceOrdering : IO Unit := IO.FS.withTempDir fun dir => do
  let events ← IO.mkRef ([] : List String)
  let service := { productionServices with
    writeOrdinaryFile := fun _ _ _ => events.modify (· ++ ["write"])
    price := fun _ _ => do
      events.modify (· ++ ["price"])
      throw (IO.userError "unexpected price request")
    lnurlRequest := fun _ => do
      events.modify (· ++ ["network"])
      throw (IO.userError "unexpected network request") }
  for amount in ["invalid", "1USD", "1sat"] do
    events.set []
    let (status, out, err) ← runCase service ["ln-generate-invoice", "user@127.0.0.1:19443", amount, "-o", (dir / "missing" / "report").toString]
    check "LNURL output check precedence" (status == 1 && out.isEmpty && err.startsWith "outputFailure:")
    check "LNURL missing folder makes no request" (← events.get).isEmpty
  IO.println "LNURL early output refusals: 3/3"

/-- What `ln-generate-invoice` accepts as the service's invoice, on the BOLT #11 examples: the
one for 20 mBTC that commits to the hash of a description (`L466`), and one that spells its
description out (`L410`). The invoice fixtures come from `../lightning/test-data/bolt11.json`,
and the verbatim description texts are extracted and reformatted from
https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/11-payment-encoding.md
(commit `191462825ae341f0a27098765c075f01ca9bc6c2`, path `11-payment-encoding.md`,
lightning/bolts contributors, CC-BY-4.0). No service is involved. -/
def generateInvoiceVerified : IO Unit := do
  let rows ← getOk "BOLT rows" ((← load "../lightning/test-data/bolt11.json").getObjValAs? (Array Json) "valid")
  let invoice := fun name => do
    let some row := rows.find? (fun row => (row.getObjValAs? String "name").toOption == some name)
      | throw (IO.userError "assertion failed: BOLT case")
    text row "invoice"
  let (hashed, spelled, testnet) := (← invoice "L466", ← invoice "L410", ← invoice "L491")
  let list := "One piece of chocolate cake, one icecream cone, one pickle, one slice of swiss cheese, " ++
    "one slice of salami, one lollypop, one piece of cherry pie, one sausage, one cupcake, " ++
    "and one slice of watermelon"
  let answer := fun (pr : String) (msat : Nat) (metadata : String) =>
    GenerateInvoice.accepted 1496314658 "user@example.com" ⟨msat⟩ none
      { callback := "", minSendable := ⟨1⟩, maxSendable := ⟨msat⟩, metadata, tag := "payRequest",
        commentAllowed := none } (Json.mkObj [("pr", .str pr)])
  let mismatch := fun (result : Except Error Json) => match result with
    | .error e => e.message.startsWith "lnurlInvoiceMismatch:"
    | .ok _ => false
  check "LNURL invoice for the amount asked and the metadata sent is accepted"
    (((answer hashed 2000000000 list).toOption.map GenerateInvoice.testNetwork) == some none)
  check "LNURL invoice for a test network is accepted with a warning"
    (((answer testnet 2000000000 list).toOption.bind GenerateInvoice.testNetwork).any
      (·.startsWith "lnurlTestNetwork: The invoice is for testnet"))
  check "LNURL invoice for another amount is refused"
    (mismatch (answer hashed 1999999999 list) && mismatch (answer hashed 2000000001 list))
  check "LNURL invoice that commits to other metadata is refused" (mismatch (answer hashed 2000000000 (list ++ ".")))
  check "LNURL invoice without a description hash is refused"
    (mismatch (answer spelled 250000000 "1 cup coffee"))
  IO.println "LNURL invoice checked against the request: 5/5"

/-- A comment is counted in characters: `é` is two bytes and `😀` four. The request only records that it
was made. -/
def generateInvoiceComment : IO Unit := do
  let asked ← IO.mkRef 0
  for (comment, sent, error) in [("é😀x", 1, "lnurlTransport"),
      ("é😀xy", 0, "Comment length 4 exceeds maximum allowed length: 3")] do
    asked.set 0
    let result ← GenerateInvoice.fetchCallback "user@example.com" ⟨1⟩ (some comment)
      { callback := "https://wallet.example/", minSendable := ⟨1⟩, maxSendable := ⟨1⟩, metadata := "",
        tag := "payRequest", commentAllowed := some 3 }
      (fun _ => do asked.modify (· + 1); return .error (.transport 7 "")) {}
    check s!"LNURL comment of {comment.length} characters" ((← asked.get) == sent &&
      match result with | .error e => (e.message.splitOn error).length == 2 | .ok _ => false)

end CyberkrillTests
