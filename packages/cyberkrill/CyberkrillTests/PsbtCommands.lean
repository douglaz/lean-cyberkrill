/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Support

namespace CyberkrillTests
open Lean Cyberkrill

def psbtBoundaries : IO Unit := IO.FS.withTempDir fun dir => do
  let events ← IO.mkRef ([] : List String)
  let base := { productionServices with
    price := fun _ _ => throw (IO.userError "unexpected price request")
    coreClient := fun _ => do events.modify (· ++ ["client"]); throw (IO.userError "unexpected Core client")
    writeOrdinaryFile := fun _ _ _ => events.modify (· ++ ["json"])
    readFile := fun _ => throw (IO.userError "unexpected read")
    psbt := fun _ _ _ => throw (IO.userError "unexpected RPC") }
  for command in ["onchain-create-psbt", "onchain-create-funded-psbt"] do
    let common := [command, "--inputs", "synthetic:0", "--outputs", "destination:2sats,other:1sat", "-o", "output"]
    for (extra, error) in [(["--network", "bad"], "invalidNetwork"),
        (["--wallet-file", "unread"], "unsupportedWalletFile"),
        (["--descriptor", "ignored", "--bitcoin-dir", "unused"], "unsupportedBackend")] do
      events.set []
      let (status, _, err) ← runCase base (common ++ extra)
      check "PSBT execution refusal writes nothing" (status == 1 && err.startsWith error &&
        (← events.get).isEmpty)
      let (status, _, err) ← runCase base (common ++ extra ++ ["--psbt-output", dir.toString])
      check "PSBT early raw output refusal" (status == 1 && err == Error.outputFailure.message ++ "\n" &&
        (← events.get).isEmpty)
    let link := (dir / "link").toString
    unless ← System.FilePath.pathExists link do
      let made ← IO.Process.output { cmd := "ln", args := #["-s", ".", link] }
      check "PSBT output link fixture" (made.exitCode == 0)
    let new := (dir / "new").toString
    for (report, raw, error) in [(new, new, "outputConflict:"), (new, link ++ "/new", "outputConflict:"),
        (new, new ++ "2", "invalidNetwork:"), ("/dev/null", "/dev/null", "invalidNetwork:")] do
      let (status, _, err) ← runCase base [command, "--inputs", "synthetic:0", "--outputs", "destination:2sats",
        "--network", "bad", "-o", report, "--psbt-output", raw]
      check s!"PSBT outputs {report} and {raw}: {err}" (status == 1 && err.startsWith error)
    for (outputs, error) in [
        ("destination:1,234.5e2USD", "invalidOutputs:"),
        ("destination:1msat,other:123,45,678INR", "wholeSatRequired:"),
        ("destination:1msat,other:1e5USD", "wholeSatRequired:"),
        ("destination:1e5USD,broken", "invalidOutputs:"),
        ("destination:1msat,broken", "invalidOutputs:"),
        ("destination:123,45,678INR,broken", "invalidOutputs:"),
        ("destination:1e500USD", "invalidFiat:"),
        ("destination:1eUSD", "invalidNumber:"),
        ("destination:+1USD", "invalidFiat:"),
        ("destination:.5USD", "invalidFiat:"),
        ("destination:1.USD", "invalidFiat:"),
        ("destination:1,23USD", "invalidFiat:"),
        ("destination:1234,56,789INR", "invalidFiat:"),
        ("destination:1e5btc", "invalidNumber:")] do
      events.set []
      let (status, out, err) ← runCase base [command, "--inputs", "synthetic:0", "--outputs", outputs, "-o", "output"]
      check ("PSBT fiat classification/precedence " ++ outputs) (status == 1 && out.isEmpty && err.startsWith error &&
        (← events.get).isEmpty)
    for flags in [["--fee-rate", "0.00000001"], ["--bitcoin-dir", "unused", "--rpc-user", "private-sentinel"]] do
      events.set []
      let (status, _, _) ← runCase base (common ++ flags)
      check "PSBT parse refusal has no IO" (status == 1 && (← events.get).isEmpty)
  for value in ["0", "+0", "4294967295", "+0001"] do
    check "PSBT u32 accepts" ((PsbtCommands.unsigned32 value).isSome)
  for value in ["", " ", " 1", "1 ", "1_0", "++1", "+-1", "-1", "4294967296", "١"] do
    check "PSBT u32 refuses" ((PsbtCommands.unsigned32 value).isNone)
  -- A repeated recipient is refused before a price, a client or a request. Bech32 is one address in
  -- upper and in lower case.
  let address ← getOk "an address" (Bitcoin.Address.encodeScript .regtest ⟨#[0, 20] ++ Array.replicate 20 5⟩)
  for command in ["onchain-create-psbt", "onchain-create-funded-psbt"] do
    for outputs in [s!"{address}:1sat,{address}:2sats", s!"{address}:1sat,other:1sat,{address.toUpper}:1USD",
        "unknown:1sat,unknown:1sat"] do
      events.set []
      let (status, out, err) ← runCase base [command, "--network", "regtest", "--inputs", "synthetic:0",
        "--outputs", outputs]
      check s!"PSBT repeated recipient {outputs}: {err}" (status == 1 && out.isEmpty &&
        err.startsWith "duplicateOutput:" && (← events.get).isEmpty)
  for outputs in ["destination:1,234USD", "destination:1,234USD\u00a0",
      "destination:1,234USD\u2003,other:1sat"] do
    check "PSBT scanner accepts grouped fiat and trailing whitespace" (PsbtCommands.prepareOutputs outputs).isOk
  for outputs in ["d:1,000\x0bUSD", "destination:1,234\u00a0USD"] do
    check "PSBT scanner refuses embedded whitespace" (!(PsbtCommands.prepareOutputs outputs).isOk)
  -- Change selection ends in an address or an error, and asks about no address after either.
  let asked ← IO.mkRef 0
  let answers := fun (replies : List (String × Except CoreRpc.Error Bool)) => do
    asked.set 0
    PsbtCommands.firstUnused (fun address => do
      asked.modify (· + 1)
      return (replies.lookup address).getD (.error .invalidResult)) (replies.map (·.1))
  let found ← answers [("a", .ok true), ("b", .ok false), ("c", .ok false)]
  check "first unused change address" (found.toOption == some "b" && (← asked.get) == 2)
  for (replies, error, count) in [([("a", .ok true), ("b", .ok true)], "changeAddressUnavailable:", 2),
      ([("a", .error .timeout), ("b", .ok false)], "rpcTimeout:", 1), ([], "changeAddressUnavailable:", 0)] do
    let refused := match ← answers replies with | .error e => e.message.startsWith error | .ok _ => false
    check s!"no change address: {error}" (refused && (← asked.get) == count)
  -- Three branches name no change branch. No client is made, no price asked for.
  events.set []
  let (status, out, err) ← runCase base ["onchain-create-funded-psbt", "--inputs", "wpkh(k/0/*)",
    "--inputs", " wpkh(k/<0;1;2>/*)", "--outputs", "destination:1USD"]
  check s!"no agreed change branch: {err}" (status == 1 && out.isEmpty && err.startsWith "noChangeBranch:" &&
    (← events.get).isEmpty)
  IO.println "PSBT output scanner, argument and writer refusal checks passed"

end CyberkrillTests
