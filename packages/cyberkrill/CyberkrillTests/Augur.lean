/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.App

namespace CyberkrillTests
open Cyberkrill

private def stamp := "\"mempool_update_time\":\"2026-08-30T12:00:00.000Z\""
private def snapshot : Int := 1788091200000
private def target (key : String) (confidence : String) :=
  s!"\"{key}\":" ++ "{\"probabilities\":{" ++ confidence ++ "}}"
private def rate (key token : String) := s!"\"{key}\":" ++ "{\"fee_rate\":" ++ token ++ "}"
private def request : Augur.Request := ⟨"", 6, .p80⟩

private def answer (targets : String) (time := stamp) (network := "\"network\":\"main\"")
    (extra := "") : String :=
  "{" ++ String.intercalate "," ([time, network, extra].filter (!·.isEmpty) ++
    ["\"estimates\":{" ++ targets ++ "}"]) ++ "}"

private def quote (body : String) (now := snapshot) (chain := "main") : Except Error Augur.Quote := do
  Augur.accept (← Augur.parseAnswer body.toUTF8) request now chain

private def verify (label : String) (ok : Bool) : IO Unit :=
  unless ok do throw (IO.userError s!"Augur check failed: {label}")

private def refusal (label reason body : String) (now := snapshot) (chain := "main") : IO Unit :=
  match quote body now chain with
  | .error e => verify s!"{label} ({e.message})" (e.message.startsWith reason)
  | .ok q => throw (IO.userError s!"Augur accepted {label}: {repr q}")

def augurQuotes : IO Unit := do
  let selected := target "6" (rate "0.80" "0.1541")
  let good := answer selected
  for (label, raw, msat) in [
      ("round up", "0.1541", 155), ("exact millisatoshi", "0.155", 155),
      ("scientific", "1.541e-1", 155), ("tiny positive", "1e-1234567890", 1),
      ("max millisatoshi", "18446744073709551.615", 18446744073709551615)] do
    let result := quote (answer (target "6" (rate "0.80" raw)) (extra := "\"stale\":false"))
    verify label (result.toOption.any (fun q => q.rate.msat == msat && q.serverRate == raw &&
      q.blocks == 6 && q.confidence == .p80 && q.network == "main"))
  for age in [300000, -120000] do
    verify "inclusive timestamp limit" ((quote good (snapshot + age)).isOk)
  verify "leap day" (Augur.timestampMs "2024-02-29T00:00:00Z" == some 1709164800000)
  for chain in ["test", "testnet4", "signet", "regtest"] do
    verify s!"network {chain}" ((quote (answer selected (network := s!"\"network\":\"{chain}\""))
      (chain := chain)).isOk)
  refusal "invalid JSON" "augurJson:" "{"
  refusal "leading zero" "augurJson:" (answer (target "6" (rate "0.80" "01")))
  refusal "null target object" "augurQuote: Probabilities is missing" (answer "\"6\":null")
  refusal "numeric marker in a string" "augurRate: Fee rate must be a JSON number"
    (answer (target "6" (rate "0.80" "\"n0\"")))
  refusal "indexed key marker" "augurQuote: Requested target is missing"
    (answer (target "s4:6" (rate "0.80" "1")))
  let longRate := "1" ++ String.ofList (List.replicate 4096 '0') ++ "e-4097"
  verify "long decimal in range" ((quote (answer (target "6" (rate "0.80" longRate)))).toOption.any
    (fun q => q.rate.msat == 100 && q.serverRate == longRate))
  for stale in ["true", "null", "\"false\""] do
    refusal s!"stale {stale}" "augurStale:" (answer selected (extra := "\"stale\":" ++ stale))
  refusal "repeated stale marker" "augurStale:"
    (answer selected (extra := "\"stale\":true,\"stale\":false"))
  refusal "missing target" "augurQuote: Requested target is missing" (answer (target "9" (rate "0.80" "1")))
  refusal "missing confidence" "augurQuote: Requested confidence is missing" (answer (target "6" (rate "0.95" "1")))
  refusal "duplicate target, including escape" "augurQuote: Requested target appears more than once"
    (answer (selected ++ "," ++ target "\\u0036" (rate "0.80" "1")))
  refusal "duplicate confidence, including escape" "augurQuote: Requested confidence appears more than once"
    (answer (target "6" (rate "0.80" "1" ++ "," ++ rate "0.8\\u0030" "2")))
  refusal "repeated estimates object" "augurQuote: Estimates appears more than once"
    (answer selected (extra := "\"estimates\":{}"))
  refusal "quoted number" "augurRate: Fee rate must be a JSON number"
    (answer (target "6" (rate "0.80" "\"0.1541\"")))
  for zeroOrNegative in ["0", "-0", "-0.1541"] do
    refusal "nonpositive rate" "augurRate: Fee rate must be positive"
      (answer (target "6" (rate "0.80" zeroOrNegative)))
  for large in ["18446744073709551.6151", "1e9999999999"] do
    refusal "millisatoshi overflow" "augurRate: Fee rate exceeds" (answer (target "6" (rate "0.80" large)))
  refusal "missing timestamp" "augurQuote: Mempool update time is missing" (answer selected "")
  for invalid in ["2026-02-30T12:00:00.000Z", "2026-08-30T12:00:00.000Zxyz", "nonsense"] do
    refusal "malformed timestamp" "augurTime: Invalid" (answer selected s!"\"mempool_update_time\":\"{invalid}\"")
  refusal "old timestamp" "augurTime: Quote is 300001 ms old" good (snapshot + 300001)
  refusal "future timestamp" "augurTime: Quote is 120001 ms in the future" good (snapshot - 120001)
  refusal "network omitted" "augurNetwork: Augur server does not name its network" (answer selected stamp "")
  refusal "wrong network" "augurNetwork: Server network does not match" good snapshot "signet"
  refusal "invented network" "augurNetwork: Server network does not match"
    (answer selected stamp "\"network\":\"test mode\"") snapshot "test mode"
  for (status, message) in [(400, "HTTP 400"), (429, "too many requests"), (503, "HTTP 503"), (302, "HTTP 302"), (201, "HTTP 201")] do
    match Augur.responseStatus status with
    | .ok _ => throw (IO.userError s!"Augur accepted {message}")
    | .error e => verify message ((e.message.splitOn message).length == 2)

