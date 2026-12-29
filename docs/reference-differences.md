# Reference differences

## Differences from the Reference

Where the port gives a different answer from the Reference for input a person might really use, the
reason is one of these.

**Amounts and JSON numbers**
- Amounts are exact integers of millisatoshi and prices are exact decimals. The Reference rounds
  through binary64 and saturates at 64 bits, so its last digits can differ.
- A fee from `--fee-rate` is the exact product of size and rate, rounded half up to a whole satoshi. The
  Reference can land one satoshi lower: 110 vB at 1.15 sat/vB is 126.5, which is 127 here and 126 there.
- Precision below one millisatoshi is refused, as are exponent forms and `inf`, `nan` and `infinity` in
  amounts.
- `--fee-rate` and `--fee` need a unit, such as `15sats`; a bare number is refused with
  `feeUnitRequired`. The Reference reads it as BTC.
- The help for price conversion says nine feeds with a quorum of three, which is what both do.
- A fiat amount for an output is rounded once, half up to a whole satoshi, from the exact quotient,
  and a fiat `--max-amount` once, down to a whole satoshi.

**Payment links and offers**
- `ln-decode-offer` and `decode-uri` are additions to the Lean CLI. The Reference has neither command.

**Fedimint**
- `fm-decode-ecash` is an addition to the Lean CLI. The Reference has no such command.
- `fm-decode-invite` and `fm-fetch-config` also read invites in Fedimint's prefixed text
  (`fedimint…`), which the Reference refuses, and `fed1…` text in upper case. `fm-encode-invite` writes
  `fed1…`, as the Reference does.
- An API secret in a `fed1…` invite is written and read as Fedimint does, with its own length inside
  the part. The Reference leaves that length out: Fedimint refuses almost every invite with a secret it
  writes, and so does the port, and a few parse with another secret. The Reference shows a secret
  Fedimint wrote with a stray first character. The port and the Reference write the same text for an
  invite without a secret.
- The contents of a `fed1…` invite are read by Fedimint's rules: an unknown part is skipped, the first
  federation ID and the first secret count, the last guardian for a peer id counts, lengths are
  minimal and nothing may follow the last part. The Reference stops at an unknown part, uses the last
  ID and secret, keeps every guardian, and accepts longer spellings and trailing bytes.
- A `fed1…` invite with a valid checksum and damaged contents is refused (`invalidInvite`). The Reference
  scans it for guardian addresses and takes the last 32 bytes as the federation ID, so it can report an
  ID nobody wrote.
- `fm-encode-invite` refuses an invite without a federation ID or a guardian, which Fedimint does not read.
- `fm-encode-invite` writes a guardian's address as the JSON gives it, as the Reference does. Fedimint
  writes it in normal form, without its query and fragment, and with fixed words in place of a user name
  and password.
- Not a difference from the Reference, but one from Fedimint: Fedimint also reads a `fed1…` text whose
  checksum is the older bech32 one. It never writes such a text. The port refuses it, so that an accepted
  invite always carries a valid bech32m checksum.

