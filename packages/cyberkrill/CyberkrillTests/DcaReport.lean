/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import HttpRustTestSupport

/-! `onchain-dca-report` without Bitcoin Core and without the internet: its figures, its cache
files, its price lookups against the loopback endpoint's transport controls, and what it does
when a price is missing. Nothing here reaches port 8332 or a home directory. -/

namespace CyberkrillTests
open Cyberkrill Lean HttpRustTestSupport DcaReport

private def failedWith {α : Type} (start : String) : Except Error α → Bool
  | .error e => e.message.startsWith start
  | .ok _ => false

private def priced : Except Error DayPrice → Option Rat
  | .ok (.found price) => some price
  | _ => none

private def noPrice (result : Except Error DayPrice) (status : Option UInt32 := some 404) : Bool :=
  match result with
  | .ok (.missing actual) => actual == status
  | _ => false

private def numberAt (value : Json) (path : List String) : Option Rat :=
  (path.foldlM (fun (value : Json) key => (value.getObjVal? key).toOption) value).bind number?

private def nullAt (value : Json) (key : String) : Bool :=
  (value.getObjVal? key).toOption == some Json.null

/-- Two coins written here: one bought at a known price and one on a day without a price. -/
private def bought : Utxo :=
  { txid := "aa", vout := 0, amount := 3 / 2, height := 100, time := some 1704067200,
    date := "2024-01-01" }

private def unpriced : Utxo :=
  { txid := "bb", vout := 1, amount := 1 / 2, height := 99, time := none, date := "2023-12-31" }

