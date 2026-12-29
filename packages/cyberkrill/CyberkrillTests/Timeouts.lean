/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import HttpRustTestSupport
import Std.Async.System

/-! The time limits of every command that makes a request: what each request is given when the
flags are left out and when they are set, that a bad limit is refused before any request, and
that a real transfer to the loopback endpoint ends below its limit and is cut off above it. -/

namespace CyberkrillTests
open Cyberkrill Lean HttpRustTestSupport

private abbrev Seen := IO.Ref (Array (String × UInt32 × UInt32))

private def refusedConnection {α : Type} : Except HttpRust.Error α := .error (.connect 7 "refused")

/-- Services that make no request: each records the limits it was given and fails. -/
private def recording (seen : Seen) : Services :=
  let record := fun (kind : String) (connect total : UInt32) =>
    seen.modify (·.push (kind, connect, total))
  let client : CoreRpc.Client := { url := "http://192.0.2.1:9" }
  { productionServices with
    price := fun timeouts currency => PriceFeed.fetch currency
      (request := fun req => do
        record "price" req.connectTimeoutMs req.totalTimeoutMs
        return refusedConnection)
      (timeouts := timeouts)
    lnurlRequest := fun req => do
      record "lnurl" req.connectTimeoutMs req.totalTimeoutMs
      return refusedConnection
    configRequest := fun req => do
      record "config" req.connectTimeoutMs req.totalTimeoutMs
      return refusedConnection
    coreClient := fun _ => pure client
    listUtxos := fun client _ _ => do
      record "rpc" client.connectTimeoutMs client.totalTimeoutMs
      return .error .transport
    psbt := fun client _ _ => do
      record "rpc" client.connectTimeoutMs client.totalTimeoutMs
      return .error (.onchain "recorded")
    move := fun client _ _ => do
      record "rpc" client.connectTimeoutMs client.totalTimeoutMs
      return .error (.onchain "recorded")
    dca := {
      home := pure (some "unused-home")
      client := fun _ => pure client
      call := fun client _ _ => do
        record "rpc" client.connectTimeoutMs client.totalTimeoutMs
        return .error .transport
      request := fun req => do
        record "history" req.connectTimeoutMs req.totalTimeoutMs
        return refusedConnection
      sleep := fun _ => pure ()
      now := pure 0
      today := pure "2024-01-02" } }

/-- An invite naming guardians in the order they should be tried. -/
private def inviteFor (url : String) (others : List String := []) : IO String :=
  getOk "invite for a guardian URL" (InviteCli.encode (Json.mkObj [
    ("federation_id", .str (String.ofList (List.replicate 64 '0'))),
    ("guardians", .arr ((url :: others).zipIdx.map fun (guardian, id) =>
      Json.mkObj [("peer_id", toJson id), ("url", .str guardian)]).toArray),
    ("api_secret", .null)]).compress false)

private def failedWith {α : Type} (start : String) : Except Error α → Bool
  | .error e => e.message.startsWith start
  | .ok _ => false

private def noPrice : Except Error DcaReport.DayPrice → Bool
  | .ok (.missing (some 404)) => true
  | _ => false

private def invalidTimeout : String := TimeoutFlags.invalid.message ++ "\n"

