//! The files still to report on. When `qc` has to stop in the middle (see
//! `qc_engine::watch`), the app still hears what happened to each of them.

use serde_json::json;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

static PENDING: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());

/// The jobs about to run, in order.
pub fn expect(files: &[PathBuf]) {
    *PENDING.lock().unwrap() = files.to_vec();
}

/// Reports how the first pending job ended.
pub fn finish(report: impl FnOnce()) {
    let mut pending = PENDING.lock().unwrap();
    report();
    if !pending.is_empty() {
        pending.remove(0);
    }
}

/// Reports the running job as failed and the others as not done, and ends `qc`.
pub fn stop(err: qc_engine::Error) {
    // Held until the end: the job itself can't report anything anymore.
    let pending = PENDING.lock().unwrap();
    let mut out = std::io::stdout().lock();
    qc_engine::abort();
    let failed = |file: &Path, code: &str, message: String| json!({"event": "failed", "input": file, "code": code, "message": message});
    for (i, file) in pending.iter().enumerate() {
        let event = match i {
            0 => failed(file, err.code(), err.to_string()),
            _ => failed(file, "skipped", "stopped at an earlier file".into()),
        };
        let _ = writeln!(out, "{event}");
    }
    let _ = out.flush();
    std::process::exit(1);
}
