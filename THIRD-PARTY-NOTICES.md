# Third-party notices

lean-cyberkrill's own code is dual-licensed under MIT or Apache-2.0 (`LICENSE-MIT`,
`LICENSE-APACHE`). This file lists the third-party material that ends up in what the project builds
and the licence each comes under. The release bundle includes these notices and the relinking
instructions in `RELEASE-NOTICES.txt`.

Versions and licences were read from the pinned nixpkgs (`fe13242281a67641c0102cdb1087f0ebe586c7df`,
`pkgsStatic`), from the source archives those derivations fetch, and, for Lean and mimalloc, from the
sources `nix/musl/lean-musl.nix` pins. The tables give the licence locations in each pinned source.
The release archive carries the GMP licence texts and the third-party licence material in `licenses/`.
The GCC runtime licence and exception from the pinned GCC source are included as
`licenses/third-party/gcc/COPYING3` and `licenses/third-party/gcc/COPYING.RUNTIME`.

## 1. The static release binary

`nix build .#cyberkrill-static` links members from the [13 archives in the static build guide](docs/static-build.md#linked-archives).
Each archive comes from one component below; the Rust crates inside `liblck_native.a` follow in their
own table.

| Archives | Component and version | Licence (SPDX) | Copyright notice | Licence files in the source |
|---|---|---|---|---|
| `libInit.a`, `libStd.a`, `libLean.a`, `libleancpp.a`, `libleanrt.a` | [Lean 4](https://github.com/leanprover/lean4) v4.37.1 (`6be762c4573d467cf3159beda61a8e74cc269a36`) | Apache-2.0 | Per-file headers: Microsoft Corporation, Lean FRO, LLC, and other contributors | `LICENSE` (no `NOTICE` file) |
| inside `libleanrt.a` | [mimalloc](https://github.com/microsoft/mimalloc) v3.4.5, compiled into Lean's runtime (`mimalloc.cpp.o`) | MIT | Copyright (c) 2018-2025 Microsoft Corporation, Daan Leijen | `LICENSE` |
| `libcadical.a` | [CaDiCaL](https://github.com/arminbiere/cadical) 3.0.1, which Lean links | MIT | Copyright (c) 2016-2026 Armin Biere, Mathias Fleury, Nils Froleyks, Katalin Fazekas, Florian Pollitt and Tobias Faller (`LICENSE` gives each one's years and university) | `LICENSE` |
| `libgmp.a` | [GMP](https://gmplib.org) 6.3.0 | LGPL-3.0-or-later OR GPL-2.0-or-later | Per-file headers: Free Software Foundation, Inc. | `COPYING.LESSERv3`, `COPYINGv3`, `COPYINGv2` |
| `libuv.a` | [libuv](https://github.com/libuv/libuv) 1.52.1 | MIT; `tree.h` BSD-2-Clause; `inet_pton`/`inet_ntop` ISC | Copyright (c) 2015-present libuv project contributors; Copyright Joyent, Inc. and other Node contributors; `tree.h` Niels Provos; `src/inet.c` Internet Systems Consortium, Inc. | `LICENSE`, `LICENSE-extra` |
| `liblck_native.a` | The repository's Rust workspace (`rust/`): the crates `lck-secp-core`, `lck-http-core` and `lck-native` 0.1.0, with the crates below and Rust 1.98.1's standard library (`std`, `core`, `alloc`, `compiler_builtins`), built by the pinned nixpkgs `pkgsStatic.rustPlatform` | Our crates: MIT OR Apache-2.0. Rust's standard library: MIT OR Apache-2.0, taken under MIT; `compiler_builtins`: MIT AND Apache-2.0 WITH LLVM-exception AND (MIT OR Apache-2.0) | Our crates: lean-cyberkrill developers; Rust: The Rust Project Developers; compiler-rt: the LLVM Project | `LICENSE-MIT`, `LICENSE-APACHE` in Rust's source; `library/compiler-builtins` licence files |
| `libc.a` | [musl](https://musl.libc.org) 1.2.6 | MIT | Copyright © 2005-2020 Rich Felker, et al. | `COPYRIGHT` |
| `libstdc++.a`, `libgcc.a`, `libgcc_eh.a` | [GCC](https://gcc.gnu.org) 16.2.0 runtime libraries | GPL-3.0-or-later WITH GCC-exception-3.1 | Free Software Foundation, Inc. | `COPYING3`, `COPYING.RUNTIME` |

Lean's sources carry one change in this build: `nix/musl/lean-musl.nix` rewrites three link-flag
lines of `src/CMakeLists.txt`. No file compiled into the binary changes.

### Rust crates in `liblck_native.a`

`rust/Cargo.lock` pins every crate. These are the crates compiled into the library: k256 and the
crates it uses for the curve operations, ureq, rustls, ring and the crates they use for HTTP(S);
`cc`, `shlex` and `find-msvc-tools` only build ring's C and assembly files, and `autocfg` 1.5.2
(Apache-2.0 OR MIT, Copyright (c) 2018 Josh Stone) only runs num-traits' build script, so none of
those four is linked. None is under the LGPL or GPL.
Crates offered under a choice that includes MIT are taken under MIT.

| Crate and version | Licence (SPDX) | Copyright notice | Licence files in the crate |
|---|---|---|---|
| [ureq](https://github.com/algesten/ureq) 3.6.0 | MIT OR Apache-2.0 | Copyright (c) 2019 Martin Algesten | `LICENSE-MIT`, `LICENSE-APACHE` |
| [ureq-proto](https://github.com/algesten/ureq-proto) 0.7.2 | MIT OR Apache-2.0 | Copyright 2022 Martin Algesten | `LICENSE-MIT.txt`, `LICENSE-APACHE.txt` |
| [utf8-zero](https://github.com/algesten/utf8-zero) 0.8.1 | MIT OR Apache-2.0 | Simon Sapin, Martin Algesten (crate authors; the licence file names none) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [rustls](https://github.com/rustls/rustls) 0.23.49 | Apache-2.0 OR ISC OR MIT | Copyright (c) 2016 Joseph Birr-Pixton | `LICENSE-MIT`, `LICENSE-ISC`, `LICENSE-APACHE` |
| [rustls-webpki](https://github.com/rustls/webpki) 0.103.17 | ISC | Copyright 2015 Brian Smith | `LICENSE` |
| [rustls-pki-types](https://github.com/rustls/pki-types) 1.16.0 | MIT OR Apache-2.0 | Copyright (c) 2023 Dirkjan Ochtman | `LICENSE-MIT`, `LICENSE-APACHE` |
| [ring](https://github.com/briansmith/ring) 0.17.14 | Apache-2.0 AND ISC | Copyright 2015-2025 Brian Smith; BoringSSL and OpenSSL authors for the code `LICENSE-BoringSSL` covers; the other holders `LICENSE-other-bits` lists | `LICENSE`, `LICENSE-BoringSSL`, `LICENSE-other-bits` (no `NOTICE` file) |
| [untrusted](https://github.com/briansmith/untrusted) 0.9.0 | ISC | Copyright 2015-2016 Brian Smith | `LICENSE.txt` |
| [subtle](https://github.com/dalek-cryptography/subtle) 2.6.1 | BSD-3-Clause | Copyright (c) 2016-2024 Isis Agora Lovecruft; Copyright (c) 2016-2017 Isis Agora Lovecruft, Henry de Valence | `LICENSE` |
| [zeroize](https://github.com/RustCrypto/utils) 1.9.2 | Apache-2.0 OR MIT | Copyright (c) 2018-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [getrandom](https://github.com/rust-random/getrandom) 0.2.17 | MIT OR Apache-2.0 | Copyright (c) 2018-2024 The rust-random Project Developers; Copyright (c) 2014 The Rust Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [http](https://github.com/hyperium/http) 1.6.0 | MIT OR Apache-2.0 | Copyright (c) 2017 http-rs authors | `LICENSE-MIT`, `LICENSE-APACHE` |
| [httparse](https://github.com/seanmonstar/httparse) 1.10.1 | MIT OR Apache-2.0 | Copyright (c) 2015-2025 Sean McArthur | `LICENSE-MIT`, `LICENSE-APACHE` |
| [bytes](https://github.com/tokio-rs/bytes) 1.12.2 | MIT | Copyright (c) 2018 Carl Lerche | `LICENSE` |
| [base64](https://github.com/marshallpierce/rust-base64) 0.23.1 | MIT OR Apache-2.0 | Copyright (c) 2025 Alice Maz, Marshall Pierce | `LICENSE-MIT`, `LICENSE-APACHE` |
| [percent-encoding](https://github.com/servo/rust-url) 2.3.2 | MIT OR Apache-2.0 | Copyright (c) 2013-2025 The rust-url developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [itoa](https://github.com/dtolnay/itoa) 1.0.19 | MIT OR Apache-2.0 | David Tolnay (crate author; the licence file names none) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [log](https://github.com/rust-lang/log) 0.4.35 | MIT OR Apache-2.0 | Copyright (c) 2014 The Rust Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [once_cell](https://github.com/matklad/once_cell) 1.21.4 | MIT OR Apache-2.0 | Aleksey Kladov (crate author; the licence file names none) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [libc](https://github.com/rust-lang/libc) 0.2.191 | MIT OR Apache-2.0 | Copyright (c) The Rust Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [cfg-if](https://github.com/rust-lang/cfg-if) 1.0.5 | MIT OR Apache-2.0 | Copyright (c) 2014 Alex Crichton | `LICENSE-MIT`, `LICENSE-APACHE` |
| [k256](https://github.com/RustCrypto/elliptic-curves) 0.14.0 | Apache-2.0 OR MIT | Copyright (c) 2020-2024 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [primeorder](https://github.com/RustCrypto/elliptic-curves) 0.14.0 | Apache-2.0 OR MIT | Copyright (c) 2020-2023 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [primefield](https://github.com/RustCrypto/elliptic-curves) 0.14.0 | Apache-2.0 OR MIT | Copyright (c) 2024-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [wnaf](https://github.com/RustCrypto/elliptic-curves) 0.14.1 | Apache-2.0 OR MIT | Copyright (c) 2018-2025 `group` crate developers; Copyright (c) 2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [ecdsa](https://github.com/RustCrypto/signatures) 0.17.1 | Apache-2.0 OR MIT | Copyright (c) 2018-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [rfc6979](https://github.com/RustCrypto/signatures) 0.6.0 | Apache-2.0 OR MIT | Copyright (c) 2018-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [elliptic-curve](https://github.com/RustCrypto/traits) 0.14.3 | Apache-2.0 OR MIT | Copyright (c) 2020-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [signature](https://github.com/RustCrypto/traits) 3.0.0 | Apache-2.0 OR MIT | Copyright (c) 2018-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [digest](https://github.com/RustCrypto/traits) 0.11.3 | MIT OR Apache-2.0 | Copyright (c) 2017 Artyom Pavlov; Copyright (c) 2017-2025 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [crypto-common](https://github.com/RustCrypto/traits) 0.2.2 | MIT OR Apache-2.0 | Copyright (c) 2021-2026 RustCrypto Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [sha2](https://github.com/RustCrypto/hashes) 0.11.3 | MIT OR Apache-2.0 | Copyright (c) 2006-2009 Graydon Hoare; Copyright (c) 2009-2013 Mozilla Foundation; Copyright (c) 2016 Artyom Pavlov; Copyright (c) 2016-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [hmac](https://github.com/RustCrypto/MACs) 0.13.0 | MIT OR Apache-2.0 | Copyright (c) 2017 Artyom Pavlov | `LICENSE-MIT`, `LICENSE-APACHE` |
| [crypto-bigint](https://github.com/RustCrypto/crypto-bigint) 0.7.12 | Apache-2.0 OR MIT | Copyright (c) 2021-2026 The RustCrypto Project Developers; Copyright (c) 2023 Privacy Scaling Explorations Team (`src/modular/safegcd.rs`) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [der](https://github.com/RustCrypto/formats) 0.8.3 | Apache-2.0 OR MIT | Copyright (c) 2020-2026 The RustCrypto Project Developers; Copyright (c) 2016 The humantime Developers (`src/datetime.rs`) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [sec1](https://github.com/RustCrypto/formats) 0.8.1 | Apache-2.0 OR MIT | Copyright (c) 2021-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [const-oid](https://github.com/RustCrypto/formats) 0.10.3 | Apache-2.0 OR MIT | Copyright (c) 2020-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [base16ct](https://github.com/RustCrypto/formats) 1.0.0 | Apache-2.0 OR MIT | Copyright (c) 2014 Steve "Sc00bz" Thomas; Copyright (c) 2022-2025 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [block-buffer](https://github.com/RustCrypto/utils) 0.12.3 | MIT OR Apache-2.0 | Copyright (c) 2018-2025 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [cpufeatures](https://github.com/RustCrypto/utils) 0.3.2 | MIT OR Apache-2.0 | Copyright (c) 2020-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [cpubits](https://github.com/RustCrypto/utils) 0.1.1 | MIT OR Apache-2.0 | Copyright (c) 2023-2026 The RustCrypto Project Developers; Copyright (c) 2014 Alex Crichton (`src/lib.rs`) | `LICENSE-MIT`, `LICENSE-APACHE` |
| [ctutils](https://github.com/RustCrypto/utils) 0.4.9 | Apache-2.0 OR MIT | Copyright (c) 2025-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [cmov](https://github.com/RustCrypto/utils) 0.5.4 | Apache-2.0 OR MIT | Copyright (c) 2022-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [hybrid-array](https://github.com/RustCrypto/hybrid-array) 0.4.16 | MIT OR Apache-2.0 | Copyright (c) 2022-2026 The RustCrypto Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [ff](https://github.com/zkcrypto/ff) 0.14.0 | MIT OR Apache-2.0 | Copyright (c) 2017 Sean Bowe | `LICENSE-MIT`, `LICENSE-APACHE` |
| [group](https://github.com/zkcrypto/group) 0.14.0 | MIT OR Apache-2.0 | Sean Bowe, Jack Grigg (crate authors; `COPYRIGHT` says copyrights are retained by the contributors) | `LICENSE-MIT`, `LICENSE-APACHE`, `COPYRIGHT` |
| [rand_core](https://github.com/rust-random/rand_core) 0.10.1 | MIT OR Apache-2.0 | Copyright (c) 2018-2026 The Rand Project Developers | `LICENSE-MIT`, `LICENSE-APACHE`, `COPYRIGHT` |
| [num-traits](https://github.com/rust-num/num-traits) 0.2.19 | MIT OR Apache-2.0 | Copyright (c) 2014 The Rust Project Developers | `LICENSE-MIT`, `LICENSE-APACHE` |
| [typenum](https://github.com/paholg/typenum) 1.20.1 | MIT OR Apache-2.0 | Copyright (c) 2014 Paho Lurie-Gregg | `LICENSE`, `LICENSE-MIT`, `LICENSE-APACHE` |

The default `nix build` links the same crates, built for glibc from the same `Cargo.lock`. The
`secp256k1` and `http-rust` test executables link `liblck_secp.a` and `liblck_http.a`, the same
code split by package; neither is in a release.

## 2. Compiled into the Lean packages and the app

These sit in the Lean code or flake inputs of the packages named below. The app (both the default
`nix build` and the static binary) compiles them all; a standalone build of a single library
compiles only the rows belonging to that library and its dependencies. Each has its notice beside
the files in the tree, except lean4-cli, which the flake fetches.

| Material | Source | Licence | Notice |
|---|---|---|---|
| SHA-256 code and proofs in `packages/sha256/Sha256/` | [pure-algebra/lean4-hash](https://github.com/pure-algebra/lean4-hash) @ `ab7eda433f0390fde7aa240189761540c9744c79` | MIT, Copyright (c) 2026 The Fold Lab | `packages/sha256/Sha256/LICENSE-MIT` |
| CompactSize, transaction, Base64 and PSBT code and proofs in `packages/bitcoin/Bitcoin/`, and the Base58 vectors | [febyeji/lean-miniscript](https://github.com/febyeji/lean-miniscript) @ `cb9bc5f2f80987ad18b696a9c660f90f4bc1b6bd` | MIT, Copyright (c) 2026 Yeji Han | `packages/bitcoin/Bitcoin/LICENSE-miniscript` |
| The command-line parser (`Cli`) | [leanprover/lean4-cli](https://github.com/leanprover/lean4-cli) @ `c24fe6078c630e89b489bffe59b3e20ac30d12c8`, a flake input | MIT, Copyright (c) 2021 mhuisi | `LICENSE` in that source; not in this tree |
| The BIP39 English wordlist (`Bitcoin/Bip39Wordlist.lean`, from `Bitcoin/bip39-english.txt`) | [bitcoin/bips](https://github.com/bitcoin/bips) @ `130b8e0fa7f30fa45532f080b87b8db27a79e46e`, `bip-0039/english.txt` | MIT, per BIP39's `License:` header | `packages/bitcoin/Bitcoin/LICENSE-bip39`, `bip39-english.txt.provenance` |
| BIP32 vector 1 master xpub (`Bitcoin/Vectors.lean`), BIP173 and BIP350 vectors (`Bitcoin/AddressVectors.lean`, `Bitcoin/Bech32Vectors.lean`, `Bitcoin/PaymentUriVectors.lean`), and a BIP321 example URI (`Bitcoin/PaymentUriVectors.lean`) | bitcoin/bips @ `130b8e0` | BSD-2-Clause | `packages/bitcoin/Bitcoin/LICENSE-bips`, `packages/bitcoin/test-data/bip32-public-vectors.json.provenance` |
| Bitcoin Core address and Base58 vectors (`Bitcoin/CoreAddressVectors.lean`, `Bitcoin/Base58Vectors.lean`), and the five chains' genesis block hashes (`Cyberkrill/PaymentLinks.lean`) | [bitcoin/bitcoin](https://github.com/bitcoin/bitcoin) @ `9be056a8a72b624dae9623b2f7bded92c2a21c91` | MIT, Copyright (c) 2009-2026 The Bitcoin Core developers | `packages/bitcoin/Bitcoin/LICENSE-bitcoin-core` |
| BOLT #11 examples (`Lightning/Vectors.lean`, `Cyberkrill/GenerateInvoiceProofs.lean`), BOLT #12 offers and keys (`Lightning/Bolt12/Vectors.lean`) and BOLT #1 BigSize values (`FedimintInvite/Vectors.lean`) | [lightning/bolts](https://github.com/lightning/bolts) @ `191462825ae341f0a27098765c075f01ca9bc6c2` | CC-BY-4.0, lightning/bolts contributors; extracted and reformatted | Attribution in each module's comments |
| BIP174 signature excerpt (`Secp256k1/Vectors.lean`) | bitcoin/bips @ `927b6de9915c9262615a6399de51b200f81e5aa4` | BSD-2-Clause | `packages/bitcoin/Bitcoin/LICENSE-psbt-bips` |
| BIP340 public keys (`Secp256k1/Vectors.lean`) | bitcoin/bips @ `927b6de` | BSD-2-Clause OR MIT OR CC0-1.0, taken under MIT; Pieter Wuille, Jonas Nick, Tim Ruffing | `packages/secp256k1/LICENSE-bip340` |
| Reference Fedimint invite vector (`FedimintInvite/Vectors.lean`), its endpoints and federation ID (`Cyberkrill/FetchConfigProofs.lean`), and its first characters in a test (`FedimintInviteTests/Ecash.lean`) | [douglaz/cyberkrill](https://github.com/douglaz/cyberkrill) @ `27cad1faba86260b06665a89f0af5134d23525c2`, `fedimint-lite/src/lib.rs` | MIT OR Apache-2.0, taken under MIT | `packages/fedimint-invite/test-data/README.md` |
| Fedimint's own invite vector (`FedimintInvite/Vectors.lean`) | [fedimint/fedimint](https://github.com/fedimint/fedimint) @ `46f40f4fb5f33825b021f7ae2b4d04c1c0051fef`, `fedimint-core/src/invite_code/tests.rs` | MIT, Copyright (c) 2021-2025 The Fedimint Developers | `packages/fedimint-invite/FedimintInvite/LICENSE-fedimint` |

The static binary's symbol table shows each of these modules linked (`initialize_bitcoin_Bitcoin_AddressVectors`,
`initialize_bitcoin_Bitcoin_Vectors`, `initialize_lightning_Lightning_Vectors`,
`initialize_fedimint_x2dinvite_FedimintInvite_Vectors`, `initialize_Cli_Cli` and the others).

## 3. Test-only material (absent from the release binary)

Test vectors used only by `lake test` and the suites are absent from the release binary. Some are
compiled into test executables rather than kept solely as data files:

- `BitcoinTests`: BIP174, BIP370 and BIP371 vectors (`packages/bitcoin/BitcoinTests/PsbtVectors.lean`,
  BSD-2-Clause, `packages/bitcoin/Bitcoin/LICENSE-psbt-bips`) and a BIP173 HASH160 vector
  (`packages/bitcoin/BitcoinTests/Ripemd160.lean`, BSD-2-Clause, `packages/bitcoin/Bitcoin/LICENSE-bips`).
- `Secp256k1Tests`: a BIP174 DER-signature excerpt (`packages/secp256k1/Secp256k1Tests.lean`,
  BSD-2-Clause, `packages/bitcoin/Bitcoin/LICENSE-psbt-bips`).
- `CyberkrillTests`: a BOLT #11 example invoice
  (`packages/cyberkrill/CyberkrillTests/GenerateInvoice.lean`, CC-BY-4.0, attribution in the module
  docstring). In `packages/cyberkrill/CyberkrillTests/PaymentLinks.lean`, two BOLT #12 keys (CC-BY-4.0),
  BIP173 and BIP350 addresses (BSD-2-Clause, `packages/bitcoin/Bitcoin/LICENSE-bips`) and Bitcoin's
  genesis block hash (MIT, `packages/bitcoin/Bitcoin/LICENSE-bitcoin-core`).
- `Sha256Tests`: three NIST SHA-256 / FIPS 180-2 examples (public domain) and the Bitcoin mainnet
  genesis header from Bitcoin Core v28.0 (MIT; `packages/sha256/Sha256Tests.lean`).

The test-data files below are read at test time and are not compiled into any binary; each keeps its
notice or provenance file beside it: `packages/bitcoin/test-data/` (BIP32, BIP39
and BIP321 vectors, with `LICENSE-python-mnemonic` and `.provenance` sidecars), `packages/secp256k1/` (BIP340 and BOLT #11
data files, with `LICENSE-bip340` and `.provenance` sidecars),
`packages/lightning/test-data/` (the BOLT #11 examples in `bolt11.json` and the BOLT #12 vector files
`format-string-test.json` and `offers-test.json`, with `.provenance` sidecars), `packages/sha256/testdata/` (NIST CAVP) and
`packages/fedimint-invite/test-data/README.md`. The Wycheproof vectors are a flake input read at
test time and are not in the tree.
