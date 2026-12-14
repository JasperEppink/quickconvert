//! Text recognition (OCR) for scans and photos, with macOS's own Vision framework
//! through the small `qc-ocr` helper that ships next to `qc` in the app
//! (mac/Helpers/qc-ocr.swift). Nothing goes online.

use crate::output::Staged;
use crate::{Error, Format, Options, Outcome, cancel, single_output};
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

/// `$QC_OCR`, or `qc-ocr` next to `qc` (how the app ships it).
fn helper() -> Option<PathBuf> {
    std::env::var_os("QC_OCR")
        .map(PathBuf::from)
        .or_else(|| Some(std::env::current_exe().ok()?.parent()?.join("qc-ocr")))
        .filter(|p| p.is_file())
}

pub(crate) fn available() -> bool {
    helper().is_some()
}

/// The text of a scanned PDF or a photo of a document.
pub(crate) fn text(
    input: &Path,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    let staged = Staged::new(single_output(input, Format::Txt, opts)?);
    run("text", input, staged.path(), progress)?;
    Ok(Outcome::file(staged.commit()?))
}

/// The PDF (or photo) as a searchable PDF: it looks the same, with the recognised
/// text invisibly on top. Pages that already have text are left as they are.
pub(crate) fn searchable(
    input: &Path,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    let staged = Staged::new(single_output(input, Format::Pdf, opts)?);
    run("pdf", input, staged.path(), progress)?;
    Ok(Outcome::file(staged.commit()?))
}

fn run(mode: &str, input: &Path, out: &Path, progress: &mut dyn FnMut(f64)) -> Result<(), Error> {
    let mut child = Command::new(helper().ok_or(Error::MissingTool("qc-ocr"))?)
        .arg(mode)
        .arg(input)
        .arg(out)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let pid = child.id();
    cancel::track_child(pid);
    let mut stderr = child.stderr.take().expect("piped");
    let errors = std::thread::spawn(move || {
        let mut s = String::new();
        let _ = stderr.read_to_string(&mut s);
        s
    });
    for line in BufReader::new(child.stdout.take().expect("piped"))
        .lines()
        .map_while(Result::ok)
    {
        if let Some(f) = line
            .strip_prefix("progress ")
            .and_then(|v| v.trim().parse::<f64>().ok())
        {
            progress(f.clamp(0.0, 1.0));
        }
    }
    let status = child.wait();
    cancel::untrack_child(pid);
    let errors = errors.join().unwrap_or_default();
    let status = status?;
    match status.code() {
        Some(0) => Ok(()),
        Some(2) => Err(Error::NoText),
        _ if errors.contains("wachtwoord") => Err(Error::Encrypted),
        _ => Err(Error::Tool {
            tool: "qc-ocr",
            message: errors.lines().last().unwrap_or("").to_string(),
        }),
    }
}
