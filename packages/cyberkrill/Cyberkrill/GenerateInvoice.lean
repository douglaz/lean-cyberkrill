/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.Lightning
import Cyberkrill.SecureUrl
import Lightning.Lnurl.Models
import HttpRust
import Cyberkrill.TimeoutFlags

namespace Cyberkrill.GenerateInvoice
open Lean

private def lnurlError (e : Lightning.LnurlError) : Error :=
  .lightning ((reprStr e).replace "Lightning.LnurlError." "")

private def serviceUrl (url : String) : Except Error String :=
  if url.utf8ByteSize > 8192 then .error (.lightning "lnurlUrlLimit") else .ok url

def redirect (base location : String) : Except Error (Option String) := do
  (Lightning.Lnurl.resolveRedirect base (← serviceUrl location)).mapError lnurlError

/-- Whether HTTPS has been used once `url` is asked, where `secured` says whether it was before. After an
HTTPS request a URL with any other scheme is refused: whoever is on the path of a plain request could
answer it with an invoice of their own. The error names the host alone. -/
def staysSecure (secured : Bool) (url : String) : Except Error Bool :=
  secureHop lnurlError (fun host => .lightning
    s!"lnurlInsecureUrl: After an HTTPS request, {host} is not asked over plain HTTP") secured url

/-- reqwest 0.12.28's default policy follows at most ten redirects. Every
hop uses the supplied capability, retaining its guard, TLS checks and bounds, and has the
limits to itself: one second to connect and two in all unless the command line chose others. Before each
hop `staysSecure` judges its URL, and the answer comes with whether HTTPS has been used. -/
private def getResponse (request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.Response))
    (timeouts : TimeoutConfig) (secured : Bool) (url : String) (remaining : Nat) :
    IO (Except Error (HttpRust.Response × Bool)) := do
  let secured ← match staysSecure secured url with
    | .error e => return .error e
    | .ok secured => pure secured
  let req : HttpRust.Request := {
    url := url
    connectTimeoutMs := timeouts.connect 1000
    totalTimeoutMs := timeouts.total 2000
    maxResponseBytes := 1048576 }
  let response ← match ← request req with
    | .error e => return .error (.lightning ("lnurlTransport: " ++ reprStr e))
    | .ok response => pure response
  if [301, 302, 303, 307, 308].contains response.status.toNat then
    if let some (_, location) := response.headers.find? (fun pair => pair.1 == "location") then
      match redirect url location with
      | .error e => return .error e
      | .ok none => pure ()
      | .ok (some next) =>
        match remaining with
        | 0 => return .error (.lightning "lnurlTransport: redirectLimit")
        | fuel + 1 => return ← getResponse request timeouts secured next fuel
  return .ok (response, secured)

/-- Bound token size and exponent magnitude before JSON numeric expansion.
The lexical pass follows the price parser's string/number separation, without
its value rewriting or additional whole-document validation. -/
private def numberBounded (token : String) : Bool := Id.run do
  if token.length > 2048 then return false
  let unsigned := if token.startsWith "-" then (token.drop 1).toString else token
  let parts := (unsigned.replace "E" "e").splitOn "e"
  if parts.length > 2 then return false
  if (parts.head!.replace "." "").length > 1024 then return false
  let exponent := parts[1]?.getD "0"
  let exponent := if exponent.startsWith "+" || exponent.startsWith "-" then
    (exponent.drop 1).toString else exponent
  let digits := String.ofList (exponent.toList.dropWhile (· == '0'))
  if digits.length > 4 then return false
  return digits.toNat?.getD 0 ≤ 1024

/-- Bound provider numbers and containers before recursive JSON parsing.
The container limit matches the price parser: depth 128 or greater is refused. -/
private def jsonBounded (body : String) : Bool := Id.run do
  let mut rest := body.toList
  let mut quoted := false
  let mut depth := 0
  for _ in [:rest.length] do
    let c :: tail := rest | break
    rest := tail
    if quoted then
      if c == '\\' then rest := rest.drop 1
      else if c == '"' then quoted := false
    else if c == '"' then quoted := true
    else if c == '-' || ('0' ≤ c && c ≤ '9') then
      let chars := rest.takeWhile (fun ch => "0123456789eE+.-".contains ch)
      rest := rest.drop chars.length
      unless numberBounded (String.ofList (c :: chars)) do return false
    else if c == '[' || c == '{' then
      depth := depth + 1
      if depth ≥ 128 then return false
    else if c == ']' || c == '}' then
      if depth == 0 then return false
      depth := depth - 1
  return true

/-- HTTP status is intentionally not a JSON success condition. -/
private def getJson (request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.Response))
    (timeouts : TimeoutConfig) (secured : Bool) (url : String) : IO (Except Error (Json × Bool)) := do
  match ← getResponse request timeouts secured url 10 with
  | .error e => return .error e
  | .ok (response, secured) => return do
    let some text := String.fromUTF8? response.body | throw (.lightning "malformedResponse: UTF-8")
    unless jsonBounded text do throw (.lightning "malformedResponse: JSON")
    let value ← (Json.parse text).mapError (fun _ => .lightning "malformedResponse: JSON")
    return (value, secured)

/-- Seconds by which this computer's clock may be ahead of the service's. -/
def clockSlack : Nat := 600

