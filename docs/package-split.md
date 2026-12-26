# Package split: one recommendation per package

`plan.md` §1 (Layout) leaves the split to v1, package by package, and Phase 10b's owner decides it.
This page gathers what that decision needs. Nothing here has been split, published or pushed.

## The table

Line counts are of the tracked files at the commit that added this page (`wc -l`); the
`http-rust` and `cyberkrill` rows were counted again when libcurl was replaced, and the
`secp256k1` and `http-rust` rows when libsecp256k1 was, and the `secp256k1` row once more when k256
moved to 0.14. "Library" counts
every library `.lean` module, the test-support library excepted. "Proof modules" (`*Proofs.lean`,
`ProofPin.lean`) are part of "Library", and so are "Vector modules" (`*Vectors.lean`); many theorems
sit in other modules, so "Theorems" counts every `theorem` declaration in the library. "Tests" counts
the test drivers and scripts (Lean, Python); test data is counted apart.

| Package | Requires (in this repo) | Outside dependencies | Library: files / lines | Proof modules / Vector modules | Theorems | Tests: files / lines | Test data: files / lines | C shim lines | Reservoir readiness | Recommendation | Cost of splitting |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `sha256` | none | Lean core | 12 / 1,769 | 1 / 31; 0 / 0 | 113 | 1 / 114 | 4 / 542 | 0 | Pure; nothing but the common blockers below. Most of its code is copied from `pure-algebra/lean4-hash` (MIT). | **Keep in the monorepo for v1.** Publishing it would list a renamed copy of lean4-hash's SHA-256 beside the original. Offer the patches in `docs/upstream-patches/` first; if lean4-hash takes them, `bitcoin` can require lean4-hash instead. | Low on its own, but every package above it then needs a pinned git require, and `bitcoin`'s releases follow its own. |
| `secp256k1` | none | Its Rust crate in the repository's Cargo workspace (`rust/secp`, 132 lines of source), built from the committed `rust/Cargo.lock` (k256 0.14.0 and 30 more crates) into `liblck_secp.a`, or `liblck_native.a` beside `http-rust`, in the directory `LCK_NATIVE_LIB_DIR` names; one C shim that only converts Lean objects | 9 / 1,649 | 4 / 911; 1 / 92 | 62 | 1 / 416 | 2 / 195 | 32 | A consumer needs the Rust libraries built (`nix build .#lck-native`, or `cargo build --release` in `rust/`) and `LCK_NATIVE_LIB_DIR` set, or the build stops. | **Keep in the monorepo.** It parses, verifies and recovers in Lean and signs through a narrow binding; the app fills its curve capability from it, and the pure libraries never import it. | Medium: a Rust toolchain and crate fetch per platform, and the Cargo workspace it shares with `http-rust` (an executable links one Rust static library). |
| `bitcoin` | `sha256` | none | 44 / 7,921 | 10 / 1,287; 5 / 389 | 225 | 7 / 1,287 | 7 / 219 | 0 | Pure Lean. Six third-party notices sit beside the copied code and vectors (`Bitcoin/LICENSE-*`), which a split must keep. | **Split out first, if the owner wants Reservoir listings.** It is the largest reusable part: codecs, PSBT, BIP39 and SLIP-132, with proofs and published vectors, and no C. | Medium: a git require of `sha256` (or of lean4-hash), its own proof-bar script and allow-list, and a release whenever `lightning`, `fedimint-invite` or the app needs a change in it. |
| `lightning` | `bitcoin` | none | 13 / 1,995 | 4 / 639; 1 / 114 | 55 | 3 / 703 | 2 / 731 | 0 | Pure Lean; signatures come through a supplied capability, so no C. | **Split after `bitcoin`, or keep with it.** Useful on its own (BOLT #11, LNURL), but every change to `bitcoin` it relies on then needs two releases. | Medium: same as `bitcoin`, plus pinning a `bitcoin` release. |
| `fedimint-invite` | `bitcoin` | none | 7 / 688 | 3 / 405; 1 / 61 | 25 | 2 / 160 | 2 / 64 | 0 | Pure Lean; small. | **Keep in the monorepo, or split with `lightning`.** Small and narrow; a repository of its own costs more than it saves. | Medium for its size: the same release coupling to `bitcoin`. |
| `http-rust` | none | Its Rust crate in the repository's Cargo workspace (`rust/http`, 893 lines of source), built from the committed `rust/Cargo.lock` (ureq 3.6.0, rustls 0.23.49, ring 0.17.14 and 18 more crates) into `liblck_http.a`, or `liblck_native.a` beside `secp256k1`, in the directory `LCK_NATIVE_LIB_DIR` names; one C shim that only converts Lean objects | 4 / 735 | 2 / 297; 0 / 0 | 13 | 4 / 504 | 0 / 0 | 86 | A consumer needs the Rust libraries built (`nix build .#lck-native`, or `cargo build --release` in `rust/`) and `LCK_NATIVE_LIB_DIR` set. The plan expects Lean core's HTTP client to replace it later (`plan.md` §1, HTTPS). | **Keep in the monorepo.** Its interface is shaped by the app's needs and is meant to be replaceable, and its library also carries the app's output file writers. | Medium: a Rust toolchain and crate fetch per platform, and the localhost TLS test endpoint. |
| `cyberkrill` | all six | lean4-cli @ `c24fe60` (MIT), copied by the flake into `.lake/packages/Cli`; no native code of its own (its output file writers are in `http-rust`) | 33 / 8,140 | 9 / 2,889; 0 / 0 | 139 | 23 / 3,339 | 0 / 0 | 0 | Not a library to list. Its `require Cli from ".lake" / "packages" / "Cli"` only works where the flake has put lean4-cli there. | **Keep as the monorepo's application.** The static release, the Local and Live suites and `nix flake check` all build it from here. | High if moved: it would pin six packages by git revision and lose the single `nix flake check` over all of them. |

## What every split shares

- **Reservoir finds only root packages.** Its indexer searches GitHub for a `lake-manifest.json`
  at a repository's root ([leanprover/reservoir](https://github.com/leanprover/reservoir) @
  `5c4ddb0`, `scripts/utils/repo.py`, `query_lake_repos`). This repository has none there, so no
  package here can be listed until it has a repository of its own.
