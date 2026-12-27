# lean-cyberkrill

Bitcoin, Lightning and Fedimint libraries for Lean 4, and a port of the
[cyberkrill](https://github.com/douglaz/cyberkrill) command-line tool built on them.
[v1.4.1](https://github.com/douglaz/lean-cyberkrill/releases/tag/v1.4.1) ships a static
binary for x86_64 Linux. The project is dual-licensed under MIT or Apache-2.0.

## Quick install (x86_64-linux)

Download the Bash wrapper at the `v1.4.1` tag and pin the binary to the same release.
The wrapper checks the downloaded archive against the release's `SHA256SUMS` before
installing it and running `version`.

```bash
curl -fsSL https://raw.githubusercontent.com/douglaz/lean-cyberkrill/v1.4.1/cyberkrill.sh -o cyberkrill.sh &&
  CYBERKRILL_RELEASE_TAG=v1.4.1 bash ./cyberkrill.sh version
```

For a direct download, the checksum command selects the standalone binary's entry
from the release manifest.

```bash
release_url=https://github.com/douglaz/lean-cyberkrill/releases/download/v1.4.1
binary=cyberkrill-v1.4.1-x86_64-linux-static
curl -fsSLO "$release_url/$binary" &&
  curl -fsSLO "$release_url/SHA256SUMS" &&
  awk -v binary="$binary" '$2 == binary' SHA256SUMS | sha256sum --check --strict - &&
  chmod +x "$binary" &&
  "./$binary" version
```

See [Release and licensing](docs/release-and-licensing.md) for wrapper flags, environment
variables, latest-release selection, release assets and GMP relinking.

## Packages

| Lake package | Root module | Contents |
|---|---|---|
| [sha256](packages/sha256/README.md) | `Sha256` | SHA-256 and SHA-256d, proved against a transcription of FIPS 180-4 |
| [secp256k1](packages/secp256k1/README.md) | `Secp256k1` | Pure Lean DER and public-key parsing, compression, ECDSA verification and recovery, with RFC 6979 signing over RustCrypto's k256 |
| [bitcoin](packages/bitcoin/README.md) | `Bitcoin` | Hex, CompactSize, Base58Check, bech32/bech32m, addresses, exact amounts, `bitcoin:` payment links, transactions, PSBT, BIP39, SLIP-132, RIPEMD-160, fee estimation |
| [lightning](packages/lightning/README.md) | `Lightning` | BOLT #11 invoices, BOLT #12 offers, LNURL, Lightning addresses, LNURL-pay messages |
| [fedimint-invite](packages/fedimint-invite/README.md) | `FedimintInvite` | Fedimint invite codes, what ecash holds, and the federation ID a configuration's endpoints imply |
| [http-rust](packages/http-rust/README.md) | `HttpRust` | An HTTP(S) client over Rust's ureq, with TLS by rustls and its ring provider |
| [cyberkrill](packages/cyberkrill/README.md) | `Cyberkrill`, `Main` | The command-line tool |

All seven packages share version `1.4.1`. Changing a released `ProofPin` statement in any
of the six libraries requires a version bump. The app keeps its own internal `ProofPin`.
Each library README lists its entry points, proof statements and assumptions. The two
bindings also document their native library and environment requirements.

The four pure libraries need no native library or environment variable.
[examples/consumer](examples/consumer/README.md) is a Lake project outside `packages/`
that requires all four by path, calls each and checks the answers. Run it with Lean on
your path.

```bash
cd examples/consumer && lake build && lake exe consumer
```

The [package layout and native linking](docs/static-build.md#package-layout-and-native-linking)
section maps the dependencies and explains how the app links a single Rust archive.

## Commands

### General

| Command | What it does |
|---|---|
| `version` | Print the version as JSON |
| `convert-amount` | Convert BTC, sats, msats or fiat. Fiat conversion uses nine price feeds and needs three answers. |
| `generate-mnemonic` | Generate an English BIP39 mnemonic from OS entropy |

### Lightning and Fedimint

| Command | What it does |
|---|---|
| `ln-decode-invoice`, `ln-encode-invoice` | Decode a BOLT #11 invoice or sign one from a JSON file |
| `ln-decode-offer`, `decode-uri` | Inspect a BOLT #12 offer or a [Bitcoin payment link](docs/cli-usage.md#offers-and-payment-links) |
| `ln-generate-invoice` | Request an invoice from a Lightning address |
| `ln-decode-lnurl` | Decode an LNURL without fetching it |
| `fm-decode-invite`, `fm-encode-invite` | Decode and encode Fedimint invite codes |
| `fm-decode-ecash` | Show the federation, total and denominations of [Fedimint ecash](docs/cli-usage.md#fedimint-ecash-and-invites) without printing anything that can spend it |
| `fm-fetch-config` | Fetch a federation's configuration from its guardians |

### Bitcoin on-chain

| Command | What it does |
|---|---|
| `onchain-decode-psbt` | Decode a PSBT offline |
| `onchain-check-signed` | Compare a [signed transaction](docs/cli-usage.md#signing) with the PSBT that was built, and refuse recognized signatures that leave part of it open. Offline; it does not verify signatures. |
| `onchain-list-utxos` | List unspent outputs through Bitcoin Core |
| `onchain-create-psbt`, `onchain-create-funded-psbt` | Create an unsigned PSBT through Bitcoin Core |
| `onchain-move-utxos` | Consolidate unspent outputs through Bitcoin Core |
| `onchain-estimate-fee` | Quote a confirmation target from an Augur server you specify, with the option to use the quote when creating a funded PSBT or consolidating outputs. [Augur fee quotes](docs/cli-usage.md#augur-fee-quotes) |
| `onchain-dca-report` | Report what a descriptor's coins cost on their purchase days and what they are worth today |

See [CLI usage](docs/cli-usage.md) for Bitcoin Core authentication, the
[DCA report and price cache](docs/cli-usage.md#onchain-dca-report),
[request time limits](docs/cli-usage.md#time-limits), the
[signing hand-off](docs/cli-usage.md#signing) and
[HTTPS certificates](docs/cli-usage.md#https-certificates).

The port is Equivalent to the Reference at commit `27cad1faba86260b06665a89f0af5134d23525c2`.
[CONTEXT.md](CONTEXT.md) defines the terms and [plan.md](plan.md) records the scope and
decisions. Hardware wallets, Electrum, Esplora and the MCP server were outside the port.
See the [migration guide](docs/migrating-from-cyberkrill.md) for changes that affect existing users and scripts.

## Building and checking

On x86_64 Linux, Nix provides the official Lean v4.35.0 toolchain and builds the Rust
archives from `rust/Cargo.lock`.

```bash
nix build
./result/bin/cyberkrill version
nix flake check -L
nix build .#cyberkrill-static
nix build .#release-bundle
nix run .#live-suite
```

The [static build guide](docs/static-build.md) covers per-package checks, the Nix shells,
the musl toolchain, the static link audit and the VM suite. The static binary runs
without Nix or shared libraries.

## Verification and proofs

Proofs cover the code the commands run. The six library `ProofPin` modules and the
app's internal `ProofPin` pin their headline statements. At v1, the proof bar lists
seven allow-listed constructs across 174 Lean files. Published vectors cover valid
and invalid inputs. The kernel checks lightweight vectors as part of the build.

| Check | Coverage |
|---|---|
| Local suite | End-to-end tests against regtest Bitcoin Core on every `nix flake check` |
| Live suite | Daily and on-demand checks against public price, Lightning and Fedimint services, including price history for the DCA report |
| Equivalence | On-demand comparison of offline commands against the pinned Reference |
| VM suite | On-demand runs of the static binary in Alpine, Debian, Ubuntu and Fedora with their own CA bundles |

[Verification and proofs](docs/verification-and-proofs.md) documents the seven proof-bar
checks, headline theorems, assumptions and limits.

## Documentation map

| Guide | Contents |
|---|---|
| [CLI usage](docs/cli-usage.md) | Core RPC, DCA reports, time limits, signing and certificates |
| [Static build](docs/static-build.md) | Developer commands, musl, linked archives and VM checks |
| [Verification and proofs](docs/verification-and-proofs.md) | End-to-end tests, Reference comparison and proof coverage |
| [Reference differences](docs/reference-differences.md#differences-from-the-reference) | Detailed catalogue of behavioural differences |
| [Migrating from cyberkrill](docs/migrating-from-cyberkrill.md) | Compatibility and migration by command |
| [Release and licensing](docs/release-and-licensing.md) | Installer, release material, licence metadata and GMP obligations |
| [Package split](docs/package-split.md) | Split recommendations by package |
| [Upstream fixes](docs/upstream-fixes.md) | Fixes proposed for the projects that supplied code |
| [btc-verified integration](docs/btc-verified-integration.md) | Post-v1 transaction-equivalence plan and decisions |

## Licence

Use the project under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE). Copied code
and vectors carry their own notices or provenance. The static release uses the
LGPL-3.0 §4(d)(0) source-to-relink route for GNU GMP 6.3.0. See the
[release obligations](docs/release-and-licensing.md#third-party-notices-and-phase-10b-obligations),
[release notices](docs/RELEASE-NOTICES.txt) and [third-party notices](THIRD-PARTY-NOTICES.md).
