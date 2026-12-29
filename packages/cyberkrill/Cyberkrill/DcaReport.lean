/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.CoreRpc
import Bitcoin.Hex
import Cyberkrill.Fiat
import Cyberkrill.JsonBounds
import Cyberkrill.SecureUrl
import Cyberkrill.PrivateOutput
import Std.Time

/-! # `onchain-dca-report`

What the coins of a descriptor cost on the days they were bought and what they are worth today.
Bitcoin Core finds the coins and the blocks that confirmed them; CoinGecko's history gives one
price for each day. Amounts and prices are exact rationals from the JSON text to the report. -/

namespace Cyberkrill.DcaReport
open Lean

structure Args where
  descriptor : String
  rpc : RpcFlags := {}
  currency : String := "usd"
  cacheDir : Option String := none
  output : Option String := none
  timeouts : TimeoutConfig := {}

private def failure (message : String) : Error := .onchain message

/-! ## Exact numbers -/

/-- The exact value of a JSON number. -/
def ofNumber (n : JsonNumber) : Rat := (n.mantissa : Rat) / ((10 ^ n.exponent : Nat) : Rat)

/-- The exact value of a JSON number inside binary64's finite range; nothing else is read. -/
def number? : Json → Option Rat
  | .num n => if JsonBounds.finite n then some (ofNumber n) else none
  | _ => none

/-- A rational as a JSON number, under the exact decimal policy of the other commands: every
digit of a terminating decimal, at least 24 places of a repeating one. -/
def render (value : Rat) : Json :=
  match (Exact.mk value.num.natAbs value.den).json with
  | .num n => .num { n with mantissa := if value.num < 0 then -n.mantissa else n.mantissa }
  | other => other

/-! ## Coins and metrics -/

/-- One unspent output, with the price of its day once that is known. -/
structure Utxo where
  txid : String
  vout : Nat
  /-- In bitcoin. -/
  amount : Rat
  height : Nat
  time : Option Nat
  date : String
  price : Option Rat := none
  deriving Inhabited

/-- What the coin cost: its amount at the price of its day. -/
def Utxo.cost (utxo : Utxo) : Option Rat := utxo.price.map (utxo.amount * ·)

def Utxo.json (utxo : Utxo) : Json := Json.mkObj [
  ("txid", .str utxo.txid), ("vout", toJson utxo.vout), ("amount_btc", render utxo.amount),
  ("block_height", toJson utxo.height), ("block_time", toJson utxo.time),
  ("date", .str utxo.date),
  ("price_at_purchase", (utxo.price.map render).getD .null),
  ("cost_basis", (utxo.cost.map render).getD .null)]

/-- The sum of a list of rationals. -/
def total (values : List Rat) : Rat := values.foldr (· + ·) 0

/-- All the bitcoin. -/
def totalBtc (utxos : List Utxo) : Rat := total (utxos.map (·.amount))

/-- What the coins with a known price cost. -/
def totalInvested (utxos : List Utxo) : Rat := total (utxos.map fun utxo => utxo.cost.getD 0)

/-- The bitcoin with a known price. -/
def covered (utxos : List Utxo) : Rat :=
  total ((utxos.filter (·.price.isSome)).map (·.amount))

/-- The coins without a known price. -/
def unpriced (utxos : List Utxo) : List Utxo := utxos.filter (·.price.isNone)

structure Metrics where
  totalBtc : Rat
  totalInvested : Rat
  averageCost : Rat
  currentPrice : Rat
  currentValue : Rat
  unrealizedProfit : Rat
  profitPercentage : Rat
  unpricedCount : Nat
  unpricedBtc : Rat

/-- The report's figures. The profit and the average are taken over the bitcoin with a known price
and the percentage over what was invested. The average and the percentage are zero when their
divisor is not positive, never a division by it. The value is that of all the bitcoin. -/
def metrics (utxos : List Utxo) (current : Rat) : Metrics :=
  let invested := totalInvested utxos
  let profit := covered utxos * current - invested
  { totalBtc := totalBtc utxos
    totalInvested := invested
    averageCost := if 0 < covered utxos then invested / covered utxos else 0
    currentPrice := current
    currentValue := totalBtc utxos * current
    unrealizedProfit := profit
    profitPercentage := if 0 < invested then profit / invested * 100 else 0
    unpricedCount := (unpriced utxos).length
    unpricedBtc := total ((unpriced utxos).map (·.amount)) }

