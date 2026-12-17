//! QuickConvert engine: all file logic lives here, independent of any UI.
//! The `qc` CLI (and the Mac app on top of it) are thin layers.
//!
//! Every job is one call to [`process`] with [`Options`]: converting, making
//! smaller, cropping, trimming, picking PDF pages and unpacking archives are the
//! same call with different options. The input is never changed; results are
//! written next to it.

#[cfg(target_os = "macos")]
mod apple;
mod archive_ops;
mod cancel;
mod format;
mod image_ops;
mod limits;
mod media_ops;
mod ocr_ops;
mod output;
mod pdf_ops;
mod words;

pub use cancel::abort;
pub use format::{Format, Kind};
pub use limits::watch;
pub use words::word;

use serde::Serialize;
use std::path::{Path, PathBuf};

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("file not found: {0}")]
    NotFound(PathBuf),
    #[error("unrecognised file type: {0}")]
    UnknownFormat(PathBuf),
    #[error("converting {from:?} to {to:?} is not supported")]
    Unsupported { from: Format, to: Format },
    #[error("output path is the same as the input: {0}")]
    SameAsInput(PathBuf),
    #[error("invalid crop: {0}")]
    InvalidCrop(String),
    #[error("invalid pages: {0}")]
    InvalidPages(String),
    #[error("invalid time range: {0}")]
    InvalidTrim(String),
    #[error("{0}")]
    InvalidOption(String),
    #[error("the PDF is password-protected")]
    Encrypted,
    #[error("the archive is password-protected")]
    Locked,
    #[error("wrong password")]
    WrongPassword,
    #[error("could not unpack: {0}")]
    Archive(String),
    #[error("too large to open safely: {0}")]
    TooLarge(String),
    #[error("not enough free space on the disk")]
    NoSpace,
    #[error("could not read the PDF: {0}")]
    Pdf(String),
    #[error("the PDF contains no text (scanned pages?)")]
    NoText,
    #[error("the result would not be smaller than the original")]
    NoGain,
    #[error("{0} is not installed")]
    MissingTool(&'static str),
    #[error("{tool} failed: {message}")]
    Tool { tool: &'static str, message: String },
    #[error("could not write the result: {0}")]
    Encode(String),
    #[error("image error: {0}")]
    Image(#[from] image::ImageError),
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
}

impl Error {
    /// Stable machine-readable code, so apps can show their own translated message.
    pub fn code(&self) -> &'static str {
        match self {
            Error::NotFound(_) => "not_found",
            Error::UnknownFormat(_) => "unknown_format",
            Error::Unsupported { .. } => "unsupported",
            Error::SameAsInput(_) => "same_as_input",
            Error::InvalidCrop(_) => "invalid_crop",
            Error::InvalidPages(_) => "invalid_pages",
            Error::InvalidTrim(_) => "invalid_trim",
            Error::InvalidOption(_) => "invalid_option",
            Error::Encrypted => "encrypted",
            Error::Locked => "locked",
            Error::WrongPassword => "wrong_password",
            Error::Archive(_) => "archive_failed",
            Error::TooLarge(_) | Error::Image(image::ImageError::Limits(_)) => "too_large",
            Error::NoSpace => "no_space",
            Error::Io(e) if e.kind() == std::io::ErrorKind::StorageFull => "no_space",
            Error::Pdf(_) => "pdf_failed",
            Error::NoText => "no_text",
            Error::NoGain => "no_gain",
            Error::MissingTool(_) => "missing_tool",
            Error::Tool { .. } => "tool_failed",
            Error::Encode(_) => "encode_failed",
            Error::Image(image::ImageError::Encoding(_)) => "encode_failed",
            Error::Image(_) => "decode_failed",
            Error::Io(_) => "io",
        }
    }
}

impl From<lopdf::Error> for Error {
    fn from(e: lopdf::Error) -> Self {
        match e {
            lopdf::Error::Decryption(_) => Error::Encrypted,
            lopdf::Error::IO(io) => Error::Io(io),
            other => Error::Pdf(other.to_string()),
        }
    }
}

/// What the engine knows about a file, and what it can turn it into.
#[derive(Debug, Serialize)]
pub struct ProbeInfo {
    pub path: PathBuf,
    pub kind: Kind,
    pub format: Format,
    pub size_bytes: u64,
    /// Upright pixel size (images, video).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pages: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub duration_seconds: Option<f64>,
    /// Video files: whether there is a sound track.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub has_audio: Option<bool>,
    /// Archives: number of files inside.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub files: Option<u32>,
    /// Archives: total size once unpacked.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unpacked_bytes: Option<u64>,
    /// Archives: what's at the top, sorted, at most 50; folders end in `/`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub contents: Option<Vec<String>>,
    pub convert_to: Vec<Format>,
    pub presets: Vec<Preset>,
}

pub fn probe(path: &Path) -> Result<ProbeInfo, Error> {
    let meta = std::fs::metadata(path).map_err(|_| Error::NotFound(path.into()))?;
    if !meta.is_file() {
        return Err(Error::NotFound(path.into()));
    }
    let format = Format::from_path(path).ok_or_else(|| Error::UnknownFormat(path.into()))?;
    let kind = format.kind();
    let mut info = ProbeInfo {
        path: path.into(),
        kind,
        format,
        size_bytes: meta.len(),
        width: None,
        height: None,
        pages: None,
        duration_seconds: None,
        has_audio: None,
        files: None,
        unpacked_bytes: None,
        contents: None,
        convert_to: convert_targets(format),
        presets: Preset::for_kind(kind).to_vec(),
    };
    match kind {
        Kind::Image => (info.width, info.height) = image_ops::dimensions(path, format).unzip(),
        Kind::Pdf => info.pages = Some(pdf_ops::page_count(path)?),
        Kind::Audio | Kind::Video => {
            let m = media_ops::probe(path)?;
            info.duration_seconds = Some(m.duration);
            if kind == Kind::Video {
                (info.width, info.height) = m.size.unzip();
                info.has_audio = Some(m.has_audio);
            }
        }
        Kind::Archive => {
            let list = archive_ops::list(path)?;
            info.files = Some(list.files);
            info.unpacked_bytes = Some(list.bytes);
            info.contents = Some(list.top.into_iter().take(50).collect());
        }
        Kind::Text => return Err(Error::UnknownFormat(path.into())),
    }
    Ok(info)
}

/// Formats `from` can be converted into.
pub fn convert_targets(from: Format) -> Vec<Format> {
    use Format::*;
    let targets: Vec<Format> = match from.kind() {
        Kind::Image if image_ops::can_read(from) => {
            let mut t = vec![Jpeg, Png, Webp, Pdf, Tiff, Gif, Bmp];
            if cfg!(target_os = "macos") {
                t.extend([Heic, Avif]);
            }
            if ocr_ops::available() {
                t.push(Txt); // the text in the photo
            }
            t
        }
        Kind::Image => vec![],
        Kind::Pdf => vec![Jpeg, Png, Txt],
        Kind::Audio => vec![Mp3, M4a, Wav, Flac, Ogg, Aiff],
        Kind::Video => vec![Mp4, Mov, Webm, Gif, M4a, Mp3],
        Kind::Text | Kind::Archive => vec![],
    };
    targets.into_iter().filter(|&f| f != from).collect()
}

/// Largest-centred or exact crop, in pixels of the upright image
/// (after the EXIF rotation that viewers apply, so what the user sees).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Crop {
    Rect {
        x: u32,
        y: u32,
        width: u32,
        height: u32,
    },
    /// Largest centred rectangle with this aspect ratio, e.g. 16:9.
    Ratio { width: u32, height: u32 },
}

