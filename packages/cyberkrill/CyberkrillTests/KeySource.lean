/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

/-- `ln-encode-invoice` reads its signing key from `-k`, from a file, or from stdin, and signs
the same invoice each way. The only key is the BOLT #11 specification's published example. -/
def encodeInvoiceKeySources : IO Unit := IO.FS.withTempDir fun dir => do
  let key := "e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734"
  let json ← load "../lightning/test-data/bolt11.json"
  let rows ← getOk "BOLT n fields" (json.getObjValAs? (Array Json) "nfields")
  let some row := rows.find? (fun j => (j.getObjValAs? String "name").toOption == some "n-low")
    | throw (IO.userError "assertion failed: BOLT n-low")
  let (code, decoded, _) ← runCase productionServices ["ln-decode-invoice", ← text row "invoice"]
  check "key source invoice JSON" (code == 0)
  let invoicePath := (dir / "invoice.json").toString
  IO.FS.writeFile invoicePath decoded
  let keyPath := (dir / "key").toString
  IO.FS.writeFile keyPath ("  " ++ key ++ "\r\n")
  let events ← IO.mkRef ([] : List String)
  let watched := fun (stdin : String) => { productionServices with
    readStdin := do events.modify (· ++ ["stdin"]); return stdin
    readFile := fun p => do events.modify (· ++ ["read:" ++ p]); IO.FS.readFile p }
  let run := fun (stdin : String) (args : List String) => do
    events.set []
    runCase (watched stdin) ("ln-encode-invoice" :: args)
  let (code, signed, err) ← run "" ["-k", key, invoicePath]
  check "key source literal signs" (code == 0 && err.isEmpty && signed.startsWith "lnbc25m1")
  let same := [
    ("file", "", ["--private-key-file", keyPath, invoicePath]),
    ("attached file", "", ["--private-key-file=" ++ keyPath, invoicePath]),
    ("stdin", key ++ "\n", ["--private-key-file", "-", invoicePath]),
    ("file with invoice on stdin", decoded, ["--private-key-file", keyPath]),
    ("file with invoice on '-'", decoded, ["--private-key-file", keyPath, "-"])]
  for (name, stdin, args) in same do
    let (code, out, err) ← run stdin args
    check s!"key source {name} signs as -k does" (code == 0 && err.isEmpty && out == signed)
  check "key source reads the invoice, then the key"
    ((← events.get) == ["stdin", "read:" ++ keyPath])
  -- Refused before anything is read: two key sources, or stdin asked for both inputs.
  let refused := [
    (["-k", key, "--private-key-file", keyPath, invoicePath], Error.privateKeyConflict),
    (["--private-key-file", keyPath, "-k", key, invoicePath], .privateKeyConflict),
    (["--private-key-file", "-"], .stdinConflict),
    (["--private-key-file", "-", "-"], .stdinConflict),
    (["--private-key-file", "-o", invoicePath], .invalidArguments),
    ([invoicePath], .invalidArguments)]
  for (args, error) in refused do
    let (code, out, err) ← run key args
    check s!"key source refusal {error.message}" (code == 1 && out.isEmpty &&
      err == error.message ++ "\n" && (← events.get).isEmpty)
  -- A key that cannot be read or is no key: a fixed message, never the file's content.
  let unreadable := (dir / "absent").toString
  let notUtf8 := (dir / "binary").toString
  IO.FS.writeBinFile notUtf8 ⟨#[0xff, 0xfe, 0x41]⟩
  let order := (dir / "order").toString
  -- The curve order itself is 64 hex digits and no valid key.
  let orderHex := "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141"
  IO.FS.writeFile order (orderHex ++ "\n")
  let wrong := (dir / "wrong").toString
  IO.FS.writeFile wrong ("not-a-key " ++ key)
  for (path, error) in [(unreadable, Error.keyReadFailure), (notUtf8, .keyReadFailure),
      (order, .badPrivateKey), (wrong, .badPrivateKey)] do
    let (code, out, err) ← run "" ["--private-key-file", path, invoicePath]
    check s!"key source failure {error.message}" (code == 1 && out.isEmpty && err == error.message ++ "\n")
  let (code, out, err) ← run (orderHex ++ "\n") ["--private-key-file", "-", invoicePath]
  check "key source stdin refusal" (code == 1 && out.isEmpty && err == Error.badPrivateKey.message ++ "\n")
  -- An invoice that names another payee than the signer: every payer would refuse it.
  let other := "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
  let json := (← getOk "key source JSON" (Json.parse decoded)).setObjVal! "destination" (.str other)
  let (code, out, err) ← run json.compress ["-k", key]
  check "key source of another payee" (code == 1 && out.isEmpty && err == Error.destinationMismatch.message ++ "\n")
  IO.println "ln-encode-invoice key sources: 19/19"

