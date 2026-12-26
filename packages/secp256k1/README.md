# secp256k1

Strict DER parsing, SEC1 and BIP340 public-key validation, compression, ECDSA verification,
and public-key recovery in pure Lean 4. RFC 6979 signing uses RustCrypto's
[k256](https://github.com/RustCrypto/elliptic-curves/tree/master/k256).
The public operations follow libsecp256k1 0.8.0's accept and refuse rules.
The only Lean dependency is the toolchain. The signer links no third-party C library.

## Native code and environment

- [`rust/secp`](../../rust/secp) (at the repository root): the Rust crate `lck-secp-core`, built
  from the workspace's committed `rust/Cargo.lock` (k256 0.13.4 and the RustCrypto crates it uses).
  The crate implements recoverable ECDSA signing.
- `link_shim.c`: the shim between Lean objects and the Rust signing function. It converts byte arrays to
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

The functions preserve the acceptance and refusal rules of the earlier libsecp256k1 0.8.0 binding.

- `isValidDerSignature` follows `secp256k1_ecdsa_signature_parse_der`: strict DER encoding, with a
  well-encoded integer that is negative, longer than 32 bytes or at least the group order still
  accepted (libsecp256k1 reads it as zero, which no verification accepts).
- `compressPubkey` accepts a 65-byte hybrid key (06 with an even y, 07 with an odd y), as
  `secp256k1_ec_pubkey_parse` does; `isValidPubkey` and `verify` refuse every hybrid key.
- `verify` refuses a high-S signature without normalising it, and r or s that is zero or at
  least the group order.
- `recover` keeps high-S and returns the key for the given signature and recovery id.
- `sign` uses RFC 6979 with SHA-256 and no extra entropy, and emits a low-S signature with its
  recovery id. It reproduces the published low-S BOLT #11 signatures byte for byte and emits the
  low-S equivalent for the high-S vector on line 762, as checked by `Secp256k1Tests.lean`.
- `contextRoundTrip` returns true in Lean and preserves the existing IO interface.

## Entry points

The entry points are in `Secp256k1`.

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
fills from this package.

## What is proved and assumed

`ProofPin` fixes the statements for strict DER grammar, SEC1 and x-only key validation,
compression validity, idempotence and exact tag-04 output, and ECDSA verification and recovery.
The ECDSA statements fix the Jacobian scan and affine conversion equations, and recovery fixes the
compressed key's length, parity byte and x-coordinate.

The Lean proofs leave x-only quadratic-residue completeness unproved. They show that an accepted
x-only key has a field square root. The converse, that every in-range x with a field square root
is accepted, remains open here. The proofs also leave elliptic-curve group-law associativity and
the correspondence of the modular arithmetic with a prime field unproved.

`Vectors` checks published BIP174 and BIP340 inputs in the kernel. `lake test` also checks
BOLT #11 invoice signatures, all pinned BIP340 public-key vectors, and Wycheproof ECDSA
verification and DER vectors. The signing path relies on k256 and its Rust dependencies.

Do not rely on signing to run in constant time. k256 0.13.4 is written to, but
[RUSTSEC-2026-0387](https://rustsec.org/advisories/RUSTSEC-2026-0387.html) reports that some operations
of crypto-bigint 0.5.5, which it uses, can branch on secret values, depending on the compiler and CPU.
Nothing here proves or measures the timing of signing.

## Stability

Changes to the pinned statements and to the public function names or argument
conventions come with a version bump. Current version: `1.1.0`.
