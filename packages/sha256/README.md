# sha256

SHA-256 and SHA-256d over `ByteArray`, in pure Lean. No C code, no environment variables.

A Lake project requires it by path, as [`examples/consumer`](../../examples/consumer) does from
outside `packages/`:

```lean
require sha256 from ".." / ".." / "packages" / "sha256"
```

It is not published on Reservoir.

## Entry points

| Name | What it does |
|---|---|
| `Sha256.hash : ByteArray → ByteArray` | SHA-256, 32 bytes |
| `Sha256.sha256d : ByteArray → ByteArray` | SHA-256 applied twice, in raw digest byte order (not reversed) |
| `Sha256.Hex.encodeChars` | Lower-case hex digits of a byte array |

The implementation is copied from `pure-algebra/lean4-hash` at commit `ab7eda4` (MIT; the notice
is in `Sha256/LICENSE-MIT`) and ported to Lean v4.35.0.

## What is proved

[`Sha256/ProofPin.lean`](Sha256/ProofPin.lean) pins the statements:

- `hash_spec`: `hash msg` equals `Spec.sha256_bytes`, a transcription of FIPS 180-4, on every
  message.
- `hash_size`: every digest is 32 bytes.
- `sha256d_spec`: `sha256d` is the specification applied twice.

The kernel checks the FIPS 180-4 one-block example (`"abc"`) in the same module, and
`lake test` runs the NIST short and long message vectors.

## What is assumed

- `Spec` is a faithful transcription of FIPS 180-4. It was reviewed by reading, not proved
  against another implementation.
- The proofs trust only `propext`, `Classical.choice` and `Quot.sound`. No `native_decide`,
  `implemented_by` or `extern` sits on the path from `hash` to the compiled code.

## Stability

`ProofPin` is the stability contract: once released, a pinned statement does not change without a
version bump. Everything else, including names outside `ProofPin`, may change between versions.
Current pre-release version: `1.0.0-rc1`.
