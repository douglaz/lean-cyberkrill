/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cyberkrill.PriceFeed
import Std.Net.Addr
import Std.Time

namespace Cyberkrill.Augur
open Lean Std.Time

inductive Confidence where
  | p05 | p20 | p50 | p80 | p95
  deriving DecidableEq, Repr

def Confidence.key : Confidence → String
  | .p05 => "0.05" | .p20 => "0.20" | .p50 => "0.50" | .p80 => "0.80" | .p95 => "0.95"

def parseConfidence (text : String) : Except Error Confidence :=
  match [.p05, .p20, .p50, .p80, .p95].find? (fun (c : Confidence) => c.key == text) with
  | some c => .ok c
  | none => .error (.onchain "augurConfidence: Expected 0.05, 0.20, 0.50, 0.80 or 0.95")

structure Request where
  base : String
  blocks : Nat
  confidence : Confidence := .p80

def parseBlocks (text : String) : Except Error Nat := do
  let error := Error.onchain "augurBlocks: Expected a whole number from 3 to 144"
  unless text.toList.all (fun c => '0' ≤ c && c ≤ '9') do throw error
  let some n := text.toNat? | throw error
  if 3 ≤ n && n ≤ 144 then return n else throw error

def baseUrl (text : String) : Except Error String := do
  let invalid := Error.onchain "augurUrl: Expected an HTTPS URL or a loopback HTTP URL without user info, query or fragment"
  let scheme := String.ofList (text.toList.takeWhile (· != ':')) |>.toLower
  unless scheme == "http" || scheme == "https" do throw invalid
  let rest := (text.drop scheme.length).toString
  unless rest.startsWith "://" do throw invalid
  let rest := (rest.drop 3).toString
  unless text.toList.all (fun c => c.toNat > 32 && c.toNat < 127 && !"?#\\".contains c) do throw invalid
  let authority := rest.toList.takeWhile (· != '/')
  let path := rest.toList.drop authority.length
  unless !authority.isEmpty && !authority.contains '@' do throw invalid
  let (host, port, loopback) ← if authority.head? == some '[' then do
    let address := authority.tail.takeWhile (· != ']')
    let ']' :: port := authority.tail.drop address.length | throw invalid
    let some ip := Std.Net.IPv6Addr.ofString (String.ofList address) | throw invalid
    pure (s!"[{ip}]", port, ip == Std.Net.IPv6Addr.ofParts 0 0 0 0 0 0 0 1)
  else do
    let chars := authority.takeWhile (· != ':')
    let host := (String.ofList chars).toLower
    unless !host.isEmpty && chars.all (fun c => c.isAlphanum || "-._".contains c) do throw invalid
    let localName := host == "localhost" || host == "localhost."
    let localIP := (Std.Net.IPv4Addr.ofString host).any (fun ip =>
      ip.octets[0] == 127 && toString ip == host)
    -- Keep cleartext localhost on loopback regardless of resolver configuration.
    pure (if scheme == "http" && localName then "127.0.0.1" else host,
      authority.drop chars.length, localName || localIP)
  unless port.isEmpty || (port.head? == some ':' && port.tail.all (fun c => '0' ≤ c && c ≤ '9') &&
      ((String.ofList port.tail).toNat?).any (fun n => 0 < n && n ≤ 65535)) do throw invalid
  unless scheme == "https" || loopback do throw invalid
  return scheme ++ "://" ++ host ++ String.ofList port ++
    String.ofList (path.reverse.dropWhile (· == '/')).reverse

def chainName (network : String) : Except Error String :=
  match network.toLower with
  | "mainnet" | "bitcoin" | "main" => .ok "main"
  | "testnet" | "test" => .ok "test"
  | "testnet4" => .ok "testnet4"
  | "signet" => .ok "signet"
  | "regtest" => .ok "regtest"
  | _ => .error (.onchain "invalidNetwork: Expected mainnet, testnet, testnet4, signet or regtest")

def feeConflict : Error := .onchain "feeConflict: Specify only one fee method"

-- Core's target and mode configure the same estimation method.
def checkFeeMethods (explicit secondary augur : Bool) : Except Error Unit :=
  if (explicit && secondary) || (explicit && augur) || (secondary && augur) then
    .error feeConflict
  else .ok ()

structure Answer where
  body : Json
  numbers : Array String

def maxAnswerBytes : Nat := 16384

def parseAnswer (body : ByteArray) : Except Error Answer := do
  let error := Error.onchain "augurJson: Invalid Augur JSON"
  unless body.size ≤ maxAnswerBytes do throw error
  let some text := String.fromUTF8? body | throw error
  let some (value@(.obj _), numbers) := PriceFeed.prepareJson text (preserveKeys := true) | throw error
  return ⟨value, numbers⟩

def unique (value : Json) (key label : String) : Except Error Json :=
  match PriceFeed.preparedFields value key with
  | [field] => .ok field
  | [] => .error (.onchain s!"augurQuote: {label} is missing")
  | _ => .error (.onchain s!"augurQuote: {label} appears more than once")

