//! Audio and video through ffmpeg: convert, make smaller, trim (with fades),
//! video → GIF and "just the sound". ffmpeg runs as a separate program; its
//! progress is passed on so the app can show a live bar.

use crate::output::Staged;
use crate::{Error, Format, Kind, Options, Outcome, cancel, single_output};
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;

/// What ffprobe tells us about a file.
pub(crate) struct MediaInfo {
    pub duration: f64,
    /// Upright video size.
    pub size: Option<(u32, u32)>,
    pub has_audio: bool,
}

/// Finds `ffmpeg`/`ffprobe`: `$QC_FFMPEG`/`$QC_FFPROBE`, next to `qc` itself
/// (how the app ships it), Homebrew, then `$PATH`.
fn tool(name: &'static str) -> Result<PathBuf, Error> {
    let env = format!("QC_{}", name.to_uppercase());
    if let Some(p) = std::env::var_os(&env)
        .map(PathBuf::from)
        .filter(|p| p.is_file())
    {
        return Ok(p);
    }
    let beside = std::env::current_exe()
        .ok()
        .and_then(|exe| Some(exe.parent()?.join(name)));
    let fixed = ["/opt/homebrew/bin", "/usr/local/bin"].map(|d| Some(Path::new(d).join(name)));
    let on_path = std::env::var_os("PATH")
        .map(|p| {
            std::env::split_paths(&p)
                .map(|d| d.join(name))
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    beside
        .into_iter()
        .chain(fixed.into_iter().flatten())
        .chain(on_path)
        .find(|p| p.is_file())
        .ok_or(Error::MissingTool(name))
}

fn has_encoder(name: &str) -> bool {
    static LIST: OnceLock<String> = OnceLock::new();
    let list = LIST.get_or_init(|| {
        tool("ffmpeg")
            .ok()
            .and_then(|ff| {
                Command::new(ff)
                    .args(["-hide_banner", "-encoders"])
                    .output()
                    .ok()
            })
            .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
            .unwrap_or_default()
    });
    list.lines()
        .any(|l| l.split_whitespace().nth(1) == Some(name))
}

pub(crate) fn probe(path: &Path) -> Result<MediaInfo, Error> {
    let out = Command::new(tool("ffprobe")?)
        .args([
            "-v",
            "error",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
        ])
        .arg(path)
        .stdin(Stdio::null())
        .output()?;
    if !out.status.success() {
        return Err(Error::Tool {
            tool: "ffprobe",
            message: String::from_utf8_lossy(&out.stderr).trim().to_string(),
        });
    }
    let json: serde_json::Value = serde_json::from_slice(&out.stdout).map_err(|e| Error::Tool {
        tool: "ffprobe",
        message: e.to_string(),
    })?;
    let num =
        |v: &serde_json::Value| -> Option<f64> { v.as_f64().or_else(|| v.as_str()?.parse().ok()) };
    let streams = json["streams"].as_array().cloned().unwrap_or_default();
    let is = |s: &serde_json::Value, t: &str| s["codec_type"] == t;
    // Cover art in an MP3/M4A shows up as a one-frame "video" stream; ignore it.
    let video = streams
        .iter()
        .find(|s| is(s, "video") && s["disposition"]["attached_pic"].as_i64() != Some(1));
    let duration = num(&json["format"]["duration"])
        .or_else(|| {
            streams
                .iter()
                .filter_map(|s| num(&s["duration"]))
                .reduce(f64::max)
        })
        .unwrap_or(0.0);
    let size = video.and_then(|v| {
        let (w, h) = (v["width"].as_u64()? as u32, v["height"].as_u64()? as u32);
        let rotation = v["side_data_list"]
            .as_array()
            .and_then(|l| l.iter().find_map(|d| num(&d["rotation"])))
            .or_else(|| num(&v["tags"]["rotate"]))
            .unwrap_or(0.0);
        Some(match (rotation.abs().round() as i64) % 180 {
            90 => (h, w),
            _ => (w, h),
        })
    });
    Ok(MediaInfo {
        duration,
        size,
        has_audio: streams.iter().any(|s| is(s, "audio")),
    })
}

fn audio_target(f: Format) -> bool {
    f.kind() == Kind::Audio
}

fn video_target(f: Format) -> bool {
    matches!(
        f,
        Format::Mp4 | Format::Mov | Format::Mkv | Format::Webm | Format::Gif
    )
}

pub(crate) fn process(
    input: &Path,
    from: Format,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    // AVI is read, not written: keeping "the same format" means MP4.
    let to = opts.to.unwrap_or(if from == Format::Avi {
        Format::Mp4
    } else {
        from
    });
    let ok = match from.kind() {
        Kind::Audio => audio_target(to),
        _ => audio_target(to) || video_target(to),
    };
    if !ok {
        return Err(Error::Unsupported { from, to });
    }
    let info = probe(input)?;
    let make_video = video_target(to) && info.size.is_some();
    if video_target(to) && !make_video {
        return Err(Error::Unsupported { from, to });
    }
    if audio_target(to) && !info.has_audio {
        return Err(Error::InvalidOption("this file has no sound".into()));
    }

    // Which part to keep.
    let (start, length) = match opts.trim {
        Some(t) => {
            let end = t.end.min(info.duration);
            if !(t.start >= 0.0 && t.start < end && end - t.start >= 0.05) {
                return Err(Error::InvalidTrim(format!(
                    "{:.2}–{:.2} s does not fit in {:.2} s",
                    t.start, t.end, info.duration
                )));
            }
            (t.start, end - t.start)
        }
        None => (0.0, info.duration),
    };

    let mut args: Vec<String> = [
        "-hide_banner",
        "-nostdin",
        "-y",
        "-loglevel",
        "error",
        "-progress",
        "pipe:1",
        "-nostats",
    ]
    .map(String::from)
    .to_vec();
    if opts.trim.is_some() {
        args.extend([
            "-ss".into(),
            format!("{start:.3}"),
            "-t".into(),
            format!("{length:.3}"),
        ]);
    }
    args.extend(["-i".into(), input.to_string_lossy().into_owned()]);

    // Tags (title, artist) are part of a song; a video's metadata can hold the location.
    let keep_tags = from.kind() == Kind::Audio || opts.keep_metadata;
    args.extend([
        "-map_metadata".into(),
        if keep_tags { "0" } else { "-1" }.into(),
    ]);

    let mut audio_filters = Vec::new();
    let fade = (length / 4.0).min(1.5);
    if opts.fade_in {
        audio_filters.push(format!("afade=t=in:st=0:d={fade:.3}"));
    }
    if opts.fade_out {
        audio_filters.push(format!("afade=t=out:st={:.3}:d={fade:.3}", length - fade));
    }

    let audio_kbps = |default: u32| opts.audio_kbps.unwrap_or(default).clamp(16, 320);
    let aac = if has_encoder("aac_at") {
        "aac_at"
    } else {
        "aac"
    };

    if to == Format::Gif {
        args.extend([
            "-an".into(),
            "-vf".into(),
            "fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4".into(),
        ]);
    } else if make_video {
        args.extend([
            "-map".into(),
            "0:v:0".into(),
            "-map".into(),
            "0:a:0?".into(),
            "-sn".into(),
            "-dn".into(),
        ]);
        let sound_kbps = audio_kbps(128);

        // Email: fit in a size by choosing the bitrate (and a matching resolution).
        let mut resolution = opts.resolution;
        let mut bitrate = None;
        if let Some(bytes) = opts.target_bytes {
            let total = bytes as f64 * 8.0 * 0.92 / length.max(0.1) / 1000.0;
            let sound = if info.has_audio {
                sound_kbps.min(96) as f64
            } else {
                0.0
            };
            let v = (total - sound).max(120.0);
            let fitting = match v {
                v if v < 700.0 => 480,
                v if v < 1500.0 => 720,
                v if v < 4000.0 => 1080,
                _ => u32::MAX,
            };
            resolution = Some(resolution.unwrap_or(u32::MAX).min(fitting));
            bitrate = Some((v as u32, sound as u32));
        }
        let mut vf = Vec::new();
        if let Some(r) = resolution.filter(|&r| r != u32::MAX) {
            // Shorter side at most r; never scale up; keep even sizes for the encoders.
            vf.push(format!(
                "scale='if(gt(iw,ih),-2,min(iw,{r}))':'if(gt(iw,ih),min(ih,{r}),-2)'"
            ));
        }
        if !vf.is_empty() {
            args.extend(["-vf".into(), vf.join(",")]);
        }

        let hevc = opts.hevc || to == Format::Mov;
        match to {
            Format::Webm => args.extend(
                [
                    "-c:v",
                    "libvpx-vp9",
                    "-crf",
                    "33",
                    "-b:v",
                    "0",
                    "-row-mt",
                    "1",
                    "-deadline",
                    "good",
                    "-cpu-used",
                    "4",
                ]
                .map(String::from),
            ),
            _ if hevc && bitrate.is_none() && has_encoder("hevc_videotoolbox") => args.extend(
                ["-c:v", "hevc_videotoolbox", "-q:v", "50", "-tag:v", "hvc1"].map(String::from),
            ),
            _ if hevc && bitrate.is_none() => args.extend(
                [
                    "-c:v", "libx265", "-preset", "fast", "-crf", "28", "-tag:v", "hvc1",
                ]
                .map(String::from),
            ),
            // H.264 through macOS's own encoder when there is one: fast, and licensed by
            // Apple, so the app needs no x264 (GPL, patents). Quality 55 gives about the
            // size and sharpness of x264 at CRF 23.
            _ if has_encoder("h264_videotoolbox") => {
                args.extend(
                    [
                        "-c:v",
                        "h264_videotoolbox",
                        "-allow_sw",
                        "1",
                        "-pix_fmt",
                        "yuv420p",
                    ]
                    .map(String::from),
                );
                match bitrate {
                    Some((v, _)) => args.extend([
                        "-b:v".into(),
                        format!("{v}k"),
                        "-maxrate".into(),
                        format!("{}k", v * 3 / 2),
                        "-bufsize".into(),
                        format!("{}k", v * 2),
                    ]),
                    None => args.extend(["-q:v".into(), "55".into()]),
                }
            }
            _ => {
                args.extend(
                    ["-c:v", "libx264", "-preset", "fast", "-pix_fmt", "yuv420p"].map(String::from),
                );
                match bitrate {
                    Some((v, _)) => args.extend([
                        "-b:v".into(),
                        format!("{v}k"),
                        "-maxrate".into(),
                        format!("{}k", v * 3 / 2),
                        "-bufsize".into(),
                        format!("{}k", v * 2),
                    ]),
                    None => args.extend(["-crf".into(), "23".into()]),
                }
            }
        }
        let sound_kbps = bitrate.map(|(_, a)| a.max(48)).unwrap_or(sound_kbps);
        match to {
            Format::Webm => args.extend([
                "-c:a".into(),
                "libopus".into(),
                "-b:a".into(),
                format!("{}k", sound_kbps.min(128)),
            ]),
            _ => args.extend([
                "-c:a".into(),
                aac.into(),
                "-b:a".into(),
                format!("{sound_kbps}k"),
            ]),
        }
        if !audio_filters.is_empty() {
            args.extend(["-af".into(), audio_filters.join(",")]);
        }
        if matches!(to, Format::Mp4 | Format::Mov) {
            args.extend(["-movflags".into(), "+faststart".into()]);
        }
    } else {
        // Sound only.
        args.extend(["-vn".into(), "-sn".into(), "-dn".into()]);
        if opts.mono {
            args.extend(["-ac".into(), "1".into()]);
        }
        match to {
            Format::Mp3 => args.extend([
                "-c:a".into(),
                "libmp3lame".into(),
                "-b:a".into(),
                format!("{}k", audio_kbps(192)),
            ]),
            Format::M4a | Format::Aac => args.extend([
                "-c:a".into(),
                aac.into(),
                "-b:a".into(),
                format!("{}k", audio_kbps(192)),
            ]),
            Format::Ogg => args.extend([
                "-c:a".into(),
                "libopus".into(),
                "-b:a".into(),
                format!("{}k", audio_kbps(128)),
            ]),
            Format::Wav => args.extend(["-c:a".into(), "pcm_s16le".into()]),
            Format::Aiff => args.extend(["-c:a".into(), "pcm_s16be".into()]),
            Format::Flac => args.extend(["-c:a".into(), "flac".into()]),
            _ => return Err(Error::Unsupported { from, to }),
        }
        if !audio_filters.is_empty() {
            args.extend(["-af".into(), audio_filters.join(",")]);
        }
        if to == Format::M4a {
            args.extend(["-movflags".into(), "+faststart".into()]);
        }
    }

    let staged = Staged::new(single_output(input, to, opts)?);
    args.push(staged.path().to_string_lossy().into_owned());
    run_ffmpeg(&args, length, progress)?;
    if opts.only_if_smaller
        && std::fs::metadata(staged.path())?.len() >= std::fs::metadata(input)?.len()
    {
        return Err(Error::NoGain);
    }

    let out = staged.commit()?;
    let result = probe(&out).ok();
    Ok(Outcome {
        width: result.as_ref().and_then(|r| r.size).map(|s| s.0),
        height: result.as_ref().and_then(|r| r.size).map(|s| s.1),
        duration_seconds: result.map(|r| r.duration).or(Some(length)),
        ..Outcome::file(out)
    })
}

fn run_ffmpeg(args: &[String], length: f64, progress: &mut dyn FnMut(f64)) -> Result<(), Error> {
    let mut child = Command::new(tool("ffmpeg")?)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let pid = child.id();
    cancel::track_child(pid);

    // Read errors on a side thread so a chatty ffmpeg never blocks on a full pipe.
    let mut stderr = child.stderr.take().expect("piped");
    let errors = std::thread::spawn(move || {
        let mut s = String::new();
        let _ = stderr.read_to_string(&mut s);
        s
    });
    let stdout = child.stdout.take().expect("piped");
    for line in BufReader::new(stdout).lines().map_while(Result::ok) {
        if let Some(us) = line
            .strip_prefix("out_time_us=")
            .and_then(|v| v.trim().parse::<f64>().ok())
            && length > 0.0
        {
            progress((us / 1e6 / length).clamp(0.0, 1.0));
        }
    }
    let status = child.wait();
    cancel::untrack_child(pid);
    let errors = errors.join().unwrap_or_default();
    if !status?.success() {
        let message = errors
            .lines()
            .rev()
            .take(3)
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .collect::<Vec<_>>()
            .join(" ");
        return Err(Error::Tool {
            tool: "ffmpeg",
            message,
        });
    }
    progress(1.0);
    Ok(())
}