/-- The parsed payment parameters go directly to the callback step. The HTTPS endpoint only
delays and echoes the request, and its test certificate is used inside the supervised child. -/
private def callbackTransfers : IO Unit := withEndpoint true fun endpoint => do
  Std.Async.System.setEnvVar "SSL_CERT_FILE" endpoint.caCert.toString
  let seen ← IO.mkRef #[]
  let request := fun (req : HttpRust.Request) => do
    seen.modify (·.push (req.connectTimeoutMs, req.totalTimeoutMs))
    HttpRust.request req
  let callback := fun (delay : String) (timeouts : TimeoutConfig) =>
    let pay : Lightning.LnurlPayRequest :=
      ⟨endpoint.url ++ delay, ⟨10000⟩, ⟨1000⟩, "", "payRequest", none⟩
    GenerateInvoice.fetchCallback "user@lnurl.invalid" ⟨5000⟩ none pay true request timeouts
  let result ← callback "/delay-50" { connectMs := some 2000, totalMs := some 5000 }
  check "LNURL callback below its limit" (failedWith "malformedResponse: JSON" result)
  let result ← callback "/delay-1500" { connectMs := some 2000, totalMs := some 300 }
  check "LNURL callback above its limit" (failedWith "lnurlTransport: HttpRust.Error.timeout" result)
  check "LNURL callback keeps both limits" ((← seen.get) == #[(2000, 5000), (2000, 300)])
  -- The endpoint redirects to its own port over plain HTTP. That URL is never asked.
  let result ← callback "/away" { connectMs := some 2000, totalMs := some 5000 }
  check "LNURL callback stays on HTTPS" (failedWith "lnurlInsecureUrl:" result && (← seen.get).size == 3)

/-- Left out, a limit is the command's default; set, it is the value. The durations themselves
are checked by the kernel beside `parseTimeoutMs_spec`. -/
def timeoutDefaults : IO Unit := do
  let none : TimeoutConfig := {}
  let both : TimeoutConfig := { connectMs := some 1, totalMs := some 3600000 }
  check "limits left out and set" (none.connect 5000 == 5000 && none.total 0 == 0 &&
    both.connect 5000 == 1 && both.total 30000 == 3600000)
  IO.println "limits left out and set: 1/1"

def timeoutPropagation : IO Unit := do
  let seen : Seen ← IO.mkRef #[]
  let services := recording seen
  let invite ← inviteFor "wss://guardian.invalid/"
  let psbt := fun (command outputs : String) =>
    [command, "--inputs", "synthetic:0", "--outputs", outputs]
  let move := ["onchain-move-utxos", "--inputs", "a:0", "--destination", "destination", "--fee", "1sat"]
  -- Command, what makes its request, and the connect and whole-request defaults.
  let families : List (List String × String × UInt32 × UInt32) := [
    (["convert-amount", "5usd"], "price", 0, 8000),
    (["ln-generate-invoice", "user@lnurl.invalid", "5sats"], "lnurl", 1000, 2000),
    (["ln-generate-invoice", "user@lnurl.invalid", "5usd"], "price", 0, 8000),
    (["fm-fetch-config", invite], "config", 10000, 60000),
    (["onchain-list-utxos", "--addresses", "address"], "rpc", 5000, 30000),
    (psbt "onchain-create-psbt" "destination:2sats", "rpc", 5000, 30000),
    (psbt "onchain-create-funded-psbt" "destination:2sats", "rpc", 5000, 30000),
    (psbt "onchain-create-psbt" "destination:5usd", "price", 0, 8000),
    (psbt "onchain-create-funded-psbt" "destination:5usd", "price", 0, 8000),
    (move, "rpc", 5000, 30000),
    (move ++ ["--max-amount", "5usd"], "price", 0, 8000),
    (["onchain-dca-report", "--descriptor", "addr(synthetic)"], "rpc", 5000, 30000)]
  let choices : List (List String × Option UInt32 × Option UInt32) := [
    ([], none, none),
    (["--connect-timeout", "123ms"], some 123, none),
    (["--timeout", "7"], none, some 7000),
    (["--connect-timeout=2s", "--timeout=456ms"], some 2000, some 456)]
  let mut cases := 0
  for (args, kind, connect, total) in families do
    for (flags, chosenConnect, chosenTotal) in choices do
      seen.set #[]
      let (status, _, _) ← runCase services (args ++ flags)
      let requests ← seen.get
      let expected := (kind, chosenConnect.getD connect, chosenTotal.getD total)
      check s!"limits of {args} with {flags}: {requests}"
        (status == 1 && !requests.isEmpty && requests.all (· == expected))
      cases := cases + 1
  counted "limits reach every command's requests" cases 48
  -- One history lookup has one limit for all its requests; the first gets all of it.
  for (flags, connect, total) in [(({} : TimeoutConfig), 0, 30000),
      ({ connectMs := some 123 }, 123, 30000), ({ totalMs := some 7000 }, 0, 7000),
      ({ connectMs := some 2000, totalMs := some 456 }, 2000, 456)] do
    seen.set #[]
    let result ← DcaReport.historical services.dca flags "2024-01-01" "usd" none (fun _ => pure ())
    check "limits of a history lookup"
      (result.toOption.isNone && (← seen.get) == #[("history", connect, total)])
  IO.println "limits reach a history lookup: 4/4"
  -- A bad limit is refused while the arguments are read: nothing is asked for or written.
  let wrote ← IO.mkRef false
  let guarded := { services with writeOrdinaryFile := fun _ _ _ => do
    wrote.set true
    throw (IO.userError "unexpected output file") }
  let mut refusals := 0
  for (args, _, _, _) in families do
    for flags in [["--timeout", "0"], ["--connect-timeout", "0ms"], ["--timeout", "abc"],
        ["--timeout=3601"], ["--connect-timeout", "-1"], ["--timeout=1.5s"], ["--timeout="],
        ["--connect-timeout", "5", "--timeout", "0s"]] do
      seen.set #[]
      let (status, out, err) ← runCase guarded (args ++ ["-o", "unused"] ++ flags)
      -- `convert-amount` has no output flag, so it refuses the arguments either way.
      let expected := if args.head? == some "convert-amount" then
        err == invalidTimeout || err.startsWith "invalidArguments:" else err == invalidTimeout
      check s!"refused limit {flags} for {args}: {err}"
        (status == 1 && out.isEmpty && expected && (← seen.get).isEmpty && !(← wrote.get))
      let (status, out, err) ← runCase guarded (args ++ flags)
      check s!"refused limit {flags} for {args} without an output file: {err}"
        (status == 1 && out.isEmpty && err == invalidTimeout && (← seen.get).isEmpty)
      refusals := refusals + 1
  counted "bad limits refused before any request" refusals 96
  -- A limit given twice, a limit with no value, and a limit on a command that makes no request.
  for args in [["convert-amount", "5usd", "--timeout", "5", "--timeout", "6"],
      ["onchain-list-utxos", "--addresses", "address", "--connect-timeout", "5", "--connect-timeout=5"],
      ["convert-amount", "5usd", "--timeout"], ["fm-decode-invite", invite, "--timeout", "5"],
      ["version", "--connect-timeout", "5"], ["generate-mnemonic", "--timeout", "5"]] do
    seen.set #[]
    let (status, out, err) ← runCase services args
    check s!"refused arguments {args}"
      (status == 1 && out.isEmpty && err.startsWith "invalidArguments:" && (← seen.get).isEmpty)
  IO.println "repeated, empty and misplaced limits refused: 6/6"
  for command in networkCommands do
    let (status, out, _) ← runCase services [command, "--help"]
    check s!"{command} documents its limits" (status == 0 &&
      (out.splitOn "--connect-timeout").length == 2 && (out.splitOn "--timeout").length == 2)
  counted "commands documenting their limits" networkCommands.length 9

/-- Real transfers to the loopback endpoint, which waits before it replies. Each command ends
inside a generous limit, with the error its reply deserves, and is cut off with a named timeout
by a limit shorter than the wait. No limit here is longer than five seconds. -/
def timeoutTransfers : IO Unit := withEndpoint false fun endpoint => do
  let slow := endpoint.url ++ "/delay-1500"
  let quick := endpoint.url ++ "/delay-50"
  let authority := (endpoint.url.splitOn "://")[1]!
  let short := ["--timeout", "300ms"]
  let generous := ["--connect-timeout", "2s", "--timeout", "5s"]
  let timed := fun (services : Services) (args : List String) => do
    let started ← IO.monoMsNow
    let (status, out, err) ← runCase services args
    return (status, out, err, (← IO.monoMsNow) - started)
  -- Bitcoin Core RPC: the echoed request is a reply without a result.
  let rpc := fun (url : String) =>
    ["onchain-list-utxos", "--addresses", "address", "--rpc-url", url, "--rpc-user", "user",
      "--rpc-password", "password"]
  let (status, _, err, elapsed) ← timed productionServices (rpc quick ++ generous)
  check s!"RPC below its limit: {err}" (status == 1 && err.startsWith "rpcMissingResult:" && elapsed < 5000)
  let (status, _, err, elapsed) ← timed productionServices (rpc slow ++ short)
  check s!"RPC above its limit: {err}" (status == 1 && err.startsWith "rpcTimeout:" && elapsed < 1400)
  -- The report's own RPC calls take the same limits.
  let dca := fun (url : String) =>
    ["onchain-dca-report", "--descriptor", "addr(synthetic)", "--rpc-url", url, "--rpc-user",
      "user", "--rpc-password", "password"]
  let (status, _, err, elapsed) ← timed productionServices (dca quick ++ generous)
  check s!"report RPC below its limit: {err}" (status == 1 && err.startsWith "rpcMissingResult:" && elapsed < 5000)
  let (status, _, err, elapsed) ← timed productionServices (dca slow ++ short)
  check s!"report RPC above its limit: {err}" (status == 1 && err.startsWith "rpcTimeout:" && elapsed < 1400)
  -- Price feeds, each asked at the endpoint instead of its own address.
  let feeds := fun (base : String) => { productionServices with
    price := fun timeouts currency => PriceFeed.fetch currency
      (bases := PriceFeed.feeds.map fun _ => base) (timeouts := timeouts) }
  let (status, _, err, elapsed) ← timed (feeds quick) (["convert-amount", "5usd"] ++ generous)
  check s!"price feeds below their limit: {err}"
    (status == 1 && (err.splitOn "timeout").length == 1 && elapsed < 5000)
  let (status, _, err, _) ← timed (feeds slow) (["convert-amount", "5usd"] ++ short)
  check s!"price feeds above their limit: {err}"
    (status == 1 && (err.splitOn "HttpRust.Error.timeout").length == 10)
  -- LNURL: the address's user is the endpoint's wait, asked over plain HTTP.
  let plain := fun (req : HttpRust.Request) =>
    HttpRust.request { req with url := req.url.replace "https://" "http://" }
  let lnurl := { productionServices with lnurlRequest := plain }
  let (status, _, err, elapsed) ← timed lnurl
    (["ln-generate-invoice", s!"delay-50@{authority}", "5sats"] ++ generous)
  check s!"LNURL below its limit: {err}"
    (status == 1 && err.startsWith "malformedResponse: JSON" && elapsed < 5000)
  let (status, _, err, _) ← timed lnurl
    (["ln-generate-invoice", s!"delay-1500@{authority}", "5sats"] ++ short)
  check s!"LNURL above its limit: {err}"
    (status == 1 && err.startsWith "lnurlTransport: HttpRust.Error.timeout")
  -- A guardian: asked for its configuration three ways, each under the limit of its own.
  let quickInvite ← inviteFor ("ws://" ++ authority ++ "/delay-50")
  let slowInvite ← inviteFor ("ws://" ++ authority ++ "/delay-1500")
  let (status, _, err, elapsed) ← timed productionServices (["fm-fetch-config", quickInvite] ++ generous)
  check s!"guardian below its limit: {err}" (status == 1 &&
    err.startsWith "fmAllGuardiansFailed:" && (err.splitOn "fmTimeout").length == 1 && elapsed < 15000)
  let (status, _, err, _) ← timed productionServices (["fm-fetch-config", slowInvite] ++ short)
  check s!"guardian above its limit: {err}"
    (status == 1 && err.startsWith "fmAllGuardiansFailed: fmTimeout")
  -- A fast error status goes through redirects and both POST fallbacks. The next guardian's
  -- GET and POST each time out, with the same two limits.
  let attempts ← IO.mkRef #[]
  let observed := { productionServices with configRequest := fun req => do
    let res ← HttpRust.requestDetailed req
    let timedOut := match res with
      | .error (.timeout _ _) => true
      | _ => false
    attempts.modify (·.push (req.method, req.url,
      req.connectTimeoutMs, req.totalTimeoutMs, timedOut))
    return res }
  let first := "/redirect-1/status-404"
  let final := "/redirect-0/status-404"
  let second := "/delay-1500"
  let invite ← inviteFor ("ws://" ++ authority ++ first) ["ws://" ++ authority ++ second]
  let (status, _, err, _) ← timed observed
    ["fm-fetch-config", invite, "--connect-timeout", "2s", "--timeout", "300ms"]
  let expected : Array (HttpRust.Method × String × Bool) := #[
    (.get, first ++ "/config", false), (.get, final ++ "/config", false),
    (.post, first ++ "/config", false), (.get, final ++ "/config", false),
    (.post, first, false), (.get, final, false),
    (.get, second ++ "/config", true), (.post, second ++ "/config", true)]
  check s!"guardian fallback keeps both limits: {err}" (status == 1 &&
    err.startsWith "fmAllGuardiansFailed: fmTimeout" && (← attempts.get) ==
      expected.map (fun (method, path, timedOut) =>
        (method, endpoint.url ++ path, 2000, 300, timedOut)))
  -- The price history: an answer that is not a success is a missing price, in time or not at all.
  let history := fun (path : String) (timeouts : TimeoutConfig) => do
    let started ← IO.monoMsNow
    let result ← DcaReport.historical { history := endpoint.url ++ path, sleep := fun _ => pure () }
      timeouts "2024-01-01" "usd" none (fun _ => pure ())
    return (result, (← IO.monoMsNow) - started)
  let (result, elapsed) ← history "/delay-50/status-404" { connectMs := some 2000, totalMs := some 5000 }
  check "history below its limit" (noPrice result && elapsed < 5000)
  let (result, elapsed) ← history "/delay-1500/status-404" { totalMs := some 300 }
  check "history above its limit" (failedWith "dcaHistoryTimeout:" result && elapsed < 1400)
  -- One limit covers a lookup's redirects: three answers of 200 ms each fit in five seconds and
  -- not in 500 ms, though each alone would.
  let (result, _) ← history "/redirect-2/delay-200/status-404" { totalMs := some 5000 }
  check "history redirects below the lookup's limit" (noPrice result)
  let (result, elapsed) ← history "/redirect-2/delay-200/status-404" { totalMs := some 500 }
  check "history redirects above the lookup's limit"
    (failedWith "dcaHistoryTimeout:" result && elapsed < 1400)
  callbackTransfers
  IO.println "transfers below and above their limits: 18/18"

end CyberkrillTests
