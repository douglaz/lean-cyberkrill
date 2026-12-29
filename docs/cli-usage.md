# CLI usage

See the [command list](../README.md#commands) for the full CLI at a glance.

## Offers and payment links

`ln-decode-offer [INPUT] [-o FILE]` decodes a BOLT #12 `lno1…` offer to JSON.
`decode-uri [INPUT] [-o FILE]` decodes a `bitcoin:…` payment link. Omit `INPUT` to read all
stdin. Both commands take a literal argument, write JSON to stdout by default and accept
`-o` to write to a file. A repeated flag is refused. Input is read as written, so a trailing newline
on stdin is refused, as it is for `ln-decode-invoice`: use `printf %s`, not `echo`.

- An offer reports its supplied fields. Byte fields, chain hashes and public keys are lowercase
  hex. `amount` is an integer in the reported `currency` (`msat` for a Bitcoin amount without
  a currency field). A `currency` that is not three capital letters is refused, and so is an `msat`
  amount above 21 million BTC, the most BOLT #1 allows.
  `absolute_expiry_seconds` and `absolute_expiry` give the same instant as Unix seconds and UTC
  text. Expiry is reported without a clock check. `unknown_odd` preserves
  unrecognized odd TLV types and their hex values. An offer over 65535 bytes, the largest message
  BOLT #1 allows, is refused.
- A link reports `addresses`, exact `amount_sats` and `amount_btc`, `label`, `message`, and
  arrays of decoded `invoices` and `offers`. A malformed instruction or a set of destinations
  with no shared network refuses the link and names the instruction. A link over 262,144 bytes is
  refused, as are an address over 90 characters and an `amount` over 1000.
- `network` names the chain when the link resolves to one. `networks` lists every compatible
  chain, which can be ambiguous for shared address prefixes and multi-chain offers. Unknown
  chain hashes use the form `chain:<hex>`. `sp` and `pay` appear in `opaque_instructions` with
  `decoded: false` and do not constrain the network.
- `unknown` preserves unrecognized optional query keys in order, including repeats. Unknown
  required keys refuse the link. A `pop` callback is reported with its value, required flag
  and forbidden-scheme flag. The flag is true for the schemes BIP 321 names and for others that a web
  browser opens itself, such as `data`. The BIP forbids all of those, and the list may miss one, so
  `false` does not show that a callback is safe to open. Neither command opens URLs, requests
  invoices or makes payments.
- When either command refuses its input, a file that `-o` names is left as it was.

## Fedimint ecash and invites

```bash
cyberkrill fm-decode-ecash < ecash.txt
cyberkrill fm-decode-ecash --file ecash.txt -o report.json
```

**Ecash text is money: whoever holds it can spend it.** `fm-decode-ecash [--file PATH] [-o FILE]`
reads it from stdin, or from `--file` (`-` is stdin), and never from an argument, because other users
of the machine can see arguments. Ecash given as an argument is refused, but by then it was visible and
may stay in the shell's history. The report holds no spend key, signature, API secret or raw payload,
and an error quotes nothing from the input. One warning goes to stderr each time.

Everyone who can list a folder can read the names in it, so two checks run before a command creates a
file or folder. When one of them refuses the name, nothing is written.

- **The name itself.** Every command refuses `-o`, `--psbt-output` and `--cache-dir` when the path holds
  ecash that `fm-decode-ecash` accepts, whatever text touches it. Ecash that has lost its end is refused
  too, if a spend key has begun before the cut. For cut Base64 ecash this is sure only in the layout
  that Fedimint writes by default.
- **The input.** `fm-decode-ecash` refuses a path that repeats any 16 characters in a row of its input.
  White space, letter case and the choice of Base64 alphabet do not matter. No other command creates a
  file whose name repeats, in the same sense, text that the command was given and could not read. So
  damaged ecash given to the wrong command does not end up in a name.
  A name may repeat a valid invite, invoice, LNURL, offer, payment link, Lightning address or amount,
  but not an invite that holds an API secret, nor the secret. With `--skip-api-secret` only the secret is
  compared, not the invite that would hold it. A secret shorter than 16 characters is not found this way:
  choose a name without it yourself.
  It may never repeat the `--comment` of `ln-generate-invoice`, a signing key, or an RPC user name or
  password given as a flag.

A piece of ecash without its beginning, or Base64 ecash in changed letter case, looks like any other
letters and digits. It is noticed only when the command was also given that text and compares it.

Decoding is offline. It does **not** show that the notes are genuine, that they are unspent, or that
the federation named in them issued them. Only that federation can tell.

- Both formats are read: v1, as `fedimint…` text or as URL-safe or standard Base64, and v2, as
  `fedimint…` text. White space, a trailing newline included, is ignored. Text over 1,048,576 bytes is
  refused, which leaves room for over 7,000 notes.
- `version` is 1 or 2. `federation_id` is `null` for v1 ecash without an invite, which names only the
  first four bytes, `federation_id_prefix`.
- `unit` is `"bitcoin"`, or a number for another unit. `total` and each `denomination` are in msat for
  Bitcoin and in the smallest part of any other unit. `total_msat` and `total_sats` are exact, and
  `null` for another unit.
- `note_count` counts the notes and `notes` lists how many there are of each `denomination`.
- `has_invite` and `has_api_secret` say whether an invite and an API secret are included. In v2 an
  invite that lists no guardian does not count, as in Fedimint.
  `unknown_parts` counts parts this version does not know.
- `invalidEcash` names a rule the refused text breaks. v2 ecash without a single note cannot be told
  from v1, so it is refused for a rule of v1, such as "the data ends too early". A total that does not
  fit in 64 bits is refused, as is ecash whose invite is for another federation.
- `-o` creates a new file with mode `0600` and refuses an existing path, so it cannot overwrite the
  file the ecash is in.

`fm-decode-invite` and `fm-fetch-config` read an invite as `fed1…` or as `fedimint…` text, by Fedimint's
own rules, and `fm-encode-invite` writes `fed1…`. The JSON holds the invite's API secret, if it has one, as
`api_secret`, so keep it as private as the invite. The `fedimint…` form has no checksum, so a mistyped
character can go unnoticed. An invite with damaged contents is refused in either form, and `invalidInvite`
says why.

An invite can hold an API secret, which some federations require. Cyberkrill 1.1 and earlier wrote it in a
way Fedimint does not read. An invite with a secret that they wrote must be written again with
`fm-encode-invite`, from the original JSON. Some of those old invites also parse, with a different secret,
so decoding one does not show that it is good. Invites without a secret are not affected.

`fm-fetch-config` sends the invite's secret with every request to a guardian, and `--skip-api-secret` leaves
it out of an invite you encode. A redirect to another scheme, host or port does not get it. After HTTPS,
a redirect to plain HTTP is refused (`fmInsecureUrl`). A guardian
named by a `ws://` or `http://` address gets it unencrypted, and Fedimint's own client does the same with
`ws://`. `fm-decode-invite` shows the secret. `fm-fetch-config` does not print it itself, but it prints the
configuration a guardian returns, and a guardian knows the secret and can put any text there. The errors
to look for:

- `fmAccessDenied`: a request to a guardian was answered 401 or 403. The federation may want an API secret
  the invite does not hold, or not accept the one it holds. A proxy or firewall can also answer this way.
  It is reported when every guardian failed and any request was answered so. JSON at `/config` that is
  neither a configuration nor a JSON-RPC reply keeps its own error, such as `fmMissingApiEndpoints`.
- `fmFederationIdMismatch`, `fmMissingApiEndpoints` and other errors about a configuration: a guardian's
  answer was refused, and no other guardian gave a valid one. When another one did, the command succeeds and
  names the refused answer in a warning (`fmGuardianSkipped`). Up to `v1.5.1` the first refused answer ended it.
- `fmInvalidUrl`: a guardian's address cannot be used. With a secret in the invite this includes an address
  whose host is unclear, and nothing is sent to it.
- `fmIrohOnly`: every guardian address in the invite starts with `iroh://`. This version cannot reach
  those, and skips them when the invite has others. `fm-decode-invite` shows them.

## Bitcoin Core RPC

The five `onchain-` commands that use Bitcoin Core take `--rpc-url`, and either `--bitcoin-dir`, the
directory that holds Core's `.cookie` file (for regtest, the `regtest` directory inside the data
directory), or `--rpc-user` with `--rpc-password`. A directory whose cookie cannot be read (`rpcCookie`) and
one of the two flags without the other (`rpcCredentials`) are refused before any request to Core. To use one wallet
of a node that has several loaded, end the URL with `/wallet/<name>`. The Local suite runs these five against
Bitcoin Core; the Live suite runs `convert-amount` with a fiat amount, `ln-generate-invoice`, `fm-fetch-config`
and `onchain-dca-report` against public services.

