//! `qc`: command-line front end for the QuickConvert engine.
//! Every line on stdout is one JSON object (JSON Lines), so apps can follow progress live.
//! Stopping `qc` (SIGINT/SIGTERM) stops helper programs and removes unfinished files.

mod pending;

use clap::{Args, Parser, Subcommand};
use qc_engine::{Crop, Format, Kind, Options, Outcome, Pages, Preset, Trim, word};
use serde_json::json;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

#[derive(Parser)]
#[command(
    name = "qc",
    version,
    about = "QuickConvert: convert, compress, trim and unpack files"
)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Show what a file is and what it can be turned into.
    Probe { files: Vec<PathBuf> },
    /// Convert files to another format (PDF → jpg/png gives one image per page).
    Convert {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// Target format, e.g. jpg, png, webp, heic, pdf, mp3, mp4, gif, txt.
        #[arg(long, value_parser = parse_format)]
        to: Format,
        /// Quality for lossy image formats, 1–100.
        #[arg(long, default_value_t = 85, value_parser = quality)]
        quality: u8,
        #[command(flatten)]
        tuning: Tuning,
        #[command(flatten)]
        common: Common,
    },
    /// Make files smaller.
    Shrink {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// Images: email, messages, web, smart · PDF: screen, email, print ·
        /// audio: speech, speech-mono, podcast · video: email, messages, full-hd, smart.
        /// Default: smart (images, video), email (PDF), podcast (audio).
        #[arg(long, value_parser = parse_preset)]
        preset: Option<Preset>,
        /// Override the preset's format.
        #[arg(long, value_parser = parse_format)]
        to: Option<Format>,
        /// Override the preset's quality, 1–100.
        #[arg(long, value_parser = quality)]
        quality: Option<u8>,
        #[command(flatten)]
        tuning: Tuning,
        /// Video: aim for at most this many megabytes.
        #[arg(long)]
        target_mb: Option<f64>,
        #[command(flatten)]
        common: Common,
    },
    /// Crop images, by exact pixels or to an aspect ratio.
    #[command(group = clap::ArgGroup::new("area").required(true).args(["rect", "ratio"]))]
    Crop {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// x,y,width,height in pixels of the upright image (as `probe` reports it).
        #[arg(long, value_parser = parse_rect)]
        rect: Option<Crop>,
        /// Largest centred area with this ratio, e.g. 1:1, 4:3, 16:9.
        #[arg(long, value_parser = parse_ratio)]
        ratio: Option<Crop>,
        /// Also convert, e.g. jpg; keeps the format by default.
        #[arg(long, value_parser = parse_format)]
        to: Option<Format>,
        /// Quality for lossy formats, 1–100.
        #[arg(long, default_value_t = 90, value_parser = quality)]
        quality: u8,
        #[command(flatten)]
        common: Common,
    },
    /// PDF: keep, remove or turn pages, or split into parts.
    #[command(group = clap::ArgGroup::new("which").required(true).args(["keep", "remove", "split", "split_at", "rotate"]))]
    Pages {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// Pages to keep, e.g. 1,3,5-7.
        #[arg(long)]
        keep: Option<String>,
        /// Pages to remove, e.g. 2,4.
        #[arg(long)]
        remove: Option<String>,
        /// One new PDF per page.
        #[arg(long)]
        split: bool,
        /// Cut into parts that start at these pages, e.g. 5,9 → 1-4, 5-8, 9-end.
        #[arg(long)]
        split_at: Option<String>,
        /// Turn pages clockwise: 90 (all pages), or per page, e.g. 1=90,3=180,4=-90.
        #[arg(long, value_parser = parse_rotate, allow_hyphen_values = true)]
        rotate: Option<Turns>,
        #[command(flatten)]
        common: Common,
    },
    /// Combine PDFs and pictures, in this order, into one PDF.
    Merge {
        #[arg(required = true, num_args = 2..)]
        files: Vec<PathBuf>,
        /// Output path; default "<first file> (merged).pdf" next to it.
        #[arg(long, short)]
        out: Option<PathBuf>,
    },
    /// Scans and photos → searchable PDF: the recognised text invisibly on the pages.
    Ocr {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        #[command(flatten)]
        common: Common,
    },
    /// Unpack zip, RAR, 7z and tar archives. One thing inside comes out as itself;
    /// several come out in a folder named after the archive. A zip's password goes in
    /// the environment variable QC_PASSWORD (never on the command line, where `ps` shows it).
    Extract {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// Folder to unpack into; next to the archive by default.
        #[arg(long)]
        into: Option<PathBuf>,
    },
    /// Audio/video: keep only a part.
    Trim {
        #[arg(required = true)]
        files: Vec<PathBuf>,
        /// Start, in seconds or m:ss(.s), e.g. 1:05.5.
        #[arg(long, value_parser = parse_time)]
        start: f64,
        /// End, in seconds or m:ss(.s).
        #[arg(long, value_parser = parse_time)]
        end: f64,
        /// Fade the sound in at the start.
        #[arg(long)]
        fade_in: bool,
        /// Fade the sound out at the end.
        #[arg(long)]
        fade_out: bool,
        /// Also convert, e.g. mp3; keeps the format by default.
        #[arg(long, value_parser = parse_format)]
        to: Option<Format>,
        #[command(flatten)]
        tuning: Tuning,
        #[command(flatten)]
        common: Common,
    },
}

