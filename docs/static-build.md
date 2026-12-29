# Static build

## Building and checking

The flake packages the official Lean v4.37.1 release for `x86_64-linux`, so Nix is the only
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
Bitcoin Core 31.1 node that lives for the run, its data in memory when the host offers it. The Nix
sandbox gives it the loopback interface and no other network. `checks.x86_64-linux.consumer` builds and runs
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
Nix, each with its own CA bundle (see [The VM suite](#the-vm-suite)). It needs KVM
and the internet, so no check runs it either.

`nix develop .#recordings` is a shell with Bitcoin Core for regtest work.

### The musl toolchain

The static v1 release needs a Lean toolchain built against musl. `nix build .#lean-musl` builds
Lean v4.37.1 from source that way, inside the Nix sandbox (`nix/musl/lean-musl.nix`):

```bash
nix build -L .#lean-musl
TOOLCHAIN=$PWD/result
"$TOOLCHAIN/bin/lean" --version # Lean (version 4.37.1, x86_64-unknown-linux-musl, Release)
# Build statically linked executables inside a Lake package directory:
cd path/to/lake-package
LEAN_CC="$TOOLCHAIN/bin/musl-static-cc" "$TOOLCHAIN/bin/lake" build
```

It is a package and not a check. `nix flake check` builds `checks.x86_64-linux.default` and
`checks.x86_64-linux.local`, neither of which depends on it, so the checks and the default
`nix build` still use the official glibc release and do not pay for this build.
The first build compiles Lean from source; subsequent builds reuse the Nix store output. The
build keeps to the cores Nix allows it.

- **Sources.** Lean at `6be762c4573d467cf3159beda61a8e74cc269a36` (tag v4.37.1), and the three
  things Lean's CMake would download, each fetched by hash and put where CMake looks for it:
  mimalloc v3.4.5, cadical rel-3.0.1 (built with Lean's own `src/cadical.mk`), and the leantar
  v0.1.22-pre2 static musl binary.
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
  line is then the Lean module objects, the two C shims and `no_openssl.o`; `-llck_native` (once for
  each binding, the same archive); and the toolchain's own flags: Lean's libraries, `-lstdc++`, and then
  `-lgmp -luv -lssl -lcrypto -lm -ldl -pthread`.
  The compiler adds `libgcc.a`, `libgcc_eh.a` (which also provides the unwinder Rust's standard
  library calls) and musl's `libc.a` last. The build prints the whole line.
- **No OpenSSL, no libsecp256k1.** HTTP and TLS are ureq, rustls and ring, all Rust; ring carries
  its own cryptographic code. Secp256k1 signing uses Rust's k256. Lean 4.37's runtime
  calls one OpenSSL function, `OpenSSL_version_num`, at every start, which would link most of
  OpenSSL. `packages/no_openssl.c` answers it with 0, for none. Lean's baked link flags still name
  `-lssl -lcrypto`, so `musl-static-cc` keeps nixpkgs' `pkgsStatic.openssl` on the search path for
  the link to resolve them. The link takes no member from either archive.
- **What the build checks.** It links a second time with `-Wl,--trace,--trace`, requires the same
  bytes, prints each archive the link took members from with the number of members, requires a
  member of `liblck_native.a` and exactly 13 archives, and refuses any member of `libsecp256k1.a`,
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
  `ln-decode-offer`, `decode-uri`, `ln-encode-invoice` (with the BOLT #11 example key, decoded
  again), `fm-encode-invite`, `fm-decode-invite`, `fm-decode-ecash`, `onchain-decode-psbt` and `generate-mnemonic`, whose stdout and stderr it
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

#### Linked archives

The link takes members from these archives, all built by the pinned nixpkgs (musl, static) or,
for Lean's and CaDiCaL, by `lean-musl`. [`THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md) derives from this list.

| Archives | From |
|---|---|
| `libInit.a`, `libStd.a`, `libLean.a`, `libleancpp.a`, `libleanrt.a` | Lean 4.37.1 |
| `libcadical.a` | CaDiCaL 3.0.1, the solver behind Lean's `bv_decide`; no command uses it |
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
  with the BOLT #11, BOLT #12 and PSBT inputs of
  `scripts/check-static-empty-root.sh`: `version`, `convert-amount`, `ln-decode-invoice`,
  `ln-decode-offer`, `decode-uri`, `ln-encode-invoice` with the BOLT #11 example key (decoded
  again), `fm-encode-invite`, `fm-decode-invite`, `fm-decode-ecash`, `onchain-decode-psbt` and `generate-mnemonic`, whose phrase is never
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
    [HTTPS certificates](cli-usage.md#https-certificates) also covers the legacy Fedora 43 and RHEL path.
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

## Package layout and native linking

```
sha256 ──► bitcoin ──► lightning
                  └──► fedimint-invite
secp256k1 (Lean + Rust signing)     http-rust (Rust)
all six ──► cyberkrill
```

Pure packages never import the two native bindings. Curve operations that pure code needs (PSBT key
checks, invoice recovery, verification and signing) arrive as a structure of functions, which the app
fills from `secp256k1`. The app's two file writers also live in http-rust's Rust crate.
`private_file.rs` creates new owner-only files. `ordinary_file.rs` handles replacement and
[direct writes](cli-usage.md#output-files).

All the Rust code is one Cargo workspace, [`rust/`](../rust/Cargo.toml), with one `Cargo.lock`. An
executable links one Rust static library at most (two would each carry Rust's standard library and
collide on its symbols), so the secp256k1 and HTTP code are library crates (`rust/secp`,
`rust/http`) and the workspace builds three static libraries from them: `liblck_secp.a` for the
`secp256k1` package alone, `liblck_http.a` for `http-rust` alone, and `liblck_native.a` with both.
Each binding's lakefile takes `liblck_native.a` whenever the Lake workspace holds the other binding
too, as the app's does, so every executable links exactly one of them.