def dcaFigures : IO Unit := do
  let coins := [{ bought with price := some (40001 / 2) }, unpriced]
  let metrics := metricsJson coins 30000
  let exact := [("total_btc", (2 : Rat)), ("total_invested", 120003 / 4),
    ("average_cost_per_btc", 40001 / 2), ("current_btc_price", 30000),
    ("current_value", 60000), ("unrealized_profit", 59997 / 4),
    ("unpriced_count", 1), ("unpriced_btc", 1 / 2)]
  for (name, value) in exact do
    check s!"figure {name}" (numberAt metrics [name] == some value)
  -- A repeating quotient is printed to at least 24 places.
  let some percentage := numberAt metrics ["profit_percentage"]
    | throw (IO.userError "assertion failed: profit_percentage")
  let error := percentage - 1999900 / 40001
  check "figure profit_percentage" (-(1 / 10 ^ 20 : Rat) < error && error < 1 / 10 ^ 20)
  check "figure purchases_count and date_range"
    ((metrics.getObjValAs? Nat "purchases_count").toOption == some 2 &&
      (metrics.getObjVal? "date_range").toOption == some (Json.mkObj [
        ("first", .str "2023-12-31"), ("last", .str "2024-01-01")]))
  counted "figures of two coins" (exact.length + 2) 10
  -- Nothing bought at a known price: no division, and no profit although the coin has a value.
  let nothing := metricsJson [unpriced] 30000
  check "figures with no price" (numberAt nothing ["total_invested"] == some 0 &&
    numberAt nothing ["average_cost_per_btc"] == some 0 &&
    numberAt nothing ["profit_percentage"] == some 0 &&
    numberAt nothing ["unrealized_profit"] == some 0 && numberAt nothing ["current_value"] == some 15000)
  let empty := metricsJson [] 30000
  check "figures of no coins" (numberAt empty ["total_btc"] == some 0 &&
    numberAt empty ["current_value"] == some 0 && numberAt empty ["profit_percentage"] == some 0 &&
    (empty.getObjVal? "date_range").toOption == some (Json.mkObj [("first", .str ""), ("last", .str "")]))
  -- A loss with every coin priced: the whole object, to the last digit.
  let loss := metricsJson [{ bought with price := some 40000 }] 30000
  check "figures of a loss" (loss.compress == "{\"average_cost_per_btc\":40000,\"current_btc_price\":30000," ++
    "\"current_value\":45000,\"date_range\":{\"first\":\"2024-01-01\",\"last\":\"2024-01-01\"}," ++
    "\"profit_percentage\":-25,\"purchases_count\":1,\"total_btc\":1.5,\"total_invested\":60000," ++
    "\"unpriced_btc\":0,\"unpriced_count\":0,\"unrealized_profit\":-15000}")
  IO.println "figures without a price, without coins and at a loss: 3/3"
  let coin := Utxo.json { bought with price := some (40001 / 2) }
  check "a priced coin" (numberAt coin ["amount_btc"] == some (3 / 2) &&
    numberAt coin ["price_at_purchase"] == some (40001 / 2) &&
    numberAt coin ["cost_basis"] == some (120003 / 4) && numberAt coin ["block_time"] == some 1704067200 &&
    (coin.getObjValAs? String "txid").toOption == some "aa" &&
    (coin.getObjValAs? Nat "block_height").toOption == some 100)
  let coin := Utxo.json unpriced
  check "an unpriced coin" (nullAt coin "price_at_purchase" && nullAt coin "cost_basis" &&
    nullAt coin "block_time" && (coin.getObjValAs? Nat "vout").toOption == some 1)
  check "date range skips unknown days" (dateRange [{ unpriced with date := "unknown" }] == ("", "") &&
    dateRange [{ unpriced with date := "unknown" }, bought, unpriced, bought] ==
      ("2023-12-31", "2024-01-01"))
  IO.println "coins and date range: 3/3"
  -- Numbers are printed exactly, or to 24 places when they repeat.
  check "exact printing" ((render (-3 / 2)).compress == "-1.5" && (render 0).compress == "0" &&
    (render (1 / 3)).compress == "0.333333333333333333333333" &&
    (render (123456789012345678901234567890 / 100000000)).compress == "1234567890123456789012.3456789")
  IO.println "exact printing: 1/1"
  -- The day of a block time agrees with the standard library's calendar across the whole
  -- range of a 32-bit block time and on to year 9999.
  let mut days := 0
  for step in [:4000] do
    for seconds in [step * 1073741, 4294967295 + step * 62270000] do
      if seconds < 253402300800 then
        let time := Std.Time.DateTime.ofTimestampWithZone
          (Std.Time.Timestamp.ofSecondsSinceUnixEpoch (.ofInt seconds)) .UTC
        check s!"day of {seconds}" (dateOfSeconds seconds == time.format "uuuu-MM-dd")
        days := days + 1
  check "days checked" (days == 8000)
  check "a time no block carries" (dateOfSeconds 253402300800 == "unknown" &&
    dateOfSeconds 18446744073709551615 == "unknown")
  IO.println s!"days agreeing with the standard calendar: {days}/{days}"
  let today ← DcaReport.today
  check "today is a day" ((today.splitOn "-").map (·.length) == [4, 2, 2])
  check "the backend field" (backend (some "/a\tb\"c\\d\x01e\x7f'é\n") ==
      "BitcoinCore { bitcoin_dir: \"/a\\tb\\\"c\\\\d\\u{1}e\\u{7f}'é\\n\" }" &&
    backend (some "") == "BitcoinCore { bitcoin_dir: \"\" }" &&
    backend none == "BitcoinCore { rpc_credentials }")
  check "the history address of a day" (
    historyQuery historyUrl "2024-01-31" ==
      some "https://api.coingecko.com/api/v3/coins/bitcoin/history?date=31-01-2024" &&
    historyQuery historyUrl "unknown" == none && historyQuery historyUrl "2024-01" == none &&
    historyQuery historyUrl "2024-01-31-00" == none)
  check "currency codes" (["usd", "EUR", "brl", "x", "abcdefgh12345678"].all currencyValid &&
    !["", "../x", "us d", "us/d", "usd\n", "abcdefgh123456789", "üsd", "us.d"].any currencyValid)
  let directory := fun rpc home => (cookieDirectory rpc home).toOption
  check "where the cookie is read" (
    directory {} (some "/example/account") == some (some "/example/account/.bitcoin") &&
    directory {} (some "/example/account/") == some (some "/example/account/.bitcoin") &&
    directory {} (some "") == some (some ".bitcoin") &&
    failedWith "dcaHome:" (cookieDirectory {} none) &&
    directory { bitcoinDir := some "given" } none == some (some "given") &&
    directory { user := some "u", password := some "p" } none == some none &&
    directory { user := some "u" } (some "/example/account") == some none)
  -- A cookie that cannot be read stops the report only when its directory was named.
  IO.FS.withTempDir fun home => do
    for (named, error, warning) in [(none, "rpcTransport:", "warning: rpcCookie: "), (some home.toString, "rpcCookie:", "")] do
      let told ← IO.mkRef ""
      let result ← generate { descriptor := "raw(51)", rpc := { bitcoinDir := named } } {
        home := pure (some home.toString)
        call := fun client _ _ => return .error (client.refusal.getD .transport) } (fun text => told.modify (· ++ text))
      check s!"cookie directory {named}" (failedWith error result && (← told.get).startsWith warning &&
        (← told.get).isEmpty == warning.isEmpty)
  IO.println "day, backend, address, currency and cookie rules: 6/6"
  -- A history answer written here, and what is refused before or after it is parsed.
  let answer ← getOk "history answer" (JsonBounds.parse
    "{\"id\":\"bitcoin\",\"market_data\":{\"current_price\":{\"usd\":42000.5,\"eur\":\"x\",\"brl\":2e5}}}".toUTF8)
  check "the price in a history answer" (priceOf answer "usd" == some (84001 / 2) &&
    priceOf answer "USD" == some (84001 / 2) && priceOf answer "brl" == some 200000 &&
    priceOf answer "eur" == none && priceOf answer "gbp" == none &&
    priceOf (Json.mkObj [("market_data", .null)]) "usd" == none)
  let refusals := [("1e1025", "JSON bounds"), ("{\"a\":1e400}", "numeric range"),
    (String.ofList (List.replicate 128 '[' ++ List.replicate 128 ']'), "JSON bounds"),
    ("{\"a\":", "JSON parse"), ("", "JSON parse"),
    (String.ofList (List.replicate 1048577 ' '), "bytes")]
  for (text, reason) in refusals do
    check s!"refused JSON: {reason}" (match JsonBounds.parse text.toUTF8 with
      | .error actual => actual == reason
      | .ok _ => false)
  check "refused JSON: UTF-8" (match JsonBounds.parse ⟨#[0xff, 0xfe]⟩ with
    | .error reason => reason == "UTF-8"
    | .ok _ => false)
  check "accepted JSON at the limits" (
    (JsonBounds.parse (String.ofList (List.replicate 127 '[' ++ List.replicate 127 ']')).toUTF8).isOk &&
    (JsonBounds.parse "[1e308,-1e308,1e-1024,0e1024]".toUTF8).isOk &&
    !(JsonBounds.parse "[0e99999]".toUTF8).isOk)
  counted "history answers read and refused" (refusals.length + 3) 9
  let checkScan := fun (label : String) (scanJson : String) => do
    let scan ← getOk label (Json.parse scanJson)
    return scanResult scan
  check "aborted scantxoutset fails even with partial unspents"
    (failedWith "dcaRpc: Scan did not complete"
      (← checkScan "aborted scan" "{\"success\":false,\"bestblock\":\"tip\",\"unspents\":[{\"txid\":\"a\",\"vout\":0,\"amount\":1}]}"))
  check "scantxoutset without success fails"
    (failedWith "dcaRpc: Scan did not complete"
      (← checkScan "missing success" "{\"bestblock\":\"tip\",\"unspents\":[]}"))
  check "scantxoutset without bestblock fails"
    (failedWith "dcaRpc: Missing bestblock"
      (← checkScan "missing bestblock" "{\"success\":true,\"unspents\":[]}"))
  check "non-array scantxoutset unspents fails"
    (failedWith "dcaRpc: Missing unspents"
      (← checkScan "non-array unspents" "{\"success\":true,\"bestblock\":\"tip\",\"unspents\":\"not-an-array\"}"))
  check "completed empty scantxoutset returns tip and entries"
    ((← checkScan "completed empty scan" "{\"success\":true,\"bestblock\":\"tip0\",\"unspents\":[]}").toOption.map (·.1) == some "tip0")
  for (coin, read) in [("{\"txid\":\"a\",\"vout\":1,\"amount\":0.5}", true), ("{\"txid\":\"a\",\"vout\":1}", false),
      ("{\"txid\":\"a\",\"amount\":0.5}", false), ("{\"txid\":\"a\",\"vout\":4294967296,\"amount\":0.5}", false)] do
    let coin ← getOk "scanned coin" (Json.parse coin)
    check s!"a scanned coin is read whole or refused: {coin.compress}" (match scannedCoin coin with
      | .ok (_, vout, amount) => read && vout == 1 && amount == 1 / 2
      | .error e => !read && e.message == "dcaRpc: Malformed coin")
  let mergedOk := mergeScans [("tip0", #[Json.str "a"]), ("tip0", #[Json.str "b"])]
  check "mergeScans combines branches from the same tip"
    (mergedOk.toOption == some #[Json.str "a", Json.str "b"])
  check "mergeScans refuses mismatched tips"
    (failedWith "dcaRpc: Chain tip changed during scan"
      (mergeScans [("tip0", #[]), ("tip1", #[])]))

def dcaCache : IO Unit := do
  let root ← IO.FS.createTempDir
  try
    let directory := (root / "nested" / "cache").toString
    let warnings ← IO.mkRef #[]
    let warn := fun (text : String) => warnings.modify (·.push text)
    -- Written, then read back exactly; the file is named after the lower-case currency.
    writeCache directory "USD" "2024-01-01" (84001 / 2) warn
    let path := cacheFile directory "USD" "2024-01-01"
    check "cache file name" (path.toString == directory ++ "/btc_usd_2024-01-01.json" && (← path.pathExists))
    let written ← getOk "cache file JSON" (Json.parse (← IO.FS.readFile path))
    check "cache file fields" (written == Json.mkObj [("date", .str "2024-01-01"),
      ("currency", .str "USD"), ("price", .num ⟨420005, 1⟩)])
    check "cache read back" ((← readCache "2024-01-01" "USD" path).toOption == some (84001 / 2) && (← warnings.get).isEmpty)
    check "cache write leaves no temp files"
      ((← (System.FilePath.mk directory).readDir).map (·.fileName) == #["btc_usd_2024-01-01.json"])
    writeCache directory "usd" "2024-01-04" 10000 warn
    let snapshot := System.FilePath.mk directory / "snapshot.json"
    IO.FS.hardLink (cacheFile directory "usd" "2024-01-04") snapshot
    writeCache directory "usd" "2024-01-04" 20000 warn
    check "cache overwrite replaces inode atomically" (
      (← readCache "2024-01-04" "usd" (cacheFile directory "usd" "2024-01-04")).toOption == some 20000 &&
      (← readCache "2024-01-04" "usd" snapshot).toOption == some 10000 &&
      (← (System.FilePath.mk directory).readDir).all (fun e => !e.fileName.endsWith ".tmp") &&
      (← warnings.get).isEmpty)
    IO.FS.removeFile snapshot
    -- A file as the Reference writes it.
    IO.FS.writeFile (cacheFile directory "eur" "2024-01-01")
      "{\n  \"date\": \"2024-01-01\",\n  \"currency\": \"eur\",\n  \"price\": 38123.456789\n}"
    check "cache in the Reference's layout"
      ((← readCache "2024-01-01" "eur" (cacheFile directory "eur" "2024-01-01")).toOption == some (38123456789 / 1000000))
    -- A cache hit asks nothing and waits for nothing.
    let asked ← IO.mkRef 0
    let context : Context := {
      request := fun _ => do asked.modify (· + 1); return .error (.connect 7 "refused")
      sleep := fun _ => asked.modify (· + 1) }
    let hit ← historical context {} "2024-01-01" "Usd" (some directory) warn
    check "cache hit without a request" (priced hit == some (84001 / 2) && (← asked.get) == 0)
    -- A file that is there but holds no price is refused, never taken for a missing price.
    let corrupt := [("", "dcaCache: JSON parse"), ("not json", "dcaCache: JSON parse"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"usd\"}", "dcaCache: price"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"usd\",\"price\":\"42000\"}", "dcaCache: price"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"usd\",\"price\":null}", "dcaCache: price"),
      ("{\"date\":20240102,\"currency\":\"usd\",\"price\":1}", "dcaCache: date"),
      ("{\"date\":\"2024-01-02\",\"price\":1}", "dcaCache: currency"),
      ("[\"2024-01-02\",\"usd\",1]", "dcaCache: date"),
      ("{\"date\":\"2024-01-01\",\"currency\":\"usd\",\"price\":1}", "dcaCache: date"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"eur\",\"price\":1}", "dcaCache: currency"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"usd\",\"price\":1e400}", "dcaCache: numeric range"),
      ("{\"date\":\"2024-01-02\",\"currency\":\"usd\",\"price\":1e9999}", "dcaCache: JSON bounds"),
      (String.ofList (List.replicate 200 '['), "dcaCache: JSON bounds"),
      (String.ofList (List.replicate 1048577 ' ') ++ "{\"date\":\"d\",\"currency\":\"usd\",\"price\":1}",
        "dcaCache: bytes")]
    for (text, message) in corrupt do
      IO.FS.writeFile (cacheFile directory "usd" "2024-01-02") text
      let result ← historical context {} "2024-01-02" "usd" (some directory) warn
      check s!"corrupt cache: {message}" ((match result with
        | .error e => e.message == message ++ " (" ++ (cacheFile directory "usd" "2024-01-02").toString ++ ")"
        | .ok _ => false) && (← asked.get) == 0)
    IO.FS.writeBinFile (cacheFile directory "usd" "2024-01-02") ⟨#[0x7b, 0xff, 0x7d]⟩
    check "corrupt cache: UTF-8"
      (failedWith "dcaCache: UTF-8" (← historical context {} "2024-01-02" "usd" (some directory) warn))
    check "missing cache file" (failedWith "dcaCache: read failed" (← readCache "2024-01-02" "usd" (root / "absent.json")))
    counted "corrupt cache files refused" (corrupt.length + 2) 16
    -- A cache that cannot be written is a warning.
    IO.FS.writeFile (root / "file") "in the way"
    writeCache (root / "file" / "below").toString "usd" "2024-01-03" 1 warn
    IO.FS.createDirAll (root / "taken" / "btc_usd_2024-01-03.json")
    writeCache (root / "taken").toString "usd" "2024-01-03" 1 warn
    check "cache warnings" ((← warnings.get) == #["dcaCacheWarning: Failed to create cache directory\n",
      "dcaCacheWarning: Failed to write cache file\n"])
    check "failed cache rename cleans up temp file"
      ((← (root / "taken").readDir).map (·.fileName) == #["btc_usd_2024-01-03.json"])
    -- Force a real write failure after exclusive creation. The first candidate name belongs to us.
    let limited := root / "limited"
    IO.FS.createDir limited
    let child ← IO.Process.output { cmd := "sh", args := #["-ec", r#"
printf keep > "$1/.cyberkrill-$$-0.tmp"
trap '' XFSZ
ulimit -f 0
exec "$0" --write-cache "$1"
"#, (← IO.appPath).toString, limited.toString] }
    let #[saved] ← limited.readDir | throw (IO.userError "wrong files after failed cache write")
    check "failed write removes only its own temporary file"
      (child.exitCode == 0 && child.stderr == "dcaCacheWarning: Failed to write cache file\n" &&
        (← IO.FS.readFile saved.path) == "keep")
    -- Numeric-boundary cacheability: a price whose serialized cache entry stays within
    -- JsonBounds round-trips through writeCache/readCache; one whose serialized exponent exceeds
    -- 1024 warns instead of publishing an unreadable cache file that would fail the next run.
    let boundaryWarnings ← IO.mkRef #[]
    let boundaryWarn := fun (text : String) => boundaryWarnings.modify (·.push text)
    writeCache directory "usd" "2024-01-05" (ofNumber ⟨1, 1034⟩) boundaryWarn
    check "boundary price round-trips through cache" (
      (← boundaryWarnings.get).isEmpty &&
      (← (cacheFile directory "usd" "2024-01-05").pathExists) &&
      (← readCache "2024-01-05" "usd" (cacheFile directory "usd" "2024-01-05")).toOption ==
        some (ofNumber ⟨1, 1034⟩))
    writeCache directory "usd" "2024-01-06" (ofNumber ⟨1, 1035⟩) boundaryWarn
    check "uncacheable boundary price warns without corrupting cache" (
      (encodeCache "usd" "2024-01-06" (ofNumber ⟨1, 1035⟩)).isNone &&
      !(← (cacheFile directory "usd" "2024-01-06").pathExists) &&
      (← boundaryWarnings.get) == #["dcaCacheWarning: Failed to write cache file\n"])
    let repeating := (1 : Rat) / 3
    writeCache directory "usd" "2024-01-07" repeating boundaryWarn
    check "repeating price reads back at 24 fractional places" (
      (← readCache "2024-01-07" "usd" (cacheFile directory "usd" "2024-01-07")).toOption ==
        some (ofNumber ⟨333333333333333333333333, 24⟩))
    let some bytes := encodeCache "usd" "2024-01-07" 100
      | throw (IO.userError "failed to encode cache entry for price mismatch check")
    check "cache price must match for the same date and currency"
      ((cachedPrice "2024-01-07" "usd" bytes).toOption == some 100 &&
        (checkCache "usd" "2024-01-07" 100 bytes).map (·.data) == some bytes.data &&
        (checkCache "usd" "2024-01-07" 101 bytes).isNone)
    IO.println "cache written, replaced, read, hit, bounded and warned about: 13/13"
  finally
    IO.FS.removeDirAll root

/-- Price lookups against the loopback endpoint. It stands for no service: it answers with a
status, a redirect or an interim head as the path asks, and echoes the empty request body. -/
def dcaLookups : IO Unit := withEndpoint false fun endpoint => do
  let urls ← IO.mkRef #[]
  let agents ← IO.mkRef #[]
  let sleeps ← IO.mkRef #[]
  let warnings ← IO.mkRef #[]
  let warn := fun (text : String) => warnings.modify (·.push text)
  let context := fun (path : String) => ({
    history := endpoint.url ++ path
    request := fun req => do
      urls.modify (·.push ((req.url.splitOn endpoint.url).getD 1 req.url))
      agents.modify (· ++ (req.headers.filter (·.1 == "User-Agent")).map (·.2))
      HttpRust.request req
    sleep := fun ms => sleeps.modify (·.push ms)
    today := pure "2024-01-02" } : Context)
  let lookup := fun (path date : String) => do
    urls.set #[]
    sleeps.set #[]
    historical (context path) { totalMs := some 5000 } date "usd" none warn
  -- An answer that is not a success is a day without a price, after one request and one wait.
  let result ← lookup "/status-404" "2024-01-31"
  check "no price for an error status" (noPrice result &&
    (← urls.get) == #["/status-404?date=31-01-2024"] && (← sleeps.get) == #[300] &&
    (← agents.get) == #["cyberkrill/1.8.1"])
  check "no price for a throttled lookup" (noPrice (← lookup "/status-429" "2024-01-31") (some 429))
  -- A date that is not a day asks nothing.
  let result ← lookup "/status-404" "unknown"
  check "no price for an unknown day" (noPrice result none && (← urls.get).isEmpty && (← sleeps.get).isEmpty)
  -- A success that is not JSON is an error, not a missing price.
  check "an answer that is not JSON" (failedWith "dcaHistoryJson: JSON parse" (← lookup "/empty" "2024-01-31"))
  -- Only the final head's Location is followed: the interim head's fields are not seen.
  let result ← lookup "/early-hints" "2024-01-31"
  check "redirect after an interim head" (noPrice result &&
    (← urls.get) == #["/early-hints?date=31-01-2024", "/status-404/final"] && (← sleeps.get) == #[300])
  let _ ← lookup "/early-hints-location" "2024-01-31"
  check "an interim Location is never followed" (!(← urls.get).contains "/stall")
  for (location, expected) in [("HTTP://other.example:8080/path?q", "dcaHistoryInsecureUrl: other.example"),
      ("https://other.example/x", "https://other.example/x"), ("//other.example/x", "https://other.example/x"),
      ("/x", "https://a.example/x")] do
    check s!"price redirect {location}" (match historyRedirect "https://a.example/" location with
      | .error e => e.message == expected | .ok next => next == some expected)
  -- Up to ten redirects are followed; the eleventh is refused.
  let result ← lookup "/redirect-3/status-404" "2024-01-31"
  check "three redirects" (noPrice result && (← urls.get) == #["/redirect-3/status-404?date=31-01-2024",
    "/redirect-2/status-404", "/redirect-1/status-404", "/redirect-0/status-404"])
  let result ← lookup "/redirect-10/status-404" "2024-01-31"
  check "ten redirects" (noPrice result && (← urls.get).size == 11)
  let result ← lookup "/redirect-11/status-404" "2024-01-31"
  check "eleven redirects" (failedWith "dcaHistoryTransport: redirect limit" result &&
    (← urls.get).size == 11 && (← sleeps.get) == #[300])
  -- A redirect status without a Location is the answer itself.
  check "a redirect status without a Location" (noPrice (← lookup "/status-302" "2024-01-31") (some 302))
  -- No connection at all is an error.
  let closedUrl := s!"http://127.0.0.1:{endpoint.closedPort}/x"
  let closed : Context := { history := closedUrl, sleep := fun _ => pure () }
  check "a refused connection" (failedWith "dcaHistoryTransport: connect"
    (← historical closed { totalMs := some 5000 } "2024-01-31" "usd" none warn))
  IO.println "price lookups at the endpoint: 11/11"
  -- The report: today's price is required; a coin's day without a price is a warning.
  let root ← IO.FS.createTempDir
  try
    let directory := root.toString
    let args : Args := {
      descriptor := "addr(synthetic)", cacheDir := some directory
      timeouts := { totalMs := some 5000 } }
    let run := fun (coins : Array Utxo) => do
      urls.set #[]
      warnings.set #[]
      DcaReport.report args (context "/status-429") warn (backend (some "dir")) coins
    -- No price for today, cached or found: the report fails, with no warning about any coin.
    let result ← run #[bought]
    check "missing current price" (failedWith ("dcaCurrentPrice: Failed to fetch current price " ++
        "(the price history answered status 429)") result &&
      (← urls.get) == #["/status-429?date=02-01-2024"] && (← warnings.get).isEmpty)
    writeCache directory "usd" "2024-01-02" 30000 warn
    writeCache directory "usd" "2024-01-01" (40001 / 2) warn
    let result ← run #[bought, unpriced]
    let report ← getOk "report with a missing day" result
    let coins := (report.getObjValAs? (Array Json) "utxos").toOption.getD #[]
    check "missing purchase price" (
      (← warnings.get) == #["No historical price found for 2023-12-31 (the price history answered status 429)\n",
        "The profit leaves out coins without a purchase price: 1, holding 0.5 BTC\n"] &&
      (← urls.get) == #["/status-429?date=31-12-2023"] && coins.size == 2 &&
      numberAt coins[0]! ["cost_basis"] == some (120003 / 4) &&
      nullAt coins[1]! "price_at_purchase" && nullAt coins[1]! "cost_basis" &&
      numberAt report ["metrics", "total_invested"] == some (120003 / 4) &&
      numberAt report ["metrics", "unrealized_profit"] == some (59997 / 4) &&
      numberAt report ["metrics", "current_btc_price"] == some 30000 &&
      (report.getObjVal? "report_date").toOption == some (.str "2024-01-02") &&
      (report.getObjVal? "currency").toOption == some (.str "usd") &&
      (report.getObjVal? "descriptor").toOption == some (.str "addr(synthetic)") &&
      (report.getObjVal? "backend").toOption == some (.str "BitcoinCore { bitcoin_dir: \"dir\" }"))
    -- Every price cached: nothing is asked.
    let result ← run #[bought]
    check "a fully cached report" (result.toOption.isSome && (← urls.get).isEmpty && (← warnings.get).isEmpty)
    -- Today's date and repeated dates use one lookup per day, and stale coin prices are cleared.
    let result ← run #[{ bought with date := "2024-01-02" }, { unpriced with price := some 999 }, unpriced]
    let dedup ← getOk "report deduplication and cleared stale price" result
    let dedupCoins := (dedup.getObjValAs? (Array Json) "utxos").toOption.getD #[]
    check "dedup dates and cleared stale price" (
      (← urls.get) == #["/status-429?date=31-12-2023"] &&
      (← warnings.get) == #["No historical price found for 2023-12-31 (the price history answered status 429)\n",
        "No historical price found for 2023-12-31 (the price history answered status 429)\n",
        "The profit leaves out coins without a purchase price: 2, holding 1 BTC\n"] &&
      dedupCoins.size == 3 &&
      numberAt dedupCoins[0]! ["price_at_purchase"] == some 30000 &&
      nullAt dedupCoins[1]! "price_at_purchase" && nullAt dedupCoins[1]! "cost_basis" &&
      nullAt dedupCoins[2]! "price_at_purchase" && nullAt dedupCoins[2]! "cost_basis")
    -- A corrupt file for today's price stops the report.
    IO.FS.writeFile (cacheFile directory "usd" "2024-01-02") "{}"
    check "corrupt current price" (failedWith "dcaCache:" (← run #[bought]) && (← urls.get).isEmpty)
    IO.println "current price required, missing day warned about: 5/5"
  finally
    IO.FS.removeDirAll root

/-- The command with a Core client that fails: what it is given, and that it asks nothing and
writes nothing once it is refused. -/
def dcaCommand : IO Unit := do
  let events ← IO.mkRef #[]
  let services := fun (home : Option String) => { productionServices with
    writeOrdinaryFile := fun _ _ _ => do
      events.modify (·.push "write")
      throw (IO.userError "unexpected output file")
    dca := {
      home := pure home
      client := fun flags => do
        events.modify (·.push s!"client {flags.url} {flags.bitcoinDir} {flags.user} {flags.password}")
        return { url := "http://192.0.2.1:9" }
      call := fun _ method _ => do
        events.modify (·.push method)
        return .error .transport
      request := fun _ => do
        events.modify (·.push "history")
        return .error (.connect 7 "refused")
      sleep := fun _ => pure ()
      today := pure "2024-01-02" } }
  let base := ["onchain-dca-report", "--descriptor", "addr(synthetic)", "-o", "unused"]
  -- The first call is `getblockchaininfo`; its failure ends the command before any output file.
  let cases := [
    ([], some "/example/account", "rpcTransport:",
      #["client http://127.0.0.1:8332 (some /example/account/.bitcoin) none none", "getblockchaininfo"]),
    (["--bitcoin-dir", "given", "--rpc-url", "http://192.0.2.1:9"], none, "rpcTransport:",
      #["client http://192.0.2.1:9 (some given) none none", "getblockchaininfo"]),
    (["--rpc-user=user", "--rpc-password=password"], none, "rpcTransport:",
      #["client http://127.0.0.1:8332 none (some user) (some password)", "getblockchaininfo"]),
    ([], none, "dcaHome:", #[]),
    (["--currency", "../x"], some "/example/account", "invalidCurrency:", #[]),
    (["--bitcoin-dir", "given", "--rpc-user", "user"], some "/example/account", "rpcFlagConflict:", #[]),
    (["--bitcoin-dir", "given", "--rpc-password", "password"], some "/example/account", "rpcFlagConflict:", #[]),
    (["--electrum", "ssl://electrum.invalid:50002"], some "/example/account", "unsupportedBackend:", #[]),
    (["--esplora", "https://esplora.invalid/api"], some "/example/account", "unsupportedBackend:", #[]),
    (["--bitcoin-dir", "given", "--electrum", "ssl://electrum.invalid:50002"], some "/example/account",
      "unsupportedBackend:", #[]),
    (["--descriptor", "addr(again)"], some "/example/account", "invalidArguments:", #[]),
    (["--cache-dir"], some "/example/account", "invalidArguments:", #[]),
    (["--cache-dir", "-x"], some "/example/account", "invalidArguments:", #[])]
  for (extra, home, error, expected) in cases do
    events.set #[]
    let (status, out, err) ← runCase (services home) (base ++ extra)
    check s!"report refusal {extra}: {err} {← events.get}"
      (status == 1 && out.isEmpty && err.startsWith error && (← events.get) == expected)
  events.set #[]
  let (status, out, err) ← runCase (services (some "/example/account")) ["onchain-dca-report", "-o", "unused"]
  check "report without a descriptor"
    (status == 1 && out.isEmpty && err.startsWith "invalidArguments:" && (← events.get).isEmpty)
  counted "report refusals before any output" (cases.length + 1) 14

end CyberkrillTests
