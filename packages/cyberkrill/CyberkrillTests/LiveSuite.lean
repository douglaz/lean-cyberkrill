/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Regtest

/-! The Live suite: End-to-end tests of the built `cyberkrill` binary against public services on
the internet. It checks sanity, not exact output, because prices move and services change. It
asks for one invoice and never pays it, sends no funds, joins no federation, and touches no
node, wallet or address of our own: the one node it asks is a regtest node it starts and removes
itself. No `lake test` and no `nix flake check` runs it. -/

namespace CyberkrillTests.LiveSuite
open Lean CyberkrillTests.Suite

/-- The Lightning address Alby documents for its own service. `CYBERKRILL_LIVE_LN_ADDRESS`
replaces it. -/
def defaultAddress : String := "hello@getalby.com"

/-- Two public federations whose guardians are named by `wss://` URLs, each with its invite:
Bitcoin Principles, whose invite the Reference's tests publish, and Fedi Testnet on signet, whose
invite fedimint-sdk documents (https://github.com/fedimint/fedimint-sdk,
`docs/react-native/join.md`). `CYBERKRILL_LIVE_FEDIMINT_INVITE` replaces both with one. -/
def defaultInvites : List (String × String) := [
  ("Bitcoin Principles",
    "fed11qgqzxgthwden5te0v9cxjtnzd96xxmmfdckhqunfde3kjurvv4ejucm0d5hsqqfqkggx3jz0tvfv5n7lj0e7gs7nh47z06ry95x4963wfh8xlka7a80su3952t"),
  ("Fedi Testnet",
    "fed11qgqrgvnhwden5te0v9k8q6rp9ekh2arfdeukuet595cr2ttpd3jhq6rzve6zuer9wchxvetyd938gcewvdhk6tcqqysptkuvknc7erjgf4em3zfh90kffqf9srujn6q53d6r056e4apze5cw27h75")]

/-- A BTC price in any of the currencies asked about lies between 100 and 10,000,000. The
range is wide so that a market move never fails the suite and a broken feed or median does. -/
def priceSane (sats fiat : Nat) : Bool :=
  fiat * 100000000 / 10000000 ≤ sats && sats ≤ fiat * 100000000 / 100

/-- `convert-amount` with a fiat amount: nine public price feeds and their median. -/
def priceFeeds (ctx : Context) : IO Unit := do
  let r ← ctx.cyberkrill #["convert-amount", "100USD"]
  ctx.expect "convert-amount 100USD: exit 0" (r.exitCode == 0) r.describe
  let value ← json "convert-amount 100USD" r.stdout
  let source ← field value "fiat_source"
  let (sats, msats) := (← nat value "sats", ← nat value "msats")
  ctx.expect "convert-amount 100USD: a sane price from at least three feeds"
    (priceSane sats 100 && msats / 1000 == sats && (← str source "currency") == "USD" &&
      (← items source "feeds").size ≥ 3 && (← str value "input") == "100USD") r.describe
  let r ← ctx.cyberkrill #["convert-amount", "50EUR", "--as", "sats"]
  let digits := r.stdout.trimAscii.toString
  ctx.expect "convert-amount 50EUR --as sats: a sane bare number"
    (r.exitCode == 0 && digits.toNat?.any (priceSane · 50) && r.stdout == digits ++ "\n") r.describe

/-- `ln-generate-invoice`: an LNURL-pay service issues an invoice for 1000 satoshis, which
`ln-decode-invoice` then reads. The invoice is never paid. -/
def lnurlPay (ctx : Context) (address : String) : IO Unit := do
  let r ← ctx.cyberkrill #["ln-generate-invoice", address, "1000sats",
    "--connect-timeout", "3s", "--timeout", "10s"]
  ctx.expect s!"ln-generate-invoice {address}: exit 0" (r.exitCode == 0 && r.stderr.isEmpty) r.describe
  let value ← json "ln-generate-invoice" r.stdout
  let invoice ← str value "invoice"
  let decoded ← ctx.succeeds "ln-decode-invoice of the issued invoice" #["ln-decode-invoice", invoice]
  let hash ← str decoded "payment_hash"
  ctx.expect "the invoice is for 1000 satoshis and carries a payment hash"
    ((← nat value "amount_msats") == 1000000 && (← str value "lightning_address") == address &&
      (← nat decoded "amount_msats") == 1000000 && hash.length == 64 &&
      (← field value "decoded_invoice") == decoded)
    s!"{clip r.stdout}\n{decoded.compress}"

