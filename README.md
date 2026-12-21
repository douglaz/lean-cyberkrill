# lean-cyberkrill

Bitcoin, Lightning and Fedimint libraries for Lean 4, and a Lean port of the
[cyberkrill](https://github.com/douglaz/cyberkrill) command-line tool built on them.

The pure Lean libraries contain proofs about the code the commands run. Two packages bind native
code, both Rust. `secp256k1` uses RustCrypto's k256 for constant-time RFC 6979 signing. DER parsing,
public-key validation and compression, ECDSA verification, and recovery run in pure Lean 4.
`http-rust` is an HTTP(S) client over ureq and rustls.

The port is Equivalent to the Reference, cyberkrill at commit `27cad1faba86260b06665a89f0af5134d23525c2`.
[`CONTEXT.md`](CONTEXT.md) defines those words, and [`plan.md`](plan.md) holds the scope, the decisions
and what is left before v1: proofs about the app's own money code and the release of the static
binary.

## Packages

| Directory | Root module | Contents |
|---|---|---|
| `packages/sha256` | `Sha256` | SHA-256 and SHA-256d, proved against a transcription of FIPS 180-4 |
| `packages/secp256k1` | `Secp256k1` | Pure Lean DER and public-key parsing, compression, ECDSA verification and recovery, with RFC 6979 signing over k256 |
| `packages/bitcoin` | `Bitcoin` | Hex, CompactSize, Base58Check, bech32/bech32m, addresses, exact amounts, transactions, PSBT, BIP39, SLIP-132, RIPEMD-160, fee estimation |
| `packages/lightning` | `Lightning` | BOLT #11 invoices, LNURL, Lightning addresses, LNURL-pay messages |
| `packages/fedimint-invite` | `FedimintInvite` | Fedimint invite codes, and the federation ID a configuration's endpoints imply |
| `packages/http-rust` | `HttpRust` | An HTTP(S) client over Rust's ureq, with TLS by rustls and its ring provider |
| `packages/cyberkrill` | `Cyberkrill`, `Main` | The command-line tool |

```
sha256 ──► bitcoin ──► lightning
                  └──► fedimint-invite
secp256k1 (Lean + Rust signing)     http-rust (Rust)
all six ──► cyberkrill
```

Pure packages never import the two native bindings. Curve operations that pure code needs (PSBT key
checks, invoice recovery, verification and signing) arrive as a structure of functions, which the app
fills from `secp256k1`. The only other native code is the app's private-file writer, which creates a
mode-`0600` file atomically. It is Rust, in http-rust's crate (`rust/http/src/private_file.rs`).

All the Rust code is one Cargo workspace, [`rust/`](rust/Cargo.toml), with one `Cargo.lock`. An
executable links one Rust static library at most (two would each carry Rust's standard library and
collide on its symbols), so the secp256k1 and HTTP code are library crates (`rust/secp`,
`rust/http`) and the workspace builds three static libraries from them: `liblck_secp.a` for the
`secp256k1` package alone, `liblck_http.a` for `http-rust` alone, and `liblck_native.a` with both.
Each binding's lakefile takes `liblck_native.a` whenever the Lake workspace holds the other binding
too, as the app's does, so every executable links exactly one of them.

Each library package has a README with its entry points, what its `ProofPin` module states, what it
assumes, and the native libraries and environment variables of the two bindings. For all six library
packages, changes to released `ProofPin` statements require a version bump. The app keeps its own
internal `ProofPin`. All seven packages share the `1.0.0-rc1` pre-release version.

The four pure libraries need no native library and no environment variable.
[`examples/consumer`](examples/consumer) is a Lake project outside `packages/` that requires them by
path, calls each and checks the answers:

```bash
cd examples/consumer && lake build && lake exe consumer
```

## Commands

| Command | What it does |
|---|---|
| `version` | Print the version as JSON |
| `convert-amount` | Convert BTC, sats, msats or fiat; fiat uses nine price feeds and needs three answers |
| `generate-mnemonic` | Generate an English BIP39 mnemonic from OS entropy |
| `ln-decode-invoice`, `ln-encode-invoice` | Decode a BOLT #11 invoice; sign one from a JSON file |
| `ln-generate-invoice` | Request an invoice from a Lightning address |
| `ln-decode-lnurl` | Decode an LNURL without fetching it |
| `fm-decode-invite`, `fm-encode-invite` | Decode and encode Fedimint invite codes |
| `fm-fetch-config` | Fetch a federation's configuration from its guardians |
| `onchain-decode-psbt` | Decode a PSBT |
| `onchain-list-utxos` | List unspent outputs through Bitcoin Core |
| `onchain-create-psbt`, `onchain-create-funded-psbt` | Create a PSBT through Bitcoin Core |
| `onchain-move-utxos` | Consolidate unspent outputs through Bitcoin Core |
| `onchain-dca-report` | Report what a descriptor's coins cost on the days they were bought and what they are worth today |

Hardware wallets, Electrum, Esplora and the MCP server of the Reference are not ported.
[`docs/migrating-from-cyberkrill.md`](docs/migrating-from-cyberkrill.md) lists what a user or a script
of the Reference will find different.

The five `onchain-` commands that use Bitcoin Core take `--rpc-url`, and either `--bitcoin-dir`, the
directory that holds Core's `.cookie` file (for regtest, the `regtest` directory inside the data
directory), or `--rpc-user` with `--rpc-password`. To use one wallet of a node that has several
loaded, end the URL with `/wallet/<name>`. The Local suite runs these five against Bitcoin Core;
the Live suite runs `convert-amount` with a fiat amount, `ln-generate-invoice`, `fm-fetch-config`
and `onchain-dca-report` against public services.

When Core refuses a call, the command fails with Core's error code and message, for example
`rpcError: Core rejected the request (code -5): Invalid address`. The message is shown on one line:
escape sequences are removed, other control characters and runs of spaces become one space, and
it is cut at 200 characters, with `...` marking the cut.

### `onchain-dca-report`

```bash
cyberkrill onchain-dca-report --descriptor 'wpkh([fingerprint/84h/0h/0h]xpub…/<0;1>/*)' \
  --bitcoin-dir ~/.bitcoin --cache-dir ~/.cache/cyberkrill-prices -o report.json
```

- Bitcoin Core finds the coins: `getblockchaininfo`, then `scantxoutset` (indexes 0 to 200 of a
  descriptor with `*`), then `getrawtransaction` and `getblock` for each coin, which needs
  `txindex=1`. When `<0;1>` is the descriptor's only multipath selector, Core validates the original
  descriptor and each branch is scanned separately. The report retries the scans up to twice if
  their chain tips differ. Descriptors with other multipath selectors are passed to Core intact.
- With none of `--bitcoin-dir`, `--rpc-user` and `--rpc-password`, the cookie is read from
  `$HOME/.bitcoin`, and the command fails with `dcaHome` when `HOME` is unset. `--rpc-url` defaults
  to `http://127.0.0.1:8332`.
- One price for each day comes from CoinGecko's history
  (`https://api.coingecko.com/api/v3/coins/bitcoin/history?date=DD-MM-YYYY`), in `--currency`
  (default `usd`). Lookups are 300 ms apart and follow at most ten redirects.
- `--cache-dir` keeps each price in `btc_<currency>_<YYYY-MM-DD>.json` with a lowercase currency
  in the filename. An unreadable file, a missing price, or a mismatched date or currency stops
  the report (`dcaCache`).