- **Consumers can use the packages without a split.** A Lake package can already require one by
  git revision and subdirectory, for example
  `require lightning from git "https://github.com/douglaz/lean-cyberkrill" @ "<rev>" / "packages" / "lightning"`.
  Lake then resolves `lightning`'s own `require bitcoin from ".." / "bitcoin"` and `bitcoin`'s
  `require sha256 from ".." / "sha256"` inside that same clone.
- **What a split repository needs**: a root `lakefile.lean`, `lake-manifest.json` and
  `lean-toolchain`; copies of `LICENSE-MIT` and `LICENSE-APACHE` at its root (the lakefiles now name
  them through `../../`); a `README.md` (Reservoir shows it, and `reservoir-config` reports
  `"readmeFile": "README.md"` when present); git requires with pinned revisions in place of the path requires;
  version tags; its own CI with the proof-bar checks, since `lake check` from the app is what now
  checks axioms and kernel replay for every library module; and the third-party notices beside the
  files they cover.
- **Lost when split**: one `nix flake check` that builds and tests every package together, and
  changes across packages in a single commit (the PSBT capability, for example, spans `bitcoin`,
  `secp256k1` and the app).

## Suggested order, if the owner splits anything

1. Send the lean4-hash patches and settle whether `bitcoin` requires lean4-hash or this
   repository's `sha256`.
2. Split `bitcoin`, with `sha256` beside it if lean4-hash is not taken.
3. Split `lightning` (and `fedimint-invite`, if wanted) against a tagged `bitcoin`.
4. Keep `secp256k1`, `http-rust` and the app here.