/-- The earliest and the latest known day; `YYYY-MM-DD` orders as text. -/
def dateRange (utxos : List Utxo) : String × String :=
  let dates := (utxos.filter (·.date != "unknown")).map (·.date)
  match dates with
  | [] => ("", "")
  | date :: rest =>
    (rest.foldl (fun a b => if b < a then b else a) date,
      rest.foldl (fun a b => if a < b then b else a) date)

def metricsJson (utxos : List Utxo) (current : Rat) : Json :=
  let m := metrics utxos current
  let range := dateRange utxos
  Json.mkObj [
    ("total_btc", render m.totalBtc), ("total_invested", render m.totalInvested),
    ("average_cost_per_btc", render m.averageCost),
    ("current_btc_price", render m.currentPrice), ("current_value", render m.currentValue),
    ("unrealized_profit", render m.unrealizedProfit),
    ("profit_percentage", render m.profitPercentage),
    ("purchases_count", toJson utxos.length),
    ("unpriced_count", toJson m.unpricedCount), ("unpriced_btc", render m.unpricedBtc),
    ("date_range", Json.mkObj [("first", .str range.1), ("last", .str range.2)])]

/-! ## Days -/

private def pad (width n : Nat) : String :=
  let digits := toString n
  String.ofList (List.replicate (width - digits.length) '0') ++ digits

/-- The UTC day of a time in seconds since 1970, as `YYYY-MM-DD`, in the proleptic Gregorian
calendar. A time from year 10000 on, which no block carries, is `unknown`. -/
def dateOfSeconds (seconds : Nat) : String :=
  if seconds ≥ 253402300800 then "unknown" else
    -- Days since 0000-03-01, then the 400-year era and the day within it.
    let z := seconds / 86400 + 719468
    let era := z / 146097
    let doe := z % 146097
    let yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp := (5 * doy + 2) / 153
    let day := doy - (153 * mp + 2) / 5 + 1
    let month := if mp < 10 then mp + 3 else mp - 9
    let year := yoe + era * 400 + (if month ≤ 2 then 1 else 0)
    pad 4 year ++ "-" ++ pad 2 month ++ "-" ++ pad 2 day

def today : IO String := do
  let now ← Std.Time.Timestamp.now
  return dateOfSeconds now.toSecondsSinceUnixEpoch.val.toNat

/-! ## The `backend` field -/

/-- One character as Rust's `Debug` writes it inside a string, for ASCII: the named escapes,
`\u{..}` for the other control characters, and every other character as it is. -/
def escapeChar (c : Char) : String :=
  if c == '\n' then "\\n" else if c == '\r' then "\\r" else if c == '\t' then "\\t"
  else if c == '\x00' then "\\0" else if c == '\\' then "\\\\" else if c == '"' then "\\\""
  else if c.toNat < 32 || c.toNat == 127 then
    "\\u{" ++ String.ofList (Nat.toDigits 16 c.toNat) ++ "}"
  else String.singleton c

/-- The Reference prints its backend with Rust's `Debug`. A cookie directory is named the same
way; credentials given as flags, which the Reference does not take, are named without the URL. -/
def backend : Option String → String
  | some directory =>
    "BitcoinCore { bitcoin_dir: \"" ++ String.join (directory.toList.map escapeChar) ++ "\" }"
  | none => "BitcoinCore { rpc_credentials }"

/-! ## Prices -/

def historyUrl : String := "https://api.coingecko.com/api/v3/coins/bitcoin/history"

/-- What the command reaches the outside through. Nothing here is a flag or an environment
variable of the released command. -/
structure Context where
  history : String := historyUrl
  request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.Response) :=
    HttpRust.request
  client : RpcFlags → IO CoreRpc.Client := CoreRpc.Client.ofFlags
  call : CoreRpc.Client → String → Array Json → IO (Except CoreRpc.Error Json) :=
    fun client method params => client.call method params
  today : IO String := today
  sleep : UInt32 → IO Unit := fun ms => IO.sleep ms
  now : IO Nat := IO.monoMsNow
  home : IO (Option String) := IO.getEnv "HOME"
  /-- Told the path of each price file looked up in the cache. -/
  noteCache : System.FilePath → IO Unit := fun _ => pure ()

