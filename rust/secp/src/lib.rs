// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! The C entry points `packages/secp256k1/link_shim.c` calls. Each takes plain pointer and length
//! pairs, never a Lean object, checks every length itself, and catches any panic so none unwinds
//! into C. A result of 1 means accepted (and `out` filled), 0 refused. Nothing here keeps state.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

mod curve;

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
