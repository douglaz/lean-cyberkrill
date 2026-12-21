/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

import Secp256k1.ProofPin
import Secp256k1.Vectors

namespace Secp256k1

/-- `sign hash secretKey` returns a fresh 65-byte recoverable ECDSA signature:
64-byte big-endian r ‖ s (low-S), followed by recid (0–3). Uses deterministic
RFC 6979, without extra entropy. Both inputs must be 32 bytes. Returns none for
wrong lengths, secret key zero or ≥ the curve order, or signing failure.
Signing is used only with published test vectors in v1. -/
@[extern "lck_secp_sign"]
opaque sign (hash secretKey : @& ByteArray) : Option ByteArray

end Secp256k1