/// Which PDF pages to keep; page numbers start at 1.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pages {
    Keep(Vec<u32>),
    Remove(Vec<u32>),
    /// One new PDF per page.
    Split,
    /// New PDFs starting at these pages: `SplitAt(vec![5, 9])` on a 12-page PDF
    /// gives pages 1–4, 5–8 and 9–12.
    SplitAt(Vec<u32>),
}

impl Pages {
    /// Parses "1,3,5-7" into page numbers.
    pub fn parse_list(s: &str) -> Result<Vec<u32>, Error> {
        let bad = || Error::InvalidPages(format!("{s:?}: expected e.g. 1,3,5-7"));
        let mut pages = Vec::new();
        for part in s.split(',').map(str::trim).filter(|p| !p.is_empty()) {
            match part.split_once('-') {
                Some((a, b)) => {
                    let (a, b): (u32, u32) = (
                        a.trim().parse().map_err(|_| bad())?,
                        b.trim().parse().map_err(|_| bad())?,
                    );
                    if a == 0 || b < a {
                        return Err(bad());
                    }
                    pages.extend(a..=b);
                }
                None => pages.push(part.parse().ok().filter(|&n| n > 0).ok_or_else(bad)?),
            }
        }
        if pages.is_empty() {
            return Err(bad());
        }
        pages.sort_unstable();
        pages.dedup();
        Ok(pages)
    }
}

