# Verification and proofs

## How behaviour is checked

A behaviour is checked by a Proof or by an End-to-end test against a Real service, and by nothing in
between. There are no stand-in servers, no captured outputs and no committed records of past runs.

- **Offline commands** rest on the library proofs and on Published vectors, valid and invalid: FIPS
  180-4 and CAVP, BIP32, BIP39, BIP173, BIP174, BIP321, BIP340, BIP350, BIP370, BIP371, BOLT #1, BOLT #11, BOLT #12,
  and Wycheproof. RIPEMD-160 uses the authors' messages with expected digests from OpenSSL.
  The Lean kernel checks lightweight vectors when the library builds. Heavy vectors and vectors
  that need native code run in `lake test`.
- **Bitcoin Core commands** are checked by the Local suite on every change
  (`packages/cyberkrill/CyberkrillTests/LocalSuite.lean`). It starts regtest Bitcoin Core twice, once
  with cookie authentication and once with a user and password, and runs the built binary against
  it. The node's data is in memory (`/dev/shm`, about 20 MiB) when the host offers it, else in the
  temporary directory, and is removed even when the suite's own process is killed. The node makes
  every wallet, key and address during the run, and the wallet exports for `--wallet-file` are
  written from its public keys; nothing is committed. Bitcoin Core judges the
  result: each PSBT from `onchain-create-psbt`, `onchain-create-funded-psbt` and `onchain-move-utxos`
  is decoded, signed, finalized, accepted and mined by Core, and the suite checks the fee Core
  measures against the fee the command reported. It also checks the refusals that write no PSBT:
  addresses of another network, an input given twice, outputs above the inputs and a fee above the
  ceiling, with `--allow-high-fee` accepting the last. A real Augur server quotes rates below the node's
  minimum, above 10 sat/vB before and after Core has an estimate, and above 5 times that estimate. PSBTs that differ from the request cannot
  come from an honest node, so `lake test` builds them with the library and hands them to the
  functions that judge Core's answer. `onchain-list-utxos` is checked by address, by descriptor and by
  wallet export against coins the suite paid. The refusals are checked too: wrong credentials, a
  port with nothing behind it, `--wallet-file` on the PSBT commands, and `--descriptor` with
  `--bitcoin-dir`.
  - A 2-of-2 multi-signature wallet with one multipath selector for each key pays, gets its change at the
    second path of both keys, lists it and moves it. Change that earlier versions sent elsewhere is found
    and moved home as [CLI usage](cli-usage.md#change-made-by-v100-to-v150) says.
  - `onchain-check-signed` reads what Core's wallet returns for P2WPKH, P2TR, P2PKH and P2SH-P2WPKH coins, as
    a partly signed PSBT, a final PSBT and final hex. Hash type ALL is accepted. `NONE`, `SINGLE` and
    `ALL|ANYONECANPAY`, another transaction and the unsigned original are refused. `lake test` changes each
    compared field in turn and runs the published BIP174 and BIP371 signed vectors.
  - `onchain-dca-report` runs there against coins of known days: before any other block the suite
    mines three, each with the node's clock set to a day in 2024. Every price the report needs is
    already in `--cache-dir`, so it reaches nothing but the node. The suite checks the exact cost
    basis, profit and loss for one address and for both branches of a descriptor, both ways of
    authenticating, the order of Core's RPC calls as the node's own log records them, `-o`, and
    the refusals, which leave no output file.
  - The warning for a day without a price cannot be shown there: without a cache file the price
    must be looked up, and the Local suite reaches no service. `lake test` shows it against the
    localhost endpoint answering 429, whose status the warning names.
- **Internet commands** are checked by the Live suite, daily and on demand
  (`packages/cyberkrill/CyberkrillTests/LiveSuite.lean`). It converts fiat amounts through the public
  price feeds and accepts any price between 100 and 10,000,000 per bitcoin, asks an LNURL-pay
  service for an invoice of 1000 satoshis and decodes it, and fetches a federation's configuration
  from a guardian whose invite names it by a `wss://` URL. It runs `onchain-dca-report` on a coin
  that a throwaway regtest node mined a moment before and accepts any price CoinGecko's history
  gives for today between 100 and 10,000,000, with one purchase and a cache file written. It checks
  sanity, not exact output, sends no funds, never pays the invoice, and never blocks a change: a
  failed scheduled run opens one issue, and later failures comment on it.
- The localhost endpoint in `packages/http-rust/test` exercises the native binding (timeouts, size
  limits, TLS, certificate selection, proxy variables, interim response heads, bare line feeds,
  trailers, repeated and non-UTF-8 fields, bodies cut short). It stands for no
  service: it echoes the request, and a path can ask it to wait, to answer with a status or to
  redirect. The app's `lake test` uses those controls to show that each command's time limits hold
  and that a price lookup follows only the final response head.

### Equivalence

Someone who works with the Reference can work with the port: the same commands, flags and defaults, the
same JSON field names and values for valid input, and the same success or failure. Wording, layout, key
order, behaviour on malformed input and the Reference's bugs are not part of it. See
[Differences from the Reference](reference-differences.md#differences-from-the-reference).

`scripts/equivalence-run.sh [<lean-binary> [<rust-binary>]]` runs both programs' offline commands
(`version`, `convert-amount` without fiat, `ln-decode-invoice`, `ln-encode-invoice` with the BOLT #11
example key, `ln-decode-lnurl`, `fm-decode-invite`, `fm-encode-invite`, `onchain-decode-psbt` and
`generate-mnemonic`) on the published vectors in this repository and on inputs it writes out, inside
a network namespace with only the loopback interface and a temporary `HOME`. It builds whichever
binary it is not given: `.#default` and the Reference's own flake. It compares parsed JSON values
and success or failure, labels each row `EQUAL` or `DOCUMENTED_DIFF` (naming the documented difference)
or `MISMATCH`, and exits 1 on any `MISMATCH`. For `generate-mnemonic` it prints only exit statuses
and word counts. No check runs it, and nothing records its output.

### The proof bar

A theorem is written only when it rules out a wrong answer a command could give. Reviewers ask ten
questions of the elaborated statement; [`AGENTS.md`](../AGENTS.md) says what passes each one.

1. What wrong answer does this rule out, and in which command?
2. Does the statement name the function the command calls?
3. Is that function what the compiler runs?
4. Has the command already established every hypothesis?
5. What does it say about refused input?
6. Does the arithmetic mean what it looks like?
7. Does exactly one answer satisfy the conclusion?
8. What outside the code anchors it?
9. What does it trust?
10. What changed?

Seven checks are mechanical and block a change:

| Check | Where |
|---|---|
| Warning-free build | `lake build --wfail`, and `warningAsError` in every lakefile |
| Standard axioms only, and kernel replay | `lake check` from the app. The gate requires the axiom report and checks every name. Lean resolves the import closure during the source checks. |
| No unlisted `partial`, `unsafe`, `extern`, `csimp`, `native_decide`, `sorry` and the like | `scripts/check-proof-bar.sh` against `scripts/proof-bar-allowlist.txt` |
| Witnesses that conditional theorems apply, and that refusals refuse | `Vectors` module of each library (`ProofPin` in `sha256`); beside the theorems in the app |
| Published vectors in the kernel | `Vectors` module of each library (`ProofPin` in `sha256`) |
| Exact statements of headline theorems | `ProofPin` module of all six libraries and of the app |
| Core lints | `lake lint --builtin-lint`, with `linter.extra` on |

`lake check` runs without its own sandbox, because that sandbox hides the neighbouring packages a
package depends on. The sandbox protects against hostile sources; these are our own, and the Nix build
has a sandbox around the whole check.

## What is proved

**Offers and payment links.** BOLT #12 offer records re-encode to exactly the normalized bytes. The
offer validator accepts precisely when the record types strictly increase, field parsing succeeds,
the cross-field reader rules hold and an amount in millisatoshi is at most 21 million BTC. BIP 321
decimal amounts have exactly the reported satoshi value and obey the 21-million-BTC bound. An accepted link has no unknown required
key, including after percent decoding. The Bitcoin and Lightning packages pin those statements and
check light vectors in the kernel. `lake test` checks all 65 BOLT #12 vectors with the reason for
each refusal, the 26 BIP 321 example URIs, the whole JSON both commands print for a made-up input,
and the network agreement between a link's destinations. Seven refused BOLT #12 vectors break up
before the rule they are named after, so kernel vectors check those rules on inputs of our own. The
addresses in the BIP 321 examples carry invalid checksums, so kernel vectors check the repeated-key
and segwit-network rules separately.

The pinned sources are [BOLT #12](https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/12-offer-encoding.md),
[BOLT #1](https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/01-messaging.md)
for BigSize and text, [BOLT #4](https://github.com/lightning/bolts/blob/191462825ae341f0a27098765c075f01ca9bc6c2/04-onion-routing.md)
for blinded paths, and [BIP 321](https://github.com/bitcoin/bips/blob/130b8e0fa7f30fa45532f080b87b8db27a79e46e/bip-0321.mediawiki).

The `ProofPin` module of each library and of the app states its headline theorems in full.

| Library | Headline theorems |
|---|---|
| `sha256` | The compiled `hash` equals the FIPS 180-4 specification, digests are 32 bytes, and `sha256d` is the specification applied twice. |
| `bitcoin` | Hex, Base64, CompactSize, Base58Check, bech32/bech32m, address, transaction, PSBT, BIP39 and SLIP-132 round trips. Accepted Base64 strings and CompactSize values are canonical. Accepted Base58Check and bech32 strings carry a valid checksum. Amounts convert exactly, and precision below one millisatoshi is refused. A PSBT parse is unique and leaves no trailing data. Counted vectors and lists of PSBT maps are read in order, up to the first error (`readMany_succ`, `decodeMaps_succ`). The PSBT commands get the same fields or the same first error in one pass as they would by parsing the Base64 text, checking each map for repeated BIP32 points and decoding the fields again (`parseChecked_eq`). A PSBT input has a value exactly when the PSBT justifies one: a witness output alone gives its declared amount (`inputValue?_witnessUtxo`), while a previous transaction counts only when it hashes to the identifier the input names, and a witness output beside it must agree with it (`inputValue?_nonWitnessUtxo`). A PSBT has a fee exactly when every input has a justified value and the inputs cover the outputs, and the fee plus the outputs is then the exact sum of those values, with no 64-bit wrap (`fee?_spec`). `noInputUtxos` holds exactly when the field-map count matches the inputs and every input omits both `witness_utxo` and `non_witness_utxo` (`noInputUtxos_spec`). `matchesRequest` holds exactly when the locktime is zero and the transaction follows the request. In exact mode this means final input sequences, the same outpoints in order and the same scripts and amounts as a multiset. For a funded request this means distinct input outpoints containing every requested outpoint and the requested outputs after setting aside any change output at its reported position, with the requested change script when specified (`matchesRequest_spec`). A signed transaction has no reported difference from the one built exactly when version, lock time, each input's outpoint and sequence, and each output's script and satoshis are equal, in order and number (`firstChange_eq_none`). `checkSigned` accepts exactly when there is no such difference, no input has two differing justified values, some input holds a signature record or final data, and every signature recognized covers the whole transaction (`checkSigned_ok`), which means a last byte of `0x01` or a 64-byte Schnorr signature (`Signature.coversAll_iff`). The size predicted without witness data is the length `serializeTransaction` gives for the same script lengths (`Fee.strippedSize_eq_serializeTransaction`), and for P2WPKH inputs with 22-byte outputs the predicted weight equals the older P2WPKH estimate (`Fee.transactionWeight_p2wpkh`). A predicted fee is the weight, rounded up to virtual bytes, times the rate, rounded half up to a whole satoshi. |
| `lightning` | Tagged fields, hrp amounts and whole bech32 strings round-trip. Amounts below one millisatoshi and amounts that overflow are refused. The signing hash of a decoded, encoded or signed invoice is the BOLT #11 hash of the text as written. |
| `fedimint-invite` | Consensus bytes and invite codes round-trip, in `fed1…` and in prefixed text. An accepted `fed1…` invite carries a valid bech32m checksum. Both text forms go through one reader, so a payload gives the same invite or the same refusal in either (`decode_sameReader`), and that reader accepts exactly what the writer of the format produces. An invite's guardians are the last one written for each peer id, in peer order (`mergeGuardians_spec`). The total of decoded ecash is the sum over the notes that count, each at its own denomination, and fits in 64 bits: those of the first notes part in v1, all of them in v2. No payload is accepted as both ecash formats. Ecash that the decoder accepts is found inside any other text (`Ecash.holdsEcash_of_decode`). |
| `http-rust` | `HttpRust.parseFinalHeaders` reads a header text that may hold every response head of an exchange. A head ended by CRLF and the same head ended by bare line feeds give the same fields when no line holds a carriage return. Any number of 1xx interim heads before the final head (a 103 Early Hints with its own `Location`, for one) contribute nothing; 101 is final. Lines after the final head's blank line, such as trailers, are ignored. `HttpRust.request` returns the fields `parseFinalHeaders` reads from the final head the native side hands over. |
| `secp256k1` | Strict DER grammar, SEC1 and x-only key checks, compression validity, idempotence and exact tag-04 output, and the refusal and result conditions for ECDSA verification and recovery. `Vectors` checks BIP174 and BIP340 inputs in the kernel. |
| `cyberkrill` | `onchain-move-utxos` selects from the offered entries. With `--max-amount` it takes the shortest prefix, largest first, that reaches the threshold, or all entries if the threshold is out of reach. The output plus the fee equals the exact selected total. A fee at or above that total is refused. A PSBT the command hands on has locktime zero, spends exactly the chosen whole-satoshi inputs in order with final sequences and distinct outpoints, and its one output and the reported fee add up to exactly the input values used to plan the move (`MoveUtxos.accept_conserves`); the two totals in its answer are those values and that output. [What is assumed](#what-is-assumed) says where the values come from. No input of a PSBT that a command hands on asks for a signature of a hash type other than ALL or DEFAULT (`PsbtCommands.SignsAll`, in `PsbtCommands.exact_spec`, `PsbtCommands.funded_spec` and `MoveUtxos.accept_conserves`). The check `ln-generate-invoice` runs on a service's invoice passes exactly when it did not expire more than ten minutes ago, its amount is the amount asked for and its description hash is the SHA-256 of the service's metadata (`GenerateInvoice.verifyInvoice_spec`). After the separate size check on service URLs, the scheme check accepts a supported `https` URL and accepts an `http` URL only while no request has gone over HTTPS (`GenerateInvoice.staysSecure_spec`). Fiat conversion requires a matching currency and a positive price with valid denominators. It rounds the exact quotient once, to the precision asked for: half up to a millisatoshi or to a satoshi, or down to a satoshi. The nearest millisatoshi and the result must fit in 64 bits, and nonzero fiat must produce a positive result. No function the app defines is `partial`. A frozenkrill export, an invoice file and an invite file pass only as one JSON value with no trailing data, no known field written twice and no lone surrogate where a string is read; an unsigned field passes only when written in digits. `Frozenkrill.parseValue` refuses an export under another wallet name, and `CoreRpc.decodeValue` returns the `result` field of a JSON object if and only if `result` is present and `error` is absent or null. An `error` that is present and not null is refused with the code and message it carries (`CoreRpc.decodeValue_rpc`). The comparison an Augur quote must pass without `--allow-high-fee` accepts a rate if and only if it is at most 10 sat/vB, or Core has an estimate and the rate is at most 5 times that (`Augur.withinLimit_iff`); the ceiling of 10,000 sat/vB is checked before it. A change position counts only when written as an integer, never as `1.0`, `1e0` or `-0`. `CoreRpc.amount` reads a Core JSON amount exactly or refuses it, and `CoreRpc.amountJson` writes one that `CoreRpc.amount` reads back unchanged. Before a request is printed `CoreRpc.wireJson` canonicalizes zero `JsonNumber` values and preserves every nonzero `JsonNumber` value, string, boolean, and null. Only `changepos` is ever cleared in a funded-PSBT result. `TimeoutFlags.parseTimeoutMs` accepts a text if and only if it is digits followed by nothing, `s` or `ms` and comes to between 1 and 3,600,000 milliseconds; what it accepts is never zero and fits the HTTP client's 32-bit limit unchanged. In `onchain-dca-report` a price or an amount is exactly the JSON number read and lies strictly inside binary64's finite range; the profit is the sum of the gains of exactly the coins with a known price, a coin without one changes neither the profit nor the percentage, the bitcoin with and without a known price add up to all of it, and with every coin priced the profit is the value today less what was invested; the average cost times the bitcoin with a known price is what was invested, and the percentage times what was invested is the profit times one hundred, each being zero instead of a division when its divisor is not positive. Through `JsonBounds.parse` (used for `onchain-dca-report` price-history replies and cache files), JSON reaches the parser only as at most one mebibyte of UTF-8 in which the reader is below 128 levels of nesting after every prefix and every number is within the limits on length, digits and exponent. `DcaReport.cachedPrice` accepts a cache entry only when its `date` and case-insensitive `currency` match the requested key, and `DcaReport.encodeCache` produces only buffers accepted back by `cachedPrice` with a price within `10^-24` of the original. `Descriptor.branches` gives a descriptor back as it was exactly when it opens and closes no selector; otherwise branch `i` holds element `i` of every selector, with all other text unchanged, and nothing else is accepted (`Descriptor.branches_spec`), so no branch still holds a selector (`Descriptor.branch_plain`). The change branch is the one with element 1 of every selector, and only when each has two (`Descriptor.changeBranch_spec`); Core's wallet is left to choose exactly when there is no selector (`Descriptor.changeBranch_none`). `DcaReport.scanResult` accepts a `scantxoutset` reply if and only if `success` is true with a `bestblock` string and an `unspents` array, and `DcaReport.mergeScans` never combines branches scanned at different `bestblock` tips. |

The Lean proofs leave x-only quadratic-residue completeness unproved. They show that an accepted
x-only key has a field square root. The converse, that every in-range x with a field square root
is accepted, remains open here. The proofs also leave elliptic-curve group-law associativity and
the correspondence of the modular arithmetic with a prime field unproved.

The PSBT commands check the transaction against the request and reject fractional-satoshi
input replies. A recipient given twice is refused, which is tested, not proved. Funded creation
checks the change index and the reported fee against the inspected PSBT. Price aggregation
requires three positive quotes, uses the exact median, and stays between the second-lowest and
second-highest prices. When federation endpoints imply an ID, `FetchConfig.validate` requires
it to match the invite and refuses duplicate peer IDs.

The search every command runs on an output path finds all ecash that the decoder accepts, whatever text
stands before and after it (`FedimintInvite.Ecash.holdsEcash_of_decode`). The comparison of a path with
an input finds every sixteen characters in a row they share, ignoring white space, letter case and the
choice of Base64 alphabet, and nothing else (`EcashCli.sharesRun_iff`). Tested, not proved: that each
command makes these checks before it creates a file, that ecash without its end is found, and that
ordinary names are not refused.

Four theorems are about the API secret that `fm-fetch-config` sends in the `Authorization` header:

- `FetchConfig.origin?_eq_some_iff` says which URLs have a known scheme, host and port, and what they are.
- `FetchConfig.requestUrl_ok_iff`: the URL of a first request with the secret has the same known scheme,
  host and port as the guardian's address with the scheme at its start replaced (`guardianUrl`).
- `FetchConfig.redirected_authorization`: a redirect to the scheme, host and port of the last URL keeps
  the header if the request had it, and any other redirect drops it. It never adds one, so a header once
  dropped does not come back.
- `FetchConfig.redirected_referer`: when the first request carried the secret, no redirect sends `Referer`.

They are about the text of URLs and about one redirect. No theorem says that `guardianUrl` keeps what an
address means, or that the HTTP client connects to the host and port read from the URL. `lake test`
checks whole chains against a loopback endpoint: within the guardian's origin, to another one, and back.

Known limits:

- No theorem says that `fm-decode-ecash` prints no secret. The decoder's result and error types have
  no field for one, and `lake test` looks for the key, signature, API secret and input text in the
  output of accepted and refused ecash. Fedimint publishes no complete example of either ecash
  format, so the vectors are filler bytes written from its source.
- The BIP173 guarantee that up to four substituted characters are always detected is not proved;
  [`packages/bitcoin/docs/bech32-4-error-plan.md`](../packages/bitcoin/docs/bech32-4-error-plan.md) has
  the plan.
- The parsing of a fiat amount or a quote before conversion remains outside these proofs.
- The figures of `onchain-dca-report` are proved as exact rationals. How a rational is printed
  (`Exact.json`: every digit of a terminating decimal, 24 places of a repeating one) is tested, not
  proved, and so is the day a block time falls on, which `lake test` compares with the standard
  library's calendar on 8000 times up to year 9999.
- `Lean.Json.parse` delegates to the toolchain's `partial` parser (`Lean.Json.Parser.anyCore`), so
  no theorem reasons about its internals. The app's theorems say what its own total functions do
  with the text and with each value the parser can return: `Frozenkrill.parseValue` and
  `CoreRpc.decodeValue` take parsed values (`Frozenkrill.parse` and `CoreRpc.decodeResponse` with
  its HTTP status check are not proved), while `JsonBounds.parse_spec`, `cachedPrice_key`, and `encodeCache_valid` treat
  `Lean.Json.parse` as an opaque step. A
  test in `lake test` checks that the app's scanner and that parser accept the same texts.
- The checks that `onchain-create-psbt` and `onchain-create-funded-psbt` run on Core's PSBT are proved
  (`PsbtCommands.exact_spec`, `PsbtCommands.checkedTotalIn?_spec`, `PsbtCommands.created_spec`,
  `PsbtCommands.funded_spec`). These theorems and `MoveUtxos.accept_conserves` are about the transaction, its
  input values and the hash types asked for. They do not speak of
  - the transaction's version, and on a funded PSBT the sequences and the inputs that the wallet chose;
  - where change goes when the command names no change address: Core's wallet chooses it;
  - the PSBT's other fields: scripts, key origins, extended keys, unknown records, and
    `PSBT_GLOBAL_TX_MODIFIABLE`, which a node may set on a version 2 PSBT. A signature of type ALL covers the
    whole transaction whatever that field says;
  - what a signer does with the PSBT. `onchain-check-signed` looks at the signatures that come back.

  The warnings on stderr (`feeRateIgnored`, `maxAmountExceeded`, `outputBelowDust`) are tested, not proved.
- For `onchain-create-psbt` and `onchain-create-funded-psbt`, a witness-only input uses the
  `witness_utxo` amount declared in the PSBT (and bare inputs on `onchain-create-psbt` rest on what
  the node says each input is worth), so `fee_sats`, the funded fee check, and the fee ceiling rely
  on those values. `onchain-move-utxos` uses its planned fee for
  `fee_sats` and `feeTooHigh`, and checks PSBT input amounts, when present, against the selected
  total. The value and script of each input come from the previous transaction, which must have the txid
  the input names, or, when the node cannot give it, are its `gettxout` answer
  (`MoveUtxos.readPrevout_spec`, `PsbtCommands.spentOutput_spec`).
- `MoveUtxos.accept_conserves` and the check on an LNURL invoice take the parsed PSBT and the
  decoded invoice as given. `PsbtCli.inspect` and the invoice decoder use the `secp256k1` library
  for key and signature checks. `lake test` shows `ln-generate-invoice` refusing an invoice that
  fails the check. That the command runs `staysSecure` on a callback and on a redirect before asking either is
  tested, not proved.
- `Augur.withinLimit_iff` is about the rule. That the two commands ask Core for the quote's target, read its
  answer as an estimate and stop on a refusal is tested, not proved.
- The fee ceiling is measured against a predicted size, not the size of the signed transaction. The
  two creation commands predict P2WPKH inputs and 22-byte output scripts. `onchain-move-utxos` uses
  the scripts of its inputs and destination. With `--fee` it counts an input of unknown size as
  P2WPKH.
- What each kind of input needs to unlock it (`Fee.inputSize`) and the witness part of the weight are
  checked by examples in the kernel, not by a general theorem. The Local suite compares the fee with
  the size Core measures for P2PKH, P2WPKH, P2SH-P2WPKH, P2TR and P2WSH multisig inputs.
- Base58Check is proved sound (an accepted string has a matching checksum). It gives no guaranteed
  detection of typing errors, so none is claimed.

## What is assumed

- **The Lean kernel** and the three standard axioms, `propext`, `Classical.choice` and `Quot.sound`.
- **The Lean compiler and runtime.** Proofs are about definitions; the compiler translates them. Its
  substitutions are limited to the toolchain's own and the three `@[csimp]` theorems in
  `Bitcoin/Base58.lean`, each of which is a proved equation.
- **The native code**, all Rust, each binding with a C shim that only converts Lean objects:
  signing in `packages/secp256k1` over k256, `packages/http-rust` over ureq, rustls and ring, and the
  two output file writers. Lean sees their functions as opaque. Tests exercise these functions.
  Nothing here proves or measures that signing runs in constant time; that relies on k256,
  crypto-bigint and the Rust compiler.
- **The specifications as transcribed**: `Sha256/Spec.lean` for FIPS 180-4, and the polynomial,
  alphabets and tables of the other codecs, which the Published vectors anchor.
- **The operating system** for entropy, files and the network, and **the services** for their answers.