/-- A currency code is one to sixteen ASCII letters or digits. It becomes part of a cache file's
name, so nothing that could leave the cache directory is taken. -/
def currencyValid (currency : String) : Bool :=
  let chars := currency.toList
  !chars.isEmpty && chars.length ≤ 16 && chars.all fun c => c.toNat < 128 && c.isAlphanum

def cacheFile (directory currency date : String) : System.FilePath :=
  System.FilePath.mk directory / s!"btc_{currency.toLower}_{date}.json"

/-- The price in a cache file's text: an object whose `date` matches `expectedDate`, whose
`currency` matches `expectedCurrency` case-insensitively, and whose `price` is a finite JSON
number. -/
def cachedPrice (expectedDate expectedCurrency : String) (bytes : ByteArray) : Except Error Rat :=
  match JsonBounds.parse bytes with
  | .error reason => .error (failure ("dcaCache: " ++ reason))
  | .ok value =>
    match (value.getObjValAs? String "date").toOption with
    | none => .error (failure "dcaCache: date")
    | some date =>
      if date == expectedDate then
        match (value.getObjValAs? String "currency").toOption with
        | none => .error (failure "dcaCache: currency")
        | some currency =>
          if currency.toLower == expectedCurrency.toLower then
            match (value.getObjVal? "price").toOption.bind number? with
            | none => .error (failure "dcaCache: price")
            | some price => .ok price
          else .error (failure "dcaCache: currency")
      else .error (failure "dcaCache: date")

/-- Read a cache file, stopping one byte past the limit. A file that cannot be read, does not
match the requested date and currency, or holds no price is refused: it is never taken for a
missing price. -/
def readCache (expectedDate expectedCurrency : String) (path : System.FilePath) :
    IO (Except Error Rat) := do
  try
    let handle ← IO.FS.Handle.mk path .read
    let mut bytes := ByteArray.empty
    for _ in [:1048577] do
      let chunk ← handle.read (min 65536 (1048577 - bytes.size)).toUSize
      bytes := bytes ++ chunk
      if chunk.isEmpty || bytes.size > 1048576 then break
    return (cachedPrice expectedDate expectedCurrency bytes).mapError fun e =>
      failure s!"{e.message} ({path})"
  catch _ => return .error (failure s!"dcaCache: read failed ({path})")

/-- Compare a read-back price without rounding the difference to a decimal. -/
def cachePriceClose (price cached : Rat) : Bool :=
  let difference := price - cached
  decide (difference.num.natAbs * 10 ^ 24 ≤ difference.den)

/-- Accept bytes for publication only after checking the date, currency, and price. -/
def checkCache (currency date : String) (price : Rat) (bytes : ByteArray) : Option ByteArray :=
  match cachedPrice date currency bytes with
  | .ok cached => if cachePriceClose price cached then some bytes else none
  | .error _ => none

/-- The UTF-8 bytes written for a cache entry, if `cachedPrice` reads back the requested
date and currency and the price is within one unit at 24 fractional places. -/
def encodeCache (currency date : String) (price : Rat) : Option ByteArray :=
  let bytes := (Json.mkObj [
    ("date", .str date), ("currency", .str currency), ("price", render price)]).pretty.toUTF8
  checkCache currency date price bytes

private def writeFileAtomic (tmp target : System.FilePath) (bytes : ByteArray) : IO Unit := do
  let some text := String.fromUTF8? bytes | throw (IO.userError "invalid cache text")
  -- Create exclusively, sync and check close before the name becomes visible.
  writePrivateFile tmp.toString text
  try
    IO.FS.rename tmp target
  catch e =>
    try IO.FS.removeFile tmp catch _ => pure ()
    throw e

/-- Keep a price for later runs. A cache that cannot be written is a warning, not a failure.
The serialized bytes are validated with `encodeCache` before publishing via a fresh temporary
file in the cache directory and `IO.FS.rename` (with best-effort temp-file cleanup on
rename failure), so concurrent readers never observe partial JSON and `cachedPrice` accepts
the published bytes back (filesystem IO errors on later reads remain possible). -/
def writeCache (directory currency date : String) (price : Rat) (warn : String → IO Unit) :
    IO Unit := do
  match encodeCache currency date price with
  | none => warn "dcaCacheWarning: Failed to write cache file\n"
  | some bytes =>
    let created ← try IO.FS.createDirAll directory; pure true catch _ => pure false
    if !created then warn "dcaCacheWarning: Failed to create cache directory\n"
    else
      try
        let nonce := Bitcoin.Hex.encode (← IO.getRandomBytes 8)
        let tmp := System.FilePath.mk directory / s!".btc_{currency.toLower}_{date}.{nonce}.tmp"
        writeFileAtomic tmp (cacheFile directory currency date) bytes
      catch _ => warn "dcaCacheWarning: Failed to write cache file\n"

