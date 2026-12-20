// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! The C entry points `packages/secp256k1/link_shim.c` calls. Each takes plain pointer and length
//! pairs, never a Lean object, checks every length itself, and catches any panic so none unwinds
//! into C. A result of 1 means accepted (and `out` filled), 0 refused. Nothing here keeps state.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

mod curve;
mod der;

/// # Safety
/// `ptr` must point to `len` readable bytes that outlive the returned slice, or `len` be zero.
unsafe fn bytes<'a>(ptr: *const u8, len: usize) -> &'a [u8] {
    if len == 0 || ptr.is_null() {
        &[]
    } else {
        // SAFETY: the caller guarantees `len` readable bytes at `ptr`.
        unsafe { slice::from_raw_parts(ptr, len) }
    }
}

/// Runs `f`, turning a panic into a refusal.
fn guarded(f: impl FnOnce() -> bool) -> u8 {
    u8::from(catch_unwind(AssertUnwindSafe(f)).unwrap_or(false))
}

/// Writes `value` to the `N` bytes at `out` and reports success, or reports refusal.
///
/// # Safety
/// `out` must point to `N` writable bytes.
unsafe fn emit<const N: usize>(value: Option<[u8; N]>, out: *mut u8) -> bool {
    match value {
        Some(value) => {
            // SAFETY: the caller guarantees `N` writable bytes at `out`.
            unsafe { out.copy_from_nonoverlapping(value.as_ptr(), N) };
            true
        }
        None => false,
    }
}

/// There is no context to create: k256 needs none. Always 1.
#[no_mangle]
pub extern "C" fn lck_rs_secp_context_round_trip() -> u8 {
    1
}

/// A 33-byte 02/03 or 65-byte 04 SEC1 key on the curve.
///
/// # Safety
/// `key` must point to `key_len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_pubkey_parse(key: *const u8, key_len: usize) -> u8 {
    // SAFETY: the caller guarantees a readable slice.
    let key = unsafe { bytes(key, key_len) };
    guarded(|| curve::parse_strict(key).is_some())
}

/// A 32-byte BIP340 x-only key.
///
/// # Safety
/// `key` must point to `key_len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_xonly_pubkey_parse(key: *const u8, key_len: usize) -> u8 {
    // SAFETY: the caller guarantees a readable slice.
    let key = unsafe { bytes(key, key_len) };
    guarded(|| curve::parse_xonly(key))
}

/// A strict DER ECDSA signature, by libsecp256k1's parse rule.
///
/// # Safety
/// `sig` must point to `sig_len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_der_signature_parse(sig: *const u8, sig_len: usize) -> u8 {
    // SAFETY: the caller guarantees a readable slice.
    let sig = unsafe { bytes(sig, sig_len) };
    guarded(|| der::parse(sig))
}

/// The 33-byte compressed form of a key, hybrid 06/07 keys included, written to `out`.
///
/// # Safety
/// `key` must point to `key_len` readable bytes and `out` to 33 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_compress_pubkey(key: *const u8, key_len: usize, out: *mut u8) -> u8 {
    // SAFETY: the caller guarantees a readable slice.
    let key = unsafe { bytes(key, key_len) };
    // SAFETY: the caller guarantees 33 writable bytes.
    guarded(|| unsafe { emit(curve::compress(key), out) })
}

/// ECDSA verification of a 32-byte hash and a 64-byte r ‖ s signature against a strict key.
///
/// # Safety
/// Each pointer must point to its length's readable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_verify(
    hash: *const u8,
    hash_len: usize,
    sig: *const u8,
    sig_len: usize,
    key: *const u8,
    key_len: usize,
) -> u8 {
    // SAFETY: the caller guarantees readable slices.
    let (hash, sig, key) = unsafe { (bytes(hash, hash_len), bytes(sig, sig_len), bytes(key, key_len)) };
    guarded(|| curve::verify(hash, sig, key))
}

/// The compressed key that signed a 32-byte hash, from a 64-byte r ‖ s signature and recovery
/// id 0-3, written to `out`.
///
/// # Safety
/// `hash` and `sig` must point to their length's readable bytes and `out` to 33 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_recover(
    hash: *const u8,
    hash_len: usize,
    sig: *const u8,
    sig_len: usize,
    recid: u8,
    out: *mut u8,
) -> u8 {
    // SAFETY: the caller guarantees readable slices.
    let (hash, sig) = unsafe { (bytes(hash, hash_len), bytes(sig, sig_len)) };
    // SAFETY: the caller guarantees 33 writable bytes.
    guarded(|| unsafe { emit(curve::recover(hash, sig, recid), out) })
}

/// A 65-byte recoverable signature, r ‖ s (low-S) ‖ recovery id, written to `out`.
///
/// # Safety
/// `hash` and `secret` must point to their length's readable bytes and `out` to 65 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_secp_sign(
    hash: *const u8,
    hash_len: usize,
    secret: *const u8,
    secret_len: usize,
    out: *mut u8,
) -> u8 {
    // SAFETY: the caller guarantees readable slices.
    let (hash, secret) = unsafe { (bytes(hash, hash_len), bytes(secret, secret_len)) };
    // SAFETY: the caller guarantees 65 writable bytes.
    guarded(|| unsafe { emit(curve::sign(hash, secret), out) })
}
