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

end CyberkrillTests
