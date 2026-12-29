/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import CyberkrillTests.Regtest

/-! The Local suite: End-to-end tests of the built `cyberkrill` binary against a throwaway regtest
Bitcoin Core node. It reaches nothing but loopback. Every wallet, key, address and wallet export
is made by the node while the suite runs and is deleted with the node. Bitcoin Core judges the
result: each PSBT the binary builds is signed, finalized, accepted and mined by Core. -/

namespace CyberkrillTests.LocalSuite
open Lean CyberkrillTests.Suite CyberkrillTests.Regtest

/-- Connection flags for one wallet of the node, in the way the node authenticates. -/
def connect (node : Node) (wallet : String) : Array String :=
  #["--rpc-url", node.url wallet] ++ match node.auth with
    | .cookie => #["--bitcoin-dir", node.cookieDir]
    | .password user password => #["--rpc-user", user, "--rpc-password", password]

def listing (node : Node) (wallet : String) (source : Array String) : Array String :=
  #["onchain-list-utxos"] ++ connect node wallet ++ #["--network", "regtest"] ++ source

/-- The listing holds exactly these coins with these confirmations, and totals that add up. -/
def expectListing (ctx : Context) (name : String) (value : Json) (expected : Array (Coin × Nat))
    (ordered : Bool := false) : IO Unit := do
  let mut found := #[]
  for utxo in ← items value "utxos" do
    let coin : Coin := {
      txid := ← str utxo "txid", vout := ← nat utxo "vout",
      sats := ← nat utxo "amount_sats", address := ← str utxo "address" }
    found := found.push (coin, ← nat utxo "confirmations")
  let total := expected.foldl (fun sum entry => sum + entry.1.sats) 0
  ctx.expect name
    ((if ordered then found == expected
      else found.size == expected.size && expected.all (found.contains ·)) &&
      (← nat value "total_count") == expected.size &&
      (← nat value "total_amount_sats") == total)
    s!"expected {repr expected}\ngot {value.compress}"

