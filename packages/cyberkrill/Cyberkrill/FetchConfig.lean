/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Base64
import Cyberkrill.Invite
import FedimintInvite.FederationId
import Cyberkrill.SecureUrl
import HttpRust
import Cyberkrill.TimeoutFlags

namespace Cyberkrill.FetchConfig
open Lean

/-- Fetch/decode failures continue guardian iteration. Validation and config
parsing use the outer Error channel and never enter this channel. -/
inductive FetchError where
  | transport (code : String)
  | decode (code : String)
  /-- The answer was 401 or 403. `secret`: the invite holds an API secret. -/
  | unauthorized (secret : Bool)

def FetchError.message : FetchError → String
  | .transport code | .decode code => code
  | .unauthorized false => "fmAccessDenied: a request to a guardian was answered 401 or 403. The " ++
      "federation may want an API secret, which this invite does not hold, or a proxy or firewall refused"
  | .unauthorized true => "fmAccessDenied: a request to a guardian was answered 401 or 403. The guardian " ++
      "may not accept the invite's API secret, or a proxy or firewall refused. After a redirect to " ++
      "another server the secret is not sent"

private def failure (code : String) : Error := .onchain code

/-- A guardian's API over HTTP: its WebSocket URL with the scheme replaced everywhere,
including in URL query/path text. -/
def apiUrl (url : String) : String := (url.replace "wss://" "https://").replace "ws://" "http://"

/-- Global replacement precedes trimming, including URL query/path text. Invite
decoding already caps the consensus payload; redirects have a separate bound. -/
def configUrl (url : String) : String :=
  String.ofList ((apiUrl url).toList.reverse.dropWhile (· == '/')).reverse ++ "/config"

/-- What fedimintd answers: a JSON-RPC call of `client_config` with no authentication. -/
def clientConfigRequest : String :=
  "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"client_config\",\"params\":[{\"auth\":null,\"params\":null}]}"

private def numberBounded (token : String) : Except FetchError Unit := do
  if token.length > 2048 then throw (.decode "fmJsonTokenLimit")
  let unsigned := if token.startsWith "-" then (token.drop 1).toString else token
  let parts := (unsigned.replace "E" "e").splitOn "e"
  if (parts.head!.replace "." "").length > 1024 then throw (.decode "fmJsonCoefficientLimit")
  let exponent := parts[1]?.getD "0"
  let exponent := if exponent.startsWith "+" || exponent.startsWith "-" then
    (exponent.drop 1).toString else exponent
  let digits := String.ofList (exponent.toList.dropWhile (· == '0'))
  if digits.length > 4 || digits.toNat?.getD 0 > 1024 then throw (.decode "fmJsonExponentLimit")

/-- serde_json::Value rejects numbers that round to infinity. Like the price
preflight, compare against the binary64 overflow midpoint without allocating
large powers for tiny numbers or zero. Lexical bounds have already run. -/
private def finiteNumber (token : String) : Bool := Id.run do
  let unsigned := if token.startsWith "-" then (token.drop 1).toString else token
  let parts := (unsigned.replace "E" "e").splitOn "e"
  let decimals := parts.head!.splitOn "."
  let fraction := decimals[1]?.getD ""
  let coefficient := decimals.head! ++ fraction
  let significant := String.ofList (coefficient.toList.dropWhile (· == '0'))
  if significant.isEmpty then return true
  let raw := parts[1]?.getD "0"
  let digits := String.ofList (raw.toList.dropWhile (fun c => c == '+' || c == '-' || c == '0'))
  let magnitude := digits.toNat?.getD 0
  let exponent : Int := if raw.startsWith "-" then -(magnitude : Int) else magnitude
  let order := (significant.length : Int) - 1 + exponent - fraction.length
  if order < 308 then return true
  if order > 308 then return false
  let power := exponent - (fraction.length : Int)
  let n := significant.toNat?.getD 0
  let midpoint := 2^1024 - 2^970
  return if power ≥ 0 then n * 10^power.toNat < midpoint
    else n < midpoint * 10^power.natAbs