def selectedRate (answer : Answer) (request : Request) : Except Error String := do
  let estimates ← unique answer.body "estimates" "Estimates"
  let target ← unique estimates (toString request.blocks) "Requested target"
  let probabilities ← unique target "probabilities" "Probabilities"
  let confidence ← unique probabilities request.confidence.key "Requested confidence"
  let value ← unique confidence "fee_rate" "Fee rate"
  let some token := PriceFeed.preparedNumber answer.numbers value |
    throw (.onchain "augurRate: Fee rate must be a JSON number")
  return token

/-- An exact decimal in msat/vB, before rounding. Only JSON number tokens
from the answer are passed here. Moving the point by three digits uses an integer. -/
structure Decimal where
  coefficient : Nat
  power : Int
  deriving DecidableEq, Repr

private def digitsNat (digits : List Char) : Option Nat :=
  if !digits.isEmpty && digits.all (fun c => '0' ≤ c && c ≤ '9') then
    some (Nat.ofDigitChars 10 digits 0)
  else none

def rateDecimal (token : String) : Option Decimal := do
  let endsCoefficient := fun c => c == 'e' || c == 'E'
  let coefficient := token.toList.takeWhile (!endsCoefficient ·)
  let whole := coefficient.takeWhile (· != '.')
  let fraction := (coefficient.drop whole.length).drop 1
  let n ← digitsNat (whole ++ fraction)
  let shift : Int ← match (token.toList.dropWhile (!endsCoefficient ·)).drop 1 with
    | [] => some 0
    | '-' :: digits => (digitsNat digits).map (fun n => -(n : Int))
    | '+' :: digits => (digitsNat digits).map Int.ofNat
    | digits => (digitsNat digits).map Int.ofNat
  return ⟨n, shift + 3 - fraction.length⟩

def Decimal.numerator (value : Decimal) : Nat :=
  value.coefficient * 10 ^ value.power.toNat

def Decimal.denominator (value : Decimal) : Nat :=
  10 ^ (-value.power).toNat

def roundUp (n d : Nat) : Nat := n / d + if n % d == 0 then 0 else 1

def invalidRate : Error := .onchain "augurRate: Fee rate must be positive"
def rateOverflow : Error := .onchain "augurRate: Fee rate exceeds the millisatoshi range"

def coefficientLimit : Nat := 10 ^ maxAnswerBytes

def boundedRate (msat : Nat) : Except Error Nat :=
  if msat ≤ 18446744073709551615 then .ok msat else .error rateOverflow

def roundedMsat (value : Decimal) : Except Error Nat :=
  if value.coefficient == 0 then .error invalidRate else
  match value.power with
  | .ofNat power =>
    if power ≤ 19 then boundedRate (value.coefficient * 10 ^ power) else .error rateOverflow
  | .negSucc power =>
    -- The answer bounds the number of coefficient digits. This branch handles a rate
    -- below 1 msat without expanding an arbitrarily large power of ten.
    if power < maxAnswerBytes then boundedRate (roundUp value.coefficient (10 ^ (power + 1)))
    else if value.coefficient < coefficientLimit then .ok 1 else .error rateOverflow

/-- Read the UTC spelling used by Augur. The calendar validates month lengths
and leap days and converts the resulting date to days since the Unix epoch. -/
def timestampMs (text : String) : Option Int := do
  let y1 :: y2 :: y3 :: y4 :: '-' :: m1 :: m2 :: '-' :: d1 :: d2 :: 'T' ::
    h1 :: h2 :: ':' :: n1 :: n2 :: ':' :: s1 :: s2 :: fraction := text.toList | none
  let year ← digitsNat [y1, y2, y3, y4]
  let month ← digitsNat [m1, m2]
  let day ← digitsNat [d1, d2]
  let hour ← digitsNat [h1, h2]
  let minute ← digitsNat [n1, n2]
  let second ← digitsNat [s1, s2]
  let millis : Nat ← match fraction.reverse with
    | ['Z'] => some 0
    | 'Z' :: rest => do
      let '.' :: digits := rest.reverse | none
      unless digits.length ≤ 3 do none
      pure ((← digitsNat digits) * 10 ^ (3 - digits.length))
    | _ => none
  unless hour < 24 && minute < 60 && second < 60 do none
  if hm : 1 ≤ month ∧ month ≤ 12 then
    if hd : 1 ≤ day ∧ day ≤ 31 then do
      let date ← PlainDate.ofYearMonthDay? (Year.Offset.ofNat year) (Month.Ordinal.ofNat month hm)
        (Day.Ordinal.ofNat day hd)
      return date.toEpochDay.toMilliseconds.val + ((hour * 60 + minute) * 60 + second) * 1000 + millis
    else none
  else none

structure Quote where
  rate : Bitcoin.Amount
  serverRate : String
  blocks : Nat
  confidence : Confidence
  mempoolUpdateTime : String
  network : String
  deriving DecidableEq, Repr