**Names of output files**
- A path for `-o`, `--psbt-output` or `--cache-dir` is refused when it holds Fedimint ecash or repeats 16
  characters in a row of certain inputs. [Fedimint ecash and invites](cli-usage.md#fedimint-ecash-and-invites)
  lists the comparisons.

**BOLT #11**
- The signing hash covers the invoice as written, as BOLT #11 says. The Reference hashes a re-encoding,
  so on an invoice whose amount has leading zeros the two recover different payee keys.
- Non-canonical padding in a byte-valued field (`nonCanonicalPadding`) and leading zeros in `x`, `c` or
  `9` (`leadingZero`) are refused.
- `ln-encode-invoice` writes the `features` of the JSON or refuses them (`invoiceFeatures`), where the
  Reference checks their form and always writes the same two. It also refuses `description` beside
  `description_hash` (`descriptionConflict`), of which the Reference writes the first, and a `timestamp` that
  is not the time in `timestamp_millis` (`timestampMismatch`), of which the Reference uses the second.
- `ln-encode-invoice` refuses a `destination` that is not the signing key's public key, with
  `destinationMismatch`. The Reference signs it, and its own decoder then refuses the invoice.

**PSBT**
- Version 2 PSBTs (BIP370) are decoded; the Reference fails on them.
- Refused, where the Reference accepts: non-canonical CompactSize key types and proprietary subtypes, a
  global extended key whose path length differs from its depth, and version 2 fields in a version 0
  PSBT.
- `onchain-decode-psbt` gives an input a value only when the PSBT justifies it: a previous
  transaction under another identifier, or one that disagrees with the witness output beside it,
  gives none. Totals are exact sums that never wrap at 64 bits. `total_input_value` is `null` when
  an input has no value, and `fee` is `null` unless every input has one and the inputs cover the
  outputs; the Reference prints 0 when the outputs exceed the inputs. Among the published BIP174,
  BIP370 and BIP371 valid vectors this changes one output: the fee of "PSBT with 0 inputs" is `null`.

- `onchain-decode-psbt` prints `sighash_type` for an input that asks for a signature hash type. The
  Reference leaves it out.
- `onchain-check-signed` is an addition to the Lean CLI. The Reference has no such command.

**Creating PSBTs** (see [Signing](cli-usage.md#signing))
- `onchain-create-psbt`, `onchain-create-funded-psbt` and `onchain-move-utxos` refuse a PSBT from
  Bitcoin Core that is not the transaction requested (`psbtRequestMismatch`) or whose own input
  values do not give the fee reported (`psbtFeeMismatch`); a funded PSBT with an input whose value
  it does not carry is refused the same way. The Reference makes neither check.
- They also refuse a PSBT in which an input asks for a signature of a hash type other than ALL or DEFAULT
  (`psbtSighashType`). The Reference hands it on.
- The addresses are read for the network given by `--network`, which the Reference ignores on these
  commands. A regtest, testnet or signet address now needs its `--network`; without it the command
  is refused with `psbtRequestMismatch` after Core has answered.
- `fee_sats` of `onchain-create-psbt` is inputs less outputs computed from the PSBT's input values
  (when present, trusting `witness_utxo` on witness-only inputs) or from the node's UTXO/transaction
  lookup. A value from `getrawtransaction` is read from the raw transaction, and an answer whose
  transaction does not have the txid asked for is refused. The Reference prints 0, or with `--fee-rate` a
  prediction that the PSBT need not pay. `--fee-rate` is still accepted there and changes nothing, with a
  warning that gives the fee paid (`feeRateIgnored`). Outputs worth more than the inputs are
  refused with `insufficientFunds`, and an input whose value the node cannot give fails with the
  node's error.
- An outpoint given twice, or once and again through a descriptor, is refused with
  `duplicateInput`. Without the refusal Core builds a PSBT that spends it twice, which no node
  accepts, and `onchain-move-utxos` would count its value twice.
- A recipient given twice in `--outputs` is refused with `duplicateOutput`, before any request. Two
  spellings of one address, such as bech32 in upper and in lower case, are one recipient. The Reference
  pays only the last amount.
- A fee above 10,000 sat/vB is refused with `feeTooHigh` unless `--allow-high-fee` is given.
- The Reference sizes every input in `onchain-move-utxos` as P2WPKH and every output script as
  22 bytes. The port uses the selected inputs' scripts and the destination's script length.
  With a rate, inputs it cannot size are refused with `unknownInputSize`. Use `--fee` to set the
  total fee for those inputs.
- `onchain-move-utxos` reads the value and script of each input from the raw previous transaction and
  refuses the node's answer when that transaction does not have the txid asked for. From a node that cannot
  give the transaction, one without `txindex`, it takes them from `gettxout` when the coin is unspent. The
  Reference always needs the previous transaction and uses the value the node decoded.
- The JSON of `onchain-move-utxos` has two more fields, `selected_total_sats` and `output_sats`. Both
  programs take coins largest first until `--max-amount` is reached, the last one whole. The port sends all
  it took, less the fee, and warns when the coins it took are worth more than the value given
  (`maxAmountExceeded`). The Reference
  sends at most the value and leaves the rest to the miner as fee. The port also warns when the output is
  below Bitcoin Core's default dust limit (`outputBelowDust`).
- When a descriptor in `--inputs` of `onchain-create-funded-psbt` is multipath, change goes to
  [its second branch](cli-usage.md#where-change-goes) or the command is refused. The Reference leaves the
  choice to Core's wallet when it finds no change address. Without a multipath descriptor, both do.
  Change to an address the loaded wallet does not watch is refused with `changeNotWatched`; the Reference
  does not ask.

**LNURL**
- URLs may be `http` or `https`, with an ASCII domain name or plain dotted IPv4 address. User info,
  IPv6, other IPv4 spellings, non-ASCII hosts and `xn--` hosts are refused with `unsupportedUrlForm`,
  and other schemes with `unsupportedScheme`.
- `ln-generate-invoice` keeps the name in a single path segment. It accepts ASCII letters, digits
  and `-_.+` before `@`, except for the names `.` and `..`. It refuses `/`, `?`, `#`, `\`, `%`, whitespace
  and control characters in the domain and optional port (`malformedAddress`). Surrounding spaces
  are refused too. A rejected address loses the exemption from the output file name check.
- `ln-generate-invoice` refuses a discovery tag other than `payRequest` (`lnurlTag`) and any callback
  URL or redirect `Location` longer than 8192 bytes (`lnurlUrlLimit`). The limit applies before
  adding the amount and comment.
- `ln-generate-invoice` refuses a callback or a redirect to an `http` URL once a request has gone over
  HTTPS, as the first one always does (`lnurlInsecureUrl`). The Reference follows it.
- `ln-generate-invoice` refuses an invoice that is not for the amount asked, or whose description
  hash is not the SHA-256 of the metadata the service sent, with `lnurlInvoiceMismatch` (LUD-06). So is
  one that expired more than ten minutes ago. The Reference does not make this check. For an invoice of a test
  network the port adds a warning on stderr (`lnurlTestNetwork`).
- `ln-generate-invoice` compares the length of `--comment` with the service's `commentAllowed` in
  characters (Unicode code points), as LUD-12 says. The Reference counts UTF-8 bytes, so it refuses
  some comments that fit.

**Files and flags**
- Ordinary files are replaced once the result is ready and fully written. The Reference may empty an
  output file while checking its inputs or waiting for a reply. [Output files](cli-usage.md#output-files)
  lists the cases that write directly.
- An output file that is also an input of the command is refused with `outputIsInput`, whatever name or
  link leads to it. The Reference overwrites the input.
- `fm-decode-invite -o` and `fm-encode-invite -o` create a new file with mode `0600` when the invite holds
  an API secret. The Reference uses the default permissions.
- `generate-mnemonic -o FILE` creates a new file with mode `0600` and refuses an existing path with
  `outputPathExists`. The Reference overwrites the file with default permissions.
- `--descriptor` with `--bitcoin-dir` is refused with `unsupportedBackend`, as that route needs a library
  that is not ported. The commands that create PSBTs refuse `--wallet-file` for the same reason, and warn
  when they ignore a `--descriptor` (`descriptorIgnored`); the Reference ignores it without a word.
- `version` prints the port's own version, `1.8.0`. The Reference at its pinned commit prints `0.2.0`.

**Services**
- Before listing a descriptor's coins, both ask Bitcoin Core to import the descriptor and carry on if
  Core refuses. The Reference's request has a range and a label together, which Core 31.1 refuses for
  every descriptor, so it lists only coins the wallet already watched. The port sends the range with
  a ranged descriptor and the label with a single one, and imports each branch of a multipath
  descriptor. When Core refuses, the port warns on stderr with Core's reason (`descriptorNotImported`).
- `onchain-list-utxos --wallet-file` lists and counts a coin once when the receiving and the change
  descriptor of the export share its address. The Reference counts it twice.
- A [multipath descriptor](cli-usage.md#descriptors) is expanded as BIP 389 says: branch by branch, with
  every selector replaced at once, whatever numbers it holds.
- Listing, change selection, the DCA report and the import all cover indexes 0 to 1000 of a ranged
  descriptor. The Reference has a different range for each, so one command can miss what another paid.
- `fm-fetch-config` asks each guardian for `/config`, as the Reference does. The public fedimintd
  guardians the Live suite reaches have no such page: they answer `GET` with status 405 and `POST`
  as a JSON-RPC server, so the Reference fails on them. When a guardian answers with an error status
  or as a JSON-RPC server, the port asks it for `client_config` by JSON-RPC over HTTP(S) and reads
  guardian names and the consensus version from that reply.
- `fm-fetch-config` refuses a redirect from HTTPS to plain HTTP (`fmInsecureUrl`). Each new
  request to a guardian starts again at its own address, over plain HTTP for `ws://` and `http://`.
- When the invite holds an API secret, `fm-fetch-config` sends it to the guardian as Fedimint's own client
  does, as `Authorization: Basic` credentials with the user name `fedimint`. A redirect to another
  scheme, host or port drops it for good. The Reference never sends it, so a federation that needs one
  refuses it. After a redirect the port sends no `Referer` when the invite holds a secret, because a guardian
  can put the secret in a URL. When an invite lists one peer
  twice, only its last address is asked. A 401 or 403 from any guardian is reported as `fmAccessDenied`
  when every guardian fails. A guardian address with a user name and password is refused before any
  request, with or without a secret.
- With an API secret, `fm-fetch-config` also refuses an address (`fmInvalidUrl`) when its host, after
  percent-decoding, holds an ASCII character other than a letter, a digit, `-`, `.` or `_`, or when
  replacing `wss://` with `https://` and then `ws://` with `http://` everywhere in it, as the Reference
  does, names another host. So `wss://guardian%2eexample/` is asked, as `guardian.example`. With or
  without a secret, an IPv6 address such as `wss://[::1]/` and a host with a character outside ASCII,
  such as `wss://münchen.example/`, are refused with `unsupportedUrlForm`.
- `fm-fetch-config` goes on to the next guardian when it refuses a guardian's configuration, and names the
  refusal in a warning (`fmGuardianSkipped`), or as its error when no guardian gave a valid one.
- `fm-fetch-config` skips guardians whose address starts with `iroh://`, and reports `fmIrohOnly` when
  there is no other.
- `fm-fetch-config` checks the configuration against the invite's federation ID. Fedimint derives
  that ID from `api_endpoints`: the SHA-256 of their consensus encoding (peer id, URL and name of
  each guardian, in peer order). A `client_config` reply states no ID, so the port recomputes it and
  refuses a mismatch with `fmFederationIdMismatch`, malformed endpoints with `fmInvalidApiEndpoints`
  or `fmInvalidPeerId`. A `/config` reply is checked the same way when its endpoints hold URL and
  name; a stated `federation_id` must match too. The Reference compares only a stated
  `federation_id` and otherwise trusts the invite with a warning, which the port still prints for a
  `/config` reply that holds URLs alone and states no ID.

**Augur fee quotes**

The port adds `onchain-estimate-fee` and optional Augur rates for `onchain-move-utxos` and
`onchain-create-funded-psbt`. The Reference has no Augur commands or flags. A quote above 10 sat/vB and
above 5 times Bitcoin Core's estimate, or above 10 sat/vB when Core has no estimate, is refused with
`augurFeeLimit` unless `--allow-high-fee` is given.

**`onchain-dca-report`**
- Only Bitcoin Core is read. `--electrum` and `--esplora` are refused with `unsupportedBackend`.
- `--rpc-url`, `--rpc-user` and `--rpc-password` are accepted, as on the other Core commands; the
  Reference takes only `--bitcoin-dir` and uses HTTP on the IPv4 loopback address at port 8332.
- The `backend` field is the Reference's: Rust's debug form of its backend,
  `BitcoinCore { bitcoin_dir: "…" }`. The port writes the directory with the ASCII escapes of that
  form (`\n`, `\r`, `\t`, `\0`, `\\`, `\"`, and `\u{…}` for the other control characters) and
  leaves every other character as it is. Rust also escapes some non-ASCII characters, by a Unicode
  table the port does not carry, so a directory name with such a character prints differently.
  With `--rpc-user` and `--rpc-password` the field is `BitcoinCore { rpc_credentials }`.
- Core validates a multipath descriptor and its checksum if present. The port omits that checksum
  when scanning each branch. The Reference keeps it on both branches, where it no longer matches,
  so Core refuses the scan.
- Prices and figures are exact decimals; a quotient that repeats is printed to 24 places. The
  Reference computes in binary64.
- `unrealized_profit` and `profit_percentage` cover only coins whose purchase price is known. The
  Reference counts the whole value of the others as profit. `unpriced_count` and `unpriced_btc` in
  `metrics` are additions that say how many coins and how much bitcoin are left out.
- When the price history answers with an HTTP status that is not a success, the error for today's price
  (`dcaCurrentPrice`) and the warning for a coin's day name that status. The Reference reports only
  that there is no price.
- A price lookup sends `User-Agent: cyberkrill/1.8.0`. CoinGecko answers a request without one
  with status 403, which is read as a day without a price.
  It sends no `Referer` on a redirect and refuses a redirect from HTTPS to plain HTTP
  (`dcaHistoryInsecureUrl`).
- `--currency` is one to sixteen ASCII letters or digits (`invalidCurrency` otherwise), since it
  becomes part of a cache file's name.
- A cache file is at most 1 MiB and holds `date` and `currency` strings and a `price` number.
  An invalid file stops the report with `dcaCache`, which names the file.
- A block time from year 10000 on gives the date `unknown`.

**Network limits.** The Reference sets no time limits on invoice and guardian requests, and 30
seconds on a price lookup of `onchain-dca-report`. The port's defaults and the flags that change
them are under [Time limits](cli-usage.md#time-limits). A reply to an invoice request, a guardian request, a
Bitcoin Core call or a price lookup of `onchain-dca-report` may be at most 1 MiB, and Core's answer to
`listunspent`, `getrawtransaction` and `scantxoutset`, which grows with the coins or the transaction, at
most 16 MiB. A larger answer from Core is refused with `rpcTooLarge`.

- JSON replies to `ln-generate-invoice`, `fm-fetch-config`, Bitcoin Core calls and
  `onchain-dca-report` price history, its cache files, and the invoice, invite and wallet-export
  files the commands read may hold numbers of at most 2048 characters, 1024 digits and an exponent
  of at most 1024, and nesting of at most 127 levels (fiat price-feed replies enforce nesting up
  to 127 levels, exact decimal bounds on selected quotes, and binary64 finite range on
  non-selected numbers). No object in them may name the same key twice, under any spelling, and
  neither may a fiat price-feed reply. The Reference refuses that for some of the fields it knows, ignores
  it for fields it does not read, and otherwise takes the last value. A URL or redirect target in
  `fm-fetch-config` may be at most 8192 bytes.
- ureq reads each reply to `fm-fetch-config` before the port sees it. It parses the response head
  with httparse's default rules, as the Reference's client does, and decodes chunked bodies by its
  own rules. ureq drops the trailer lines of a chunked body; http-rust keeps them and the port
  checks them with the field grammar it applies to the head and the Reference client's limits, so
  a trailer that is not a valid field, 100 trailer fields or a 16 KiB trailer section makes the
  reply a failed read, as in the Reference. A field name repeated around other fields reaches the
  port with its values together, in the order received. Conforming servers send none of these.
