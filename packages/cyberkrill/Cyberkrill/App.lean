/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Cli
import Cyberkrill.Amounts
import Bitcoin.Bip39
import Cyberkrill.PrivateOutput
import Cyberkrill.Lightning
import Cyberkrill.PaymentLinks
import Cyberkrill.Ecash
import Cyberkrill.Invite
import Cyberkrill.Psbt
import Cyberkrill.CheckSigned
import Cyberkrill.ListUtxos
import Cyberkrill.PsbtCommands
import Cyberkrill.MoveUtxos
import Cyberkrill.PriceFeed
import Cyberkrill.GenerateInvoice
import Cyberkrill.FetchConfig
import Cyberkrill.DcaReport

namespace Cyberkrill

open Lean

/-- Where `ln-encode-invoice` takes its signing key from: the hex argument of `-k`, or a file
named by `--private-key-file`, `-` for stdin, which keeps the key out of the process arguments. -/
inductive KeySource where
  | literal (hex : String)
  | file (path : String)
  deriving DecidableEq, Repr

inductive Command where
  | version
  | convert (input : String) (unit : Option String) (timeouts : TimeoutConfig := {})
  | mnemonic (words : Nat) (output : Option String)
  | decodeInvoice (input output : Option String)
  | decodeOffer (input output : Option String)
  | decodeUri (input output : Option String)
  | decodeLnurl (input output : Option String)
  | encodeInvoice (input : Option String) (key : KeySource) (output : Option String)
  | generateInvoice (address amount : String) (comment output : Option String)
      (timeouts : TimeoutConfig := {})
  | fetchConfig (invite : String) (output : Option String) (timeouts : TimeoutConfig := {})
  | decodeInvite (input output : Option String)
  | decodeEcash (file output : Option String)
  | encodeInvite (input : String) (skipSecret : Bool) (output : Option String)
  | decodePsbt (input : Option String) (network : String) (output : Option String)
  | checkSigned (original signed : String) (output : Option String)
  | listUtxos (args : ListUtxos.Args)
  | createPsbt (args : PsbtCommands.Args)
  | moveUtxos (args : MoveUtxos.Args)
  | estimateFee (request : Augur.Request) (chain : String) (output : Option String) (timeouts : TimeoutConfig)
  | dcaReport (args : DcaReport.Args)
  | help (text : String)

private def allowHighFee (augur : Bool) : Cli.Flag :=
  ⟨none, "allow-high-fee", "Accept a fee above 10000 sat/vB, which is otherwise refused as feeTooHigh" ++
    if augur then ", and any Augur quote, which is otherwise refused as augurFeeLimit when it is above " ++
      "10 sat/vB and above 5 times Core's estimate" else "", Unit⟩

private def augurFlags : Array Cli.Flag := #[
  ⟨none, "augur-url", "Base URL of an Augur server", String⟩,
  ⟨none, "augur-blocks", "Confirmation target from 3 to 144 blocks, required with --augur-url", String⟩,
  ⟨none, "augur-confidence", "0.05, 0.20, 0.50, 0.80 (default) or 0.95", String⟩]

private def psbtFlags (funded : Bool) : Array Cli.Flag :=
  RpcFlags.flags ++ #[
    ⟨none, "descriptor", "Ignored with a warning: name descriptors with --inputs; refused with bitcoin-dir", String⟩,
    ⟨none, "wallet-file", "Unsupported on PSBT commands", String⟩,
    ⟨none, "network", "mainnet (default), bitcoin, testnet, signet or regtest", String⟩,
    ⟨none, "inputs", "Repeatable txid:vout or output descriptor", String⟩,
    ⟨none, "outputs", "Required comma-separated address:amount entries", String⟩,
    ⟨none, "fee-rate", if funded then "Optional rate with an explicit Bitcoin unit, for example 2.5sats"
      else "Accepted and ignored: fee_sats is the fee the PSBT pays, inputs less outputs", String⟩,
    allowHighFee funded,
    ⟨some "o", "output", "Write JSON to a file", String⟩,
    ⟨none, "psbt-output", "Write raw Base64 PSBT without a newline", String⟩] ++
    (if funded then #[⟨none, "conf-target", "Confirmation target (unsigned 32-bit)", String⟩,
      ⟨none, "estimate-mode", "Core fee estimation mode", String⟩] ++ augurFlags else #[]) ++
    TimeoutFlags.flags
      (if funded then "5s for Bitcoin Core or Augur, none for a price feed"
       else "5s for Bitcoin Core, none for a price feed")
      (if funded then "30s for each Bitcoin Core call or Augur quote, 8s for each price feed"
       else "30s for each Bitcoin Core call, 8s for each price feed")

