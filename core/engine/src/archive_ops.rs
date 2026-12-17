//! Unpacking zip, RAR, 7z and tar archives with `bsdtar` (libarchive), which
//! ships with macOS. Works like Finder: one thing inside comes out as itself,
//! several things come out in a folder named after the archive.
//!
//! Safe by default: bsdtar refuses `..` and absolute paths, and files from a
//! downloaded archive keep the download's quarantine, so Gatekeeper still checks
//! any app inside. An archive that doesn't fit on the disk isn't unpacked.

use crate::{Error, Options, Outcome, cancel, limits, output};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// What `bsdtar -tv` says is inside.
#[derive(Debug, Default, PartialEq)]
pub(crate) struct Listing {
    /// Files (not folders).
    pub files: u32,
    /// Their total size once unpacked.
    pub bytes: u64,
    /// Names at the top level, sorted, folders ending in `/`;
    /// Mac clutter (`__MACOSX`, `._x`, `.DS_Store`) left out.
    pub top: Vec<String>,
}

/// libarchive asks for a password on the terminal when it meets an encrypted
/// entry. Handing it a fixed one instead makes it fail cleanly ("Incorrect passphrase").
const NO_PASSWORD: &str = "qc-no-password";

fn bsdtar() -> Result<PathBuf, Error> {
    let on_path = std::env::var_os("PATH")
        .map(|p| {
            std::env::split_paths(&p)
                .map(|d| d.join("bsdtar"))
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    std::iter::once(PathBuf::from("/usr/bin/bsdtar"))
        .chain(on_path)
        .find(|p| p.is_file())
        .ok_or(Error::MissingTool("bsdtar"))
}

/// Longest listing we read: well over a million files.
const MAX_LISTING: u64 = 200 << 20;

pub(crate) fn list(path: &Path) -> Result<Listing, Error> {
    let mut child = Command::new(bsdtar()?)
        // Fixed listing layout; names with other characters come out as \ooo escapes.
        .env("LC_ALL", "C")
        .args(["--passphrase", NO_PASSWORD, "-t", "-v", "-f"])
        .arg(path)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let errors = messages(child.stderr.take().expect("piped"));
    let mut text = Vec::new();
    let read = child
        .stdout
        .take()
        .expect("piped")
        .take(MAX_LISTING)
        .read_to_end(&mut text);
    let cut_off = text.len() as u64 == MAX_LISTING;
    if cut_off || read.is_err() {
        let _ = child.kill();
    }
    let status = child.wait()?;
    read?;
    if cut_off {
        return Err(Error::TooLarge("too many files in the archive".into()));
    }
    if !status.success() {
        return Err(failure(&errors.join().unwrap_or_default()));
    }
    Ok(parse_listing(&String::from_utf8_lossy(&text)))
}

/// Collects bsdtar's messages on a thread of its own, so a full pipe never blocks it.
/// Keeps the first part; an archive can cause a message for each of its files.
fn messages(mut stderr: std::process::ChildStderr) -> std::thread::JoinHandle<String> {
    std::thread::spawn(move || {
        let mut text = Vec::new();
        let _ = (&mut stderr).take(1 << 20).read_to_end(&mut text);
        let _ = std::io::copy(&mut stderr, &mut std::io::sink());
        String::from_utf8_lossy(&text).into_owned()
    })
}

/// Parses `ls -l`-style lines: mode, links, owner, group, size, 3 date fields, name.
pub(crate) fn parse_listing(text: &str) -> Listing {
    let mut listing = Listing::default();
    // Name → is a folder.
    let mut top = std::collections::BTreeMap::<String, bool>::new();
    for line in text.lines() {
        let mut rest = line;
        let mut fields = Vec::with_capacity(8);
        for _ in 0..8 {
            rest = rest.trim_start();
            let Some(end) = rest.find(char::is_whitespace) else {
                break;
            };
            fields.push(&rest[..end]);
            rest = &rest[end..];
        }
        let (Some(mode), Some(name)) = (fields.first(), rest.strip_prefix(' ')) else {
            continue;
        };
        if fields.len() < 8 {
            continue;
        }
        let name = match mode.chars().next() {
            Some('l') => name.split(" -> ").next().unwrap_or(name),
            _ => name.split(" link to ").next().unwrap_or(name),
        };
        let name = unescape(name);
        let path = name.trim_start_matches("./").trim_start_matches('/');
        let clutter = path.split('/').any(|part| part == "__MACOSX")
            || path
                .rsplit('/')
                .find(|p| !p.is_empty())
                .is_some_and(is_clutter);
        if !mode.starts_with('d') && !path.is_empty() && !path.ends_with('/') && !clutter {
            listing.files += 1;
            // An archive can claim any size: never wrap around to a small total.
            let size = fields[4].parse::<u64>().unwrap_or(0);
            listing.bytes = listing.bytes.saturating_add(size).min(i64::MAX as u64);
        }
        let mut parts = path.split('/').filter(|p| !p.is_empty());
        if let Some(first) = parts.next().filter(|f| !is_clutter(f)) {
            let is_dir = parts.next().is_some() || mode.starts_with('d');
            *top.entry(first.to_string()).or_default() |= is_dir;
        }
    }
    listing.top = top
        .into_iter()
        .map(|(name, dir)| if dir { name + "/" } else { name })
        .collect();
    listing
}

/// `caf\303\251` → `café`; `\\` → `\`.
fn unescape(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'\\'
            && i + 3 < b.len()
            && b[i + 1..i + 4].iter().all(|c| (b'0'..=b'7').contains(c))
        {
            out.push(((b[i + 1] - b'0') << 6) | ((b[i + 2] - b'0') << 3) | (b[i + 3] - b'0'));
            i += 4;
        } else if b[i] == b'\\' && b.get(i + 1) == Some(&b'\\') {
            out.push(b'\\');
            i += 2;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn is_clutter(name: &str) -> bool {
    name.is_empty()
        || name == "."
        || name == "__MACOSX"
        || name == ".DS_Store"
        || name.starts_with("._")
}

/// A readable error from bsdtar's messages.
fn failure(stderr: &str) -> Error {
    let lower = stderr.to_ascii_lowercase();
    if lower.contains("passphrase") || lower.contains("encrypt") {
        return Error::Locked;
    }
    if lower.contains("no space left") {
        return Error::NoSpace;
    }
    let lines: Vec<&str> = stderr
        .lines()
        .map(|l| l.trim().trim_start_matches("bsdtar: ").trim())
        .filter(|l| !l.is_empty() && !l.starts_with("Error exit delayed"))
        .collect();
    let start = lines.len().saturating_sub(2);
    Error::Archive(lines[start..].join(" "))
}

/// "Foto's.zip" → "Foto's", "backup.tar.gz" → "backup".
fn base_name(archive: &Path) -> String {
    let name = archive
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let lower = name.to_ascii_lowercase();
    let suffixes = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".tbz", ".txz", ".zip", ".rar", ".7z",
        ".tar",
    ];
    let stem = suffixes
        .iter()
        .find(|s| lower.ends_with(*s))
        .map(|s| &name[..name.len() - s.len()])
        .unwrap_or(&name);
    if stem.trim().is_empty() {
        "Archief".to_string()
    } else {
        stem.to_string()
    }
}

/// The hidden folder an archive is unpacked into first; removed again unless kept.
struct Staging {
    path: PathBuf,
    keep: bool,
}

impl Staging {
    fn new(path: PathBuf) -> Result<Staging, Error> {
        // Left over from a run that crashed: it is ours, and unfinished.
        if path.symlink_metadata().is_ok() {
            remove_tree(&path)?;
        }
        std::fs::create_dir(&path)?;
        cancel::track_file(&path);
        Ok(Staging { path, keep: false })
    }
}

impl Drop for Staging {
    fn drop(&mut self) {
        if !self.keep {
            let _ = remove_tree(&self.path);
        }
        cancel::untrack_file(&self.path);
    }
}

pub(crate) fn extract(
    input: &Path,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    let listing = list(input)?;
    if listing.top.is_empty() {
        return Err(Error::Archive("the archive is empty".into()));
    }
    let dest = match &opts.output {
        Some(dir) => {
            std::fs::create_dir_all(dir)?;
            dir.clone()
        }
        None => input.parent().unwrap_or(Path::new(".")).to_path_buf(),
    };
    limits::room_for(&dest, listing.bytes)?;
    let name = base_name(input);
    let mut staging = Staging::new(dest.join(format!(".qc-partial-{name}")))?;

    match opts.password.as_deref().filter(|p| !p.is_empty()) {
        Some(password) => unlock(input, password, &staging.path, listing.bytes, progress)?,
        None => run_bsdtar(input, &staging.path, listing.bytes, progress)?,
    }

    let _ = std::fs::remove_dir_all(staging.path.join("__MACOSX"));
    let mut top: Vec<PathBuf> = std::fs::read_dir(&staging.path)?
        .filter_map(Result::ok)
        .filter(|e| !is_clutter(&e.file_name().to_string_lossy()))
        .map(|e| e.path())
        .collect();
    if top.is_empty() {
        return Err(Error::Archive("the archive is empty".into()));
    }
    quarantine_like(input, &staging.path)?;

    let result = if top.len() == 1 {
        // One thing inside: it comes out as itself, not wrapped in an extra folder.
        let only = top.remove(0);
        let is_dir = only.symlink_metadata().map(|m| m.is_dir()).unwrap_or(false);
        let own = only
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or(name);
        let target = output::free_name(&dest, &own, is_dir);
        std::fs::rename(&only, &target)?;
        target
    } else {
        let target = output::free_name(&dest, &name, true);
        std::fs::rename(&staging.path, &target)?;
        staging.keep = true;
        target
    };
    progress(1.0);
    Ok(Outcome::file(result))
}

/// Unpacks into `into`, reporting progress by how much has been written so far.
fn run_bsdtar(
    input: &Path,
    into: &Path,
    total: u64,
    progress: &mut dyn FnMut(f64),
) -> Result<(), Error> {
    let mut child = Command::new(bsdtar()?)
        .args(["--passphrase", NO_PASSWORD, "-x", "-f"])
        .arg(input)
        .arg("-C")
        .arg(into)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()?;
    let pid = child.id();
    cancel::track_child(pid);
    let errors = messages(child.stderr.take().expect("piped"));

    let mut pause = Duration::from_millis(150);
    let status = loop {
        if let Some(status) = child.try_wait()? {
            break status;
        }
        std::thread::sleep(pause);
        if total > 0 {
            let started = Instant::now();
            let written = size_of(into);
            progress((written as f64 / total as f64).min(0.99));
            // Many small files make measuring slow: then measure less often.
            pause = Duration::from_millis(150).max(started.elapsed() * 4);
        }
    };
    cancel::untrack_child(pid);
    let errors = errors.join().unwrap_or_default();
    if !status.success() {
        return Err(failure(&errors));
    }
    Ok(())
}

/// Unpacks an encrypted zip with libarchive itself rather than bsdtar: bsdtar only
/// takes a password on its command line, which every user of the Mac can read (`ps`).
/// Only folders and plain files are written; links are skipped, and names with `..`
/// or a leading `/` are refused, so nothing lands outside `into`.
#[cfg(target_os = "macos")]
fn unlock(
    input: &Path,
    password: &str,
    into: &Path,
    total: u64,
    progress: &mut dyn FnMut(f64),
) -> Result<(), Error> {
    use std::ffi::{CStr, CString, c_char, c_int, c_void};
    use std::io::Write;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::PermissionsExt;

    #[repr(C)]
    struct Archive(c_void);
    #[repr(C)]
    struct Entry(c_void);
    #[link(name = "archive")]
    unsafe extern "C" {
        fn archive_read_new() -> *mut Archive;
        fn archive_read_support_filter_all(a: *mut Archive) -> c_int;
        fn archive_read_support_format_all(a: *mut Archive) -> c_int;
        fn archive_read_add_passphrase(a: *mut Archive, p: *const c_char) -> c_int;
        fn archive_read_open_filename(a: *mut Archive, f: *const c_char, block: usize) -> c_int;
        fn archive_read_next_header(a: *mut Archive, e: *mut *mut Entry) -> c_int;
        fn archive_read_data(a: *mut Archive, buf: *mut c_void, len: usize) -> isize;
        fn archive_read_free(a: *mut Archive) -> c_int;
        fn archive_error_string(a: *mut Archive) -> *const c_char;
        fn archive_entry_pathname(e: *mut Entry) -> *const c_char;
        fn archive_entry_filetype(e: *mut Entry) -> u32;
        fn archive_entry_perm(e: *mut Entry) -> u32;
    }
    const OK: c_int = 0;
    const EOF: c_int = 1;
    const WARN: c_int = -20;
    const IS_FILE: u32 = 0o100000;
    const IS_DIR: u32 = 0o040000;

    struct Reader(*mut Archive);
    impl Drop for Reader {
        fn drop(&mut self) {
            // SAFETY: created by archive_read_new, freed once.
            unsafe { archive_read_free(self.0) };
        }
    }
    let error = |a: *mut Archive| -> Error {
        // SAFETY: a live archive; the message is copied before the archive is freed.
        let msg = unsafe {
            let p = archive_error_string(a);
            if p.is_null() {
                String::new()
            } else {
                CStr::from_ptr(p).to_string_lossy().into_owned()
            }
        };
        if msg.to_ascii_lowercase().contains("passphrase") {
            Error::WrongPassword
        } else {
            Error::Archive(msg)
        }
    };

    let file = CString::new(input.as_os_str().as_bytes())
        .map_err(|_| Error::Archive("bad file name".into()))?;
    let password =
        CString::new(password).map_err(|_| Error::InvalidOption("bad password".into()))?;
    // SAFETY: plain libarchive calls on a reader we own; strings outlive the calls.
    let reader = Reader(unsafe { archive_read_new() });
    unsafe {
        archive_read_support_filter_all(reader.0);
        archive_read_support_format_all(reader.0);
        archive_read_add_passphrase(reader.0, password.as_ptr());
        if archive_read_open_filename(reader.0, file.as_ptr(), 1 << 16) != OK {
            return Err(error(reader.0));
        }
    }

    let mut written = 0u64;
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let mut entry: *mut Entry = std::ptr::null_mut();
        // SAFETY: as above; `entry` stays valid until the next header is read.
        let status = unsafe { archive_read_next_header(reader.0, &mut entry) };
        if status == EOF {
            break;
        }
        if status != OK && status != WARN {
            return Err(error(reader.0));
        }
        let (name, kind, perm) = unsafe {
            let p = archive_entry_pathname(entry);
            let name = if p.is_null() {
                Vec::new()
            } else {
                CStr::from_ptr(p).to_bytes().to_vec()
            };
            (
                name,
                archive_entry_filetype(entry),
                archive_entry_perm(entry),
            )
        };
        let name = String::from_utf8_lossy(&name).into_owned();
        let parts: Vec<&str> = name
            .split('/')
            .filter(|p| !p.is_empty() && *p != ".")
            .collect();
        if parts.is_empty() || parts.contains(&"..") {
            if parts.contains(&"..") {
                return Err(Error::Archive(format!("{name}: path contains '..'")));
            }
            continue;
        }
        let target = parts
            .iter()
            .fold(into.to_path_buf(), |p, part| p.join(part));
        match kind {
            IS_DIR => std::fs::create_dir_all(&target)?,
            IS_FILE => {
                if let Some(parent) = target.parent() {
                    std::fs::create_dir_all(parent)?;
                }
                let mut out = std::fs::File::create(&target)?;
                loop {
                    // SAFETY: `buf` is valid for its length.
                    let n =
                        unsafe { archive_read_data(reader.0, buf.as_mut_ptr().cast(), buf.len()) };
                    if n < 0 {
                        return Err(error(reader.0));
                    }
                    if n == 0 {
                        break;
                    }
                    out.write_all(&buf[..n as usize])?;
                    written += n as u64;
                    if total > 0 {
                        progress((written as f64 / total as f64).min(0.99));
                    }
                }
                // Keep "can run" bits, nothing else unusual.
                let mode = 0o644 | (perm & 0o111);
                std::fs::set_permissions(&target, std::fs::Permissions::from_mode(mode))?;
            }
            _ => {} // links and devices: skipped
        }
    }
    Ok(())
}

#[cfg(not(target_os = "macos"))]
fn unlock(
    _input: &Path,
    _password: &str,
    _into: &Path,
    _total: u64,
    _progress: &mut dyn FnMut(f64),
) -> Result<(), Error> {
    Err(Error::Locked)
}

/// Bytes in all files below `path` (links not followed).
pub(crate) fn size_of(path: &Path) -> u64 {
    let mut total = 0;
    walk(path, &mut |_, meta| {
        if meta.is_file() {
            total += meta.len();
        }
    });
    total
}

fn walk(path: &Path, f: &mut dyn FnMut(&Path, &std::fs::Metadata)) {
    let Ok(meta) = path.symlink_metadata() else {
        return;
    };
    f(path, &meta);
    if meta.is_dir()
        && let Ok(entries) = std::fs::read_dir(path)
    {
        for entry in entries.flatten() {
            walk(&entry.path(), f);
        }
    }
}

/// Gives everything below `root` the quarantine mark of `source`, if it has one
/// (as Archive Utility does), so an app from a downloaded zip is still checked.
///
/// An archive can bring files along that refuse the mark: read-only, locked, or with
/// an access rule against it. Those are opened up first. A file that still can't be
/// marked is an error: nothing from a download may come out looking like the user's own.
#[cfg(target_os = "macos")]
fn quarantine_like(source: &Path, root: &Path) -> Result<(), Error> {
    let name = c"com.apple.quarantine";
    let src = c_path(source)?;
    let mut value = vec![0u8; 4096];
    // SAFETY: valid C strings and a buffer of the stated length.
    let n = unsafe {
        libc::getxattr(
            src.as_ptr(),
            name.as_ptr(),
            value.as_mut_ptr().cast(),
            value.len(),
            0,
            0,
        )
    };
    if n < 0 {
        let e = std::io::Error::last_os_error();
        return match e.raw_os_error() {
            // Not a download, or a disk that doesn't know such marks.
            Some(libc::ENOATTR | libc::ENOTSUP) => Ok(()),
            _ => Err(e.into()),
        };
    }
    value.truncate(n as usize);

    let mark = |path: &Path| -> std::io::Result<()> {
        let p = c_path(path)?;
        // SAFETY: as above; XATTR_NOFOLLOW marks a link itself, never what it points to.
        let done = unsafe {
            libc::setxattr(
                p.as_ptr(),
                name.as_ptr(),
                value.as_ptr().cast(),
                value.len(),
                0,
                libc::XATTR_NOFOLLOW,
            )
        };
        match std::io::Error::last_os_error() {
            e if done != 0 && e.raw_os_error() != Some(libc::ENOTSUP) => Err(e),
            _ => Ok(()),
        }
    };
    each_opened_up(root, &mut |path, meta| {
        let kind = meta.file_type();
        match mark(path) {
            // Links, pipes and such can't be opened as an app; what a link points to is
            // marked itself, or wasn't in the archive.
            Err(e) if kind.is_file() || kind.is_dir() => Err(e),
            _ => Ok(()),
        }
    })
    .map_err(|e| Error::Archive(format!("could not mark it as downloaded: {e}")))
}

#[cfg(not(target_os = "macos"))]
fn quarantine_like(_source: &Path, _root: &Path) -> Result<(), Error> {
    Ok(())
}

fn c_path(path: &Path) -> std::io::Result<std::ffi::CString> {
    use std::os::unix::ffi::OsStrExt;
    Ok(std::ffi::CString::new(path.as_os_str().as_bytes())?)
}

/// Calls `f` for `path` and everything below it (links not followed), each made
/// changeable first. Files get their own permissions back afterwards; folders stay
/// open to their owner, or they couldn't be moved or thrown away.
fn each_opened_up(
    path: &Path,
    f: &mut dyn FnMut(&Path, &std::fs::Metadata) -> std::io::Result<()>,
) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    let meta = path.symlink_metadata()?;
    let (is_file, is_dir) = (meta.is_file(), meta.is_dir());
    if !is_file && !is_dir {
        return f(path, &meta);
    }
    unprotect(path, &meta)?;
    let mode = meta.permissions().mode() & 0o7777;
    let open = mode | if is_dir { 0o700 } else { 0o600 };
    let set = |mode| std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode));
    if open != mode {
        set(open)?;
    }
    f(path, &meta)?;
    if is_dir {
        for entry in std::fs::read_dir(path)? {
            each_opened_up(&entry?.path(), f)?;
        }
    } else if open != mode {
        set(mode)?;
    }
    Ok(())
}

