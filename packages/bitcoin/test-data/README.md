# Bitcoin test vectors

Published vectors only. Cases that need a malformed or unusual value are built
in the test source from these rows.

| File | Source and licence |
| --- | --- |
| `bip32-public-vectors.json` | The twelve BIP32 test-vector xpubs; see its `.provenance` file |
| `bip321-uris.json` | The 26 example links of BIP 321, BSD-2-Clause; see its `.provenance` file |
| `bip39-english-vectors.json` | Entropy and mnemonic of the 24 English python-mnemonic rows, MIT; see its `.provenance` file and `LICENSE-python-mnemonic`. Seeds and extended private keys are dropped |
| `ripemd160.json` | The nine messages of the RIPEMD-160 authors' page, with digests computed with OpenSSL |

The BIP173, BIP350, BIP174, BIP370 and BIP371 vectors, Bitcoin Core's Base58
address vectors and the raw Base58 vectors are Lean modules with a provenance
line at the top of each file.