/-- `fm-fetch-config`: a guardian named by a `wss://` URL in the invite answers over `https://`
with the federation's configuration. `-o` writes it to a file. fedimintd's `client_config` reply
states no federation ID, so the command accepts it, with nothing on stderr, only when the
SHA-256 of the encoded `api_endpoints` is the invite's federation ID. -/
def fedimintConfig (ctx : Context) (invite : String) : IO Unit := IO.FS.withTempDir fun dir => do
  let offline ← ctx.succeeds "fm-decode-invite of the invite" #["fm-decode-invite", invite]
  let mut urls := #[]
  for guardian in ← items offline "guardians" do
    urls := urls.push (← str guardian "url")
  ctx.expect "the invite names its guardians by wss:// URLs"
    (!urls.isEmpty && urls.all (·.startsWith "wss://")) offline.compress
  let path := dir / "config.json"
  let r ← ctx.cyberkrill #["fm-fetch-config", invite, "--timeout", "30s", "-o", path.toString]
  ctx.expect "fm-fetch-config: exit 0, nothing on stdout, and the federation ID checked"
    (r.exitCode == 0 && r.stdout.isEmpty && r.stderr.isEmpty) r.describe
  let config ← json "fm-fetch-config output file" (← IO.FS.readFile path)
  let guardians ← items config "guardians"
  let mut named := true
  for guardian in guardians do
    let _ ← nat guardian "peer_id"
    named := named && ((← str guardian "url").startsWith "wss://" || (← str guardian "url").startsWith "ws://")
  ctx.expect "the configuration is the invite's federation, with guardians and modules"
    ((← str config "federation_id") == (← str offline "federation_id") && !guardians.isEmpty && named &&
      (← field config "modules").getObj?.toOption.any (!·.isEmpty) &&
      (← field config "meta").getObj?.isOk)
    (clip config.compress)

/-- `onchain-dca-report`: the price history gives today's price for a coin mined today. The
coin is the subsidy of the one block of a throwaway regtest node, which is asked on loopback
and removed afterwards; only the price lookup reaches the internet. -/
def dcaReport (ctx : Context) : IO Unit :=
  CyberkrillTests.Regtest.withNode .cookie fun node => IO.FS.withTempDir fun cache => do
    let _ ← node.call none "createwallet" #["miner"]
    let address ← node.call (some "miner") "getnewaddress"
    let _ ← node.call none "generatetoaddress" #["1", address]
    node.indexed
    let r ← ctx.cyberkrill #["onchain-dca-report", "--descriptor", s!"addr({address})",
      "--rpc-url", s!"http://127.0.0.1:{node.port}", "--bitcoin-dir", node.cookieDir,
      "--cache-dir", cache.toString]
    ctx.expect "onchain-dca-report: exit 0" (r.exitCode == 0) r.describe
    let report ← json "onchain-dca-report" r.stdout
    let metrics ← field report "metrics"
    -- The price as a whole number of the currency, whatever its decimals.
    let price ← match ← field metrics "current_btc_price" with
      | .num ⟨mantissa, exponent⟩ => pure (mantissa / (10 ^ exponent : Nat))
      | other => fail "current_btc_price" other.compress
    let date ← str report "report_date"
    ctx.expect "onchain-dca-report: a sane price today for the one coin mined today"
      (100 ≤ price && price ≤ 10000000 && (← nat metrics "purchases_count") == 1 &&
        (← items report "utxos").size == 1 && (← str report "currency") == "usd" &&
        (← field metrics "total_btc") == toJson (50 : Nat))
      (clip r.stdout)
    let cached := cache / s!"btc_usd_{date}.json"
    ctx.expect "onchain-dca-report: today's price is kept in the cache directory"
      (← cached.pathExists) s!"{cached} is missing; {clip r.stdout}"
    let kept ← json "cached price" (← IO.FS.readFile cached)
    ctx.expect "onchain-dca-report: the cached price is the one reported"
      ((← field kept "price") == (← field metrics "current_btc_price") && (← str kept "date") == date)
      kept.compress

/-- Run one group of checks, again after a pause when it fails: a public service can drop a
request without anything being wrong here. `true` when an attempt passed. -/
def group (name : String) (checks : IO Unit) (pause : Nat) (attempts : Nat := 3) : IO Bool := do
  for attempt in [:attempts] do
    try
      checks
      IO.println s!"PASS {name}"
      return true
    catch e =>
      IO.eprintln s!"{name}, attempt {attempt + 1} of {attempts}:\n{e}"
      if attempt + 1 < attempts then IO.sleep pause.toUInt32
  IO.println s!"FAIL {name}"
  return false

end CyberkrillTests.LiveSuite

open CyberkrillTests.Suite CyberkrillTests.LiveSuite in
def main : IO UInt32 := do
  try
    let ctx ← Context.new
    let address := (← IO.getEnv "CYBERKRILL_LIVE_LN_ADDRESS").getD defaultAddress
    let invites := match ← IO.getEnv "CYBERKRILL_LIVE_FEDIMINT_INVITE" with
      | some invite => [("CYBERKRILL_LIVE_FEDIMINT_INVITE", invite)]
      | none => defaultInvites
    -- Each group with its pause between attempts. The price history limits requests by the minute.
    -- With every service silent until its time limit, all attempts together take under 20 minutes.
    let groups := [
        ("price feeds (convert-amount)", priceFeeds ctx, 10000),
        ("LNURL-pay (ln-generate-invoice, ln-decode-invoice)", lnurlPay ctx address, 10000)] ++
      invites.map (fun (federation, invite) =>
        (s!"Fedimint guardian of {federation} (fm-fetch-config)", fedimintConfig ctx invite, 10000)) ++
      [("DCA report (onchain-dca-report)", dcaReport ctx, 90000)]
    -- Every group runs, so one service being down does not hide the state of the others.
    let mut failed := #[]
    for (name, checks, pause) in groups do
      unless ← group name checks pause do failed := failed.push name
    if failed.isEmpty then
      IO.println s!"live suite: {groups.length} of {groups.length} groups passed"
      return 0
    IO.println s!"live suite: {failed.size} of {groups.length} groups failed: {String.intercalate "; " failed.toList}"
    return 1
  catch e =>
    IO.eprintln e.toString
    return 1