/// Takes off the "locked" flags and access rules (ACL) of a file or folder of ours.
#[cfg(target_os = "macos")]
fn unprotect(path: &Path, meta: &std::fs::Metadata) -> std::io::Result<()> {
    use std::ffi::{c_char, c_int, c_void};
    use std::os::darwin::fs::MetadataExt;
    unsafe extern "C" {
        fn acl_init(count: c_int) -> *mut c_void;
        fn acl_set_file(path: *const c_char, kind: c_int, acl: *mut c_void) -> c_int;
        fn acl_free(acl: *mut c_void) -> c_int;
    }
    const ACL_TYPE_EXTENDED: c_int = 0x100;

    let p = c_path(path)?;
    let check = |status: c_int| match std::io::Error::last_os_error() {
        e if status != 0 && e.raw_os_error() != Some(libc::ENOTSUP) => Err(e),
        _ => Ok(()),
    };
    // SAFETY: a valid C string; the (empty) list is freed once, after its last use.
    unsafe {
        let locked = libc::UF_IMMUTABLE | libc::UF_APPEND;
        if meta.st_flags() & locked != 0 {
            check(libc::chflags(p.as_ptr(), meta.st_flags() & !locked))?;
        }
        let none = acl_init(0);
        let status = acl_set_file(p.as_ptr(), ACL_TYPE_EXTENDED, none);
        let result = check(status);
        acl_free(none);
        result
    }
}