- Today's price is required (`dcaCurrentPrice`). A coin whose day has no price keeps `null` for
  `price_at_purchase` and `cost_basis`, with a warning on stderr, and the report still succeeds.
  CoinGecko's unauthenticated history can refuse dates more than a year old. A matching cache
  entry supplies the price for such a day. Coins with unknown costs still contribute their full
  current value to unrealized profit, so missing prices can overstate the gain.
- `-o` writes the file only once the whole report exists; a failed report leaves none.

### Time limits

Every command that makes a request takes two flags: `convert-amount`, `ln-generate-invoice`,
`fm-fetch-config`, `onchain-list-utxos`, `onchain-create-psbt`, `onchain-create-funded-psbt`,
`onchain-move-utxos` and `onchain-dca-report`.

```bash
cyberkrill convert-amount 100USD --timeout 3s                       # each price feed gets 3 seconds
cyberkrill fm-fetch-config fed1… --connect-timeout 500ms --timeout 20
cyberkrill onchain-list-utxos --addresses bc1q… --bitcoin-dir ~/.bitcoin --timeout 120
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
| Bitcoin Core RPC (the five `onchain-` commands above), each call | 5 s, the HTTP client's default | 30 s |
| Price history (`onchain-dca-report`), each lookup with its redirects | none of its own | 30 s |

A request that runs out of time fails by name: `rpcTimeout`, `fmTimeout`, `dcaHistoryTimeout`, or a
`timeout` in the transport error of an invoice request or a price feed.

## Signing

The on-chain commands hold no keys. They build an unsigned PSBT through Bitcoin Core and decode
PSBTs; signing happens elsewhere, on the device or in the wallet that holds the keys. The only
private key the program ever reads is the one `ln-encode-invoice` signs a Lightning invoice with,
never a transaction. It comes from `-k <hex>`, or from `--private-key-file <path>`, `-` for stdin,
which keeps it out of the process arguments: surrounding whitespace is trimmed, `-k` and
`--private-key-file` together are refused with `privateKeyConflict`, the key and the invoice JSON
both from stdin with `stdinConflict`, and a file that cannot be read with `keyReadFailure`. No error
message repeats the key.

A hand-off to a signer goes like this:

1. **Create** the PSBT with `onchain-create-psbt`, `onchain-create-funded-psbt` or
   `onchain-move-utxos`. Pass `--network` for the network the addresses belong to; it is `mainnet`
   unless given. Save `fee_sats` from the creation JSON along with the PSBT.
2. **Decode** it with `onchain-decode-psbt` and review `locktime`, the inputs (including each
   input's `sequence`), outputs and addresses. For a bare PSBT from `onchain-create-psbt` or
   `onchain-move-utxos`, the decoder prints `"fee": null`. Use the saved `fee_sats` in that case.
   When the PSBT carries the input values, read the decoder's `fee` and check that it agrees with
   `fee_sats`.
3. **Sign** it on the device, checking the same outputs and fee in satoshis on its screen.
4. **Decode** what the device returns and compare `locktime`, the inputs (including each input's
   `sequence`), and the outputs with step 2. If the returned PSBT carries the input values,
   compare its decoded fee with the saved `fee_sats` before anything is broadcast.

Before a PSBT is printed or written, the three commands that create one check what Bitcoin Core
sent back against what was asked. When a check fails, no result is printed and the
`--psbt-output` file is not written; an `-o` file, opened before the checks, is left empty.

| Refusal | When |
|---|---|
| `psbtRequestMismatch` | All three commands require locktime zero. `onchain-create-psbt` and `onchain-move-utxos` require the requested inputs in order with final sequences (`0xffffffff`) and the requested output scripts and amounts. `onchain-create-funded-psbt` requires distinct outpoints containing every requested input and allows the wallet to choose sequences. It requires the requested outputs and either an integer change position of `-1` for no change or an in-range index identifying the single additional output. When the command chose the change address, that output must pay it. Addresses must belong to the network given by `--network`. |
| `psbtFeeMismatch` | The PSBT carries unjustified input UTXO records (a previous transaction whose hash does not match the outpoint, an out-of-range index, or disagreeing witness and non-witness outputs), carries UTXO records on only some inputs, lacks input values on `onchain-create-funded-psbt`, or has input values that disagree with the reported fee (Core's `fee` for `onchain-create-funded-psbt`, or the selected total for `onchain-move-utxos` when UTXO records are present). |
| `duplicateInput` | An outpoint is given twice, or once and again through a descriptor in `--inputs`. |
| `insufficientFunds` | The outputs are worth more than the inputs. |
| `wholeSatRequired` | An input amount or a funded fee that Core reports, or an amount in `--outputs`, is not in whole satoshis. |
| `feeTooHigh` | The fee is above 10,000 sat/vB, Bitcoin Core's own default ceiling, for the size predicted from the number of inputs and outputs. `--allow-high-fee` accepts such a fee. |

What `fee_sats` reports (subject to the witness-only and node-value caveat below):

- `onchain-create-psbt`: inputs less outputs, from the PSBT's input values when present, or—since
  Core's `createpsbt` puts no values in a PSBT—by asking the node what each input is worth:
  `gettxout` for an unspent output, the mempool included, and otherwise `getrawtransaction`,
  which for a spent output needs a node that indexes transactions (`-txindex`). When the node
  knows neither, the command fails with the node's error. Each input amount must be in whole
  satoshis. `--fee-rate` is accepted and changes nothing.
- `onchain-create-funded-psbt`: the fee Core reports, checked against the input values the PSBT
  carries (for a witness-only input, the amount declared in its `witness_utxo` field). One that
  lacks a justified value on any input is refused.
- `onchain-move-utxos`: the planned fee given by `--fee` or predicted from `--fee-rate` (which
  also drives `feeTooHigh`); the single output is the node-reported selected total less that fee,
  and any input values carried in the PSBT must match that selected total. Each node-reported
  input amount must be in whole satoshis.

`onchain-decode-psbt` shows an input's value only when the PSBT justifies it: a previous
transaction must hash to the identifier the input names, and a witness output given beside it must
agree with it. `total_input_value` is `null` when any input has no value, and `fee` is `null`
unless every input has one and the inputs cover the outputs.

When an input has `witness_utxo` without `non_witness_utxo`, `inputValue?` uses the amount
declared in `witness_utxo`: `onchain-decode-psbt`, `onchain-create-psbt` (when the PSBT carries
input values; bare inputs use node RPC answers), and `onchain-create-funded-psbt` rely on those
declared amounts for `fee_sats`, the funded fee check, and the `feeTooHigh` ceiling.
`onchain-move-utxos` sets `fee_sats` and checks `feeTooHigh` from the planned fee (built from
node-reported input values) and checks PSBT input values, when present, against that selected
total. For SegWit inputs, a `witness_utxo` amount comes from the PSBT's creator, so the signer's
own verification and display remain the check that counts.

## Building and checking

The flake packages the official Lean v4.35.0 release for `x86_64-linux`, so Nix is the only
requirement. It also builds the Rust static libraries from `rust/Cargo.lock` (`nix build
.#lck-native`; each crate is a fixed-output fetch, so the build itself is offline), and
`nix develop` points `LCK_NATIVE_LIB_DIR` at them.

```bash
nix build && ./result/bin/cyberkrill version            # the command-line tool
nix develop -c bash -c 'cd packages/bitcoin && lake build --wfail && lake test'   # one package
nix develop -c bash scripts/check-proof-bar.sh source   # the source checks, in seconds
nix develop -c bash scripts/check-proof-bar.sh          # the whole proof bar
nix flake check -L                                      # everything, in the Nix sandbox
nix build -L --no-link .#checks.x86_64-linux.local      # the Local suite alone
nix run .#live-suite                                    # the Live suite, over the internet
```

