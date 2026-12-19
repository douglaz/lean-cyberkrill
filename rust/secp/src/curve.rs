// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! Key parsing, ECDSA verification, recovery and signing over k256, with libsecp256k1 v0.8.0's
//! accept and refuse rules: hybrid keys only where `compressPubkey` takes them, no high-S in
//! verification, high-S kept in recovery, RFC 6979 low-S signing with the recovery id.

use k256::ecdsa::signature::hazmat::PrehashVerifier;
use k256::ecdsa::{Signature, SigningKey, VerifyingKey};
use k256::elliptic_curve::group::Group;
use k256::elliptic_curve::ops::Reduce;
use k256::elliptic_curve::point::DecompressPoint;
use k256::elliptic_curve::scalar::IsHigh;
use k256::elliptic_curve::sec1::{FromEncodedPoint, ToEncodedPoint};
use k256::elliptic_curve::subtle::Choice;
use k256::elliptic_curve::PrimeField;
use k256::{AffinePoint, EncodedPoint, FieldBytes, ProjectivePoint, Scalar, U256};

/// The group order n, big-endian.
const ORDER: [u8; 32] = [
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
    0xBA, 0xAE, 0xDC, 0xE6, 0xAF, 0x48, 0xA0, 0x3B, 0xBF, 0xD2, 0x5E, 0x8C, 0xD0, 0x36, 0x41, 0x41,
];

/// A SEC1 encoding (02/03 compressed or 04 uncompressed) of a point on the curve. The decoder
/// refuses coordinates outside the field and points off the curve.
fn decode(bytes: &[u8]) -> Option<AffinePoint> {
    let encoded = EncodedPoint::from_bytes(bytes).ok()?;
    AffinePoint::from_encoded_point(&encoded).into()
}

/// A 33-byte 02/03 or 65-byte 04 key on the curve; every other length and prefix is refused.
pub fn parse_strict(key: &[u8]) -> Option<AffinePoint> {
    match (key.len(), key.first()) {
        (33, Some(2 | 3)) | (65, Some(4)) => decode(key),
        _ => None,
    }
}

/// As `parse_strict`, and also a 65-byte hybrid key: tag 06 with an even y, or 07 with an odd y.
fn parse_with_hybrid(key: &[u8]) -> Option<AffinePoint> {
    match (key.len(), key.first()) {
        (65, Some(&tag @ (6 | 7))) => {
            if tag & 1 != key[64] & 1 {
                return None;
            }
            let mut uncompressed = [0u8; 65];
            uncompressed.copy_from_slice(key);
            uncompressed[0] = 4;
            decode(&uncompressed)
        }
        _ => parse_strict(key),
    }
}

/// BIP340's lift_x: 32 bytes naming an x below the field size with a point on the curve.
pub fn parse_xonly(key: &[u8]) -> bool {
    if key.len() != 32 {
        return false;
    }
    let mut compressed = [0u8; 33];
    compressed[0] = 2;
    compressed[1..].copy_from_slice(key);
    decode(&compressed).is_some()
}

fn compressed(point: &AffinePoint) -> [u8; 33] {
    let mut out = [0u8; 33];
    out.copy_from_slice(point.to_encoded_point(true).as_bytes());
    out
}

pub fn compress(key: &[u8]) -> Option<[u8; 33]> {
    parse_with_hybrid(key).map(|point| compressed(&point))
}

/// 32 bytes, from a slice whose length the caller has checked.
fn field_bytes(bytes: &[u8]) -> FieldBytes {
    let array: [u8; 32] = bytes.try_into().expect("32 bytes");
    FieldBytes::from(array)
}

/// A 32-byte big-endian scalar below the group order; `None` at or above it.
fn scalar(bytes: &[u8]) -> Option<Scalar> {
    Scalar::from_repr(field_bytes(bytes)).into()
}

/// The 32-byte hash as a scalar, reduced modulo the group order.
fn message(hash: &[u8]) -> Scalar {
    <Scalar as Reduce<U256>>::reduce_bytes(&field_bytes(hash))
}

pub fn verify(hash: &[u8], sig: &[u8], key: &[u8]) -> bool {
    if hash.len() != 32 || sig.len() != 64 {
        return false;
    }
    let Some(point) = parse_strict(key) else { return false };
    // Refuses r or s zero or at least the group order.
    let Ok(signature) = Signature::from_slice(sig) else { return false };
    // No normalisation: a high-S signature is refused.
    if bool::from(signature.s().is_high()) {
        return false;
    }
    let Ok(key) = VerifyingKey::from_affine(point) else { return false };
    key.verify_prehash(hash, &signature).is_ok()
}

/// Q = r⁻¹ (s R - z G), where R is the point with x = r (plus n when recid bit 1 is set) and y
/// odd when recid bit 0 is set. High-S is used as given. k256's `recover_from_prehash` also
/// verifies the recovered key, which refuses high-S, so the arithmetic is done here.
pub fn recover(hash: &[u8], sig: &[u8], recid: u8) -> Option<[u8; 33]> {
    if hash.len() != 32 || sig.len() != 64 || recid > 3 {
        return None;
    }
    let r = scalar(&sig[..32])?;
    let s = scalar(&sig[32..])?;
    if bool::from(r.is_zero() | s.is_zero()) {
        return None;
    }
    let mut x = [0u8; 32];
    x.copy_from_slice(&sig[..32]);
    if recid & 2 != 0 {
        // x = r + n, refused when it reaches 2^256; the decoder refuses it at or above p.
        let mut carry = 0u16;
        for i in (0..32).rev() {
            let sum = u16::from(x[i]) + u16::from(ORDER[i]) + carry;
            x[i] = sum as u8;
            carry = sum >> 8;
        }
        if carry != 0 {
            return None;
        }
    }
    let big_r: Option<AffinePoint> =
        AffinePoint::decompress(&FieldBytes::from(x), Choice::from(recid & 1)).into();
    let big_r = ProjectivePoint::from(big_r?);
    let r_inv: Option<Scalar> = r.invert().into();
    let q = (big_r * s - ProjectivePoint::GENERATOR * message(hash)) * r_inv?;
    if bool::from(q.is_identity()) {
        return None;
    }
    Some(compressed(&q.to_affine()))
}

/// RFC 6979 with SHA-256 and no extra entropy, s normalised to low-S, recovery id adjusted.
pub fn sign(hash: &[u8], secret: &[u8]) -> Option<[u8; 65]> {
    if hash.len() != 32 || secret.len() != 32 {
        return None;
    }
    // Refuses zero and values at or above the group order.
    let key = SigningKey::from_bytes(&field_bytes(secret)).ok()?;
    let (signature, recid) = key.sign_prehash_recoverable(hash).ok()?;
    let mut out = [0u8; 65];
    out[..64].copy_from_slice(&signature.to_bytes());
    out[64] = recid.to_byte();
    Some(out)
}