private def parser : Cli.Cmd :=
  Cli.Cmd.mk "cyberkrill" none "Bitcoin, Lightning and Fedimint tools"
    (run := fun _ => pure 0)
    (subCmds := #[
      Cli.Cmd.mk "onchain-move-utxos" none "Consolidate selected UTXOs using Bitcoin Core RPC"
        (flags := RpcFlags.flags ++ #[
          ⟨none, "descriptor", "Ignored with a warning: name descriptors with --inputs; refused with bitcoin-dir", String⟩,
          ⟨none, "wallet-file", "Unsupported on PSBT commands", String⟩,
          ⟨none, "network", "mainnet (default), bitcoin, testnet, signet or regtest", String⟩,
          ⟨none, "inputs", "Required repeatable txid:vout or output descriptor", String⟩,
          ⟨none, "destination", "Required sole destination", String⟩,
          ⟨none, "max-amount", "Selection threshold, floored to whole sats; bare values are BTC", String⟩,
          ⟨none, "fee-rate", "Rate with an explicit Bitcoin unit, for example 2.5sats", String⟩,
          ⟨none, "fee", "Absolute fee with an explicit Bitcoin unit, for example 1000sats", String⟩,
          allowHighFee true,
          ⟨some "o", "output", "Write JSON to a file", String⟩,
          ⟨none, "psbt-output", "Write raw Base64 PSBT without a newline", String⟩] ++ augurFlags ++
          TimeoutFlags.flags "5s for Bitcoin Core or Augur, none for a price feed"
            "30s for each Bitcoin Core call or Augur quote, 8s for each price feed")
        (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-estimate-fee" none "Request an Augur fee quote for a confirmation target"
        (flags := augurFlags ++ #[
          ⟨none, "network", "mainnet (default), testnet, testnet4, signet or regtest", String⟩,
          ⟨some "o", "output", "Write JSON to a file", String⟩] ++ TimeoutFlags.flags "5s" "30s")
        (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-dca-report" none
          "Report what a descriptor's coins cost and are worth, using Bitcoin Core RPC and CoinGecko's price history"
        (flags := RpcFlags.flags ++ #[
          ⟨none, "descriptor", "Required output descriptor", String⟩,
          ⟨none, "currency", "Fiat currency of the prices (default usd)", String⟩,
          ⟨none, "cache-dir", "Directory that keeps one price file for each day", String⟩,
          ⟨none, "electrum", "Unsupported: the report reads Bitcoin Core only", String⟩,
          ⟨none, "esplora", "Unsupported: the report reads Bitcoin Core only", String⟩,
          ⟨some "o", "output", "Write JSON to a file, once the report is complete", String⟩] ++
          TimeoutFlags.flags "5s for Bitcoin Core, none for the price history"
            "30s for each Bitcoin Core call and for each price lookup with its redirects")
        (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-create-psbt" none "Create a PSBT using Bitcoin Core RPC"
        (flags := psbtFlags false) (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-create-funded-psbt" none "Create a funded PSBT using Bitcoin Core RPC"
        (flags := psbtFlags true) (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-list-utxos" none "List UTXOs using Bitcoin Core RPC"
        (flags := RpcFlags.flags ++ #[
          ⟨none, "descriptor", "Output descriptor", String⟩,
          ⟨none, "addresses", "Comma-separated addresses", String⟩,
          ⟨none, "wallet-file", "Public frozenkrill JSON export", String⟩,
          ⟨none, "network", "mainnet (default), bitcoin, testnet, signet or regtest", String⟩,
          ⟨none, "min-conf", "Minimum confirmations (default 1)", String⟩,
          ⟨none, "max-conf", "Maximum confirmations (default 9999999)", String⟩,
          ⟨some "o", "output", "Write JSON to a file", String⟩] ++ TimeoutFlags.flags "5s" "30s")
        (run := fun _ => pure 0),
      Cli.Cmd.mk "version" none "Print the package version as JSON" (run := fun _ => pure 0),
      Cli.Cmd.mk "convert-amount" none "Convert BTC, sats, msats or fiat exactly; nine price feeds, quorum three; bare amounts are BTC"
        (flags := #[⟨none, "as", "Scalar output: btc, sats or msats", String⟩] ++
          TimeoutFlags.flags "none" "8s for each price feed")
        (positionalArgs := #[⟨"amount", "Bitcoin or fiat amount", String⟩]) (run := fun _ => pure 0),
      Cli.Cmd.mk "generate-mnemonic" none "Generate an English BIP39 mnemonic using OS entropy"
        (flags := #[⟨some "w", "words", "12, 15, 18, 21 or 24 (default)", String⟩,
                    ⟨some "o", "output", "Create a new owner-only JSON file instead of stdout", String⟩])
        (run := fun _ => pure 0),
      Cli.Cmd.mk "ln-decode-invoice" none "Decode a BOLT11 invoice from an argument or all stdin"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional literal invoice", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "ln-decode-offer" none "Decode a BOLT12 offer from an argument or all stdin"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional literal offer", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "decode-uri" none "Decode a bitcoin: payment URI from an argument or all stdin"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional literal payment URI", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "ln-generate-invoice" none "Request an invoice from a Lightning address; Bitcoin or fiat amounts"
        (flags := #[⟨some "c", "comment", "Optional payment request comment", String⟩,
                    ⟨some "o", "output", "Write JSON to a file", String⟩] ++
          TimeoutFlags.flags "1s; none for a price feed" "2s; 8s for each price feed")
        (positionalArgs := #[⟨"address", "Lightning address", String⟩,
                             ⟨"amount", "Bitcoin or fiat amount", String⟩])
        (run := fun _ => pure 0),
      Cli.Cmd.mk "ln-decode-lnurl" none "Decode LNURL bech32 without fetching the URL"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional literal LNURL", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "ln-encode-invoice" none "Sign an invoice JSON file, or stdin when omitted or '-'"
        (flags := #[⟨some "k", "private-key", "Signing key in hex", String⟩,
                    ⟨none, "private-key-file", "File holding the signing key in hex, or '-' for stdin", String⟩,
                    ⟨some "o", "output", "Write the invoice to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional UTF-8 JSON file or '-'", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "fm-decode-ecash" none "Show what Fedimint ecash holds, read from stdin or a file and never from an argument"
        (flags := #[⟨none, "file", "File holding the ecash, or '-' for stdin (the default)", String⟩,
                    ⟨some "o", "output", "Create a new owner-only JSON file instead of stdout", String⟩])
        (run := fun _ => pure 0),
      Cli.Cmd.mk "fm-decode-invite" none "Decode a literal invite (fed1... or fedimint...) or all stdin"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional literal invite", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "fm-fetch-config" none "Fetch federation configuration from an invite's guardians"
        (flags := #[⟨some "o", "output", "Write JSON to a file", String⟩] ++
          TimeoutFlags.flags "10s" "60s")
        (positionalArgs := #[⟨"invite_code", "Fedimint invite code", String⟩])
        (run := fun _ => pure 0),
      Cli.Cmd.mk "fm-encode-invite" none "Encode a JSON file, or '-' for all stdin"
        (flags := #[⟨none, "skip-api-secret", "Omit the API secret", Unit⟩,
                    ⟨some "o", "output", "Write the invite and newline to a file", String⟩])
        (positionalArgs := #[⟨"input", "UTF-8 JSON file or '-'", String⟩])
        (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-decode-psbt" none "Decode Base64, an existing file, or all stdin"
        (flags := #[⟨none, "network", "mainnet (default), bitcoin, testnet, signet or regtest", String⟩,
                    ⟨some "o", "output", "Write JSON and newline to a file", String⟩])
        (variableArg? := some ⟨"input", "Optional Base64 or existing UTF-8 filename", String⟩)
        (run := fun _ => pure 0),
      Cli.Cmd.mk "onchain-check-signed" none
          "Compare a signed transaction with the PSBT that was built, offline; signatures are not verified"
        (flags := #[⟨some "o", "output", "Write JSON and newline to a file", String⟩])
        (positionalArgs := #[
          ⟨"original", "The PSBT that was built: Base64, an existing UTF-8 file or '-' for stdin", String⟩,
          ⟨"signed", "What the signer returned: a PSBT or a raw transaction in hex, given the same way", String⟩])
        (run := fun _ => pure 0)])

-- Match the reference u32 argument grammar before semantic count validation.
-- Lean's natural scanner alone also accepts underscores and rejects '+'.
private def wordCount? (s : String) : Option Nat := do
  let digits := String.ofList (match s.toList with | '+' :: rest => rest | cs => cs)
  if digits.isEmpty || !digits.toList.all (fun c => '0' ≤ c && c ≤ '9') then none
  else
    let n ← digits.toNat?
    if n ≤ 4294967295 then some n else none

-- The dependency's whitespace reader accepts option tokens as flag values.
-- Only an attached output value can start with '-' (apart from literal '-').
-- Skip consumed values so filenames are never inspected as option syntax.
private def valueFlags : List String :=
  ["-o", "--output", "-w", "--words", "-k", "--private-key", "--private-key-file", "--network", "--as",
   "--descriptor", "--addresses", "--wallet-file", "--rpc-url", "--bitcoin-dir",
   "--rpc-user", "--rpc-password", "--min-conf", "--max-conf", "--inputs", "--outputs",
   "--fee-rate", "--psbt-output", "--conf-target", "--estimate-mode"]

private def augurValueFlags : List String := ["--augur-url", "--augur-blocks", "--augur-confidence"]

private def augurCommands : List String :=
  ["onchain-estimate-fee", "onchain-move-utxos", "onchain-create-funded-psbt"]

/-- The commands that make a request. Each takes `--connect-timeout` and `--timeout`. -/
def networkCommands : List String :=
  ["convert-amount", "ln-generate-invoice", "fm-fetch-config", "onchain-list-utxos",
   "onchain-create-psbt", "onchain-create-funded-psbt", "onchain-move-utxos",
   "onchain-dca-report", "onchain-estimate-fee"]

private def commandValueFlags (command : String) : List String :=
  (if command == "onchain-move-utxos" then
    valueFlags ++ ["--fee", "--destination", "--max-amount"]
  else if command == "ln-generate-invoice" then valueFlags ++ ["-c", "--comment"]
  else if command == "onchain-dca-report" then
    valueFlags ++ ["--currency", "--cache-dir", "--electrum", "--esplora"]
  else if command == "fm-decode-ecash" then valueFlags ++ ["--file"]
  else valueFlags) ++
    (if augurCommands.contains command then augurValueFlags else []) ++
    (if networkCommands.contains command then ["--connect-timeout", "--timeout"] else [])

