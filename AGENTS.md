# AGENTS.md

Lean 4 port of [cyberkrill](https://github.com/douglaz/cyberkrill) as reusable Bitcoin, Lightning and
Fedimint libraries plus the CLI. `plan.md` is the source of truth for scope, decisions and phase
definitions of done; the beads tracker (`br`) holds the executable work. `CONTEXT.md` is the glossary:
use its words (Reference, Equivalent, End-to-end test, Local suite, Live suite, Proof, Published
vector) and avoid the ones it lists.

## Layout and commands

- Seven Lake packages under `packages/` (see `README.md`), one flake, one toolchain (Lean v4.35.0,
  official release packaged in `flake.nix`). Every lakefile is `lakefile.lean`.
- Per package: `cd packages/<pkg> && nix develop -c lake build --wfail && nix develop -c lake test`.
- Proof bar: `nix develop -c bash scripts/check-proof-bar.sh`; add `source` for the checks that run before
  building the libraries.
- Whole repo: `nix flake check` builds and tests every package in the nix sandbox, checks the
  linking and the proof bar, then runs the app. A new package must be added to `lakePackages` in
  `flake.nix` and to `packages` in `scripts/check-proof-bar.sh`, or the checks skip it.
  - It also runs the Local suite, as `checks.x86_64-linux.local`: the built binary against regtest
    Bitcoin Core. To run that alone: `nix build -L --no-link .#checks.x86_64-linux.local`.
  - The Live suite needs the internet, so no check runs it: `nix run .#live-suite`. A workflow runs
    it daily. Both suites are in `packages/cyberkrill/CyberkrillTests/`.
  - The VM suite needs KVM and the internet, so run it on demand outside `nix flake check`:
    `nix run .#vm-suite -- --cache "$CACHE_DIR" result/bin/cyberkrill` after
    `nix build .#cyberkrill-static`. It boots Alpine, Debian, Ubuntu and Fedora cloud images,
    pinned with their checksums in `scripts/vm-suite/images.txt`, and runs the static binary in
    each without Nix and with the distribution's CA bundle (`scripts/vm-suite/guest-check.sh`).
    Run `bash scripts/vm-suite/test-runner.sh` with the VM suite tools for the runner checks.
    Keep the image cache and `TMPDIR` out of the repository; never commit images or run logs.
  - One exception (owner decision, 2026-10-23; `plan.md` §7 question 3): the two Phase 11 packages
    that depend on Mathlib, the btc-verified bridge and the 11b btc-verified oracle, stay out of
    `lakePackages`. A second CI job on every PR fetches Mathlib's prebuilt files
    (`lake exe cache get`), then builds and tests only those two, with the no-`sorry` check, the
    axiom gate and the 11b suite. "CI green" means both jobs pass. The job lands with Phase 11;
    no other package may leave `lakePackages`.
- Packages depend on each other by path (`require bitcoin from ".." / "bitcoin"`). Commit each
  package's `lake-manifest.json`.

## Rules for this codebase

- **Reference only.** cyberkrill @ `27cad1f` is read, never modified. The port is Equivalent to it as
  `CONTEXT.md` defines. To see what it does, run
  `nix build --no-link github:douglaz/cyberkrill/27cad1faba86260b06665a89f0af5134d23525c2`, or a
  throwaway clone of that commit in a temp dir built with that commit's own `nix develop`, never a
  local working checkout. A clone only gains a temporary test that calls pure functions, never one
  that opens a connection. Fetch its dependencies first (network allowed for that step only), then
  run the test offline inside `unshare -rn sh -c 'ip link set lo up && …'` with `HOME` set to a temp
  dir. What it prints answers a question; it is not a Published vector and is never committed.
- **Package boundaries.** Pure packages never import `secp256k1` or `http-rust`. Curve operations reach
  pure code as a supplied structure of functions. One Cargo workspace (`rust/`) contains
  secp256k1's curve operations over k256 (`rust/secp`) and the HTTP, TLS and private-file I/O
  bindings (`rust/http`). Each package has a C shim that converts Lean objects. The bindings
  link no third-party C libraries. Lean's own runtime links libgmp and libuv. An executable links
  one Rust static library at most: the secp256k1 and http-rust lakefiles take the combined `liblck_native.a`
  whenever the Lake workspace holds both. Rust crates come from the committed `rust/Cargo.lock`.
  Proofs that need Mathlib go in a separate `<pkg>-proofs` package.
- **How behaviour is checked.** By a Proof, or by an End-to-end test against a Real service. Offline
  commands rest on library proofs and Published vectors. No Stubs: nothing plays back recorded or
  synthetic service responses. The localhost endpoint in `packages/http-rust/test` stands for no
  service; it only exercises the native binding's transport.
- **No evidence records.** Never commit a log, transcript or record that a check once ran: no mutation
  records, red/green logs, captures of the Reference or timings. The gate runs the checks again
  instead. A one-off experiment is reported in one line of the pull request and discarded.
- **Proof bar.** Write a theorem only when it pins the code a command runs. The reviewer reads the
  elaborated statement (`#check @name`), not the theorem's name, and asks ten questions:

  | # | Question | Passes when |
  |---|---|---|
  | 1 | What wrong answer does this rule out, and in which command? | One sentence names lost money or accepted bad data. Otherwise the theorem is not written. |
  | 2 | Does the statement name the function the command calls? | No copy, wrapper, model, or `Nat` version of code that runs on `UInt64`. |
  | 3 | Is that function what the compiler runs? | Nothing on the call path is `partial`, `unsafe`, `@[implemented_by]` or `@[extern]`. A `@[csimp]` swap carries its equality proof. |
  | 4 | Has the command already established every hypothesis? | The caller checks each one on every path. None hides in an instance, a `Fact` or a section variable. One `example` shows they can hold together. |
  | 5 | What does it say about refused input? | It covers the `none` or error branch. One witness for acceptance, one for refusal. |
  | 6 | Does the arithmetic mean what it looks like? | No `Nat` subtraction in the statement, no division without a stated zero case, no `UInt64` sum or product without a no-wrap bound, no `Float`. |
  | 7 | Does exactly one answer satisfy the conclusion? | It is an equation or an "if and only if", and it rules out a plausible wrong implementation the reviewer names. |
  | 8 | What outside the code anchors it? | A Published vector, valid and invalid, or a separately written specification. |
  | 9 | What does it trust? | Only `propext`, `Classical.choice` and `Quot.sound`. The module is in the default build. |
  | 10 | What changed? | The pull request says in one line whether a touched statement is stronger, weaker or different, and whether a failed proof meant wrong code, a wrong statement or only tactic work. |

  Seven mechanical checks run in `scripts/check-proof-bar.sh` and the default builds:
  1. Warning-free build: `lake build --wfail`, with `warningAsError` in every lakefile.
  2. Axioms and kernel replay: `lake check` from the app, which imports every library module.
  3. Source scan for `partial`, `unsafe`, `implemented_by`, `extern`, `csimp`, `native_decide`,
     `bv_decide`, `axiom`, `sorry`, search tactics, `maxHeartbeats 0` and `Fact (`. Every hit is listed
     in `scripts/proof-bar-allowlist.txt`; an unlisted hit and a stale entry both fail. Test-only
     files may use `native_decide`.
  4. Non-vacuity witnesses: an accepted and a refused `example` for a conditional headline theorem,
     checked in the default build. The app keeps these beside the theorems.
  5. Published vectors, valid and invalid, checked by the kernel with `decide` in each library's
     `Vectors` module (`ProofPin` in `sha256`). Heavy ones stay in `lake test`.
  6. Statement pins for headline theorems in each library's and the app's `ProofPin` module.
  7. Core lints: `lake lint --builtin-lint`, with `linter.extra` on.

  Never weaken a theorem the plan states; stop and report. A new allow-list entry needs its reason in
  the pull request.
- **Safety.** Tests use only published vectors, published test mnemonics, the BOLT #11
  specification's published example private key (tests only), a throwaway regtest node's own data,
  and inputs written out in the test itself. Never anything from the owner's node, wallets or
  devices. Tests never reach port 8332 or `~/.bitcoin`. Nothing in `lake test`, `nix flake check` or
  the Local suite reaches the internet; only the Live suite and the VM suite do, on demand (the Live
  suite also on its schedule), and neither sends funds. Nothing committed contains private keys,
  seeds, xprvs, tprvs or WIF keys, or real addresses, xpubs or device dumps, apart from that
  BOLT #11 example key. No hardware wallets, no signing outside test vectors, no broadcast, no
  mainnet funds.
- **Licence.** New Lean, C, Rust and script files we write start with (third-party and copied files follow
  the rule below; JSON and other formats without comments need none). For Lean:
  ```
  /-
  Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
  Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
  -/
  ```
  For Rust and C:
  ```
  // Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
  // Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
  ```
  Third-party material:
  - Admitted in the tree, each with a provenance sidecar or header line (source URL, commit, path,
    licence), never the dual-licence header: MIT, BSD, ISC, CC0 or public domain, and CC-BY-4.0
    (attribution and a note of any changes, for example "extracted and reformatted", kept in the
    sidecar). Material offered under a choice that includes MIT (such as fedimint-lite's
    `MIT OR Apache-2.0`) is taken under MIT.
  - Kept out of the tree: Apache-2.0-only, share-alike (CC-BY-SA) and unlicensed material. Use a
    pinned non-flake input read at test time, or replace it with inputs we write ourselves.
  - Copied code whose upstream file has no header gets a provenance comment (upstream repo, commit,
    path, "MIT") with the upstream MIT notice in a file beside it, never the dual-licence header.
- **Git.** Work on a feature branch; never commit or push to `master`; the owner merges PRs.
  The repo has been public since 2026-10-22 (owner decision). The owner's standing go-ahead covers
  pushing feature branches and opening PRs (plan.md §1 Visibility); nothing else is pushed. A
  work session never pushes; this overrides the `git push` line in the beads Session Protocol
  below. Conventional commits
  (`feat(bitcoin): ...`). Commit messages and PR text describe the change only, with no tool or
  co-author attribution trailers. Never commit machine-local instruction files.
- **Public text.** Committed files, commit messages, bead text and PR text never name the agent or
  automation tooling behind the work, its roles or flags, models, usage quotas, or machine-local
  paths (home directories, specific temp directories). Write a temp directory as a shell variable
  (`"$TMP_ROOT"`; a bare `<tmpdir>` is a redirect in a copied command) and cite a reference
  source by upstream URL and commit, not by a local copy. The committed `.beads/config.yaml` sets
  the neutral `actor` that `br` records as `created_by`; never pass `--actor`. `br` always records
  the workspace's absolute path as `source_repo_path` on create, so clear it right after every
  `br create`: `br update <id> --source-repo-path ""`.

<!-- agent-discipline-v1 -->

## Working agreement

- Verify edits in the resulting diff, including intended additions and removals.
  For scripted replacements, assert the expected matches before writing and use
  literal replacement values.
- Stage only intended changes and inspect the staged diff, including any hunks
  that were already dirty. Check the commit command's exit status and inspect the
  committed content; a clean worktree alone does not prove the change landed.
- Run the complete gate without piping it through an output filter. If capturing
  output, redirect the whole gate to a fresh log, save its status before reading
  the log, and return that status. Use the repository's existing runner when
  timeout or process supervision is needed; keep that machinery out of this file.
- Report the command and observed exit status when claiming work passes, is clean,
  works, is verified or is done.
  Interrupted or incomplete execution is unverified. A clean review is independent
  judgment, not evidence that a build or test ran.
- Support claims about tool behavior with a reproducible command, relevant version
  and mode, and observed result; capture stdout and stderr separately when the
  distinction matters. Label unmeasured claims and distinguish an observed result
  from a cause established by a controlled comparison or documentation.
- A bug fix comes with the Proof, Published vector or End-to-end test that would have caught the bug.

Gate for this repo: `nix flake check`
<!-- end-agent-discipline -->

<!-- br-agent-instructions-v1 -->

---

## Beads Workflow Integration

This project uses [beads_rust](https://github.com/Dicklesworthstone/beads_rust) (`br`/`bd`) for issue tracking. Issues are stored in `.beads/` and tracked in git.

### Essential Commands

```bash
# View ready issues (open, unblocked, not deferred)
br ready              # or: bd ready

# List and search
br list --status=open # All open issues
br show <id>          # Full issue details with dependencies
br search "keyword"   # Full-text search

# Create and update
br create --title="..." --description="..." --type=task --priority=2
br update <id> --status=in_progress
br close <id> --reason="Completed"
br close <id1> <id2>  # Close multiple issues at once

# Sync with git
br sync --flush-only  # Export DB to JSONL
br sync --status      # Check sync status
```

### Workflow Pattern

1. **Start**: Run `br ready` to find actionable work
2. **Claim**: Use `br update <id> --status=in_progress`
3. **Work**: Implement the task
4. **Complete**: Use `br close <id>`
5. **Sync**: Always run `br sync --flush-only` at session end

### Key Concepts

- **Dependencies**: Issues can block other issues. `br ready` shows only open, unblocked work.
- **Priority**: P0=critical, P1=high, P2=medium, P3=low, P4=backlog (use numbers 0-4, not words)
- **Types**: task, bug, feature, epic, chore, docs, question
- **Blocking**: `br dep add <issue> <depends-on>` to add dependencies

### Session Protocol

**Before ending any session, run this checklist:**

```bash
git status              # Check what changed
git add <files>         # Stage code changes
br sync --flush-only    # Export beads changes to JSONL
git commit -m "..."     # Commit everything
git push                # Push to remote
```

### Best Practices

- Check `br ready` at session start to find available work
- Update status as you work (in_progress → closed)
- Create new issues with `br create` when you discover tasks
- Use descriptive titles and set appropriate priority/type
- Always sync before ending session

<!-- end-br-agent-instructions -->
