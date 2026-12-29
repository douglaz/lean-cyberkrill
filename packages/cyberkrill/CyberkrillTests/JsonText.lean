/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill JsonText

/-- The schema checks scan the text themselves and take the value from `Lean.Json.parse`, so
the scanner, the syntax reader and `Lean.Json.parse` must accept the same texts and read a
string token alike. Three refusals are left to `Lean.Json.parse`: an object with the same key twice,
nesting deeper than 10000 levels, and a positive exponent above 100000. -/
def jsonTextAgreement : IO Unit := do
  let texts := ["0", "-0", "1.5", "1e3", "1E-2", "01", "1.", ".5", "-", "+1", "1e", "true", "nul",
    " [1, [2, {\"a\": null}], \"x\"] ", "[1,]", "[1 2]", "{\"a\":1,\"b\":2}", "{\"a\":1,}", "{a:1}",
    "{\"a\" 1}", "\"\\ud83d\\ude00\"", "\"\\ud83d\"", "\"\\ude00x\"", "\"\\u00e9\\n\\/\"", "\"\\x\"",
    "\"\\u12g4\"", "\"open", "\"a\tb\"", "1 2", "", "[]", "{}", "{\"\\u0041\":[]}x", "1e+5",
    "1.5e-3", "1E+", "-01", "\"\\uD83D\\uDE00\"", "\"\\ud83d\\u0041\"", "\"\\udbff\\udfff\"",
    "[0, ]", "{\"x\":0, }", "[0, 1]", "{\"x\":0, \"y\":1}"]
  for text in texts do
    let scanned := match value (skip text.toList) with
      | some rest => rest.1.isEmpty
      | none => false
    let read := match InvoiceJson.parseSyntax text.toList with
      | some (_, rest) => (skip rest.1).isEmpty
      | none => false
    let parsed := (Json.parse text).toOption
    check s!"JSON text accepted alike: {text}" (scanned == parsed.isSome)
    check s!"JSON syntax accepted alike: {text}" (read == parsed.isSome)
    if text.startsWith "\"" then
      check s!"JSON string read alike: {text}" ((tokenString text.toList).map Json.str == parsed)
  counted "JSON text agreement" texts.length 44
  for text in ["{\"a\":1,\"a\":2}", "{\"a\":1,\"\\u0061\":1}", "[{\"x\":{\"b\":0,\"c\":0,\"b\":0}}]"] do
    check s!"JSON key given twice refused: {text}" !(JsonBounds.parseText text).isOk

/-- An export written here, with the wallet name and the version given. -/
def frozenkrillText (wallet version : String) : String :=
  "{\"wallet\":\"" ++ wallet ++ "\",\"version\":" ++ version ++ ",\"sigtype\":\"2-of-3\"," ++
  "\"script_type\":\"segwit-native\",\"network\":\"bitcoin\",\"receiving_addresses\":[]," ++
  "\"change_addresses\":[],\"receiving_output_descriptor\":\"r\",\"change_output_descriptor\":\"c\"}"

/-- The kernel cannot run `Lean.Json.parse`, so the whole export reader runs here: a written
export is read, the same export under another wallet name is refused, and so is a version
written as `1e0`, which `Lean.Json` reads as a whole number. -/
def frozenkrillExport : IO Unit := do
  check "frozenkrill export read" ((Frozenkrill.parse (frozenkrillText "frozenkrill" "0")).toOption ==
    some { receiving := "r", change := "c" })
  check "other wallet refused" (!(Frozenkrill.parse (frozenkrillText "other" "0")).isOk)
  check "exponent version refused" (!(Frozenkrill.parse (frozenkrillText "frozenkrill" "1e0")).isOk)

end CyberkrillTests