def Quote.json (quote : Quote) : Json := Json.mkObj [
  ("fee_rate_sat_vb", .num ⟨quote.rate.msat, 3⟩),
  ("server_fee_rate_sat_vb", .str quote.serverRate),
  ("blocks", toJson quote.blocks), ("confidence", .str quote.confidence.key),
  ("mempool_update_time", .str quote.mempoolUpdateTime), ("network", .str quote.network)]

/-- A rate in sat/vB, without trailing zeros. -/
def satText (rate : Bitcoin.Amount) : String := (Json.num ⟨rate.msat, 3⟩).compress

/-- Whether a quote may set the fee: at most 10 sat/vB, or at most 5 times Core's estimate. Either
bound alone refuses right quotes: at low rates a right quote can be many times Core's estimate, and
in a spike right quotes are above any fixed rate. Without an estimate only the first bound counts. -/
def withinLimit (rate : Bitcoin.Amount) (estimate : Option Bitcoin.Amount) : Bool :=
  rate.msat ≤ 10000 || estimate.any (fun core => rate.msat ≤ 5 * core.msat)

/-- The refusal of a quote: what it was compared with, and the ways on. -/
def feeLimit (quote : Quote) (compared waysOn : String) : Error :=
  .onchain s!"augurFeeLimit: The server's rate of {satText quote.rate} sat/vB is above 10 sat/vB {compared}. {waysOn}"

/-- The warning for a quote above 200 sat/vB, when there is no node to compare it with. -/
def highFee (quote : Quote) : Option String :=
  if quote.rate.msat > 200000 then
    some <| s!"augurHighFee: The server's rate of {satText quote.rate} sat/vB is above 200 sat/vB. " ++
      "Compare it with another source before you use it"
  else none

def staleAllowed (answer : Answer) : Prop :=
  PriceFeed.preparedFields answer.body "stale" = [] ∨
    PriceFeed.preparedFields answer.body "stale" = [.bool false]

def checkStale (answer : Answer) : Except Error Unit :=
  match PriceFeed.preparedFields answer.body "stale" with
  | [] | [.bool false] => .ok ()
  | _ => .error (.onchain "augurStale: The server marked its fee estimates stale or sent an invalid stale field")

def networkText (answer : Answer) : Except Error String := do
  match PriceFeed.preparedFields answer.body "network" with
  | [] => throw (.onchain "augurNetwork: Augur server does not name its network")
  | [value] =>
    let some chain := PriceFeed.preparedString value | throw (.onchain "augurNetwork: Invalid network")
    return chain
  | _ => throw (.onchain "augurNetwork: Network appears more than once")

/-- Decide which quote, if any, the command may use. Errors carry fixed field
labels and numeric ages; they never echo server-provided text. -/
def accept (answer : Answer) (request : Request) (now : Int) (expected : String) : Except Error Quote := do
  checkStale answer
  let chain ← networkText answer
  unless chain == expected && ["main", "test", "testnet4", "signet", "regtest"].contains chain do
    throw (.onchain "augurNetwork: Server network does not match the expected Bitcoin chain")
  let rawTime ← unique answer.body "mempool_update_time" "Mempool update time"
  let some (stamp, time) := (PriceFeed.preparedString rawTime).bind (fun s => (timestampMs s).map (s, ·)) |
    throw (.onchain "augurTime: Invalid mempool update time")
  let age := now - time
  if age > 300000 then
    throw (.onchain s!"augurTime: Quote is {age} ms old (limit 300000 ms)")
  if age < -120000 then
    throw (.onchain s!"augurTime: Quote is {-age} ms in the future (limit 120000 ms)")
  let token ← selectedRate answer request
  let some value := rateDecimal token | throw invalidRate
  let rate ← roundedMsat value
  return ⟨⟨rate⟩, token, request.blocks, request.confidence, stamp, chain⟩

def responseStatus (status : UInt32) : Except Error Unit :=
  match status with
  | 200 => .ok ()
  | 400 => .error (.onchain "augurHttp: HTTP 400 (target out of range)")
  | 429 => .error (.onchain "augurHttp: HTTP 429 (too many requests, try again later)")
  | 503 => .error (.onchain "augurHttp: HTTP 503 (server not ready or busy)")
  | _ => .error (.onchain s!"augurHttp: Unexpected HTTP {status}")

def fetch (request : Request) (expected : String) (timeouts : TimeoutConfig) : IO (Except Error Quote) := do
  let base ← match baseUrl request.base with
    | .ok base => pure base
    | .error error => return .error error
  let response ← HttpRust.requestWithStatus {
    url := base ++ "/fees/target/" ++ toString request.blocks
    maxResponseBytes := maxAnswerBytes.toUSize
    connectTimeoutMs := timeouts.connect 5000
    totalTimeoutMs := timeouts.total 30000 }
  let now ← Timestamp.now
  return do
    let response ← response.mapError (fun e => .onchain s!"augurTransport: {repr e}")
    responseStatus response.status
    if let some e := response.bodyError then throw (.onchain s!"augurTransport: {repr e}")
    let answer ← parseAnswer response.body
    accept answer request now.toMillisecondsSinceUnixEpoch.val expected

end Cyberkrill.Augur
