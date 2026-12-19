# secp256k1

Lean bindings to libsecp256k1: public-key parsing, ECDSA verification, public-key recovery and
recoverable signing. The only Lean dependency is the toolchain; the C library comes from the
build environment.

## C library and environment

- libsecp256k1 with its recovery module. This repository's flake provides nixpkgs' 0.8.0.
- `link_shim.c`, a small adapter built by the lakefile against the Lean headers.

`lakefile.lean` reads these environment variables:

| Variable | Meaning |
|---|---|
| `SECP256K1_LIB_DIR` | Required. Directory holding `libsecp256k1.so` (or `libsecp256k1.a` with `STATIC_LINK=1`). The build stops with an error when it is unset or the file is missing. |
| `STATIC_LINK` | Optional. `1` links the static archive instead of the shared library, as `nix build .#cyberkrill-static` does. |

`nix develop` sets `SECP256K1_LIB_DIR`. `lake test` also reads `WYCHEPROOF_JSON`,
`WYCHEPROOF_DER_JSON` and `WYCHEPROOF_DIGESTS`, the Wycheproof vectors the flake pins; the
library itself reads none of them.

## Entry points

All in `Secp256k1`, pure functions over borrowed byte arrays:

| Name | What it does |
|---|---|
| `isValidPubkey` | Accepts a 33-byte compressed or 65-byte uncompressed SEC1 key on the curve |
| `isValidXOnlyPubkey` | Accepts a 32-byte BIP340 x-only key |
| `isValidDerSignature` | Strict DER encoding of an ECDSA signature, without verifying it |
| `compressPubkey` | The 33-byte form of a key libsecp256k1 parses, hybrid keys included |
| `verify` | ECDSA verification of a 64-byte compact signature; high-S is refused |
| `recover` | The compressed key from a 64-byte signature and recovery id 0-3 |
| `sign` | A 65-byte recoverable RFC 6979 signature, low-S |

The pure libraries never import this package. They take curve operations as a structure of
functions (`Bitcoin.Psbt.PubkeyCapability`, `Lightning.Bolt11.Curve`), which the cyberkrill app
fills from these bindings, so a verified implementation can replace them.

## What is proved and assumed

Nothing is proved here: every function is an `@[extern]` call into C, listed in
`scripts/proof-bar-allowlist.txt`. Correctness is libsecp256k1's. `lake test` checks the bindings
against the BOLT #11 specification's signatures, BIP340's public-key vectors and Wycheproof's
ECDSA verification and DER vectors.

## Stability

The package has no `ProofPin`. Once released, any change to the function names and argument
conventions above comes with a version bump. Current pre-release version: `0.1.0`.
