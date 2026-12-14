//! macOS only: HEIC and AVIF through the system's own image engine (ImageIO),
//! via the built-in `sips` tool. Nothing extra to install or ship.
//!
//! `sips` converts pixels as stored and copies the EXIF (including the
//! orientation tag), so the normal pipeline turns the picture upright afterwards.

use crate::{Error, Format, cancel};
use std::path::Path;
use std::process::{Command, Stdio};

const SIPS: &str = "/usr/bin/sips";

/// Formats this module reads and writes.
pub(crate) fn handles(format: Format) -> bool {
    matches!(format, Format::Heic | Format::Avif)
}

/// Decodes `input` (HEIC/AVIF) into a PNG at `png`.
pub(crate) fn to_png(input: &Path, png: &Path) -> Result<(), Error> {
    // A file macOS can't read is a damaged or mislabelled picture, not a tool failure.
    let unreadable = |e: Error| match e {
        Error::Tool { message, .. } => Error::Image(image::ImageError::Decoding(
            image::error::DecodingError::new(
                image::error::ImageFormatHint::Name("heic/avif".into()),
                message,
            ),
        )),
        other => other,
    };
    sips(&[
        "-s".as_ref(),
        "format".as_ref(),
        "png".as_ref(),
        input.as_os_str(),
        "--out".as_ref(),
        png.as_os_str(),
    ])
    .map_err(unreadable)
}

/// Encodes the PNG at `png` as `to` (HEIC/AVIF) at `out`.
pub(crate) fn from_png(png: &Path, to: Format, quality: u8, out: &Path) -> Result<(), Error> {
    let format = match to {
        Format::Heic => "heic",
        Format::Avif => "avif",
        other => unreachable!("apple::from_png called for {other:?}"),
    };
    let quality = quality.clamp(1, 100).to_string();
    sips(&[
        "-s".as_ref(),
        "format".as_ref(),
        format.as_ref(),
        "-s".as_ref(),
        "formatOptions".as_ref(),
        quality.as_ref(),
        png.as_os_str(),
        "--out".as_ref(),
        out.as_os_str(),
    ])
}

fn sips(args: &[&std::ffi::OsStr]) -> Result<(), Error> {
    let child = Command::new(SIPS)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|_| Error::MissingTool("sips"))?;
    let pid = child.id();
    cancel::track_child(pid);
    let out = child.wait_with_output();
    cancel::untrack_child(pid);
    let out = out?;
    // sips can exit 0 and still only print an error.
    let stderr = String::from_utf8_lossy(&out.stderr);
    if !out.status.success() || stderr.contains("Error") {
        return Err(Error::Tool {
            tool: "sips",
            message: stderr.trim().to_string(),
        });
    }
    Ok(())
}
