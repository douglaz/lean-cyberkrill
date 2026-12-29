# Migrating from cyberkrill

This guide is for people and scripts that use
[cyberkrill](https://github.com/douglaz/cyberkrill) at commit
`27cad1faba86260b06665a89f0af5134d23525c2`, the Reference this port follows. The port keeps the
command names, flags, defaults and JSON field names. What it adds, refuses or does differently is
below. [Differences from the Reference](reference-differences.md#differences-from-the-reference)
gives the reasons in full. [Equivalence](verification-and-proofs.md#equivalence) describes how
`scripts/equivalence-run.sh` compares the two programs' offline commands on published vectors.

## The 16 ported commands

| Command | Notes for migration |
|---|---|
| `version` | Prints `{"version":"1.8.0"}`, the port's own version. The Reference at that commit prints `0.2.0`. |
| `convert-amount` | Exact amounts. Fiat goes through nine price feeds with a quorum of three, as in the Reference. Takes `--timeout` and `--connect-timeout`. |
| `generate-mnemonic` | Same JSON (`mnemonic`, `words`, `entropy_bits`). `-o` creates a new owner-only file. |
| `ln-decode-invoice` | Stricter BOLT #11 checks. |
| `ln-encode-invoice` | Signs the invoice JSON with `-k`, as the Reference does, or with a key read from `--private-key-file` (a path, or `-` for stdin). |
| `ln-generate-invoice` | Checks the invoice the service returns. Takes the time-limit flags. |
| `ln-decode-lnurl` | Stricter URL checks. Never fetches the URL. |
| `fm-decode-invite`, `fm-encode-invite` | Follow Fedimint's format; `--skip-api-secret` works as in the Reference. An invite with an API secret that the Reference or cyberkrill 1.1 or earlier wrote [must be written again](#invites-with-an-api-secret). `fm-decode-invite` also reads `fedimint…` invites. |
| `fm-fetch-config` | Falls back to JSON-RPC for guardians that do not serve `/config`, and checks the federation ID against the guardians' `api_endpoints`. Sends the invite's API secret to its guardians. Takes the time-limit flags. |
| `onchain-decode-psbt` | Also decodes version 2 PSBTs; shows only values the PSBT justifies. |
| `onchain-list-utxos` | Bitcoin Core only; `--wallet-file` works. |
| `onchain-create-psbt`, `onchain-create-funded-psbt`, `onchain-move-utxos` | Check Core's PSBT against the request before printing it; fee units are required; high fees are refused. |
| `onchain-dca-report` | Bitcoin Core only, with a CoinGecko price cache. |

## Not ported

- **Hardware wallets**: every `hw-` command of the Reference (Tapsigner, Satscard, Coldcard,
  Trezor, Jade) is absent.
- **The MCP server** (`mcp-server`) is absent.
- **Electrum, Esplora and the BDK routes**: `--electrum` and `--esplora` on `onchain-dca-report`,
  and `--descriptor` together with `--bitcoin-dir` on `onchain-list-utxos`,
  `onchain-create-psbt`, `onchain-create-funded-psbt` and `onchain-move-utxos`, are refused with
  `unsupportedBackend` (`onchain-dca-report` requires `--descriptor` and accepts `--bitcoin-dir`
  for cookie authentication). Without `--bitcoin-dir` the three commands that create PSBTs ignore
  `--descriptor`, as the Reference does, with a warning on stderr (`descriptorIgnored`): it chooses neither
  coins nor change. They refuse `--wallet-file` with
  `unsupportedWalletFile`. The five on-chain commands that talk to a node (`onchain-list-utxos`,
  `onchain-create-psbt`, `onchain-create-funded-psbt`, `onchain-move-utxos`, and
  `onchain-dca-report`) use Bitcoin Core over RPC; `onchain-decode-psbt` runs offline.

## Differences a user or a script will meet

### Output and exit status

- JSON is printed compact on one line; the Reference pretty-prints it. Key order can differ. Parse
  the JSON rather than matching text.
- Error messages are worded differently and start with a name such as `feeUnitRequired:`. A failed
  command exits 1, usage errors included; the Reference exits 2 on a usage error. Test for success
  or failure, not for a particular message or non-zero status.
- A flag given twice is refused, except `--inputs` on `onchain-create-psbt`,
  `onchain-create-funded-psbt` and `onchain-move-utxos`, which may be repeated.
- When Bitcoin Core refuses a call, the error names Core's code and message:
  `rpcError: Core rejected the request (code -5): Invalid address`. The message is put on one line,
  without escape sequences or other control characters, and cut at 200 characters.

- `--rpc-user` without `--rpc-password` or the reverse (`rpcCredentials`), a `.cookie` file that cannot be read
  (`rpcCookie`), and one file for both `-o` and `--psbt-output` (`outputConflict`) are refused before any
  request to Core. Up to `v1.5.1` the first two asked Core without credentials, and in the last the report replaced
  the raw PSBT. Only `onchain-dca-report` without any of these flags still asks without credentials when
  `$HOME/.bitcoin` holds no cookie, now with a warning.

### Amounts and fees

- **Fee units are required.** `--fee-rate` and `--fee` need a unit, for example `--fee-rate 15sats`
  (sat/vB) or `--fee 1000sats`. A bare number is refused with `feeUnitRequired`; the Reference
  reads it as BTC, so `--fee-rate 15` there means 1.5 billion sat/vB.
- Amounts are exact integers of millisatoshis and prices exact decimals. The Reference computes in
  binary64, so its last digits can differ.
- Precision below one millisatoshi is refused, as are exponent forms (`1e-3`), `inf`, `nan` and
  `infinity`.
- A fee from `--fee-rate` is the exact product of size and rate, rounded half up to a whole
  satoshi (110 vB at 1.15 sat/vB is 127 sats here, 126 in the Reference).
- The Reference sizes every input in `onchain-move-utxos` as P2WPKH and assumes a 22-byte output
  script. The port predicts the size from the selected coins and the destination script. If a
  coin's size is unknown, use `--fee` to give the total.
- `onchain-move-utxos` works on a node without `txindex=1` as long as the coins are unspent. The Reference
  needs the index for confirmed coins, and so do versions up to `v1.5.1`. Without the index,
  value and script of a confirmed coin are the node's word, as with `onchain-create-psbt`.

### `generate-mnemonic`

- Without `-o` the mnemonic goes to standard output, as in the Reference; there is no separate flag
  to allow that.
- `-o FILE` creates a new file with mode `0600` and refuses a path that already exists
  (`outputPathExists`). The Reference overwrites the file with default permissions.
- Error messages are fixed texts, so a failure never repeats the mnemonic.

### Output files

A command replaces an ordinary output file only after its result is ready and fully written.
Missing output folders and output paths that name directories are still caught before a request
by the commands that check their paths early. When a symbolic link is the final component and its
target is inside a missing folder, the command fails when writing the result. With `-o link/report`,
if `link` points to a missing folder, the command refuses the path before the request.
An ordinary output file that is also an input of the command is refused (`outputIsInput`); the Reference
overwrites it.
A new file for an invite with an API secret has mode `0600`; the Reference and versions up to `v1.5.1` use
the default permissions.
[Output files](cli-usage.md#output-files) lists what counts as an input, the direct-write cases and
private files.

### PSBTs

- **Version 2 PSBTs** (BIP370) are decoded; the Reference fails on them.
- Refused where the Reference accepts: non-canonical CompactSize key types and proprietary
  subtypes, a global extended key whose path length differs from its depth, and version 2 fields
  in a version 0 PSBT.
- `onchain-decode-psbt` gives an input a value only when the PSBT justifies it. `total_input_value`
  is `null` when an input has no value, and `fee` is `null` unless every input has one and the
  inputs cover the outputs. The Reference prints 0 when the outputs exceed the inputs. An input that asks
  for a signature hash type has a `sighash_type`, which the Reference leaves out.
- **The three commands that create PSBTs check Bitcoin Core's answer** before printing or writing
  anything:
  - `psbtRequestMismatch`: the PSBT is not the transaction asked for. All three require locktime
    zero. `onchain-create-psbt` and `onchain-move-utxos` require the requested inputs, in order,
    with final sequences (`0xffffffff`), and the requested outputs.
    `onchain-create-funded-psbt` lets the wallet add inputs and choose sequences, and allows one
    change output at the position Core reports.
  - `psbtSighashType`: an input asks for a signature of a hash type other than ALL or DEFAULT.
  - `psbtFeeMismatch`: the input values the PSBT carries do not give the fee reported, or a funded
    PSBT lacks an input value.
  - `duplicateInput`: an outpoint given twice, or once and again through a descriptor.
  - `duplicateOutput`: a recipient given twice in `--outputs`. The Reference pays the last amount alone.
  - `insufficientFunds`, `wholeSatRequired`.
  - `feeTooHigh`: a fee above **10,000 sat/vB**, Bitcoin Core's own default ceiling, for the size
    predicted from the inputs and outputs. **`--allow-high-fee`** accepts it.
  - `augurFeeLimit`: a [quote from an Augur server](cli-usage.md#augur-fee-quotes) above 10 sat/vB that is
    also above 5 times Bitcoin Core's estimate, or for which Core has no estimate. `--allow-high-fee` accepts
    it too.
  - A refusal leaves both output files alone. A successful command saves the raw PSBT before its report.
- **`--network` matters on these commands.** The addresses are read for the network it names
  (default `mainnet`). A regtest, testnet or signet address needs its `--network`; the Reference
  ignores the flag there.
- `fee_sats` of `onchain-create-psbt` is inputs less outputs, from the PSBT's input values or the
  node's answer for each input. The Reference prints 0, or with `--fee-rate` a prediction the PSBT
  need not pay. `--fee-rate` is still accepted there and changes nothing, with a warning (`feeRateIgnored`).
- The JSON of `onchain-move-utxos` also has `selected_total_sats` and `output_sats`. With
  [`--max-amount`](cli-usage.md#moving-coins) the port sends all the coins it took, less the fee, and warns
  when they are worth more than the value (`maxAmountExceeded`). The Reference sends at most the value and
  leaves the rest to the miner. A warning also names an output below the default dust limit
  (`outputBelowDust`).
- See [Signing](cli-usage.md#signing) for the hand-off to a signer.

### Lightning and LNURL

- BOLT #11: the signing hash covers the invoice as written, as the specification says. On an
  invoice whose amount has leading zeros the Reference, which hashes a re-encoding, recovers a
  different payee key.
- BOLT #11: non-canonical padding in a byte-valued field (`nonCanonicalPadding`) and leading zeros
  in `x`, `c` or `9` (`leadingZero`) are refused.
- LNURL: URLs may be `http` or `https` with an ASCII domain name or a plain dotted IPv4 address.
  User info, IPv6, other IPv4 spellings, non-ASCII and `xn--` hosts are refused with
  `unsupportedUrlForm`, other schemes with `unsupportedScheme`. The same applies to the URL a
  Lightning address turns into.
- `ln-generate-invoice` asks no `http` URL once a request has gone over HTTPS: a service that names such a
  callback, or redirects to one, is refused with `lnurlInsecureUrl`. The Reference follows it.
- `ln-generate-invoice` verifies the service's invoice: its amount must be the one asked for,
  its description hash the SHA-256 of the service's metadata (LUD-06), and it must not have expired more than
  ten minutes ago by this computer's clock. Otherwise it fails with `lnurlInvoiceMismatch`. The Reference
  does not check. An invoice for a test network is printed with a warning on stderr (`lnurlTestNetwork`),
  since the address does not say which network it is for. The service's limit on `--comment` is counted in
  characters (LUD-12), where the Reference counts bytes.
- `ln-encode-invoice` also reads the signing key from a file, `--private-key-file <path>`, or from
  stdin, `--private-key-file -`, so it stays out of the process arguments; surrounding whitespace
  is trimmed. `-k` keeps working. Both together are refused (`privateKeyConflict`), as is reading
  the key and the invoice JSON both from stdin (`stdinConflict`); an unreadable key file fails with
  `keyReadFailure`. No error repeats the key.
- `ln-encode-invoice` writes the `features` listed, or refuses them with `invoiceFeatures`. It refuses
  `description` together with `description_hash` (`descriptionConflict`), and a `timestamp` that is not the
  time in `timestamp_millis` (`timestampMismatch`). The Reference and versions up to `v1.5.1` accept all three
  and leave something out. A script that sends `"features": []` must now
  [list the features](cli-usage.md#encoding-an-invoice).
- `ln-encode-invoice` refuses a `destination` that is not the signing key's public key, with
  `destinationMismatch`. The Reference signs such an invoice, which no payer accepts.

### Time limits

Every command that makes a request takes `--connect-timeout <DURATION>` and `--timeout <DURATION>`:
`convert-amount`, `ln-generate-invoice`, `fm-fetch-config`, `onchain-list-utxos`,
`onchain-create-psbt`, `onchain-create-funded-psbt`, `onchain-move-utxos` and `onchain-dca-report`.
A duration is `500ms`, `10s` or a bare number of seconds, from `1ms` to `3600s`; anything else, zero
included, is refused with `invalidTimeout` before any request. The Reference has no such flags, sets
no limit on invoice and guardian requests, and 30 seconds on a DCA price lookup. The port's defaults
are under [Time limits](cli-usage.md#time-limits). They include 2 seconds per invoice request and
60 seconds per guardian request. A slow service that the Reference waited for can now time out
(`rpcTimeout`, `fmTimeout`, `dcaHistoryTimeout`, or `timeout` in a transport error); raise
`--timeout` if needed. A reply to an invoice, guardian, Bitcoin Core or price-history request may
be at most 1 MiB, except that Core's answer to `listunspent`, `getrawtransaction` and `scantxoutset` may
be 16 MiB. A larger answer from Core is refused with `rpcTooLarge`, which names the limit; up to `v1.5.1`
that was `rpcTransport`, and only `scantxoutset` had the higher limit.

### HTTPS certificates and the static binary

- HTTPS requests trust the bundle `SSL_CERT_FILE` names. When it is unset or empty, the first
  existing path in the [certificate search order](cli-usage.md#https-certificates) is used.
  With none of them an HTTPS request fails before connecting. On a system that keeps its
  bundle elsewhere, set `SSL_CERT_FILE`.
- Proxy environment variables are ignored.
- HTTP and TLS are Rust (ureq with rustls and ring) in both the default and the static binary.
  Requests use HTTP/1.1 only.

### `onchain-dca-report`

- Bitcoin Core only (see "Not ported"). It also takes `--rpc-url`, `--rpc-user` and
  `--rpc-password`. The Reference takes only `--bitcoin-dir` and always uses HTTP on the IPv4
  loopback address at port 8332. With none of the credentials flags the cookie is read from
  `$HOME/.bitcoin`, and the command fails with `dcaHome` when `HOME` is unset. Core needs
  `txindex=1`.
- Prices come from CoinGecko's history, one lookup per purchase day, 300 ms apart, with at most ten
  redirects, sending `User-Agent: cyberkrill/1.8.0`. Today's price is required
  (`dcaCurrentPrice`). A day without a price leaves `price_at_purchase` and `cost_basis` `null`
  with a warning on stderr. The error and the warning name the HTTP status when it is not a success,
  which the Reference does not. Such a coin is left out of `unrealized_profit` and `profit_percentage`,
  where the Reference counts its whole value as profit. The `metrics` fields `unpriced_count` and
  `unpriced_btc`, which the Reference does not have, say how much is left out.
- CoinGecko's unauthenticated history can refuse days more than a year old. A cache entry for that
  day supplies the price. `--cache-dir` keeps one file per day,
  `btc_<currency>_<YYYY-MM-DD>.json`, of at most 1 MiB, holding `date`, `currency` and `price`; an
  unreadable or mismatched cache file stops the report (`dcaCache`).
- `--currency` is one to sixteen ASCII letters or digits (`invalidCurrency` otherwise).
- Figures are exact decimals; a repeating quotient is printed to 24 places. The Reference computes
  in binary64.
- With `-o` the file is written only once the whole report exists.

### Invites with an API secret

The Reference, and this port up to version 1.1, wrote the API secret of a `fed1…` invite without the length
Fedimint puts before it. Fedimint refuses almost every such invite, and now `fm-decode-invite` and
`fm-fetch-config` do too. Write it again with `fm-encode-invite` from the original JSON, or ask the
federation for a new invite. A few of the old invites happen to parse, with another secret, so do not
rely on the refusal to find them. Invites without a secret are not affected.

A damaged `fed1…` invite is refused. The Reference scans it for guardian addresses and can report a
federation ID nobody wrote.

### Other services

- Before listing a descriptor's coins, the port asks Core to import the descriptor with a request
  Core 31.1 accepts; the Reference's import is refused by Core 31.1, so it lists only coins the
  wallet already watched. When Core refuses the port's request, a warning on stderr
  (`descriptorNotImported`) says so and the command goes on; the Reference and versions up to `v1.5.1`
  say nothing.
- `onchain-create-funded-psbt` refuses to send change to an address of the descriptor that the loaded wallet
  does not watch (`changeNotWatched`).
- `fm-fetch-config` asks each guardian for `/config`, as the Reference does, and when a guardian
  answers with an error status or as a JSON-RPC server, asks for `client_config` by JSON-RPC. The
  Reference fails on such guardians.
- `fm-fetch-config` asks the next guardian when it refuses a guardian's configuration, and then warns
  (`fmGuardianSkipped`). The Reference and versions up to `v1.5.1` stop at the first.
- `fm-fetch-config` recomputes the federation ID from the configuration's `api_endpoints`, as
  Fedimint derives it, and refuses a configuration whose ID is not the invite's
  (`fmFederationIdMismatch`) or whose endpoints are malformed (`fmInvalidApiEndpoints`,
  `fmInvalidPeerId`). This binds the returned `api_endpoints` to the invite's federation ID, so a
  guardian cannot substitute another federation's endpoint set (other fields in the reply, such as
  `modules`, are not covered by that hash).
  The Reference checks only a `federation_id` the reply states, and warns
  `Could not verify federation ID from config` when there is none; the port still does for a
  `/config` reply whose endpoints are URLs alone.

## Using the libraries

The Reference is one Rust program. Here the Bitcoin, Lightning and Fedimint code is also four pure
Lean libraries (`sha256`, `bitcoin`, `lightning`, `fedimint-invite`) that another Lake project can
require by path, without C libraries or environment variables; each package's README lists its
entry points and what its `ProofPin` module guarantees. [`examples/consumer`](../examples/consumer)
is such a project.
