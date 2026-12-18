/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill JsonText

/-- The schema checks scan the text themselves and take the value from `Lean.Json.parse`, so
the two must accept the same texts and read a string token alike. -/
def jsonTextAgreement : IO Unit := do
  let texts := ["0", "-0", "1.5", "1e3", "1E-2", "01", "1.", ".5", "-", "+1", "1e", "true", "nul",
    " [1, [2, {\"a\": null}], \"x\"] ", "[1,]", "[1 2]", "{\"a\":1,\"a\":2}", "{\"a\":1,}", "{a:1}",
    "{\"a\" 1}", "\"\\ud83d\\ude00\"", "\"\\ud83d\"", "\"\\ude00x\"", "\"\\u00e9\\n\\/\"", "\"\\x\"",
    "\"\\u12g4\"", "\"open", "\"a\tb\"", "1 2", "", "[]", "{}", "{\"\\u0041\":[]}x"]
  for text in texts do
    let scanned := match value (skip text.toList) with
      | some rest => rest.1.isEmpty
      | none => false
    let parsed := (Json.parse text).toOption
    check s!"JSON text accepted alike: {text}" (scanned == parsed.isSome)
    if text.startsWith "\"" then
      check s!"JSON string read alike: {text}" ((tokenString text.toList).map Json.str == parsed)
  counted "JSON text agreement" texts.length 33

end CyberkrillTests
