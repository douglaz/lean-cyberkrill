/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Hex
import Bitcoin.CompactSizeProofs
import Bitcoin.Amount
import Bitcoin.AmountText
import Bitcoin.AmountCli
import Bitcoin.Base58Check
import Bitcoin.Bech32Codec
import Bitcoin.Bech32Detection
import Bitcoin.ConvertBits
import Bitcoin.Address
import Bitcoin.DeserializationProofs
import Bitcoin.Base64
import Bitcoin.Psbt.SamePoint
import Bitcoin.Psbt.Hashes
import Bitcoin.Psbt.Proofs
import Bitcoin.Psbt.InspectProofs
import Bitcoin.Psbt.SignedProofs
import Bitcoin.TransactionProofs
import Bitcoin.Bip39
import Bitcoin.Slip132
import Bitcoin.FeeProofs
import Bitcoin.PaymentUri
import Bitcoin.PaymentUriVectors
import Bitcoin.ProofPin
import Bitcoin.Vectors

/-! # Bitcoin

Hex, canonical CompactSize, Base58 and Base58Check, bech32/bech32m with strict
and lax bit regrouping, scriptPubKey/address conversion per network, and exact
millisatoshi amounts including the CLI grammar. Transaction and PSBT codecs,
supplied curve operations, and pure RIPEMD-160/HASH160 preimage hashes.
PSBT framing, validated parsing, and transaction serialization round-trip proofs.
PSBT inspection: justified input values, exact totals and fee, comparison with a request, and
whether a signed transaction is the one that was built.
Exact English BIP39 entropy/word conversion, both round-trips and checksum soundness.
SLIP-132 public-version conversion with string round-trip and payload preservation.
P2WPKH weight prediction and exact fees, rounded half up to a whole satoshi. -/
