// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

use std::ffi::{CString, OsStr};
use std::fs::{self, File, Metadata, OpenOptions, ReadDir};
use std::io::{self, Write};
use std::mem::ManuallyDrop;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::io::{AsRawFd, FromRawFd, IntoRawFd, RawFd};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

const PROC_FDS: &str = "/proc/self/fd";
const TEMP_ATTEMPTS: usize = 128;
/// The error number, unused by the system, of an output that is a file the command read.
const OUTPUT_IS_INPUT: i32 = -1;
static NEXT_TEMP: AtomicU64 = AtomicU64::new(0);

/// Opens for writing; `mode`, less the umask, is for a file that the call creates.
fn output(mode: u32) -> OpenOptions {
    let mut options = OpenOptions::new();
    options.write(true).mode(mode);
    options
}

fn close(file: File) -> io::Result<()> {
    // SAFETY: close consumes this descriptor. Linux releases it even on error.
    if unsafe { libc::close(file.into_raw_fd()) } == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

fn direct(mut file: File, content: &[u8], truncate: bool) -> io::Result<()> {
    if truncate {
        file.set_len(0)?;
    }
    file.write_all(content)?;
    close(file)
}

fn same_file(a: &Metadata, b: &Metadata) -> bool {
    a.dev() == b.dev() && a.ino() == b.ino()
}

/// Whether the regular file `old` is one of the command's `inputs`: paths separated by NUL bytes.
/// Links are followed. `/dev/stdin` also stands for descriptor 0, since a container may lack that path
/// or point it elsewhere. A path that leads nowhere now names no file that could be lost.
fn is_input(old: &Metadata, inputs: &[u8]) -> bool {
    let same = |input: io::Result<Metadata>| input.is_ok_and(|input| same_file(old, &input));
    inputs.split(|byte| *byte == 0).any(|path| {
        same(Path::new(OsStr::from_bytes(path)).metadata())
            || path == b"/dev/stdin" && same(stdin_metadata())
    })
}

fn stdin_metadata() -> io::Result<Metadata> {
    // SAFETY: the descriptor is only borrowed; ManuallyDrop keeps it open.
    let stdin = ManuallyDrop::new(unsafe { File::from_raw_fd(libc::STDIN_FILENO) });
    stdin.metadata()
}

fn fd_path(fd: RawFd) -> PathBuf {
    Path::new(PROC_FDS).join(fd.to_string())
}

/// Whether a failed rename here surely leaves the old file in place, and `has_access_acl` sees every
/// access control list. Network and FUSE file systems promise neither.
fn replaces_safely(file: &File) -> io::Result<bool> {
    // SAFETY: statfs is plain data, for which zero is a valid value.
    let mut info: libc::statfs = unsafe { std::mem::zeroed() };
    // SAFETY: the descriptor is live and info is writable for the call.
    if unsafe { libc::fstatfs(file.as_raw_fd(), &mut info) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(matches!(
        info.f_type as u64,
        0xEF53 // ext2, ext3 and ext4
            | 0x5846_5342 // XFS
            | 0x9123_683E // Btrfs
            | 0xF2F5_2010 // F2FS
            | 0xCA45_1A4E // bcachefs
            | 0x2FC1_2FC1 // ZFS
            | 0x0102_1994 // tmpfs
            | 0x794C_7630 // overlayfs
    ))
}

fn writable(fd: RawFd) -> bool {
    // SAFETY: F_GETFL reads only the descriptor's flags.
    let flags = unsafe { libc::fcntl(fd, libc::F_GETFL) };
    flags >= 0 && flags & libc::O_ACCMODE != libc::O_RDONLY
}

fn other_open_file(
    path: &Path,
    file: &File,
    old: &Metadata,
    fds: ReadDir,
) -> io::Result<Option<RawFd>> {
    // Paths are compared by component, so `/dev/./stderr` counts too.
    let named = if ["/dev/stderr", "/dev/fd/2", "/proc/self/fd/2"]
        .iter()
        .any(|name| path == Path::new(name))
    {
        libc::STDERR_FILENO
    } else {
        libc::STDOUT_FILENO
    };
    let (mut stream, mut other) = (None, None);
    for entry in fds {
        let entry = entry?;
        let Some(fd) = entry
            .file_name()
            .to_str()
            .and_then(|name| name.parse::<RawFd>().ok())
        else {
            continue;
        };
        if fd == file.as_raw_fd() {
            continue;
        }
        match entry.path().metadata() {
            Ok(metadata) if same_file(old, &metadata) => {
                // Preserve the shared offset when the shell redirected a standard stream. The two
                // may have different offsets, so take the one that the path names.
                if matches!(fd, libc::STDOUT_FILENO | libc::STDERR_FILENO) && writable(fd) {
                    if stream.is_none() || fd == named {
                        stream = Some(fd);
                    }
                } else {
                    other = Some(fd);
                }
            }
            Ok(_) => {}
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => return Err(e),
        }
    }
    Ok(stream.or(other))
}

fn direct_open_file(file: File, fd: RawFd, content: &[u8]) -> io::Result<()> {
    if matches!(fd, libc::STDOUT_FILENO | libc::STDERR_FILENO) {
        // SAFETY: fcntl borrows fd and returns a new, owned fd on success.
        let shared = unsafe { libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 3) };
        if shared < 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: shared is a new fd. Recheck the inode in case fd was reused.
        let stream = unsafe { File::from_raw_fd(shared) };
        if writable(shared) && same_file(&file.metadata()?, &stream.metadata()?) {
            return direct(stream, content, false);
        }
    }
    direct(file, content, true)
}

fn has_access_acl(file: &File) -> io::Result<bool> {
    // SAFETY: the name is NUL-terminated and a zero-length buffer asks only for the size.
    let size = unsafe {
        libc::fgetxattr(
            file.as_raw_fd(),
            c"system.posix_acl_access".as_ptr(),
            std::ptr::null_mut(),
            0,
        )
    };
    if size >= 0 {
        return Ok(true);
    }
    let error = io::Error::last_os_error();
    match error.raw_os_error() {
        Some(libc::ENODATA | libc::EOPNOTSUPP) => Ok(false),
        _ => Err(error),
    }
}

struct Temporary {
    path: PathBuf,
    inode: (u64, u64),
}

impl Temporary {
    fn create(parent: &Path, target: &Path, mode: u32) -> io::Result<(Self, File)> {
        for _ in 0..TEMP_ATTEMPTS {
            let n = NEXT_TEMP.fetch_add(1, Ordering::Relaxed);
            let path = parent.join(format!(".cyberkrill-{}-{n}.tmp", std::process::id()));
            if path == target {
                continue;
            }
            match output(mode).create_new(true).open(&path) {
                Ok(file) => {
                    let metadata = file.metadata()?;
                    let temp = Self { path, inode: (metadata.dev(), metadata.ino()) };
                    return Ok((temp, file));
                }
                Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
                Err(error) => return Err(error),
            }
        }
        Err(io::Error::from_raw_os_error(libc::EEXIST))
    }

    fn owns_name(&self) -> io::Result<bool> {
        let current = self.path.symlink_metadata()?;
        Ok(self.inode == (current.dev(), current.ino()))
    }
}

impl Drop for Temporary {
    fn drop(&mut self) {
        if self.owns_name().unwrap_or(false) {
            let _ = fs::remove_file(&self.path);
        }
    }
}

/// A cache entry always replaces the destination in one step. Never fall back to a direct write.
pub fn write_cache(path: &[u8], content: &[u8]) -> io::Result<()> {
    let target = Path::new(OsStr::from_bytes(path));
    let parent = target.parent().ok_or_else(changed)?;
    let (temp, mut file) = Temporary::create(parent, target, 0o666)?;
    file.write_all(content)?;
    file.sync_all()?;
    close(file)?;
    if !temp.owns_name()? {
        return Err(changed());
    }
    fs::rename(&temp.path, target)
}

fn cannot_create(error: &io::Error) -> bool {
    matches!(
        error.raw_os_error(),
        Some(libc::EACCES | libc::EPERM | libc::EROFS)
    )
}

fn cannot_rename(error: &io::Error) -> bool {
    matches!(
        error.raw_os_error(),
        Some(libc::EBUSY | libc::EXDEV | libc::EPERM | libc::EACCES)
    )
}

fn keep_owner(file: &File, old: &Metadata) -> io::Result<bool> {
    let new = file.metadata()?;
    if new.uid() == old.uid() && new.gid() == old.gid() {
        return Ok(true);
    }
    // SAFETY: fchown borrows the live descriptor.
    if unsafe { libc::fchown(file.as_raw_fd(), old.uid(), old.gid()) } == 0 {
        return Ok(true);
    }
    let err = io::Error::last_os_error();
    match err.raw_os_error() {
        Some(libc::EPERM | libc::EACCES | libc::EINVAL) => Ok(false),
        _ => Err(err),
    }
}

fn rename_new(source: &Path, target: &Path) -> io::Result<()> {
    let source = CString::new(source.as_os_str().as_bytes())?;
    let target = CString::new(target.as_os_str().as_bytes())?;
    // SAFETY: both arguments are live C strings. A newly arrived file must never be replaced.
    let result = unsafe {
        libc::syscall(
            libc::SYS_renameat2,
            libc::AT_FDCWD,
            source.as_ptr(),
            libc::AT_FDCWD,
            target.as_ptr(),
            libc::RENAME_NOREPLACE,
        )
    };
    if result == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

fn changed() -> io::Error {
    io::Error::from_raw_os_error(libc::ESTALE)
}

/// Returns false if the caller needs to write directly. `mode` is for a new file, from its first byte on.
fn replace(
    path: &Path,
    content: &[u8],
    old: Option<&Metadata>,
    replaceable: bool,
    mode: u32,
) -> io::Result<bool> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let name = path.file_name().ok_or_else(changed)?;
    // Anchor the temporary file and rename to the same directory, even if it is moved.
    let directory = match OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_PATH | libc::O_DIRECTORY)
        .open(parent)
    {
        Ok(dir) => dir,
        Err(error) if cannot_create(&error) => return Ok(false),
        Err(error) => return Err(error),
    };
    if !replaces_safely(&directory)? {
        return Ok(false);
    }
    let parent = fd_path(directory.as_raw_fd());
    let target = parent.join(name);
    // The descriptor can write even with mode 000. A write-only target, or a target
    // owned by another user, must not expose any contents while ownership is set.
    let (temp, mut file) =
        match Temporary::create(&parent, &target, if old.is_some() { 0 } else { mode }) {
            Ok(pair) => pair,
            Err(error) if cannot_create(&error) => return Ok(false),
            Err(error) => return Err(error),
        };
    file.write_all(content)?;
    let mut publish = replaceable && !has_access_acl(&file)?;
    if let Some(old) = old {
        publish = publish && keep_owner(&file, old)?;
        if publish {
            file.set_permissions(fs::Permissions::from_mode(old.mode() & 0o777))?;
        }
    }
    file.sync_all()?;
    close(file)?;
    if !temp.owns_name()? {
        return Err(changed());
    }
    if !publish {
        return Ok(false);
    }
    let renamed = if let Some(old) = old {
        let current = target.symlink_metadata()?;
        if !same_file(old, &current)
            || (old.mode(), old.uid(), old.gid(), old.nlink())
                != (
                    current.mode(),
                    current.uid(),
                    current.gid(),
                    current.nlink(),
                )
        {
            return Err(changed());
        }
        fs::rename(&temp.path, target)
    } else {
        rename_new(&temp.path, &target)
    };
    match renamed {
        Ok(()) => Ok(true),
        Err(error) if cannot_rename(&error) => Ok(false),
        // Older ZFS has no exclusive rename. Creating the new file directly is exclusive too.
        Err(error)
            if old.is_none()
                && matches!(error.raw_os_error(), Some(libc::EINVAL | libc::ENOSYS)) =>
        {
            Ok(false)
        }
        Err(error) => Err(error),
    }
}

