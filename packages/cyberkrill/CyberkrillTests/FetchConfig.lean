/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Cyberkrill Lean

def fetchConfigOrdering : IO Unit := do
  let events ← IO.mkRef ([] : List String)
  let services := { productionServices with
    openOrdinaryFile := fun _ => do
      events.modify (· ++ ["open"])
      throw (IO.userError "synthetic open failure")
    configRequest := fun _ => do
      events.modify (· ++ ["network"])
      throw (IO.userError "unexpected network request") }
  let (status, out, err) ← runCase services ["fm-fetch-config", "malformed", "-o", "unused"]
  check "config writer before invite decode" (status == 1 && out.isEmpty && err.startsWith "outputFailure:")
  check "config no action before writer" ((← events.get) == ["open"])
  IO.println "config injected ordering: 2/2"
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

end CyberkrillTests