private def outputArgsValid (valueFlags : List String) : List String → Bool
  | "--" :: _ => true
  | flag :: value :: rest =>
    if flag == "-o" || flag == "--output" then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if flag == "-w" || flag == "--words" then outputArgsValid valueFlags rest
    else if flag == "-k" || flag == "--private-key" then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if flag == "--network" then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if (flag == "-c" || flag == "--comment") && valueFlags.contains flag then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if (flag == "--destination" || flag == "--max-amount") && valueFlags.contains flag then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if ["--currency", "--cache-dir", "--electrum", "--esplora"].contains flag &&
        valueFlags.contains flag then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if ["--descriptor", "--addresses", "--wallet-file", "--rpc-url", "--bitcoin-dir",
        "--rpc-user", "--rpc-password", "--inputs", "--outputs", "--psbt-output", "--estimate-mode",
        "--private-key-file"].contains flag || (flag == "--file" && valueFlags.contains flag) then
      (!(value.startsWith "-") || value == "-") && outputArgsValid valueFlags rest
    else if valueFlags.contains flag then outputArgsValid valueFlags rest
    else outputArgsValid valueFlags (value :: rest)
  | _ => true

-- The dependency reads '=' before short-prefix values. Insert only the option
-- separator in short attachments; every byte after '-o' remains filename data.
-- Leave consumed whitespace operands and everything after '--' untouched.
private def outputParserArgs (valueFlags : List String) : List String → List String
  | "--" :: rest => "--" :: rest
  | flag :: rest =>
    if valueFlags.contains flag then
      match rest with
      | value :: tail => flag :: value :: outputParserArgs valueFlags tail
      | [] => [flag]
    else
      let flag := if (flag.startsWith "-o" || flag.startsWith "-k" ||
          (valueFlags.contains "-c" && flag.startsWith "-c")) &&
          !(flag.startsWith "-o=" || flag.startsWith "-k=" || flag.startsWith "-c=") && flag.contains '=' then
        (flag.take 2).toString ++ "=" ++ (flag.drop 2).toString else flag
      flag :: outputParserArgs valueFlags rest
  | [] => []

-- Help ends parsing at its position. Whitespace option operands and the
-- terminator shield help-looking filenames; output attachments remain data.
-- Short help ends its cluster immediately, ignoring the remaining bytes.
private def throughHelp (valueFlags : List String) : List String → List String
  | "--" :: rest => "--" :: rest
  | flag :: rest =>
    if flag == "--help" || flag.startsWith "-h" then ["-h"]
    else if valueFlags.contains flag then
      match rest with
      | value :: tail => flag :: value :: throughHelp valueFlags tail
      | [] => [flag]
    else flag :: throughHelp valueFlags rest
  | [] => []

private def validateOnchainValue (name value : String) : Except Error Unit := do
  match name with
  | "--fee-rate" | "--fee" => discard (parseFee value)
  | "--max-amount" => MoveUtxos.validateMax value
  | "--augur-url" => discard (Augur.baseUrl value)
  | "--augur-blocks" => discard (Augur.parseBlocks value)
  | "--augur-confidence" => discard (Augur.parseConfidence value)
  | _ => unless (PsbtCommands.unsigned32 value).isSome do
      throw (.onchain "invalidConfTarget: Expected an unsigned 32-bit decimal")

-- Check typed option values in argument order before a later help return.
-- Mnemonic count semantics stay in execution.
private def validateTypedArgs (command : String) (args : List String) : Except Error Unit := do
  let valueFlags := commandValueFlags command
  if command == "onchain-create-psbt" || augurCommands.contains command then
    let mut pending : Option String := none
    let mut shield := false
    for flag in args do
      if let some name := pending then
        validateOnchainValue name flag
        pending := none
      else if shield then shield := false
      else if flag == "--" || flag == "-h" then return
      else
        let name := (flag.splitOn "=").head!
        if (command != "onchain-estimate-fee" && name == "--fee-rate") ||
            (augurCommands.contains command && augurValueFlags.contains name) ||
            (command == "onchain-move-utxos" && (name == "--fee" || name == "--max-amount")) ||
            (command == "onchain-create-funded-psbt" && name == "--conf-target") then
          if flag == name then pending := some name
          else validateOnchainValue name (String.intercalate "=" (flag.splitOn "=").tail)
        else if valueFlags.contains flag then shield := true
    if pending.isSome then throw .invalidArguments
    return
  if command == "onchain-list-utxos" then
    let mut bound := false
    let mut shield := false
    for flag in args do
      if bound then
        unless (wordCount? flag).isSome do throw (.onchain "invalidConfirmations: Expected an unsigned 32-bit decimal")
        bound := false
      else if shield then shield := false
      else if flag == "--" || flag == "-h" then return
      else
        let name := (flag.splitOn "=").head!
        if name == "--min-conf" || name == "--max-conf" then
          if flag == name then bound := true
          else unless (wordCount? (String.intercalate "=" (flag.splitOn "=").tail)).isSome do
            throw (.onchain "invalidConfirmations: Expected an unsigned 32-bit decimal")
        else if valueFlags.contains flag then shield := true
    if bound then throw .invalidArguments
    return
  unless command == "convert-amount" || command == "generate-mnemonic" do return
  let check := fun value => do
    if command == "convert-amount" then
      unless ["btc", "sats", "msats"].contains value do throw .invalidUnit
    else
      unless (wordCount? value).isSome do throw .invalidWordCount
  let mut pending := false
  let mut shield := false
  for flag in args do
    if pending then
      check flag
      pending := false
    else if shield then shield := false
    else if flag == "--" || flag == "-h" then return
    else if command == "convert-amount" && flag == "--as" then pending := true
    else if command == "convert-amount" && flag.startsWith "--as=" then
      check (flag.drop 5).toString
    else if command == "generate-mnemonic" && (flag == "-w" || flag == "--words") then
      pending := true
    else if command == "generate-mnemonic" && flag.startsWith "--words=" then
      check (flag.drop 8).toString
    else if command == "generate-mnemonic" && flag.startsWith "-w" then
      check (flag.drop (if flag.startsWith "-w=" then 3 else 2)).toString
    else if ["-o", "--output", "-k", "--private-key", "--network"].contains flag then
      shield := true
  if pending then throw .invalidArguments

/-- Refuse a time limit that is not a duration from one millisecond to one hour, in argument
order and before a later help return, so that no request is made with it. A limit given twice
is left to the parser, which refuses every repeated flag. -/
private def validateTimeouts (command : String) (args : List String) : Except Error Unit := do
  let valueFlags := commandValueFlags command
  unless networkCommands.contains command do return
  let mut pending := false
  let mut shield := false
  for flag in args do
    if pending then
      let _ ← TimeoutFlags.parseTimeoutMs flag
      pending := false
    else if shield then shield := false
    else if flag == "--" || flag == "-h" then return
    else if TimeoutFlags.named flag then pending := true
    else if TimeoutFlags.named (flag.splitOn "=").head! then
      let _ ← TimeoutFlags.parseTimeoutMs (String.intercalate "=" (flag.splitOn "=").tail)
    else if valueFlags.contains flag then shield := true
  if pending then throw .invalidArguments

