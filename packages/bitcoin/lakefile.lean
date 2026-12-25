/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Lake
open Lake DSL

package bitcoin where
  version := v!"1.0.0"
  description := "Bitcoin encodings: hex, CompactSize, base58, bech32, addresses, amounts, transactions, PSBT, BIP39, SLIP-132, fee estimation"
  license := "MIT OR Apache-2.0"
  licenseFiles := #["../../LICENSE-MIT", "../../LICENSE-APACHE"]
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩,
    ⟨`warningAsError, true⟩, ⟨`linter.extra, true⟩, ⟨`linter.extra.dupNamespace, false⟩]

require sha256 from ".." / "sha256"

@[default_target]
lean_lib Bitcoin

lean_lib BitcoinTestSupport where
  roots := #[`BitcoinTests.Psbt, `BitcoinTests.Ripemd160, `BitcoinTests.Bip39,
    `BitcoinTests.PsbtVectors, `BitcoinTests.Slip132, `BitcoinTests.Fee, `BitcoinTests.PaymentUri]

@[test_driver]
lean_exe BitcoinTests