`nix flake check` runs four checks. `checks.x86_64-linux.default` builds every package without
warnings, runs every `lake test`, checks that the binary and the two bindings' test drivers each
carry one Rust static library and no C secp256k1, HTTP or TLS library, libsecp256k1, libcurl and
OpenSSL included (`scripts/check-native-deps.sh`), and runs the proof bar.
`checks.x86_64-linux.local` runs the Local suite: the binary that check built, against a regtest
Bitcoin Core 31.1 node that lives for the run in a temporary directory. The Nix sandbox gives it the
loopback interface and no other network. `checks.x86_64-linux.consumer` builds and runs
`examples/consumer` with the Lean toolchain alone, no native library and not the binding packages'
environment variable.
`checks.x86_64-linux.cyberkrill-sh` runs the installer tests offline using local archives and JSON inputs.

`nix run .#live-suite` runs the Live suite with that same binary, the CA bundle from nixpkgs and
Bitcoin Core 31.1 for the regtest node its DCA report reads; `CYBERKRILL_BIN` names another binary
to test instead, such as the static one. It needs the internet, so no check
runs it; `.github/workflows/live-suite.yml` runs it every day and on
demand. It fetches the configuration of two public federations, Bitcoin Principles and Fedi
Testnet on signet. `CYBERKRILL_LIVE_LN_ADDRESS` replaces the Lightning address it asks, and
`CYBERKRILL_LIVE_FEDIMINT_INVITE` replaces both federations with one invite.

`nix run .#vm-suite` runs the VM suite: the static binary in four distributions that have no
Nix, each with its own CA bundle (see "The VM suite" under "The static binary"). It needs KVM
and the internet, so no check runs it either.

`nix develop .#recordings` is a shell with Bitcoin Core for regtest work.

### The musl toolchain

The static v1 release needs a Lean toolchain built against musl. `nix build .#lean-musl` builds
Lean v4.35.0 from source that way, inside the Nix sandbox (`nix/musl/lean-musl.nix`):

```bash
nix build -L .#lean-musl
TOOLCHAIN=$PWD/result
"$TOOLCHAIN/bin/lean" --version # Lean (version 4.35.0, x86_64-unknown-linux-musl, Release)
# Build statically linked executables inside a Lake package directory:
cd path/to/lake-package
LEAN_CC="$TOOLCHAIN/bin/musl-static-cc" "$TOOLCHAIN/bin/lake" build
```

It is a package and not a check. `nix flake check` builds `checks.x86_64-linux.default` and
`checks.x86_64-linux.local`, neither of which depends on it, so the checks and the default
`nix build` still use the official glibc release and do not pay for this build.
The first build compiles Lean from source; subsequent builds reuse the Nix store output. The
build keeps to the cores Nix allows it.