/-- Requests that must fail before or at authentication, with nothing on stdout. -/
def authRefusals (ctx : Context) (node : Node) (address : String) : IO Unit := do
  let source := #["--addresses", address]
  let command := fun (flags : Array String) =>
    #["onchain-list-utxos", "--rpc-url", node.url "spend"] ++ flags ++ source
  ctx.refuses "wrong user and password"
    (command #["--rpc-user", "nobody", "--rpc-password", "wrong"]) "rpcHttp"
  ctx.refuses "no credentials" (command #[]) "rpcHttp"
  IO.FS.withTempDir fun empty =>
    ctx.refuses "directory without a cookie" (command #["--bitcoin-dir", empty.toString]) "rpcCookie"
  if let .password user _ := node.auth then
    ctx.refuses "right user, wrong password"
      (command #["--rpc-user", user, "--rpc-password", "wrong"]) "rpcHttp"
    ctx.refuses "user without a password" (command #["--rpc-user", user]) "rpcCredentials"
  ctx.refuses "nothing listening on the port"
    (#["onchain-list-utxos", "--rpc-url", "http://127.0.0.1:1/wallet/spend"] ++
      (connect node "spend").extract 2 ++ source) "rpcTransport"
  ctx.refuses "create-psbt with wrong credentials"
    #["onchain-create-psbt", "--rpc-url", node.url "spend", "--rpc-user", "nobody",
      "--rpc-password", "wrong", "--inputs", String.ofList (List.replicate 64 '0') ++ ":0",
      "--outputs", s!"{address}:1000sats"] "rpcHttp"

/-- `onchain-list-utxos --addresses`: one and several addresses, the confirmation bounds, the
fields Core reports, and `-o`. -/
def listAddresses (ctx : Context) (node : Node) : IO Unit := do
  let early ← node.pay "spend" #[100000000, 50000000]
  node.mine
  let late ← node.pay "spend" #[25000000]
  let (first, second, third) := (early[0]!, early[1]!, late[0]!)
  let all := s!"{first.address},{second.address},{third.address}"
  let one ← ctx.succeeds "list one address" (listing node "spend" #["--addresses", first.address])
  expectListing ctx "one address lists its coin" one #[(first, 1)]
  -- Every field of the entry is what Core itself reports for that coin.
  let core ← node.callJson (some "spend") "listunspent"
    #["1", "9999999", (Json.arr #[.str first.address]).compress]
  let some theirs := (core.getArr?.toOption.getD #[])[0]? | fail "Core listunspent" core.compress
  let some ours := (← items one "utxos")[0]? | fail "listed entry" one.compress
  ctx.expect "listed fields match Core's listunspent"
    ((← str ours "script_pub_key") == (← str theirs "scriptPubKey") &&
      (← bool ours "spendable") == (← bool theirs "spendable") &&
      (← bool ours "solvable") == (← bool theirs "solvable") &&
      (← bool ours "safe") == (← bool theirs "safe") &&
      (← nat ours "amount_sats") == (← sats (← field theirs "amount")))
    s!"{ours.compress}\n{theirs.compress}"
  expectListing ctx "several addresses, confirmed only by default"
    (← ctx.succeeds "list several addresses" (listing node "spend" #["--addresses", all]))
    #[(first, 1), (second, 1)]
  expectListing ctx "--min-conf 0 adds the unconfirmed coin"
    (← ctx.succeeds "list with --min-conf 0" (listing node "spend" #["--addresses", all, "--min-conf", "0"]))
    #[(first, 1), (second, 1), (third, 0)]
  expectListing ctx "--min-conf 2 hides coins with one confirmation"
    (← ctx.succeeds "list with --min-conf 2" (listing node "spend" #["--addresses", all, "--min-conf", "2"]))
    #[]
  node.mine
  expectListing ctx "--min-conf 2 after another block"
    (← ctx.succeeds "list with --min-conf 2, later" (listing node "spend" #["--addresses", all, "--min-conf", "2"]))
    #[(first, 2), (second, 2)]
  expectListing ctx "--max-conf 1 keeps only the newest coin"
    (← ctx.succeeds "list with --max-conf 1" (listing node "spend" #["--addresses", all, "--max-conf", "1"]))
    #[(third, 1)]
  IO.FS.withTempDir fun dir => do
    let path := dir / "utxos.json"
    let r ← ctx.cyberkrill (listing node "spend" #["--addresses", all, "-o", path.toString])
    ctx.expect "-o writes the listing and prints nothing"
      (r.exitCode == 0 && r.stdout.isEmpty && r.stderr.isEmpty) r.describe
    expectListing ctx "the file written by -o holds the listing"
      (← json "listing file" (← IO.FS.readFile path)) #[(first, 2), (second, 2), (third, 1)]
  authRefusals ctx node first.address

/-- The public descriptors of a wallet whose keys never leave the node, and a watch-only wallet
to look at them through. -/
structure Cold where
  /-- Key origin and extended public key, as in `[fingerprint/84h/1h/0h]tpub…`. -/
  key : String
  receiving : String
  change : String

def descriptorKey (descriptor : String) : IO String :=
  match (descriptor.splitOn "wpkh(").drop 1 with
  | rest :: _ => pure ((rest.splitOn "/").take 4 |> String.intercalate "/")
  | [] => fail "wpkh descriptor" descriptor

/-- The node's native-segwit descriptors for `wallet`, receiving then change. -/
def walletDescriptors (node : Node) (wallet : String) : IO Cold := do
  let described ← node.callJson (some wallet) "listdescriptors"
  let mut external := none
  let mut internal := none
  for entry in ← items described "descriptors" do
    let descriptor ← str entry "desc"
    if descriptor.startsWith "wpkh(" then
      if ← bool entry "internal" then internal := some descriptor else external := some descriptor
  let (some receiving, some change) := (external, internal) | fail "wallet descriptors" described.compress
  return { key := ← descriptorKey receiving, receiving, change }

/-- A `cold` wallet that holds keys and is only ever paid, and an empty `watch` wallet that
holds none. -/
def makeCold (node : Node) : IO Cold := do
  let _ ← node.call none "createwallet" #["cold"]
  -- `bitcoin-cli -named createwallet …`: the options go by name.
  let _ ← node.call none "-named" #["createwallet", "wallet_name=watch", "disable_private_keys=true", "blank=true"]
  walletDescriptors node "cold"

def addressAt (node : Node) (descriptor : String) (index : Nat) : IO String := do
  let info ← node.callJson none "getdescriptorinfo" #[descriptor]
  let derived ← node.callJson none "deriveaddresses" #[← str info "descriptor", s!"[{index},{index}]"]
  match derived.getArr?.toOption.getD #[] with
  | #[.str address] => pure address
  | _ => fail "deriveaddresses" derived.compress

/-- The private key behind a wallet's native-segwit descriptors, as a descriptor writes it. -/
def signingKey (node : Node) (wallet : String) : IO String := do
  let described ← node.callJson (some wallet) "listdescriptors" #["true"]
  let some signing := (← (← items described "descriptors").mapM (str · "desc")).find? (·.startsWith "wpkh(")
    | fail "signing descriptor" wallet
  descriptorKey signing

/-- Have a wallet watch a descriptor, and sign for it when it holds the private keys. -/
def importInto (ctx : Context) (node : Node) (wallet descriptor : String)
    (more : List (String × Json) := []) : IO String := do
  let info ← node.callJson none "getdescriptorinfo" #[descriptor]
  let checked := s!"{descriptor}#{← str info "checksum"}"
  let request := Json.mkObj ([("desc", .str checked), ("timestamp", toJson 0)] ++ more)
  let imported ← node.callJson (some wallet) "importdescriptors" #[(Json.arr #[request]).compress]
  let .ok #[entry] := imported.getArr? | fail "importdescriptors" imported.compress
  ctx.expect "Core imported the signing descriptor" (← bool entry "success") entry.compress
  return checked

def firstAddress (node : Node) (descriptor : String) : IO String := addressAt node descriptor 0

/-- `onchain-list-utxos --wallet-file`: a single-signature and a multisignature export in the
frozenkrill schema, written here from the node's own public keys and watched through a wallet
without private keys. -/
def listWalletFiles (ctx : Context) (node : Node) : IO Unit := IO.FS.withTempDir fun dir => do
  let cold ← makeCold node
  let other ← walletDescriptors node "spend"
  let receivingAddress ← firstAddress node cold.receiving
  let changeAddress ← firstAddress node cold.change
  let entry := fun (address path : String) => Json.arr #[Json.mkObj
    [("address", .str address), ("derivation_path", .str path), ("index", toJson (0 : Nat))]]
  let common := fun (sigtype : String) => [("wallet", Json.str "frozenkrill"),
    ("version", toJson (0 : Nat)), ("sigtype", .str sigtype), ("script_type", .str "segwit-native"),
    ("network", .str "regtest")]
  let key := (cold.key.splitOn "]").getLast!
  let single := dir / "singlesig.json"
  IO.FS.writeFile single (Json.mkObj (common "singlesig" ++ [
    ("master_fingerprint", .str ((cold.key.drop 1).toString.splitOn "/").head!),
    ("singlesig_xpub", .str key), ("singlesig_derivation_path", .str "84'/1'/0'"),
    ("multisig_xpub", .str key), ("multisig_derivation_path", .str "84'/1'/0'"),
    ("multisig_receiving_output_descriptor_key", .str s!"{cold.key}/0/*"),
    ("multisig_change_output_descriptor_key", .str s!"{cold.key}/1/*"),
    ("singlesig_receiving_output_descriptor", .str cold.receiving),
    ("singlesig_change_output_descriptor", .str cold.change),
    ("receiving_addresses", entry receivingAddress "84'/1'/0'/0/0"),
    ("change_addresses", entry changeAddress "84'/1'/0'/1/0")])).pretty
  let together := fun (branch : Nat) => s!"wsh(sortedmulti(2,{cold.key}/{branch}/*,{other.key}/{branch}/*))"
  let sharedReceiving ← firstAddress node (together 0)
  let sharedChange ← firstAddress node (together 1)
  let multi := dir / "multisig.json"
  IO.FS.writeFile multi (Json.mkObj (common "2-of-2" ++ [
    ("receiving_output_descriptor", .str (together 0)),
    ("change_output_descriptor", .str (together 1)),
    ("receiving_addresses", entry sharedReceiving "0/0"),
    ("change_addresses", entry sharedChange "1/0")])).pretty
  let list := fun (file : System.FilePath) (more : Array String) =>
    listing node "watch" (#["--wallet-file", file.toString] ++ more)
  -- The first call makes the watch-only wallet import the descriptors; nothing is paid yet.
  expectListing ctx "single-signature export, nothing paid yet"
    (← ctx.succeeds "list a single-signature export" (list single #[])) #[]
  expectListing ctx "multisignature export, nothing paid yet"
    (← ctx.succeeds "list a multisignature export" (list multi #[])) #[]
  let coins ← node.payTo #[(receivingAddress, 7000000), (changeAddress, 3000000),
    (sharedReceiving, 9000000), (sharedChange, 1000000)]
  node.mine
  expectListing ctx "single-signature export lists receiving then change"
    (← ctx.succeeds "list a paid single-signature export" (list single #[]))
    #[(coins[0]!, 1), (coins[1]!, 1)] (ordered := true)
  expectListing ctx "multisignature export lists receiving then change"
    (← ctx.succeeds "list a paid multisignature export" (list multi #[]))
    #[(coins[2]!, 1), (coins[3]!, 1)] (ordered := true)
  -- Both descriptors of this export are the receiving one, so Core gives its coin twice.
  let twice := dir / "twice.json"
  IO.FS.writeFile twice ((← IO.FS.readFile multi).replace (together 1) (together 0))
  expectListing ctx "a coin of both descriptors of an export is listed and counted once"
    (← ctx.succeeds "list an export with a shared address" (list twice #[])) #[(coins[2]!, 1)]
  let path := dir / "export-utxos.json"
  let r ← ctx.cyberkrill (list multi #["-o", path.toString])
  ctx.expect "-o with an export prints nothing" (r.exitCode == 0 && r.stdout.isEmpty) r.describe
  expectListing ctx "the file written by -o holds the export's coins"
    (← json "export listing file" (← IO.FS.readFile path)) #[(coins[2]!, 1), (coins[3]!, 1)]
  IO.FS.writeFile (dir / "other.json") (Json.mkObj [("wallet", .str "another")]).compress
  ctx.refuses "an export under another wallet name" (list (dir / "other.json") #[]) "invalidWallet"

/-- `onchain-list-utxos --descriptor`: the node imports the descriptor into a wallet without
private keys and lists what is paid to it. Only for a node with a user and password, since
`--descriptor` with `--bitcoin-dir` is refused. -/
def listDescriptors (ctx : Context) (node : Node) : IO Unit := do
  let cold ← makeCold node
  let both := s!"wpkh({cold.key}/<0;1>/*)"
  let info ← node.callJson none "getdescriptorinfo" #[both]
  let checked := s!"{both}#{← str info "checksum"}"
  let address ← node.call (some "miner") "getnewaddress"
  let single := s!"addr({address})"
  let list := fun (descriptor : String) => listing node "watch" #["--descriptor", descriptor]
  expectListing ctx "single-address descriptor, nothing paid yet"
    (← ctx.succeeds "list a single-address descriptor" (list single)) #[]
  expectListing ctx "two-branch descriptor, nothing paid yet"
    (← ctx.succeeds "list a two-branch descriptor" (list both)) #[]
  let coins ← node.payTo #[(← firstAddress node cold.receiving, 6000000),
    (← firstAddress node cold.change, 2000000), (address, 1000000)]
  node.mine
  expectListing ctx "single-address descriptor lists only its own coin"
    (← ctx.succeeds "list a paid single-address descriptor" (list single)) #[(coins[2]!, 1)]
  expectListing ctx "two-branch descriptor lists receiving then change"
    (← ctx.succeeds "list a paid two-branch descriptor with checksum" (list checked))
    #[(coins[0]!, 1), (coins[1]!, 1)] (ordered := true)
  expectListing ctx "descriptor lists the coin paid to it"
    (← ctx.succeeds "list a paid descriptor" (list cold.receiving)) #[(coins[0]!, 1)]
  ctx.refuses "two-branch descriptor with an invalid checksum"
    (list (both ++ "#invalid")) "rpcError"
  -- Core says why, with its code, on one line.
  let refused ← ctx.cyberkrill (list (both ++ "#invalid"))
  ctx.expect "an invalid checksum: Core's code and message on one line"
    (refused.stderr.startsWith "rpcError: Core rejected the request (code -5): " &&
      (refused.stderr.splitOn "checksum").length > 1 &&
      refused.stderr.endsWith "\n" && (refused.stderr.splitOn "\n").length == 2) refused.describe

/-- A wallet with private keys refuses to import the public descriptor of another one. The listing says
so, and no change goes to an address the wallet would never show. -/
def unwatchedDescriptors (ctx : Context) (node : Node) : IO Unit := do
  let cold ← walletDescriptors node "cold"
  let both := s!"wpkh({cold.key}/<0;1>/*)"
  let _ ← node.payTo #[(← firstAddress node cold.receiving, 4000000)]
  let own ← node.pay "spend" #[5000000]
  node.mine
  let args := listing node "spend" #["--descriptor", both]
  expectListing ctx "coins of a descriptor the wallet did not import are missing"
    (← ctx.succeeds "list a descriptor the wallet refuses" args (warning := "descriptorNotImported")) #[]
  let r ← ctx.cyberkrill args
  ctx.expect "the warning gives Core's reason" ((r.stderr.splitOn "(code -4): Cannot import").length == 2) r.stderr
  let before := (← node.served).size
  let r ← ctx.cyberkrill (#["onchain-create-funded-psbt"] ++ connect node "spend" ++ #["--network", "regtest",
    "--inputs", own[0]!.outpoint, "--inputs", both, "--fee-rate", "4sats",
    "--outputs", s!"{← node.call (some "miner") "getnewaddress"}:1000000sats"])
  let lines := r.stderr.splitOn "\n"
  ctx.expect "change to an address the wallet does not watch is refused before funding"
    (r.exitCode == 1 && r.stdout.isEmpty && lines.length == 3 && warns (lines[0]! ++ "\n") "descriptorNotImported" &&
      lines[1]!.startsWith "changeNotWatched: " &&
      !((← node.served).extract before).contains "walletcreatefundedpsbt") r.describe

/-- The binary's own decoder and Core's agree on what a PSBT spends and pays. Returns the
inputs as outpoints and the outputs as address and satoshis, both in transaction order. -/
def decoded (ctx : Context) (node : Node) (name psbt : String) (bare : Bool := false) :
    IO (Array String × Array (String × Nat)) := do
  let ours ← ctx.succeeds s!"{name}: onchain-decode-psbt"
    #["onchain-decode-psbt", "--network", "regtest", psbt]
  let tx ← field (← node.callJson none "decodepsbt" #[psbt]) "tx"
  let vin ← items tx "vin"
  let decodedInputs ← items ours "inputs"
  let sequences ← vin.mapM (nat · "sequence")
  ctx.expect s!"{name}: Core preserved locktime zero and both decoders agree on sequences"
    ((← nat tx "locktime") == 0 && (← nat ours "locktime") == 0 &&
      (← decodedInputs.mapM (nat · "sequence")) == sequences)
    s!"{ours.compress}\n{tx.compress}"
  if bare then
    ctx.expect s!"{name}: createpsbt used final sequences and the bare PSBT has no decoded fee"
      (sequences.all (· == 0xffffffff) && (← field ours "fee").isNull)
      s!"{ours.compress}\n{tx.compress}"
  let mut inputs := #[]
  for input in vin do
    inputs := inputs.push s!"{← str input "txid"}:{← nat input "vout"}"
  let mut outputs := #[]
  for output in ← items tx "vout" do
    outputs := outputs.push
      (← str (← field output "scriptPubKey") "address", ← sats (← field output "value"))
  let mut ourInputs := #[]
  for input in decodedInputs do
    ourInputs := ourInputs.push s!"{← str input "txid"}:{← nat input "vout"}"
  let mut ourOutputs := #[]
  for output in ← items ours "outputs" do
    ourOutputs := ourOutputs.push (← str output "address", ← nat output "value_sats")
  ctx.expect s!"{name}: the decoder agrees with Core's decodepsbt"
    (ourInputs == inputs && ourOutputs == outputs &&
      (← nat ours "input_count") == inputs.size && (← nat ours "output_count") == outputs.size &&
      (← nat ours "total_output_value") == outputs.foldl (fun sum output => sum + output.2) 0 &&
      (← str ours "network") == "regtest")
    s!"{ours.compress}\n{tx.compress}"
  return (inputs, outputs)

/-- A fee at `rate` satoshis per virtual byte for the size Core measured. Shorter signatures
can leave a few virtual bytes of room in the prediction, especially in legacy scripts. -/
def feeFits (fee rate : Nat) (sent : Sent) (extraVbytes : Nat := 0) : Bool :=
  rate * sent.vsize ≤ fee && fee ≤ rate * (sent.vsize + sent.inputs.size + extraVbytes)

def psbtCommand (node : Node) (command : String) (more : Array String) : Array String :=
  #[command] ++ connect node "spend" ++ #["--network", "regtest"] ++ more

/-- The server quotes no rate below `floor`, in sat/vB. -/
private def withAugur (args : Array String) (test : String → IO Unit) (floor : String := "2") : IO Unit :=
  IO.FS.withTempDir fun dir => do
    -- Port zero lets the OS bind an available port without a probe-and-bind race.
    -- The parent-death signal also reaches the watchdog when the suite cannot run its cleanup.
    let child ← IO.Process.spawn {
      cmd := "setpriv", args := #["--pdeathsig", "TERM", "timeout", "--kill-after=5s", "600s",
        "bitcoin-augur-server",
        "--host", "127.0.0.1", "--port", "0", "--interval-secs", "1", "--min-fee-rate", floor,
        "--data-dir", dir.toString, "--log-filter", "bitcoin_augur_server::server=info"] ++ args
      cwd := some dir, stdin := .null, stdout := .null, stderr := .piped
      env := #[("NO_COLOR", some "1")] }
    try
      for _ in [:30] do
        let line ← child.stderr.getLine
        if line.isEmpty then break
        if let [_, url] := line.splitOn "HTTP server listening on " then
          let url := url.trimAscii.toString
          unless url.startsWith "http://127.0.0.1:" do fail "Augur bind" line
          test url
          return
      fail "Augur bind" "Server did not announce a loopback address"
    finally
      try child.kill catch _ => pure ()
      discard child.wait

private def augurFlags (url : String) : Array String :=
  #["--augur-url", url ++ "/", "--augur-blocks=6", "--augur-confidence", "0.80"]

private def augurEstimate (url : String) : Array String :=
  #["onchain-estimate-fee", "--network", "regtest"] ++ augurFlags url

private def waitAugur (url : String) : IO Json := do
  let deadline := (← IO.monoMsNow) + 360000
  repeat
    let answer ← run "curl" #["--noproxy", "*", "--max-time", "30", "--fail", "--silent",
      url ++ "/fees/target/6"] 35
    if answer.exitCode == 0 then
      let body ← json "Augur target" answer.stdout
      if let .ok rate := do
        if (body.getObjVal? "stale").toOption.any (· != Json.bool false) then
          throw "Augur estimates are stale"
        let estimates ← body.getObjVal? "estimates"
        let target ← estimates.getObjVal? "6"
        let probabilities ← target.getObjVal? "probabilities"
        let confidence ← probabilities.getObjVal? "0.80"
        confidence.getObjVal? "fee_rate"
      then return rate
    if (← IO.monoMsNow) ≥ deadline then fail "Augur quote" "No fresh rate for target 6 at 0.80 within 360 seconds"
    IO.sleep 250

/-- Give Core what it needs for an estimate of its own, 10 sat/vB for a target of 6 blocks: transactions
at that rate, each without an unconfirmed parent, in as many blocks as Core wants to have seen. -/
private def teachFees (node : Node) : IO Unit := do
  for _ in [:16] do
    for _ in [:2] do
      let address ← node.call (some "miner") "getnewaddress"
      let _ ← node.call (some "miner") "-named" #["sendtoaddress", s!"address={address}", "amount=1",
        "fee_rate=10"]
    node.mine

/-- The limit on a quote, with quotes just above 10 sat/vB while Core has no estimate, the same quotes
once it has one, and quotes above 5 times that; and the two warnings. -/
private def augurLimits (ctx : Context) (node : Node) (rpc : Array String) : IO Unit := IO.FS.withTempDir fun dir => do
  let coins ← node.pay "spend" #[20000000, 30000000]
  node.mine
  let destination ← node.call (some "miner") "getnewaddress"
  let funded := psbtCommand node "onchain-create-funded-psbt"
    #["--inputs", coins[0]!.outpoint, "--outputs", s!"{destination}:10000000sats"]
  let moving := #["--network", "regtest", "--inputs", coins[1]!.outpoint, "--destination", destination]
  let move := #["onchain-move-utxos"] ++ connect node "spend" ++ moving
  let limited := #["onchain-move-utxos", "--rpc-url", node.url "spend"] ++ limitedUser ++ moving
  let output := dir / "report.json"
  let raw := dir / "out.psbt"
  let outputFlags := #["-o", output.toString, "--psbt-output", raw.toString]
  IO.FS.writeFile output "keep report"
  IO.FS.writeFile raw "keep PSBT"
  let refuses := fun (name : String) (args : Array String) (reason : String) => do
    let before := (← node.served).size
    let r ← ctx.cyberkrill (args ++ outputFlags)
    ctx.expect s!"{name}: refused, with no PSBT made and both files left alone"
      (r.exitCode == 1 && r.stdout.isEmpty && r.stderr.startsWith "augurFeeLimit: " &&
        (r.stderr.splitOn reason).length == 2 && (r.stderr.splitOn "--allow-high-fee").length == 2 &&
        (← IO.FS.readFile output) == "keep report" && (← IO.FS.readFile raw) == "keep PSBT" &&
        ((← node.served).extract before).all
          (fun method => method != "createpsbt" && method != "walletcreatefundedpsbt")) r.describe
  withAugur rpc (floor := "0.05") fun url => do
    let _ ← waitAugur url
    let before := (← node.served).size
    for (name, command) in [("funded PSBT", funded), ("move", move)] do
      let _ ← ctx.succeeds s!"{name} below what the node's mempool takes" (command ++ augurFlags url)
        (warning := "belowMempoolMinimum")
    ctx.expect "a quote up to 10 sat/vB is used without an estimate from Core"
      (!((← node.served).extract before).contains "estimatesmartfee")
    let _ ← ctx.succeeds "a node that does not allow getmempoolinfo" (limited ++ augurFlags url)
  withAugur rpc (floor := "11") fun url => do
    let _ ← waitAugur url
    let commands := [("funded PSBT", funded), ("move", move)]
    for (name, command) in commands do
      refuses s!"{name} above 10 sat/vB without an estimate from Core" (command ++ augurFlags url)
        "Insufficient data or no feerate found"
      let _ ← ctx.succeeds s!"{name} with --allow-high-fee" (command ++ augurFlags url ++ #["--allow-high-fee"])
    refuses "a node that does not allow estimatesmartfee" (limited ++ augurFlags url) "HTTP 403"
    teachFees node
    let _ ← waitAugur url
    for (name, command) in commands do
      let _ ← ctx.succeeds s!"{name} above 10 sat/vB within 5 times Core's estimate" (command ++ augurFlags url)
  withAugur rpc (floor := "201") fun url => do
    let _ ← waitAugur url
    let _ ← ctx.succeeds "an estimate above 200 sat/vB" (augurEstimate url) (warning := "augurHighFee")
    let known ← node.callJson none "estimatesmartfee" #["6", "conservative"]
    let estimate := (Json.num ⟨← sats (← field known "feerate"), 3⟩).compress
    for (name, command) in [("funded PSBT", funded), ("move", move)] do
      refuses s!"{name} above 5 times Core's estimate" (command ++ augurFlags url) s!"estimate of {estimate} sat/vB"

def augurFees (ctx : Context) : IO Unit := withNode .cookie fun node => do
  let rpc := #[ "--rpc-url", s!"http://127.0.0.1:{node.port}",
    "--rpc-cookie-file", ((System.FilePath.mk node.cookieDir) / ".cookie").toString ]
  IO.FS.withTempDir fun dir => do
    let output := dir / "report.json"
    let raw := dir / "out.psbt"
    IO.FS.writeFile output "keep report"
    IO.FS.writeFile raw "keep PSBT"
    withAugur rpc fun url => do
      ctx.expect "Core starts in initial block download"
        (← bool (← node.callJson none "getblockchaininfo") "initialblockdownload")
      let health ← run "curl" #["--noproxy", "*", "--max-time", "30", "--silent", "--output",
        "/dev/null", "--write-out", "%{http_code}", url ++ "/health"] 35
      ctx.expect "Augur health returns HTTP 503 during initial block download"
        (health.exitCode == 0 && health.stdout == "503") health.describe
      let result ← ctx.cyberkrill (augurEstimate url ++ #["-o", output.toString])
      -- This server's target endpoint returns an empty stale estimate while
      -- its health endpoint is unavailable.
      ctx.expect "Augur refuses the stale target response during initial block download"
        (result.exitCode == 1 && result.stdout.isEmpty && result.stderr.startsWith "augurStale:" &&
          (← IO.FS.readFile output) == "keep report") result.describe
      node.prepare
      let coins ← node.pay "spend" #[20000000, 30000000]
      node.mine
      let _ ← node.pay "spend" #[10000000]
      let destination ← node.call (some "miner") "getnewaddress"
      let funded := psbtCommand node "onchain-create-funded-psbt"
        #["--inputs", coins[0]!.outpoint, "--outputs", s!"{destination}:10000000sats"]
      let move := psbtCommand node "onchain-move-utxos"
        #["--inputs", coins[1]!.outpoint, "--destination", destination]
      let serverRate ← waitAugur url
      let quote ← ctx.succeeds "Augur standalone estimate" (augurEstimate url)
      let original ← str quote "server_fee_rate_sat_vb"
      ctx.expect "Augur standalone reports the rate for the requested target and confidence"
        ((Json.parse original).toOption == some serverRate && (← nat quote "blocks") == 6 &&
          (← str quote "confidence") == "0.80" && (← str quote "network") == "regtest" &&
          !(← str quote "mempool_update_time").isEmpty) quote.compress
      for (name, command) in [("funded", funded), ("move", move)] do
        ctx.refuses s!"{name} PSBT that cannot be written" (command ++ augurFlags url ++
          #["-o", output.toString, "--psbt-output", "/dev/full"]) "outputFailure"
      let results ← [("Augur funded PSBT", funded), ("Augur move", move)].mapM fun (name, command) =>
        ctx.succeeds name (command ++ augurFlags url)
      for result in results do
        let used ← field result "augur_quote"
        let rounded ← field used "fee_rate_sat_vb"
        let .num rate := rounded | fail "Augur rounded rate" rounded.compress
        let .num server := serverRate | fail "Augur server rate" serverRate.compress
        let msat := rate.mantissa.toNat * 1000 / 10 ^ rate.exponent
        let scaled := server.mantissa.toNat * 1000
        let denom := 10 ^ server.exponent
        let sent ← node.signAndMine "spend" (← str result "psbt")
        ctx.expect "Core mined the PSBT at the quoted rate, within signature size and satoshi rounding"
          ((← str used "server_fee_rate_sat_vb") == original &&
            scaled ≤ msat * denom && msat * denom < scaled + denom &&
            (← nat result "fee_sats") == sent.fee &&
            msat * sent.vsize ≤ 1000 * (sent.fee + 1) &&
            1000 * sent.fee ≤ msat * (sent.vsize + sent.inputs.size) + 1000) result.compress
      withAugur #["--test-mode"] fun fake => do
        let _ ← waitAugur fake
        let outputFlags := #["-o", output.toString, "--psbt-output", raw.toString]
        let before ← node.served
        ctx.refuses "test-mode network is refused" (augurEstimate fake ++ #["-o", output.toString]) "augurNetwork"
        ctx.refuses "funded PSBT refuses test-mode network" (funded ++ augurFlags fake ++ outputFlags) "augurNetwork"
        ctx.refuses "move refuses test-mode network" (move ++ augurFlags fake ++ outputFlags) "augurNetwork"
        ctx.expect "Augur refusals preserve both files and stop before PSBT creation"
          ((← IO.FS.readFile output) == "keep report" && (← IO.FS.readFile raw) == "keep PSBT" &&
            ((← node.served).extract before.size).all
              (fun method => method != "createpsbt" && method != "walletcreatefundedpsbt"))
        ctx.refuses "malformed input precedes Augur lookup"
          (psbtCommand node "onchain-move-utxos" #["--inputs", "broken", "--destination", destination] ++
            augurFlags fake ++ outputFlags) "invalidInput"
        ctx.refuses "a zero maximum precedes Augur lookup"
          (move ++ #["--max-amount", "0sat"] ++ augurFlags fake ++ outputFlags) "emptySelection"
      ctx.refuses "Core authentication fails before a quote"
        (#["onchain-move-utxos", "--rpc-url", node.url "spend", "--network", "regtest",
          "--inputs", coins[1]!.outpoint, "--destination", destination] ++ augurFlags url ++
          #["-o", output.toString, "--psbt-output", raw.toString]) "rpcHttp"
      ctx.refuses "Core refuses to fund a PSBT at a quoted rate"
        (psbtCommand node "onchain-create-funded-psbt" #["--inputs", coins[1]!.outpoint, "--outputs",
          s!"{destination}:2000000000sats"] ++ augurFlags url ++
          #["-o", output.toString, "--psbt-output", raw.toString]) "rpcError"
      ctx.expect "A failure before or after the quote leaves both files alone"
        ((← IO.FS.readFile output) == "keep report" && (← IO.FS.readFile raw) == "keep PSBT")
  augurLimits ctx node rpc

/-- Core mined the PSBT; it spent these inputs, paid these outputs and left this fee. -/
def expectMined (ctx : Context) (node : Node) (name psbt : String) (inputs : Array String)
    (outputs : Array (String × Nat)) (fee : Nat) (wallet : String := "spend") : IO Sent := do
  let sent ← node.signAndMine wallet psbt
  ctx.expect s!"{name}: Core signed, accepted and mined it, fee {fee} sat"
    (sent.inputs == inputs && sent.outputs.map (fun coin => (coin.address, coin.sats)) == outputs &&
      sent.fee == fee)
    s!"inputs {sent.inputs}, outputs {repr sent.outputs}, fee {sent.fee}, vsize {sent.vsize}"
  return sent

/-- `onchain-create-psbt`: the fee is the one the PSBT pays, from what the node says each input is
worth, whether or not it is still unspent; the two output files; Core's verdict on the
transactions; and the refusals that write no PSBT. -/
def createPsbt (ctx : Context) (node : Node) : IO Unit := IO.FS.withTempDir fun dir => do
  let coins ← node.pay "spend" #[100000000, 80000000]
  node.mine
  let destination ← node.call (some "miner") "getnewaddress"
  let change ← node.call (some "spend") "getnewaddress"
  let outputs := fun (rest : Nat) => #["--outputs", s!"{destination}:0.4btc,{change}:{rest}sats"]
  let create := fun (coin : Coin) (rest : Nat) (more : Array String) =>
    psbtCommand node "onchain-create-psbt" (#["--inputs", coin.outpoint] ++ outputs rest ++ more)
  let (json, raw) := (dir / "psbt.json", dir / "psbt.base64")
  let files := #["-o", json.toString, "--psbt-output", raw.toString]
  -- The addresses are regtest's. Read as mainnet's, which is the default, they name no script.
  IO.FS.writeFile json "old report"
  IO.FS.writeFile raw "old PSBT"
  ctx.refuses "create-psbt for another network"
    (#["onchain-create-psbt"] ++ connect node "spend" ++ #["--inputs", coins[0]!.outpoint] ++
      outputs 59999000 ++ files) "psbtRequestMismatch"
  ctx.expect "a refused create-psbt preserves its two output files"
    ((← IO.FS.readFile raw) == "old PSBT" && (← IO.FS.readFile json) == "old report")
  ctx.refuses "create-psbt with an input given twice"
    (create coins[0]! 159998000 #["--inputs", coins[0]!.outpoint]) "duplicateInput"
  let before := (← node.served).size
  ctx.refuses "create-psbt with a recipient given twice" (psbtCommand node "onchain-create-psbt"
    #["--inputs", coins[0]!.outpoint, "--outputs",
      s!"{destination}:0.01btc,{destination}:0.01btc"]) "duplicateOutput"
  ctx.expect "a repeated recipient asks the node nothing" ((← node.served).size == before)
  ctx.refuses "create-psbt with outputs above the input" (create coins[0]! 60000001 #[])
    "insufficientFunds"
  -- One input and two outputs are predicted at 141 virtual bytes.
  ctx.refuses "create-psbt above 10000 sat/vB" (create coins[0]! 58589999 #[]) "feeTooHigh"
  let costly ← ctx.succeeds "create-psbt --allow-high-fee" (create coins[0]! 58589999 #["--allow-high-fee"])
  ctx.expect "create-psbt --allow-high-fee reports the high fee" ((← nat costly "fee_sats") == 1410001)
    costly.compress
  -- The fee is whatever the outputs leave: here 1000 sat, found from the unspent output.
  let before := (← node.served).size
  let plain ← ctx.succeeds "create-psbt" (create coins[0]! 59999000 #[])
  ctx.expect "create-psbt reports the fee its PSBT pays and no change position"
    ((← nat plain "fee_sats") == 1000 && (← field plain "change_position").isNull &&
      (← node.served).extract before == #["createpsbt", "gettxout"]) plain.compress
  let (inputs, outputs) ← decoded ctx node "create-psbt" (← str plain "psbt") (bare := true)
  ctx.expect "create-psbt spends the input and pays both outputs"
    (inputs == #[coins[0]!.outpoint] &&
      outputs.contains (destination, 40000000) && outputs.contains (change, 59999000) &&
      outputs.size == 2) s!"{inputs} {outputs}"
  let _ ← expectMined ctx node "create-psbt" (← str plain "psbt") inputs outputs 1000
  -- That input is now spent, so its value comes from the transaction that made it.
  node.indexed
  let before := (← node.served).size
  let again ← ctx.succeeds "create-psbt from a spent input" (create coins[0]! 59998000 #[])
  ctx.expect "create-psbt finds a spent input's value in its transaction"
    ((← nat again "fee_sats") == 2000 &&
      (← node.served).extract before == #["createpsbt", "gettxout", "getrawtransaction"]) again.compress
  -- --fee-rate changes nothing: the fee reported is still the 1500 sat the outputs leave, and a warning
  -- says so.
  let r ← ctx.cyberkrill (create coins[1]! 39998500 (#["--fee-rate", "2sats"] ++ files))
  ctx.expect "create-psbt -o and --psbt-output print nothing but the warning about --fee-rate"
    (r.exitCode == 0 && r.stdout.isEmpty && warns r.stderr "feeRateIgnored" &&
      (r.stderr.splitOn "1500 sat, about 10.638 sat/vB at 141 vB if every input is P2WPKH").length == 2) r.describe
  let written ← Suite.json "create-psbt output file" (← IO.FS.readFile json)
  let psbt ← str written "psbt"
  ctx.expect "create-psbt files hold the JSON and the bare PSBT"
    ((← IO.FS.readFile raw) == psbt && (← nat written "fee_sats") == 1500) written.compress
  let (inputs, outputs) ← decoded ctx node "create-psbt --fee-rate" psbt (bare := true)
  let _ ← expectMined ctx node "create-psbt --fee-rate" psbt inputs outputs 1500

/-- `onchain-create-funded-psbt`: Core adds the change. The fee and the change position the
binary reports are the ones in Core's PSBT, at the rate asked for. -/
def createFundedPsbt (ctx : Context) (node : Node) : IO Unit := do
  let coins ← node.pay "spend" #[50000000, 30000000, 20000000]
  node.mine
  let destination ← node.call (some "miner") "getnewaddress"
  let funded := fun (coin : Coin) (amount : Nat) (more : Array String) =>
    psbtCommand node "onchain-create-funded-psbt"
      (#["--inputs", coin.outpoint, "--outputs", s!"{destination}:{amount}sats"] ++ more)
  for (name, coin, flags, rate) in [
      ("create-funded-psbt --fee-rate", coins[0]!, #["--fee-rate", "5sats"], 5),
      -- A regtest node has no fee estimates, so a confirmation target gives its fallback fee,
      -- 0.0001 BTC per 1000 virtual bytes.
      ("create-funded-psbt --conf-target", coins[1]!,
        #["--conf-target", "6", "--estimate-mode", "economical"], 10)] do
    let result ← ctx.succeeds name (funded coin 10000000 flags)
    let psbt ← str result "psbt"
    let fee ← nat result "fee_sats"
    let position ← int result "change_position"
    let (inputs, outputs) ← decoded ctx node name psbt
    let core ← node.callJson none "decodepsbt" #[psbt]
    let some (changeAddress, changeValue) := outputs[position.toNat]? | fail s!"{name}: change position" result.compress
    let info ← node.callJson (some "spend") "getaddressinfo" #[changeAddress]
    ctx.expect s!"{name}: change position, change and fee are Core's"
      (position ≥ 0 && inputs == #[coin.outpoint] && outputs.size == 2 &&
        outputs.contains (destination, 10000000) && changeAddress != destination &&
        changeValue + 10000000 + fee == coin.sats && (← sats (← field core "fee")) == fee &&
        (← bool info "ismine") && (← bool info "ischange"))
      s!"{result.compress}\n{outputs}\n{info.compress}"
    let sent ← expectMined ctx node name psbt inputs outputs fee
    ctx.expect s!"{name}: the fee is {rate} sat per virtual byte"
      (feeFits fee rate sent) s!"fee {fee}, vsize {sent.vsize}"
  -- Paying all but 700 sat leaves less than any change output is worth, so Core adds none
  -- and reports position -1.
  let coin := coins[2]!
  let result ← ctx.succeeds "create-funded-psbt without change"
    (funded coin (coin.sats - 700) #["--fee-rate", "5sats"])
  let (inputs, outputs) ← decoded ctx node "create-funded-psbt without change" (← str result "psbt")
  ctx.expect "create-funded-psbt without change: position -1 and the whole remainder as fee"
    ((← int result "change_position") == -1 && (← nat result "fee_sats") == 700 &&
      inputs == #[coin.outpoint] && outputs == #[(destination, coin.sats - 700)]) result.compress
  let _ ← expectMined ctx node "create-funded-psbt without change" (← str result "psbt") inputs outputs 700
  -- Core funds at any rate under its wallet's own limit; the command refuses above 10000 sat/vB.
  let spare ← node.pay "spend" #[20000000]
  node.mine
  ctx.refuses "create-funded-psbt above 10000 sat/vB"
    (funded spare[0]! 10000000 #["--fee-rate", "20000sats"]) "feeTooHigh"
  let costly ← ctx.succeeds "create-funded-psbt --allow-high-fee"
    (funded spare[0]! 10000000 #["--fee-rate", "20000sats", "--allow-high-fee"])
  ctx.expect "create-funded-psbt --allow-high-fee reports Core's fee"
    ((← nat costly "fee_sats") ≥ 20000 * 110) costly.compress
  ctx.refuses "create-funded-psbt for another network"
    (#["onchain-create-funded-psbt"] ++ connect node "spend" ++ #["--inputs", spare[0]!.outpoint,
      "--outputs", s!"{destination}:10000000sats", "--fee-rate", "5sats"]) "psbtRequestMismatch"

/-- `onchain-create-funded-psbt` with a two-branch descriptor as its input: every coin of the
descriptor is spent, and the change goes to the first change address that never received. -/
def fundFromDescriptor (ctx : Context) (node : Node) : IO Unit := do
  let coins ← node.pay "spend" #[40000000, 20000000]
  node.mine
  let wallet ← walletDescriptors node "spend"
  let destination ← node.call (some "miner") "getnewaddress"
  let name := "create-funded-psbt from a descriptor"
  -- A wallet with private keys refuses its own public descriptor too. It watches the addresses already, so
  -- there is no warning, although a new wallet's change branch ends at index 999.
  let result ← ctx.succeeds name (psbtCommand node "onchain-create-funded-psbt"
    #["--inputs", s!"wpkh({wallet.key}/<0;1>/*)", "--outputs", s!"{destination}:10000000sats",
      "--fee-rate", "4sats"])
  let psbt ← str result "psbt"
  let fee ← nat result "fee_sats"
  let position ← int result "change_position"
  let (inputs, outputs) ← decoded ctx node name psbt
  let some (changeAddress, changeValue) := outputs[position.toNat]? | fail s!"{name}: change position" result.compress
  let info ← node.callJson (some "spend") "getaddressinfo" #[changeAddress]
  let received ← node.callJson (some "spend") "getreceivedbyaddress" #[changeAddress, "0"]
  ctx.expect s!"{name}: spends both coins, change to an unused change address"
    (position ≥ 0 && inputs.size == 2 && coins.all (inputs.contains ·.outpoint) &&
      outputs.size == 2 && outputs.contains (destination, 10000000) &&
      changeValue + 10000000 + fee == 60000000 &&
      changeAddress == (← firstAddress node wallet.change) &&
      (← bool info "ismine") && (← sats received) == 0)
    s!"{result.compress}\n{inputs}\n{outputs}\n{info.compress}"
  let sent ← expectMined ctx node name psbt inputs outputs fee
  ctx.expect s!"{name}: the fee is 4 sat per virtual byte" (feeFits fee 4 sent)
    s!"fee {fee}, vsize {sent.vsize}"
  -- Without `*` a branch is one address, and change goes there although it has received before.
  let (receive, change) := (s!"wpkh({wallet.key}/0/7)", s!"wpkh({wallet.key}/1/7)")
  let single := fun descriptor => do
    let info ← node.callJson none "getdescriptorinfo" #[descriptor]
    let derived ← node.callJson none "deriveaddresses" #[← str info "descriptor"]
    IO.ofExcept (derived.getArrVal? 0 >>= Json.getStr?)
  let _ ← node.payTo #[(← single receive, 3000000), (← single change, 3000000)]
  node.mine
  let result ← ctx.succeeds "create-funded-psbt from two single addresses"
    (psbtCommand node "onchain-create-funded-psbt" #["--inputs", s!"wpkh({wallet.key}/<0;1>/7)",
      "--outputs", s!"{destination}:1000000sats", "--fee-rate", "4sats"])
  let (inputs, outputs) ← decoded ctx node "create-funded-psbt from two single addresses" (← str result "psbt")
  ctx.expect "the change of a descriptor without a range goes to its one change address"
    (inputs.size == 2 && (outputs[(← int result "change_position").toNat]?.map (·.1)) == some (← single change))
    s!"{result.compress}\n{outputs}"

/-- Multipath descriptors of a 2-of-2 multisig, watched through a wallet without private keys and
signed by `shared`, which holds both. Change goes to the second path of every key, and every
command looks at the same 1001 addresses of a branch. -/
def multisigDescriptors (ctx : Context) (node : Node) : IO Unit := do
  let _ ← node.call none "-named" #["createwallet", "wallet_name=shared", "blank=true"]
  let sink ← node.call (some "miner") "getnewaddress"
  let watched := ((← walletDescriptors node "spend").key, (← walletDescriptors node "cold").key)
  let secret := (← signingKey node "spend", ← signingKey node "cold")
  let multi := fun (keys : String × String) (first second : String) =>
    s!"wsh(sortedmulti(2,{keys.1}/{first}/*,{keys.2}/{second}/*))"
  let holds := fun (first second : String) =>
    importInto ctx node "shared" (multi secret first second) [("range", toJson #[0, 200])]
  let watch := fun (command : String) (more : Array String) =>
    #[command] ++ connect node "watch" ++ #["--network", "regtest"] ++ more
  let list := fun (descriptor : String) =>
    ctx.succeeds s!"list {descriptor.length} characters of multisig" (listing node "watch" #["--descriptor", descriptor])
  let fund := fun (descriptor : String) => watch "onchain-create-funded-psbt"
    #["--inputs", descriptor, "--outputs", s!"{sink}:10000000sats", "--fee-rate", "4sats"]
  let move := fun (name descriptor destination : String) (coins : Array Coin) => do
    let result ← ctx.succeeds name
      (watch "onchain-move-utxos" #["--inputs", descriptor, "--destination", destination, "--fee-rate", "3sats"])
    let (psbt, fee) := (← str result "psbt", ← nat result "fee_sats")
    let (inputs, outputs) ← decoded ctx node name psbt (bare := true)
    ctx.expect s!"{name}: every coin moved" (inputs.size == coins.size &&
      coins.all (inputs.contains ·.outpoint) && outputs.map (·.1) == #[destination]) s!"{inputs} {outputs}"
    return (← expectMined ctx node name psbt inputs outputs fee "shared").outputs
  for (second, receive, change) in [("<0;1>", "0", "1"), ("<2;3>", "2", "3")] do
    let name := s!"2-of-2 with <0;1> and {second}"
    let both := multi watched "<0;1>" second
    let _ ← holds "0" receive
    let _ ← holds "1" change
    expectListing ctx s!"{name}: nothing paid yet" (← list both) #[]
    let coins ← node.payTo #[(← firstAddress node (multi watched "0" receive), 30000000)]
    node.mine
    let result ← ctx.succeeds name (fund both)
    let (psbt, fee) := (← str result "psbt", ← nat result "fee_sats")
    let (inputs, outputs) ← decoded ctx node name psbt
    ctx.expect s!"{name}: change goes to the second path of both keys"
      (inputs == coins.map (·.outpoint) && (outputs[(← int result "change_position").toNat]?.map (·.1)) ==
        some (← firstAddress node (multi watched "1" change))) s!"{result.compress}\n{outputs}"
    let sent ← expectMined ctx node name psbt inputs outputs fee "shared"
    let kept := sent.outputs.filter (·.address != sink)
    expectListing ctx s!"{name}: its change is listed" (← list both) (kept.map (·, 1))
    let far ← node.payTo #[(← addressAt node (multi watched "0" receive) 150, 5000000)]
    node.mine
    expectListing ctx s!"{name}: the coin at index 150 is listed" (← list both)
      (far.map (·, 1) ++ kept.map (·, 2))
    let _ ← move s!"{name}: move-utxos" both sink (far ++ kept)
  let (both, stray) := (multi watched "<0;1>" "<0;1>", multi watched "1" "0")
  -- Every change address has received: 1001 coins are listed, and no transaction is funded.
  let last := multi watched "1" "1"
  let info ← node.callJson none "getdescriptorinfo" #[last]
  let derived ← node.callJson none "deriveaddresses" #[← str info "descriptor", "[0,1000]"]
  let addresses ← IO.ofExcept (fromJson? derived : Except String (Array String))
  let coins ← node.payTo (addresses.map (·, 1000))
  node.mine
  let listed ← list both
  ctx.expect "1001 multisig coins are listed"
    ((← nat listed "total_count") == 1001 && (← nat listed "total_amount_sats") == 1001000) (toString coins.size)

  -- Twice as many in one reply take more than the 1 MiB that bounds most of Core's answers.
  let _ ← node.payTo (addresses.map (·, 1000))
  node.mine
  let together ← ctx.succeeds "list 1001 multisig addresses in one request"
    (listing node "watch" #["--addresses", String.intercalate "," addresses.toList])
  ctx.expect "a listunspent reply over 1 MiB is read" ((← nat together "total_count") == 2002) together.compress
  let before := (← node.served).size
  ctx.refuses "no unused change address" (fund both) "changeAddressUnavailable"
  ctx.expect "nothing is funded without a change address"
    (!((← node.served).extract before).contains "walletcreatefundedpsbt")
  -- `v1.0.0` to `v1.5.0` paid change to the second path of the first key and the first path of the
  -- other. It is found and moved home as docs/cli-usage.md says. The node's clock moves on by a day,
  -- because Core looks back two hours by itself when it imports a descriptor.
  let lost ← node.payTo #[(← firstAddress node stray, 8000000)]
  node.mine 1
  node.setClock ((← nat (← node.callJson none "getblockchaininfo") "time") + 86400)
  node.mine 11
  expectListing ctx "older change of v1.5.0 is not listed before a rescan" (← list stray) #[]
  let _ ← node.call (some "watch") "rescanblockchain"
  expectListing ctx "change of v1.5.0 is listed after a rescan" (← list stray) (lost.map (·, 12))
  let _ ← holds "1" "0"
  let home ← firstAddress node (multi watched "0" "0")
  let sent ← move "change of v1.5.0 moved home" stray home lost
  let listed ← ctx.succeeds "list the wallet again" (listing node "watch" #["--descriptor", both])
  ctx.expect "the change of v1.5.0 is back in the wallet"
    ((← (← items listed "utxos").mapM (str · "txid")).contains sent[0]!.txid) listed.compress

/-- `onchain-move-utxos`: distinct coins into one output, by rate and by absolute fee, and
largest first under `--max-amount`. The output is always the whole selection less the fee. -/
def moveUtxos (ctx : Context) (node : Node) : IO Unit := do
  let coins ← node.pay "spend" #[11000000, 7000000, 5000000, 9000000, 4000000, 10000000, 30000000, 20000000]
  let fresh := fun wallet kind => node.call (some wallet) "getnewaddress" #["", kind]
  let typed ← #["legacy", "p2sh-segwit", "bech32m", "legacy", "legacy", "bech32"].mapM (fresh "spend")
  let unknown ← fresh "miner" "p2sh-segwit"
  let key ← signingKey node "spend"
  let checked ← importInto ctx node "spend" s!"wsh(sortedmulti(2,{key}/0/101,{key}/0/102,{key}/0/103))"
  let derived ← node.callJson none "deriveaddresses" #[checked]
  let .ok #[.str multisig] := derived.getArr? | fail "move multisig" "expected one derived address"
  let examples ← node.payTo ((typed ++ #[multisig, unknown]).map (·, 1000000))
  node.mine
  let destination ← node.call (some "miner") "getnewaddress"
  let moveTo := fun (target : String) (inputs : Array Coin) (more : Array String) =>
    psbtCommand node "onchain-move-utxos"
      (inputs.flatMap (fun coin => #["--inputs", coin.outpoint]) ++ #["--destination", target] ++ more)
  let move := moveTo destination
  let movedTo := fun (target name : String) (given selected : Array Coin) (flags : Array String)
      (expectedFee : Option Nat) (warning : Option String) => do
    let result ← ctx.succeeds name (moveTo target given flags) warning
    let psbt ← str result "psbt"
    let fee ← nat result "fee_sats"
    let total := selected.foldl (fun sum coin => sum + coin.sats) 0
    let (inputs, outputs) ← decoded ctx node name psbt (bare := true)
    ctx.expect s!"{name}: one output of the selected total less the fee"
      (inputs == selected.map (·.outpoint) && outputs == #[(target, total - fee)] &&
        fee > 0 && fee < total && expectedFee.all (· == fee) &&
        (← nat result "selected_total_sats") == total && (← nat result "output_sats") == total - fee &&
        (← field result "change_position").isNull)
      s!"{result.compress}\n{inputs}\n{outputs}"
    expectMined ctx node name psbt inputs outputs fee
  let moved := movedTo destination
  let taprootDestination ← fresh "miner" "bech32m"
  let rates := #["--fee-rate", "3sats"]
  ctx.refuses "move-utxos above the Taproot fee ceiling"
    (move #[examples[2]!] #["--fee", "990001sats"]) "feeTooHigh"
  -- The destination is P2WPKH, whose dust limit is 294 sat.
  for (sats, warning) in [(293, some "outputBelowDust"), (294, none)] do
    let _ ← ctx.succeeds s!"move-utxos with an output of {sats} sat"
      (move #[examples[0]!] #["--fee", s!"{1000000 - sats}sats"]) warning
  -- The node's own log shows when the command asks the wallet for a script: with a rate, for a
  -- selected script hash, after every input is fetched and before the PSBT is built.
  let (legacy, nested, unknownCoin) := (examples[0]!, examples[1]!, examples[7]!)
  for (name, arguments, refused, expected) in [
      ("by rate, an unknown redeem script", move #[legacy, nested, unknownCoin] rates, true,
        #["getaddressinfo", "getaddressinfo"]),
      ("by rate, a known redeem script", move #[legacy, nested] rates, false, #["getaddressinfo", "createpsbt"]),
      ("by rate, an unselected unknown script",
        move #[unknownCoin, coins[0]!] (rates ++ #["--max-amount", "0.05btc"]), false, #["createpsbt"]),
      ("by total fee, an unknown redeem script", move #[unknownCoin] #["--fee", "500sats"], false, #["createpsbt"])] do
    let before := (← node.served).size
    let r ← ctx.cyberkrill arguments
    let calls := (← node.served).extract before
    let message := s!"unknownInputSize: Cannot predict the size of input {unknownCoin.outpoint}; give the total with --fee\n"
    ctx.expect s!"move-utxos {name}"
      (calls.filter (· != "getrawtransaction") == expected &&
        calls.takeWhile (· == "getrawtransaction") == calls.filter (· == "getrawtransaction") &&
        (if refused then r.exitCode == 1 && r.stdout.isEmpty && r.stderr == message else r.exitCode == 0))
      s!"{calls}\n{r.describe}"
  for (kind, inputs, target, legacySlack) in [
      ("P2PKH", #[examples[0]!], destination, 3),
      ("nested P2WPKH", #[examples[1]!], destination, 0),
      ("P2TR", #[examples[2]!], destination, 0),
      ("mixed legacy and SegWit", #[examples[3]!, examples[5]!], destination, 3),
      ("P2PKH to P2TR", #[examples[4]!], taprootDestination, 3),
      ("2-of-3 P2WSH", #[examples[6]!], destination, 0)] do
    let name := s!"move-utxos by rate, {kind}"
    let sent ← movedTo target name inputs inputs rates none none
    ctx.expect s!"{name}: fee fits Core's measured size" (feeFits sent.fee 3 sent legacySlack)
      s!"fee {sent.fee}, vsize {sent.vsize}"
  let byRate := coins.extract 0 3
  let sent ← moved "move-utxos --fee-rate" byRate byRate rates none none
  ctx.expect "move-utxos --fee-rate predicted the fee for the size Core measured"
    (feeFits sent.fee 3 sent) s!"fee {sent.fee}, vsize {sent.vsize}"
  let byFee := coins.extract 3 5
  let _ ← moved "move-utxos --fee" byFee byFee #["--fee", "1000sats"] (some 1000) none
  -- Given smallest first, a threshold of 0.4 BTC takes the 0.3 and the 0.2 BTC coins, largest
  -- first. The output is their whole 0.5 BTC less the fee: nothing above the threshold is
  -- left to the miner, and the third coin stays unspent.
  let (small, large, middle) := (coins[5]!, coins[6]!, coins[7]!)
  let sent ← moved "move-utxos --max-amount" #[small, large, middle] #[large, middle]
    #["--max-amount", "0.4btc", "--fee", "500sats"] (some 500) (some "maxAmountExceeded")
  let untouched ← node.call none "gettxout" #[small.txid, toString small.vout]
  ctx.expect "move-utxos --max-amount pays the whole selection and leaves the rest unspent"
    (sent.outputs.map (·.sats) == #[50000000 - 500] && !untouched.isEmpty) untouched
  -- The coin left unspent, given twice, is refused, not counted twice.
  ctx.refuses "move-utxos with an input given twice" (move #[small, small] #["--fee", "500sats"])
    "duplicateInput"
  -- One input and one output are predicted at 110 virtual bytes.
  ctx.refuses "move-utxos above 10000 sat/vB" (move #[small] #["--fee", "1100001sats"]) "feeTooHigh"
  let costly ← ctx.succeeds "move-utxos --allow-high-fee"
    (move #[small] #["--fee", "1100001sats", "--allow-high-fee"])
  ctx.expect "move-utxos --allow-high-fee reports the high fee" ((← nat costly "fee_sats") == 1100001)
    costly.compress
  ctx.refuses "move-utxos for another network"
    (#["onchain-move-utxos"] ++ connect node "spend" ++ #["--inputs", small.outpoint,
      "--destination", destination, "--fee", "500sats"]) "psbtRequestMismatch"

/-- A node without `txindex` answers for an unspent coin, confirmed or not, but not for a spent one. The
three commands that create a PSBT then work, and say that `--descriptor` does nothing there. -/
def withoutIndex (ctx : Context) (node : Node) : IO Unit := do
  let coins ← node.pay "spend" #[6000000, 5000000]
  node.mine
  let coins := coins.push (← node.pay "spend" #[4000000])[0]!
  let destination ← node.call (some "miner") "getnewaddress"
  let inputs := coins.flatMap fun coin => #["--inputs", coin.outpoint]
  let move := psbtCommand node "onchain-move-utxos" (inputs ++ #["--destination", destination, "--fee-rate", "3sats"])
  let before := (← node.served).size
  let moved ← ctx.succeeds "move-utxos without txindex" move
  let (spent, outputs) ← decoded ctx node "move-utxos without txindex" (← str moved "psbt") (bare := true)
  let (hex, verdict) ← node.sign "spend" (← str moved "psbt")
  let fee ← nat moved "fee_sats"
  ctx.expect "move-utxos without txindex moves unspent coins, with the fee Core sees"
    (((← node.served).extract before).take 6 == #["getrawtransaction", "gettxout", "getrawtransaction", "gettxout",
        "getrawtransaction", "createpsbt"] &&
      spent == coins.map (·.outpoint) && outputs == #[(destination, 15000000 - fee)] &&
      (← sats (← field (← field verdict "fees") "base")) == fee) s!"{moved.compress}\n{verdict.compress}"

  let pay := inputs ++ #["--outputs", s!"{destination}:14000000sats"]
  for args in [move, psbtCommand node "onchain-create-psbt" pay,
      psbtCommand node "onchain-create-funded-psbt" (pay ++ #["--fee-rate", "3sats"])] do
    let _ ← ctx.succeeds s!"{args[0]!} --descriptor" (args ++ #["--descriptor", s!"addr({destination})"])
      (warning := "descriptorIgnored")
  let _ ← node.call none "sendrawtransaction" #[hex]
  node.mine
  let before := (← node.served).size
  ctx.refuses "move-utxos of spent coins without txindex" move "rpcError"
  ctx.expect "a spent coin is looked up in both places"
    ((← node.served).extract before == #["getrawtransaction", "gettxout"])

/-- `onchain-check-signed` on what Core's wallet returns for each kind of coin, as PSBT and as final
hex: signatures of type ALL are accepted, any other type and any other transaction are refused. -/
def checkSigned (ctx : Context) (node : Node) : IO Unit := do
  let kinds := #["bech32", "bech32m", "legacy", "p2sh-segwit"]
  let addresses ← kinds.mapM fun kind => node.call (some "spend") "getnewaddress" #["", kind]
  let coins ← node.payTo (addresses.map (·, 1000000))
  node.mine
  let destination ← node.call (some "miner") "getnewaddress"
  let create := fun (coin : Coin) (amount : Nat) => do
    let made ← ctx.succeeds "check-signed: create-psbt" (psbtCommand node "onchain-create-psbt"
      #["--inputs", coin.outpoint, "--outputs", s!"{destination}:{amount}sats"])
    str made "psbt"
  let sign := fun (psbt hashType : String) (finalize : Bool) => do
    let signed ← node.callJson (some "spend") "walletprocesspsbt"
      #[psbt, "true", hashType, "true", toString finalize]
    str signed "psbt"
  let hex := fun (psbt : String) => do str (← node.callJson none "finalizepsbt" #[psbt]) "hex"
  for (kind, coin) in kinds.zip coins do
    let original ← create coin 999000
    let final ← sign original "ALL" true
    for (form, signed, status, fee) in [("partly signed PSBT", ← sign original "ALL" false, "partial", toJson 1000),
        ("final PSBT", final, "final", toJson 1000), ("final hex", ← hex final, "final", Json.null)] do
      let name := s!"check-signed: {kind}, {form}"
      let report ← ctx.succeeds name #["onchain-check-signed", original, signed]
      ctx.expect s!"{name}: one signature that covers all of it"
        ((← field report "inputs") == Json.arr #[Json.mkObj [("index", toJson 0), ("txid", .str coin.txid),
            ("vout", toJson coin.vout), ("status", .str status), ("signatures", toJson 1),
            ("unrecognized_final_data", .bool false)]] &&
          (← bool report "all_inputs_have_signatures") && !(← bool report "signatures_verified") &&
          (← field report "fee") == fee) report.compress
    for hashType in ["NONE", "SINGLE", "ALL|ANYONECANPAY"] do
      let final ← sign original hashType true
      for (form, signed) in [("partly signed PSBT", ← sign original hashType false), ("final PSBT", final),
          ("final hex", ← hex final)] do
        let r ← ctx.cyberkrill #["onchain-check-signed", original, signed]
        ctx.expect s!"check-signed: {kind}, {form} of type {hashType} refused"
          (r.exitCode == 1 && r.stdout.isEmpty && r.stderr.startsWith
            s!"signatureNotForAll: Input 0 has a signature of hash type {hashType} (") r.describe
    let other ← sign (← create coin 998000) "ALL" true
    for (form, signed) in [("PSBT", other), ("hex", ← hex other)] do
      let r ← ctx.cyberkrill #["onchain-check-signed", original, signed]
      ctx.expect s!"check-signed: {kind}, another transaction as {form} refused"
        (r.exitCode == 1 && r.stdout.isEmpty && r.stderr ==
          "signedTransactionChanged: Output 0 pays 998000 sat instead of 999000 sat\n") r.describe
    ctx.refuses s!"check-signed: {kind}, the original given twice"
      #["onchain-check-signed", original, original] "notSigned"

/-- What v1 does not route: `--wallet-file` on the PSBT commands, and `--descriptor` with
`--bitcoin-dir` on every Core command. Each is refused by name before any request. -/
def routeRefusals (ctx : Context) (node : Node) : IO Unit := do
  let address ← node.call (some "miner") "getnewaddress"
  let outpoint := String.ofList (List.replicate 64 '0') ++ ":0"
  let directory := #["--rpc-url", node.url "spend", "--bitcoin-dir", node.cookieDir]
  let descriptor := #["--descriptor", s!"addr({address})"]
  ctx.refuses "list-utxos --descriptor --bitcoin-dir"
    (#["onchain-list-utxos"] ++ directory ++ descriptor) "unsupportedBackend"
  for (command, arguments) in [
      ("onchain-create-psbt", #["--inputs", outpoint, "--outputs", s!"{address}:1000sats"]),
      ("onchain-create-funded-psbt", #["--inputs", outpoint, "--outputs", s!"{address}:1000sats"]),
      ("onchain-move-utxos", #["--inputs", outpoint, "--destination", address, "--fee", "500sats"])] do
    ctx.refuses s!"{command} --wallet-file"
      (#[command] ++ connect node "spend" ++ arguments ++ #["--wallet-file", "wallet.json"])
      "unsupportedWalletFile"
    ctx.refuses s!"{command} --descriptor --bitcoin-dir"
      (#[command] ++ directory ++ arguments ++ descriptor) "unsupportedBackend"

/-- `onchain-list-utxos` refuses an unknown network before it opens the wallet file. The file is a
named pipe that nothing writes to, so opening it would hold the command until the time limit. -/
def networkBeforeWalletFile (ctx : Context) : IO Unit := IO.FS.withTempDir fun dir => do
  let pipe := (dir / "wallet.json").toString
  let made ← run "mkfifo" #[pipe] 5
  unless made.exitCode == 0 do fail "mkfifo" made.describe
  let r ← run ctx.bin #["onchain-list-utxos", "--network", "bad", "--wallet-file", pipe] 10
  ctx.expect "an unknown network is refused before the wallet file is opened"
    (r.exitCode == 1 && r.stdout.isEmpty && r.stderr.startsWith "invalidNetwork:") r.describe

/-- Three blocks mined before any other, each at a time of its own, and what they pay: one
address, and the first receiving and the last change address the commands look at. -/
structure Bought where
  /-- `addr(…)` of the address the first block paid. -/
  single : String
  /-- The two-branch descriptor of the other two, with its checksum. -/
  both : String
  /-- The same descriptor without a checksum. -/
  bare : String
  /-- An address nothing was paid to. -/
  unpaid : String
  /-- The three coinbase transactions, in the order mined. -/
  txids : Array String

/-- Noon UTC on 15 March, 20 June and 5 September 2024. -/
def boughtTimes : Array Nat := #[1710504000, 1718884800, 1725537600]
def boughtDates : Array String := #["2024-03-15", "2024-06-20", "2024-09-05"]
/-- Prices made up for those days and for today. -/
def boughtPrices : Array String := #["40000.5", "65000.25", "58000"]
def todayPrice : String := "60000.25"

/-- Mine the three blocks on a node that has only its genesis block, each 50 BTC subsidy to an
address of a new `dca` wallet, then give the node its own clock back. -/
def buy (node : Node) : IO Bought := do
  let _ ← node.call none "createwallet" #["dca"]
  let wallet ← walletDescriptors node "dca"
  let bare := s!"wpkh({wallet.key}/<0;1>/*)"
  let info ← node.callJson none "getdescriptorinfo" #[bare]
  -- Addresses of other kinds, so that neither is on a branch of the descriptor.
  let single ← node.call (some "dca") "getnewaddress" #["", "bech32m"]
  let unpaid ← node.call (some "dca") "getnewaddress" #["", "legacy"]
  let targets := #[single, ← firstAddress node wallet.receiving, ← addressAt node wallet.change 1000]
  let mut txids := #[]
  for (time, address) in boughtTimes.zip targets do
    node.setClock time
    let mined ← node.callJson none "generatetoaddress" #["1", address]
    let hash ← match mined.getArr?.toOption.getD #[] with
      | #[.str hash] => pure hash
      | _ => fail "generatetoaddress" mined.compress
    match (← items (← node.callJson none "getblock" #[hash]) "tx") with
    | #[.str txid] => txids := txids.push txid
    | other => fail "coinbase of a mined block" (toString other)
  node.setClock 0
  node.indexed
  return { single := s!"addr({single})", both := s!"{bare}#{← str info "checksum"}", bare,
           unpaid := s!"addr({unpaid})", txids }

/-- The UTC day now and the next one, from `date`: a report started just before midnight may
be dated either. -/
def daysNow : IO (Array String) := do
  let r0 ← run "date" #["-u", "+%Y-%m-%d"] 5
  unless r0.exitCode == 0 do fail "date" r0.describe
  let today := r0.stdout.trimAscii.toString
  let r1 ← run "date" #["-u", "-d", s!"{today} +1 day", "+%Y-%m-%d"] 5
  unless r1.exitCode == 0 do fail "date" r1.describe
  return #[today, r1.stdout.trimAscii.toString]

def writePrice (directory : System.FilePath) (date price : String) : IO Unit :=
  IO.FS.writeFile (directory / s!"btc_usd_{date}.json")
    s!"\{\"date\":\"{date}\",\"currency\":\"usd\",\"price\":{price}}"

/-- A cache directory that answers every price the reports here ask for. -/
def fillCache (directory : System.FilePath) (days : Array String) : IO Unit := do
  for day in days do writePrice directory day todayPrice
  for (date, price) in boughtDates.zip boughtPrices do writePrice directory date price

def dcaCommand (node : Node) (descriptor : String) (more : Array String) : Array String :=
  #["onchain-dca-report", "--descriptor", descriptor, "--rpc-url", s!"http://127.0.0.1:{node.port}"] ++
    (match node.auth with
      | .cookie => #["--bitcoin-dir", node.cookieDir]
      | .password user password => #["--rpc-user", user, "--rpc-password", password]) ++ more

/-- A JSON number as the decimal it prints as. -/
def decimal (value : Json) (key : String) : IO String := return (← field value key).compress

/-- The coin at `index` of a report is the block mined `mined`-th: its transaction, its block
and time, the price cached for its day and 50 BTC at that price. -/
def expectCoin (ctx : Context) (name : String) (report : Json) (index mined : Nat) (bought : Bought)
    (cost : String) : IO Unit := do
  let coin := (← items report "utxos")[index]?.getD .null
  ctx.expect name (coin == Json.mkObj [
    ("txid", .str bought.txids[mined]!), ("vout", toJson (0 : Nat)), ("amount_btc", toJson (50 : Nat)),
    ("block_height", toJson (mined + 1)), ("block_time", toJson boughtTimes[mined]!),
    ("date", .str boughtDates[mined]!),
    ("price_at_purchase", (Json.parse boughtPrices[mined]!).toOption.getD .null),
    ("cost_basis", (Json.parse cost).toOption.getD .null)]) coin.compress

/-- `onchain-dca-report` against the node, with every price it needs already in `--cache-dir`,
so that it reaches nothing but the node. Run on a node that has no blocks yet. -/
def dcaReport (ctx : Context) (node : Node) (bought : Bought) : IO Unit := IO.FS.withTempDir fun dir => do
  let cache := dir / "cache"
  IO.FS.createDirAll cache
  let days ← daysNow
  fillCache cache days
  let cached := #["--cache-dir", cache.toString]
  let backend := match node.auth with
    | .cookie => s!"BitcoinCore \{ bitcoin_dir: \"{node.cookieDir}\" }"
    | .password .. => "BitcoinCore { rpc_credentials }"
  -- One address: one coin, bought at 40000.5 and worth 60000.25 a bitcoin today.
  let before := (← node.served).size
  let report ← ctx.succeeds "report on a single-address descriptor" (dcaCommand node bought.single cached)
  ctx.expect "the report asks Core in the order of the Reference"
    ((← node.served).extract before == #["getblockchaininfo", "scantxoutset", "getrawtransaction", "getblock"])
    (toString ((← node.served).extract before))
  expectCoin ctx "single-address report: the coin and its cost" report 0 0 bought "2000025"
  let metrics ← field report "metrics"
  ctx.expect "single-address report: exact cost basis and profit"
    ((← items report "utxos").size == 1 && (← decimal metrics "total_btc") == "50" &&
      (← decimal metrics "total_invested") == "2000025" &&
      (← decimal metrics "average_cost_per_btc") == "40000.5" &&
      (← decimal metrics "current_btc_price") == todayPrice &&
      (← decimal metrics "current_value") == "3000012.5" &&
      (← decimal metrics "unrealized_profit") == "999987.5" &&
      (← decimal metrics "profit_percentage").startsWith "49.998750015624804689" &&
      (← nat metrics "purchases_count") == 1 &&
      (← field metrics "date_range") == Json.mkObj [("first", .str "2024-03-15"), ("last", .str "2024-03-15")])
    metrics.compress
  ctx.expect "single-address report: date, currency, backend and descriptor"
    (days.contains (← str report "report_date") && (← str report "currency") == "usd" &&
      (← str report "backend") == backend && (← str report "descriptor") == bought.single)
    report.compress
  -- Both branches of a descriptor: the receiving coin, then the change coin, bought above and
  -- below today's price. The checksum is checked before the branches are scanned.
  let before := (← node.served).size
  let report ← ctx.succeeds "report on a two-branch descriptor with checksum" (dcaCommand node bought.both cached)
  ctx.expect "a two-branch descriptor is checked, then each branch scanned"
    ((← node.served).extract before == #["getblockchaininfo", "getdescriptorinfo", "scantxoutset",
      "scantxoutset", "getrawtransaction", "getblock", "getrawtransaction", "getblock"])
    (toString ((← node.served).extract before))
  expectCoin ctx "two-branch report: the receiving coin" report 0 1 bought "3250012.5"
  expectCoin ctx "two-branch report: the change coin" report 1 2 bought "2900000"
  let metrics ← field report "metrics"
  ctx.expect "two-branch report: exact cost basis and a loss"
    ((← items report "utxos").size == 2 && (← decimal metrics "total_btc") == "100" &&
      (← decimal metrics "total_invested") == "6150012.5" &&
      (← decimal metrics "average_cost_per_btc") == "61500.125" &&
      (← decimal metrics "current_value") == "6000025" &&
      (← decimal metrics "unrealized_profit") == "-149987.5" &&
      (← decimal metrics "profit_percentage").startsWith "-2.438816181267924252" &&
      (← nat metrics "purchases_count") == 2 &&
      (← field metrics "date_range") == Json.mkObj [("first", .str "2024-06-20"), ("last", .str "2024-09-05")] &&
      (← str report "descriptor") == bought.both)
    metrics.compress
  let bare ← ctx.succeeds "report on a two-branch descriptor without checksum" (dcaCommand node bought.bare cached)
  ctx.expect "the same coins without a checksum" ((← field bare "utxos") == (← field report "utxos") &&
    (← field bare "metrics") == metrics) bare.compress
  ctx.refuses "report on a two-branch descriptor with an invalid checksum"
    (dcaCommand node (bought.bare ++ "#invalid0") cached) "rpcError"
  ctx.refuses "report on a selector outside a key path, even without a checksum"
    (dcaCommand node "raw(<0;1>1)" cached) "rpcError"
  let wallet ← walletDescriptors node "dca"
  let mixed := s!"wsh(sortedmulti(2,{wallet.key}/<0;1>/*,{wallet.key}/<2;3>/*))"
  let before := (← node.served).size
  let report ← ctx.succeeds "report on a descriptor with mixed multipath selectors"
    (dcaCommand node mixed cached)
  let calls := (← node.served).extract before
  ctx.expect "mixed multipath selectors are checked, then each branch scanned"
    (calls == #["getblockchaininfo", "getdescriptorinfo", "scantxoutset", "scantxoutset"] &&
      (← items report "utxos").isEmpty)
    (toString calls)
  -- An address nothing was paid to: no coins, and no division by the nothing invested.
  let empty ← ctx.succeeds "report on an unpaid address" (dcaCommand node bought.unpaid cached)
  let metrics ← field empty "metrics"
  ctx.expect "an empty report has zero figures"
    ((← items empty "utxos").isEmpty && (← decimal metrics "total_btc") == "0" &&
      (← decimal metrics "total_invested") == "0" && (← decimal metrics "average_cost_per_btc") == "0" &&
      (← decimal metrics "current_value") == "0" && (← decimal metrics "unrealized_profit") == "0" &&
      (← decimal metrics "profit_percentage") == "0" && (← nat metrics "purchases_count") == 0 &&
      (← field metrics "date_range") == Json.mkObj [("first", .str ""), ("last", .str "")])
    empty.compress
  -- `-o` writes the same report to a file, without a newline, and nothing to stdout.
  let path := dir / "report.json"
  let shown ← ctx.cyberkrill (dcaCommand node bought.single cached)
  let r ← ctx.cyberkrill (dcaCommand node bought.single (cached ++ #["-o", path.toString]))
  let fileText ← if r.exitCode == 0 then IO.FS.readFile path else pure ""
  let sameReport ← if r.exitCode == 0 && shown.exitCode == 0 then do
    let shownJson ← json "stdout report" shown.stdout
    let fileJson ← json "file report" fileText
    let shownDate ← str shownJson "report_date"
    let fileDate ← str fileJson "report_date"
    let sameFields := ["currency", "backend", "descriptor", "utxos", "metrics"].all fun k =>
      (shownJson.getObjVal? k).toOption == (fileJson.getObjVal? k).toOption
    pure (days.contains shownDate && days.contains fileDate && sameFields &&
      (shownDate != fileDate || fileText ++ "\n" == shown.stdout))
  else pure false
  ctx.expect "report to a file: exit 0 and the file holds what stdout would"
    (r.exitCode == 0 && r.stdout.isEmpty && r.stderr.isEmpty && shown.exitCode == 0 &&
      shown.stdout.endsWith "}\n" && !fileText.endsWith "\n" && sameReport)
    (r.describe ++ "\n" ++ shown.describe)
  -- Chosen time limits are taken; a limit that is no duration is refused before the node is asked.
  let limited ← ctx.succeeds "report with both time limits set"
    (dcaCommand node bought.single (cached ++ #["--connect-timeout", "2s", "--timeout", "20s"]))
  ctx.expect "the report is the same under generous limits"
    ((← field limited "metrics") == (← field (← json "report" shown.stdout) "metrics")) limited.compress
  let before := (← node.served).size
  for flags in [#["--timeout", "0"], #["--connect-timeout", "0ms"], #["--timeout", "2h"],
      #["--timeout=3601"]] do
    ctx.refuses s!"report with {flags}" (dcaCommand node bought.single (cached ++ flags)) "invalidTimeout"
  ctx.refuses "report through Electrum"
    (dcaCommand node bought.single (cached ++ #["--electrum", "ssl://electrum.invalid:50002"]))
    "unsupportedBackend"
  ctx.refuses "report with a cookie directory and a user"
    (#["onchain-dca-report", "--descriptor", bought.single, "--rpc-url", s!"http://127.0.0.1:{node.port}",
      "--bitcoin-dir", node.cookieDir, "--rpc-user", "user"] ++ cached) "rpcFlagConflict"
  ctx.refuses "report in a currency that is no code"
    (dcaCommand node bought.single (cached ++ #["--currency", "../usd"])) "invalidCurrency"
  ctx.expect "refused reports ask the node nothing" ((← node.served).size == before)
    (toString ((← node.served).extract before))
  -- The price files are inputs of the report.
  let price := cache / s!"btc_usd_{boughtDates[0]!}.json"
  let kept ← IO.FS.readFile price
  ctx.refuses "report over one of its price files"
    (dcaCommand node bought.single (cached ++ #["-o", price.toString])) "outputIsInput"
  ctx.expect "the price file is unchanged" ((← IO.FS.readFile price) == kept)
  -- A cache file that holds no price stops the report, and no output file is left behind.
  let broken := dir / "broken"
  IO.FS.createDirAll broken
  fillCache broken days
  writePrice broken boughtDates[0]! "\"40000.5\""
  let unwritten := dir / "unwritten.json"
  ctx.refuses "report with a corrupt cache file"
    (dcaCommand node bought.single #["--cache-dir", broken.toString, "-o", unwritten.toString]) "dcaCache"
  ctx.expect "a failed report writes no output file" (!(← unwritten.pathExists))

end CyberkrillTests.LocalSuite

open CyberkrillTests.Suite CyberkrillTests.Regtest CyberkrillTests.LocalSuite in
def main : IO UInt32 := do
  try
    let ctx ← Context.new
    networkBeforeWalletFile ctx
    augurFees ctx
    -- Cookie authentication through --bitcoin-dir.
    let dataDir ← withNode .cookie fun node => do
      if node.inMemory then
        ctx.expect "the node's data is in memory when the host offers it"
          (node.dataDir.toString.startsWith s!"{← IO.FS.realPath memory}/") node.dataDir.toString
      let bought ← buy node
      dcaReport ctx node bought
      node.prepare
      listAddresses ctx node
      listWalletFiles ctx node
      createPsbt ctx node
      createFundedPsbt ctx node
      moveUtxos ctx node
      checkSigned ctx node
      routeRefusals ctx node
      return node.dataDir
    ctx.expect "the node's data is removed with the node" (!(← dataDir.pathExists)) dataDir.toString
    -- A user and a password made up for this run, through --rpc-user and --rpc-password.
    let random ← IO.getRandomBytes 16
    let password := String.join (random.toList.map fun byte => toString byte.toNat)
    withNode (.password "local-suite" password) fun node => do
      let bought ← buy node
      dcaReport ctx node bought
      ctx.refuses "report with a wrong password"
        (#["onchain-dca-report", "--descriptor", bought.single, "--rpc-url",
          s!"http://127.0.0.1:{node.port}", "--rpc-user", "local-suite", "--rpc-password", "wrong"])
        "rpcHttp"
      node.prepare
      let address ← node.call (some "spend") "getnewaddress"
      authRefusals ctx node address
      listDescriptors ctx node
      fundFromDescriptor ctx node
      unwatchedDescriptors ctx node
      multisigDescriptors ctx node
    withNode (.password "local-suite" password) (txindex := false) fun node => do
      node.prepare
      withoutIndex ctx node
    IO.println s!"local suite: {← ctx.passed.get} checks passed"
    return 0
  catch e =>
    IO.eprintln e.toString
    return 1
