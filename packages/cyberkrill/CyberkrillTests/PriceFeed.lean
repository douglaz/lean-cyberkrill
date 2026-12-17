/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support
import Std.Sync.Mutex

namespace CyberkrillTests
open Cyberkrill Lean

def priceTasks : IO Unit := do
  let calls ← Std.Mutex.new (0 : Nat)
  let contracts ← Std.Mutex.new true
  let request := fun (r : HttpCurl.Request) => do
    contracts.atomically (modify (fun valid => valid && r.totalTimeoutMs == 8000 &&
      r.connectTimeoutMs == 0 && r.maxResponseBytes == 1048576))
    calls.atomically (modify (· + 1))
    if r.url.startsWith "https://api.coingecko.com/" then throw (IO.userError "synthetic task failure")
    if r.url.startsWith "https://api.coinbase.com/" then
      return Except.error (HttpCurl.Error.timeout 28 "Request timed out")
    if r.url.startsWith "https://blockchain.info/" then
      return Except.ok (HttpCurl.Response.mk 200 #[] "{".toUTF8)
    return Except.ok (HttpCurl.Response.mk 200 #[] "{}".toUTF8)
  let result ← PriceFeed.fetch "USD" (request := request)
  check "per-feed deadline and response bound" (← contracts.atomically get)
  let .error error := result.price | throw (IO.userError "task failure lost quorum refusal")
  let n ← calls.atomically get
  let controls := [
    ("task failure distinct", (error.splitOn "feed task failed: synthetic task failure").length == 2),
    ("transport issue distinct", (error.splitOn "coinbase: Coinbase request failed:").length == 2 &&
      (error.splitOn "timeout").length == 2),
    ("parse issue distinct", (error.splitOn "blockchain.info: Invalid Blockchain.info JSON").length == 2),
    ("absent quote distinct", (error.splitOn "gemini: no USD quote").length == 2),
    ("all feed tasks waited", n == 9)]
  for (name, condition) in controls do check name condition
  counted "task/transport/parse/absence" controls.length 5
  counted "per-feed request contracts" n 9

/-- Amount syntax is settled before any quote is requested: a refused fiat spelling
and every Bitcoin spelling leave the price service untouched. -/
def fiatBoundaries : IO Unit := do
  let calls ← IO.mkRef (0 : Nat)
  let services := { productionServices with price := fun _ => do
    calls.modify (· + 1)
    throw (IO.userError "unexpected price request") }
  for input in ["+1USD", "-1USD", ".5USD", "5.USD", "1,23USD", "-bad1usd", "1.2.3USD"] do
    let (status, out, err) ← runCase services ["convert-amount", "--", input]
    check s!"invalid fiat before fetch {input}" (status == 1 && out.isEmpty && !err.isEmpty)
  for input in [".5", "5.", "+5msat", "+0.5btc", "+0.5", "-0", "-0.0btc", "-0.000sat", "0.5000sat"] do
    let (status, out, err) ← runCase services ["convert-amount", "--", input]
    check s!"Bitcoin spelling without fetch {input}" (status == 0 && !out.isEmpty && err.isEmpty)
  check "amount syntax never requests a price" ((← calls.get) == 0)
  IO.println "fiat boundaries: 7 refusals and 9 Bitcoin spellings without a price request"

end CyberkrillTests
