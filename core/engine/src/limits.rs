//! Limits against files made to overwhelm the Mac ("bombs"): a zip of a few MB that
//! unpacks to terabytes, a tiny picture or PDF that needs all memory once opened.
//!
//! Where the size is known beforehand, a job refuses such a file before starting
//! ([`room_for`], [`picture`]). Some libraries only find out while working: [`watch`]
//! looks at the memory and disk space in use, and stops the job in time.

use crate::{Error, cancel};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::Duration;

const MB: u64 = 1 << 20;
const GB: u64 = 1 << 30;

/// Largest picture we open, in memory: about 350 megapixels without transparency.
pub(crate) const MAX_PICTURE: u64 = GB;
/// Results up to this size are always tried: they can't fill a disk by themselves.
const SMALL: u64 = 100 * MB;
/// What a bigger result must leave free, so macOS itself keeps working.
const KEEP_FREE: u64 = GB;
/// Below this, a running job that is filling the disk stops.
const LOW: u64 = GB / 2;

/// Refuses a picture that takes more than [`MAX_PICTURE`] once decoded.
pub(crate) fn picture(bytes: u64) -> Result<(), Error> {
    if bytes > MAX_PICTURE {
        return Err(Error::TooLarge(format!(
            "the picture takes {} MB of memory",
            bytes / MB
        )));
    }
    Ok(())
}

/// Refuses a result of `bytes` in `dir` when it would (nearly) fill the disk.
pub(crate) fn room_for(dir: &Path, bytes: u64) -> Result<(), Error> {
    match free_space(dir) {
        Some(free) if !fits(bytes, free) => Err(Error::NoSpace),
        _ => Ok(()),
    }
}

fn fits(bytes: u64, free: u64) -> bool {
    let keep = if bytes > SMALL { KEEP_FREE } else { 0 };
    bytes.saturating_add(keep) <= free
}

/// Whether a disk that had `before` free and now `now` is being filled up.
fn filling(before: u64, now: u64) -> bool {
    now < LOW && before.saturating_sub(now) > SMALL
}

fn free_space(dir: &Path) -> Option<u64> {
    use std::os::unix::ffi::OsStrExt;
    let dir = if dir.as_os_str().is_empty() {
        Path::new(".")
    } else {
        dir
    };
    let path = std::ffi::CString::new(dir.as_os_str().as_bytes()).ok()?;
    // SAFETY: a valid C string and a struct for the answer, read only on success.
    unsafe {
        let mut info: libc::statvfs = std::mem::zeroed();
        (libc::statvfs(path.as_ptr(), &mut info) == 0)
            .then(|| (info.f_bavail as u64).saturating_mul(info.f_frsize as u64))
    }
}

/// Watches this process and its helpers (ffmpeg, bsdtar, …) from a thread of its own.
/// Calls `stop` once, when they use too much memory or are about to fill the disk;
/// it should report the error, call [`crate::abort`] and end the process.
pub fn watch(stop: impl FnOnce(Error) + Send + 'static) {
    let most = most_memory();
    std::thread::spawn(move || {
        // Free space per folder when a job started writing there.
        let mut before: HashMap<PathBuf, u64> = HashMap::new();
        loop {
            std::thread::sleep(Duration::from_millis(100));
            let used: u64 = std::iter::once(std::process::id())
                .chain(cancel::children())
                .filter_map(memory_of)
                .sum();
            if used > most {
                return stop(Error::TooLarge(format!(
                    "opening it takes more than {} MB of memory",
                    most / MB
                )));
            }
            let dirs: Vec<PathBuf> = cancel::files()
                .iter()
                .filter_map(|f| Some(f.parent()?.to_path_buf()))
                .collect();
            before.retain(|dir, _| dirs.contains(dir));
            for dir in dirs {
                let Some(now) = free_space(&dir) else {
                    continue;
                };
                if filling(*before.entry(dir).or_insert(now), now) {
                    return stop(Error::NoSpace);
                }
            }
        }
    });
}

/// Half the Mac's memory, but at least 3 GB and at most 8 GB.
fn most_memory() -> u64 {
    (installed_memory().unwrap_or(0) / 2).clamp(3 * GB, 8 * GB)
}

#[cfg(target_os = "macos")]
fn installed_memory() -> Option<u64> {
    let mut bytes = 0u64;
    let mut len = size_of::<u64>();
    // SAFETY: `hw.memsize` is a 64-bit number; the buffer has that size.
    let ok = unsafe {
        libc::sysctlbyname(
            c"hw.memsize".as_ptr(),
            (&raw mut bytes).cast(),
            &mut len,
            std::ptr::null_mut(),
            0,
        )
    };
    (ok == 0).then_some(bytes)
}

/// Memory of one process as Activity Monitor counts it (also what macOS compressed).
#[cfg(target_os = "macos")]
fn memory_of(pid: u32) -> Option<u64> {
    // SAFETY: the struct belongs to the asked flavour, and is read only on success.
    unsafe {
        let mut info: libc::rusage_info_v0 = std::mem::zeroed();
        (libc::proc_pid_rusage(
            pid as libc::c_int,
            libc::RUSAGE_INFO_V0,
            (&raw mut info).cast(),
        ) == 0)
            .then_some(info.ri_phys_footprint)
    }
}

#[cfg(not(target_os = "macos"))]
fn installed_memory() -> Option<u64> {
    None
}

#[cfg(not(target_os = "macos"))]
fn memory_of(_pid: u32) -> Option<u64> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn leaves_room_on_the_disk() {
        assert!(fits(5 * MB, 6 * MB), "small files go on a nearly full disk");
        assert!(!fits(5 * MB, 4 * MB));
        assert!(fits(10 * GB, 11 * GB));
        assert!(!fits(10 * GB, 10 * GB + 500 * MB));
        assert!(!fits(u64::MAX, GB));
    }

    #[test]
    fn notices_a_disk_filling_up() {
        assert!(filling(10 * GB, 400 * MB));
        assert!(!filling(10 * GB, 2 * GB), "plenty left");
        assert!(!filling(400 * MB, 390 * MB), "it was already nearly full");
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn measures_this_process() {
        assert!(memory_of(std::process::id()).unwrap() > MB / 2);
        assert!(installed_memory().unwrap() >= 4 * GB);
        assert!(free_space(Path::new("")).unwrap() > 0);
    }
}