private def hex? (chars : List Char) : Option Nat := do
  if chars.length != 4 then none else do
    let mut n := 0
    for c in chars do
      let d ← if '0' ≤ c && c ≤ '9' then some (c.toNat - '0'.toNat)
        else if 'a' ≤ c.toLower && c.toLower ≤ 'f' then some (c.toLower.toNat - 'a'.toNat + 10)
        else none
      n := 16 * n + d
    return n

/-- Lexical bounds precede all recursive parsing and numeric expansion, even
for fields that the config projection ignores. Escaped quotes stay quoted.
Value deserialization, unlike IgnoredAny, also rejects lone UTF-16 surrogates. -/
private def preflight (body : String) : Except FetchError Unit := do
  let mut rest := body.toList
  let mut quoted := false
  let mut depth := 0
  for _ in [:rest.length] do
    let c :: tail := rest | break
    rest := tail
    if quoted then
      if c == '\\' then
        if rest.head? == some 'u' then
          if let some unit := hex? (rest.drop 1 |>.take 4) then
            if 0xD800 ≤ unit && unit ≤ 0xDBFF then
              let low := rest.drop 5
              unless low.take 2 == ['\\', 'u'] &&
                  ((hex? (low.drop 2 |>.take 4)).any fun n => 0xDC00 ≤ n && n ≤ 0xDFFF) do
                throw (.decode "fmJsonDecode")
              rest := low.drop 6
            else
              if 0xDC00 ≤ unit && unit ≤ 0xDFFF then throw (.decode "fmJsonDecode")
              rest := rest.drop 5
          else rest := rest.drop 1
        else rest := rest.drop 1
      else if c == '"' then quoted := false
    else if c == '"' then quoted := true
    else if c == '-' || ('0' ≤ c && c ≤ '9') then
      let chars := rest.takeWhile (fun ch => "0123456789eE+.-".contains ch)
      rest := rest.drop chars.length
      let token := String.ofList (c :: chars)
      numberBounded token
      unless finiteNumber token do throw (.decode "fmJsonNumberRange")
      if (rest.dropWhile (fun ch => " \t\r\n".contains ch)).head? == some ':' then
        throw (.decode "fmJsonDecode")
    else if c == '[' || c == '{' then
      depth := depth + 1
      if depth ≥ 128 then throw (.decode "fmJsonDepthLimit")
    else if c == ']' || c == '}' then
      depth := depth - 1

private def urlError (e : Lightning.LnurlError) : FetchError :=
  .transport (match e with
    | .unsupportedScheme => "unsupportedScheme"
    | .unsupportedUrlForm _ => "unsupportedUrlForm"
    | _ => "fmInvalidUrl")

private def transportError : HttpRust.Error → FetchError
  | .tooLarge _ => .transport "fmResponseTooLarge"
  | .timeout _ _ => .transport "fmTimeout"
  | .connect _ _ => .transport "fmConnect"
  | .tls _ _ => .transport "fmTls"
  | .transport _ _ => .transport "fmTransport"

/-- How Fedimint sends an invite's API secret: basic credentials with the user name `fedimint`. -/
def authorization (secret : String) : String × String :=
  ("Authorization", "Basic " ++ Bitcoin.Base64.encode ("fedimint:" ++ secret).toUTF8)

/-- The origin of a request URL: whether it is HTTPS, its host in lower case, and its port. `none`
when the authority is spelled in any way but a plain host with an optional decimal port, or the port
is over 65535. -/
def origin? (url : String) : Option (Bool × List Char × Nat) := do
  let chars := url.toList
  let (secure, rest) ← if chars.take 8 = "https://".toList then some (true, chars.drop 8)
    else if chars.take 7 = "http://".toList then some (false, chars.drop 7)
    else none
  let authority := rest.takeWhile fun c => c != '/' && c != '?' && c != '#'
  let host := (authority.takeWhile (· != ':')).map Char.toLower
  let port := (authority.dropWhile (· != ':')).drop 1
  let number := if port.isEmpty then (if secure then 443 else 80)
    else port.foldl (fun n c => n * 10 + (c.toNat - 48)) 0
  if host.isEmpty || !host.all (fun c => c.isAlphanum || "-._".toList.contains c) ||
      !port.all Char.isDigit || 65535 < number then none
  else some (secure, host, number)

