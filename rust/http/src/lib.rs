// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! The C entry points `packages/http-rust/lean_ffi.c` calls. Each takes plain byte slices and
//! integers, never a Lean object, and catches any panic so none unwinds into C.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::{ptr, slice};

mod http;
mod ordinary_file;
mod private_file;

/// A borrowed byte slice; `ptr` may be null when `len` is zero.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LckBytes {
    pub ptr: *const u8,
    pub len: usize,
}

impl LckBytes {
    /// # Safety
    /// `ptr` must point to `len` readable bytes that outlive the returned slice.
    unsafe fn as_slice<'a>(self) -> &'a [u8] {
        if self.len == 0 {
            &[]
        } else {
            // SAFETY: the caller guarantees `len` readable bytes at `ptr`.
            unsafe { slice::from_raw_parts(self.ptr, self.len) }
        }
    }
}

/// The arguments of one request, as `lean_ffi.c` lays them out.
#[repr(C)]
pub struct LckHttpRequest {
    pub url: LckBytes,
    /// Each header as its name, a NUL byte, its value and a NUL byte.
    pub headers: LckBytes,
    pub body: LckBytes,
    pub user: LckBytes,
    pub password: LckBytes,
    pub ca_fallback: LckBytes,
    pub limit: usize,
    pub connect_ms: u32,
    pub total_ms: u32,
    pub post: u8,
    pub auth: u8,
    pub has_fallback: u8,
}

/// The result of one request. `head` and `body` are owned by Rust until
/// `lck_rs_http_response_free`.
#[repr(C)]
pub struct LckHttpResponse {
    pub head: *mut u8,
    pub head_len: usize,
    pub body: *mut u8,
    pub body_len: usize,
    pub status: u32,
    pub code: u32,
}

fn into_raw(bytes: Vec<u8>) -> (*mut u8, usize) {
    let boxed = bytes.into_boxed_slice();
    let len = boxed.len();
    (Box::into_raw(boxed).cast::<u8>(), len)
}

/// # Safety
/// `ptr` and `len` must come from `into_raw`, and be freed once.
unsafe fn free_raw(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        // SAFETY: `into_raw` produced this pointer from a boxed slice of `len` bytes.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}

/// The versions of ureq, rustls and ring, as static text. Performs no I/O.
#[no_mangle]
pub extern "C" fn lck_rs_http_version() -> LckBytes {
    let text = env!("LCK_HTTP_VERSION");
    LckBytes { ptr: text.as_ptr(), len: text.len() }
}

/// Performs one request and fills `out`, which the caller frees with `lck_rs_http_response_free`.
///
/// # Safety
/// `request` must point to a valid `LckHttpRequest` whose slices stay readable for the call, and
/// `out` to writable memory for one `LckHttpResponse`.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_http_perform(request: *const LckHttpRequest, out: *mut LckHttpResponse) {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller guarantees a valid request and readable slices.
        let r = unsafe { &*request };
        let input = unsafe {
            http::Input {
                url: r.url.as_slice(),
                headers: r.headers.as_slice(),
                body: r.body.as_slice(),
                post: r.post != 0,
                auth: (r.auth != 0).then(|| (r.user.as_slice(), r.password.as_slice())),
                ca_fallback: (r.has_fallback != 0).then(|| r.ca_fallback.as_slice()),
                limit: r.limit,
                connect_ms: r.connect_ms,
                total_ms: r.total_ms,
            }
        };
        http::perform(&input)
    }))
    .unwrap_or_else(|_| http::Outcome::failed(http::code::INTERNAL));
    let (head, head_len) = into_raw(outcome.head);
    let (body, body_len) = into_raw(outcome.body);
    // SAFETY: the caller guarantees `out` is writable.
    unsafe {
        out.write(LckHttpResponse { head, head_len, body, body_len, status: outcome.status, code: outcome.code });
    }
}

/// Frees the buffers of a response filled by `lck_rs_http_perform`, once.
///
/// # Safety
/// `response` must point to a response filled by `lck_rs_http_perform` and not yet freed.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_http_response_free(response: *mut LckHttpResponse) {
    // SAFETY: the caller passes a filled, unfreed response.
    let r = unsafe { &mut *response };
    unsafe {
        free_raw(r.head, r.head_len);
        free_raw(r.body, r.body_len);
    }
    r.head = ptr::null_mut();
    r.body = ptr::null_mut();
    r.head_len = 0;
    r.body_len = 0;
}

/// Creates `path` with mode 0600 and writes `content` to it. Returns 0, or an errno value.
///
/// # Safety
/// Both slices must be readable for the call.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_private_file_write(path: LckBytes, content: LckBytes) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller guarantees readable slices.
        let (path, content) = unsafe { (path.as_slice(), content.as_slice()) };
        private_file::write(path, content)
    }))
    .unwrap_or(libc::EIO)
}

/// Publishes a price cache entry. Returns zero on success.
///
/// # Safety
/// Both slices must be readable for the call.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_cache_file_write(path: LckBytes, content: LckBytes) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller guarantees readable slices.
        let (path, content) = unsafe { (path.as_slice(), content.as_slice()) };
        ordinary_file::write_cache(path, content)
            .map_or_else(|error| error.raw_os_error().unwrap_or(libc::EIO), |()| 0)
    }))
    .unwrap_or(libc::EIO)
}

/// Writes ordinary output. `inputs` holds the paths the command read, separated by NUL bytes. A file
/// created for a `secret` has mode 0600.
/// Returns 0, -1 when the output file is one of them and stays as it is, or an errno value.
///
/// # Safety
/// All slices must be readable for the call.
#[no_mangle]
pub unsafe extern "C" fn lck_rs_ordinary_file_write(
    path: LckBytes,
    content: LckBytes,
    inputs: LckBytes,
    secret: bool,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller guarantees readable slices.
        let (path, content, inputs) =
            unsafe { (path.as_slice(), content.as_slice(), inputs.as_slice()) };
        ordinary_file::write(path, content, inputs, secret)
            .map_or_else(|error| error.raw_os_error().unwrap_or(libc::EIO), |()| 0)
    }))
    .unwrap_or(libc::EIO)
}
