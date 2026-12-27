# bitcoin

Bitcoin encodings in pure Lean: hex, CompactSize, Base58 and Base58Check, bech32 and bech32m,
addresses, BIP 321 payment URIs, exact amounts, transactions, PSBT, BIP39, SLIP-132, RIPEMD-160 and HASH160, and the
fee estimate of cyberkrill. Depends on [`sha256`](../sha256). No C code, no environment
variables.

A Lake project requires it by path, as [`examples/consumer`](../../examples/consumer) does:

```lean
require bitcoin from ".." / ".." / "packages" / "bitcoin"
```

## Entry points

| Module | Main names |
|---|---|
| `Bitcoin.Hex` | `Hex.encode`, `Hex.decode` |
| `Bitcoin.CompactSize` | `compactSize`, `readCompactSize` |
| `Bitcoin.Base58Check` | `Base58.base58CheckEncode`, `Base58.base58CheckDecode` |
| `Bitcoin.Bech32Codec` | `Bech32.encode`, `Bech32.decode` (both variants), `Bech32.convertbits8to5` |
| `Bitcoin.Address` | `Address.decode`, `Address.decodeScript`, `Address.fromScript` for P2PKH, P2SH, P2WPKH, P2WSH and P2TR on each network |
| `Bitcoin.PaymentUri` | `PaymentUri.decode` for BIP 321 syntax, addresses, and exact BTC amounts. Lightning values stay opaque. |
| `Bitcoin.Amount`, `Bitcoin.AmountText`, `Bitcoin.AmountCli` | `Amount` (exact millisatoshis), `parseBtc`, `parseSats`, `printBtc`, `printSats`, `parseInput` (an amount with an optional `btc`, `sats` or `msats` unit) |
| `Bitcoin.Deserialization`, `Bitcoin.Transaction` | `parseTransaction`, `serializeTransaction`, `serializeWitnessTransaction` |
| `Bitcoin.Psbt.Fields` | `Psbt.parse`, `Psbt.parseBase64` (versions 0 and 2) |
| `Bitcoin.Psbt.Codec` | `Psbt.serialize` |
| `Bitcoin.Psbt.Signed` | `Psbt.firstChange` (the first difference between a built and a signed transaction), `Psbt.finalSignatures`, `Psbt.checkSigned`. No signature is verified. |
| `Bitcoin.Bip39` | `entropyToMnemonic`, `mnemonicToEntropy` (English) |
| `Bitcoin.Slip132` | `Slip132.decode`, `Slip132.convert` between `xpub`, `ypub`, `zpub` and their testnet forms |
| `Bitcoin.Ripemd160` | `ripemd160`, `hash160` |
| `Bitcoin.Fee` | `estimateWeight`, `inputSize`, `strippedSize`, `transactionWeight`, `vbytes`, `estimateFee`, `aboveCeiling` |

`Bitcoin` re-exports all of them, including both PSBT modules.

The PSBT parser checks public keys and signatures through a `Psbt.PubkeyCapability`, and
hashes preimages through a `Psbt.PreimageHashes`, both structures of functions the caller
supplies. The package itself does no curve arithmetic; the cyberkrill app fills the capability
from [`secp256k1`](../secp256k1). `Psbt.finalSignatures` and `Psbt.checkSigned` take its strict DER check.

## What is proved

[`Bitcoin/ProofPin.lean`](Bitcoin/ProofPin.lean) pins the statements, among them:

- hex, CompactSize, Base58Check, bech32/bech32m, address strings, SLIP-132 and BIP39 round
  trips, with non-canonical CompactSize refused;
- `Base64.decode_encode` recovers every encoded byte array, and `Base64.encode_of_decode`
  fixes the canonical spelling of every accepted string, including its padding;
- `Base58.base58CheckDecode_sound` and `Bech32.decode_sound`: decoding succeeds only when the
  checksum verifies;
- exact amounts: `parseBtc` and `printBtc` round trip, sub-millisatoshi input is refused;
- payment URIs: accepted amounts have exactly the reported satoshi value, and unknown required keys refuse the URI;
- transactions: `parseTransaction` of a serialized well-formed transaction gives it back;
- PSBT: `parse (serialize p) = .ok p`, at most one value parses to given bytes, no trailing data
  is accepted, and the input values and fee a PSBT implies;
- signed transactions: `firstChange` finds no difference exactly when version, lock time, inputs and
  outputs are the same, and `checkSigned` accepts only when every signature it recognizes covers the
  whole transaction;
- fees: `estimateWeight`, `vbytes` and `estimateFee` equal their definitions as stated,
  rounding included.

`Bitcoin/Vectors.lean` checks published vectors (BIP173, BIP350, BIP174/370/371, Trezor BIP39,
the RIPEMD-160 authors' messages) in the kernel; the heavy ones run in `lake test`.

## What is assumed

- `sha256` is correct as its own README states.
- A caller's `PubkeyCapability` and `PreimageHashes` answer as their documentation says: the
  proofs about PSBT parsing hold for any functions supplied, and say nothing about the curve.
- `estimateWeight` assumes maximum-size P2WPKH inputs and 22-byte output scripts.
  `inputSize` predicts unlocking sizes from a previous output's script and any scripts revealed
  by its hash commitments. It assumes 72-byte ECDSA signatures including the hash type, compressed
  P2PKH keys and Taproot key-path spends with the default hash type. `strippedSize` counts
  non-witness bytes, and `transactionWeight` takes the input sizes and output script lengths to
  compute BIP141 weight.
- The proofs trust only `propext`, `Classical.choice` and `Quot.sound`. Three `@[csimp]`
  replacements in `Base58` carry their equality proofs.

## Stability

`ProofPin` is the stability contract: a pinned statement does not change without a
version bump. Everything else may change between versions. Current version: `1.4.1`.