fn proc_fds() -> io::Result<Option<ReadDir>> {
    match fs::read_dir(PROC_FDS) {
        Ok(fds) => Ok(Some(fds)),
        Err(error)
            if matches!(
                error.kind(),
                io::ErrorKind::NotFound
                    | io::ErrorKind::PermissionDenied
                    | io::ErrorKind::NotADirectory
            ) =>
        {
            Ok(None)
        }
        Err(error) => Err(error),
    }
}

fn existing(path: &Path, file: File, content: &[u8], inputs: &[u8]) -> io::Result<()> {
    let old = file.metadata()?;
    if !old.is_file() {
        return direct(file, content, false);
    }
    if is_input(&old, inputs) {
        return Err(io::Error::from_raw_os_error(OUTPUT_IS_INPUT));
    }
    let Some(fds) = proc_fds()? else {
        return direct(file, content, true);
    };
    if let Some(fd) = other_open_file(path, &file, &old, fds)? {
        return direct_open_file(file, fd, content);
    }
    if !replaces_safely(&file)? {
        return direct(file, content, true);
    }
    // Find write and sync failures before truncating a file that must stay in place.
    let replaceable = old.nlink() <= 1 && !has_access_acl(&file)?;
    let target = fs::read_link(fd_path(file.as_raw_fd()))?;
    if !same_file(&old, &target.symlink_metadata()?) {
        return Err(changed());
    }
    if replace(&target, content, Some(&old), replaceable, 0)? {
        Ok(())
    } else {
        direct(file, content, true)
    }
}

