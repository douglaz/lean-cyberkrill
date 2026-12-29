/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import HttpRustTestSupport

namespace CyberkrillTests
open Cyberkrill Lean HttpRustTestSupport

def fetchConfigOrdering : IO Unit := IO.FS.withTempDir fun dir => do
  for (base, location, expected) in [
      ("https", "http://other.example:8080/path?q", "fmInsecureUrl: other.example"),
      ("https", "https://other.example/x", "https://other.example/x"),
      ("https", "//other.example/x", "https://other.example/x"),
      ("https", "/x", "https://a.example/x"), ("http", "/x", "http://a.example/x")] do
    check s!"guardian redirect {location}" (match FetchConfig.configRedirect (base ++ "://a.example/") location with
      | .error e => e.message == expected | .ok next => next == some expected)
  let some (some up) := (FetchConfig.configRedirect "http://a.example/" "HTTPS://b.example/").toOption
    | throw (IO.userError "guardian upgrade")
  check "a guardian cannot return to HTTP after an upgrade" (up == "https://b.example/" &&
    (FetchConfig.configRedirect up "http://a.example/" matches .error (.transport "fmInsecureUrl: a.example")))
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    writeOrdinaryFile := fun _ _ _ => events.modify (· ++ ["write"])
    configRequest := fun _ => do
      events.modify (· ++ ["network"])
      throw (IO.userError "unexpected network request") }
  let (status, out, err) ← runCase services ["fm-fetch-config", "malformed", "-o", dir.toString]
  check "config output check before invite decode" (status == 1 && out.isEmpty && err.startsWith "outputFailure:")
  check "config directory makes no request" (← events.get).isEmpty
  IO.println "config early output refusal"
  -- A guardian's two URLs, and which replies are JSON-RPC rather than a configuration.
  check "config guardian URLs" (FetchConfig.apiUrl "wss://guardian.example/ws/" == "https://guardian.example/ws/" &&
    FetchConfig.configUrl "wss://guardian.example/ws/" == "https://guardian.example/ws/config")
  let reply ← getOk "config JSON-RPC reply"
    (Json.parse "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"api_endpoints\":{},\"modules\":{\"0\":{}},\"federation_id\":\"stated\"}}")
  let refusal ← getOk "config JSON-RPC error" (Json.parse "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32700}}")
  let direct ← getOk "config direct reply" (Json.parse "{\"jsonrpc\":\"2.0\",\"global\":{\"api_endpoints\":{}}}")
  check "config JSON-RPC reply recognition" (FetchConfig.isRpcReply reply &&
    FetchConfig.isRpcReply refusal && !FetchConfig.isRpcReply direct)
  let config ← getOk "config JSON-RPC result" ((FetchConfig.rpcConfig reply).mapError (·.message))
  check "config JSON-RPC result keeps modules and any stated federation ID"
    ((config.getObjValAs? String "federation_id").toOption == some "stated" &&
      (config.getObjVal? "modules" >>= (·.getObjVal? "0")).isOk)
  check "config JSON-RPC refuses errors, mismatched IDs and wrong versions"
    ([refusal, reply.setObjVal! "error" .null, reply.setObjVal! "id" (toJson (2 : Nat)),
      reply.setObjVal! "jsonrpc" (.str "1.0")].all (fun value => (FetchConfig.rpcConfig value).toOption.isNone))
  IO.println "config JSON-RPC URL and reply checks: 4/4"

/-- The ID of the Bitcoin Principles federation, from its published invite. -/
private def principlesId : String := "b21068c84f5b12ca4fdf93f3e443d3bd7c27e8642d0d52ea2e4dce6fdbbee9df"

/-- Its `api_endpoints` as its guardians serve them in `client_config`. -/
private def principles : String :=
  "{\"0\":{\"name\":\"Guardian 1\",\"url\":\"wss://api.bitcoin-principles.com/\"}," ++
  "\"1\":{\"name\":\"Guardian 4\",\"url\":\"wss://api.bitcoinprinciples.xyz/\"}," ++
  "\"2\":{\"name\":\"Guardian 3\",\"url\":\"wss://api.bitcoinprinciples.net/\"}," ++
  "\"3\":{\"name\":\"guardian 2\",\"url\":\"wss://api.bitcoinprinciples.dev/\"}}"

