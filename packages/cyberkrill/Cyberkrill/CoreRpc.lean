/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Amount
import Cyberkrill.Descriptor
import HttpRust
import Cyberkrill.JsonText
import Cyberkrill.JsonBounds
import Cyberkrill.RpcFlags
import Cyberkrill.TimeoutFlags

namespace Cyberkrill.CoreRpc
open Lean Bitcoin JsonText

/-- Failure data deliberately excludes request/response bodies, credentials and IO exceptions.
The one exception is the code and message of Core's own `error` object, which say why Core
refused the request. -/
inductive Error where
  | transport
  | timeout
  /-- The reply is larger than this many bytes. -/
  | tooLarge (limit : Nat)
  | http (status : UInt32)
  | rpc (code : Option Int) (message : Option String)
  | malformed
  | missingResult
  | invalidResult
  | invalidAmount
  /-- No user and password could be read from this file, and nothing is asked of Core. -/
  | cookie (path : String)
  /-- A descriptor refused here, with nothing asked of Core. -/
  | descriptor (reason : Descriptor.Error)
  deriving BEq, Repr

/-- Where a scan of Core's message stands: in text, after an escape character, inside a control
sequence (CSI: `ESC [` or `0x9B`), inside an operating-system command (OSC: `ESC ]` or `0x9D`,
ended by BEL, `0x9C`, or `ESC \`), or inside a DCS/SOS/PM/APC control string (`ESC P`/`X`/`^`/`_`
or `0x90`/`0x98`/`0x9E`/`0x9F`, ended by `0x9C` or `ESC \`). -/
inductive Scan where
  | text | escape | escInter | csi | osc | oscEsc | str | strEsc

/-- A character a terminal acts on instead of showing: C0 and C1 controls, DEL, the Unicode line
and paragraph separators, and the bidirectional marks, embeddings, overrides and isolates. -/
def controlChar (c : Char) : Bool :=
  let n := c.toNat
  n < 0x20 || (0x7F ≤ n && n ≤ 0x9F) || n == 0x061C || n == 0x200E || n == 0x200F ||
    (0x2028 ≤ n && n ≤ 0x202E) || (0x2066 ≤ n && n ≤ 0x2069)

/-- One character of the scan, with the kept characters in reverse: CSI, OSC, DCS, SOS, PM, APC,
and two-byte escape sequences are dropped whole and every other control character becomes a space. -/
def scanStep : Scan × List Char → Char → Scan × List Char
  | (.text, kept), c =>
    let n := c.toNat
    if n == 0x1B then (.escape, kept)
    else if n == 0x9B then (.csi, kept)
    else if n == 0x9D then (.osc, kept)
    else if n == 0x90 || n == 0x98 || n == 0x9E || n == 0x9F then (.str, kept)
    else (.text, (if controlChar c then ' ' else c) :: kept)
  | (.escape, kept), c =>
    if c == '[' then (.csi, kept)
    else if c == ']' then (.osc, kept)
    else if c == 'P' || c == 'X' || c == '^' || c == '_' then (.str, kept)
    -- Intermediate bytes, as in `ESC ( B` or `ESC ( P`, precede one final byte.
    else if 0x20 ≤ c.toNat && c.toNat ≤ 0x2F then (.escInter, kept)
    else (.text, kept)
  | (.escInter, kept), c =>
    if 0x20 ≤ c.toNat && c.toNat ≤ 0x2F then (.escInter, kept)
    else (.text, kept)
  | (.csi, kept), c => if 0x40 ≤ c.toNat && c.toNat ≤ 0x7E then (.text, kept) else (.csi, kept)
  | (.osc, kept), c =>
    if c.toNat == 0x07 || c.toNat == 0x9C then (.text, kept)
    else if c.toNat == 0x1B then (.oscEsc, kept)
    else (.osc, kept)
  | (.oscEsc, kept), c =>
    if c == '\\' || c.toNat == 0x07 || c.toNat == 0x9C then (.text, kept)
    else if c.toNat == 0x1B then (.oscEsc, kept)
    else (.osc, kept)
  | (.str, kept), c =>
    if c.toNat == 0x9C then (.text, kept)
    else if c.toNat == 0x1B then (.strEsc, kept)
    else (.str, kept)
  | (.strEsc, kept), c =>
    if c == '\\' || c.toNat == 0x9C then (.text, kept)
    else if c.toNat == 0x1B then (.strEsc, kept)
    else (.str, kept)

/-- The most characters of Core's message an error shows. -/
def messageLimit : Nat := 200

/-- Core's message on one line a terminal shows as written: escape sequences removed, other
control characters and runs of spaces turned into one space, and cut at `messageLimit`
characters, with `...` marking the cut. -/
def sanitizeMessage (message : String) : String :=
  let kept := String.ofList (message.toList.foldl scanStep (.text, [])).2.reverse
  let text := " ".intercalate ((kept.splitOn " ").filter (!·.isEmpty))
  if text.length ≤ messageLimit then text else (text.take messageLimit).toString ++ "..."

def Error.message : Error → String
  | .transport => "rpcTransport: HTTP transport failed"
  | .timeout => "rpcTimeout: Core did not answer within the time limit"
  | .tooLarge limit => s!"rpcTooLarge: Core's reply is larger than the limit of {limit} bytes"
  | .http status => s!"rpcHttp: HTTP {status}"
  | .rpc code message =>
    let detail := (message.map sanitizeMessage).filter (!·.isEmpty)
    "rpcError: Core rejected the request" ++ (code.map (s!" (code {·})")).getD "" ++
      (detail.map (": " ++ ·)).getD ""
  | .malformed => "rpcMalformed: invalid JSON response"
  | .missingResult => "rpcMissingResult: response has no result"
  | .invalidResult => "rpcInvalidResult: unexpected result shape"
  | .invalidAmount => "rpcInvalidAmount: expected nonnegative exact millisatoshis"
  | .cookie path => s!"rpcCookie: Cannot read a user and a password from {sanitizeMessage path}"
  | .descriptor reason => reason.message

/-- Core's own `error` object, from a reply or from one entry of a list. -/
def coreError (error : Json) : Error :=
  .rpc (error.getObjValAs? Int "code").toOption (error.getObjValAs? String "message").toOption

/-- Whether Core itself refused the call. Before version 28 it answers a refusal with HTTP 500,
or 404 for a method it does not have. -/
def Error.refusedByCore : Error → Bool
  | .rpc .. => true
  | .http status => status == 500 || status == 404
  | _ => false

/-- Whether Core refused the call, also by HTTP 403 from its list of allowed calls. -/
def Error.refused (e : Error) : Bool := e.refusedByCore || e == .http 403

def pairAuth (user password : Option String) : Option (String × String) := do
  return (← user, ← password)

-- Match the Unicode whitespace accepted around the reference cookie.
def cookieSpace (c : Char) : Bool :=
  let n := c.toNat
  (9 ≤ n && n ≤ 13) || n == 32 || n == 0x85 || n == 0xA0 || n == 0x1680 ||
    (0x2000 ≤ n && n ≤ 0x200A) || [0x2028, 0x2029, 0x202F, 0x205F, 0x3000].contains n

def cookieTrim (cookie : String) : List Char :=
  cookie.toList.dropWhile cookieSpace |>.reverse.dropWhile cookieSpace |>.reverse

/-- Trim the cookie, then split at the first colon; empty components remain present. -/
def parseCookie (cookie : String) : Option (String × String) :=
  let text := cookieTrim cookie
  match text.dropWhile (· != ':') with
  | _ :: password => some (String.ofList (text.takeWhile (· != ':')), String.ofList password)
  | [] => none

/-- An explicitly empty directory denotes the working directory, as in the reference. -/
def cookiePath (directory : String) : System.FilePath :=
  if directory.isEmpty then System.FilePath.mk ".cookie"
  else System.FilePath.mk directory / ".cookie"

def resolveAuth (flags : RpcFlags) : IO (Except Error (Option (String × String))) := do
  let some directory := flags.bitcoinDir | return .ok (pairAuth flags.user flags.password)
  let cookie ← try pure (parseCookie (← IO.FS.readFile (cookiePath directory))) catch _ => pure none
  return if cookie.isSome then .ok cookie else .error (.cookie (cookiePath directory).toString)

/-- The URL is caller supplied; HttpRust owns URL validation, limits and deadlines. -/
structure Client where
  url : String
  auth : Option (String × String) := none
  /-- Why there are no credentials although some were named. Every call fails with it, before a request. -/
  refusal : Option Error := none
  /-- Inclusive response-body byte limit, for the calls that `growing` does not name. -/
  maxResponseBytes : USize := 1048576
  /-- Deadline for connecting, in milliseconds: the HTTP client's own default. -/
  connectTimeoutMs : UInt32 := 5000
  /-- Whole-transfer deadline in milliseconds; zero follows HttpRust's unlimited setting. -/
  totalTimeoutMs : UInt32 := 30000
  /-- Told, in one line, of what is left out although the command goes on. -/
  warn : String → IO Unit := fun _ => pure ()

/-- The client with the limits chosen on the command line; one left out keeps its default. -/
def Client.withTimeouts (client : Client) (timeouts : TimeoutConfig) : Client :=
  { client with
    connectTimeoutMs := timeouts.connect client.connectTimeoutMs
    totalTimeoutMs := timeouts.total client.totalTimeoutMs }

def Client.ofFlags (flags : RpcFlags) : IO Client := do
  return match ← resolveAuth flags with
    | .ok auth => { url := flags.url, auth }
    | .error e => { url := flags.url, refusal := some e }

/-- The result in a parsed response: an object with no `error` other than null. -/
def decodeValue (value : Json) : Except Error Json := do
  let _ ← value.getObj?.mapError (fun _ => Error.malformed)
  if let .ok error := value.getObjVal? "error" then
    unless error.isNull do throw (coreError error)
  value.getObjVal? "result" |>.mapError (fun _ => Error.missingResult)

def decodeResponse (response : HttpRust.Response) : Except Error Json := do
  unless response.status >= 200 && response.status < 300 do throw (.http response.status)
  let some body := String.fromUTF8? response.body | throw .malformed
  decodeValue (← (JsonBounds.parseText body).mapError (fun _ => Error.malformed))

-- JsonNumber's printer can emit an empty fractional part for zero with a large
-- exponent. Canonicalize zero recursively, leaving every exact value unchanged.
mutual
def wireJson : Json → Json
  | .num n => if n.mantissa == 0 then .num 0 else .num n
  | .arr ⟨values⟩ => .arr ⟨wireValues [] values⟩
  | .obj ⟨⟨fields⟩⟩ => .obj ⟨⟨wireFields fields⟩⟩
  | value => value

/-- The values rewritten in order after `acc` reversed, in constant stack in array length at a
fixed nesting depth. -/
def wireValues (acc : List Json) : List Json → List Json
  | [] => acc.reverse
  | value :: values => wireValues (wireJson value :: acc) values

/-- Every key stays where it is; only the values change. -/
def wireFields : Std.DTreeMap.Internal.Impl String (fun _ => Json) →
    Std.DTreeMap.Internal.Impl String (fun _ => Json)
  | .leaf => .leaf
  | .inner size key value left right =>
    .inner size key (wireJson value) (wireFields left) (wireFields right)
end

/-- The calls whose answer grows with the coins of the wallet or with a transaction someone else made,
up to a thousand bytes for each coin. -/
def growing : List String := ["listunspent", "getrawtransaction", "scantxoutset"]

/-- What a call that got no whole reply reports. -/
def callError : HttpRust.Error → Error
  | .timeout .. => .timeout
  | .tooLarge limit => .tooLarge limit.toNat
  | _ => .transport

def Client.call (client : Client) (method : String) (params : Array Json)
    (mapResult : String → Json → Json := fun _ value => value) : IO (Except Error Json) := do
  if let some e := client.refusal then return .error e
  let body := Json.mkObj [("jsonrpc", .str "2.0"), ("id", .str "cyberkrill"),
    ("method", .str method), ("params", .arr params)]
  match ← HttpRust.request {
      method := .post, url := client.url, basicAuth := client.auth,
      maxResponseBytes := if growing.contains method then 16777216 else client.maxResponseBytes,
      connectTimeoutMs := client.connectTimeoutMs,
      totalTimeoutMs := client.totalTimeoutMs,
      headers := #[("Content-Type", "application/json")], body := some (wireJson body).compress.toUTF8 } with
  | .error e => return .error (callError e)
  | .ok response =>
    return (decodeResponse response).map (fun value =>
      mapResult ((String.fromUTF8? response.body).getD "") value)

private def shape {α : Type} (value : Except String α) : Except Error α := value.mapError (fun _ => .invalidResult)
def amount (value : Json) : Except Error Amount := do
  let .num n := value | throw .invalidAmount
  let some a := Amount.ofJsonNumber n | throw .invalidAmount
  return a

/-- Exact BTC JSON number, including values above binary64 or u64 precision. -/
def amountJson (value : Amount) : Json :=
  .num ⟨Int.ofNat value.msat, if value.msat == 0 then 0 else 11⟩

private def field (value : Json) (name : String) : Except Error Json := shape (value.getObjVal? name)
private def string (value : Json) (name : String) : Except Error String := shape (value.getObjValAs? String name)
private def nat (value : Json) (name : String) : Except Error Nat := shape (value.getObjValAs? Nat name)

/-- The original object retains additional Core fields for later command consumers. -/
structure Utxo where
  txid : String
  vout : Nat
  amount : Amount
  raw : Json

def utxo (raw : Json) : Except Error Utxo := do
  return {
    txid := ← string raw "txid", vout := ← nat raw "vout",
    amount := ← amount (← field raw "amount"), raw }

def Client.listUnspent (client : Client) (minConf : Nat := 0) (maxConf : Nat := 9999999)
    (addresses : Option (Array String) := none) : IO (Except Error (Array Utxo)) := do
  let params := #[toJson minConf, toJson maxConf] ++
    (addresses.map (fun a => #[toJson a])).getD #[]
  return (← client.call "listunspent" params).bind fun raw => do
    (← shape raw.getArr?).mapM utxo

structure ScanObject where
  descriptor : String
  range : Option (Nat × Nat) := none

def ScanObject.json (object : ScanObject) : Json := Json.mkObj <|
  [("desc", .str object.descriptor)] ++
    (object.range.map (fun (lo, hi) => [("range", toJson #[lo, hi])])).getD []

structure ScanResult where
  success : Bool
  height : Nat
  unspents : Array Utxo
  total : Amount
  raw : Json

def Client.scanTxOutSet (client : Client) (objects : Array ScanObject) : IO (Except Error ScanResult) := do
  return (← client.call "scantxoutset" #[.str "start", .arr (objects.map (·.json))]).bind fun raw => do
    return {
      success := ← shape (raw.getObjValAs? Bool "success"), height := ← nat raw "height",
      unspents := ← (← shape (← field raw "unspents").getArr?).mapM utxo,
      total := ← amount (← field raw "total_amount"), raw }

structure DescriptorInfo where
  descriptor : String
  checksum : String
  isRange : Bool
  raw : Json

def Client.getDescriptorInfo (client : Client) (descriptor : String) : IO (Except Error DescriptorInfo) := do
  return (← client.call "getdescriptorinfo" #[.str descriptor]).bind fun raw => do
    return {
      descriptor := ← string raw "descriptor", checksum := ← string raw "checksum",
      isRange := ← shape (raw.getObjValAs? Bool "isrange"), raw }

def Client.deriveAddresses (client : Client) (descriptor : String)
    (range : Option (Nat × Nat) := none) : IO (Except Error (Array String)) := do
  let params := #[.str descriptor] ++ (range.map (fun (lo, hi) => #[toJson #[lo, hi]])).getD #[]
  return (← client.call "deriveaddresses" params).bind fun raw => shape (fromJson? raw)

structure Input where
  txid : String
  vout : Nat
  sequence : Option UInt32 := none

def Input.json (input : Input) : Json := Json.mkObj <|
  [("txid", .str input.txid), ("vout", toJson input.vout)] ++
    (input.sequence.map (fun n => [("sequence", toJson n.toNat)])).getD []

private def outputsJson (outputs : Array (String × Amount)) : Json :=
  Json.mkObj (outputs.toList.map fun (address, value) => (address, amountJson value))

def Client.createPsbt (client : Client) (inputs : Array Input) (outputs : Array (String × Amount))
    (locktime : UInt32 := 0) (replaceable : Bool := false) : IO (Except Error String) := do
  return (← client.call "createpsbt" #[.arr (inputs.map (·.json)), outputsJson outputs,
    toJson locktime.toNat, toJson replaceable]).bind fun raw => shape raw.getStr?

structure FundedPsbt where
  psbt : String
  fee : Amount
  changePosition : Int

/-- Options are Core's JSON object; fee_rate remains an exact numeric JsonNumber. -/
def Client.walletCreateFundedPsbt (client : Client) (inputs : Array Input)
    (outputs : Array (String × Amount)) (options : Json) (locktime : UInt32 := 0)
    (bip32Derivs : Option Bool := none) : IO (Except Error FundedPsbt) := do
  let params := #[.arr (inputs.map (·.json)), outputsJson outputs, toJson locktime.toNat, options] ++
    (bip32Derivs.map (fun b => #[toJson b])).getD #[]
  return (← client.call "walletcreatefundedpsbt" params).bind fun raw => do
    return {
      psbt := ← string raw "psbt", fee := ← amount (← field raw "fee"),
      changePosition := ← shape (raw.getObjValAs? Int "changepos") }

/-- A run of digits that is not negative zero and is followed by a delimiter: what follows it
and the whitespace after it. -/
def positionDigits (negative : Bool) (cs : List Char) : Option (List Char) :=
  let digits := cs.takeWhile isDigit
  if digits.isEmpty || (negative && digits == ['0']) then none else
    match cs.dropWhile isDigit with
    | next :: rest =>
      if [' ', '\t', '\r', '\n', ',', '}'].contains next then some (skip (next :: rest)) else none
    | [] => none

-- JsonNumber retains exact values but erases exponent spelling and negative
-- zero. The command needs the original token classification.
def positionNumber : List Char → Option (List Char)
  | '-' :: rest => positionDigits true rest
  | cs => positionDigits false cs

theorem positionDigits_length {cs rest : List Char} {negative : Bool}
    (h : positionDigits negative cs = some rest) : rest.length < cs.length := by
  unfold positionDigits at h
  dsimp only at h
  split at h
  · simp at h
  · rename_i nonempty
    split at h
    · rename_i next tail dropped
      split at h
      · simp only [Option.some.injEq] at h
        subst h
        have taken : 0 < (cs.takeWhile isDigit).length := by
          apply List.length_pos_iff.mpr
          intro empty
          simp [empty] at nonempty
        have total := congrArg List.length (List.takeWhile_append_dropWhile (p := isDigit) (l := cs))
        rw [List.length_append, dropped] at total
        have := skip_length_le (next :: tail)
        omega
      · simp at h
    · simp at h

theorem positionNumber_length {cs rest : List Char} (h : positionNumber cs = some rest) :
    rest.length < cs.length := by
  unfold positionNumber at h
  split at h
  · have := positionDigits_length h
    simp only [List.length_cons]
    omega
  · exact positionDigits_length h

/-- An integer token gives `true`; any other value gives `false`. -/
def positionScalar (cs : List Char) : Option (Bool × Rest cs.length) :=
  match h : positionNumber cs with
  | some rest => some (true, ⟨rest, positionNumber_length h⟩)
  | none => (value cs).map (false, ·)

/-- The members of an object after its brace: the flag `special` gives for the last member
named `key`, or `found` when there is none. Every other value only has to be JSON. -/
def positionMembers (key : String) (special : (cs : List Char) → Option (Bool × Rest cs.length))
    (found : Bool) (cs : List Char) : Option (Bool × Rest cs.length) :=
  match cs with
  | '"' :: rest =>
    match h : stringBody rest with
    | some (name, afterKey) =>
      have := stringBody_length h
      match h' : skip afterKey with
      | ':' :: afterColon =>
        have := length_lt_of_skip h'
        have := skip_length_le afterColon
        match (if name == key then special (skip afterColon)
            else (value (skip afterColon)).map (false, ·)) with
        | some (flag, ⟨'}' :: after, _⟩) =>
          have := skip_length_le after
          some (if name == key then flag else found,
            ⟨skip after, by simp only [List.length_cons] at *; omega⟩)
        | some (flag, ⟨',' :: after, _⟩) =>
          have := skip_length_le after
          match positionMembers key special (if name == key then flag else found) (skip after) with
          | some (flag, ⟨after', _⟩) =>
            some (flag, ⟨after', by simp only [List.length_cons] at *; omega⟩)
          | none => none
        | _ => none
      | _ => none
    | none => none
  | _ => none
termination_by cs.length
decreasing_by simp only [List.length_cons] at *; omega

def positionObject (key : String) (special : (cs : List Char) → Option (Bool × Rest cs.length))
    (cs : List Char) : Option (Bool × Rest cs.length) :=
  match cs with
  | '{' :: rest =>
    match h : skip rest with
    | '}' :: after =>
      have := length_lt_of_skip h
      have := skip_length_le after
      some (false, ⟨skip after, by simp only [List.length_cons]; omega⟩)
    | members =>
      have : members.length ≤ rest.length := h ▸ skip_length_le rest
      match positionMembers key special false members with
      | some (flag, ⟨after, _⟩) => some (flag, ⟨after, by simp only [List.length_cons]; omega⟩)
      | none => none
  | _ => none

/-- The value of `"result"`: an object whose last `"changepos"` is an integer token gives
`true`; any other value gives `false`. -/
def positionResult (cs : List Char) : Option (Bool × Rest cs.length) :=
  match positionObject "changepos" positionScalar cs with
  | some found => some found
  | none => (value cs).map (false, ·)

/-- Whether `"changepos"` in the last `"result"` of the response is written as an integer:
digits with an optional sign, no fraction, no exponent and not negative zero. -/
def positionInteger (body : String) : Bool :=
  match positionObject "result" positionResult (skip body.toList) with
  | some (flag, ⟨[], _⟩) => flag
  | _ => false

/-- Unless Core wrote the change position as an integer, the command sees none. -/
def commandPosition (body : String) (value : Json) : Json :=
  if positionInteger body then value else
    match value with
    | .obj fields => .obj (fields.map fun name value => if name == "changepos" then .null else value)
    | _ => value

/-- Omit empty command options, retaining the supplied client's limits/auth.
The raw result allows the handler to validate the PSBT before fee conversion. -/
def Client.walletCreateFundedPsbtCommand (client : Client) (inputs : Array Input)
    (outputs : Array (String × Amount)) (options : List (String × Json)) : IO (Except Error Json) := do
  let params := #[.arr (inputs.map (·.json)), outputsJson outputs, toJson (0 : Nat)] ++
    (if options.isEmpty then #[] else #[Json.mkObj options])
  client.call "walletcreatefundedpsbt" params commandPosition

/-- One `importdescriptors` entry. Core refuses a range on a descriptor that has none and a
label on a descriptor that has a range, so each kind is sent only what Core takes: the addresses
of `Descriptor.window` of a ranged descriptor, or the label of a single one. -/
def importRequest (descriptor : String) (ranged : Bool) : Json := Json.mkObj <|
  [("desc", .str descriptor), ("timestamp", .str "now"), ("watchonly", .bool true)] ++
    (if ranged then [("range", toJson #[Descriptor.window.1, Descriptor.window.2])] else [("label", .str "cyberkrill_import")])

/-- Each descriptor comes with whether it is ranged. Item-level import failures are returned
intact, just as Core reports them. -/
def Client.importDescriptors (client : Client) (descriptors : Array (String × Bool)) :
    IO (Except Error (Array Json)) := do
  let imports := descriptors.map fun (descriptor, ranged) => importRequest descriptor ranged
  return (← client.call "importdescriptors" #[.arr imports]).bind fun raw => shape raw.getArr?

structure ChainInfo where
  chain : String
  blocks : Nat
  bestBlockHash : String

def Client.getBlockchainInfo (client : Client) : IO (Except Error ChainInfo) := do
  return (← client.call "getblockchaininfo" #[]).bind fun raw => do
    return {
      chain := ← string raw "chain", blocks := ← nat raw "blocks",
      bestBlockHash := ← string raw "bestblockhash" }

/-- A fee rate as Core writes it, in BTC for 1000 vbytes, as the exact amount for one vbyte:
1 BTC/kvB is 100,000 sat/vB. -/
def feeRate (value : Json) : Except Error Amount := do
  let .num ⟨mantissa, exponent⟩ := value | throw .invalidAmount
  if mantissa < 0 then throw .invalidAmount
  let some rate := Amount.ofDecimal ⟨mantissa.toNat, exponent⟩ 8 | throw .invalidAmount
  return rate

/-- What Core knows of the rate a target needs. -/
inductive FeeEstimate where
  /-- The rate for one vbyte and the target it is for, which can differ from the one asked for. -/
  | rate (perVbyte : Amount) (blocks : Nat)
  /-- Core has no estimate, and says why. -/
  | none (reason : String)
  deriving DecidableEq, Repr

def feeEstimate (raw : Json) : Except Error FeeEstimate := do
  if let .ok value := raw.getObjVal? "feerate" then return .rate (← feeRate value) (← nat raw "blocks")
  let errors ← shape (raw.getObjValAs? (List String) "errors")
  if errors.isEmpty then throw .invalidResult
  return .none (sanitizeMessage ("; ".intercalate errors))

def Client.estimateSmartFee (client : Client) (target : Nat) : IO (Except Error FeeEstimate) := do
  return (← client.call "estimatesmartfee" #[toJson target, .str "conservative"]).bind feeEstimate

/-- The lowest rate for one vbyte that the node's mempool takes. -/
def mempoolMinimum (raw : Json) : Except Error Amount := do
  let mempool ← feeRate (← field raw "mempoolminfee")
  let relay ← feeRate (← field raw "minrelaytxfee")
  return ⟨max mempool.msat relay.msat⟩

def Client.mempoolMinimum (client : Client) : IO (Except Error Amount) := do
  return (← client.call "getmempoolinfo" #[]).bind CoreRpc.mempoolMinimum

def Client.getReceivedByAddress (client : Client) (address : String) (minConf : Nat := 0) : IO (Except Error Amount) := do
  return (← client.call "getreceivedbyaddress" #[.str address, toJson minConf]).bind amount

structure RawTransaction where
  txid : String
  outputs : Array Amount
  raw : Json

def Client.getRawTransaction (client : Client) (txid : String) : IO (Except Error RawTransaction) := do
  return (← client.call "getrawtransaction" #[.str txid, .bool true]).bind fun raw => do
    return {
      txid := ← string raw "txid", raw,
      outputs := ← (← shape (← field raw "vout").getArr?).mapM fun output => do amount (← field output "value") }

structure BlockInfo where
  hash : String
  height : Nat
  time : Nat
  transactions : Array String
  raw : Json

def Client.getBlock (client : Client) (hash : String) (verbosity : Option Nat := none) : IO (Except Error BlockInfo) := do
  let params := #[.str hash] ++ (verbosity.map (fun v => #[toJson v])).getD #[]
  return (← client.call "getblock" params).bind fun raw => do
    return {
      hash := ← string raw "hash", height := ← nat raw "height", time := ← nat raw "time",
      transactions := ← shape (raw.getObjValAs? (Array String) "tx"), raw }

/-- Why the answer to an import does not say that every descriptor was imported. -/
def importRefusal : Except Error (Array Json) → Option Error
  | .error e => some e
  | .ok entries =>
    let refused := entries.find? fun entry => (entry.getObjValAs? Bool "success").toOption != some true
    match refused with
    | some entry => some (((entry.getObjVal? "error").toOption.map coreError).getD .invalidResult)
    | none => if entries.isEmpty then some .invalidResult else none

/-- Whether Core's wallet watches an address, by its `getaddressinfo` answer. -/
def watched (info : Json) : Bool :=
  ["ismine", "iswatchonly"].any fun key => (info.getObjValAs? Bool key).toOption == some true

/-- Whether the wallet watches the first and the last of a branch's addresses. A wallet watches the
addresses of a descriptor without gaps, so it then watches those between them too. The last is the
thousandth, index 999: a new wallet of Core watches no more, and looks further as soon as one receives.
An error means that Core did not say. -/
def Client.watchesEnds (client : Client) (addresses : Array String) : IO (Except Error Bool) := do
  for address in addresses[0]?.toList ++ (addresses.take 1000).back?.toList do
    match ← client.call "getaddressinfo" #[.str address] with
    | .ok info => unless watched info do return .ok false
    | .error e => return .error e
  return .ok !addresses.isEmpty

/-- The coins of `known`, then those of `more` whose outpoint is not among them yet, in order. -/
def appendNew (known more : Array Utxo) : Array Utxo :=
  more.foldl (fun coins coin =>
    if coins.any (fun u => u.txid == coin.txid && u.vout == coin.vout) then coins else coins.push coin) known

/-- Import without historical rescan, so older coins are missing until the user runs one. A refused
import is one warning for the descriptor and the listing continues, but there is none when the wallet
watches the addresses already: once it has received there, it watches more of them than this asks for,
and Core refuses to narrow the range. Nor is there one when the listing fails, which has its own error.
Expansion and deduplication retain first-seen order. Each branch of a multipath descriptor is imported by
itself: for all of them together Core's `getdescriptorinfo` names only the first. -/
def Client.listUnspentForDescriptor (client : Client) (descriptor : String) : IO (Except Error (Array Utxo)) := do
  let descriptors ← match Descriptor.branches descriptor with
    | .error e => return .error (.descriptor e)
    | .ok descriptors => pure descriptors
  -- Core checks the text as given, with its checksum: a branch can be valid where the whole is not.
  if descriptors.size > 1 then
    if let .error e ← client.getDescriptorInfo descriptor then return .error e
  let mut result := #[]
  let mut warned := false
  for desc in descriptors do
    let info ← match ← client.getDescriptorInfo desc with
      | .error e => return .error e
      | .ok info => pure info
    let refusal := importRefusal (← client.importDescriptors #[(info.descriptor, info.isRange)])
    let addresses ← match ← client.deriveAddresses info.descriptor (if info.isRange then some Descriptor.window else none) with
      | .error e => return .error e
      | .ok addresses => pure addresses
    -- A hundred addresses at a time, because Core says over a thousand bytes about each multisig
    -- coin. No request goes out without an address: Core reads an empty list as the whole wallet.
    for start in [0:addresses.size:100] do
      match ← client.listUnspent 0 9999999 (some (addresses.extract start (start + 100))) with
      | .error e => return .error e
      | .ok values => result := appendNew result values
    if let some reason := refusal then
      unless warned do
        let problem := match ← client.watchesEnds addresses with
          | .ok true => none
          | .ok false => some "does not watch every address of a descriptor and did not import it"
          | .error _ => some "did not import a descriptor, and did not say whether it watches the addresses already"
        if let some problem := problem then
          client.warn <| s!"descriptorNotImported: The wallet loaded in Core {problem}, so coins of it can " ++
            s!"be missing. {reason.message}"
          warned := true
  return .ok result

end Cyberkrill.CoreRpc