/-- Both URLs have a known origin and it is the same one. -/
def sameOrigin (a b : String) : Bool := (origin? a).isSome && origin? a = origin? b

/-- A guardian's address with only the scheme at its start replaced. `apiUrl` replaces it everywhere,
which can change the host too: `wss://news://` names the host `news`. No theorem says that the two
schemes mean the same address. -/
def guardianUrl (address : String) : String :=
  let chars := address.toList.dropWhile (·.toNat ≤ 32)
  if chars.take 6 = "wss://".toList then "https://" ++ String.ofList (chars.drop 6)
  else if chars.take 5 = "ws://".toList then "http://" ++ String.ofList (chars.drop 5)
  else address

/-- The URL the first request to a guardian goes to, for its `/config` or its API. When that request
carries the invite's API secret, a URL that is not of the origin the guardian's address names is
refused. -/
def requestUrl (guardian : String) (withSecret : Bool) (url : String) :
    Except Lightning.LnurlError String := do
  let url := ((← Lightning.Lnurl.normalizeUrl url).splitOn "#").headD ""
  let own := (Lightning.Lnurl.normalizeUrl (guardianUrl guardian)).toOption.getD ""
  if withSecret && !sameOrigin own url then throw .invalidHost
  return url

def isAuthorization (field : String × String) : Bool := field.1.toLower == "authorization"

/-- The request that follows a redirect to `next`. POST switches to GET on 301/302/303, dropping its
body and content headers; 307/308 retain them, as in tower-http 0.6.8. A redirect to another origin
drops the header with the API secret, and nothing puts it back on a later hop. A guardian can put the
secret in a URL it redirects through, so no hop names the last URL in `Referer` when the first request
carried the secret (`withSecret`), whether or not the header is still there. -/
def redirected (withSecret : Bool) (req : HttpRust.Request) (status : Nat) (next : String) :
    HttpRust.Request :=
  let previous := req.url
  let toGet := [301, 302, 303].contains status
  let fields := req.headers.filter fun h =>
    !(toGet && ["content-type", "content-length", "content-encoding",
      "transfer-encoding"].contains h.1.toLower) && h.1.toLower != "referer" &&
    (sameOrigin previous next || !isAuthorization h)
  let referer := ((Lightning.Lnurl.normalizeUrl previous).toOption.getD previous).splitOn "#" |>.headD ""
  { req with
    url := next
    method := if toGet then .get else req.method
    body := if toGet then none else req.body
    -- configRedirect has already refused any step from HTTPS to HTTP.
    headers := if withSecret then fields else fields.push ("Referer", referer) }

def configRedirect (base location : String) : Except FetchError (Option String) :=
  secureRedirect urlError (fun host => .transport s!"fmInsecureUrl: {host}") base location

/-- Each hop reaches the supplied capability, so tests guard every destination. -/
private def response (request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.AcquiredResponse))
    (withSecret : Bool) (req : HttpRust.Request) (remaining : Nat) : IO (Except FetchError HttpRust.AcquiredResponse) := do
  if req.url.utf8ByteSize > 8192 then return .error (.transport "fmUrlLimit")
  let result ← request req
  let r ← match result with
    | .error e => return .error (transportError e)
    | .ok r => pure r
  if r.body.size > req.maxResponseBytes.toNat then return .error (.transport "fmResponseTooLarge")
  if [301, 302, 303, 307, 308].contains r.status.toNat then
    let location : Option String := match r.headerBytes with
      | some fields => (fields.find? (fun h => h.1 == "location")).bind (fun h => String.fromUTF8? h.2)
      | none => (r.headers.find? (fun h => h.1 == "location")).map (·.2)
    if let some location := location then
      if location.utf8ByteSize > 8192 then return .error (.transport "fmUrlLimit")
      match configRedirect req.url location with
      | .error e => return .error e
      | .ok none => pure ()
      | .ok (some next) =>
        match remaining with
        | 0 => return .error (.transport "fmRedirectLimit")
        | n + 1 => return ← response request withSecret (redirected withSecret req r.status.toNat next) n
  return .ok r

