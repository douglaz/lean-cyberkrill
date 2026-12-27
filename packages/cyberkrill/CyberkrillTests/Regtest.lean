/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Process

/-! A throwaway regtest Bitcoin Core node for the Local suite. `bitcoind` and `bitcoin-cli` come
from `PATH`. The node's data is in memory when the host offers it, else in the temporary directory.
The node listens for RPC on loopback only, makes no outbound connection, and is stopped and removed
whether or not the checks pass, also when the suite itself is killed. -/

namespace CyberkrillTests.Regtest
open Lean CyberkrillTests.Suite

/-- How the node is told to authenticate RPC callers. -/
inductive Auth where
  | cookie
  | password (user password : String)

abbrev stdio : IO.Process.StdioConfig := { stdin := .piped, stdout := .null, stderr := .inherit }

structure Node where
  dataDir : System.FilePath
  /-- Whether memory was chosen for the data, from what was free before the node started. -/
  inMemory : Bool
  port : Nat
  auth : Auth
  child : IO.Process.Child stdio
  reaped : IO.Ref Bool

def Node.url (node : Node) (wallet : String) : String :=
  s!"http://127.0.0.1:{node.port}/wallet/{wallet}"

/-- The directory holding `.cookie`, as a person would pass it to `--bitcoin-dir`. -/
def Node.cookieDir (node : Node) : String := (node.dataDir / "regtest").toString