/// A part of an audio or video file, in seconds.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Trim {
    pub start: f64,
    pub end: f64,
}

/// One job for the engine. Which fields matter depends on the kind of file;
/// the rest is ignored.
#[derive(Debug, Clone)]
pub struct Options {
    /// Target format; `None` keeps the input's format.
    pub to: Option<Format>,
    /// 1–100; used by lossy encoders (JPEG, WebP, HEIC, AVIF; images inside PDFs).
    pub quality: u8,
    /// Explicit output path; by default the result is written next to the input.
    /// Not used when a job makes several files (split, PDF → images).
    /// Archives: the folder to unpack into.
    pub output: Option<PathBuf>,
    /// Added to the default output name: `photo (small).jpg`.
    pub suffix: Option<String>,
    /// Keep EXIF (camera, date, location). Off by default. Only JPEG, PNG,
    /// HEIC and AVIF can carry it; other targets drop it.
    pub keep_metadata: bool,
    /// Making smaller: fail with [`Error::NoGain`] instead of writing a file
    /// that is not smaller than the input. Set by every [`Preset`].
    pub only_if_smaller: bool,

    // Images
    /// Scale down so the longest side is at most this many pixels; never scales up.
    pub max_side: Option<u32>,
    pub crop: Option<Crop>,

    // PDF
    pub pages: Option<Pages>,
    /// Making a PDF smaller: resolution its pictures are reduced to.
    /// PDF → image: rendering resolution (default 150).
    pub dpi: Option<u32>,

    // Audio and video
    pub trim: Option<Trim>,
    pub fade_in: bool,
    pub fade_out: bool,
    /// Sound bitrate in kbit/s for lossy audio.
    pub audio_kbps: Option<u32>,
    pub mono: bool,
    /// Video: shorter side at most this many pixels (720 = 720p); never scales up.
    pub resolution: Option<u32>,
    /// Video: aim for a file of at most this many bytes.
    pub target_bytes: Option<u64>,
    /// Video: use HEVC (H.265) instead of H.264 for MP4/MOV.
    pub hevc: bool,

    /// PDF: turn pages clockwise by 90, 180 or 270 degrees; page 0 means all pages.
    pub rotate: Option<Vec<(u32, i32)>>,
    /// PDF or image → a searchable PDF: recognise the text (OCR) and put it invisibly
    /// on the pages.
    pub searchable: bool,

    // Archives
    /// Password of an encrypted zip.
    pub password: Option<String>,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            to: None,
            quality: 85,
            output: None,
            suffix: None,
            keep_metadata: false,
            only_if_smaller: false,
            max_side: None,
            crop: None,
            pages: None,
            dpi: None,
            trim: None,
            fade_in: false,
            fade_out: false,
            audio_kbps: None,
            mono: false,
            resolution: None,
            target_bytes: None,
            hevc: false,
            rotate: None,
            searchable: false,
            password: None,
        }
    }
}