/-- The price of a currency in a history answer, at `market_data.current_price`. -/
def priceOf (value : Json) (currency : String) : Option Rat := do
  let market ← (value.getObjVal? "market_data").toOption
  let prices ← (market.getObjVal? "current_price").toOption
  number? (← (prices.getObjVal? currency.toLower).toOption)

/-- The history address for a `YYYY-MM-DD` day, which the service takes as `DD-MM-YYYY`. A date
of any other shape has none. -/
def historyQuery (base date : String) : Option String :=
  match date.splitOn "-" with
  | [year, month, day] => some s!"{base}?date={day}-{month}-{year}"
  | _ => none

private def transportError : HttpRust.Error → Error
  | .timeout .. => failure "dcaHistoryTimeout: The price history did not answer within the time limit"
  | .tooLarge _ => failure "dcaHistoryJson: bytes"
  | .connect .. => failure "dcaHistoryTransport: connect"
  | .tls .. => failure "dcaHistoryTransport: TLS"
  | .transport .. => failure "dcaHistoryTransport: transfer"

def historyRedirect (base location : String) : Except Error (Option String) :=
  secureRedirect (fun _ => failure "dcaHistoryTransport: redirect URL")
    (fun host => failure s!"dcaHistoryInsecureUrl: {host}") base location