When Core refuses a call, the command fails with Core's error code and message, for example
`rpcError: Core rejected the request (code -5): Invalid address`. The message is shown on one line:
escape sequences are removed, other control characters and runs of spaces become one space, and
it is cut at 200 characters, with `...` marking the cut.

An answer from Core may be at most 1 MiB, and for `listunspent`, `getrawtransaction` and `scantxoutset`,
which grow with the coins or the transaction, at most 16 MiB. A larger one fails with `rpcTooLarge` and the
limit; ask for fewer addresses or coins at a time.

## Descriptors

`onchain-list-utxos --descriptor`, `onchain-dca-report --descriptor` and `--inputs` of the commands
that create a PSBT take an output descriptor.

A multipath descriptor (BIP 389) stands for several: branch by branch, the elements at the same place
in every `<a;b;…>` selector are taken together. With two keys `A` and `B`,
`wsh(sortedmulti(2,A/<0;1>/*,B/<2;3>/*))` stands for `wsh(sortedmulti(2,A/0/*,B/2/*))` and
`wsh(sortedmulti(2,A/1/*,B/3/*))`. Every command looks at all branches.

- Of a descriptor with `*`, every command looks at the addresses with indexes 0 to 1000 of each branch,
  1001 in all, and Core is asked to watch the same ones. A coin beyond them is not listed, not moved and
  not in the report. To reach it, have Core watch more addresses: `bitcoin-cli importdescriptors`, for one
  branch at a time with the checksum that `getdescriptorinfo` gives, a `timestamp` from before the coin and
  a `range` such as `[0,2000]`. Core refuses a range that leaves out addresses it watches already. Then
  list the coin with `onchain-list-utxos --addresses` and spend it as `--inputs txid:vout`.
- `onchain-create-psbt` and `onchain-create-funded-psbt` spend **every** coin found at the addresses of a
  descriptor in `--inputs`. `onchain-create-psbt` adds no change, so each further coin adds its whole value
  to the fee. `--fee-rate` does not limit that: the command ignores it with a warning on stderr
  (`feeRateIgnored`) that gives the fee the PSBT pays and an estimate of its rate. Up to `v1.5.0` fewer indexes were
  searched, so the same request can now take more coins. Name the coins as `txid:vout` to choose them, and
  check `fee_sats` before you sign.
- The three commands that create a PSBT also take **unconfirmed** coins of a descriptor, among them coins
  that Core calls unsafe because a stranger sent them and can still replace the payment. A PSBT that spends
  one is worthless if that happens. `onchain-list-utxos` shows only confirmed coins unless you give
  `--min-conf 0`, and its `safe` field tells the two apart.