/// Finer settings shared by several commands.
#[derive(Args)]
struct Tuning {
    /// Images: longest side in pixels.
    #[arg(long)]
    max_side: Option<u32>,
    /// PDF: picture resolution (shrink) or render resolution (→ images).
    #[arg(long)]
    dpi: Option<u32>,
    /// Audio: bitrate in kbit/s.
    #[arg(long)]
    bitrate: Option<u32>,
    /// Audio: one channel.
    #[arg(long)]
    mono: bool,
    /// Video: shorter side in pixels, e.g. 720.
    #[arg(long)]
    resolution: Option<u32>,
}

impl Tuning {
    fn apply(&self, o: Options) -> Options {
        Options {
            max_side: self.max_side.or(o.max_side),
            dpi: self.dpi.or(o.dpi),
            audio_kbps: self.bitrate.or(o.audio_kbps),
            mono: self.mono || o.mono,
            resolution: self.resolution.or(o.resolution),
            ..o
        }
    }
}

#[derive(Args)]
struct Common {
    /// Keep camera, date and location info. Dropped by default.
    #[arg(long)]
    keep_metadata: bool,
    /// Output path (only with a single input file).
    #[arg(long, short)]
    out: Option<PathBuf>,
    /// Text added to the output name, e.g. "photo (small).jpg". Empty for none.
    #[arg(long)]
    suffix: Option<String>,
}

fn quality(s: &str) -> Result<u8, String> {
    match s.parse::<u8>() {
        Ok(q @ 1..=100) => Ok(q),
        _ => Err("must be a number from 1 to 100".into()),
    }
}

fn parse_format(s: &str) -> Result<Format, String> {
    Format::parse(s).ok_or_else(|| format!("unknown format: {s}"))
}

fn parse_preset(s: &str) -> Result<Preset, String> {
    Preset::parse(s).ok_or_else(|| format!("unknown preset: {s}"))
}

fn parse_rect(s: &str) -> Result<Crop, String> {
    let n: Vec<u32> = s
        .split(',')
        .map(|p| p.trim().parse())
        .collect::<Result<_, _>>()
        .map_err(|_| "expected x,y,width,height".to_string())?;
    match n[..] {
        [x, y, width, height] => Ok(Crop::Rect {
            x,
            y,
            width,
            height,
        }),
        _ => Err("expected x,y,width,height".into()),
    }
}

fn parse_ratio(s: &str) -> Result<Crop, String> {
    let (w, h) = s
        .split_once([':', 'x'])
        .ok_or("expected width:height, e.g. 16:9")?;
    match (w.trim().parse(), h.trim().parse()) {
        (Ok(width @ 1..), Ok(height @ 1..)) => Ok(Crop::Ratio { width, height }),
        _ => Err("expected width:height, e.g. 16:9".into()),
    }
}

/// Page turns for `--rotate`; a type of its own, or clap would take it as several values.
#[derive(Clone, Debug)]
struct Turns(Vec<(u32, i32)>);

fn parse_rotate(s: &str) -> Result<Turns, String> {
    turns(s).map(Turns)
}