/// Ready-made "make smaller" choices, matching the app's buttons.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Preset {
    /// Image: 2048 px JPEG. PDF: pictures at 150 dpi. Video: MP4 under 25 MB.
    Email,
    /// Image: 1280 px JPEG. Video: 720p MP4.
    Messages,
    /// Image: 1600 px WebP.
    Web,
    /// Image: same size, better compression. Video: same size, HEVC.
    Smart,
    /// PDF: pictures at 72 dpi, for reading on screen.
    Screen,
    /// PDF: pictures at 300 dpi, still fine for printing.
    Print,
    /// Audio: 64 kbit/s AAC.
    Speech,
    /// Audio: 32 kbit/s mono AAC.
    SpeechMono,
    /// Audio: 96 kbit/s AAC.
    Podcast,
    /// Video: 1080p MP4.
    FullHd,
}

impl Preset {
    pub fn for_kind(kind: Kind) -> &'static [Preset] {
        use Preset::*;
        match kind {
            Kind::Image => &[Email, Messages, Web, Smart],
            Kind::Pdf => &[Screen, Email, Print],
            Kind::Audio => &[Speech, SpeechMono, Podcast],
            Kind::Video => &[Email, Messages, FullHd, Smart],
            Kind::Text | Kind::Archive => &[],
        }
    }

    /// What `qc shrink` uses when no preset is given.
    pub fn default_for(kind: Kind) -> Option<Preset> {
        Some(match kind {
            Kind::Image => Preset::Smart,
            Kind::Pdf => Preset::Email,
            Kind::Audio => Preset::Podcast,
            Kind::Video => Preset::Smart,
            Kind::Text | Kind::Archive => return None,
        })
    }

    pub fn parse(name: &str) -> Option<Self> {
        use Preset::*;
        Some(match name.to_ascii_lowercase().replace('_', "-").as_str() {
            "email" | "e-mail" | "mail" => Email,
            "messages" | "berichten" | "chat" => Messages,
            "web" | "website" => Web,
            "smart" | "slim" => Smart,
            "screen" | "scherm" => Screen,
            "print" => Print,
            "speech" | "spraak" => Speech,
            "speech-mono" | "spraak-mono" => SpeechMono,
            "podcast" => Podcast,
            "full-hd" | "fullhd" | "1080p" => FullHd,
            _ => return None,
        })
    }

    /// Options for shrinking a file of format `from` with this preset.
    pub fn options(self, from: Format) -> Result<Options, Error> {
        use Format::*;
        use Preset::*;
        let base = Options {
            only_if_smaller: true,
            ..Options::default()
        };
        let invalid = || {
            Error::InvalidOption(format!(
                "preset {self:?} does not apply to {:?} files",
                from.kind()
            ))
        };
        Ok(match (from.kind(), self) {
            (Kind::Image, Email) => Options {
                to: Some(Jpeg),
                quality: 80,
                max_side: Some(2048),
                ..base
            },
            (Kind::Image, Messages) => Options {
                to: Some(Jpeg),
                quality: 75,
                max_side: Some(1280),
                ..base
            },
            (Kind::Image, Web) => Options {
                to: Some(Webp),
                quality: 80,
                max_side: Some(1600),
                ..base
            },
            // Lossy formats are re-encoded; uncompressed or palette formats become
            // lossless PNG, which is far smaller and loses nothing.
            (Kind::Image, Smart) => Options {
                to: Some(match from {
                    Jpeg | Webp | Png | Heic | Avif => from,
                    _ => Png,
                }),
                quality: 80,
                ..base
            },
            (Kind::Pdf, Screen) => Options {
                to: Some(Pdf),
                dpi: Some(72),
                quality: 60,
                ..base
            },
            (Kind::Pdf, Email) => Options {
                to: Some(Pdf),
                dpi: Some(150),
                quality: 70,
                ..base
            },
            (Kind::Pdf, Print) => Options {
                to: Some(Pdf),
                dpi: Some(300),
                quality: 85,
                ..base
            },
            (Kind::Audio, Speech) => Options {
                to: Some(M4a),
                audio_kbps: Some(64),
                ..base
            },
            (Kind::Audio, SpeechMono) => Options {
                to: Some(M4a),
                audio_kbps: Some(32),
                mono: true,
                ..base
            },
            (Kind::Audio, Podcast) => Options {
                to: Some(M4a),
                audio_kbps: Some(96),
                ..base
            },
            (Kind::Video, Email) => Options {
                to: Some(Mp4),
                target_bytes: Some(24_000_000),
                ..base
            },
            (Kind::Video, Messages) => Options {
                to: Some(Mp4),
                resolution: Some(720),
                ..base
            },
            (Kind::Video, FullHd) => Options {
                to: Some(Mp4),
                resolution: Some(1080),
                ..base
            },
            (Kind::Video, Smart) => Options {
                to: Some(Mp4),
                hevc: true,
                ..base
            },
            _ => return Err(invalid()),
        })
    }
}

