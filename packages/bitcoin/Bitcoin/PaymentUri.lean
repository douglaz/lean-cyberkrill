/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Address
import Bitcoin.AmountText
import Bitcoin.Hex

namespace Bitcoin.PaymentUri

structure Parameter where
  key : String
  value : Option String
  deriving DecidableEq

structure Destination where
  text : String
  address : Address.Value
  deriving DecidableEq

inductive Instruction where
  | segwit (key : String) (destination : Destination)
  | lightning (invoice : String)
  | lno (offer : String)
  | opaque (key value : String)
  deriving DecidableEq

structure Callback where
  value : String
  required : Bool
  forbiddenScheme : Bool
  deriving DecidableEq

structure Payment where
  address : Option Destination := none
  amountSats : Option Nat := none
  label : Option String := none
  message : Option String := none
  callback : Option Callback := none
  instructions : List Instruction := []
  unknown : List Parameter := []
  deriving DecidableEq

private def hexDigit (c : UInt8) : Option Nat :=
  let n := c.toNat
  if 48 ≤ n ∧ n ≤ 57 then some (n - 48)
  else if 65 ≤ n ∧ n ≤ 70 then some (n - 55)
  else if 97 ≤ n ∧ n ≤ 102 then some (n - 87)
  else none

private def percentBytes : List UInt8 → ByteArray → Option ByteArray
  | [], acc => some acc
  | 37 :: a :: b :: tail, acc => do
    let hi ← hexDigit a
    let lo ← hexDigit b
    percentBytes tail (acc.push (UInt8.ofNat (16 * hi + lo)))
  | 37 :: _, _ => none
  | c :: tail, acc => percentBytes tail (acc.push c)

/-- A query component is decoded once. A literal plus is an RFC 3986 sub-delimiter. -/
def percentDecode (s : String) : Option String :=
  (percentBytes s.toUTF8.data.toList ByteArray.empty).bind String.fromUTF8?

private def queryChar (c : Char) : Bool :=
  c.isAlpha || c.isDigit || "-._~!$'()*+,;:@/?%".toList.contains c

/-- Quote bytes outside printable ASCII so decoded keys cannot control a terminal, and print
at most 64 characters of a key. -/
private def displayKey (key : String) : String :=
  let start := (key.take 64).toString
  (if start.toList.all (fun c => 33 ≤ c.toNat && c.toNat ≤ 126) then start
    else "0x" ++ Hex.encode start.toUTF8) ++ if start == key then "" else "..."

private def parameter (raw : List Char) : Except String Parameter := do
  let (name, tail) := raw.span (· != '=')
  if name.isEmpty || !name.all queryChar then throw "invalid query key"
  let some key := percentDecode (String.ofList name) | throw "invalid percent encoding in query key"
  let key := key.toLower
  let value ← match tail with
    | [] => pure none
    | _ :: chars => do
      -- The BIP's callback-prefix example ends in an unescaped '='.
      let allowed := if key == "pop" || key == "req-pop" then
          chars.all queryChar || (chars.getLast? == some '=' && chars.dropLast.all queryChar)
        else chars.all queryChar
      if !allowed then throw s!"invalid query value for {displayKey key}"
      let some value := percentDecode (String.ofList chars) | throw s!"invalid percent encoding for {displayKey key}"
      pure (some value)
  pure ⟨key, value⟩

/-- The longest link that is read, in bytes. Twice the longest offer the `lightning` package reads
fits, and a link with millions of keys, which would take gigabytes of memory to print, does not. -/
def maxLinkBytes : Nat := 2 ^ 18

/-- Parse the URI envelope and percent-decode query keys before classifying them. -/
def parseUri (text : String) : Except String (String × List Parameter) := do
  if text.utf8ByteSize > maxLinkBytes then throw "payment link is too long"
  if (text.take 8).toString.toLower != "bitcoin:" then throw "expected bitcoin: URI"
  let (body, query) := ((text.drop 8).toString.toList).span (· != '?')
  let params ← match query with
    | [] => pure []
    | _ :: chars =>
      -- The grammar permits an omitted parameter, including an empty query.
      (chars.splitOn '&').filter (! ·.isEmpty) |>.mapM parameter
  pure (String.ofList body, params)

def unknownRequired (p : Parameter) : Bool :=
  p.key.startsWith "req-" && p.key != "req-pop"

def maxSats : Nat := 2100000000000000

private def parseAmountAtMost (limit scale : Nat) (text : String) : Option Nat := do
  let amount ← Amount.parseDecimal text
  let sats ← amount.exactUnits scale
  if sats ≤ limit then some sats else none

def parseAmount (text : String) : Option Nat := parseAmountAtMost maxSats 8 text

/-- No address is longer: bech32 stops at 90 characters, and Base58Check of 21 bytes at 35.
Checking first keeps a long value away from the quadratic Base58 conversion. -/
private def maxAddressChars : Nat := 90

/-- An amount needs at most 17 significant characters. The rest is room for zeros, and the limit
keeps a long value away from quadratic decimal arithmetic. -/
private def maxAmountChars : Nat := 1000

private def address (key text : String) : Except String Destination := do
  if text.length > maxAddressChars then throw s!"invalid address for {key}"
  let value ← (Address.decodeAny text).mapError fun _ => s!"invalid address for {key}"
  pure ⟨text, value⟩

private def segwit (key text : String) (net : Address.Network) : Except String Instruction := do
  if text.length > maxAddressChars then throw s!"invalid segwit address for {key}"
  match Address.decode net text with
  | .ok (value@(.witness ..)) => pure (.segwit key ⟨text, value⟩)
  | _ => throw s!"invalid segwit address for {key}"