private def successful (r : HttpRust.AcquiredResponse) : Bool := 200 ≤ r.status.toNat && r.status.toNat < 300

/-- Limits per actual request: ten seconds to connect and sixty in all, unless the command
line chose others. -/
structure Limits where
  connectTimeoutMs : UInt32 := 10000
  totalTimeoutMs : UInt32 := 60000

/-- The limits chosen on the command line; one left out keeps its default. -/
def Limits.withTimeouts (limits : Limits) (timeouts : TimeoutConfig) : Limits where
  connectTimeoutMs := timeouts.connect limits.connectTimeoutMs
  totalTimeoutMs := timeouts.total limits.totalTimeoutMs

/-- Whether the answer is a 401 or 403. -/
private def denied (answer : Except FetchError HttpRust.AcquiredResponse) : Bool :=
  answer.toOption.any fun r => r.status == 401 || r.status == 403

private def decodeBody (r : HttpRust.AcquiredResponse) : Except FetchError Json := do
  unless successful r do throw (.transport "fmHttpStatus")
  if r.bodyError.isSome then throw (.decode "fmBodyRead")
  let some text := String.fromUTF8? r.body | throw (.decode "fmUtf8Decode")
  preflight text
  (Json.parse text).mapError (fun _ => .decode "fmJsonDecode")

/-- A JSON-RPC reply rather than a configuration: an object with `jsonrpc` and no `global`. -/
def isRpcReply (value : Json) : Bool :=
  (value.getObjVal? "jsonrpc").isOk && (value.getObjVal? "global").toOption.isNone

/-- The configuration in a `client_config` reply, laid out as `/config` lays it out. fedimintd
writes the members of the global section beside `modules`. -/
def rpcConfig (reply : Json) : Except FetchError Json := do
  unless (reply.getObjValAs? String "jsonrpc").toOption == some "2.0" &&
      (reply.getObjValAs? Nat "id").toOption == some 1 &&
      (reply.getObjVal? "error").toOption.isNone do throw (.decode "fmRpcError")
  let .ok result := reply.getObjVal? "result" | throw (.decode "fmRpcError")
  unless (result.getObjVal? "api_endpoints").isOk do throw (.decode "fmRpcError")
  return Json.mkObj <| [("global", result),
    ("modules", (result.getObjVal? "modules").toOption.getD (Json.mkObj []))] ++
    ((result.getObjVal? "federation_id").toOption.map fun id => ("federation_id", id)).toList

/-- A guardian's configuration, and whether it came as a reply to `client_config`. Every request
carries the invite's API secret when it has one, and then nothing is asked of a host other than the
one the address names. A guardian that failed and answered any request with 401 or 403 denied access,
whatever its other answers were. JSON from `/config` that is no JSON-RPC reply is not a failure
here: `validate` refuses it if it is no configuration. -/
private def fromGuardian (request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.AcquiredResponse))
    (limits : Limits) (secret : Option String) (guardian : String) : IO (Except FetchError (Json × Bool)) := do
  let url ← match requestUrl guardian secret.isSome (configUrl guardian) with
    | .error e => return .error (urlError e)
    | .ok url => pure url
  let req : HttpRust.Request := {
    url := url
    headers := (secret.map authorization).toArray
    connectTimeoutMs := limits.connectTimeoutMs
    totalTimeoutMs := limits.totalTimeoutMs
    maxResponseBytes := 1048576 }
  let post := fun (url body : String) => response request secret.isSome { req with
    url, method := .post, body := some body.toUTF8
    headers := req.headers.push ("Content-Type", "application/json") } 10
  let settle := fun (answers : List (Except FetchError HttpRust.AcquiredResponse))
      (outcome : Except FetchError (Json × Bool)) =>
    if answers.any denied then outcome.mapError fun _ => .unauthorized secret.isSome else outcome
  let get ← response request secret.isSome req 10
  let result ← match get with
    | .ok r => if successful r then pure get else post url "{}"
    | .error _ => post url "{}"
  let config := result >>= decodeBody
  -- A guardian that answers, but with an error status or as a JSON-RPC server, has no
  -- `/config`: fedimintd serves its configuration as the JSON-RPC method `client_config`.
  let asked := match result, config with
    | .ok _, .ok value => isRpcReply value
    | .ok r, .error _ => !successful r
    | .error _, _ => get.toOption.any (!successful ·)
  unless asked do return settle [get, result] (config.map (·, false))
  let api ← match requestUrl guardian secret.isSome (apiUrl guardian) with
    | .error e => return settle [get, result] (.error (urlError e))
    | .ok api => pure api
  let reply ← post api clientConfigRequest
  return settle [get, result, reply] ((reply >>= decodeBody >>= rpcConfig).map (·, true))