/// What a finished job produced.
#[derive(Debug, Clone, Serialize)]
pub struct Outcome {
    /// Usually one file; splitting a PDF or turning it into images gives one per page.
    /// Unpacking gives one folder (or the single file the archive held).
    pub outputs: Vec<PathBuf>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub duration_seconds: Option<f64>,
}

impl Outcome {
    pub(crate) fn file(path: PathBuf) -> Outcome {
        Outcome {
            outputs: vec![path],
            width: None,
            height: None,
            duration_seconds: None,
        }
    }
}

/// Runs one job on one file. The input is never changed.
pub fn process(input: &Path, opts: &Options) -> Result<Outcome, Error> {
    process_with_progress(input, opts, &mut |_| {})
}

/// Like [`process`], reporting progress from 0.0 to 1.0 for long jobs
/// (audio, video, multi-page PDFs).
pub fn process_with_progress(
    input: &Path,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    if !input.is_file() {
        return Err(Error::NotFound(input.into()));
    }
    let from = Format::from_path(input).ok_or_else(|| Error::UnknownFormat(input.into()))?;
    if opts.searchable {
        return match from.kind() {
            Kind::Image | Kind::Pdf => ocr_ops::searchable(input, opts, progress),
            _ => Err(Error::Unsupported {
                from,
                to: Format::Pdf,
            }),
        };
    }
    match from.kind() {
        Kind::Image if opts.to == Some(Format::Txt) => ocr_ops::text(input, opts, progress),
        Kind::Image => image_ops::process(input, from, opts),
        Kind::Pdf => pdf_ops::process(input, opts, progress),
        Kind::Audio | Kind::Video => media_ops::process(input, from, opts, progress),
        Kind::Archive => archive_ops::extract(input, opts, progress),
        Kind::Text => Err(Error::Unsupported {
            from,
            to: opts.to.unwrap_or(from),
        }),
    }
}

/// Several PDFs and pictures, in this order, as one PDF. By default it is written next
/// to the first file as "<name> (merged).pdf"; `output` puts it elsewhere.
pub fn merge(
    inputs: &[PathBuf],
    output: Option<PathBuf>,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    let first = inputs
        .first()
        .ok_or_else(|| Error::InvalidOption("no files to merge".into()))?;
    let path = output.unwrap_or_else(|| output::next_to(first, "pdf", Some(word("merged"))));
    if inputs.contains(&path) {
        return Err(Error::SameAsInput(path));
    }
    Ok(Outcome::file(pdf_ops::merge(inputs, path, 85, progress)?))
}

/// The output path for a single-file job: `opts.output`, or a free name next to the input.
pub(crate) fn single_output(input: &Path, to: Format, opts: &Options) -> Result<PathBuf, Error> {
    let path = match &opts.output {
        Some(p) => p.clone(),
        None => output::next_to(input, to.extension(), opts.suffix.as_deref()),
    };
    if path == input {
        return Err(Error::SameAsInput(path));
    }
    Ok(path)
}

#[cfg(test)]
mod tests;
