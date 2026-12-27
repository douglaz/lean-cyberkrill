# lightning

BOLT #11 invoices, BOLT #12 offers, LNURL (LUD-01), Lightning addresses (LUD-16) and LNURL-pay messages (LUD-06),
in pure Lean. Depends on [`bitcoin`](../bitcoin). No C code, no environment variables.

A Lake project requires it by path, as [`examples/consumer`](../../examples/consumer) does:

```lean
require lightning from ".." / ".." / "packages" / "lightning"
```

## Entry points

| Module | Main names |
|---|---|
| `Lightning.Bolt11.Codec` | `Bolt11.decode`, `Bolt11.encode`, `Bolt11.sign`, `Bolt11.signingHash` |
| `Lightning.Bolt11.Types` | `Invoice`, `Parts`, `Hrp`, `Currency`, `Field`, `Curve` |
| `Lightning.Bolt12` | `Bolt12.decode`, `Bolt12.Offer`, `Bolt12.Curve` |
| `Lightning.Lnurl.Codec` | `decodeLnurl`, `lightningAddressUrl` |
| `Lightning.Lnurl.Url` | `Lnurl.parseUrl`, `Lnurl.normalizeUrl`, `Lnurl.resolveRedirect` |
| `Lightning.Lnurl.Models` | `LnurlPayRequest.fromJson`, `LnurlPayCallback.fromJson` |

`Lightning` imports all of them.

Invoice decoding recovers the payee key, verifies the signature against an `n` field and signs
through a `Bolt11.Curve`, a structure of functions the caller supplies. The package does no curve
arithmetic; the cyberkrill app fills it from [`secp256k1`](../secp256k1). LNURL and Lightning
address code needs no capability. Offer decoding uses `Bolt12.Curve.isValidPubkey` to check
points and returns every parsed record, including unknown odd types and blinded paths.

## What is proved

[`Lightning/ProofPin.lean`](Lightning/ProofPin.lean) pins the statements:

- tagged fields and the human-readable part round trip; an amount in the hrp converts to and
  from millisatoshis exactly, and an amount that cannot be written exactly is refused;
- `decode_signingHash_spec`, `encode_signingHash_spec`, `sign_signingHash_spec`: the hash that
  is signed and checked is SHA-256 over the lower-cased hrp and the data part as written
  (BOLT #11, lines 117-119);
- invoice and LNURL bech32 round trips, and checksum soundness: decoding succeeds only when the
  checksum verifies;
- BOLT #12 offer records re-encode to the normalized bytes, and acceptance is equivalent to
  strictly increasing record types, field parsing, the cross-field reader rules and the BOLT #1 limit of 21 million BTC on an amount in
  millisatoshi.

`Lightning/Vectors.lean` and `lake test` check the BOLT #11 specification's examples, valid and
invalid, and all 65 BOLT #12 Published vectors run in `lake test`.

## What is assumed

- `bitcoin` and `sha256` are correct as their READMEs state.
- A caller's `Curve` answers as its documentation says. The proofs hold for any functions
  supplied, and say nothing about the curve.
- LNURL URLs are limited to http/https with ASCII domain names or dotted IPv4; other forms are
  refused by name (`unsupportedScheme`, `unsupportedUrlForm`).
- The proofs trust only `propext`, `Classical.choice` and `Quot.sound`.

## Stability

`ProofPin` is the stability contract: a pinned statement does not change without a
version bump. Everything else may change between versions. Current version: `1.5.1`.