/-- LUD-06: the invoice a service returns is for exactly the amount asked, and its description
hash is the SHA-256 of the metadata the service sent first. It has not expired `now`, in seconds since
1970, or did so within the `clockSlack`, since the clock here may be ahead. -/
def verifyInvoice (now : Nat) (amount : Bitcoin.Amount) (metadata : String)
    (parts : Lightning.Bolt11.Parts) : Bool :=
  decide (now < parts.timestamp + parts.expiry.toNat + clockSlack ∧
    parts.hrp.amount = some amount ∧
    parts.description = some (.inr (Sha256.sha256String metadata).bytes))

/-- The command's answer from the service's reply to the callback: its invoice, once the
signature holds and the invoice is the one asked for. -/
def accepted (now : Nat) (address : String) (amount : Bitcoin.Amount) (comment : Option String)
    (pay : Lightning.LnurlPayRequest) (response : Json) : Except Error Json := do
  let result ← (Lightning.LnurlPayCallback.fromJson response).mapError lnurlError
  let invoice ← LightningCli.parseInvoice result.pr
  unless verifyInvoice now amount pay.metadata invoice.toParts do throw (.lightning "lnurlInvoiceMismatch")
  let decoded ← (Json.parse (LightningCli.invoiceJson invoice)).mapError
    (fun _ => .lightning "malformedResponse: decoded invoice")
  return Json.mkObj [("lightning_address", toJson address), ("amount_msats", toJson amount.msat),
    ("comment", toJson comment), ("invoice", toJson result.pr), ("decoded_invoice", decoded)]

/-- The warning for an answer whose invoice is for a test network. The address does not say which network
it is for, so such an invoice is handed on. -/
def testNetwork (answer : Json) : Option String :=
  match answer.getObjVal? "decoded_invoice" >>= (·.getObjValAs? String "network") with
  | .ok "bitcoin" | .error _ => none
  | .ok network => some s!"lnurlTestNetwork: The invoice is for {network}, not for mainnet"

/-- Request an invoice after discovery, enforcing the provider's limits before callback IO. `secured` says
whether discovery used HTTPS. -/
def fetchCallback (address : String) (amount : Bitcoin.Amount) (comment : Option String)
    (pay : Lightning.LnurlPayRequest) (secured : Bool)
    (request : HttpRust.Request → IO (Except HttpRust.Error HttpRust.Response))
    (timeouts : TimeoutConfig) (warn : String → IO Unit := fun _ => pure ()) : IO (Except Error Json) := do
  unless pay.tag == "payRequest" do return .error (.lightning "lnurlTag")
  if amount.msat < pay.minSendable.msat || amount.msat > pay.maxSendable.msat then
    return .error (.lightning s!"Amount {amount.msat} msats is outside allowed range: {pay.minSendable.msat} - {pay.maxSendable.msat} msats")
  if let some text := comment then
    if let some limit := pay.commentAllowed then
      -- LUD-12 counts characters, not bytes.
      if text.length > limit then
        return .error (.lightning s!"Comment length {text.length} exceeds maximum allowed length: {limit}")
  let source ← match serviceUrl pay.callback with
    | .error e => return .error e | .ok url => pure url
  let callback ← match Lightning.Lnurl.callbackUrl source amount.msat comment with
    | .error e => return .error (lnurlError e) | .ok url => pure url
  let response ← match ← getJson request timeouts secured callback with
    | .error e => return .error e | .ok (j, _) => pure j
  let now := (← Std.Time.Timestamp.now).toSecondsSinceUnixEpoch.val.toNat
  let answer := accepted now address amount comment pay response
  if let some text := answer.toOption.bind testNetwork then warn text
  return answer

/-- Where a Lightning address is looked up, which also says whether it is one. -/
def addressUrl (address : String) : Except Error String := do
  let [name, domain] := address.splitOn "@" | throw (lnurlError .malformedAddress)
  unless name != "." && name != ".." &&
      name.toList.all (fun c => c.toNat < 128 && (c.isAlphanum || "-_.+".contains c)) &&
      domain.toList.all (fun c => !("/?#\\%".contains c || Lightning.Lnurl.whiteSpace c ||
        c.toNat < 32 || (127 ≤ c.toNat && c.toNat ≤ 159))) do
    throw (lnurlError .malformedAddress)
  (Lightning.lightningAddressUrl address >>= Lightning.Lnurl.normalizeUrl).mapError lnurlError

/-- Discover the provider's payment parameters and request an invoice with the same limits. -/
def fetch (address : String) (amount : Bitcoin.Amount) (comment : Option String)
    (request := HttpRust.request) (timeouts : TimeoutConfig := {})
    (warn : String → IO Unit := fun _ => pure ()) : IO (Except Error Json) := do
  let url ← match addressUrl address with
    | .error e => return .error e
    | .ok url => pure url
  let (response, secured) ← match ← getJson request timeouts false url with
    | .error e => return .error e | .ok answer => pure answer
  let pay ← match Lightning.LnurlPayRequest.fromJson response with
    | .error e => return .error (lnurlError e) | .ok pay => pure pay
  fetchCallback address amount comment pay secured request timeouts warn

end Cyberkrill.GenerateInvoice