-- Cli rejects duplicate flags. Collect only this repeatable option ourselves,
-- respecting consumed values and the option terminator; other duplicates retain
-- Cli's refusal. Required arguments are checked after effective help.
private def collectInputs (valueFlags : List String) : List String → Except Error (List String × Array String)
  | "--" :: rest => .ok ("--" :: rest, #[])
  | "--inputs" :: value :: rest => do
    let (args, inputs) ← collectInputs valueFlags rest
    return (args, #[value] ++ inputs)
  | ["--inputs"] => .error .invalidArguments
  | flag :: rest => do
    if flag.startsWith "--inputs=" then
      let (args, inputs) ← collectInputs valueFlags rest
      return (args, #[(flag.drop 9).toString] ++ inputs)
    else if valueFlags.contains flag then
      match rest with
      | value :: tail =>
        let (args, inputs) ← collectInputs valueFlags tail
        return (flag :: value :: args, inputs)
      | [] => return ([flag], #[])
    else
      let (args, inputs) ← collectInputs valueFlags rest
      return (flag :: args, inputs)
  | [] => .ok ([], #[])

private def augurRequest (flag : String → Option String) : Except Error (Option Augur.Request) := do
  let some url := flag "augur-url" |
    if (flag "augur-blocks").isSome || (flag "augur-confidence").isSome then
      throw (.onchain "augurUrl: Specify --augur-url with Augur options")
    else return none
  let some blocks := flag "augur-blocks" |
    throw (.onchain "augurBlocks: Specify --augur-blocks with --augur-url")
  let confidence ← (flag "augur-confidence").mapM Augur.parseConfidence
  return some ⟨← Augur.baseUrl url, ← Augur.parseBlocks blocks, confidence.getD .p80⟩

def parseCommand (args : List String) : Except Error Command := do
  let flags := commandValueFlags (args.head?.getD "")
  let throughHelp := throughHelp flags
  let outputArgsValid := outputArgsValid flags
  let outputParserArgs := outputParserArgs flags
  let collectInputs := collectInputs flags
  let args := throughHelp args
  validateTimeouts (args.head?.getD "") args.tail
  validateTypedArgs (args.head?.getD "") args.tail
  let routed := ["generate-mnemonic", "ln-decode-invoice", "ln-decode-offer", "decode-uri",
    "ln-decode-lnurl", "ln-encode-invoice",
    "ln-generate-invoice",
    "fm-decode-ecash", "fm-decode-invite", "fm-encode-invite", "fm-fetch-config", "onchain-decode-psbt",
    "onchain-check-signed",
    "onchain-list-utxos",
    "onchain-create-psbt", "onchain-create-funded-psbt", "onchain-move-utxos",
    "onchain-dca-report", "onchain-estimate-fee"].contains
    (args.head?.getD "")
  if routed then
    unless outputArgsValid args.tail do throw .invalidArguments
  let args := if routed then (args.head?.getD "") :: outputParserArgs args.tail else args
  let psbt := ["onchain-create-psbt", "onchain-create-funded-psbt", "onchain-move-utxos"].contains (args.head?.getD "")
  let (operands, inputs) ← if psbt then collectInputs args.tail else pure (args.tail, #[])
  let args := if psbt then args.head! :: operands else args
  let (cmd, p) ← (parser.parse args).mapError fun _ =>
    if args.head? == some "fm-decode-ecash" then Error.ecashArguments else .invalidArguments
  if p.variableArgs.size > 1 then throw .invalidArguments
  if p.hasFlag "help" || args.isEmpty then return .help cmd.help
  let flag := fun name => (p.flag? name).map (·.value)
  -- Whatever the command is, everyone who can list a folder can read the names it puts there. No name
  -- may hold ecash, nor repeat an argument that is secret or that no reader checks: the PSBT commands
  -- ignore a descriptor. A path too long to open is refused first, which bounds the search.
  let paths := ["output", "psbt-output", "cache-dir"].filterMap flag
  if paths.any (EcashCli.maxPathBytes ≤ ·.utf8ByteSize) then throw .outputFailure
  let unchecked := (["rpc-user", "rpc-password", "comment"] ++
    if psbt then ["descriptor"] else []).filterMap flag
  if paths.any fun path => FedimintInvite.Ecash.holdsEcash path ||
      unchecked.any (EcashCli.sharesRun path) then throw .ecashName
  let timeouts ← if networkCommands.contains cmd.meta.name then TimeoutFlags.ofParsed p
    else pure {}
  match cmd.meta.name with
  | "onchain-estimate-fee" =>
    let some request ← augurRequest flag | throw (.onchain "augurUrl: Specify --augur-url and --augur-blocks")
    return .estimateFee request (← Augur.chainName ((flag "network").getD "mainnet")) (flag "output") timeouts
  | "onchain-dca-report" =>
    if p.hasFlag "electrum" || p.hasFlag "esplora" then
      throw (.onchain "unsupportedBackend: onchain-dca-report reads Bitcoin Core only; Electrum and Esplora are not supported")
    let some descriptor := flag "descriptor" | throw .invalidArguments
    let rpc ← RpcFlags.ofParsed p |>.mapError Error.onchain
    return .dcaReport {
      descriptor, rpc, timeouts, currency := (flag "currency").getD "usd",
      cacheDir := flag "cache-dir", output := flag "output" }
  | "onchain-move-utxos" =>
    if inputs.isEmpty then throw .invalidArguments
    let some destination := flag "destination" | throw .invalidArguments
    let augur ← augurRequest flag
    (Augur.checkFeeMethods (p.hasFlag "fee-rate") (p.hasFlag "fee") augur.isSome).mapError
      (fun e => if augur.isNone then .invalidArguments else e)
    if p.hasFlag "descriptor" && p.hasFlag "wallet-file" then throw .invalidArguments
    let rpc ← RpcFlags.ofParsed p |>.mapError Error.onchain
    let rate ← (flag "fee-rate").mapM parseFee
    let fee ← (flag "fee").mapM parseFee
    return .moveUtxos {
      inputs, destination, rpc, timeouts, feeRate := rate, fee, augur,
      maxAmount := flag "max-amount", descriptor := flag "descriptor",
      walletFile := flag "wallet-file", network := (flag "network").getD "mainnet",
      allowHighFee := p.hasFlag "allow-high-fee",
      output := flag "output", psbtOutput := flag "psbt-output" }
  | "onchain-create-psbt" | "onchain-create-funded-psbt" =>
    let funded := cmd.meta.name == "onchain-create-funded-psbt"
    if !funded && inputs.isEmpty then throw .invalidArguments
    let some outputs := flag "outputs" | throw .invalidArguments
    if p.hasFlag "descriptor" && p.hasFlag "wallet-file" then throw .invalidArguments
    let rpc ← RpcFlags.ofParsed p |>.mapError Error.onchain
    let rate ← (flag "fee-rate").mapM parseFee
    let augur ← if funded then augurRequest flag else pure none
    if augur.isSome then
      Augur.checkFeeMethods rate.isSome (p.hasFlag "conf-target" || p.hasFlag "estimate-mode") true
    return .createPsbt {
      funded, inputs, outputs, rpc, timeouts, feeRate := rate, augur,
      descriptor := flag "descriptor", walletFile := flag "wallet-file",
      network := (flag "network").getD "mainnet", allowHighFee := p.hasFlag "allow-high-fee",
      output := flag "output",
      psbtOutput := flag "psbt-output", estimateMode := flag "estimate-mode",
      confTarget := (flag "conf-target").bind PsbtCommands.unsigned32 }
  | "onchain-list-utxos" =>
    let sources := ["descriptor", "addresses", "wallet-file"].filter p.hasFlag
    if sources.length > 1 then throw .invalidArguments
    let rpc ← RpcFlags.ofParsed p |>.mapError Error.onchain
    return .listUtxos {
      rpc, timeouts, descriptor := flag "descriptor", addresses := flag "addresses",
      walletFile := flag "wallet-file", network := (flag "network").getD "mainnet",
      minConf := (wordCount? ((flag "min-conf").getD "1")).getD 1,
      maxConf := (wordCount? ((flag "max-conf").getD "9999999")).getD 9999999,
      output := flag "output" }
  | "version" => return .version
  | "ln-generate-invoice" =>
    let some address := p.positionalArg? "address" | throw .invalidArguments
    let some amount := p.positionalArg? "amount" | throw .invalidArguments
    return .generateInvoice address.value amount.value (flag "comment") (flag "output") timeouts
  | "convert-amount" =>
    let some arg := p.positionalArg? "amount" | throw .invalidArguments
    let unit := flag "as"
    if let some u := unit then
      unless ["btc", "sats", "msats"].contains u do throw .invalidUnit
    return .convert arg.value unit timeouts
  | "generate-mnemonic" =>
    let some words := wordCount? ((flag "words").getD "24") | throw .invalidWordCount
    return .mnemonic words (flag "output")
  | "fm-decode-ecash" =>
    return .decodeEcash (flag "file") (flag "output")
  | "fm-encode-invite" =>
    let some input := p.positionalArg? "input" | throw .invalidArguments
    return .encodeInvite input.value (p.hasFlag "skip-api-secret") (flag "output")
  | "onchain-check-signed" =>
    let some original := p.positionalArg? "original" | throw .invalidArguments
    let some signed := p.positionalArg? "signed" | throw .invalidArguments
    if original.value == "-" && signed.value == "-" then throw .signedStdinConflict
    return .checkSigned original.value signed.value (flag "output")
  | "fm-fetch-config" =>
    let some invite := p.positionalArg? "invite_code" | throw .invalidArguments
    return .fetchConfig invite.value (flag "output") timeouts
  | "ln-decode-invoice" | "ln-decode-offer" | "decode-uri" | "ln-decode-lnurl" | "ln-encode-invoice" |
      "fm-decode-invite" | "onchain-decode-psbt" =>
    if p.variableArgs.size > 1 then throw .invalidArguments
    let input := p.variableArgs[0]?.map (·.value)
    match cmd.meta.name with
    | "ln-decode-invoice" => return .decodeInvoice input (flag "output")
    | "ln-decode-offer" => return .decodeOffer input (flag "output")
    | "decode-uri" => return .decodeUri input (flag "output")
    | "ln-decode-lnurl" => return .decodeLnurl input (flag "output")
    | "fm-decode-invite" => return .decodeInvite input (flag "output")
    | "onchain-decode-psbt" => return .decodePsbt input ((flag "network").getD "mainnet") (flag "output")
    | _ =>
      let key ← match flag "private-key", flag "private-key-file" with
        | some _, some _ => throw .privateKeyConflict
        | some hex, none => pure (KeySource.literal hex)
        | none, some path => pure (KeySource.file path)
        | none, none => throw .invalidArguments
      -- Stdin can hold one of the two, never both: refuse before anything is read.
      if key == .file "-" && (input.isNone || input == some "-") then throw .stdinConflict
      return .encodeInvoice input key (flag "output")
  | _ => throw .invalidArguments

structure Output where
  stdout : String := ""
  stderr : String := ""
  file : Option (String × String) := none
  ordinaryFile : Option (String × String) := none
  /-- Whether the ordinary file holds a secret. -/
  secret : Bool := false
  rawPsbtFile : Option (String × String) := none

/-- Write an ordinary output file. `inputs` holds the paths the command read, separated by NUL
characters. An output that is one of those files is left as it is and fails with `alreadyExists`,
which no other failure gives. A file created for a `secret` is its owner's alone from the start; one that
exists keeps its mode. -/
@[extern "lck_write_ordinary_file"]
opaque writeOrdinaryFile (path content inputs : @& String) (secret : Bool) : IO Unit

/-- Internal injection is intentionally absent from CLI flags and environment. -/
structure Services where
  entropy : Nat → IO ByteArray
  stdout : String → IO Unit
  stderr : String → IO Unit
  writeFile : String → String → IO Unit
  readStdin : IO String := do (← IO.getStdin).readToEnd
  readFile : String → IO String := fun path => IO.FS.readFile path
  pathExists : String → IO Bool := fun path => System.FilePath.pathExists path
  coreClient : RpcFlags → IO CoreRpc.Client := CoreRpc.Client.ofFlags
  listUtxos : CoreRpc.Client → ListUtxos.Args → Option Frozenkrill.Wallet → IO (Except CoreRpc.Error Json) := ListUtxos.fetch
  psbt : CoreRpc.Client → PsbtCommands.Args → Array (String × Bitcoin.Amount) → IO (Except Error PsbtCommands.Result) := PsbtCommands.fetch
  move : CoreRpc.Client → MoveUtxos.Args → Option Bitcoin.Amount → IO (Except Error PsbtCommands.Result) := MoveUtxos.fetch
  /-- The path, the content and the paths of the files that the command read. -/
  writeOrdinaryFile : String → String → List String → IO Unit := fun path content inputs =>
    Cyberkrill.writeOrdinaryFile path content (String.intercalate "\x00" inputs) false
  /-- `writeOrdinaryFile` for content that holds a secret. -/
  writeSecretFile : String → String → List String → IO Unit := fun path content inputs =>
    Cyberkrill.writeOrdinaryFile path content (String.intercalate "\x00" inputs) true
  price : TimeoutConfig → String → IO PriceFeed.Result :=
    fun timeouts currency => PriceFeed.fetch currency (timeouts := timeouts)
  lnurlRequest : HttpRust.Request → IO (Except HttpRust.Error HttpRust.Response) := HttpRust.request
  configRequest : HttpRust.Request → IO (Except HttpRust.Error HttpRust.AcquiredResponse) := HttpRust.requestDetailed
  dca : DcaReport.Context := {}

def productionServices : Services where
  entropy := fun n => IO.getRandomBytes n.toUSize
  stdout := fun s => do (← IO.getStdout).putStr s; (← IO.getStdout).flush
  stderr := fun s => do (← IO.getStderr).putStr s
  writeFile := writePrivateFile

/-- A warning that cannot be written stops nothing. -/
def Services.warn (services : Services) (text : String) : IO Unit := do
  try services.stderr s!"warning: {text}\n" catch _ => pure ()

def entropyBytes : Nat → Except Error Nat
  | 12 => .ok 16 | 15 => .ok 20 | 18 => .ok 24 | 21 => .ok 28 | 24 => .ok 32
  | _ => .error .invalidWordCount

def conversionOutput (input : String) (unit : Option String) (a : Bitcoin.Amount)
    (fiat : Option (FiatAmount × PriceFeed.Price) := none) : Except Error Output := do
  let sats := a.msat / 1000
  match unit with
  | some "btc" => return { stdout := a.printBtc ++ "\n" }
  | some "sats" => return { stdout := toString sats ++ "\n", stderr :=
      if a.msat % 1000 != 0 then
        s!"[convert-amount] note: input has fractional satoshis ({a.msat} msat); --as sats floors to {sats} sat\n"
      else "" }
  | some "msats" => return { stdout := toString a.msat ++ "\n" }
  | some _ => throw .invalidUnit
  | none =>
    -- Write the already validated exact decimal directly, including zero.
    let text := "{\"input\":" ++ (Lean.Json.str input).compress ++
      ",\"btc\":" ++ a.printBtc ++ ",\"sats\":" ++ toString sats ++
      ",\"msats\":" ++ toString a.msat ++ (match fiat with
        | none => ""
        | some (f, p) => ",\"fiat_source\":" ++ (Json.mkObj [
          ("amount", f.amount.json), ("currency", .str p.currency),
          ("price_per_btc", p.price.json),
          ("feeds", toJson (p.sources.map (·.source)))]).compress) ++ "}\n"
    return { stdout := text }

def conversion (input : String) (unit : Option String) : Except Error Output := do
  let a ← parseAmount input
  conversionOutput input unit a

def convertWith (services : Services) (input : String) (unit : Option String)
    (timeouts : TimeoutConfig := {}) : IO (Except Error Output) := do
  let parsed ← match parseBitcoinOrFiat input with
    | .error e => return .error e
    | .ok parsed => pure parsed
  match parsed with
  | .inl amount => return conversionOutput input unit amount
  | .inr fiat =>
    let result ← services.price timeouts fiat.currency
    -- Feed diagnostics and breadcrumb precede conversion, including failures.
    if !result.diagnostics.isEmpty then services.stderr result.diagnostics
    let price ← match result.price with
      | .error e => return .error (.onchain e)
      | .ok price => pure price
    services.stderr (PriceFeed.breadcrumb price)
    return do
      let amount ← convertFiat fiat price.currency price.price .millisat
      conversionOutput input unit amount (some (fiat, price))

/-- Quotes live only for this call. Each miss emits diagnostics and its
breadcrumb before conversion, even when that conversion subsequently fails. -/
def convertAmounts (services : Services) (values : Array (Bitcoin.Amount ⊕ FiatAmount))
    (precision : FiatConversionPrecision) (timeouts : TimeoutConfig := {}) :
    IO (Except Error (Array Bitcoin.Amount)) := do
  let mut prices : Array PriceFeed.Price := #[]
  let mut amounts := #[]
  for value in values do
    match value with
    | .inl amount => amounts := amounts.push amount
    | .inr fiat =>
      let cached := prices.find? (·.currency == fiat.currency)
      let result ← match cached with
        | some price => pure (Except.ok price)
        | none => do
          let result ← services.price timeouts fiat.currency
          if !result.diagnostics.isEmpty then services.stderr result.diagnostics
          pure (result.price.mapError Error.onchain)
      let price ← match result with
        | .error e => return .error e
        | .ok price => pure price
      if cached.isNone then
        services.stderr (PriceFeed.breadcrumb price)
        prices := prices.push price
      match convertFiat fiat price.currency price.price precision with
      | .error e => return .error e
      | .ok amount => amounts := amounts.push amount
  return .ok amounts

private def outputsWith (services : Services) (text : String) (timeouts : TimeoutConfig)
    (net : Bitcoin.Address.Network) (checkAddresses : Bool) :
    IO (Except Error (Array (String × Bitcoin.Amount))) := do
  let parsed ← match PsbtCommands.prepareOutputs text with
    | .error e => return .error e
    | .ok parsed => pure parsed
  unless PsbtCommands.distinctRecipients net (parsed.map (·.1)) do
    return .error PsbtCommands.duplicateOutput
  if checkAddresses then
    for (address, _) in parsed do
      unless (Bitcoin.Address.decodeScript net address).isOk do
        return .error (.onchain "invalidOutputs: Expected an address on the selected network")
  let amounts ← match ← convertAmounts services (parsed.map (·.2)) .wholeSat timeouts with
    | .error e => return .error e
    | .ok amounts => pure amounts
  return do
    let amounts ← amounts.mapM exactWholeSat
    return (parsed.map (·.1)).zip amounts

private def maximumWith (services : Services) (text : String) (timeouts : TimeoutConfig) :
    IO (Except Error Bitcoin.Amount) := do
  let parsed ← match parseBitcoinOrFiat text with
    | .error e => return .error e
    | .ok parsed => pure parsed
  match parsed with
  | .inl _ => return MoveUtxos.maximum text
  | .inr _ =>
    match ← convertAmounts services #[parsed] .floorSat timeouts with
    | .error e => return .error e
    | .ok amounts =>
      let some amount := amounts[0]? | return .error .invalidArguments
      return .ok amount

private def ordinaryOutput (text : String) (path : Option String) (stdoutNewline : Bool) : Output :=
  match path with
  | none => { stdout := text ++ if stdoutNewline then "\n" else "" }
  | some path => { ordinaryFile := some (path, text) }

private def psbtOutput (result : PsbtCommands.Result) (quote : Option Augur.Quote)
    (report raw : Option String) : Output :=
  { ordinaryOutput (result.json quote).pretty report false with
    rawPsbtFile := raw.map (·, result.psbt) }

private def lightningInput (services : Services) (input : Option String) (fromFile : Bool) :
    IO (Except Error String) := do
  try
    match input with
    | none => return .ok (← services.readStdin)
    | some value =>
      if fromFile then
        return .ok (← if value == "-" then services.readStdin else services.readFile value)
      else return .ok value
  catch _ => return .error .inputFailure

/-- Refuse an existing directory or a missing parent before requesting data. The writer checks
permissions and follows links when the finished output is ready. -/
private def plausibleOutputPath (path : Option String) : IO Bool := do
  let some path := path | return true
  if path.contains (Char.ofNat 0) then return true
  let file : System.FilePath := path
  if ← file.isDir then return false
  let some parent := file.parent | return true
  try return (← parent.metadata).type == .dir
  catch
    | .noFileOrDirectory .. | .inappropriateType .. => return false
    | _ => return true

/-- Where a path leads, also when its last component does not exist yet. -/
private def resolved (path : String) : IO System.FilePath := do
  if ← System.FilePath.pathExists path then return ← IO.FS.realPath path
  let file : System.FilePath := path
  let parent := (file.parent.filter (!·.toString.isEmpty)).getD "."
  return (← IO.FS.realPath parent) / file.fileName.getD ""

/-- The checks of the two output paths before any request. The report is written second, so with one
file for both it would replace the raw PSBT. A device, a pipe or a standard stream can take both. -/
private def checkOutputs (report raw : Option String) : IO (Except Error Unit) := do
  unless (← plausibleOutputPath report) && (← plausibleOutputPath raw) do return .error .outputFailure
  let (some report, some raw) := (report, raw) | return .ok ()
  if ["/dev/", "/proc/"].any fun stream => report.startsWith stream || raw.startsWith stream then return .ok ()
  let same ← try pure ((← resolved report) == (← resolved raw)) catch _ => pure (report == raw)
  let special ← try pure ((← System.FilePath.metadata report).type matches .other) catch _ => pure false
  return if same && !special then .error (.onchain
    "outputConflict: -o and --psbt-output name the same file; give each its own") else .ok ()

/-- Whether an output file's name repeats a piece of one of these texts. A text that its reader refuses
may be anything, damaged ecash included, so no file may be named after it. An accepted one is an
invite, an invoice or the like, and a name may show it, unless it is an invite with an API secret. -/
private def nameRepeats (path : Option String) (texts : List String) : Bool :=
  path.any fun path => texts.any (EcashCli.sharesRun path)

private def executeDecoder (services : Services) (input path : Option String)
    (decode : String → Except Error String) (secrets : String → List String := fun _ => []) : IO (Except Error Output) := do
  let .ok text ← lightningInput services input false | return .error .inputFailure
  let decoded := decode text
  if nameRepeats path (if decoded.isOk then secrets text else [text]) then return .error .ecashName
  match decoded with
  | .error e => return .error e
  | .ok report => return .ok { ordinaryOutput report path false with secret := !(secrets text).isEmpty }

/-- An argument that is the text itself or names an existing file that holds it. -/
private def textOrFile (services : Services) (value : String) : IO String := do
  if ← services.pathExists value then services.readFile value else pure value

/-- The Core client, with an accepted quote for the chain that Core reports when one was asked for. -/
private def prepareFeeClient (services : Services) (rpc : RpcFlags) (timeouts : TimeoutConfig)
    (request : Option Augur.Request) (allowHighFee : Bool) :
    IO (Except Error (CoreRpc.Client × Option Augur.Quote)) := do
  let client ← try services.coreClient rpc catch _ =>
    return .error (.onchain "rpcTransport: Cannot initialize Core client")
  let client := { client.withTimeouts timeouts with warn := services.warn }
  let some request := request | return .ok (client, none)
  let chain ← match ← client.getBlockchainInfo with
    | .ok chain => pure chain
    | .error error => return .error (.onchain error.message)
  let quote ← match ← Augur.fetch request chain.chain timeouts with
    | .ok quote => pure quote
    | .error error => return .error error
  unless allowHighFee do
    if quote.rate.msat > 1000 * Bitcoin.Fee.ceilingRate then return .error PsbtCommands.feeTooHigh
    if let .error error ← PsbtCommands.checkFeeLimit client quote then return .error error
  match ← client.mempoolMinimum with
  | .ok minimum => if let some text := PsbtCommands.belowMempoolMinimum quote minimum then client.warn text
  -- The answer can only warn, so a node that does not allow the question stops nothing.
  | .error error => unless error.refused do return .error (.onchain error.message)
  return .ok (client, some quote)

def descriptorIgnored : String :=
  "descriptorIgnored: --descriptor chooses neither coins nor change here; name descriptors with --inputs"

def execute (version : String) (services : Services)
    (configLimits : FetchConfig.Limits := {}) : Command → IO (Except Error Output)
  | .dcaReport args => do
    -- The output file is created only once the whole report exists.
    match ← DcaReport.generate args services.dca services.stderr with
    | .error e => return .error e
    | .ok report => return .ok (ordinaryOutput report.pretty args.output true)
  | .fetchConfig invite path timeouts => do
    if nameRepeats path (if (InviteCli.decode invite).isOk then InviteCli.secrets invite else [invite]) then
      return .error .ecashName
    unless ← plausibleOutputPath path do return .error .outputFailure
    match ← FetchConfig.fetch invite services.configRequest services.stderr
        (configLimits.withTimeouts timeouts) with
    | .error e => return .error e
    | .ok result => return .ok (ordinaryOutput result.pretty path false)
  | .generateInvoice address input comment path timeouts => do
    let refused := (if (GenerateInvoice.addressUrl address).isOk then [] else [address]) ++
      if (parseBitcoinOrFiat input).isOk then [] else [input]
    if nameRepeats path refused then return .error .ecashName
    unless ← plausibleOutputPath path do return .error .outputFailure
    let parsed ← match parseBitcoinOrFiat input with
      | .error e => return .error e | .ok parsed => pure parsed
    let amounts ← match ← convertAmounts services #[parsed] .millisat timeouts with
      | .error e => return .error e | .ok amounts => pure amounts
    let some amount := amounts[0]? | return .error .invalidArguments
    match ← GenerateInvoice.fetch address amount comment services.lnurlRequest timeouts services.warn with
    | .error e => return .error e
    | .ok result => return .ok (ordinaryOutput result.pretty path false)
  | .estimateFee request chain path timeouts => do
    let quote ← match ← Augur.fetch request chain timeouts with
      | .ok quote => pure quote
      | .error error => return .error error
    if let some text := Augur.highFee quote then services.warn text
    return .ok (ordinaryOutput quote.json.pretty path false)
  | .moveUtxos args => do
    if let .error error := ← checkOutputs args.output args.psbtOutput then return .error error
    if args.feeRate.isNone && args.fee.isNone && args.augur.isNone then
      return .error (.onchain "missingFee: Specify either --fee-rate or --fee")
    if let .error error := Augur.checkFeeMethods args.feeRate.isSome args.fee.isSome args.augur.isSome then
      return .error error
    unless ListUtxos.networkValid args.network do
      return .error (.onchain "invalidNetwork: Expected mainnet, bitcoin, testnet, signet or regtest")
    if args.walletFile.isSome then
      return .error (.onchain "unsupportedWalletFile: PSBT wallet-file routing requires BDK")
    if args.descriptor.isSome && args.rpc.bitcoinDir.isSome then
      return .error (.onchain "unsupportedBackend: descriptor with bitcoin-dir requires BDK")
    if args.descriptor.isSome then services.warn descriptorIgnored
    if let .error error := PsbtCommands.validateDescriptors false args.inputs then return .error error
    if args.augur.isSome then
      if let .error error := PsbtCommands.validateExplicitInputs args.inputs then return .error error
      let .ok net := PsbtCli.network args.network | return .error .invalidArguments
      unless (Bitcoin.Address.decodeScript net args.destination).isOk do
        return .error (.onchain "invalidDestination: Expected an address on the selected network")
    let maximumResult ← match args.maxAmount with
      | none => pure (.ok none)
      | some text => do pure ((← maximumWith services text args.timeouts).map some)
    let maximum ← match maximumResult with
      | .error e => return .error e
      | .ok maximum => pure maximum
    if args.augur.isSome && maximum.any (fun cap => cap.msat == 0) then
      return .error MoveUtxos.emptySelection
    let (client, quote) ← match ← prepareFeeClient services args.rpc args.timeouts
        args.augur args.allowHighFee with
      | .ok prepared => pure prepared
      | .error error => return .error error
    let args := { args with feeRate := (quote.map (·.rate)).or args.feeRate }
    match ← services.move client args maximum with
    | .error e => return .error e
    | .ok result => return .ok (psbtOutput result quote args.output args.psbtOutput)
  | .createPsbt args => do
    if let .error error := ← checkOutputs args.output args.psbtOutput then return .error error
    if args.augur.isSome then
      unless args.funded do return .error .invalidArguments
      if let .error error := Augur.checkFeeMethods args.feeRate.isSome
          (args.confTarget.isSome || args.estimateMode.isSome) true then return .error error
      if let .error error := PsbtCommands.validateExplicitInputs args.inputs then return .error error
    unless ListUtxos.networkValid args.network do
      return .error (.onchain "invalidNetwork: Expected mainnet, bitcoin, testnet, signet or regtest")
    if args.walletFile.isSome then
      return .error (.onchain "unsupportedWalletFile: PSBT wallet-file routing requires BDK")
    if args.descriptor.isSome && args.rpc.bitcoinDir.isSome then
      return .error (.onchain "unsupportedBackend: descriptor with bitcoin-dir requires BDK")
    if args.descriptor.isSome then services.warn descriptorIgnored
    if args.funded && args.inputs.isEmpty then
      return .error (.onchain "missingInputs: Provide inputs for Core funded PSBT creation")
    if let .error error := PsbtCommands.validateDescriptors args.funded args.inputs then return .error error
    let .ok net := PsbtCli.network args.network | return .error .invalidArguments
    let outputs ← match ← outputsWith services args.outputs args.timeouts net args.augur.isSome with
      | .error e => return .error e
      | .ok outputs => pure outputs
    let (client, quote) ← match ← prepareFeeClient services args.rpc args.timeouts
        args.augur args.allowHighFee with
      | .ok prepared => pure prepared
      | .error error => return .error error
    let args := { args with feeRate := (quote.map (·.rate)).or args.feeRate }
    match ← services.psbt client args outputs with
    | .error e => return .error e
    | .ok result => return .ok (psbtOutput result quote args.output args.psbtOutput)
  | .listUtxos args => do
    unless ← plausibleOutputPath args.output do return .error .outputFailure
    unless ListUtxos.networkValid args.network do
      return .error (.onchain "invalidNetwork: Expected mainnet, bitcoin, testnet, signet or regtest")
    if args.descriptor.isSome && args.rpc.bitcoinDir.isSome then
      return .error (.onchain "unsupportedBackend: descriptor with bitcoin-dir requires BDK")
    if args.descriptor.isNone && args.addresses.isNone && args.walletFile.isNone then
      return .error (.onchain "missingSource: Provide descriptor, addresses or wallet-file")
    -- Core takes an empty list of addresses to mean every address of its wallet.
    if args.descriptor.isNone && args.addresses.any (ListUtxos.splitAddresses · |>.isEmpty) then
      return .error (.onchain "missingAddresses: --addresses names no address")
    let wallet ← match args.walletFile with
      | none => pure none
      | some path =>
        let content ← try services.readFile path catch _ =>
          return .error (.onchain "walletReadFailure: Cannot read wallet export")
        match Frozenkrill.parse content with
        | .error _ => return .error (.onchain "invalidWallet: Invalid frozenkrill export")
        | .ok wallet => pure (some wallet)
    let client ← try services.coreClient args.rpc catch _ =>
      return .error (.onchain "rpcTransport: Cannot initialize Core client")
    let client := { client.withTimeouts args.timeouts with warn := services.warn }
    match ← services.listUtxos client args wallet with
    | .error e => return .error (.onchain e.message)
    | .ok result => return .ok (ordinaryOutput result.pretty args.output false)
  | .version => pure (.ok { stdout := (Lean.Json.mkObj [("version", .str version)]).compress ++ "\n" })
  | .help text => pure (.ok { stdout := text ++ "\n" })
  | .convert input unit timeouts => convertWith services input unit timeouts
  | .decodeEcash file path => do
    let .ok text ← lightningInput services file true | return .error .inputFailure
    -- The report goes to a new file only once it exists, so `-o` cannot overwrite the ecash.
    try services.stderr EcashCli.warning catch _ => pure ()
    if nameRepeats path [text] then return .error .ecashName
    return (EcashCli.decode text).map fun report => match path with
      | none => { stdout := report ++ "\n" }
      | some path => { file := some (path, report ++ "\n") }
  | .decodeInvite input path =>
    executeDecoder services input path (fun text => (InviteCli.decode text).map InviteCli.render)
      InviteCli.secrets
  | .encodeInvite input skipSecret path => do
    let .ok text ← lightningInput services (some input) true | return .error .inputFailure
    let invite ← match InviteCli.encode text skipSecret with
      | .ok invite => pure invite
      | .error e => return .error e
    -- `--skip-api-secret` leaves the secret out of the invite, but it is still in the input. The invite with
    -- the secret is not compared then: it begins like the one without, which may be the name.
    if nameRepeats path (InviteCli.jsonSecret text ++ InviteCli.secrets invite) then return .error .ecashName
    return .ok { ordinaryOutput (invite ++ "\n") path false with secret := !(InviteCli.secrets invite).isEmpty }
  | .decodePsbt input net path => do
    let net ← match PsbtCli.network net with
      | .ok net => pure net
      | .error e => return .error e
    let text ← try
      match input with
      | none => pure (← services.readStdin)
      | some value => textOrFile services value
      catch _ => return .error .inputFailure
    let text ← match PsbtCli.decode text net with
      | .ok text => pure text
      | .error e => return .error e
    return .ok (ordinaryOutput (text ++ "\n") path false)
  | .checkSigned original signed path => do
    let read (name value : String) : IO (Except Error String) := do
      try return .ok (← if value == "-" then services.readStdin else textOrFile services value)
      catch _ => return .error (.onchain
        s!"{Error.inputFailure.message} ({name}); a binary PSBT must be turned into Base64 first")
    -- An original that cannot be read is reported before anything is asked of standard input.
    let original ← match ← read "the original" original with
      | .ok original => pure original
      | .error e => return .error e
    let signed ← read "the signed transaction" signed
    return do
      let report ← CheckSigned.check original (← signed)
      return ordinaryOutput (report ++ "\n") path false
  | .decodeInvoice input path => executeDecoder services input path LightningCli.decodeInvoice
  | .decodeOffer input path => executeDecoder services input path PaymentLinks.decodeOffer
  | .decodeUri input path => executeDecoder services input path PaymentLinks.decodeUri
  | .decodeLnurl input path => executeDecoder services input path LightningCli.decodeLnurl
  | .encodeInvoice input key path => do
    let .ok text ← lightningInput services input true | return .error .inputFailure
    let key ← match key with
      | .literal hex => pure hex
      | .file source =>
        -- No error names the file's content or the exception, so none can echo the key.
        try pure (← if source == "-" then services.readStdin else services.readFile source).trimAscii.toString
        catch _ => return .error .keyReadFailure
    if nameRepeats path [key] then return .error .ecashName
    let invoice ← match LightningCli.encodeInvoice text key with
      | .ok invoice => pure invoice
      | .error e => return .error e
    return .ok (ordinaryOutput invoice path true)
  | .mnemonic words path => do
    let .ok size := entropyBytes words | return .error .invalidWordCount
    let entropy ← try services.entropy size catch _ => return .error .entropyFailure
    if entropy.size != size then return .error .shortEntropy
    let .ok ws := Bitcoin.Bip39.entropyToMnemonic entropy | return .error .shortEntropy
    let text := (Lean.Json.mkObj [("mnemonic", toJson (String.intercalate " " ws)),
      ("words", toJson words), ("entropy_bits", toJson (size * 8))]).compress ++ "\n"
    return .ok (match path with
      | none => { stdout := text }
      | some p => { file := some (p, text) })

/-- All diagnostics are fixed messages: no IO exception can disclose output. -/
def reportError (services : Services) (error : Error) : IO UInt32 := do
  try services.stderr (error.message ++ "\n") catch _ => pure ()
  return 1

/-- The services, with every file they read for the command noted in `inputs`: standard input, the
files named by arguments, Bitcoin Core's cookie and the price cache. -/
def Services.noting (services : Services) (inputs : IO.Ref (List String)) : Services :=
  let note := fun (path : String) => inputs.modify (path :: ·)
  let client := fun (open_ : RpcFlags → IO CoreRpc.Client) (flags : RpcFlags) => do
    if let some directory := flags.bitcoinDir then note (CoreRpc.cookiePath directory).toString
    open_ flags
  { services with
    readStdin := do note "/dev/stdin"; services.readStdin
    readFile := fun path => do note path; services.readFile path
    coreClient := client services.coreClient
    dca := { services.dca with
      client := client services.dca.client
      noteCache := fun path => do note path.toString; services.dca.noteCache path } }

def runWith (version : String) (services : Services) (args : List String)
    (configLimits : FetchConfig.Limits := {}) : IO UInt32 := do
  let cmd ← match parseCommand args with
    | .error e => return ← reportError services e
    | .ok cmd => pure cmd
  let inputs ← IO.mkRef []
  match ← execute version (services.noting inputs) configLimits cmd with
  | .error e => reportError services e
  | .ok out =>
    try
      if let some (path, text) := out.file then services.writeFile path text
      let write := if out.secret then services.writeSecretFile else services.writeOrdinaryFile
      for (path, text) in out.rawPsbtFile.toList ++ out.ordinaryFile.toList do
        write path text (← inputs.get)
      if !out.stderr.isEmpty then services.stderr out.stderr
      if !out.stdout.isEmpty then services.stdout out.stdout
      return 0
    catch e => reportError services (match e with
      | .alreadyExists .. => if out.file.isSome then .outputPathExists else .outputIsInput
      | _ => .outputFailure)

/-- Future fee registrations share this refusal boundary, before backend action. -/
def runFeeWith (services : Services) (input : String)
    (consume : Bitcoin.Amount → IO UInt32) : IO UInt32 :=
  match parseFee input with
  | .error e => reportError services e
  | .ok a => consume a

end Cyberkrill