/-- What each outcome of the question to Core says, and the bounds of the two warnings. -/
def augurLimits : IO Unit := do
  let quote : Nat → Augur.Quote := fun msat => ⟨⟨msat⟩, "", 6, .p80, "", "main"⟩
  let judged := fun msat answer => match PsbtCommands.withinFeeLimit (quote msat) answer with
    | .ok () => "ok"
    | .error e => e.message
  let refused := "augurFeeLimit: The server's rate of 25.001 sat/vB is above 10 sat/vB and "
  let core := refused ++ "above 5 times Bitcoin Core's estimate of 5 sat/vB"
  let cases : List (Nat × Except CoreRpc.Error CoreRpc.FeeEstimate × String) := [
    (25000, .ok (.rate ⟨5000⟩ 6), "ok"), (25000, .ok (.rate ⟨5000⟩ 12), "ok"),
    (25001, .ok (.rate ⟨5000⟩ 6), core ++ ". Use --fee-rate instead of the Augur flags, or accept this rate with --allow-high-fee"),
    (25001, .ok (.rate ⟨5000⟩ 12), core ++ ", which is for 12 blocks instead of 6."),
    (25001, .ok (.none "too few"), refused ++ "Bitcoin Core has no estimate to compare it with (too few)."),
    (25001, .error (.http 403), refused ++ "Bitcoin Core gave no estimate to compare it with (rpcHttp: HTTP 403)."),
    (25001, .error (.rpc none (some "\x1b[1moff\x1b[0m")), refused ++ "Bitcoin Core gave no estimate to compare it " ++
      "with (rpcError: Core rejected the request: off)."),
    (25001, .error .transport, "rpcTransport:"), (25001, .error .timeout, "rpcTimeout:"),
    (25001, .error (.tooLarge 1), "rpcTooLarge:"), (25001, .error (.http 503), "rpcHttp: HTTP 503")]
  for (msat, answer, expected) in cases do
    let said := judged msat answer
    verify s!"{expected}: {said}" (said.startsWith expected)
  verify "the warning above 200 sat/vB" ((Augur.highFee (quote 200000)).isNone &&
    (Augur.highFee (quote 200001)).any (·.startsWith "augurHighFee: The server's rate of 200.001 sat/vB"))
  verify "no warning without the node's minimum" (PsbtCommands.belowMempoolMinimum (quote 99) (.error .timeout)).isNone
  verify "the warning below the node's minimum" ((PsbtCommands.belowMempoolMinimum (quote 100) (.ok ⟨100⟩)).isNone &&
    (PsbtCommands.belowMempoolMinimum (quote 99) (.ok ⟨100⟩)).any (fun text =>
      text.startsWith "belowMempoolMinimum: The server's rate of 0.099 sat/vB is below 0.1 sat/vB"))