- **Sources.** Lean at `eb6cafb7290e8bd5f2937522d8d804f58f02bafc` (tag v4.35.0), and the three
  things Lean's CMake would download, each fetched by hash and put where CMake looks for it:
  mimalloc v3.4.5, cadical rel-2.1.2 (built with Lean's own `src/cadical.mk`), and the leantar
  v0.1.20 static musl binary.
- **One CMake patch to Lean.** CMake records GMP, libuv and OpenSSL in the link flags it compiles
  into `leanc` and Lake as the `.so` paths it found. The derivation rewrites those three lines of
  `src/CMakeLists.txt` to `-lgmp`, `-luv` and `-lssl -lcrypto`, which a static link can resolve
  against archives. That is the only CMake change (besides `patchShebangs` on Lean's helper
  scripts for the Nix sandbox).
- **Beyond the probe's CMake call.** `-DLEAN_PLATFORM_TARGET=x86_64-unknown-linux-musl`, because
  CMake asks the compiler for the triple with an option only clang has, and gcc leaves it empty.
  git stays among the build tools, as in the probe's shell: CMake will not configure Lean's
  optional checker targets without finding one, though it clones nothing.
- **Compiler wrappers.** `bin/musl-cc` links dynamically against musl and is the default
  `LEAN_CC` of `lake` and `leanc`, while `LEAN_AR` defaults to `bin/llvm-ar` (musl `ar`), so
  neither picks up a host `cc` or `ar` from `PATH`.
  `bin/musl-static-cc` is the `LEAN_CC` for static executables: its link line starts with
  `-static`, adds the static GMP, libuv and OpenSSL archives, and ends in `-Wl,-Bstatic`. It
  links executables only, not shared libraries.
- **What the build checks.** The link flags `leanc` reports hold `-lgmp -luv -lssl -lcrypto` and
  no `.so`. Every file under `bin` and `lib` with a `patchelf`-reported interpreter loads through
  musl, and nothing the toolchain needs at run time is glibc. A hello library and program are
  built cleanly: `Hello:static` archives `libhello_Hello.a` with no `ar` on `PATH`, the executable
  built with Lake and with `leanc` through `musl-static-cc` must be statically linked and print
  its line, and the executable built with the default `LEAN_CC` must load through musl.

`nix/musl/build-lean-musl.sh`, run from `nix develop .#musl`, is the earlier probe of the same
build outside the sandbox.

### The static binary

`nix build .#cyberkrill-static` links `cyberkrill` statically against musl with that toolchain
(`nix/musl/cyberkrill-static.nix`). The binary needs no shared library, no dynamic loader, and no
Nix store closure (only Linux `/dev/urandom` at startup and a CA bundle for HTTPS commands), so it
runs on x86_64 Linux without Nix.

```bash
nix build -L .#cyberkrill-static
./result/bin/cyberkrill version
nix develop -c bash scripts/check-native-deps.sh --static result/bin/cyberkrill
nix develop -c bash scripts/check-static-empty-root.sh result/bin/cyberkrill
```

Like `lean-musl` it is a package and not a check, so `nix flake check` does not build it, and
neither script runs in a check.

- **How it links.** Lake builds the app with `musl-static-cc` as `LEAN_CC`. `LCK_NATIVE_LIB_DIR`
  names the musl build of the Rust static libraries (`nix build .#lck-native-static`, by nixpkgs'
  `pkgsStatic.rustPlatform`), and both binding lakefiles name `liblck_native.a` in it. The link
  line is then the Lean module objects and the two C shims; `-llck_native` (once for each binding,
  the same archive); and the toolchain's own flags: Lean's libraries, `-lstdc++`, and then
  `-lgmp -luv -lssl -lcrypto -lm -ldl -pthread`.
  The compiler adds `libgcc.a`, `libgcc_eh.a` (which also provides the unwinder Rust's standard
  library calls) and musl's `libc.a` last. The build prints the whole line.
- **No OpenSSL, no libsecp256k1.** HTTP and TLS are ureq, rustls and ring, all Rust; ring carries
  its own cryptographic code. Secp256k1 signing uses Rust's k256. Lean 4.35's runtime
  hooks for OpenSSL are stubs that call nothing, but its baked link flags still name
  `-lssl -lcrypto`, so `musl-static-cc` keeps nixpkgs' `pkgsStatic.openssl` on the search path for
  the link to resolve them. The link takes no member from either archive.
- **What the build checks.** It links a second time with `-Wl,--trace,--trace`, requires the same
  bytes, prints each archive the link took members from with the number of members, requires a
  member of `liblck_native.a` and exactly 12 archives, and refuses any member of `libsecp256k1.a`,
  `liblck_secp.a`, `liblck_http.a`, `libssl.a`, `libcrypto.a`, `libcurl.a` or an archive libcurl
  used to bring (`libidn2.a`, `libunistring.a`, `libnghttp2.a`, `libnghttp3.a`,
  `libngtcp2*.a`, `libssh2.a`, `libpsl.a`, `libzstd.a`, `libbrotli*.a`, `libz.a`) and any glibc
  path. `nuke-refs` blanks the Nix store paths compiled into the libraries as text (Lean's header
  path in assertion messages, for one); none is read by the commands, and Nix refuses the output
  if it still refers to any store path (`allowedReferences = [ ]`). Then
  `scripts/check-native-deps.sh --static` and `cyberkrill version` run on the installed binary.
- **`scripts/check-native-deps.sh [--static] [--package secp256k1|http-rust] <binary>`** passes when
  `rust_eh_personality` is defined once, the Rust entry points and their Lean shim functions of
  both bindings are each defined once (with `--package`, that binding's once and the other's
  nowhere), no checked symbol of libsecp256k1, libcurl, OpenSSL or libcurl's former dependencies
  is defined or imported, and no `OpenSSL X.Y.Z` or `libcurl/X.Y` string is in the file. With `--static` it also
  requires `file` to report a statically linked executable, no `INTERP` or `DYNAMIC` header, and
  `ldd` to refuse it as "not a dynamic executable". Without it, `ldd` must resolve every library and
  the closure must hold none of libsecp256k1, libcurl, libssl, libcrypto, libidn2, libunistring,
  libnghttp2, libnghttp3, libngtcp2, libssh2, libpsl, libzstd, libbrotli or libz; `nix flake check`
  runs it on the app and, with `--package`, on the two bindings' test drivers.
- **`scripts/check-static-empty-root.sh <binary>`** runs the binary in an empty root directory,
  under `unshare -rnm` and `chroot`, with no `/nix`, `/lib` or `/usr`. The root holds the binary, a
  throwaway test CA certificate, two input files, and `/dev/urandom` bound from the host, which
  the Lean runtime opens when it starts. Every run has an empty environment apart from the
  variable it names. It runs `version`, `convert-amount`, `ln-decode-invoice`,
  `ln-encode-invoice` (with the BOLT #11 example key, decoded again), `fm-encode-invite`,
  `fm-decode-invite`, `onchain-decode-psbt` and `generate-mnemonic`, whose stdout and stderr it
  never prints, only the exit status, the word count, and the stderr byte count. Then `fm-fetch-config` exercises TLS
  verification against `packages/http-rust/test/responder.py --tls` (`status-418`, standing for no
  Fedimint service) in the same loopback-only network namespace: with `SSL_CERT_FILE` naming the
  test CA, and with `SSL_CERT_FILE` and `NIX_SSL_CERT_FILE` unset and the test CA at
  `/etc/ssl/certs/ca-certificates.crt` (both complete TLS and fail with `fmAllGuardiansFailed:
  fmHttpStatus`); with no CA; and with a CA that did not sign the endpoint (both reject TLS with
  `fmAllGuardiansFailed: fmTls`). The script prints each command (except `generate-mnemonic` output),
  its exit status and the root's file listing.
- **Differences from the default build.** None in the curve operations, HTTP or TLS: both builds
  compile the same crates from the same `Cargo.lock`, once for glibc and once for musl.

The link takes members from these archives, all built by the pinned nixpkgs (musl, static) or,
for Lean's, by `lean-musl`. [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md) derives from this list.

| Archives | From |
|---|---|
| `libInit.a`, `libStd.a`, `libLean.a`, `libleancpp.a`, `libleanrt.a` | Lean 4.35.0 |
| `libgmp.a` | GMP 6.3.0 |
| `libuv.a` | libuv 1.52.1 |
| `liblck_native.a` | The Rust workspace `rust/` (secp256k1 signing over k256, http-rust's crate), built by Rust 1.98.1 with the crates in its `Cargo.lock` and Rust's standard library |
| `libc.a` | musl 1.2.6 |
| `libstdc++.a`, `libgcc.a`, `libgcc_eh.a` | GCC 16.2.0 |

#### The VM suite

`nix run .#vm-suite` boots four distributions that have no Nix (Alpine, Debian, Ubuntu and
Fedora) from their official cloud images under KVM and runs the static binary in each, with the
distribution's own CA bundle and `SSL_CERT_FILE` unset:

```bash
nix build .#cyberkrill-static
nix run .#vm-suite -- --cache "$CACHE_DIR" result/bin/cyberkrill
nix run .#vm-suite -- --cache "$CACHE_DIR" --distro alpine result/bin/cyberkrill   # one guest
```

It needs a readable and writable `/dev/kvm`, the internet (image downloads and the HTTPS checks)
and about 2 GB for the image cache. Run it on demand outside `nix flake check`, with QEMU's
user-mode networking. QEMU, cloud-utils, genisoimage, curl and Python come from the flake's nixpkgs.

- **Images.** `scripts/vm-suite/images.txt` pins each image by its versioned URL and by the
  distribution's published SHA-512 or SHA-256 checksum: Alpine 3.23.4, Debian 13 (20261217-2695),
  Ubuntu 26.04 (release-20261212) and Fedora 44 (44-1.7). An image is downloaded once into the cache
  directory (`--cache` or `CYBERKRILL_VM_CACHE`, required) and checked against its checksum on
  every run. Downloads have a transfer timeout and a checksum mismatch fails the run. When a distribution
  removes a pinned image, update the URL and checksum together.
- **One guest.** A copy-on-write overlay over the read-only cached image, a cloud-init NoCloud
  seed made by `cloud-localds`, and a read-only ISO 9660 payload disk with the binary, its
  SHA-256 and `scripts/vm-suite/guest-check.sh`. cloud-init runs that script as root; the binary
  runs from the payload disk, never from Nix. Guests run in parallel (`--jobs`, default 4), each
  with 2 GiB (`--memory`) and a 900-second limit from start to verdict (`--timeout`). The per-run
  directory, under `--tmp` or `TMPDIR`, holds the overlays, seeds, payload and logs.
- **What each guest checks.** `SSL_CERT_FILE` and `NIX_SSL_CERT_FILE` unset, every command run
  with only `PATH`, `HOME` and `LC_ALL`; `/etc/os-release` names the expected distribution; no
  `/nix`; the binary's SHA-256. The offline commands run in network namespaces with only loopback,
  with the BOLT #11 and PSBT inputs of
  `scripts/check-static-empty-root.sh`: `version`, `convert-amount`, `ln-decode-invoice`,
  `ln-encode-invoice` with the BOLT #11 example key (decoded again), `fm-encode-invite`,
  `fm-decode-invite`, `onchain-decode-psbt` and `generate-mnemonic`, whose phrase is never
  printed. `--private-key-file` from a file and from stdin signs what `-k` signs, and
  `privateKeyConflict`, `stdinConflict` and `keyReadFailure` refuse. `generate-mnemonic -o` creates
  a mode-`0600` file under umasks `022` and `000`, and refuses an existing file and a dangling link
  with `outputPathExists`, leaving the link and its target name intact. Then the CA bundle,
  as `images.txt` expects it for the guest:
  - the first existing path of the binary's probe order is `/etc/ssl/certs/ca-certificates.crt`
    on Alpine, Debian and Ubuntu. Fedora 44 uses
    `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem` directly;
  - `fm-fetch-config` fetches a public federation's configuration over HTTPS with it (the Live
    suite's two invites, two tries each), and fails with `fmAllGuardiansFailed: fmTls` while an
    empty file takes that path's place. The same fetch must succeed again after restoration;
  - the four pinned images have no fallback. With the bundle moved aside the fetch fails TLS,
    then succeeds once the native bundle is restored. The probe order under
    [HTTPS certificates](#https-certificates) also covers the legacy Fedora 43 and RHEL path.
    When a guest has a fallback, the suite checks a successful fetch with it, a TLS failure
    when it is blanked, and a successful fetch after restoring it.
- **Results.** The guest writes one `PASS` or `FAIL` line per check and a verdict to its second
  serial port, which QEMU writes to a file; the guest's console goes to another. The runner
  prints each guest's lines, QEMU diagnostics and the console for failures, and a summary.
  Each guest must report a complete passing verdict before the timeout, power off through
  the guest OS within 60 seconds of the verdict, and have QEMU exit with status 0.
- **Teardown.** On success, failure and interrupt the runner bounds the time allowed to stop
  its active children and signals through Linux PID file descriptors. It checks for surviving
  QEMU processes using the run ID and removes
  partial downloads and the per-run directory. Exit status 3 means cleanup left something behind.

## How behaviour is checked

A behaviour is checked by a Proof or by an End-to-end test against a Real service, and by nothing in
between. There are no stand-in servers, no captured outputs and no committed records of past runs.

- **Offline commands** rest on the library proofs and on Published vectors, valid and invalid: FIPS
  180-4 and CAVP, BIP32, BIP39, BIP173, BIP174, BIP340, BIP350, BIP370, BIP371, BOLT #1, BOLT #11,
  and Wycheproof. RIPEMD-160 uses the authors' messages with expected digests from OpenSSL.
  The Lean kernel checks lightweight vectors when the library builds. Heavy vectors and vectors
  that need native code run in `lake test`.
- **Bitcoin Core commands** are checked by the Local suite on every change
  (`packages/cyberkrill/CyberkrillTests/LocalSuite.lean`). It starts regtest Bitcoin Core twice, once
  with cookie authentication and once with a user and password, and runs the built binary against
  it. The node makes every wallet, key and address during the run, and the wallet exports for
  `--wallet-file` are written from its public keys; nothing is committed. Bitcoin Core judges the
  result: each PSBT from `onchain-create-psbt`, `onchain-create-funded-psbt` and `onchain-move-utxos`
  is decoded, signed, finalized, accepted and mined by Core, and the suite checks the fee Core
  measures against the fee the command reported. It also checks the refusals that write no PSBT:
  addresses of another network, an input given twice, outputs above the inputs and a fee above the
  ceiling, with `--allow-high-fee` accepting the last. PSBTs that differ from the request cannot
  come from an honest node, so `lake test` builds them with the library and hands them to the
  functions that judge Core's answer. `onchain-list-utxos` is checked by address, by descriptor and by
  wallet export against coins the suite paid. The refusals are checked too: wrong credentials, a
  port with nothing behind it, `--wallet-file` on the PSBT commands, and `--descriptor` with
  `--bitcoin-dir`.
  - `onchain-dca-report` runs there against coins of known days: before any other block the suite
    mines three, each with the node's clock set to a day in 2024. Every price the report needs is
    already in `--cache-dir`, so it reaches nothing but the node. The suite checks the exact cost
    basis, profit and loss for one address and for both branches of a descriptor, both ways of
    authenticating, the order of Core's RPC calls as the node's own log records them, `-o`, and
    the refusals, which leave no output file.
  - The warning for a day without a price cannot be shown there: without a cache file the price
    must be looked up, and the Local suite reaches no service. `lake test` shows it against the
    localhost endpoint answering 404.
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
order, behaviour on malformed input and the Reference's bugs are not part of it. The
[differences](#differences-from-the-reference) are listed below.

`scripts/equivalence-run.sh [<lean-binary> [<rust-binary>]]` runs both programs' offline commands
(`version`, `convert-amount` without fiat, `ln-decode-invoice`, `ln-encode-invoice` with the BOLT #11
example key, `ln-decode-lnurl`, `fm-decode-invite`, `fm-encode-invite`, `onchain-decode-psbt` and
`generate-mnemonic`) on the published vectors in this repository and on inputs it writes out, inside
a network namespace with only the loopback interface and a temporary `HOME`. It builds whichever
binary it is not given: `.#default` and the Reference's own flake. It compares parsed JSON values
and success or failure, labels each row `EQUAL` or `DOCUMENTED_DIFF` (naming the difference below)
or `MISMATCH`, and exits 1 on any `MISMATCH`. For `generate-mnemonic` it prints only exit statuses
and word counts. No check runs it, and nothing records its output.

### The proof bar

A theorem is written only when it rules out a wrong answer a command could give. Reviewers ask ten
questions of the elaborated statement; [`AGENTS.md`](AGENTS.md) says what passes each one.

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
| Standard axioms only, and kernel replay | `lake check` from the app. Lean resolves the import closure during the source checks. |
| No unlisted `partial`, `unsafe`, `extern`, `csimp`, `native_decide`, `sorry` and the like | `scripts/check-proof-bar.sh` against `scripts/proof-bar-allowlist.txt` |
| Witnesses that conditional theorems apply, and that refusals refuse | `Vectors` module of each library (`ProofPin` in `sha256`); beside the theorems in the app |
| Published vectors in the kernel | `Vectors` module of each library (`ProofPin` in `sha256`) |
| Exact statements of headline theorems | `ProofPin` module of all six libraries and of the app |
| Core lints | `lake lint --builtin-lint`, with `linter.extra` on |

`lake check` runs without its own sandbox, because that sandbox hides the neighbouring packages a
package depends on. The sandbox protects against hostile sources; these are our own, and the Nix build
has a sandbox around the whole check.

## What is proved

The `ProofPin` module of each library and of the app states its headline theorems in full.

| Library | Headline theorems |
|---|---|
| `sha256` | The compiled `hash` equals the FIPS 180-4 specification, digests are 32 bytes, and `sha256d` is the specification applied twice. |
| `bitcoin` | Hex, Base64, CompactSize, Base58Check, bech32/bech32m, address, transaction, PSBT, BIP39 and SLIP-132 round trips. Accepted Base64 strings and CompactSize values are canonical. Accepted Base58Check and bech32 strings carry a valid checksum. Amounts convert exactly, and precision below one millisatoshi is refused. A PSBT parse is unique and leaves no trailing data. A PSBT input has a value exactly when the PSBT justifies one: a witness output alone gives its declared amount (`inputValue?_witnessUtxo`), while a previous transaction counts only when it hashes to the identifier the input names, and a witness output beside it must agree with it (`inputValue?_nonWitnessUtxo`). A PSBT has a fee exactly when every input has a justified value and the inputs cover the outputs, and the fee plus the outputs is then the exact sum of those values, with no 64-bit wrap (`fee?_spec`). `noInputUtxos` holds exactly when the field-map count matches the inputs and every input omits both `witness_utxo` and `non_witness_utxo` (`noInputUtxos_spec`). `matchesRequest` holds exactly when the locktime is zero and the transaction follows the request. In exact mode this means final input sequences, the same outpoints in order and the same scripts and amounts as a multiset. For a funded request this means distinct input outpoints containing every requested outpoint and the requested outputs after setting aside any change output at its reported position, with the requested change script when specified (`matchesRequest_spec`). A predicted fee is the P2WPKH size, rounded up to virtual bytes, times the rate, rounded half up to a whole satoshi. |
| `lightning` | Tagged fields, hrp amounts and whole bech32 strings round-trip. Amounts below one millisatoshi and amounts that overflow are refused. The signing hash of a decoded, encoded or signed invoice is the BOLT #11 hash of the text as written. |
| `fedimint-invite` | Consensus bytes and invite codes round-trip. An accepted invite carries a valid bech32m checksum. |
| `http-rust` | `HttpRust.parseFinalHeaders` reads a header text that may hold every response head of an exchange. A head ended by CRLF and the same head ended by bare line feeds give the same fields when no line holds a carriage return. Any number of 1xx interim heads before the final head (a 103 Early Hints with its own `Location`, for one) contribute nothing; 101 is final. Lines after the final head's blank line, such as trailers, are ignored. `HttpRust.request` returns the fields `parseFinalHeaders` reads from the final head the native side hands over. |
| `secp256k1` | Strict DER grammar, SEC1 and x-only key checks, compression validity, idempotence and exact tag-04 output, and the refusal and result conditions for ECDSA verification and recovery. `Vectors` checks BIP174 and BIP340 inputs in the kernel. |
| `cyberkrill` | `onchain-move-utxos` selects from the offered entries. With `--max-amount` it takes the shortest prefix, largest first, that reaches the threshold, or all entries if the threshold is out of reach. The output plus the fee equals the exact selected total. A fee at or above that total is refused. A PSBT the command hands on has locktime zero, spends exactly the chosen whole-satoshi inputs in order with final sequences and distinct outpoints, and its one output and the reported fee add up to exactly what those inputs are worth (`MoveUtxos.accept_conserves`). The check `ln-generate-invoice` runs on a service's invoice passes exactly when its amount is the amount asked for and its description hash is the SHA-256 of the service's metadata (`GenerateInvoice.verifyInvoice_spec`). Fiat conversion requires a matching currency and a positive price with valid denominators. It rounds the exact quotient once, to the precision asked for: half up to a millisatoshi or to a satoshi, or down to a satoshi. The nearest millisatoshi and the result must fit in 64 bits, and nonzero fiat must produce a positive result. No function the app defines is `partial`. A frozenkrill export, an invoice file and an invite file pass only as one JSON value with no trailing data, no known field written twice and no lone surrogate where a string is read; an unsigned field passes only when written in digits. `Frozenkrill.parseValue` refuses an export under another wallet name, and `CoreRpc.decodeValue` returns the `result` field of a JSON object if and only if `result` is present and `error` is absent or null. An `error` that is present and not null is refused with the code and message it carries (`CoreRpc.decodeValue_rpc`). A change position counts only when written as an integer, never as `1.0`, `1e0` or `-0`. `CoreRpc.amount` reads a Core JSON amount exactly or refuses it, and `CoreRpc.amountJson` writes one that `CoreRpc.amount` reads back unchanged. Before a request is printed `CoreRpc.wireJson` canonicalizes zero `JsonNumber` values and preserves every nonzero `JsonNumber` value, string, boolean, and null. Only `changepos` is ever cleared in a funded-PSBT result. `TimeoutFlags.parseTimeoutMs` accepts a text if and only if it is digits followed by nothing, `s` or `ms` and comes to between 1 and 3,600,000 milliseconds; what it accepts is never zero and fits the HTTP client's 32-bit limit unchanged. In `onchain-dca-report` a price or an amount is exactly the JSON number read and lies strictly inside binary64's finite range; the profit is the value today less what was invested, and equals the sum of every coin's own gain; the average cost times the bitcoin with a known price is what was invested, and the percentage times what was invested is the profit times one hundred, each being zero instead of a division when its divisor is not positive. Through `JsonBounds.parse` (used for `onchain-dca-report` price-history replies and cache files), JSON reaches the parser only as at most one mebibyte of UTF-8 in which the reader is below 128 levels of nesting after every prefix and every number is within the limits on length, digits and exponent. `DcaReport.cachedPrice` accepts a cache entry only when its `date` and case-insensitive `currency` match the requested key, and `DcaReport.encodeCache` produces only buffers accepted back by `cachedPrice` with a price within `10^-24` of the original. `DcaReport.scanResult` accepts a `scantxoutset` reply if and only if `success` is true with a `bestblock` string and an `unspents` array, and `DcaReport.mergeScans` never combines branches scanned at different `bestblock` tips. |

The Lean proofs leave x-only quadratic-residue completeness unproved. They show that an accepted
x-only key has a field square root. The converse, that every in-range x with a field square root
is accepted, remains open here. The proofs also leave elliptic-curve group-law associativity and
the correspondence of the modular arithmetic with a prime field unproved.

The PSBT commands check the transaction against the request and reject fractional-satoshi
input replies. Each recipient appears once in the destination map (`collapseOutputs_nodup`).
Looking up any recipient gives its last-occurring amount, or no entry if it was absent
(`collapseOutputs_last`). When all recipients are distinct, the array preserves their exact order
and amounts (`collapseOutputs_distinct_eq`). Funded creation
checks the change index and the reported fee against the inspected PSBT. Price aggregation
requires three positive quotes, uses the exact median, and stays between the second-lowest and
second-highest prices. When federation endpoints imply an ID, `FetchConfig.validate` requires
it to match the invite and refuses duplicate peer IDs.

Known limits:

- The BIP173 guarantee that up to four substituted characters are always detected is not proved;
  [`packages/bitcoin/docs/bech32-4-error-plan.md`](packages/bitcoin/docs/bech32-4-error-plan.md) has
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
- The checks `onchain-create-psbt` and `onchain-create-funded-psbt` run on Core's PSBT call the
  proved `matchesRequest`, `totalIn?`, `noInputUtxos` and `totalOut`; the functions that combine them
  (`PsbtCommands.exact`, `PsbtCommands.funded`, `PsbtCommands.checkedTotalIn?`) are tested, not proved.
  For `onchain-create-psbt` and `onchain-create-funded-psbt`, a witness-only input uses the
  `witness_utxo` amount declared in the PSBT (and bare inputs on `onchain-create-psbt` rest on what
  the node says each input is worth), so `fee_sats`, the funded fee check, and the fee ceiling rely
  on those values. `onchain-move-utxos` uses its planned fee (over node-reported input values) for
  `fee_sats` and `feeTooHigh`, and checks PSBT input amounts, when present, against that selected total.
- `MoveUtxos.accept_conserves` and the check on an LNURL invoice take the parsed PSBT and the
  decoded invoice as given. `PsbtCli.inspect` and the invoice decoder use the `secp256k1` library
  for key and signature checks. `lake test` shows `ln-generate-invoice` refusing an invoice that
  fails the check.
- The fee ceiling is measured against the size predicted for P2WPKH inputs and 22-byte output
  scripts, not the size of the signed transaction.
- Base58Check is proved sound (an accepted string has a matching checksum). It gives no guaranteed
  detection of typing errors, so none is claimed.

## What is assumed

- **The Lean kernel** and the three standard axioms, `propext`, `Classical.choice` and `Quot.sound`.
- **The Lean compiler and runtime.** Proofs are about definitions; the compiler translates them. Its
  substitutions are limited to the toolchain's own and the three `@[csimp]` theorems in
  `Bitcoin/Base58.lean`, each of which is a proved equation.
- **The native code**, all Rust, each binding with a C shim that only converts Lean objects:
  signing in `packages/secp256k1` over k256, `packages/http-rust` over ureq, rustls and ring, and the
  private-file writer. Lean sees their functions as opaque. They have tests, not proofs.
- **The specifications as transcribed**: `Sha256/Spec.lean` for FIPS 180-4, and the polynomial,
  alphabets and tables of the other codecs, which the Published vectors anchor.
- **The operating system** for entropy, files and the network, and **the services** for their answers.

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

**BOLT #11**
- The signing hash covers the invoice as written, as BOLT #11 says. The Reference hashes a re-encoding,
  so on an invoice whose amount has leading zeros the two recover different payee keys.
- Non-canonical padding in a byte-valued field (`nonCanonicalPadding`) and leading zeros in `x`, `c` or
  `9` (`leadingZero`) are refused.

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

**Creating PSBTs** (see [Signing](#signing))
- `onchain-create-psbt`, `onchain-create-funded-psbt` and `onchain-move-utxos` refuse a PSBT from
  Bitcoin Core that is not the transaction requested (`psbtRequestMismatch`) or whose own input
  values do not give the fee reported (`psbtFeeMismatch`); a funded PSBT with an input whose value
  it does not carry is refused the same way. The Reference makes neither check.
- The addresses are read for the network given by `--network`, which the Reference ignores on these
  commands. A regtest, testnet or signet address now needs its `--network`; without it the command
  is refused with `psbtRequestMismatch` after Core has answered.
- `fee_sats` of `onchain-create-psbt` is inputs less outputs computed from the PSBT's input values
  (when present, trusting `witness_utxo` on witness-only inputs) or from the node's UTXO/transaction
  lookup. The Reference prints 0, or with `--fee-rate` a prediction that the PSBT need not pay.
  `--fee-rate` is still accepted there and changes nothing. Outputs worth more than the inputs are
  refused with `insufficientFunds`, and an input whose value the node cannot give fails with the
  node's error.
- An outpoint given twice, or once and again through a descriptor, is refused with
  `duplicateInput`. Without the refusal Core builds a PSBT that spends it twice, which no node
  accepts, and `onchain-move-utxos` would count its value twice.
- A fee above 10,000 sat/vB is refused with `feeTooHigh` unless `--allow-high-fee` is given.

**LNURL**
- URLs may be `http` or `https`, with an ASCII domain name or plain dotted IPv4 address. User info,
  IPv6, other IPv4 spellings, non-ASCII hosts and `xn--` hosts are refused with `unsupportedUrlForm`,
  and other schemes with `unsupportedScheme`.
- `ln-generate-invoice` refuses an invoice that is not for the amount asked, or whose description
  hash is not the SHA-256 of the metadata the service sent, with `lnurlInvoiceMismatch` (LUD-06).
  The Reference does not make this check.

**Files and flags**
- `generate-mnemonic -o FILE` creates a new file with mode `0600` and refuses an existing path with
  `outputPathExists`. The Reference overwrites the file with default permissions.
- `--descriptor` with `--bitcoin-dir` is refused with `unsupportedBackend`, as that route needs a library
  that is not ported. The commands that create PSBTs refuse `--wallet-file` for the same reason.
- `version` prints the port's own version, `1.0.0-rc1`. The Reference at its pinned commit prints `0.2.0`.

**Services**
- Before listing a descriptor's coins, both ask Bitcoin Core to import the descriptor and carry on if
  Core refuses. The Reference's request has a range and a label together, which Core 31.1 refuses for
  every descriptor, so it lists only coins the wallet already watched. The port sends the range with
  a ranged descriptor and the label with a single one, and imports each branch of a `<0;1>`
  descriptor.
- `fm-fetch-config` asks each guardian for `/config`, as the Reference does. The public fedimintd
  guardians the Live suite reaches have no such page: they answer `GET` with status 405 and `POST`
  as a JSON-RPC server, so the Reference fails on them. When a guardian answers with an error status
  or as a JSON-RPC server, the port asks it for `client_config` by JSON-RPC over HTTP(S) and reads
  guardian names and the consensus version from that reply.
- `fm-fetch-config` checks the configuration against the invite's federation ID. Fedimint derives
  that ID from `api_endpoints`: the SHA-256 of their consensus encoding (peer id, URL and name of
  each guardian, in peer order). A `client_config` reply states no ID, so the port recomputes it and
  refuses a mismatch with `fmFederationIdMismatch`, malformed endpoints with `fmInvalidApiEndpoints`
  or `fmInvalidPeerId`. A `/config` reply is checked the same way when its endpoints hold URL and
  name; a stated `federation_id` must match too. The Reference compares only a stated
  `federation_id` and otherwise trusts the invite with a warning, which the port still prints for a
  `/config` reply that holds URLs alone and states no ID.

**`onchain-dca-report`**
- Only Bitcoin Core is read. `--electrum` and `--esplora` are refused with `unsupportedBackend`.
- `--rpc-url`, `--rpc-user` and `--rpc-password` are accepted, as on the other Core commands; the
  Reference takes only `--bitcoin-dir` and always asks `http://127.0.0.1:8332`.
- The `backend` field is the Reference's: Rust's debug form of its backend,
  `BitcoinCore { bitcoin_dir: "…" }`. The port writes the directory with the ASCII escapes of that
  form (`\n`, `\r`, `\t`, `\0`, `\\`, `\"`, and `\u{…}` for the other control characters) and
  leaves every other character as it is. Rust also escapes some non-ASCII characters, by a Unicode
  table the port does not carry, so a directory name with such a character prints differently.
  With `--rpc-user` and `--rpc-password` the field is `BitcoinCore { rpc_credentials }`.
- When `<0;1>` is the only multipath selector, Core validates the original descriptor and its
  checksum if present. The port omits that checksum when scanning each branch. The Reference
  keeps it on both branches, where it no longer matches, so Core refuses the scan.
- Prices and figures are exact decimals; a quotient that repeats is printed to 24 places. The
  Reference computes in binary64.
- A price lookup sends `User-Agent: cyberkrill/1.0.0-rc1`. CoinGecko answers a request without one
  with status 403, which is read as a day without a price.
  It sends no `Referer` on a redirect.
- `--currency` is one to sixteen ASCII letters or digits (`invalidCurrency` otherwise), since it
  becomes part of a cache file's name.
- A cache file is at most 1 MiB and holds `date` and `currency` strings and a `price` number.
- A block time from year 10000 on gives the date `unknown`.

**Network limits.** The Reference sets no time limits on invoice and guardian requests, and 30
seconds on a price lookup of `onchain-dca-report`. The port's defaults and the flags that change
them are under [Time limits](#time-limits). A reply to an invoice request, a guardian request, a
Bitcoin Core call or a price lookup of `onchain-dca-report` may be at most 1 MiB.

- JSON replies to `ln-generate-invoice`, `fm-fetch-config`, Bitcoin Core calls and
  `onchain-dca-report` price history, its cache files, and the invoice, invite and wallet-export
  files the commands read may hold numbers of at most 2048 characters, 1024 digits and an exponent
  of at most 1024, and nesting of at most 127 levels (fiat price-feed replies enforce nesting up
  to 127 levels, exact decimal bounds on selected quotes, and binary64 finite range on
  non-selected numbers). A URL or redirect target in `fm-fetch-config` may be at most 8192 bytes.
- ureq reads each reply to `fm-fetch-config` before the port sees it. It parses the response head
  with httparse's default rules, as the Reference's client does, and decodes chunked bodies by its
  own rules. ureq drops the trailer lines of a chunked body; http-rust keeps them and the port
  checks them with the field grammar it applies to the head and the Reference client's limits, so
  a trailer that is not a valid field, 100 trailer fields or a 16 KiB trailer section makes the
  reply a failed read, as in the Reference. A field name repeated around other fields reaches the
  port with its values together, in the order received. Conforming servers send none of these.

## HTTPS certificates

HTTPS requests trust the bundle named by `SSL_CERT_FILE`. When it is unset or empty, the first of these
that exists is used, in this order: `/etc/ssl/certs/ca-certificates.crt`,
`/etc/pki/tls/certs/ca-bundle.crt`, `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`,
`/etc/ssl/cert.pem`. With none of them a request fails before connecting. Environment proxies are
ignored.

## Licence

Dual-licensed under MIT or Apache-2.0, at your option: [`LICENSE-MIT`](LICENSE-MIT),
[`LICENSE-APACHE`](LICENSE-APACHE). Code and vectors copied from other projects keep their own notice
or provenance file beside them.

### Licence metadata, re-checked for v1

- GitHub detects the repository's licence as `Apache-2.0`, in both the REST `license.spdx_id` and
  the GraphQL `licenseInfo.spdxId`, from the two root files
  (`curl -fsS https://api.github.com/repos/douglaz/lean-cyberkrill`).
- `nix develop -c lake reservoir-config`, run in each of the seven packages, reports
  `"license": "MIT OR Apache-2.0"` and `licenseFiles` naming the root `LICENSE-MIT` and
  `LICENSE-APACHE` (through `../../`). The six library packages report `"readmeFile": "README.md"`,
  their own README; the app reports `"readmeFile": null`. Every package reports an empty
  `homepage`.
- The docstring of `license` in Lake v4.35.0 (`Lake/Config/PackageConfig.lean`) still says
  Reservoir "currently only supports single identifier SPDX expressions". Reservoir's indexer
  ([leanprover/reservoir](https://github.com/leanprover/reservoir) @ `5c4ddb0`,
  `scripts/utils/repo.py`) still takes a package's licence from GitHub's `licenseInfo.spdxId`, so a
  listed package would show Apache 2.0. The lakefiles keep the accurate expression (`plan.md` §5).
- The same indexer finds packages by searching for a `lake-manifest.json` at a repository's root.
  This repository has none there, so Reservoir cannot discover any of its packages while they
  live in subdirectories. [`docs/package-split.md`](docs/package-split.md) weighs splitting them out.

### Third-party notices and Phase 10b obligations

`v1.0.0-rc1` keeps the monorepo layout through 1.1 and uses the LGPL-3.0 §4(d)(0)
source-to-relink route for GNU GMP 6.3.0, which the Lean 4.35.0 runtime links statically.
Build the release assets with `nix build .#release-bundle`.

- `cyberkrill-v1.0.0-rc1-x86_64-linux-static` is the standalone static binary.
- `cyberkrill-v1.0.0-rc1-x86_64-linux-static.tar.gz` includes the same binary, `LICENSE-MIT`,
  `LICENSE-APACHE`, [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md), the accompanying
  third-party licence texts, and [`RELEASE-NOTICES.txt`](docs/RELEASE-NOTICES.txt). The GMP
  licence files `COPYINGv3` and `COPYING.LESSERv3` are included as `licenses/GPL-3.0.txt`
  and `licenses/LGPL-3.0.txt`. The GCC runtime licence and exception are included as
  `licenses/third-party/gcc/COPYING3` and `licenses/third-party/gcc/COPYING.RUNTIME`.
- `gmp-6.3.0.tar.xz` is the unmodified upstream archive used to build the linked `libgmp.a`.
- `SHA256SUMS` covers the standalone binary and both archives. Run `sha256sum -c SHA256SUMS`
  from the bundle directory to verify them.

Distribute the assets together with access to the application source at the `v1.0.0-rc1`
tag. The tag supplies the source, build instructions and `flake.lock`. The release notice
shows how to override the static GMP source in `flake.nix` and run
`nix build .#cyberkrill-static` to relink with a modified library.

### Quick install (`cyberkrill.sh`)

Run the release wrapper with Bash on `x86_64-linux`.

```bash
curl -sSfL https://raw.githubusercontent.com/douglaz/lean-cyberkrill/master/cyberkrill.sh | bash -s -- version
```

Save the wrapper as `cyberkrill.sh` for future runs.

```bash
curl -sSfL https://raw.githubusercontent.com/douglaz/lean-cyberkrill/master/cyberkrill.sh -o cyberkrill.sh
chmod +x cyberkrill.sh
./cyberkrill.sh version
```

The wrapper uses `curl` with trusted CA certificates, GNU coreutils and tar, `awk`, `gzip`, and
`flock` from util-linux. It uses `sha256sum` or `shasum` for archive verification. With no pinned tag,
`jq` or `python3` selects the first non-draft release with the latest `published_at` from the first
page of the GitHub Releases API, which contains up to 100 releases. The wrapper checks every
downloaded archive against `SHA256SUMS` before installing or running its binary. It installs in
`$HOME/.local/bin` by default and keeps release notices and licences in `.cyberkrill-notices/`
beside the binary.

- `--no-update` skips update checks for an installed binary that matches the requested repository
  and any pinned tag. It still allows a first install and refuses an installed binary with mismatched
  or missing release metadata.
- `--check-update` checks immediately. Run it without a subcommand to update or report the current status.
- `--` passes everything after it to the binary. The wrapper also stops parsing its own flags at the first subcommand or other argument.

Set `CYBERKRILL_INSTALL_DIR` to choose the install directory, `CYBERKRILL_RELEASE_TAG` to
pin a release such as `v1.0.0-rc1`, or `CYBERKRILL_NO_UPDATE=1` to skip periodic checks.
`CYBERKRILL_REPO` selects the GitHub release repository. Changing the repository or pinned tag
requires a matching install. If the update fails, the wrapper can only run a binary already installed
from the requested repository and, when pinned, the requested tag. The installer reserves
`${CYBERKRILL_INSTALL_DIR:-$HOME/.local/bin}/cyberkrill` for the binary. Name the wrapper
`cyberkrill.sh` or set `CYBERKRILL_INSTALL_DIR` to a different directory.

When the wrapper is run as a file whose resolved path sits beside a checkout's `.git` entry, it
runs the first executable local build it finds at `result/bin/cyberkrill` or
`packages/cyberkrill/.lake/build/bin/cyberkrill` in that checkout. A leading `--check-update` wrapper
flag or a nonempty `CYBERKRILL_RELEASE_TAG` or `CYBERKRILL_REPO` disables this shortcut. After `--`
or a subcommand, `--check-update` is forwarded to the binary and the shortcut still applies.

On systems without `/proc`, the wrapper holds a shared `flock` on the install directory across
`exec`. Concurrent updates wait until the command exits.

### Release material

- [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md): the notices above, component by component.
- [`docs/package-split.md`](docs/package-split.md): a split recommendation for each package.
- [`docs/upstream-patches/`](docs/upstream-patches/README.md): the upstream fixes as local patches,
  not yet sent.
- [`docs/migrating-from-cyberkrill.md`](docs/migrating-from-cyberkrill.md): the guide for users of the
  Reference.
- `scripts/equivalence-run.sh`: the offline comparison with the Reference described under
  [Equivalence](#equivalence).
