# secp256k1

Lean bindings for secp256k1: public-key parsing, ECDSA verification, public-key recovery and
recoverable signing, implemented in Rust over RustCrypto's pure-Rust, constant-time
[k256](https://github.com/RustCrypto/elliptic-curves/tree/master/k256) with libsecp256k1 0.8.0's
accept and refuse rules. The binding links no C library (executables still link Lean's runtime libraries). The only Lean dependency is the toolchain; the
native library comes from the build environment.

## Native code and environment

- [`rust/secp`](../../rust/secp) (at the repository root): the Rust crate `lck-secp-core`, built
  from the workspace's committed `rust/Cargo.lock` (k256 0.13.4 and the RustCrypto crates it uses).
  Every length check, parse and curve operation is made here.
- `link_shim.c`: the shim between Lean objects and the Rust functions. It converts byte arrays to
  pointer and length pairs and results back to Lean objects, and holds no other logic.

An executable links one Rust static library at most: two would each carry Rust's standard library
and collide on its symbols (`rust_eh_personality` and the rest). The crate is therefore a library
crate in one Cargo workspace with `http-rust`'s crate (`rust/Cargo.toml`), and the workspace
packages it into two static libraries this package can link:

| Archive | Holds | Linked when |
|---|---|---|
| `liblck_secp.a` | this crate | the Lake workspace does not hold `http-rust` (this package built alone, `lake test` here) |
| `liblck_native.a` | this crate and `http-rust`'s | the Lake workspace holds `http-rust` too, as the `cyberkrill` app's does |

`http-rust`'s lakefile makes the same choice, so a build with both packages links
`liblck_native.a` once and no other Rust static library. `lakefile.lean` reads one environment
variable:

| Variable | Meaning |
|---|---|
| `LCK_NATIVE_LIB_DIR` | Required. Directory holding the workspace's static libraries. The build stops with an error when it is unset or the archive it needs is missing. |

`nix develop` sets it to the libraries the flake builds (`nix build .#lck-native`;
`.#lck-native-static` is the musl build the static release links). Outside Nix, `cargo build
--release` in `rust/` writes them to `rust/target/release`. `lake test` also reads
`WYCHEPROOF_JSON`, `WYCHEPROOF_DER_JSON` and `WYCHEPROOF_DIGESTS`, the Wycheproof vectors the flake
pins; the library itself reads none of them.

## Rules kept from libsecp256k1

The functions answer as the earlier libsecp256k1 0.8.0 binding did, where k256's own interface
would answer differently:

- `isValidDerSignature` follows `secp256k1_ecdsa_signature_parse_der`: strict DER encoding, with a
  well-encoded integer that is negative, longer than 32 bytes or at least the group order still
  accepted (libsecp256k1 reads it as zero, which no verification accepts). k256's
  `Signature::from_der` refuses those, so the DER rule is written out in `rust/secp/src/der.rs`.
- `compressPubkey` accepts a 65-byte hybrid key (06 with an even y, 07 with an odd y), as
  `secp256k1_ec_pubkey_parse` does; `isValidPubkey` and `verify` refuse every hybrid key.
- `verify` refuses a high-S signature without normalising it, and r or s that is zero or at
  least the group order.
- `recover` keeps a high-S signature as given. k256's `recover_from_prehash` verifies the key it
  recovers and so refuses high-S, so the recovery arithmetic is written out over k256's points.
- `sign` uses RFC 6979 with SHA-256 and no extra entropy, and emits a low-S signature with its
  recovery id. It reproduces the published low-S BOLT #11 signatures byte for byte and emits the
  low-S equivalent for the high-S vector on line 762, as checked by `Secp256k1Tests.lean`.
- `contextRoundTrip` has no context left to create: the Rust code keeps no state, and it returns
  true. It stays so the interface does not change.

## Entry points

All in `Secp256k1`, pure functions over borrowed byte arrays:

| Name | What it does |
|---|---|
| `isValidPubkey` | Accepts a 33-byte compressed or 65-byte uncompressed SEC1 key on the curve |
| `isValidXOnlyPubkey` | Accepts a 32-byte BIP340 x-only key |
| `isValidDerSignature` | Strict DER encoding of an ECDSA signature, without verifying it |
| `compressPubkey` | The 33-byte form of a key libsecp256k1's parse rule accepts, hybrid keys included |
| `verify` | ECDSA verification of a 64-byte compact signature; high-S is refused |
| `recover` | The compressed key from a 64-byte signature and recovery id 0-3 |
| `sign` | A 65-byte recoverable RFC 6979 signature, low-S |
| `contextRoundTrip` | Always true; kept from the libsecp256k1 binding |

The pure libraries never import this package. They take curve operations as a structure of
functions (`Bitcoin.Psbt.PubkeyCapability`, `Lightning.Bolt11.Curve`), which the cyberkrill app
fills from these bindings, so a verified implementation can replace them.

## What is proved and assumed

Nothing is proved here: every function is an `@[extern]` call through the C shim into Rust,
listed in `scripts/proof-bar-allowlist.txt`. Correctness is k256's, and that of the DER and
recovery code in `rust/secp`. `lake test` checks the bindings
against the BOLT #11 specification's signatures, BIP340's public-key vectors and Wycheproof's
ECDSA verification and DER vectors.

## Stability

The package has no `ProofPin`. Once released, any change to the function names and argument
conventions above comes with a version bump. Current pre-release version: `1.0.0-rc1`.
