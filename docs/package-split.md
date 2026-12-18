# Package split: one recommendation per package

`plan.md` §1 (Layout) leaves the split to v1, package by package, and Phase 10b's owner decides it.
This page gathers what that decision needs. Nothing here has been split, published or pushed.

## The table

Line counts are of the tracked files at the commit that added this page (`wc -l`). "Library" counts
every library `.lean` module, the test-support library excepted. "Proof modules" (`*Proofs.lean`,
`ProofPin.lean`) are part of "Library", and so are "Vector modules" (`*Vectors.lean`); many theorems
sit in other modules, so "Theorems" counts every `theorem` declaration in the library. "Tests" counts
the test drivers and scripts (Lean, Python, C); test data is counted apart.

| Package | Requires (in this repo) | Outside dependencies | Library: files / lines | Proof modules / Vector modules | Theorems | Tests: files / lines | Test data: files / lines | C shim lines | Reservoir readiness | Recommendation | Cost of splitting |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `sha256` | none | Lean core | 12 / 1,769 | 1 / 31; 0 / 0 | 113 | 1 / 114 | 4 / 542 | 0 | Pure; nothing but the common blockers below. Most of its code is copied from `pure-algebra/lean4-hash` (MIT). | **Keep in the monorepo for v1.** Publishing it would list a renamed copy of lean4-hash's SHA-256 beside the original. Offer the patches in `docs/upstream-patches/` first; if lean4-hash takes them, `bitcoin` can require lean4-hash instead. | Low on its own, but every package above it then needs a pinned git require, and `bitcoin`'s releases follow its own. |
| `secp256k1` | none | libsecp256k1 0.8.0 with the recovery module, in the directory `SECP256K1_LIB_DIR` names; one C shim | 1 / 61 | 0 / 0; 0 / 0 | 0 | 1 / 352 | 0 / 0 | 117 | A consumer needs libsecp256k1 and `SECP256K1_LIB_DIR` set, or the build stops. Whether Reservoir's build service has the library was not checked. | **Keep in the monorepo.** It is a narrow binding (parse, verify, recover, sign) that the app fills its curve capability from; the pure libraries never import it. | Medium: a C build per platform, and its own CI with the system library. |
| `bitcoin` | `sha256` | none | 44 / 7,921 | 10 / 1,287; 5 / 389 | 225 | 7 / 1,287 | 7 / 219 | 0 | Pure Lean. Six third-party notices sit beside the copied code and vectors (`Bitcoin/LICENSE-*`), which a split must keep. | **Split out first, if the owner wants Reservoir listings.** It is the largest reusable part: codecs, PSBT, BIP39 and SLIP-132, with proofs and published vectors, and no C. | Medium: a git require of `sha256` (or of lean4-hash), its own proof-bar script and allow-list, and a release whenever `lightning`, `fedimint-invite` or the app needs a change in it. |
| `lightning` | `bitcoin` | none | 13 / 1,995 | 4 / 639; 1 / 114 | 55 | 3 / 703 | 2 / 731 | 0 | Pure Lean; signatures come through a supplied capability, so no C. | **Split after `bitcoin`, or keep with it.** Useful on its own (BOLT #11, LNURL), but every change to `bitcoin` it relies on then needs two releases. | Medium: same as `bitcoin`, plus pinning a `bitcoin` release. |
| `fedimint-invite` | `bitcoin` | none | 7 / 688 | 3 / 405; 1 / 61 | 25 | 2 / 160 | 2 / 64 | 0 | Pure Lean; small. | **Keep in the monorepo, or split with `lightning`.** Small and narrow; a repository of its own costs more than it saves. | Medium for its size: the same release coupling to `bitcoin`. |
| `http-curl` | none | libcurl (OpenSSL backend) in the directory `CURL_LIB_DIR` names and, for a static link, libcurl's own dependencies; one C shim | 4 / 740 | 2 / 297; 0 / 0 | 13 | 5 / 487 | 0 / 0 | 158 | A consumer needs libcurl and `CURL_LIB_DIR` set. The plan expects Lean core's HTTP client to replace it later (`plan.md` §1, HTTPS). | **Keep in the monorepo.** Its interface is shaped by the app's needs and is meant to be replaceable. | Medium: a C build per platform, the static-link wiring in its lakefile, and the localhost TLS test endpoint. |
| `cyberkrill` | all six, and lean4-cli | lean4-cli @ `c24fe60` (MIT), copied by the flake into `.lake/packages/Cli`; one C file | 34 / 8,017 | 9 / 2,889; 0 / 0 | 139 | 23 / 3,339 | 0 / 0 | 45 | Not a library to list. Its `require Cli from ".lake" / "packages" / "Cli"` only works where the flake has put lean4-cli there. | **Keep as the monorepo's application.** The static release, the Local and Live suites and `nix flake check` all build it from here. | High if moved: it would pin six packages by git revision and lose the single `nix flake check` over all of them. |

## What every split shares

- **Reservoir finds only root packages.** Its indexer searches GitHub for a `lake-manifest.json`
  at a repository's root ([leanprover/reservoir](https://github.com/leanprover/reservoir) @
  `5c4ddb0`, `scripts/utils/repo.py`, `query_lake_repos`). This repository has none there, so no
  package here can be listed until it has a repository of its own.
- **Consumers can use the packages without a split.** A Lake package can already require one by
  git revision and subdirectory, for example
  `require lightning from git "https://github.com/douglaz/lean-cyberkrill" @ "<rev>" / "packages" / "lightning"`.
  Lake then resolves `lightning`'s own `require bitcoin from ".." / "bitcoin"` and `bitcoin`'s
  `require sha256 from ".." / "sha256"` inside that same clone. That resolution was checked with
  `lake update` against a local clone; a build through it was not run.
- **What a split repository needs**: a root `lakefile.lean`, `lake-manifest.json` and
  `lean-toolchain`; copies of `LICENSE-MIT` and `LICENSE-APACHE` at its root (the lakefiles now name
  them through `../../`); a `README.md` (Reservoir shows it, and `reservoir-config` reports
  `"readmeFile": null` today); git requires with pinned revisions in place of the path requires;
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
4. Keep `secp256k1`, `http-curl` and the app here.
