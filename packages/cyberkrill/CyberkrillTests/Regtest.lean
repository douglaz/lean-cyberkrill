/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Process

/-! A throwaway regtest Bitcoin Core node for the Local suite. `bitcoind` and `bitcoin-cli` come
from `PATH`. The node lives in a temporary directory, listens for RPC on loopback only, makes no
outbound connection, and is stopped and removed whether or not the checks pass. -/

namespace CyberkrillTests.Regtest
open Lean CyberkrillTests.Suite

/-- How the node is told to authenticate RPC callers. -/
inductive Auth where
  | cookie
  | password (user password : String)

abbrev stdio : IO.Process.StdioConfig := { stdin := .null, stdout := .null, stderr := .inherit }

structure Node where
  dataDir : System.FilePath
  port : Nat
  auth : Auth
  child : IO.Process.Child stdio

def Node.url (node : Node) (wallet : String) : String :=
  s!"http://127.0.0.1:{node.port}/wallet/{wallet}"

/-- The directory holding `.cookie`, as a person would pass it to `--bitcoin-dir`. -/
def Node.cookieDir (node : Node) : String := (node.dataDir / "regtest").toString

private def cliArgs (dataDir : System.FilePath) (port : Nat) (auth : Auth) : Array String :=
  #["-regtest", s!"-datadir={dataDir}", s!"-rpcport={port}"] ++
    (match auth with
      | .cookie => #[]
      | .password user password => #[s!"-rpcuser={user}", s!"-rpcpassword={password}"])

/-- Ask the node through `bitcoin-cli`, which shares no code with the binary under test. -/
def Node.call (node : Node) (wallet : Option String) (method : String)
    (params : Array String := #[]) : IO String := do
  let args := cliArgs node.dataDir node.port node.auth ++
    (wallet.map (fun name => #[s!"-rpcwallet={name}"])).getD #[] ++ #[method] ++ params
  let r ← run "bitcoin-cli" args
  unless r.exitCode == 0 do fail s!"bitcoin-cli {method}" r.describe
  return r.stdout.trimAscii.toString

def Node.callJson (node : Node) (wallet : Option String) (method : String)
    (params : Array String := #[]) : IO Json := do
  json s!"bitcoin-cli {method}" (← node.call wallet method params)

private def daemonArgs (dataDir : System.FilePath) (port : Nat) (auth : Auth) : Array String :=
  #["-regtest", "-server=1", "-listen=0", "-dns=0", "-dnsseed=0", "-discover=0",
    "-rpcbind=127.0.0.1", "-rpcallowip=127.0.0.1", s!"-rpcport={port}", s!"-datadir={dataDir}",
    "-fallbackfee=0.0001", "-txindex=1", "-printtoconsole=0"] ++
    (match auth with
      | .cookie => #[]
      | .password user password => #[s!"-rpcuser={user}", s!"-rpcpassword={password}"])

/-- A port away from Core's own, chosen from OS entropy so that two runs on one machine differ. -/
private def choosePort : IO Nat := do
  let random ← IO.getRandomBytes 2
  return 20000 + (random[0]!.toNat * 256 + random[1]!.toNat) % 40000

/-- Wait for the child to end, for at most `tenths` tenths of a second. -/
private def ended (child : IO.Process.Child stdio) (tenths : Nat) : IO Bool := do
  for _ in [:tenths] do
    if (← child.tryWait).isSome then return true
    IO.sleep 100
  return (← child.tryWait).isSome

/-- Stop the node: ask it, then signal it, then kill it. Never leaves it running. A node that
has already ended is not asked: whatever answers on its port by then is not ours. -/
private def stop (node : Node) : IO Unit := do
  if (← node.child.tryWait).isSome then return
  let asked ← run "bitcoin-cli" (cliArgs node.dataDir node.port node.auth ++ #["stop"])
  if asked.exitCode == 0 && (← ended node.child 300) then return
  try node.child.kill catch _ => pure ()
  if ← ended node.child 100 then return
  let _ ← run "kill" #["-9", toString node.child.pid]
  let _ ← ended node.child 50

/-- Start one node, waiting until it answers RPC. A node that exits at once, as on a port
already in use, is started again on another port. -/
private def start (dataDir : System.FilePath) (auth : Auth) : IO Node := do
  for attempt in [:5] do
    let dir := dataDir / s!"node{attempt}"
    IO.FS.createDirAll dir
    let port ← choosePort
    let child ← IO.Process.spawn
      { toStdioConfig := stdio, cmd := "bitcoind", args := daemonArgs dir port auth }
    let node : Node := { dataDir := dir, port, auth, child }
    for _ in [:600] do
      if (← child.tryWait).isSome then break
      let ready ← run "bitcoin-cli" (cliArgs dir port auth ++ #["getblockcount"])
      if ready.exitCode == 0 then return node
      IO.sleep 100
    stop node
  fail "regtest node" "bitcoind did not answer RPC on five ports"

private def lastLines (path : System.FilePath) (count : Nat) : IO String := do
  try
    let lines := (← IO.FS.readFile path).splitOn "\n"
    return String.intercalate "\n" (lines.drop (lines.length - count))
  catch _ => return ""

/-- Run `action` against a fresh node, then stop the node and delete its directory, also when
`action` fails. The end of the node's log is printed on failure. -/
def withNode {α : Type} (auth : Auth) (action : Node → IO α) : IO α :=
  IO.FS.withTempDir fun dir => do
    let node ← start dir auth
    let logged : IO α := do
      try
        action node
      catch e =>
        IO.eprintln s!"regtest node log, last lines:\n{← lastLines (node.dataDir / "regtest" / "debug.log") 30}"
        throw e
    try logged finally stop node

/-- Whole satoshis of a BTC amount as Core prints it. -/
def sats (value : Json) : IO Nat :=
  match value with
  | .num ⟨mantissa, exponent⟩ =>
    if mantissa < 0 || exponent > 8 then fail "Core amount" value.compress
    else pure (mantissa.toNat * 10 ^ (8 - exponent))
  | _ => fail "Core amount" value.compress

/-- Satoshis as the BTC decimal Core reads. -/
def btc (amount : Nat) : String :=
  let fraction := toString (amount % 100000000)
  s!"{amount / 100000000}.{String.ofList (List.replicate (8 - fraction.length) '0')}{fraction}"

/-- An unspent output the suite created and knows the value of. -/
structure Coin where
  txid : String
  vout : Nat
  sats : Nat
  address : String
  deriving BEq, Repr, Inhabited

def Coin.outpoint (coin : Coin) : String := s!"{coin.txid}:{coin.vout}"

/-- The outputs of a transaction the node knows, in order, as address and satoshis. -/
def Node.outputs (node : Node) (txid : String) : IO (Array Coin) := do
  let tx ← node.callJson none "getrawtransaction" #[txid, "true"]
  let mut found := #[]
  for output in ← items tx "vout" do
    found := found.push {
      txid, vout := ← nat output "n", sats := ← sats (← field output "value"),
      address := ← str (← field output "scriptPubKey") "address" }
  return found

def Node.mine (node : Node) (blocks : Nat := 1) : IO Unit := do
  let address ← node.call (some "miner") "getnewaddress"
  let _ ← node.call none "generatetoaddress" #[toString blocks, address]

/-- Pay each address its amount in one transaction from the miner's wallet, leaving it
unconfirmed. The coins come back in the order of `payments`. -/
def Node.payTo (node : Node) (payments : Array (String × Nat)) : IO (Array Coin) := do
  let object := Json.mkObj (payments.toList.map fun (address, amount) => (address, Json.str (btc amount)))
  let outputs ← node.outputs (← node.call (some "miner") "sendmany" #["", object.compress])
  payments.mapM fun (address, amount) =>
    match outputs.find? (·.address == address) with
    | some coin =>
      if coin.sats == amount then pure coin else fail "payment amount" s!"{repr coin} is not {amount} sat"
    | none => fail "payment output" address

/-- Pay each amount to a fresh address of `wallet`. -/
def Node.pay (node : Node) (wallet : String) (amounts : Array Nat) : IO (Array Coin) := do
  node.payTo (← amounts.mapM fun amount => do
    return (← node.call (some wallet) "getnewaddress", amount))

/-- A node with a funded `miner` wallet and an empty `spend` wallet that holds keys. -/
def Node.prepare (node : Node) : IO Unit := do
  for wallet in ["miner", "spend"] do
    let _ ← node.call none "createwallet" #[wallet]
  node.mine 101

/-- What Core says a finished transaction is: its id, virtual size, fee and outputs. -/
structure Sent where
  txid : String
  vsize : Nat
  fee : Nat
  inputs : Array String
  outputs : Array Coin

/-- Core signs the PSBT with `wallet`, finalizes it, accepts it into its mempool and mines it.
Fails unless the transaction ends up in a block. -/
def Node.signAndMine (node : Node) (wallet psbt : String) : IO Sent := do
  let signed ← node.callJson (some wallet) "walletprocesspsbt" #[psbt]
  unless (← bool signed "complete") do fail "walletprocesspsbt complete" signed.compress
  let final ← node.callJson none "finalizepsbt" #[← str signed "psbt"]
  unless (← bool final "complete") do fail "finalizepsbt complete" final.compress
  let hex ← str final "hex"
  let verdicts ← node.callJson none "testmempoolaccept" #[(Json.arr #[.str hex]).compress]
  let some verdict := (verdicts.getArr?.toOption.getD #[])[0]? | fail "testmempoolaccept" verdicts.compress
  unless (← bool verdict "allowed") do fail "testmempoolaccept allowed" verdict.compress
  let txid ← node.call none "sendrawtransaction" #[hex]
  node.mine
  let tx ← node.callJson none "getrawtransaction" #[txid, "true"]
  unless (← nat tx "confirmations") ≥ 1 do fail "transaction confirmed" tx.compress
  let mut inputs := #[]
  for input in ← items tx "vin" do
    inputs := inputs.push s!"{← str input "txid"}:{← nat input "vout"}"
  return {
    txid, vsize := ← nat verdict "vsize",
    fee := ← sats (← field (← field verdict "fees") "base"),
    inputs, outputs := ← node.outputs txid }

end CyberkrillTests.Regtest
