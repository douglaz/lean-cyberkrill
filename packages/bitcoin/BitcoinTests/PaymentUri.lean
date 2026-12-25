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
  -- Long values are refused before any quadratic conversion, and errors stay short.
  let long := fun (c : Char) => String.ofList (List.replicate 250000 c)
  for (uri, expected) in [
      ("bitcoin:" ++ long 'z', "invalid address for URI body"),
      ("bitcoin:?bc=" ++ long 'z', "invalid segwit address for bc"),
      ("bitcoin:?sp=p&amount=" ++ long '9', "invalid amount"),
      ("bitcoin:?sp=p&req-" ++ long 'a', "unknown required key req-" ++
        String.ofList (List.replicate 60 'a') ++ "...")] do
    match decode uri with
    | .error e => unless e == expected do throw (IO.userError s!"long value: {e.take 100}")
    | .ok _ => throw (IO.userError s!"accepted a long value: {expected}")
  let full := "bitcoin:?sp=p".pushn '&' (maxLinkBytes - 13)
  unless (decode full).isOk do throw (IO.userError "refused a link at the length limit")
  unless decode (full ++ "&") matches .error "payment link is too long" do
    throw (IO.userError "accepted a link over the length limit")

end BitcoinTests.PaymentUri
