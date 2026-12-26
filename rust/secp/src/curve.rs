// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! Deterministic recoverable ECDSA signing over k256.

use k256::ecdsa::SigningKey;
use k256::elliptic_curve::ops::Reduce;
use k256::{FieldBytes, Scalar};

/// The 32-byte hash as a scalar, reduced modulo the group order.
fn message(hash: [u8; 32]) -> Scalar {
    <Scalar as Reduce<FieldBytes>>::reduce(&FieldBytes::from(hash))
}

/// RFC 6979 with SHA-256 and no extra entropy, s normalised to low-S, recovery id adjusted.
pub fn sign(hash: &[u8], secret: &[u8]) -> Option<[u8; 65]> {
    let hash = hash.try_into().ok()?;
    let secret: [u8; 32] = secret.try_into().ok()?;
    // Refuses zero and values at or above the group order.
    let key = SigningKey::from_bytes(&FieldBytes::from(secret)).ok()?;
    // RFC 6979 seeds nonce generation with the digest reduced modulo the group order.
    let (signature, recid) = key.sign_prehash_recoverable(&message(hash).to_bytes());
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
        let (expected, id) = key.sign_prehash_recoverable(&hash);
        let signed = sign(&hash, &secret).unwrap();
        let (signature, recid) = signed.split_at(64);
        assert_eq!(signature, &expected.to_bytes()[..]);
        assert_eq!(recid[0], id.to_byte());
    }

    /// A digest above the order whose s had to be negated, which flips the recovery id from 0 to 1.
    /// The expected bytes come from k256 0.13.4, so an upgrade cannot change them unnoticed.
    #[test]
    fn sign_keeps_fixed_signature() {
        #[rustfmt::skip]
        let expected: [u8; 65] = [
            0xF0, 0xBD, 0xE7, 0xFF, 0x04, 0xCF, 0x56, 0xB7, 0x55, 0x85, 0xFE, 0xD2, 0x59, 0x32, 0x96, 0xEF,
            0xC4, 0x28, 0xB9, 0x33, 0xF1, 0x38, 0x10, 0x3C, 0xD7, 0x8F, 0xC3, 0x2C, 0xC6, 0x0F, 0xC1, 0x9D,
            0x5F, 0x5B, 0x6A, 0x7B, 0xF2, 0x7B, 0xF9, 0x1C, 0xCD, 0x74, 0xC4, 0xBF, 0xE2, 0xD1, 0x0E, 0xE4,
            0xA5, 0xAA, 0xF6, 0x69, 0x61, 0x4E, 0xA3, 0x41, 0x94, 0x2C, 0x68, 0xF9, 0x24, 0x43, 0xA4, 0xE7,
            0x01,
        ];
        assert_eq!(sign(&[0xFF; 32], &[5; 32]).unwrap(), expected);
    }
}
