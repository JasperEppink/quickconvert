//! Cleaning up when a job is cancelled from outside (the app stops `qc`).
//! Every unfinished output file and every helper process (ffmpeg, sips) is
//! registered here, so [`abort`] can remove and stop them.

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

static FILES: Mutex<Option<HashSet<PathBuf>>> = Mutex::new(None);
static CHILDREN: Mutex<Option<HashSet<u32>>> = Mutex::new(None);

pub(crate) fn track_file(path: &Path) {
    FILES
        .lock()
        .unwrap()
        .get_or_insert_with(HashSet::new)
        .insert(path.to_path_buf());
}

pub(crate) fn untrack_file(path: &Path) {
    if let Some(set) = FILES.lock().unwrap().as_mut() {
        set.remove(path);
    }
}

/// The unfinished output files and folders of the jobs running now.
pub(crate) fn files() -> Vec<PathBuf> {
    let files = FILES.lock().unwrap();
    files.iter().flatten().cloned().collect()
}

/// The helper processes running now.
pub(crate) fn children() -> Vec<u32> {
    let children = CHILDREN.lock().unwrap();
    children.iter().flatten().copied().collect()
}

pub(crate) fn track_child(pid: u32) {
    CHILDREN
        .lock()
        .unwrap()
        .get_or_insert_with(HashSet::new)
        .insert(pid);
}

pub(crate) fn untrack_child(pid: u32) {
    if let Some(set) = CHILDREN.lock().unwrap().as_mut() {
        set.remove(&pid);
    }
}

/// Stops running helper processes and removes unfinished output files.
/// Call this from a signal handler before exiting.
pub fn abort() {
    if let Some(children) = CHILDREN.lock().unwrap().take() {
        for pid in children {
            // SAFETY: plain syscall on a pid we spawned ourselves.
            unsafe {
                libc::kill(pid as libc::pid_t, libc::SIGTERM);
            }
        }
    }
    if let Some(files) = FILES.lock().unwrap().take() {
        for file in files {
            // Unpacking works in a hidden folder rather than a file.
            if file.is_dir() {
                let _ = crate::archive_ops::remove_tree(&file);
            } else {
                let _ = std::fs::remove_file(file);
            }
        }
    }
}