/// "90" (every page) or "1=90,3=180,4=-90" → (page, degrees); page 0 is every page.
fn turns(s: &str) -> Result<Vec<(u32, i32)>, String> {
    let bad = || format!("{s:?}: expected 90, 180, 270 (all pages) or e.g. 1=90,3=180");
    let angle = |a: &str| {
        a.trim()
            .parse::<i32>()
            .ok()
            .filter(|d| d % 90 == 0)
            .ok_or_else(bad)
    };
    if !s.contains('=') {
        return Ok(vec![(0, angle(s)?)]);
    }
    s.split(',')
        .map(|part| {
            let (page, degrees) = part.split_once('=').ok_or_else(bad)?;
            let page = page
                .trim()
                .parse::<u32>()
                .ok()
                .filter(|&p| p > 0)
                .ok_or_else(bad)?;
            Ok((page, angle(degrees)?))
        })
        .collect()
}

/// "75", "75.5", "1:15", "1:02:03.5" → seconds.
fn parse_time(s: &str) -> Result<f64, String> {
    let bad = || format!("{s:?}: expected seconds or m:ss");
    s.trim()
        .split(':')
        .try_fold(0.0, |acc, part| {
            part.trim().parse::<f64>().map(|v| acc * 60.0 + v)
        })
        .ok()
        .filter(|v| v.is_finite() && *v >= 0.0)
        .ok_or_else(bad)
}

/// "p. 1, 3, 5-7" for the output name; "selection" when that gets too long for a file name.
fn page_suffix(pages: &[u32]) -> String {
    let mut parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < pages.len() {
        let start = pages[i];
        while i + 1 < pages.len() && pages[i + 1] == pages[i] + 1 {
            i += 1;
        }
        parts.push(if pages[i] > start {
            format!("{start}-{}", pages[i])
        } else {
            start.to_string()
        });
        i += 1;
    }
    let text = format!("p. {}", parts.join(", "));
    if text.len() <= 40 {
        text
    } else {
        word("selection").to_string()
    }
}

fn emit(value: serde_json::Value) {
    println!("{value}");
}

fn failed(input: &Path, err: &qc_engine::Error) {
    emit(
        json!({"event": "failed", "input": input, "code": err.code(), "message": err.to_string()}),
    );
}

/// Size of a file, or of everything in a folder (unpacked archives).
fn size(path: &Path) -> Option<u64> {
    let meta = std::fs::symlink_metadata(path).ok()?;
    if !meta.is_dir() {
        return Some(meta.len());
    }
    Some(
        std::fs::read_dir(path)
            .ok()?
            .flatten()
            .filter_map(|e| size(&e.path()))
            .sum(),
    )
}