private def cliArgs (dataDir : System.FilePath) (port : Nat) (auth : Auth) : Array String :=
  #["-regtest", s!"-datadir={dataDir}", "-rpcconnect=127.0.0.1", s!"-rpcport={port}"] ++
    (match auth with
      | .cookie => #[]
      | .password user password => #[s!"-rpcuser={user}", s!"-rpcpassword={password}"])

/-- Ask the node through `bitcoin-cli`, which shares no code with the binary under test. -/
def Node.call (node : Node) (wallet : Option String) (method : String)
    (params : Array String := #[]) : IO String := do
  let args := cliArgs node.dataDir node.port node.auth ++
    (wallet.map (fun name => #[s!"-rpcwallet={name}"])).getD #[] ++ #[method] ++ params
  let r ← run "bitcoin-cli" args 30
  unless r.exitCode == 0 do fail s!"bitcoin-cli {method}" r.describe
  return r.stdout.trimAscii.toString

def Node.callJson (node : Node) (wallet : Option String) (method : String)
    (params : Array String := #[]) : IO Json := do
  json s!"bitcoin-cli {method}" (← node.call wallet method params)

/-- A user of every node, whom it allows these calls alone. Any other gets HTTP 403. -/
def limitedUser : Array String := #["--rpc-user", "limited", "--rpc-password", "local-suite"]

private def limitedArgs : Array String := #["-rpcauth=limited:73616c74$702a55bfd67c43799ada6ae94e70d4bcb66c91f661607d404be2fc10f8fd0f52",
  "-rpcwhitelist=limited:getblockchaininfo,getrawtransaction,createpsbt", "-rpcwhitelistdefault=0"]

/-- `-unsafesqlitesync` is Core's own option for tests: a wallet no longer waits for the disk, which
on a slow one took longer than all else here, several syncs for each wallet and block. -/
private def daemonArgs (dataDir : System.FilePath) (port : Nat) (auth : Auth) (txindex : Bool) : Array String :=
  #["-regtest", "-server=1", "-networkactive=0", "-listen=0", "-dns=0", "-dnsseed=0", "-discover=0",
    "-rpcbind=127.0.0.1", "-rpcallowip=127.0.0.1", s!"-rpcport={port}", s!"-datadir={dataDir}",
    "-fallbackfee=0.0001", s!"-txindex={txindex.toNat}", "-unsafesqlitesync=1", "-printtoconsole=0", "-debug=rpc"] ++
    limitedArgs ++
    (match auth with
      | .cookie => #[]
      | .password user password => #[s!"-rpcuser={user}", s!"-rpcpassword={password}"])

/-- A port away from Core's own, chosen from OS entropy so that two runs on one machine differ. -/
private def choosePort : IO Nat := do
  let random ← IO.getRandomBytes 2
  return 20000 + (random[0]!.toNat * 256 + random[1]!.toNat) % 40000

/-- Polling can reap the process, so later cleanup must remember a terminal result. -/
private def Node.hasEnded (node : Node) : IO Bool := do
  if ← node.reaped.get then return true
  if (← node.child.tryWait).isNone then return false
  node.reaped.set true
  return true

/-- Wait for the child to end, for at most `tenths` tenths of a second. -/
private def ended (node : Node) (tenths : Nat) : IO Bool := do
  for _ in [:tenths] do
    if ← node.hasEnded then return true
    IO.sleep 100
  node.hasEnded

/-- SIGTERM lets Core shut down cleanly. Signal the child directly, since another process
may be listening on the selected port when startup fails. -/
private def stop (node : Node) : IO Unit := do
  if ← node.hasEnded then return
  try node.child.kill catch _ => pure ()
  if ← ended node 300 then return
  let killed ← run "kill" #["-KILL", toString node.child.pid] 5
  unless ← ended node 50 do fail "stop regtest node" killed.describe

private def Node.logPath (node : Node) : System.FilePath := node.dataDir / "regtest" / "debug.log"

/-- Only use the port once the RPC server identifies itself as the node we started. -/
private def ready (node : Node) : IO Bool := do
  let deadline := (← IO.monoMsNow) + 60000
  for _ in [:600] do
    if (← node.hasEnded) || (← IO.monoMsNow) ≥ deadline then return false
    let r ← run "bitcoin-cli"
      (cliArgs node.dataDir node.port node.auth ++ #["-rpcclienttimeout=1", "getrpcinfo"]) 2
    if r.exitCode == 126 || r.exitCode == 127 then fail "start bitcoin-cli" r.describe
    if r.exitCode == 0 then
      let path := (Json.parse r.stdout >>= (·.getObjValAs? String "logpath")).toOption
      return path == some node.logPath.toString && !(← node.hasEnded)
    IO.sleep 100
  return false

private def lastLines (path : System.FilePath) (count : Nat) : IO String := do
  try
    let lines := (← IO.FS.readFile path).splitOn "\n"
    return String.intercalate "\n" (lines.drop (lines.length - count))
  catch _ => return ""

/-- The file system in memory, and the MiB it must have free. A node here takes about 20, and Core
stops when fewer than 50 are left. -/
def memory : String := "/dev/shm"
def memoryNeeded : Nat := 128

/-- The MiB this user can write in memory, zero when the host offers none. -/
def memoryFree : IO Nat := do
  unless (← run "test" #["-d", memory, "-a", "-w", memory] 5).exitCode == 0 do return 0
  let r ← run "df" #["--output=avail", "--block-size=1M", memory] 5
  match (r.stdout.trimAscii.toString.splitOn "\n").getLast!.trimAscii.toString.toNat? with
  | some free => return free
  | none => fail "free memory" r.describe

/-- Makes the node's directory under `$1`, prints it, and removes it once this suite says `done` or
is gone, killed or not. It runs in its own session and ignores the signals that end the suite. Each
other line it reads is the process of a node about to start. Only a process that still works in this
directory is that node: its number may have gone to another one since. -/
private def keeper : String := "trap '' HUP INT TERM PIPE
dir=$(mktemp -d \"$1/regtest.XXXXXX\") || exit 1
printf '%s\\n' \"$dir\"
node=
while read -r line && [ \"$line\" != done ]; do node=$line; done
is_node() { [ -n \"$node\" ] && [ \"/proc/$node/cwd\" -ef \"$dir\" ]; }
for signal in TERM KILL; do
  if is_node; then kill -$signal \"$node\"; fi
  tenths=0
  while [ $tenths -lt 300 ] && is_node; do sleep 0.1; tenths=$((tenths + 1)); done
done
rm -rf -- \"$dir\""

/-- Run `action`, then `cleanup` whether or not it failed. When both fail, the error of `action` is
the one thrown and that of `cleanup` is printed. -/
private def cleaning {α : Type} (cleanup : IO Unit) (action : IO α) : IO α := do
  let result ← try action catch e =>
    try cleanup catch late => IO.eprintln late.toString
    throw e
  cleanup
  return result

/-- Run `action` with a fresh directory for nodes, whether it is in memory, and a way to name the
process of the next node. -/
private def withDataDir {α : Type} (action : System.FilePath → Bool → (String → IO Unit) → IO α) : IO α := do
  let inMemory := decide ((← memoryFree) ≥ memoryNeeded)
  let parent ← if inMemory then pure memory else pure ((← IO.getEnv "TMPDIR").getD "/tmp")
  let child ← IO.Process.spawn {
    cmd := "sh", args := #["-c", keeper, "sh", parent]
    stdin := .piped, stdout := .piped, stderr := .inherit, setsid := true }
  let tell := fun line => do child.stdin.putStrLn line; child.stdin.flush
  let cleanup := do
    try tell "done" catch _ => pure ()
    unless (← child.wait) == 0 do fail "regtest node" s!"its directory in {parent} could not be made or removed"
  cleaning cleanup do
    let dir := (← child.stdout.getLine).trimAscii.toString
    -- Also refuses a parent whose name holds a line break: only its first line would be read.
    unless dir.startsWith s!"{parent}/regtest." do fail "regtest node" s!"no directory in {parent}"
    action dir inMemory tell

/-- Run `action` against a fresh node, then stop the node and delete its directory, also when
`action` fails. The end of the node's log is printed on failure. A node starts only once its process
is named, so a suite killed in between leaves none behind. -/
def withNode {α : Type} (auth : Auth) (action : Node → IO α) (txindex : Bool := true) : IO α :=
  withDataDir fun dataDir inMemory name => do
    for attempt in [:5] do
      let dir := dataDir / s!"node{attempt}"
      IO.FS.createDirAll dir
      let dir ← IO.FS.realPath dir
      let port ← choosePort
      let reaped ← IO.mkRef false
      let child ← IO.Process.spawn {
        toStdioConfig := stdio, cwd := dataDir, cmd := "sh"
        args := #["-c", "read -r _ && exec bitcoind \"$@\"", "sh"] ++ daemonArgs dir port auth txindex }
      let node : Node := { dataDir := dir, inMemory, port, auth, child, reaped }
      let result ← cleaning (stop node) do
        name (toString child.pid)
        child.stdin.putStrLn "start"
        child.stdin.flush
        try
          if ← ready node then return some (← action node)
          IO.eprintln s!"regtest node did not become ready:\n{← lastLines node.logPath 30}"
          return none
        catch e =>
          IO.eprintln s!"regtest node log, last lines:\n{← lastLines node.logPath 30}"
          throw e
      if let some result := result then return result
    fail "regtest node" "bitcoind did not answer RPC on five ports"

/-- The RPC methods the node has served so far, in order, from its own log. -/
def Node.served (node : Node) : IO (Array String) := do
  let mut methods := #[]
  for line in (← IO.FS.readFile node.logPath).splitOn "\n" do
    if let [_, call] := line.splitOn "[rpc] ThreadRPCServer method=" then
      methods := methods.push ((call.splitOn " ").headD "")
  return methods

/-- Set the node's clock, in seconds since 1970; zero gives it back the machine's. A block
mined afterwards carries that time when it is later than the blocks before it. -/
def Node.setClock (node : Node) (seconds : Nat) : IO Unit := do
  let _ ← node.call none "setmocktime" #[toString seconds]

/-- Wait until the transaction index has caught up with the chain, so that a transaction just
mined can be looked up by its id. -/
def Node.indexed (node : Node) : IO Unit := do
  for _ in [:300] do
    let info ← node.callJson none "getindexinfo"
    let blocks := ((← node.callJson none "getblockcount").getNat?).toOption
    let index := (info.getObjVal? "txindex").toOption
    if index.any (fun index => (index.getObjValAs? Bool "synced").toOption == some true &&
        (index.getObjValAs? Nat "best_block_height").toOption == blocks) then return
    IO.sleep 100
  fail "transaction index" "did not catch up with the chain"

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

/-- At most ten blocks for each call, so that one call on a slow disk stays inside its limit. -/
def Node.mine (node : Node) (blocks : Nat := 1) : IO Unit := do
  let address ← node.call (some "miner") "getnewaddress"
  for mined in [0:blocks:10] do
    let _ ← node.call none "generatetoaddress" #[toString (min 10 (blocks - mined)), address]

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

/-- Core signs the PSBT with `wallet`, finalizes it and would accept it into its mempool. Returns the
transaction and Core's verdict on it. -/
def Node.sign (node : Node) (wallet psbt : String) : IO (String × Json) := do
  let signed ← node.callJson (some wallet) "walletprocesspsbt" #[psbt]
  unless (← bool signed "complete") do fail "walletprocesspsbt complete" signed.compress
  let final ← node.callJson none "finalizepsbt" #[← str signed "psbt"]
  unless (← bool final "complete") do fail "finalizepsbt complete" final.compress
  let hex ← str final "hex"
  let verdicts ← node.callJson none "testmempoolaccept" #[(Json.arr #[.str hex]).compress]
  let some verdict := (verdicts.getArr?.toOption.getD #[])[0]? | fail "testmempoolaccept" verdicts.compress
  unless (← bool verdict "allowed") do fail "testmempoolaccept allowed" verdict.compress
  return (hex, verdict)

/-- Core signs the PSBT with `wallet`, finalizes it, accepts it into its mempool and mines it.
Fails unless the transaction ends up in a block. -/
def Node.signAndMine (node : Node) (wallet psbt : String) : IO Sent := do
  let (hex, verdict) ← node.sign wallet psbt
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
