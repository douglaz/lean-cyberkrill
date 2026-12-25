/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.PaymentUri

namespace BitcoinTests.PaymentUri

open Lean Bitcoin.PaymentUri

private structure Vector where
  uri : String
  valid : Bool
  deriving FromJson

def run : IO Unit := do
  let checked : Except String (Array Vector) :=
    (Json.parse (← IO.FS.readFile "test-data/bip321-uris.json")).bind fromJson?
  let vectors ← IO.ofExcept checked
  unless vectors.size == 26 do throw (IO.userError "expected 26 BIP 321 examples")
  for v in vectors do
    let result := decode v.uri
    unless result.isOk == v.valid do
      let error := match result with | .error e => e | .ok _ => "accepted"
      throw (IO.userError s!"BIP 321: {v.uri}: {error}")
  IO.println "BIP 321: 26/26"

end BitcoinTests.PaymentUri