def augurArguments : IO Unit := do
  verify "base URL retains the path without a trailing slash"
    ((Augur.baseUrl "https://augur.invalid/fees-api/v1/").toOption == some "https://augur.invalid/fees-api/v1")
  for url in ["http://localhost:80/a", "http://[::1]:80/a/", "http://127.12.0.1", "https://augur.invalid/a"] do
    verify s!"valid URL {url}" (Augur.baseUrl url).isOk
  for url in ["http://augur.invalid", "http://127.0.0.1@augur.invalid", "https://u@augur.invalid",
      "https://augur.invalid?", "https://augur.invalid/#", "http://127.0.0.1\\@augur.invalid",
      "http://[::2]", "http://127.0.0.1:65536", "http://127.1", "file:///fees"] do
    verify s!"invalid URL {url}" (!(Augur.baseUrl url).isOk)
  let flags := ["--augur-url=http://127.0.0.1", "--augur-blocks", "6"]
  let estimate := "onchain-estimate-fee" :: flags
  verify "mixed case and trailing-dot localhost become a literal"
    ((Augur.baseUrl "HTTP://LOCALHOST.:80/a").toOption == some "http://127.0.0.1:80/a")
  verify "percent escapes and dot segments stay in the path"
    ((Augur.baseUrl "https://augur.invalid/a/../b%20c").toOption == some "https://augur.invalid/a/../b%20c")
  for url in ["http://localhost.invalid", "https://%6cocalhost", "http://0177.0.0.1",
      "http://[::ffff:127.0.0.1]", "http://localhost:", "http://localhost:0"] do
    verify s!"refused authority {url}" (!(Augur.baseUrl url).isOk)
  let denied ← Augur.fetch { request with base := "file:///fees" } "main" {}
  verify "a directly constructed request still validates the URL" (match denied with
    | .error e => e.message.startsWith "augurUrl:"
    | .ok _ => false)
  let .ok (.estimateFee request chain (some out) timeouts) :=
      parseCommand (estimate ++ ["--network=testnet4", "--timeout=1s", "-o", "quote.json"]) |
    throw (IO.userError "Augur estimate argument parsing")
  verify "default confidence, Core chain and timeout" (request.confidence == .p80 && chain == "testnet4" &&
    out == "quote.json" && timeouts.totalMs == some 1000)
  let move := ["onchain-move-utxos", "--inputs", "unused:0", "--destination", "unused"]
  let funded := ["onchain-create-funded-psbt", "--inputs", "unused:0", "--outputs", "unused:1sat"]
  for argv in [move, funded, ["onchain-estimate-fee"]] do
    verify "Augur help" (match parseCommand (argv ++ flags ++ ["--help"]) with
      | .ok (.help text) => (text.splitOn "--augur-confidence").length > 1
      | _ => false)
  for (name, value) in [("--augur-url", "-h"), ("--augur-blocks", "-6"), ("--augur-confidence", "-0.80")] do
    for option in [[name, value], [name ++ "=" ++ value]] do
      verify "invalid Augur operand before help"
        (!(parseCommand (["onchain-estimate-fee"] ++ option ++ ["--help"])).isOk)
  for argv in [move, funded, ["onchain-estimate-fee"], ["onchain-create-psbt"], ["version"]] do
    verify "Augur options after help are ignored" (match parseCommand (argv ++ ["--help"] ++ flags) with
      | .ok (.help _) => true
      | _ => false)
  for argv in [move ++ flags ++ ["--fee-rate=1sat"], move ++ flags ++ ["--fee=1sat"],
      funded ++ flags ++ ["--fee-rate=1sat"], funded ++ flags ++ ["--conf-target=6"],
      funded ++ flags ++ ["--estimate-mode=economical"],
      ["onchain-create-psbt", "--inputs", "unused:0", "--outputs", "unused:1sat"] ++ flags,
      ["onchain-estimate-fee", "--augur-url=https://augur.invalid"],
      ["onchain-estimate-fee", "--augur-blocks=6"],
      ["onchain-estimate-fee", "--"] ++ flags,
      ["onchain-create-psbt"] ++ flags ++ ["--help"],
      ["version"] ++ flags ++ ["--help"],
      estimate ++ ["--augur-url", "http://localhost", "--help"],
      estimate ++ ["--augur-blocks=7"],
      estimate ++ ["--augur-confidence=0.8"], estimate ++ ["--augur-confidence=nan"],
      ["onchain-estimate-fee", "--augur-url=https://augur.invalid", "--augur-blocks=2"],
      ["onchain-estimate-fee", "--augur-url=https://augur.invalid", "--augur-blocks=145"]] do
    verify s!"rejected flags {argv}" (!(parseCommand argv).isOk)

end CyberkrillTests