/-- What `ln-decode-invoice` shows of a published invoice, `ln-encode-invoice` writes back or refuses by
name; nothing is left out. The refused ones carry feature bit 99, payment metadata or another payee. -/
def encodeInvoiceFields : IO Unit := do
  let key := "e126f68f7eafcc8b74f54d269fe206be715000f94dac067d1c04a8ca3b2db734"
  let rows ← getOk "BOLT 11 valid" ((← load "../lightning/test-data/bolt11.json").getObjValAs? (Array Json) "valid")
  let decode := fun (name invoice : String) => do
    let (code, out, _) ← runCase productionServices ["ln-decode-invoice", invoice]
    check s!"{name} decodes" (code == 0)
    getOk s!"{name} JSON" (Json.parse out)
  let encode := fun (json : Json) => runCase { productionServices with readStdin := pure json.compress }
    ["ln-encode-invoice", "-k", key]
  let refused := fun (name error : String) (json : Json) => do
    let (code, out, err) ← encode json
    check s!"{name} is refused: {err}" (code == 1 && out.isEmpty && err.startsWith (error ++ ": "))
  let returns := fun (name : String) (json : Json) => do
    let (code, out, err) ← encode json
    check s!"{name} encodes: {err}" (code == 0 && err.isEmpty)
    check s!"{name} comes back with the same fields" ((← decode name out.trimAscii.toString) == json)
  for row in rows do
    let name ← text row "name"
    let json ← decode name (← text row "invoice")
    if ["L682", "L704", "L707", "L735"].contains name then refused name "invoiceFeatures" json
    else if name == "L762" then refused name "destinationMismatch" json
    else returns name json
  let json ← decode "L382" (← text rows[0]! "invoice")
  let feature := fun (name status : String) => Json.mkObj [(name, .str status)]
  let needed := [feature "payment_secret" "required", feature "variable_length_onion" "required"]
  let listed := fun (features : List Json) => json.setObjVal! "features" (toJson features)
  returns "optional basic_mpp" (listed (feature "basic_mpp" "optional" :: needed ++ [.str "any_optional_bits"]))
  for (name, features) in [("no features", []), ("no onion", needed.take 1), ("a repeated one", needed ++ needed),
      ("no optional bit", needed ++ [.str "any_optional_bits"])] do
    refused name "invoiceFeatures" (listed features)
  refused "two descriptions" "descriptionConflict"
    (json.setObjVal! "description_hash" (.str ("".pushn '0' 64)))
  check "an offset over midnight, a cut fraction, a leap second and no such day"
    (["1970-01-02T00:30:00.1239+01:00", "2016-12-31T23:59:60Z", "2017-02-29T00:00:00Z"].map
      InvoiceJson.timestampMillis == [some 84600123, some 1483228800000, none])
  -- 2017-06-01T10:57:38Z, in other spellings and one second off.
  for (time, same) in [("2017-06-01T12:57:38.0+02:00", true), ("2017-06-01T10:57:39Z", false),
      ("2017-06-01T10:57:38+00:01", false), ("2017-06-01T10:57:38.5Z", false)] do
    let edited := json.setObjVal! "timestamp" (.str time)
    if same then check s!"{time} is accepted" ((← encode edited).1 == 0)
    else refused time "timestampMismatch" edited
  IO.println s!"ln-encode-invoice writes or refuses every field: {rows.size} published invoices"

end CyberkrillTests