private def setOnce {α : Type} (p : Parameter) (previous : Option α)
    (parse : String → Option α) : Except String (Option α) := do
  if previous.isSome then throw s!"repeated {p.key}"
  let some value := p.value | throw s!"missing value for {p.key}"
  let some parsed := parse value | throw s!"invalid {p.key}"
  pure (some parsed)

/-- The schemes BIP 321 names, and others that a web browser opens itself. The BIP forbids every such
scheme, and no list of them is complete. -/
private def browserSchemes : List String :=
  ["http", "https", "file", "javascript", "mailto", "data", "blob", "filesystem", "about", "view-source", "ftp"]

/-- A browser drops spaces and control characters before a URL's scheme, and tabs and line breaks
inside it, so none of them may hide a forbidden scheme here. -/
private def callback (required : Bool) (text : String) : Callback :=
  let visible := text.toList.filter fun c => 32 < c.toNat
  let scheme := String.ofList (visible.takeWhile (· != ':'))
  let forbidden := visible.contains ':' &&
    browserSchemes.contains scheme.toLower
  ⟨text, required, forbidden⟩

private def addInstruction (payment : Payment) (p : Parameter)
    (parse : String → Except String Instruction) : Except String Payment := do
  let some value := p.value | throw s!"missing value for {p.key}"
  if value.isEmpty then throw s!"empty payment instruction for {p.key}"
  let instruction ← parse value
  return { payment with instructions := instruction :: payment.instructions }

private def readParam (payment : Payment) (p : Parameter) : Except String Payment := do
  match p.key with
  | "amount" => return { payment with amountSats := ← setOnce p payment.amountSats fun text =>
      if text.length ≤ maxAmountChars then parseAmount text else none }
  | "label" => return { payment with label := ← setOnce p payment.label some }
  | "message" => return { payment with message := ← setOnce p payment.message some }
  | "pop" | "req-pop" =>
    return { payment with callback := ← setOnce p payment.callback (some ∘ callback (p.key == "req-pop")) }
  | "lightning" => addInstruction payment p (pure ∘ .lightning)
  | "lno" => addInstruction payment p (pure ∘ .lno)
  | "sp" | "pay" => addInstruction payment p (pure ∘ .opaque p.key)
  | "bc" => addInstruction payment p (fun value => segwit p.key value .mainnet)
  | "tb" => addInstruction payment p (fun value => segwit p.key value .testnet)
  | "bcrt" => addInstruction payment p (fun value => segwit p.key value .regtest)
  | _ => return { payment with unknown := p :: payment.unknown }

/-- BIP 321 syntax and on-chain destinations. Lightning and private payment values stay opaque. -/
def decode (text : String) : Except String Payment := do
  let (body, params) ← parseUri text
  if let some p := params.find? unknownRequired then throw s!"unknown required key {displayKey p.key}"
  let destination ← if body.isEmpty then pure none else some <$> address "URI body" body
  let payment ← params.foldlM readParam { address := destination }
  if destination.isNone && payment.instructions.isEmpty then throw "no payment instruction"
  return { payment with instructions := payment.instructions.reverse, unknown := payment.unknown.reverse }

private theorem parseAmountAtMost_iff (limit scale : Nat) (text : String) (sats : Nat) :
    parseAmountAtMost limit scale text = some sats ↔
      sats ≤ limit ∧ ∃ d, Amount.parseDecimal text = some d ∧
        sats * 10^d.exponent = d.mantissa * 10^scale := by
  cases hd : Amount.parseDecimal text with
  | none =>
    simp only [parseAmountAtMost, bind, Option.bind, hd, reduceCtorEq, false_and, exists_false,
      and_false]
  | some d =>
    simp only [Option.some.injEq, exists_eq_left']
    rw [← d.exactUnits_iff scale sats]
    cases hs : d.exactUnits scale with
    | none =>
      simp only [parseAmountAtMost, bind, Option.bind, hd, hs, reduceCtorEq, and_false]
    | some value =>
      by_cases bound : value ≤ limit
      · simp only [parseAmountAtMost, bind, Option.bind, hd, hs, ite_eq_left bound, Option.some.injEq]
        exact ⟨fun eq => ⟨eq ▸ bound, eq⟩, And.right⟩
      · simp only [parseAmountAtMost, bind, Option.bind, hd, hs, ite_eq_right bound, reduceCtorEq,
          Option.some.injEq, false_iff]
        rintro ⟨hsats, rfl⟩
        exact bound hsats

/-- Acceptance fixes one exact satoshi value and enforces the supply bound. -/
theorem parseAmount_iff (text : String) (sats : Nat) :
    parseAmount text = some sats ↔
      sats ≤ maxSats ∧ ∃ d, Amount.parseDecimal text = some d ∧
        sats * 10^d.exponent = d.mantissa * 10^8 :=
  parseAmountAtMost_iff maxSats 8 text sats

/-- Unknown required query keys refuse the URI even when an alternative destination exists. -/
theorem decode_noUnknownRequired (text : String) (payment : Payment)
    (h : decode text = .ok payment) :
    ∃ body params, parseUri text = .ok (body, params) ∧
      ∀ p ∈ params, p.key.startsWith "req-" = true → p.key = "req-pop" := by
  cases hp : parseUri text with
  | error e => simp [decode, hp, bind, Except.bind] at h
  | ok parts =>
    obtain ⟨body, params⟩ := parts
    refine ⟨body, params, rfl, ?_⟩
    cases hf : params.find? unknownRequired with
    | some p => simp [decode, hp, hf, bind, Except.bind] at h
    | none =>
      intro p mem required
      have no := List.find?_eq_none.mp hf p mem
      simpa [unknownRequired, required] using no

end Bitcoin.PaymentUri
