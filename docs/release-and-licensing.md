# Release and licensing

The [v1.8.0 release](https://github.com/douglaz/lean-cyberkrill/releases/tag/v1.8.0) ships the
static binary. The [plan](../plan.md) records the scope, the decisions and the v1 requirements
for proofs about the app's own money code and for the static release.

## Licence

Dual-licensed under MIT or Apache-2.0, at your option: [`LICENSE-MIT`](../LICENSE-MIT),
[`LICENSE-APACHE`](../LICENSE-APACHE). Code and vectors copied from other projects keep their own notice
or provenance file beside them.

### Licence metadata, re-checked for v1

- GitHub detects the repository's licence as `Apache-2.0`, in both the REST `license.spdx_id` and
  the GraphQL `licenseInfo.spdxId`, from the two root files
  (`curl -fsS https://api.github.com/repos/douglaz/lean-cyberkrill`).
- `nix develop -c lake reservoir-config`, run in each of the seven packages, reports
  `"license": "MIT OR Apache-2.0"` and `licenseFiles` naming the root `LICENSE-MIT` and
  `LICENSE-APACHE` (through `../../`). All seven packages report `"readmeFile": "README.md"`,
  their own README. Every package reports an empty
  `homepage`.
- The docstring of `license` in Lake v4.37.1 (`Lake/Config/PackageConfig.lean`) still says
  Reservoir "currently only supports single identifier SPDX expressions". Reservoir's indexer
  ([leanprover/reservoir](https://github.com/leanprover/reservoir) @ `5c4ddb0`,
  `scripts/utils/repo.py`) still takes a package's licence from GitHub's `licenseInfo.spdxId`, so a
  listed package would show Apache 2.0. The lakefiles keep the accurate expression (`plan.md` §5).
- The same indexer finds packages by searching for a `lake-manifest.json` at a repository's root.
  This repository has none there, so Reservoir cannot discover any of its packages while they
  live in subdirectories. [`docs/package-split.md`](package-split.md) weighs splitting them out.

### Third-party notices and Phase 10b obligations

The packages stay in one repository in `v1.8.0`, which uses the LGPL-3.0 §4(d)(0)
source-to-relink route for GNU GMP 6.3.0, which Lean's runtime links statically.
Build the release assets with `nix build .#release-bundle`.

- `cyberkrill-v1.8.0-x86_64-linux-static` is the standalone static binary.
- `cyberkrill-v1.8.0-x86_64-linux-static.tar.gz` includes the same binary, `LICENSE-MIT`,
  `LICENSE-APACHE`, [`THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md), the accompanying
  third-party licence texts, and [`RELEASE-NOTICES.txt`](RELEASE-NOTICES.txt). The GMP
  licence files `COPYINGv3` and `COPYING.LESSERv3` are included as `licenses/GPL-3.0.txt`
  and `licenses/LGPL-3.0.txt`. The GCC runtime licence and exception are included as
  `licenses/third-party/gcc/COPYING3` and `licenses/third-party/gcc/COPYING.RUNTIME`.
- `gmp-6.3.0.tar.xz` is the unmodified upstream archive used to build the linked `libgmp.a`.
- `SHA256SUMS` covers the standalone binary and both archives. Run `sha256sum -c SHA256SUMS`
  from the bundle directory to verify them.

Distribute only assets built from the `v1.8.0` tag, together with access to the application
source at that tag, which is where the release notice sends the reader. The tag supplies the source, build instructions and `flake.lock`. The release notice
shows how to override the static GMP source in `flake.nix` and run
`nix build .#cyberkrill-static` to relink with a modified library.

## Quick install (`cyberkrill.sh`)

Download the Bash wrapper at the `v1.8.0` tag, make it executable, and run it pinned to
the same release on `x86_64-linux`.

```bash
curl -fsSL https://raw.githubusercontent.com/douglaz/lean-cyberkrill/v1.8.0/cyberkrill.sh -o cyberkrill.sh &&
  chmod +x cyberkrill.sh &&
  CYBERKRILL_RELEASE_TAG=v1.8.0 ./cyberkrill.sh version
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
pin a release such as `v1.8.0`, or `CYBERKRILL_NO_UPDATE=1` to skip periodic checks.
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

## Release material

- [`THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md): the notices above, component by component.
- [`docs/package-split.md`](package-split.md): a split recommendation for each package.
- [`docs/upstream-patches/`](upstream-patches/README.md): the upstream fixes as local patches,
  not yet sent.
- [`docs/migrating-from-cyberkrill.md`](migrating-from-cyberkrill.md): the guide for users of the
  Reference.
- `scripts/equivalence-run.sh`: the offline comparison with the Reference described under
  [Equivalence](verification-and-proofs.md#equivalence).