#[cfg(not(target_os = "macos"))]
fn unprotect(_path: &Path, _meta: &std::fs::Metadata) -> std::io::Result<()> {
    Ok(())
}

/// Removes an unpacked folder, also when the archive locked things in it.
pub(crate) fn remove_tree(path: &Path) -> std::io::Result<()> {
    std::fs::remove_dir_all(path).or_else(|_| {
        let _ = each_opened_up(path, &mut |_, _| Ok(()));
        std::fs::remove_dir_all(path)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_listings() {
        let text = "\
drwxr-xr-x  0 501    0           0 Dec 12 12:56 Map met spaties/
-rw-r--r--  0 501    0           6 Dec 12 12:56 Map met spaties/caf\\303\\251.txt
-rw-r--r--  0 0      0      300000 Apr 12  2025 ./los.bin
lrwxr-xr-x  0 0      0           0 Apr 12  2025 link -> los.bin
-rw-r--r--  0 0      0         100 Apr 12  2025 __MACOSX/._los.bin
";
        let l = parse_listing(text);
        assert_eq!(l.files, 3);
        assert_eq!(l.bytes, 300006);
        assert_eq!(l.top, ["Map met spaties/", "link", "los.bin"]);
        assert_eq!(unescape("caf\\303\\251"), "café");
    }

    #[test]
    fn names_after_the_archive() {
        assert_eq!(base_name(Path::new("/x/Foto's.zip")), "Foto's");
        assert_eq!(base_name(Path::new("/x/backup.TAR.GZ")), "backup");
        assert_eq!(base_name(Path::new("/x/v1.2.7z")), "v1.2");
        assert_eq!(base_name(Path::new("/x/.zip")), "Archief");
    }

    #[test]
    fn claimed_sizes_never_wrap_around() {
        let line = "-rw-r--r--  0 0      0      9223372036854775807 Jan  1  2026 a.bin\n";
        assert_eq!(parse_listing(&line.repeat(3)).bytes, i64::MAX as u64);
    }
}
