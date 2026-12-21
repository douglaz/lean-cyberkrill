// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! Deterministic recoverable ECDSA signing over k256.

use k256::ecdsa::SigningKey;
use k256::elliptic_curve::ops::Reduce;
use k256::{FieldBytes, Scalar, U256};

/// The 32-byte hash as a scalar, reduced modulo the group order.
fn message(hash: [u8; 32]) -> Scalar {
    <Scalar as Reduce<U256>>::reduce_bytes(&FieldBytes::from(hash))
}

/// RFC 6979 with SHA-256 and no extra entropy, s normalised to low-S, recovery id adjusted.
pub fn sign(hash: &[u8], secret: &[u8]) -> Option<[u8; 65]> {
    let hash = hash.try_into().ok()?;
    let secret: [u8; 32] = secret.try_into().ok()?;
    // Refuses zero and values at or above the group order.
    let key = SigningKey::from_bytes(&FieldBytes::from(secret)).ok()?;
    // RFC 6979 seeds nonce generation with the digest reduced modulo the group order.
    let (signature, recid) = key.sign_prehash_recoverable(&message(hash).to_bytes()).ok()?;
    let mut out = [0u8; 65];
    out[..64].copy_from_slice(&signature.to_bytes());
    out[64] = recid.to_byte();
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The group order n, big-endian.
    const ORDER: [u8; 32] = [
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
        0xBA, 0xAE, 0xDC, 0xE6, 0xAF, 0x48, 0xA0, 0x3B, 0xBF, 0xD2, 0x5E, 0x8C, 0xD0, 0x36, 0x41, 0x41,
    ];

    #[test]
    fn sign_reduces_digest_before_generating_nonce() {
        let secret = [1; 32];
        let zero = sign(&[0; 32], &secret).unwrap();
        assert_eq!(sign(&ORDER, &secret).unwrap(), zero);
    }

    #[test]
    fn sign_matches_k256_below_order() {
        let secret = [1; 32];
        let hash = [2; 32];
        let key = SigningKey::from_bytes(&secret.into()).unwrap();
        let (expected, id) = key.sign_prehash_recoverable(&hash).unwrap();
        let signed = sign(&hash, &secret).unwrap();
        let (signature, recid) = signed.split_at(64);
        assert_eq!(signature, &expected.to_bytes()[..]);
        assert_eq!(recid[0], id.to_byte());
    }
}