- Core checks the descriptor as you gave it, with its checksum, before any branch is used. A version of
  Core that does not know multipath descriptors refuses it with `rpcError`; give one branch at a time there.
  With single branches the wallet loaded in Core chooses the [change address](#where-change-goes).
- `--addresses` of `onchain-list-utxos` must name an address: an empty list, such as an unset variable in a
  script leaves behind, is refused with `missingAddresses`. Core takes it to mean its whole wallet.
- A selector that is not two or more path numbers is refused with `invalidSelector`, and selectors of
  different lengths with `selectorLengths`, before Core is asked anything.
- `onchain-list-utxos` and the commands that create a PSBT first ask the wallet loaded in Core to watch the
  descriptor. When Core refuses and the wallet does not watch those addresses already, the command goes on
  with one warning on stderr, `descriptorNotImported`, and Core's reason: coins of the descriptor can then be
  missing. A wallet with private keys refuses every descriptor of public keys. For its own descriptor that
  does no harm and there is no warning; for any other, use a wallet without private keys. The command takes
  the wallet to watch a branch when it watches indexes 0 and 999 of it, as a new wallet of Core does. Such a
  wallet sees a coin at index 1000 only once an earlier address was used. If `rpcwhitelist` keeps
  `getaddressinfo` from you, the command cannot tell, and warns.
- Coins from before a descriptor's first import are missing, **without a warning**, until you run
  `bitcoin-cli rescanblockchain` with a block height from before the first of them. Core's answer to the
  import does not say whether there are any. [An example is below](#change-made-by-v100-to-v150).

### Where change goes

`onchain-create-funded-psbt` sends change to the second branch of the first multipath descriptor in
`--inputs`: to the first address there that has not received, or to its only address when the descriptor
has no `*`. Core's wallet knows of older payments to an address it has just begun to watch only after a
rescan. The command stops before it funds anything when it cannot tell the change address:

- `noChangeBranch`: the descriptor has more than two branches, and none of them is agreed to be for change.
- `changeAddressUnavailable`: every change address the command looks at has received before.
- `changeNotWatched`: the wallet loaded in Core does not watch the change address, so it would never show the
  change. Load the wallet that watches the descriptor. Up to `v1.5.1` the command went on. If `rpcwhitelist`
  limits your user on the node, it must allow `getaddressinfo` for this check.
- The node's own error, when Core does not answer or refuses to derive the addresses.

When no input is a multipath descriptor, only outpoints or descriptors without a selector, the wallet
loaded in Core chooses the change address. Check that it is the wallet you want the change in.

The three commands that create PSBTs accept a `--descriptor` flag and ignore it with a warning on stderr
(`descriptorIgnored`), or refuse it together with `--bitcoin-dir`. It chooses neither coins nor the change
address: name descriptors with `--inputs`. Up to `v1.5.1` there was no warning.

### Change made by `v1.0.0` to `v1.5.0`

These versions, and the pre-release `v1.0.0-rc1`, sent change of `onchain-create-funded-psbt` to the wrong
address when the descriptor in `--inputs` had more than one selector, as a multi-signature wallet has.
**The coins are not lost**: the same keys sign for them. But the wallet does not show them, because no
branch of its own descriptor holds their address.

To find them, write the descriptor that the change went to, with the keys in the order you gave them then
and without a checksum, which would not fit the new text:

- The first `<0;1>` in the text becomes `1`.
- Every other selector becomes its own first number: `0` for another `<0;1>`, `2` for `<2;3>`.
- A key without a selector stays as it is.

| Descriptor in `--inputs` | Change went to |
|---|---|
| `wsh(sortedmulti(2,A/<0;1>/*,B/<0;1>/*))` | `wsh(sortedmulti(2,A/1/*,B/0/*))` |
| `wsh(sortedmulti(2,A/<0;1>/*,B/<0;1>/*,C/<0;1>/*))` | `wsh(sortedmulti(2,A/1/*,B/0/*,C/0/*))` |
| `wsh(sortedmulti(2,A/<2;3>/*,B/<0;1>/*))` | `wsh(sortedmulti(2,A/2/*,B/1/*))` |

When no selector was exactly `<0;1>`, or when no unused change address was found, the wallet loaded in Core
chose the change address, so look in that wallet.

Core watches a descriptor of public keys only in a wallet without private keys. The first command makes one;
leave it out if you have such a wallet, and give its name instead of `watch`. `onchain-list-utxos` takes
`--descriptor` only with a user and a password. If you have none, use the two parts of Core's `.cookie`
file, before and after the colon.

```bash
bitcoin-cli -named createwallet wallet_name=watch disable_private_keys=true
STRAY='wsh(sortedmulti(2,A/1/*,B/0/*))'
WALLET_URL=http://127.0.0.1:8332/wallet/watch
# Core now watches the descriptor:
cyberkrill onchain-list-utxos --descriptor "$STRAY" --rpc-url "$WALLET_URL" \
  --rpc-user "$RPC_USER" --rpc-password "$RPC_PASSWORD"
# From a block before the first of these payments:
bitcoin-cli -rpcwallet=watch rescanblockchain "$HEIGHT"
# Older coins are listed too:
cyberkrill onchain-list-utxos --descriptor "$STRAY" --rpc-url "$WALLET_URL" \
  --rpc-user "$RPC_USER" --rpc-password "$RPC_PASSWORD"
```

Core only sees new coins of a descriptor it has just begun to watch, so older ones need the rescan; on a
pruned node it reaches no further back than the blocks that are kept. Then spend the coins into the wallet,
with `$HOME_ADDRESS` a fresh receiving address of it:

```bash
cyberkrill onchain-move-utxos --inputs "$STRAY" --destination "$HOME_ADDRESS" --fee-rate 2sats \
  --rpc-url "$WALLET_URL" --rpc-user "$RPC_USER" --rpc-password "$RPC_PASSWORD"
```

Up to `v1.5.1` this command needs a node with `txindex=1` when the coins are confirmed. Later versions do not.
With such an older version and a node without it, use `onchain-create-psbt`, which leaves to the fee whatever
you do not pay out. Name each listed coin with its own `--inputs`, not the descriptor, which would also take a
coin that arrives in the meantime. Let `$SATS` be the sum of those coins less the fee you want to pay, and sign
only if `fee_sats` is exactly that fee.

```bash
cyberkrill onchain-create-psbt --inputs "$TXID_1:$VOUT_1" --inputs "$TXID_2:$VOUT_2" \
  --outputs "$HOME_ADDRESS:${SATS}sats" \
  --rpc-url "$WALLET_URL" --rpc-user "$RPC_USER" --rpc-password "$RPC_PASSWORD"
```

Both assume mainnet; add `--network` for another network. Sign with the same keys. A signer that asks for
the wallet's descriptor needs `$STRAY`, not the usual one.

### A recipient given twice in `v1.0.0` to `v1.5.0`

These versions, and `v1.0.0-rc1`, paid a recipient given twice in `--outputs` only the last of its amounts:
if the transaction has one output to that address, with the last amount, the other payments were left out.
The fee and any change were worked out without them. `onchain-create-psbt` adds no change, so everything
the inputs held beyond the outputs made was the fee. A fee in a confirmed transaction cannot be taken back.
Before you pay the recipient the rest, check in the transaction what it was paid.

## `onchain-dca-report`

```bash
cyberkrill onchain-dca-report --descriptor 'wpkh([fingerprint/84h/0h/0h]xpub…/<0;1>/*)' \
  --bitcoin-dir "$HOME/.bitcoin" --cache-dir "$HOME/.cache/cyberkrill-prices" -o report.json
```

- Bitcoin Core finds the coins: `getblockchaininfo`, then `scantxoutset` ([indexes 0 to 1000](#descriptors)
  of a descriptor with `*`), then `getrawtransaction` and `getblock` for each coin, which needs
  `txindex=1`. Each branch of a [multipath descriptor](#descriptors) is scanned separately. The report
  retries the scans up to twice if their chain tips differ.
- With none of `--bitcoin-dir`, `--rpc-user` and `--rpc-password`, the cookie is read from
  `$HOME/.bitcoin`, and the command fails with `dcaHome` when `HOME` is unset. When there is no cookie to
  read there, it warns (`rpcCookie`) and asks without credentials, for a proxy that adds them.
  `--rpc-url` defaults to HTTP on the IPv4 loopback address at port 8332.
- One price for each day comes from CoinGecko's history
  (`https://api.coingecko.com/api/v3/coins/bitcoin/history?date=DD-MM-YYYY`), in `--currency`
  (default `usd`). Lookups are 300 ms apart and follow at most ten redirects. A redirect from HTTPS
  to plain HTTP stops the lookup (`dcaHistoryInsecureUrl`).
- `--cache-dir` keeps each price in `btc_<currency>_<YYYY-MM-DD>.json` with a lowercase currency
  in the filename. An unreadable file, a missing price, or a mismatched date or currency stops
  the report (`dcaCache`). The error names the file. Delete the damaged entry to fetch that price
  again on the next run. Each entry is synced and closed before it replaces the old file.
  New entries use the usual file permissions set by your umask.
- Today's price is required (`dcaCurrentPrice`). A coin whose day has no price keeps `null` for
  `price_at_purchase` and `cost_basis`, with a warning on stderr, and the report still succeeds.
  When CoinGecko answered with an HTTP status that is not a success, the error and the warning name
  it: `(the price history answered status 429)` means too many requests, so try again a little later.
  CoinGecko's unauthenticated history can refuse dates more than a year old. A matching cache
  entry supplies the price for such a day.
- `unrealized_profit` and `profit_percentage` cover only the coins with a known purchase price. The
  others stay in `total_btc`, `current_value` and `purchases_count`. `unpriced_count` and
  `unpriced_btc` say how many coins and how much bitcoin have no price, zero when all have one. When
  any coin has none, a last line on stderr says it too. With no price for any coin the profit is 0.
- `-o` writes the file only once the whole report exists; a failed report leaves none.

## Augur fee quotes

```bash
cyberkrill onchain-estimate-fee --augur-url "$AUGUR_URL" --augur-blocks 6 --augur-confidence 0.80
```

Supply the base URL and a whole confirmation target from 3 to 144 blocks. The confidence is
`0.05`, `0.20`, `0.50`, `0.80` (default) or `0.95`. The URL can include a base path. Use HTTPS
or HTTP on loopback, where `localhost` means `127.0.0.1`. Leave user information, queries and fragments out of the URL. The
command makes one request to `/fees/target/N` without following redirects.
It checks that the server names the chain given by `--network` (mainnet by default) and that the
snapshot is at most five minutes old and at most two minutes ahead of the local clock.

The JSON includes `fee_rate_sat_vb` rounded up to 0.001 sat/vB, the exact text of the server's
number in `server_fee_rate_sat_vb`, `blocks`, `confidence`, `mempool_update_time` and `network`.
Use `-o` to save it.

`onchain-move-utxos` accepts the same Augur flags in place of `--fee-rate` or `--fee`.
`onchain-create-funded-psbt` accepts them in place of `--fee-rate`, `--conf-target` or
`--estimate-mode`. Both commands check the quote against the chain Bitcoin Core reports and
include it as `augur_quote` in the JSON.

A faulty or hostile server could name any rate, so the two commands limit what they take from one:

- A quote of at most 10 sat/vB is used.
- A higher quote is used only when it is at most 5 times Bitcoin Core's own estimate for the target
  (`estimatesmartfee`, mode `conservative`). A quote above that, or one for which Core has no estimate, is
  refused with `augurFeeLimit` before a PSBT is made. The error names the quoted rate and Core's estimate,
  or why there is none. When Core does not answer in time or cannot be reached, the command stops with that
  error instead.
- A node that has not run for long has no estimate for long targets. Core then answers for the longest target
  it can, that estimate is used, and a refusal names its target.
- To go on after a refusal, use `--fee-rate` instead of the Augur flags, or accept the quote with
  `--allow-high-fee`.
- The 10,000 sat/vB ceiling is checked first, and a quote above it is refused with `feeTooHigh`.
  `--allow-high-fee` skips both limits.

**Scripts:** versions up to `v1.6.0` took any quote up to 10,000 sat/vB. A quote above 10 sat/vB can now be
refused. A node that was started a short time ago, or that runs with `-blocksonly`, has no estimate.

A quote below the lowest rate the node's mempool takes gives the warning `belowMempoolMinimum` on stderr,
and the command goes on. The node may not pass such a transaction on. When the node gives no usable answer
about its mempool, there is no warning and the command goes on too.

`onchain-estimate-fee` asks no node, so it has nothing to compare a quote with. It prints every quote, and
above 200 sat/vB it adds the warning `augurHighFee` on stderr.

If `rpcwhitelist` limits your own user on the node, a quote needs `getblockchaininfo`, `estimatesmartfee`
and `getmempoolinfo` besides the calls the command makes with `--fee-rate`. Without `getblockchaininfo` the
command fails. Without `estimatesmartfee` a quote above 10 sat/vB is refused. Without `getmempoolinfo` there
is no `belowMempoolMinimum` warning.

With either rate source, `onchain-move-utxos` multiplies the predicted virtual size by the
rate and rounds half up to whole satoshis. The prediction uses the selected inputs' scripts and
the destination's script length. It supports P2PK, P2PKH, P2WPKH, P2TR, bare multisig, P2SH-P2WPKH
and multisig behind P2SH, P2WSH or P2SH-P2WSH. It assumes a compressed key for P2PKH, a Taproot
key-path signature with the default hash type, and 72-byte ECDSA signatures including the hash
type. Shorter signatures can leave the signed transaction with a slightly higher rate.
Script-hash inputs need a Core wallet that knows their scripts. Give an absolute fee with
`--fee` if the command reports `unknownInputSize`.

For a funded PSBT, Bitcoin Core adds change that is too small to keep to the fee.
Check `fee_sats`.

On testnet4, give the PSBT commands `--network testnet`: the quote is still checked against the
chain Core reports.

When you create a PSBT with a quote, the server decides the fee rate within these limits.
Use a server you trust or run one yourself. Run
[bitcoin-augur-rust](https://github.com/douglaz/bitcoin-augur-rust) `0.2.1` or later. Clients that
never read their answers can keep others from reaching `0.2.0`. `0.1.0` does not name its network, so its quotes are refused, and it
can make its Bitcoin node run out of memory.
If `rpcwhitelist` limits the server's user on the node, it must allow `getmempoolentry`.

A server that refuses the request gives `augurHttp` with the status. HTTP 429 means too many requests, so
try again later. HTTP 503 means the server is not ready or busy.

The server learns the requesting IP address, the target and the time. How often transactions
at these rates confirm within the requested target has yet to be measured.

## Encoding an invoice

What `ln-decode-invoice` prints can be encoded again with `ln-encode-invoice`. A field that cannot be written
is refused by name:

- `invoiceFeatures`: `features` must hold `payment_secret` and `variable_length_onion`, which every payable
  invoice has, and can hold `basic_mpp` and `trampoline_routing`, each `required` or `optional` and once.
  `payment_metadata` is refused because the JSON does not hold the metadata, and `unknown_bits` because it does
  not say which bits.
- `descriptionConflict`: an invoice holds `description` or `description_hash`, never both. With neither, the
  description is empty.
- `timestampMismatch`: `timestamp` and `timestamp_millis` must be the same time. An invoice holds whole seconds,
  so a fraction of a second is cut.

Up to `v1.5.1` the listed features were ignored and `payment_secret` and `variable_length_onion` always written,
`description_hash` was dropped beside a `description`, and only `timestamp_millis` counted. An invoice written
with those versions from such a JSON says less than, or something else than, the JSON did. The `htlc_minimum_msat`
and `htlc_maximum_msat` of a route hop have no place in an invoice and are ignored.

## Output files

`-o` and `--psbt-output` wait for the command's result. An ordinary file is replaced in one
step after the new content is fully written. An error before that step leaves the old file as
it was. The replacement keeps the file's owner, group and read, write and execute permissions.
A new file gets the usual permissions of your shell, but one that `fm-decode-invite -o` or
`fm-encode-invite -o` creates for an invite with an API secret has mode `0600` from the start. If the file
exists it keeps its mode, so a file that others may read stays that way. Up to `v1.5.1` such a new file
had the usual permissions too: `chmod 600` the ones you have.
A symbolic link stays in place while its target is updated. With both flags, the raw PSBT is
saved first. If its write fails, the report is left alone. An error writing the report can leave the new
raw PSBT in place. Both flags with the same file are refused before any request (`outputConflict`); a
device, a pipe, and a path under `/dev/` or `/proc/` can take both.
Two cases are not noticed: hard links to one file, and a symbolic link whose target does not exist yet. The
report then ends up in place of the raw PSBT, or beside it under the other name; it holds the same PSBT as text.

The output file may not be a file the command read: its input file, a signing key, a wallet export, an
invite's JSON, Bitcoin Core's cookie, or the file that standard input was redirected from. Nor may it
be a price file that the report read or has just saved. Such an output is refused with `outputIsInput`
and the file stays as it was. Another spelling of the path, a symbolic link and a hard link are
recognized. A terminal, a pipe or another device may be both. The check is made when the output is
written, so with `--psbt-output` the raw PSBT may already be saved. It cannot protect a file that is
moved or linked elsewhere while the command runs, and it does not cover the certificate bundle that
`SSL_CERT_FILE` names.

Some outputs cannot be replaced that way and are written directly, so a failed write can leave them
incomplete:

- devices, pipes and terminals, and a new file made through a dangling link;
- a file the program already has open. When standard output or standard error is redirected to that
  file, the text goes at the stream's position, also with `>>`;
- a file with more than one hard link or an access control list, or whose owner or group cannot be
  kept;
- a file in a folder where you cannot create files or that hands down an access control list, and a
  file mounted on its own, as into a container;
- a file on a network drive, a FUSE mount, or any file system other than ext2 to ext4, XFS, Btrfs,
  F2FS, bcachefs, ZFS, tmpfs and overlayfs;
- a new file where the file system has no rename that refuses to replace, such as older ZFS;
- any file when Linux's `/proc` is not available.

If the program is killed during a replacement, a `.cyberkrill-*.tmp` file may stay in the folder.

`generate-mnemonic -o` and `fm-decode-ecash -o` only ever create a new owner-only file. When the path
exists, as an input file does, they stop with `outputPathExists`.

## Time limits

Every command that makes a request takes two flags: `convert-amount`, `ln-generate-invoice`,
`fm-fetch-config`, `onchain-list-utxos`, `onchain-create-psbt`, `onchain-create-funded-psbt`,
`onchain-move-utxos`, `onchain-estimate-fee` and `onchain-dca-report`.

```bash
cyberkrill convert-amount 100USD --timeout 3s                       # each price feed gets 3 seconds
cyberkrill fm-fetch-config fed1… --connect-timeout 500ms --timeout 20
cyberkrill onchain-list-utxos --addresses bc1q… --bitcoin-dir "$HOME/.bitcoin" --timeout 120
```

- `--connect-timeout <DURATION>` limits connecting, for each request.
- `--timeout <DURATION>` limits each whole request. LNURL discovery, callback and each redirect hop
  receive their own budget, as do each guardian's GET, POST fallbacks and redirect hops. Each price
  feed and Bitcoin Core call also receives its own budget. Each `onchain-dca-report` price lookup
  shares one budget across its redirects.
- A duration is whole milliseconds (`500ms`), whole seconds (`10s`) or a bare number of seconds
  (`10`), from `1ms` to `3600s`. Anything else, zero included, is refused with `invalidTimeout`
  before any request is made, so the HTTP client is never told "no limit". A flag given twice is
  refused, like every repeated flag.
- A flag left out keeps the default below. A price lookup that another command triggers (a fiat
  amount for `ln-generate-invoice`, `--outputs` or `--max-amount`) takes the flags too, and
  otherwise keeps the price feeds' own defaults.

| Requests | Connect | Whole request |
|---|---|---|
| Price feeds (`convert-amount` and fiat amounts elsewhere), each feed | none of its own | 8 s |
| Invoice requests (`ln-generate-invoice`), each hop | 1 s | 2 s |
| Federation configuration (`fm-fetch-config`), each request | 10 s | 60 s |
| Bitcoin Core RPC, each call | 5 s, the HTTP client's default | 30 s |
| Price history (`onchain-dca-report`), each lookup with its redirects | none of its own | 30 s |
| Augur fee quote | 5 s | 30 s |

Transport deadlines report `rpcTimeout`, `fmTimeout`, `dcaHistoryTimeout`, or a `timeout`
in the transport error of an invoice request, a price feed or an Augur quote.
An Augur response with a completed HTTP error status reports that status.

## Moving coins

`onchain-move-utxos` spends the coins named with `--inputs` to one `--destination`. Everything it takes is
sent, less the fee: there is no change.

**`--max-amount` does not limit what is sent.** Coins are taken largest first until their total reaches the
value, and the last one is taken whole. So the amount sent can be far above the value: of coins of 5, 0.05
and 0.05 BTC, `--max-amount 0.1btc` takes the one of 5 BTC and sends all of it. When all the coins together
are worth less than the value, all are taken. To choose the coins yourself, name them as
`--inputs txid:vout` and leave the flag out.

The JSON holds `selected_total_sats`, what the coins taken are worth together, and `output_sats`, what the
destination gets, beside `fee_sats`. Check them before you sign. Two warnings go to stderr, and the command
goes on:

- `maxAmountExceeded`: the coins taken are worth more than `--max-amount`. It names both amounts.
- `outputBelowDust`: the output is below the dust limit that Bitcoin Core has by default for the
  destination's script: 546 sat for P2PKH, 540 for P2SH, 294 for P2WPKH, and 330 for P2WSH and P2TR. Nodes
  with that setting do not pass the transaction on.

## Signing

The on-chain commands hold no keys. They build an unsigned PSBT through Bitcoin Core, decode PSBTs
and compare a signed transaction with the PSBT that was built; signing happens elsewhere, on the
device or in the wallet that holds the keys. The only private key the program ever reads is the one
`ln-encode-invoice` signs a Lightning invoice with, never a transaction. It comes from `-k <hex>`,
or from `--private-key-file <path>`, `-` for stdin, which keeps it out of the process arguments:
surrounding whitespace is trimmed, `-k` and `--private-key-file` together are refused with
`privateKeyConflict`, the key and the invoice JSON both from stdin with `stdinConflict`, and a file
that cannot be read with `keyReadFailure`. No error message repeats the key. The `destination` in the
JSON must be the public key of the signing key, or nothing is written and the error is `destinationMismatch`:
a payer checks the signature against the destination.

A hand-off to a signer goes like this:

1. **Create** the PSBT with `onchain-create-psbt`, `onchain-create-funded-psbt` or
   `onchain-move-utxos`. Pass `--network` for the network the addresses belong to; it is `mainnet`
   unless given. Save `fee_sats` from the creation JSON along with the PSBT.
2. **Decode** it with `onchain-decode-psbt` and review `locktime`, the inputs (including each
   input's `sequence`), outputs and addresses. An input with a `sighash_type` asks the signer for a signature
   of that hash type: `DEFAULT`, `ALL`, `NONE` or `SINGLE`, the last three also with `|ANYONECANPAY`, or a
   number in hex. Any but `DEFAULT` and `ALL` can leave part of the transaction open to change. Without the
   field the signer uses its default. For a bare PSBT from `onchain-create-psbt` or
   `onchain-move-utxos`, the decoder prints `"fee": null`. Use the saved `fee_sats` in that case.
   When the PSBT carries the input values, read the decoder's `fee` and check that it agrees with
   `fee_sats`.
3. **Sign** it on the device, checking the same outputs and fee in satoshis on its screen. This is the
   check that counts: a dishonest program between you and the device that gets a signature on a changed
   transaction, or one that leaves the outputs open, can keep it and send its own transaction.
4. **Check** what comes back with `onchain-check-signed`, before you broadcast it. The command sees only
   what is handed back to you, so it catches a wrong transaction there and nothing that was kept.

   ```bash
   cyberkrill onchain-check-signed built.psbt signed.psbt
   ```

   Compare its `fee` with the saved `fee_sats`. When `fee` is `null`, neither file has every
   input value: the fee is then still the saved `fee_sats`, because the inputs and outputs are the same.

`onchain-check-signed <ORIGINAL> <SIGNED> [-o FILE]` works offline, reads no key and sends nothing.
`ORIGINAL` is the PSBT from step 1. `SIGNED` is a PSBT, or a raw transaction in hex as wallets and
Core's `finalizepsbt` give it. Each is the text itself, an existing UTF-8 file, or `-` for stdin, which
can hold only one of them. Some devices save a PSBT as a binary file: turn it into text first, with
`base64 -w0 signed.psbt > signed.txt`. The command accepts the signed transaction when all of this
holds:

- It is the same transaction: version, lock time, the inputs in order with their outpoints and
  sequences, and the outputs in order with their scripts and satoshis.
- No input has a value in both files that differs. A raw transaction carries no input values, so
  this applies to a signed PSBT only.
- At least one input holds a signature or final data.
- Every signature it recognizes covers the whole transaction: its hash type is ALL (`0x01`), or it is a
  64-byte Schnorr signature. A signature of any other type lets others change the transaction later.

**It does not verify signatures.** A wrong one passes this check and is refused by the network, which
costs nothing. It does not say whether enough signers of a multi-signature coin have signed either.

The JSON lists for each input its `index`, `txid` and `vout`, a `status` (`unsigned`, `partial` for
signatures in a PSBT that is not final, or `final`) and `signatures`, the number recognized. Once an
input is final only its final data is counted, but a signature kept beside it is still checked. In
final data an ECDSA signature is recognized by its form, and a Taproot signature when it is a key
spend. The signatures of a finished Taproot script spend cannot be told from other data. Such an input
has `unrecognized_final_data` set to `true` and no signature counted: check its hash types in the
signer, or give the command the PSBT from before it was made final. `all_inputs_have_signatures` is
`true` when every input has at least one recognized signature, and `signatures_verified` is always `false`.

**Exit status 0 does not mean that the transaction is ready.** Some inputs may still be unsigned, or hold
final data that was not recognized. A script must check that `all_inputs_have_signatures` is `true` as
well. Even then a multi-signature input may need more signatures: its `status` stays `partial` until the
PSBT is made final.

`fee` is in satoshis, from the original when it has every input value and otherwise from the signed
PSBT, which only repeats what the signer returned; see the witness-only caveat below.

A refusal exits nonzero, prints one error and writes nothing:

| Refusal | When |
|---|---|
| `signedTransactionChanged` | The two are not the same transaction. The text names the first difference, for example `Output 1 pays 2000 sat instead of 1000 sat`. Inputs and outputs are counted from 0. |
| `signedValueMismatch` | Both files give an input a value, and not the same one. |
| `notSigned` | No input of the signed file holds a signature or final data. It is most likely the wrong file. MuSig2 partial signatures are not read. |
| `signatureNotForAll` | A signature does not cover the whole transaction. The text names the input and the hash type. |
| `invalidTransaction` | The signed file is empty, or is hex but not one whole raw transaction. |
| `stdinConflict` | Both arguments are `-`. |
| `inputFailure` | A file or stdin cannot be read as UTF-8 text, for example a binary PSBT. The text names the argument. |
| `psbtBase64` | The text is not Base64. The name of a file that does not exist is read as text, so a mistyped name usually gives this error. |

Before a PSBT is printed or written, the three commands that create one check what Bitcoin Core
sent back against what was asked.

| Refusal | When |
|---|---|
| `psbtRequestMismatch` | All three commands require locktime zero. `onchain-create-psbt` and `onchain-move-utxos` require the requested inputs in order with final sequences (`0xffffffff`) and the requested output scripts and amounts. `onchain-create-funded-psbt` requires distinct outpoints containing every requested input and allows the wallet to choose sequences. It requires the requested outputs and either an integer change position of `-1` for no change or an in-range index identifying the single additional output. When the command chose the change address, that output must pay it. Addresses must belong to the network given by `--network`. |
| `psbtSighashType` | An input of the PSBT asks the signer for a signature of a hash type other than ALL (`0x01`) or DEFAULT (`0x00`). Such a signature can let others change the transaction. The text names the input, counted from 0, and the type. |
| `psbtFeeMismatch` | The PSBT carries unjustified input UTXO records (a previous transaction whose hash does not match the outpoint, an out-of-range index, or disagreeing witness and non-witness outputs), carries UTXO records on only some inputs, lacks input values on `onchain-create-funded-psbt`, or has input values that disagree with the reported fee (Core's `fee` for `onchain-create-funded-psbt`, or the selected total for `onchain-move-utxos` when UTXO records are present). |
| `duplicateInput` | An outpoint is given twice, or once and again through a descriptor in `--inputs`. |
| `duplicateOutput` | A recipient is given twice in `--outputs`: the same address, or the same script in another spelling, such as bech32 in upper case. Give it once with the total amount. Nothing is asked of Core or of a price feed. |
| `insufficientFunds` | The outputs are worth more than the inputs. |
| `wholeSatRequired` | An input amount or a funded fee that Core reports, or an amount in `--outputs`, is not in whole satoshis. |
| `feeTooHigh` | The fee is above 10,000 sat/vB at the predicted size. `onchain-move-utxos` uses script sizes and the two creation commands use input and output counts. `--allow-high-fee` accepts such a fee. |
| `augurFeeLimit` | An Augur quote is above 10 sat/vB and above 5 times Bitcoin Core's estimate, or Core has no estimate. See [Augur fee quotes](#augur-fee-quotes). `--allow-high-fee` accepts such a quote. |
| `unknownInputSize` | `onchain-move-utxos` cannot predict the named input's size for a fee rate. Give the total fee with `--fee`. |

Final sequences and lock time zero have a price on `onchain-create-psbt` and `onchain-move-utxos`:

- The transaction gives **no BIP 125 replacement signal**. When its fee turns out too low, only nodes that
  replace without a signal take a version with a higher fee.
- They **cannot spend a coin whose script needs `older()` or `after()`** to be satisfied. That shows only
  when you sign or finalize. `onchain-create-funded-psbt` has lock time zero too, so `after()` is out of
  reach there as well, and it asks the wallet for no sequence that `older()` would need.

What `fee_sats` reports (subject to the witness-only and node-value caveat below):

- `onchain-create-psbt`: inputs less outputs, from the PSBT's input values when present, or—since
  Core's `createpsbt` puts no values in a PSBT—by asking the node what each input is worth:
  `gettxout` for an unspent output, the mempool included, and otherwise `getrawtransaction`,
  which for a spent output needs a node that indexes transactions (`-txindex`). From
  `getrawtransaction` the value is that of the raw transaction, which must hash to the txid of the input.
  When the node knows neither, the command fails with the node's error. Each input amount must be in whole
  satoshis. `--fee-rate` changes nothing and gives the warning `feeRateIgnored`.
- `onchain-create-funded-psbt`: the fee Core reports, checked against the input values the PSBT
  carries (for a witness-only input, the amount declared in its `witness_utxo` field). One that
  lacks a justified value on any input is refused.
- `onchain-move-utxos`: the planned fee given by `--fee` or calculated from an explicit or Augur
  fee rate. The single output is the selected total less that fee, and any input values carried in the
  PSBT must match that total. The value and script of each input come from the previous transaction the
  node returns, which must hash to the txid of the input. A node without `-txindex` has no such transaction
  for a confirmed coin. **The command then trusts the node**: it takes what `gettxout` answers, as
  `onchain-create-psbt` does. Versions up to `v1.5.1` failed there. Use a node you trust, and have the signer
  check the input values: a node that names too low a value turns the rest into fee.

`onchain-decode-psbt` shows an input's value only when the PSBT justifies it: a previous
transaction must hash to the identifier the input names, and a witness output given beside it must
agree with it. `total_input_value` is `null` when any input has no value, and `fee` is `null`
unless every input has one and the inputs cover the outputs.

When an input has `witness_utxo` without `non_witness_utxo`, `inputValue?` uses the amount
declared in `witness_utxo`: `onchain-decode-psbt`, `onchain-create-psbt` (when the PSBT carries
input values; bare inputs use node RPC answers), and `onchain-create-funded-psbt` rely on those
declared amounts for `fee_sats`, the funded fee check, and the `feeTooHigh` ceiling.
`onchain-move-utxos` checks the planned fee against the ceiling at its predicted size.
With `--fee`, an input of unknown size counts as P2WPKH for this check, and the command skips
wallet script lookups. For SegWit inputs, a `witness_utxo` amount comes from the PSBT's creator,
so the signer's own verification and display remain the check that counts.

## Invoices from a Lightning address

`ln-generate-invoice <ADDRESS> <AMOUNT>` looks a Lightning address up over HTTPS and then asks the callback
URL that the service names for an invoice. Once a request has gone over HTTPS, a callback or a redirect to a
plain `http://` URL is refused before it is asked, also on the local machine (`lnurlInsecureUrl`; the error
names the host). Whoever is on the path of a plain request could answer it with an invoice of their own, for
the same amount and description.

The name before `@` may contain ASCII letters of either case, digits, `-`, `_`, `.` and `+`. It cannot
be `.` or `..`. Give a domain and optional port after `@`, with no `/`, `?`, `#`, `\`, `%`, whitespace
or control characters (`malformedAddress`). Do not include spaces around the address. Domain names
may use either case and end in a dot. Dotted IPv4 addresses also work. For example,
`Ada+tips@wallet.example:8443` is valid. If a rejected address appears in the output file name,
the command can refuse the name before looking up the address.

The first reply must have the tag `payRequest` (`lnurlTag`). The callback URL as supplied by the
service and each redirect's `Location` are limited to 8192 bytes each (`lnurlUrlLimit`). The amount
and your comment are added afterwards and do not count toward that limit.

## HTTPS certificates

HTTPS requests trust the bundle named by `SSL_CERT_FILE`. When it is unset or empty, the first of these
that exists is used, in this order: `/etc/ssl/certs/ca-certificates.crt`,
`/etc/pki/tls/certs/ca-bundle.crt`, `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`,
`/etc/ssl/cert.pem`. With none of them a request fails before connecting. Environment proxies are
ignored.
