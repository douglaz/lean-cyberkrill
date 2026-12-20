# fedimint-invite

Fedimint invite codes (`fed1…`, bech32m over Fedimint's consensus encoding), and the federation ID
a federation's configuration implies, in pure Lean. Depends on [`bitcoin`](../bitcoin) and, through
it, [`sha256`](../sha256). No C code, no environment variables.

A Lake project requires it by path, as [`examples/consumer`](../../examples/consumer) does:

```lean
require «fedimint-invite» from ".." / ".." / "packages" / "fedimint-invite"
```

## Entry points

| Module | Main names |
|---|---|
| `FedimintInvite.Codec` | `decode`, `encode`, `trimInput` |
| `FedimintInvite.Consensus` | `Invite`, `Guardian`, `encodeConsensus`, `decodeConsensus`, `writeBigSize`, `readBigSize` |
| `FedimintInvite.FederationId` | `PeerUrl`, `federationIdOf`, `apiEndpointsBytes`, `canonicalEndpoints` |

`FedimintInvite` imports all of them.

An invite holds the federation ID, each guardian's API URL and peer id, and an optional API
secret. `encode` writes the guardians, then the federation ID, then any secret.

`federationIdOf` takes a configuration's `api_endpoints` (peer id, API URL and guardian name for
each guardian) and returns the SHA-256 of their consensus encoding, in lower-case hex: the ID
Fedimint derives and an invite carries. The entries may come in any order; two entries for one
peer give `none`. The cyberkrill app's `fm-fetch-config` compares it with the invite's ID.

## What is proved

[`FedimintInvite/ProofPin.lean`](FedimintInvite/ProofPin.lean) pins the statements:

- `readBigSize_writeBigSize`: BigSize round trip below 2^64;
- `consensus_roundTrip` and `invite_roundTrip`: for an invite with a 32-byte federation ID, at
  least one guardian, guardians in increasing peer order and lengths below 2^64, encoding then
  decoding gives the invite back;
- `bech32m_roundTrip`, `bech32m_fits_iff` (an invite fits the 1023-character limit exactly when
  its payload is at most 632 bytes) and `bech32m_checksumSound`.

[`FedimintInvite/Vectors.lean`](FedimintInvite/Vectors.lean) checks in the kernel BOLT #1's
BigSize vectors, the invite published in cyberkrill's tests (decoded and encoded), and
`federationIdOf` on the endpoints that federation's guardians publish: their hash is the invite's
ID, in any order, while a renamed guardian gives another ID and a repeated peer gives none.

## What is assumed

- `bitcoin` and `sha256` are correct as their READMEs state.
- `federationIdOf` follows Fedimint's encoding of `BTreeMap<PeerId, PeerUrl>`: the entry count,
  then for each entry in increasing peer order the peer id as BigSize, the URL and the name as
  length-prefixed UTF-8. Two public federations' IDs confirm it in cyberkrill's Live suite; no
  theorem relates it to Fedimint's Rust code. The URL is hashed as the configuration writes it.
- The proofs trust only `propext`, `Classical.choice` and `Quot.sound`.

## Stability

`ProofPin` is the stability contract: once released, a pinned statement does not change without a
version bump. Everything else may change between versions. Current pre-release version: `1.0.0-rc1`.
