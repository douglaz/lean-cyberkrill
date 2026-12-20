// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! The app's private-file writer: a new file, mode 0600. It never opens an existing destination
//! leaf or follows a symbolic link at the final path component (`O_NOFOLLOW`); directory
//! components before it are resolved as usual. Every byte is written, synced and closed before
//! success is reported.

use std::ffi::OsStr;
use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::io::IntoRawFd;

fn errno(error: &io::Error) -> i32 {
    error.raw_os_error().unwrap_or(libc::EIO)
}

/// Returns 0, or the errno value of the step that failed.
pub fn write(path: &[u8], content: &[u8]) -> i32 {
    if path.contains(&0) {
        return libc::EINVAL;
    }
    let path = OsStr::from_bytes(path);
    // O_CREAT | O_EXCL refuses an existing file and a dangling symbolic link; O_NOFOLLOW makes the
    // refusal of a link explicit. The mode applies at creation, with no later chmod.
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW | libc::O_CLOEXEC)
        .open(path);
    let mut file = match file {
        Ok(file) => file,
        Err(error) => {
            let code = errno(&error);
            // Linux also gives EISDIR for a missing path that ends in a slash. The metadata only
            // classifies an open that has already failed; it permits no write.
            return if code == libc::EISDIR && fs::symlink_metadata(path).is_ok() { libc::EEXIST } else { code };
        }
    };
    // write_all retries on EINTR; a write of zero bytes becomes an error without an errno.
    let mut result = file.write_all(content).and_then(|()| file.sync_all()).map_err(|e| errno(&e));
    // Dropping a File ignores the result of close, so close it here. On Linux a failed close still
    // releases the descriptor; it is not retried.
    let fd = file.into_raw_fd();
    // SAFETY: `fd` is owned here and closed exactly once.
    if unsafe { libc::close(fd) } != 0 && result.is_ok() {
        result = Err(errno(&io::Error::last_os_error()));
    }
    result.err().unwrap_or(0)
}