/// Writes `content` to `path`, unless that is a regular file among `inputs` (see `is_input`). A new file
/// for a `secret` is its owner's alone; a file that exists keeps its mode.
pub fn write(path: &[u8], content: &[u8], inputs: &[u8], secret: bool) -> io::Result<()> {
    let mode = if secret { 0o600 } else { 0o666 };
    if path.contains(&0) {
        return Err(io::Error::from_raw_os_error(libc::EINVAL));
    }
    let path = Path::new(OsStr::from_bytes(path));
    match path.metadata() {
        // Only with O_CREAT does Linux refuse another user's file or pipe in a shared folder like /tmp.
        Ok(old) => {
            let file = match output(mode).create(true).truncate(false).open(path) {
                Ok(file) => file,
                // A read-only input, such as a signing key, deserves its own error too.
                Err(_) if old.is_file() && is_input(&old, inputs) => {
                    return Err(io::Error::from_raw_os_error(OUTPUT_IS_INPUT))
                }
                Err(error) => return Err(error),
            };
            return existing(path, file, content, inputs);
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    match path.symlink_metadata() {
        Ok(info) if info.is_symlink() => {
            let file = output(mode).create(true).truncate(false).open(path)?;
            // Protect data if the target appeared after the first open.
            if file.metadata()?.len() != 0 {
                return existing(path, file, content, inputs);
            }
            return direct(file, content, false);
        }
        Ok(_) => return Err(changed()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    // Path::file_name strips trailing separators and dots. They cannot name a new file.
    let leaf = path
        .as_os_str()
        .as_bytes()
        .rsplit(|byte| *byte == b'/')
        .next();
    if matches!(leaf, Some(b"" | b"." | b"..")) {
        return Err(io::Error::from_raw_os_error(libc::ENOENT));
    }
    if proc_fds()?.is_some() && replace(path, content, None, true, mode)? {
        return Ok(());
    }
    direct(output(mode).create_new(true).open(path)?, content, false)
}