/-- One history lookup: the answer after at most ten redirects (301, 302, 303, 307, 308), all
inside one time limit. Each request gets what is left of it. Only the final response head's
`Location` is followed. -/
def historyResponse (context : Context) (timeouts : TimeoutConfig) (url : String) :
    IO (Except Error HttpRust.Response) := do
  let limit := (timeouts.total 30000).toNat
  let started ← context.now
  let mut url := url
  for hop in [:11] do
    let elapsed := (← context.now) - started
    if elapsed ≥ limit then return .error (transportError (.timeout 28 ""))
    let response ← match ← context.request {
        url, connectTimeoutMs := timeouts.connect 0, totalTimeoutMs := (limit - elapsed).toUInt32,
        maxResponseBytes := 1048576, headers := #[("User-Agent", "cyberkrill/1.8.0")] } with
      | .error e => return .error (transportError e)
      | .ok response => pure response
    unless [301, 302, 303, 307, 308].contains response.status.toNat do return .ok response
    let some location := (response.headers.find? (fun h => h.1.toLower == "location")).map (·.2)
      | return .ok response
    match historyRedirect url location with
    | .error e => return .error e
    | .ok none => return .ok response
    | .ok (some next) =>
      if hop == 10 then return .error (failure "dcaHistoryTransport: redirect limit")
      url := next
  return .error (failure "dcaHistoryTransport: redirect limit")

/-- What a lookup found for a day: its price, or none, with the status of an answer that was not
a success. -/
inductive DayPrice where
  | found (price : Rat)
  | missing (status : Option UInt32)

/-- What the messages about a missing price add: the status alone, never the answer's text. -/
def statusNote : Option UInt32 → String
  | some status => s!" (the price history answered status {status})"
  | none => ""

/-- The price of bitcoin on a day. A cache file answers first. Otherwise the history is asked,
300 milliseconds after the call, and a price it gives is cached. `missing` is a day the history has
no price for: a date it cannot be asked about, an answer that is not a success, or one without
the currency. A request that fails and an answer that is not JSON are errors. -/
def historical (context : Context) (timeouts : TimeoutConfig) (date currency : String)
    (cache : Option String) (warn : String → IO Unit) : IO (Except Error DayPrice) := do
  if let some directory := cache then
    let path := cacheFile directory currency date
    context.noteCache path
    if ← path.pathExists then return (← readCache date currency path).map .found
  let some url := historyQuery context.history date | return .ok (.missing none)
  context.sleep 300
  let response ← match ← historyResponse context timeouts url with
    | .error e => return .error e
    | .ok response => pure response
  if response.status < 200 || response.status >= 300 then
    return .ok (.missing (some response.status))
  let value ← match JsonBounds.parse response.body with
    | .error reason => return .error (failure ("dcaHistoryJson: " ++ reason))
    | .ok value => pure value
  let some price := priceOf value currency | return .ok (.missing none)
  if let some directory := cache then writeCache directory currency date price warn
  return .ok (.found price)

/-! ## Coins from Bitcoin Core -/

private def unsigned (value : Json) (name : String) : Option Nat := do
  let n ← (value.getObjValAs? Nat name).toOption
  if n ≤ 18446744073709551615 then some n else none

/-- Validate one `scantxoutset` reply: it must have completed (`success: true`) and provide a
`bestblock` string and an `unspents` array. -/
def scanResult (scan : Json) : Except Error (String × Array Json) :=
  if (scan.getObjValAs? Bool "success").toOption == some true then
    match (scan.getObjValAs? String "bestblock").toOption with
    | none => .error (failure "dcaRpc: Missing bestblock")
    | some tip =>
      match (scan.getObjValAs? (Array Json) "unspents").toOption with
      | none => .error (failure "dcaRpc: Missing unspents")
      | some list => .ok (tip, list)
  else
    .error (failure "dcaRpc: Scan did not complete")

/-- The outpoint and the amount of one coin of a scan. A field that is missing or cannot be is an error,
never a zero in the report. -/
def scannedCoin (item : Json) : Except Error (String × Nat × Rat) :=
  let coin := do
    let txid ← (item.getObjValAs? String "txid").toOption
    let vout ← unsigned item "vout"
    let amount ← (item.getObjVal? "amount").toOption.bind number?
    if vout < 4294967296 && amount ≥ 0 then some (txid, vout, amount) else none
  match coin with
  | some coin => .ok coin
  | none => .error (failure "dcaRpc: Malformed coin")

/-- Combine per-branch scan results only when every branch came from the same `bestblock` tip. -/
def mergeScans : List (String × Array Json) → Except Error (Array Json)
  | [] => .ok #[]
  | (tip, first) :: rest =>
    if rest.all (fun p => p.1 == tip) then
      .ok (rest.foldl (fun acc p => acc ++ p.2) first)
    else
      .error (failure "dcaRpc: Chain tip changed during scan")

/-- The coins of a descriptor with the block that confirmed each: `getblockchaininfo`, then
`scantxoutset` for each branch of `Descriptor.branches` (the indexes of `Descriptor.window` when it
has a `*`), then `getrawtransaction` and `getblock` for each coin. -/
def fetchUtxos (context : Context) (client : CoreRpc.Client) (descriptor : String) :
    IO (Except Error (Array Utxo)) := do
  let scanBranches ← match Descriptor.branches descriptor with
    | .error e => return .error (failure e.message) | .ok found => pure found
  let call := fun method params => do
    return (← context.call client method params).mapError fun e => failure e.message
  let chain ← match ← call "getblockchaininfo" #[] with
    | .error e => return .error e | .ok chain => pure chain
  if (unsigned chain "blocks").isNone then return .error (failure "dcaRpc: Missing blocks")
  -- Validate the original before scanning. Substitution can hide an invalid selector, even
  -- without a checksum, for example by turning raw(<0;1>1) into two valid raw scripts.
  if scanBranches.size > 1 then
    if let .error e ← call "getdescriptorinfo" #[.str descriptor] then return .error e
  let mut scanned := #[]
  for attempt in [:3] do
    let mut results := #[]
    for branch in scanBranches do
      let object : CoreRpc.ScanObject := ⟨branch, if branch.contains '*' then some Descriptor.window else none⟩
      let scan ← match ← call "scantxoutset" #[.str "start", .arr #[object.json]] with
        | .error e => return .error e | .ok scan => pure scan
      let parsed ← match scanResult scan with
        | .error e => return .error e | .ok parsed => pure parsed
      results := results.push parsed
    match mergeScans results.toList with
    | .ok merged =>
      scanned := merged
      break
    | .error e =>
      if attempt == 2 then return .error e
  let mut result : Array Utxo := #[]
  for item in scanned do
    let (txid, vout, amount) ← match scannedCoin item with
      | .error e => return .error e | .ok coin => pure coin
    -- Two branches can name the same address, such as those of `sortedmulti(1,A/<0;1>,A/<1;0>)`.
    if result.any (fun coin => coin.txid == txid && coin.vout == vout) then continue
    let tx ← match ← call "getrawtransaction" #[.str txid, .bool true] with
      | .error e => return .error e | .ok tx => pure tx
    let some hash := (tx.getObjValAs? String "blockhash").toOption
      | return .error (failure "dcaRpc: Transaction not confirmed")
    let block ← match ← call "getblock" #[.str hash] with
      | .error e => return .error e | .ok block => pure block
    let some height := (unsigned block "height").filter (· < 4294967296)
      | return .error (failure "dcaRpc: Missing block height")
    let time := unsigned block "time"
    result := result.push {
      txid, vout, amount, height, time, date := (time.map dateOfSeconds).getD "unknown" }
  return .ok result

/-! ## The report -/

/-- Price the coins and build the report. Today's price is required. A coin whose day has no
price keeps `null` for its price and cost, with a warning, and a last line says how many such
coins the profit leaves out. -/
def report (args : Args) (context : Context) (warn : String → IO Unit) (backend : String)
    (utxos : Array Utxo) : IO (Except Error Json) := do
  let date ← context.today
  let current ← match ← historical context args.timeouts date args.currency args.cacheDir warn with
    | .error e => return .error e
    | .ok (.missing status) =>
      return .error (failure ("dcaCurrentPrice: Failed to fetch current price" ++ statusNote status))
    | .ok (.found price) => pure price
  let mut seen : List (String × DayPrice) := [(date, .found current)]
  let mut priced := #[]
  for utxo in utxos do
    let found ← match seen.lookup utxo.date with
      | some cached => pure cached
      | none =>
        match ← historical context args.timeouts utxo.date args.currency args.cacheDir warn with
        | .error e => return .error e
        | .ok fetched =>
          seen := (utxo.date, fetched) :: seen
          pure fetched
    match found with
    | .missing status =>
      warn s!"No historical price found for {utxo.date}{statusNote status}\n"
      priced := priced.push { utxo with price := none }
    | .found price => priced := priced.push { utxo with price := some price }
  let left := metrics priced.toList current
  if left.unpricedCount != 0 then
    warn (s!"The profit leaves out coins without a purchase price: {left.unpricedCount}, " ++
      s!"holding {(render left.unpricedBtc).compress} BTC\n")
  return .ok (Json.mkObj [
    ("report_date", .str date), ("currency", .str args.currency), ("backend", .str backend),
    ("descriptor", .str args.descriptor), ("utxos", .arr (priced.map Utxo.json)),
    ("metrics", metricsJson priced.toList current)])

/-- Where the cookie is read from: the directory given, or `.bitcoin` under the home directory
when neither a directory nor a credential was given. -/
def cookieDirectory (rpc : RpcFlags) (home : Option String) : Except Error (Option String) :=
  if rpc.bitcoinDir.isSome || rpc.user.isSome || rpc.password.isSome then .ok rpc.bitcoinDir
  else match home with
    | none => .error (failure "dcaHome: HOME is unset")
    | some home =>
      .ok (some (home ++ (if home.isEmpty || home.endsWith "/" then "" else "/") ++ ".bitcoin"))

/-- The whole report, complete before the caller creates its output file. -/
def generate (args : Args) (context : Context) (warn : String → IO Unit) :
    IO (Except Error Json) := do
  unless currencyValid args.currency do
    return .error (failure "invalidCurrency: Expected 1 to 16 ASCII letters or digits")
  let directory ← match cookieDirectory args.rpc (← context.home) with
    | .error e => return .error e
    | .ok directory => pure directory
  let client ← try context.client { args.rpc with bitcoinDir := directory } catch _ =>
    return .error (failure "rpcTransport: Cannot initialize Core client")
  -- Nobody named the default directory, and a proxy that adds the credentials needs none from here.
  let client ← match args.rpc.bitcoinDir, client.refusal with
    | none, some e => do
      warn s!"warning: {e.message}; asking Core without them\n"
      pure { client with refusal := none }
    | _, _ => pure client
  match ← fetchUtxos context (client.withTimeouts args.timeouts) args.descriptor with
  | .error e => return .error e
  | .ok utxos => report args context warn (backend directory) utxos

end Cyberkrill.DcaReport