def field (j : Json) (key : String) : Option Json := (j.getObjVal? key).toOption
def string (j : Json) (key : String) : Option String := (field j key).bind (·.getStr?.toOption)

def asciiDigit : Char → Option Nat
  | '0' => some 0 | '1' => some 1 | '2' => some 2 | '3' => some 3 | '4' => some 4
  | '5' => some 5 | '6' => some 6 | '7' => some 7 | '8' => some 8 | '9' => some 9
  | _ => none

def peerDigits (digits : List Char) : Option Nat :=
  if digits.isEmpty then none
  else do
    let values ← digits.mapM asciiDigit
    let significant := values.dropWhile (· == 0)
    if significant.length > 5 then none
    else
      let n := significant.foldl (fun total digit => total * 10 + digit) 0
      if n ≤ 65535 then some n else none

def peer? (text : String) : Option Nat :=
  peerDigits (match text.toList with | '+' :: tail => tail | chars => chars)

/-- Interpret one member of the endpoint map. -/
def peerUrl (key : String) (value : Json) : Except Error FedimintInvite.PeerUrl := do
  let some peer := peer? key | throw (failure "fmInvalidPeerId")
  let some url := string value "url" | throw (failure "fmInvalidApiEndpoints")
  let some name := string value "name" | throw (failure "fmInvalidApiEndpoints")
  return ⟨UInt16.ofNat peer, url, name⟩

/-- The entries of `api_endpoints` in fedimintd's layout: under each peer id, an object with the
guardian's URL and name. Operates on the parsed JSON object: `Lean.Json.parse` refuses the same
member name twice, and `federationIdOf` rejects distinct names of one peer id, such as `"1"` and
`"01"`. -/
def peerUrls (endpoints : Json) : Except Error (List FedimintInvite.PeerUrl) := do
  let .ok members := endpoints.getObj? | throw (failure "fmInvalidApiEndpoints")
  members.toList.mapM fun (key, value) => peerUrl key value

/-- Whether the configuration's endpoints imply its federation ID: always for a reply to
`client_config`, and for a `/config` whose endpoints hold objects. A `/config` whose endpoints
are URLs alone, as the Reference reads them, names no guardian and implies nothing. -/
def derivesId (rpc : Bool) (endpoints : Json) : Bool :=
  rpc || endpoints.getObj?.toOption.any (·.toList.any fun (_, value) => value.getObj?.isOk)

/-- Whether the config states an ID, after checking its type and value. -/
def statedId (config : Json) (id : String) : Except Error Bool :=
  match field config "federation_id" with
  | none => .ok false
  | some (.str value) =>
    if value = id then .ok true else .error (failure "fmFederationIdMismatch")
  | some _ => .error (failure "fmFederationIdType")

/-- Check the configuration against the invite's federation ID `id`. A `federation_id` the
configuration states must be `id`, as in the Reference. When the endpoints imply an ID
(`derivesId`), it is the SHA-256 of their consensus encoding, and it must be `id` too, binding the
returned `api_endpoints` to `id` (other fields of the configuration, such as `modules`, are not
covered by that hash). `true` when nothing tied the configuration to `id`: neither a stated nor an
implied ID. -/
def validate (config : Json) (id : String) (rpc : Bool) : Except Error Bool := do
  let some endpoints := (field config "global").bind (field · "api_endpoints") |
    throw (failure "fmMissingApiEndpoints")
  let stated ← statedId config id
  unless derivesId rpc endpoints do return !stated
  let some implied := FedimintInvite.federationIdOf (← peerUrls endpoints) |
    throw (failure "fmInvalidPeerId")
  unless implied == id do throw (failure "fmFederationIdMismatch")
  return false

