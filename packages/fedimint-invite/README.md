# fedimint-invite

Fedimint invite codes (`fed1…`, bech32m over Fedimint's consensus encoding, and the prefixed form
`fedimint…`), what a piece of Fedimint ecash holds, and the federation ID a federation's
configuration implies, in pure Lean. Depends on [`bitcoin`](../bitcoin) and, through
it, [`sha256`](../sha256). No C code, no environment variables.

A Lake project requires it by path, as [`examples/consumer`](../../examples/consumer) does:

```lean
require «fedimint-invite» from ".." / ".." / "packages" / "fedimint-invite"
```

## Entry points

| Module | Main names |
|---|---|
| `FedimintInvite.Codec` | `decode`, `encode`, `trimInput` |
| `FedimintInvite.Ecash` | `Ecash.decode`, `Ecash.Decoded`, `Ecash.Tier` |
| `FedimintInvite.PartError` | `PartError`, `PartError.message` |
| `FedimintInvite.Base32` | `Base32.decodePrefixed`, `Base32.encodePrefixed` |
| `FedimintInvite.Parts` | `RawPart`, `parseParts`, `writeParts`, `inviteOfParts`, `encodeConsensus`, `decodeConsensus` |
| `FedimintInvite.Consensus` | `Invite`, `Guardian`, `Error`, `Error.message`, `writeBigSize`, `readBigSize` |
| `FedimintInvite.FederationId` | `PeerUrl`, `federationIdOf`, `apiEndpointsBytes`, `canonicalEndpoints` |

`FedimintInvite` imports all of them.

An invite holds the federation ID, each guardian's API URL and peer id, and an optional API
secret. `encode` writes the guardians, then the federation ID, then any secret, as `fed1…` text.
`decode` reads that and the prefixed form, with one reader for the contents of both. An invite without a
federation ID or a guardian is neither written nor read.

### Prefixed text and ecash

The formats follow [Fedimint at `46f40f4`](https://github.com/fedimint/fedimint/tree/46f40f4fb5f33825b021f7ae2b4d04c1c0051fef)
(MIT); no code was copied. Prefixed text is `fedimint`, in either case, and base32hex digits that take
the least significant bits of each byte first. It has no checksum. Bits left over at the end are
dropped whatever they hold, even a whole extra digit, as Fedimint does. The payload is read strictly:
minimal lengths, every part used up, nothing after the last part. An unknown part is skipped. An
invite uses the first federation ID, the first API secret and the last guardian for each peer id, as
Fedimint does.

`Ecash.decode` reads both ecash formats: v1 (`OOBNotes`), prefixed or in URL-safe or standard Base64,
and v2 (`ECash`), prefixed only. White space is dropped wherever it is. **Ecash is money**: whoever
holds the text can spend it. `Ecash.Decoded` has no field for a spend key, a signature or an API
secret, and `PartError` names a rule without quoting the input, so neither can leak one. Decoding
does not show that a note is genuine, unspent or issued by the federation it names.

`Ecash.holdsEcash` says whether ecash begins anywhere in a text, such as the name of a file. It finds
everything `Ecash.decode` accepts, whatever is around it, and ecash cut off after its first spend key has
begun. Cut Base64 text counts only in the shape Fedimint writes by default, because random letters and
digits could pass for a looser one. Text without the beginning of the ecash is not found.

Text over 1,048,576 bytes (`maxTextBytes`) is refused, for ecash and for prefixed invites. White space
counts, except at the ends of an invite. That is over 7,000 notes. Reading takes time linear in the
length, apart from sorting an invite's guardians.

Where it differs from Fedimint:

- a signature is not checked to be a point on its curve, and a guardian's address is not checked to
  be a URL, so some payloads Fedimint refuses are accepted;
- a guardian's address is read and written as it is given. Fedimint puts it in normal form, and its
  writer leaves out the query and fragment and puts fixed words in place of a user name and password;
- a `fed1…` text with the older bech32 checksum is refused. Fedimint reads one but never writes one;
- a sum or a v2 denomination that does not fit in 64 bits is refused;
- v2 ecash needs a note and a federation, and its invite must be for that federation. Fedimint's
  decoder leaves these to its caller;
- white space is dropped from v2 too, and trimmed from the ends of an invite.

Each v2 note and each guardian of an invite is a part of its own, and all of them count, but for
guardians that share a peer id. When any other part is repeated, the first one counts, as in Fedimint
(for v2, the first invite that lists a guardian): notes in a second v1 notes part are checked but not
added to the total.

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
- `Base32.decodePrefixed_encodePrefixed` and `prefixed_roundTrip`: prefixed text gives back the
  bytes, and a prefixed invite gives back the invite;
- `decode_sameReader`: the same payload gives the same invite, or the same refusal, in either text form;
- `mergeGuardians_spec`: an invite's guardians are the last one written for each peer id, in peer order;
- `parseParts_ok_iff`: the reader accepts exactly what the writer of the format produces;
- `Ecash.decodeV1_total` and `Ecash.decodeV2_total`: the reported total is the sum over the notes
  that count, each at its own denomination, it is below 2^64, and the note count is theirs;
- `Ecash.formats_disjoint` and `Ecash.decodeBytes_ok_iff`: no payload is accepted as both formats,
  and choosing between them refuses nothing either would accept;
- `Ecash.holdsEcash_of_decode`: `holdsEcash` finds every text the decoder accepts, whatever stands
  before and after it;
- `bech32m_roundTrip`, `bech32m_fits_iff` (an invite fits the 1023-character limit exactly when
  its payload is at most 632 bytes) and `bech32m_checksumSound`.

[`FedimintInvite/Vectors.lean`](FedimintInvite/Vectors.lean) checks in the kernel BOLT #1's
BigSize vectors, the invites published in cyberkrill's and Fedimint's tests (decoded and encoded),
made-up payloads for each rule (a secret, unknown parts, repeated parts, damage), and
`federationIdOf` on the endpoints that federation's guardians publish: their hash is the invite's
ID, in any order, while a renamed guardian gives another ID and a repeated peer gives none.
[`FedimintInvite/EcashVectors.lean`](FedimintInvite/EcashVectors.lean) checks accepted and refused
payloads of filler bytes: a refused one for each rule on a payload, and which of two repeated parts
counts. Fedimint publishes no complete example of either ecash format.

## What is assumed

- `bitcoin` and `sha256` are correct as their READMEs state.
- `federationIdOf` follows Fedimint's encoding of `BTreeMap<PeerId, PeerUrl>`: the entry count,
  then for each entry in increasing peer order the peer id as BigSize, the URL and the name as
  length-prefixed UTF-8. Two public federations' IDs confirm it in cyberkrill's Live suite; no
  theorem relates it to Fedimint's Rust code. The URL is hashed as the configuration writes it.
- The proofs trust only `propext`, `Classical.choice` and `Quot.sound`.

## Stability

`ProofPin` is the stability contract: a pinned statement does not change without a
version bump. Everything else may change between versions. Current version: `1.0.0`.