/// Runs a job on every file, reporting each as JSON. `make_opts` gets the input's
/// format and returns that file's options (or a reason it doesn't apply).
fn run(
    files: &[PathBuf],
    common: Common,
    default_suffix: Option<&str>,
    make_opts: impl Fn(Format) -> Result<Options, qc_engine::Error>,
) -> ExitCode {
    if common.out.is_some() && files.len() > 1 {
        eprintln!("error: --out can only be used with a single input file");
        return ExitCode::from(2);
    }
    let mut any_failed = false;
    pending::expect(files);
    for file in files {
        emit(json!({"event": "started", "input": file}));
        let mut last = -1.0;
        let mut progress = |f: f64| {
            if f - last >= 0.01 || (f >= 1.0 && last < 1.0) {
                last = f;
                emit(
                    json!({"event": "progress", "input": file, "fraction": (f * 1000.0).round() / 1000.0}),
                );
            }
        };
        let result = (if file.is_file() {
            Ok(())
        } else {
            Err(qc_engine::Error::NotFound(file.clone()))
        })
        .and_then(|()| {
            Format::from_path(file).ok_or_else(|| qc_engine::Error::UnknownFormat(file.clone()))
        })
        .and_then(&make_opts)
        .and_then(|o| {
            let opts = Options {
                keep_metadata: common.keep_metadata,
                output: common.out.clone().or(o.output.clone()),
                suffix: common
                    .suffix
                    .clone()
                    .or(o.suffix.clone())
                    .or(default_suffix.map(String::from)),
                ..o
            };
            qc_engine::process_with_progress(file, &opts, &mut progress)
        });
        pending::finish(|| match result {
            Ok(done) => emit(done_event(file, &done)),
            Err(e) => {
                any_failed = true;
                failed(file, &e);
            }
        });
    }
    if any_failed {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}

fn done_event(input: &Path, done: &Outcome) -> serde_json::Value {
    let mut v = json!({
        "event": "done",
        "input": input,
        "output": done.outputs.first(),
        "outputs": done.outputs,
        "bytes_before": size(input),
        "bytes_after": done.outputs.iter().filter_map(|p| size(p)).sum::<u64>(),
    });
    if let Some(w) = done.width {
        v["width"] = json!(w);
    }
    if let Some(h) = done.height {
        v["height"] = json!(h);
    }
    if let Some(d) = done.duration_seconds {
        v["duration_seconds"] = json!((d * 1000.0).round() / 1000.0);
    }
    v
}

fn main() -> ExitCode {
    // The app cancels by stopping us: clean up after ourselves.
    let _ = ctrlc::set_handler(|| {
        qc_engine::abort();
        std::process::exit(130);
    });
    // A file that would take all memory or disk space: stop before it does.
    qc_engine::watch(pending::stop);

    match Cli::parse().command {
        Command::Probe { files } => {
            let mut any_failed = false;
            pending::expect(&files);
            for file in &files {
                let result = qc_engine::probe(file);
                pending::finish(|| match result {
                    Ok(info) => {
                        let mut v = serde_json::to_value(info).expect("ProbeInfo serialises");
                        v["event"] = json!("probe");
                        emit(v);
                    }
                    Err(e) => {
                        any_failed = true;
                        failed(file, &e);
                    }
                });
            }
            if any_failed {
                ExitCode::FAILURE
            } else {
                ExitCode::SUCCESS
            }
        }
        Command::Convert {
            files,
            to,
            quality,
            tuning,
            common,
        } => run(&files, common, None, |_| {
            Ok(tuning.apply(Options {
                to: Some(to),
                quality,
                ..Options::default()
            }))
        }),
        Command::Shrink {
            files,
            preset,
            to,
            quality,
            tuning,
            target_mb,
            common,
        } => run(&files, common, Some(word("small")), |from| {
            let preset = preset
                .or(Preset::default_for(from.kind()))
                .ok_or(qc_engine::Error::Unsupported { from, to: from })?;
            let base = preset.options(from)?;
            Ok(tuning.apply(Options {
                to: to.or(base.to),
                quality: quality.unwrap_or(base.quality),
                target_bytes: target_mb
                    .map(|mb| (mb * 1_000_000.0) as u64)
                    .or(base.target_bytes),
                ..base
            }))
        }),
        Command::Crop {
            files,
            rect,
            ratio,
            to,
            quality,
            common,
        } => run(&files, common, Some(word("cropped")), |_| {
            Ok(Options {
                to,
                quality,
                crop: rect.or(ratio),
                ..Options::default()
            })
        }),
        Command::Pages {
            files,
            keep,
            remove,
            split,
            split_at,
            rotate,
            common,
        } => {
            if let Some(turns) = rotate {
                return run(&files, common, Some(word("rotated")), |from| {
                    match from.kind() {
                        Kind::Pdf => Ok(Options {
                            rotate: Some(turns.0.clone()),
                            ..Options::default()
                        }),
                        _ => Err(qc_engine::Error::Unsupported {
                            from,
                            to: Format::Pdf,
                        }),
                    }
                });
            }
            let pages = match (keep, remove) {
                _ if split => Ok(Pages::Split),
                _ if split_at.is_some() => {
                    Pages::parse_list(split_at.as_deref().unwrap_or("")).map(Pages::SplitAt)
                }
                (Some(k), _) => Pages::parse_list(&k).map(Pages::Keep),
                (_, Some(r)) => Pages::parse_list(&r).map(Pages::Remove),
                _ => unreachable!("clap requires one of them"),
            };
            let pages = match pages {
                Ok(p) => p,
                Err(e) => {
                    eprintln!("error: {e}");
                    return ExitCode::from(2);
                }
            };
            // "Contract (p. 1, 3).pdf" when keeping pages, "Contract (edited).pdf" when removing.
            let suffix = match &pages {
                Pages::Keep(list) => Some(page_suffix(list)),
                Pages::Remove(_) => Some(word("edited").to_string()),
                Pages::Split | Pages::SplitAt(_) => None,
            };
            run(&files, common, suffix.as_deref(), |from| {
                match from.kind() {
                    Kind::Pdf => Ok(Options {
                        pages: Some(pages.clone()),
                        ..Options::default()
                    }),
                    _ => Err(qc_engine::Error::Unsupported {
                        from,
                        to: Format::Pdf,
                    }),
                }
            })
        }
        Command::Merge { files, out } => {
            // One result from several files: reported as a job on the first one.
            let first = &files[0];
            pending::expect(&files[..1]);
            emit(json!({"event": "started", "input": first}));
            let mut last = -1.0;
            let mut progress = |f: f64| {
                if f - last >= 0.01 || (f >= 1.0 && last < 1.0) {
                    last = f;
                    emit(
                        json!({"event": "progress", "input": first, "fraction": (f * 1000.0).round() / 1000.0}),
                    );
                }
            };
            let result = qc_engine::merge(&files, out, &mut progress);
            let mut code = ExitCode::SUCCESS;
            pending::finish(|| match result {
                Ok(done) => {
                    let mut event = done_event(first, &done);
                    event["bytes_before"] =
                        json!(files.iter().filter_map(|f| size(f)).sum::<u64>());
                    event["inputs"] = json!(files);
                    emit(event);
                }
                Err(e) => {
                    failed(first, &e);
                    code = ExitCode::FAILURE;
                }
            });
            code
        }
        Command::Ocr { files, common } => {
            run(
                &files,
                common,
                Some(word("searchable")),
                |from| match from.kind() {
                    Kind::Pdf | Kind::Image => Ok(Options {
                        searchable: true,
                        ..Options::default()
                    }),
                    _ => Err(qc_engine::Error::Unsupported {
                        from,
                        to: Format::Pdf,
                    }),
                },
            )
        }
        Command::Extract { files, into } => {
            let common = Common {
                keep_metadata: false,
                out: None,
                suffix: None,
            };
            run(&files, common, None, |from| match from.kind() {
                Kind::Archive => Ok(Options {
                    output: into.clone(),
                    password: std::env::var("QC_PASSWORD").ok(),
                    ..Options::default()
                }),
                _ => Err(qc_engine::Error::Unsupported { from, to: from }),
            })
        }
        Command::Trim {
            files,
            start,
            end,
            fade_in,
            fade_out,
            to,
            tuning,
            common,
        } => run(&files, common, Some(word("clip")), |from| {
            match from.kind() {
                Kind::Audio | Kind::Video => Ok(tuning.apply(Options {
                    to,
                    trim: Some(Trim { start, end }),
                    fade_in,
                    fade_out,
                    ..Options::default()
                })),
                _ => Err(qc_engine::Error::Unsupported {
                    from,
                    to: to.unwrap_or(from),
                }),
            }
        }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn page_suffixes() {
        assert_eq!(page_suffix(&[1, 3]), "p. 1, 3");
        assert_eq!(page_suffix(&[1, 2, 3, 5, 7, 8]), "p. 1-3, 5, 7-8");
        assert_eq!(page_suffix(&(1..=50).collect::<Vec<_>>()), "p. 1-50");
        assert_eq!(
            page_suffix(&(1..=60).step_by(2).collect::<Vec<_>>()),
            "selection"
        );
    }

    #[test]
    fn rotations() {
        assert_eq!(turns("90").unwrap(), [(0, 90)]);
        assert_eq!(turns("1=90,3=-90").unwrap(), [(1, 90), (3, -90)]);
        assert!(turns("45").is_err());
        assert!(turns("0=90").is_err());
    }

    #[test]
    fn times() {
        assert_eq!(parse_time("75").unwrap(), 75.0);
        assert_eq!(parse_time("1:15.5").unwrap(), 75.5);
        assert_eq!(parse_time("1:02:03").unwrap(), 3723.0);
        assert!(parse_time("x").is_err());
        assert!(parse_time("-3").is_err());
    }
}