/-- The version as text, or fedimintd's `major` and `minor` joined by a dot. -/
private def consensusVersion (global : Json) : String :=
  match field global "consensus_version" with
  | some (.str text) => text
  | some value =>
    match value.getObjValAs? Nat "major", value.getObjValAs? Nat "minor" with
    | .ok major, .ok minor => s!"{major}.{minor}"
    | _, _ => "unknown"
  | none => "unknown"

private def parseConfig (config : Json) (id : String) : Except Error Json := do
  let global := (field config "global").getD .null
  let endpoints := (field global "api_endpoints").getD .null
  let .ok endpoints := endpoints.getObj? | throw (failure "fmInvalidApiEndpoints")
  let metadataValue := (field global "meta").getD .null
  let metadata := metadataValue.getObj?.toOption.map (·.toList) |>.getD []
  let metadata := metadata.filterMap fun (key, value) => value.getStr?.toOption.map (key, ·)
  -- serde_json's default map iterates lexicographically; stable numeric sorting
  -- preserves that order for spellings such as +1, 01 and 1.
  let endpoints := endpoints.toList.mergeSort (fun a b => a.1 ≤ b.1)
  let mut guardians : List (Nat × Json) := []
  for (key, value) in endpoints do
    let some peer := peer? key | throw (failure "fmInvalidPeerId")
    -- A URL, as `/config` gives it, or fedimintd's object with the URL and the guardian's name.
    let some url := value.getStr?.toOption.orElse (fun _ => string value "url") |
      throw (failure "fmEndpointType")
    let name := (string metadataValue s!"guardian_{peer}_name").orElse fun _ => string value "name"
    guardians := (peer, Json.mkObj [("peer_id", toJson peer),
      ("name", toJson name), ("url", .str url)]) :: guardians
  guardians := guardians.reverse.mergeSort (fun a b => a.1 ≤ b.1)
  return Json.mkObj [("federation_id", .str id),
    ("federation_name", toJson (string metadataValue "federation_name")),
    ("guardians", toJson (guardians.map (·.2))),
    ("consensus_version", .str (consensusVersion global)),
    ("modules", (field config "modules").getD (Json.mkObj [])),
    ("meta", Json.mkObj (metadata.map fun (k, v) => (k, .str v)))]

/-- A guardian reached over Iroh, which this version cannot do. -/
def isIroh (guardian : FedimintInvite.Guardian) : Bool :=
  (guardian.url.toList.take 7).map Char.toLower = "iroh://".toList

def fetch (input : String) (request := HttpRust.requestDetailed)
    (warn : String → IO Unit := fun _ => pure ()) (limits : Limits := {}) : IO (Except Error Json) := do
  let invite ← match InviteCli.decode input with
    | .error e => return .error e | .ok invite => pure invite
  let guardians := invite.guardians.filter (!isIroh ·)
  if guardians.isEmpty then
    return .error (failure ("fmIrohOnly: every guardian address in this invite needs Iroh, which this " ++
      "version does not support"))
  let mut last := "fmNoGuardian"
  let mut refused := false
  let mut unusable : List Error := []
  for guardian in guardians do
    match ← fromGuardian request limits invite.apiSecret guardian.url with
    | .error e =>
      -- One guardian that denied access explains more than how the others failed.
      unless refused do last := e.message
      refused := refused || (e matches .unauthorized _)
    | .ok (config, rpc) =>
      match return (← validate config invite.federationId rpc, ← parseConfig config invite.federationId) with
      | .error e => unusable := unusable ++ [e]
      | .ok (missing, result) =>
        for e in unusable do
          warn s!"warning: fmGuardianSkipped: The configuration of another guardian was refused: {e.message}\n"
        if missing then warn "Could not verify federation ID from config\n"
        return .ok result
  -- A configuration that was refused, perhaps for another federation, says more than a failed request.
  return .error (unusable.head?.getD (failure ("fmAllGuardiansFailed: " ++ last)))

end Cyberkrill.FetchConfig