/-- The ID of the Fedi Testnet federation on signet, from the invite fedimint-sdk documents
(https://github.com/fedimint/fedimint-sdk, `docs/react-native/join.md`). -/
private def testnetId : String := "15db8cb4f1ec8e484d73b889372bec94812580f929e8148b7437d359af422cd3"

private def testnet : String :=
  "{\"3\":{\"name\":\"charlie\",\"url\":\"wss://charlie.mutinynet-05-alephbft.dev.fedibtc.com/\"}," ++
  "\"0\":{\"name\":\"alpha\",\"url\":\"wss://alpha.mutinynet-05-alephbft.dev.fedibtc.com/\"}," ++
  "\"1\":{\"name\":\"bravo\",\"url\":\"wss://bravo.mutinynet-05-alephbft.dev.fedibtc.com/\"}," ++
  "\"2\":{\"name\":\"delta\",\"url\":\"wss://delta.mutinynet-05-alephbft.dev.fedibtc.com/\"}}"

/-- `fm-fetch-config` ties a configuration to the invite: the SHA-256 of the consensus encoding of
its `api_endpoints` must be the invite's federation ID. -/
def fetchConfigFederationId : IO Unit := do
  -- A `client_config` reply with the given endpoints and fields, as `fm-fetch-config` reads it.
  let rpcReply := fun (endpoints : String) (extra : String) => do
    let reply ← getOk "config reply JSON" (Json.parse
      ("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"api_endpoints\":" ++ endpoints ++
        ",\"modules\":{\"0\":{}}" ++ extra ++ "}}"))
    getOk "config reply" ((FetchConfig.rpcConfig reply).mapError (·.message))
  -- A `/config` reply with the given endpoints.
  let direct := fun (endpoints : String) (extra : String) => getOk "config JSON"
    (Json.parse ("{\"global\":{\"api_endpoints\":" ++ endpoints ++ "},\"modules\":{}" ++ extra ++ "}"))
  let refused := fun (code : String) (result : Except Error Bool) =>
    match result with | .error (.onchain c) => c == code | _ => false
  let accepted := fun (unverified : Bool) (result : Except Error Bool) =>
    match result with | .ok b => b == unverified | _ => false
  let mismatch := "fmFederationIdMismatch"
  let renamed := principles.replace "guardian 2" "Guardian 2"
  let moved := principles.replace "bitcoinprinciples.dev" "bitcoinprinciples.example"
  let cases : List (String × Bool × Json × String × (Except Error Bool → Bool)) := [
    ("client_config of the invite's federation", true, ← rpcReply principles "", principlesId, accepted false),
    ("a second federation, entries out of order", true, ← rpcReply testnet "", testnetId, accepted false),
    ("a stated ID beside matching endpoints", true,
      ← rpcReply principles s!",\"federation_id\":\"{principlesId}\"", principlesId, accepted false),
    ("another federation's endpoints", true, ← rpcReply testnet "", principlesId, refused mismatch),
    ("a renamed guardian", true, ← rpcReply renamed "", principlesId, refused mismatch),
    ("a moved guardian", true, ← rpcReply moved "", principlesId, refused mismatch),
    ("a stated ID cannot stand for the endpoints", true,
      ← rpcReply moved s!",\"federation_id\":\"{principlesId}\"", principlesId, refused mismatch),
    ("no endpoints", true, ← rpcReply "{}" "", principlesId, refused mismatch),
    ("endpoints that are no map", true, ← rpcReply "[]" "", principlesId, refused "fmInvalidApiEndpoints"),
    ("an endpoint without a name", true,
      ← rpcReply "{\"0\":{\"url\":\"wss://api.bitcoin-principles.com/\"}}" "", principlesId,
      refused "fmInvalidApiEndpoints"),
    ("an endpoint whose URL is no string", true, ← rpcReply "{\"0\":{\"url\":1,\"name\":\"a\"}}" "",
      principlesId, refused "fmInvalidApiEndpoints"),
    ("a URL alone in a client_config reply", true, ← rpcReply "{\"0\":\"wss://a.example/\"}" "",
      principlesId, refused "fmInvalidApiEndpoints"),
    ("a peer id that is no number", true, ← rpcReply "{\"x\":{\"url\":\"u\",\"name\":\"a\"}}" "",
      principlesId, refused "fmInvalidPeerId"),
    ("a peer id above 65535", true, ← rpcReply "{\"65536\":{\"url\":\"u\",\"name\":\"a\"}}" "",
      principlesId, refused "fmInvalidPeerId"),
    ("one peer twice", true,
      ← rpcReply "{\"1\":{\"url\":\"u\",\"name\":\"a\"},\"01\":{\"url\":\"u\",\"name\":\"a\"}}" "",
      principlesId, refused "fmInvalidPeerId"),
    ("/config with fedimintd's endpoints", false, ← direct principles "", principlesId, accepted false),
    ("/config with another federation's endpoints", false, ← direct testnet "", principlesId,
      refused mismatch),
    ("/config with URLs alone and no ID", false, ← direct "{\"0\":\"wss://a.example/\"}" "",
      principlesId, accepted true),
    ("/config with URLs alone and the stated ID", false,
      ← direct "{\"0\":\"wss://a.example/\"}" s!",\"federation_id\":\"{principlesId}\"", principlesId,
      accepted false),
    ("/config with URLs alone and another stated ID", false,
      ← direct "{\"0\":\"wss://a.example/\"}" s!",\"federation_id\":\"{testnetId}\"", principlesId,
      refused mismatch)]
  for (name, rpc, config, id, expected) in cases do
    check s!"config federation ID: {name}" (expected (FetchConfig.validate config id rpc))
  counted "config federation ID checks" cases.length 20

/-- Where an invite's API secret goes, against the loopback endpoint: with every request to the
guardian, through redirects within its origin, and never to another origin or back from one. -/
def fetchConfigSecret : IO Unit := withEndpoint false fun endpoint => do
  let seen ← IO.mkRef (#[] : Array HttpRust.Request)
  let services := { productionServices with configRequest := fun req => do
    seen.modify (·.push req)
    HttpRust.requestDetailed req }
  let secret := "synthetic secret"
  let header := FetchConfig.authorization secret
  let run := fun (urls : List String) (secret : Option String) => do
    seen.set #[]
    let guardians := urls.zipIdx.map fun (url, id) => ⟨UInt16.ofNat id, url⟩
    let invite ← getOk "invite with a secret"
      (FedimintInvite.encode ⟨String.ofList (List.replicate 64 '0'), guardians, secret⟩)
    let (code, out, err) ← runCase services ["fm-fetch-config", invite]
    check s!"no secret in the output: {err}" (code == 1 && out.isEmpty &&
      [secret.getD "synthetic", (header.2.drop 6).toString, invite].all fun s => (err.splitOn s).length == 1)
    check "no Referer beside a secret" (secret.isNone ||
      (← seen.get).all fun req => req.headers.all (·.1 != "Referer"))
    check "no secret outside its header" ((← seen.get).all fun req =>
      req.headers.all fun h => h == header || (h.2.splitOn "synthetic").length == 1)
    return (err, (← seen.get).map fun req => ((req.url.drop endpoint.url.length).toString, req.headers.contains header))
  let guardian := fun (path : String) => (endpoint.url ++ path).replace "http://" "ws://"
  let within := "/redirect-1/status-401"
  let (refusal, sent) ← run [guardian within] (some secret)
  check s!"refused secret: {refusal}" (refusal.startsWith "fmAllGuardiansFailed: fmAccessDenied:")
  let within0 := "/redirect-0/status-401"
  check s!"every request to the guardian carries the secret: {sent}" (sent == #[
    (within ++ "/config", true), (within0 ++ "/config", true),
    (within ++ "/config", true), (within0 ++ "/config", true), (within, true), (within0, true)])
  let withSecret ← seen.get
  let (err, _) ← run [guardian within] none
  check s!"secret wanted: {err}" (err.startsWith "fmAllGuardiansFailed: fmAccessDenied:" && err != refusal)
  let plain := (← seen.get).map (·.headers)
  let referer := ("Referer", endpoint.url ++ within ++ "/config")
  let json := ("Content-Type", "application/json")
  check "requests without a secret" (plain ==
    #[#[], #[referer], #[json], #[referer], #[json], #[("Referer", endpoint.url ++ within)]])
  check "a secret adds its header and takes Referer away" (withSecret.map (·.headers) ==
    plain.map fun headers => #[header] ++ headers.filter (·.1 != "Referer"))
  let (err, sent) ← run [guardian "/away/status-401"] (some secret)
  check s!"redirect to another origin: {err}" (err == refusal)
  check s!"the secret stops at another origin and does not come back: {sent}"
    (sent.map (·.2) == (Array.replicate 3 #[true, false, false]).flatten &&
      (← seen.get).map (·.url.startsWith endpoint.url) == (Array.replicate 3 #[true, false, true]).flatten)
  -- A guardian that denied one request denied access, whatever it answered to the others.
  for (path, statuses) in [("/config-403/status-404", "403, 403, 404"), ("/get-401/status-404", "401, 404, 404"),
      ("/config-404/status-403", "404, 404, 403")] do
    let (err, _) ← run [guardian path] (some secret)
    check s!"answers {statuses}: {err}" (err == refusal)
  let (err, _) ← run [guardian "/status-404"] (some secret)
  check s!"no denied request: {err}" (err.startsWith "fmAllGuardiansFailed: fmHttpStatus")
  -- One guardian that denied access explains more than how the others failed.
  let closed := s!"ws://127.0.0.1:{endpoint.closedPort}/"
  for urls in [[closed, guardian "/status-403"], [guardian "/config-403/status-404", guardian "/status-404", closed]] do
    let (err, _) ← run urls none
    check s!"a refusal among other failures: {err}"
      (err.startsWith "fmAllGuardiansFailed: fmAccessDenied:")
  -- A guardian whose configuration is refused does not keep the next one from being asked. It answers `{}`.
  let (err, sent) ← run [guardian "/get-404", guardian "/status-404"] none
  check s!"a refused configuration: {err}: {sent}"
    (err.startsWith "fmMissingApiEndpoints" && sent.any (·.1.startsWith "/status-404"))
  -- Guardians reached over Iroh are never asked.
  let iroh := "iroh://" ++ String.ofList (List.replicate 64 'a')
  let (err, sent) ← run [iroh, "IROH://b"] none
  check s!"Iroh only: {err}" (err.startsWith "fmIrohOnly:" && sent.isEmpty)
  let (err, sent) ← run [iroh, guardian "/status-404"] none
  check s!"Iroh beside another guardian: {err}"
    (err.startsWith "fmAllGuardiansFailed: fmHttpStatus" && sent.size == 3)
  -- Replacing the scheme everywhere can name another host than the address does. Nothing is asked then.
  let recorder := { productionServices with configRequest := fun req => do
    seen.modify (·.push req)
    return .error (.transport 0 "not sent") }
  for address in ["wss://news://guardian.example/", "wss://ws://guardian.example/", "wss://", "ws:///"] do
    seen.set #[]
    let invite ← getOk "invite with an odd address"
      (FedimintInvite.encode ⟨String.ofList (List.replicate 64 '0'), [⟨0, address⟩], some secret⟩)
    let (code, _, err) ← runCase recorder ["fm-fetch-config", invite]
    check s!"the secret stays with the host the address names: {address}: {err}: {(← seen.get).map (·.url)}"
      (code == 1 && err.startsWith "fmAllGuardiansFailed: fmInvalidUrl" && (← seen.get).isEmpty)
  -- The URL of a first request, without and with a secret.
  let requests : List (String × String × Option String) := [
    ("HTTPS://Guardian.example/a", "https://guardian.example/a", some "https://guardian.example/a"),
    ("wss://Guardian.example/a", "https://guardian.example/a", some "https://guardian.example/a"),
    (" ws://guardian.example:8080/", "http://guardian.example:8080/", some "http://guardian.example:8080/"),
    ("wss://guardian.example:443/#b", "https://guardian.example/", some "https://guardian.example/"),
    ("http://guardian.example/", "http://guardian.example/", some "http://guardian.example/"),
    ("wss://guardian%2eexample/", "https://guardian.example/", some "https://guardian.example/"),
    ("wss://guardian!example/", "https://guardian!example/", none),
    ("wss://news://guardian.example/", "https://nehttp//guardian.example/", none),
    ("wss://wss://guardian.example/", "https://https//guardian.example/", none)]
  for (address, plain, withSecret) in requests do
    let url := fun secret => (FetchConfig.requestUrl address secret (FetchConfig.apiUrl address)).toOption
    check s!"first request to {address}: {url false}, {url true}" (url false == some plain && url true == withSecret)
  for address in ["wss://[::1]/", "wss://münchen.example/"] do
    for secret in [false, true] do
      check s!"{address} is refused with or without a secret"
        (match FetchConfig.requestUrl address secret (FetchConfig.apiUrl address) with
          | .error (.unsupportedUrlForm _) => true
          | _ => false)
  IO.println "config API secret and Iroh: 15 fetches, 11 addresses"

end CyberkrillTests
