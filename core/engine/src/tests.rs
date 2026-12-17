use super::*;
use image::codecs::jpeg::JpegEncoder;
use image::metadata::Orientation;
use image::{ImageDecoder, ImageEncoder, ImageReader, Rgb, RgbImage, Rgba, RgbaImage};

fn sample_png(dir: &Path) -> PathBuf {
    let path = dir.join("sample.png");
    RgbaImage::from_fn(64, 32, |x, y| Rgba([x as u8 * 4, y as u8 * 8, 128, 200]))
        .save(&path)
        .unwrap();
    path
}

/// A busy (hard to compress) opaque photo-like image.
fn sample_photo(dir: &Path, name: &str, w: u32, h: u32) -> PathBuf {
    let path = dir.join(name);
    RgbImage::from_fn(w, h, |x, y| {
        Rgb([(x * 7 + y * 3) as u8, (x ^ y) as u8, ((x * y) >> 3) as u8])
    })
    .save(&path)
    .unwrap();
    path
}

fn sample_jpeg(dir: &Path, name: &str, w: u32, h: u32, quality: u8) -> PathBuf {
    let png = sample_photo(dir, "tmp-source.png", w, h);
    let img = image::open(&png).unwrap();
    std::fs::remove_file(png).unwrap();
    let path = dir.join(name);
    let mut enc = JpegEncoder::new_with_quality(std::fs::File::create(&path).unwrap(), quality);
    enc.encode_image(&img).unwrap();
    path
}

/// Minimal little-endian EXIF (TIFF) chunk holding only an orientation tag.
fn exif_with_orientation(value: u16) -> Vec<u8> {
    let mut e = b"II*\0".to_vec();
    e.extend(8u32.to_le_bytes()); // first IFD right after the header
    e.extend(1u16.to_le_bytes()); // one entry
    e.extend(0x0112u16.to_le_bytes()); // Orientation
    e.extend(3u16.to_le_bytes()); // SHORT
    e.extend(1u32.to_le_bytes()); // count
    e.extend(value.to_le_bytes());
    e.extend([0, 0]); // pad value to 4 bytes
    e.extend(0u32.to_le_bytes()); // no next IFD
    e
}

/// A 40×20 JPEG stored sideways, with EXIF saying "rotate 90° clockwise".
fn sideways_jpeg(dir: &Path) -> PathBuf {
    let path = dir.join("phone.jpg");
    let img = RgbImage::from_fn(40, 20, |x, _| {
        if x < 20 {
            Rgb([255, 0, 0])
        } else {
            Rgb([0, 0, 255])
        }
    });
    let mut enc = JpegEncoder::new_with_quality(std::fs::File::create(&path).unwrap(), 95);
    enc.set_exif_metadata(exif_with_orientation(6)).unwrap();
    enc.write_image(img.as_raw(), 40, 20, image::ExtendedColorType::Rgb8)
        .unwrap();
    path
}

fn exif_of(path: &Path) -> Option<Vec<u8>> {
    let mut dec = ImageReader::open(path)
        .unwrap()
        .with_guessed_format()
        .unwrap()
        .into_decoder()
        .unwrap();
    dec.exif_metadata().unwrap()
}

fn opts(to: Format) -> Options {
    Options {
        to: Some(to),
        ..Options::default()
    }
}

#[test]
fn probe_reports_dimensions_and_targets() {
    let dir = tempfile::tempdir().unwrap();
    let info = probe(&sample_png(dir.path())).unwrap();
    assert_eq!(info.kind, Kind::Image);
    assert_eq!((info.width, info.height), (Some(64), Some(32)));
    assert!(info.convert_to.contains(&Format::Jpeg));
    assert!(!info.convert_to.contains(&Format::Png));
}

#[test]
fn converts_png_with_alpha_to_every_target() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_png(dir.path());
    // Text (recognised in the picture) has a test of its own.
    for to in convert_targets(Format::Png)
        .into_iter()
        .filter(|&f| f != Format::Txt)
    {
        let out = process(&input, &opts(to)).unwrap_or_else(|e| panic!("{to:?}: {e}"));
        assert_eq!(out.outputs[0].extension().unwrap(), to.extension());
        assert_eq!((out.width, out.height), (Some(64), Some(32)));
        let info = probe(&out.outputs[0]).unwrap();
        match to {
            Format::Pdf => assert_eq!(info.pages, Some(1)),
            _ => assert_eq!((info.width, info.height), (Some(64), Some(32)), "{to:?}"),
        }
    }
}

#[test]
fn broken_heic_cannot_be_read() {
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("photo.heic");
    std::fs::write(&input, b"not really heic").unwrap();
    let expected = if cfg!(target_os = "macos") {
        "decode_failed"
    } else {
        "unsupported"
    };
    assert_eq!(
        process(&input, &opts(Format::Jpeg)).unwrap_err().code(),
        expected
    );
}

#[test]
fn transparency_becomes_white_in_jpeg() {
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("logo.png");
    RgbaImage::from_pixel(8, 8, Rgba([0, 0, 0, 0]))
        .save(&input)
        .unwrap();
    let out = process(&input, &opts(Format::Jpeg)).unwrap();
    let px = image::open(&out.outputs[0]).unwrap().to_rgb8();
    assert!(
        px.pixels().all(|p| p.0.iter().all(|&c| c > 245)),
        "expected white, got {:?}",
        px.get_pixel(0, 0)
    );
}

#[test]
fn email_preset_shrinks_to_2048_and_names_file() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_photo(dir.path(), "big.png", 4000, 3000);
    let mut o = Preset::Email.options(Format::Png).unwrap();
    o.suffix = Some("small".into());
    let out = process(&input, &o).unwrap();
    assert_eq!(out.outputs[0], dir.path().join("big (small).jpg"));
    assert_eq!((out.width, out.height), (Some(2048), Some(1536)));
    assert!(
        std::fs::metadata(&out.outputs[0]).unwrap().len()
            < std::fs::metadata(&input).unwrap().len()
    );
}

#[test]
fn shrinking_never_scales_up() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_photo(dir.path(), "small.png", 800, 600);
    let out = process(&input, &Preset::Messages.options(Format::Png).unwrap()).unwrap();
    assert_eq!((out.width, out.height), (Some(800), Some(600)));
}

#[test]
fn web_preset_writes_lossy_webp() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_photo(dir.path(), "site.png", 400, 300);
    let out = process(&input, &Preset::Web.options(Format::Png).unwrap()).unwrap();
    let bytes = std::fs::read(&out.outputs[0]).unwrap();
    assert_eq!(&bytes[0..4], b"RIFF");
    assert_eq!(&bytes[12..16], b"VP8 ", "lossy WebP chunk");
    assert_eq!(out.outputs[0].extension().unwrap(), "webp");
}

#[test]
fn smart_preset_keeps_size_and_lossy_format() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_jpeg(dir.path(), "photo.jpg", 300, 200, 98);
    let mut o = Preset::Smart.options(Format::Jpeg).unwrap();
    o.suffix = Some("small".into());
    let out = process(&input, &o).unwrap();
    assert_eq!(out.outputs[0], dir.path().join("photo (small).jpg"));
    assert_eq!((out.width, out.height), (Some(300), Some(200)));
    assert_eq!(
        Preset::Smart.options(Format::Bmp).unwrap().to,
        Some(Format::Png)
    );
}

#[test]
fn crop_rect_takes_exact_pixels() {
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("grid.png");
    let src = RgbImage::from_fn(50, 40, |x, y| Rgb([x as u8, y as u8, 0]));
    src.save(&input).unwrap();
    let o = Options {
        crop: Some(Crop::Rect {
            x: 10,
            y: 5,
            width: 20,
            height: 30,
        }),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    assert_eq!((out.width, out.height), (Some(20), Some(30)));
    let got = image::open(&out.outputs[0]).unwrap().to_rgb8();
    assert_eq!(got.get_pixel(0, 0), &Rgb([10, 5, 0]));
    assert_eq!(got.get_pixel(19, 29), &Rgb([29, 34, 0]));
    // Same format, no suffix: written next to the original, which stays.
    assert_eq!(out.outputs[0], dir.path().join("grid (1).png"));
}

#[test]
fn crop_outside_the_image_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_png(dir.path());
    let o = Options {
        crop: Some(Crop::Rect {
            x: 50,
            y: 0,
            width: 20,
            height: 10,
        }),
        ..Options::default()
    };
    assert_eq!(process(&input, &o).unwrap_err().code(), "invalid_crop");
    // Nothing half-written is left behind.
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
}

#[test]
fn crop_ratio_takes_largest_centred_area() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_png(dir.path()); // 64×32
    let o = Options {
        crop: Some(Crop::Ratio {
            width: 16,
            height: 9,
        }),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    assert_eq!((out.width, out.height), (Some(56), Some(32)));
    let o = Options {
        crop: Some(Crop::Ratio {
            width: 1,
            height: 1,
        }),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    assert_eq!((out.width, out.height), (Some(32), Some(32)));
}

#[test]
fn rotated_phone_photo_is_turned_upright() {
    let dir = tempfile::tempdir().unwrap();
    let input = sideways_jpeg(dir.path());
    let info = probe(&input).unwrap();
    assert_eq!(
        (info.width, info.height),
        (Some(20), Some(40)),
        "probe reports upright size"
    );

    let out = process(&input, &opts(Format::Png)).unwrap();
    let img = image::open(&out.outputs[0]).unwrap().to_rgb8();
    assert_eq!(img.dimensions(), (20, 40));
    // Rotated 90° clockwise: the red left half ends up on top.
    assert!(img.get_pixel(10, 5).0[0] > 200 && img.get_pixel(10, 35).0[2] > 200);
}

#[test]
fn metadata_is_dropped_unless_asked() {
    let dir = tempfile::tempdir().unwrap();
    let input = sideways_jpeg(dir.path());

    let stripped = process(&input, &opts(Format::Jpeg)).unwrap();
    assert_eq!(exif_of(&stripped.outputs[0]), None);

    let kept = Options {
        keep_metadata: true,
        ..opts(Format::Jpeg)
    };
    let kept = process(&input, &kept).unwrap();
    let exif = exif_of(&kept.outputs[0]).expect("EXIF kept");
    // Pixels are already upright, so viewers must not rotate them again.
    assert_eq!(
        Orientation::from_exif_chunk(&exif),
        Some(Orientation::NoTransforms)
    );
}

#[test]
fn smart_preset_refuses_to_make_files_bigger() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_jpeg(dir.path(), "tiny.jpg", 300, 200, 40);
    let err = process(&input, &Preset::Smart.options(Format::Jpeg).unwrap()).unwrap_err();
    assert_eq!(err.code(), "no_gain");
    assert_eq!(
        std::fs::read_dir(dir.path()).unwrap().count(),
        1,
        "nothing left behind"
    );
}

#[test]
fn image_becomes_one_page_pdf() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_photo(dir.path(), "scan.png", 600, 800);
    let out = process(&input, &opts(Format::Pdf)).unwrap();
    assert_eq!(out.outputs[0].extension().unwrap(), "pdf");
    assert_eq!(probe(&out.outputs[0]).unwrap().pages, Some(1));
}

// ---------- HEIC / AVIF (macOS) ----------

#[cfg(target_os = "macos")]
#[test]
fn heic_round_trip_keeps_size_and_turns_upright() {
    let dir = tempfile::tempdir().unwrap();
    // A sideways phone photo, saved as HEIC by macOS itself.
    let jpeg = sideways_jpeg(dir.path());
    let heic = dir.path().join("phone.heic");
    let status = std::process::Command::new("/usr/bin/sips")
        .args(["-s", "format", "heic"])
        .arg(&jpeg)
        .arg("--out")
        .arg(&heic)
        .output()
        .unwrap();
    assert!(status.status.success());

    let info = probe(&heic).unwrap();
    assert_eq!((info.width, info.height), (Some(20), Some(40)));
    assert!(info.convert_to.contains(&Format::Jpeg));

    let out = process(&heic, &opts(Format::Jpeg)).unwrap();
    assert_eq!((out.width, out.height), (Some(20), Some(40)));
    let img = image::open(&out.outputs[0]).unwrap().to_rgb8();
    assert!(
        img.get_pixel(10, 5).0[0] > 180,
        "red on top after turning upright"
    );

    let back = process(&out.outputs[0], &opts(Format::Heic)).unwrap();
    assert_eq!(probe(&back.outputs[0]).unwrap().format, Format::Heic);
}

// ---------- PDF ----------

/// A PDF with `pages` pages, each saying "Page N"; page 1 also holds a big photo.
fn sample_pdf(dir: &Path, pages: u32) -> PathBuf {
    use lopdf::{Document, Object, Stream, dictionary};
    let mut doc = Document::with_version("1.5");
    let pages_id = doc.new_object_id();
    let font = doc.add_object(dictionary! {
        "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Helvetica",
    });
    let photo = RgbImage::from_fn(2400, 1800, |x, y| {
        Rgb([(x * 7 + y * 3) as u8, (x ^ y) as u8, ((x * y) >> 3) as u8])
    });
    let mut jpeg = Vec::new();
    JpegEncoder::new_with_quality(&mut jpeg, 95)
        .encode_image(&photo)
        .unwrap();
    let picture = doc.add_object(Stream::new(
        dictionary! {
            "Type" => "XObject", "Subtype" => "Image", "Width" => 2400, "Height" => 1800,
            "ColorSpace" => "DeviceRGB", "BitsPerComponent" => 8, "Filter" => "DCTDecode",
        },
        jpeg,
    ));
    let mut kids = Vec::new();
    for n in 1..=pages {
        let mut ops = format!("BT /F1 24 Tf 72 720 Td (Page {n}) Tj ET");
        if n == 1 {
            ops.push_str(" q 400 0 0 300 100 300 cm /Im0 Do Q");
        }
        let content = doc.add_object(Stream::new(dictionary! {}, ops.into_bytes()));
        let page = doc.add_object(dictionary! {
            "Type" => "Page", "Parent" => pages_id, "Contents" => content,
            "MediaBox" => vec![0.into(), 0.into(), 595.into(), 842.into()],
            "Resources" => dictionary! {
                "Font" => dictionary! { "F1" => font },
                "XObject" => dictionary! { "Im0" => picture },
            },
        });
        kids.push(Object::Reference(page));
    }
    doc.objects.insert(
        pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages", "Kids" => kids, "Count" => pages as i64,
        }),
    );
    let catalog = doc.add_object(dictionary! { "Type" => "Catalog", "Pages" => pages_id });
    doc.trailer.set("Root", catalog);
    let path = dir.join("contract.pdf");
    doc.save(&path).unwrap();
    path
}

fn page_texts(path: &Path) -> Vec<String> {
    pdf_extract::extract_text_by_pages(path)
        .unwrap()
        .into_iter()
        .map(|t| t.trim().to_string())
        .collect()
}

#[test]
fn pdf_probe_counts_pages() {
    let dir = tempfile::tempdir().unwrap();
    let info = probe(&sample_pdf(dir.path(), 4)).unwrap();
    assert_eq!(info.kind, Kind::Pdf);
    assert_eq!(info.pages, Some(4));
    assert_eq!(
        info.convert_to,
        vec![Format::Jpeg, Format::Png, Format::Txt]
    );
}

#[test]
fn pdf_keep_and_remove_pages() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 5);

    let keep = Options {
        pages: Some(Pages::Keep(vec![2, 4])),
        ..Options::default()
    };
    let out = process(&input, &keep).unwrap();
    assert_eq!(page_texts(&out.outputs[0]), vec!["Page 2", "Page 4"]);

    let remove = Options {
        pages: Some(Pages::Remove(vec![1, 5])),
        ..Options::default()
    };
    let out = process(&input, &remove).unwrap();
    assert_eq!(
        page_texts(&out.outputs[0]),
        vec!["Page 2", "Page 3", "Page 4"]
    );

    let bad = Options {
        pages: Some(Pages::Keep(vec![9])),
        ..Options::default()
    };
    assert_eq!(process(&input, &bad).unwrap_err().code(), "invalid_pages");
    let none_left = Options {
        pages: Some(Pages::Remove(vec![1, 2, 3, 4, 5])),
        ..Options::default()
    };
    assert_eq!(
        process(&input, &none_left).unwrap_err().code(),
        "invalid_pages"
    );
}

#[test]
fn pdf_split_makes_one_file_per_page() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 3);
    let out = process(
        &input,
        &Options {
            pages: Some(Pages::Split),
            ..Options::default()
        },
    )
    .unwrap();
    assert_eq!(out.outputs.len(), 3);
    assert_eq!(out.outputs[1], dir.path().join("contract (page 2).pdf"));
    assert_eq!(page_texts(&out.outputs[2]), vec!["Page 3"]);
}

#[test]
fn pdf_cut_into_parts() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 7);
    let o = Options {
        pages: Some(Pages::SplitAt(vec![6, 3])),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    let names: Vec<_> = out
        .outputs
        .iter()
        .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
        .collect();
    assert_eq!(
        names,
        [
            "contract (p. 1-2).pdf",
            "contract (p. 3-5).pdf",
            "contract (p. 6-7).pdf"
        ]
    );
    assert_eq!(
        page_texts(&out.outputs[1]),
        vec!["Page 3", "Page 4", "Page 5"]
    );

    let last_alone = Options {
        pages: Some(Pages::SplitAt(vec![7])),
        ..Options::default()
    };
    let out = process(&input, &last_alone).unwrap();
    assert_eq!(out.outputs[1], dir.path().join("contract (p. 7).pdf"));

    for bad in [vec![1], vec![8], vec![]] {
        let o = Options {
            pages: Some(Pages::SplitAt(bad)),
            ..Options::default()
        };
        assert_eq!(process(&input, &o).unwrap_err().code(), "invalid_pages");
    }
}

#[test]
fn pdf_page_list_parsing() {
    assert_eq!(
        Pages::parse_list("1, 3,5-7,3").unwrap(),
        vec![1, 3, 5, 6, 7]
    );
    assert!(Pages::parse_list("0").is_err());
    assert!(Pages::parse_list("4-2").is_err());
    assert!(Pages::parse_list("x").is_err());
}

#[test]
fn pdf_shrink_reduces_pictures() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 2);
    let out = process(&input, &Preset::Screen.options(Format::Pdf).unwrap()).unwrap();
    let (before, after) = (
        std::fs::metadata(&input).unwrap().len(),
        std::fs::metadata(&out.outputs[0]).unwrap().len(),
    );
    assert!(after < before / 2, "{before} → {after}");
    assert_eq!(
        page_texts(&out.outputs[0]),
        vec!["Page 1", "Page 2"],
        "text untouched"
    );
}

#[test]
fn pdf_pages_become_images() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 2);
    let o = Options {
        to: Some(Format::Png),
        dpi: Some(72),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    assert_eq!(out.outputs.len(), 2);
    assert_eq!(out.outputs[0], dir.path().join("contract (page 1).png"));
    let page = image::open(&out.outputs[0]).unwrap().to_rgb8();
    assert_eq!(page.dimensions(), (595, 842));
    // White paper with the photo drawn on it.
    assert_eq!(page.get_pixel(5, 5), &Rgb([255, 255, 255]));
    assert_ne!(page.get_pixel(300, 842 - 450), &Rgb([255, 255, 255]));
}

#[test]
fn pdf_text_is_extracted() {
    let dir = tempfile::tempdir().unwrap();
    let input = sample_pdf(dir.path(), 2);
    let out = process(&input, &opts(Format::Txt)).unwrap();
    let text = std::fs::read_to_string(&out.outputs[0]).unwrap();
    assert!(
        text.contains("Page 1") && text.contains("Page 2"),
        "{text:?}"
    );
}

// ---------- Audio / video (need ffmpeg) ----------

fn ffmpeg_available() -> bool {
    std::process::Command::new("ffmpeg")
        .arg("-version")
        .output()
        .is_ok()
        || Path::new("/opt/homebrew/bin/ffmpeg").exists()
}

fn ffmpeg_bin() -> &'static str {
    if Path::new("/opt/homebrew/bin/ffmpeg").exists() {
        "/opt/homebrew/bin/ffmpeg"
    } else {
        "ffmpeg"
    }
}

fn make_media(dir: &Path, name: &str, args: &[&str]) -> PathBuf {
    let path = dir.join(name);
    let out = std::process::Command::new(ffmpeg_bin())
        .args(["-hide_banner", "-loglevel", "error", "-y"])
        .args(args)
        .arg(&path)
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    path
}

fn sample_audio(dir: &Path) -> PathBuf {
    make_media(
        dir,
        "interview.wav",
        &[
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=6",
            "-ac",
            "2",
        ],
    )
}

fn sample_video(dir: &Path) -> PathBuf {
    make_media(
        dir,
        "clip.mov",
        &[
            "-f",
            "lavfi",
            "-i",
            "testsrc2=size=1280x720:rate=25:duration=4",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=330:duration=4",
            "-c:v",
            "libx264",
            "-preset",
            "ultrafast",
            "-crf",
            "10",
            "-c:a",
            "aac",
            "-shortest",
        ],
    )
}

#[test]
fn audio_probe_and_convert() {
    if !ffmpeg_available() {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let input = sample_audio(dir.path());
    let info = probe(&input).unwrap();
    assert_eq!(info.kind, Kind::Audio);
    assert!((info.duration_seconds.unwrap() - 6.0).abs() < 0.1);

    for to in [
        Format::Mp3,
        Format::M4a,
        Format::Flac,
        Format::Ogg,
        Format::Aiff,
    ] {
        let out = process(&input, &opts(to)).unwrap_or_else(|e| panic!("{to:?}: {e}"));
        let back = probe(&out.outputs[0]).unwrap();
        assert!((back.duration_seconds.unwrap() - 6.0).abs() < 0.2, "{to:?}");
    }
}

#[test]
fn audio_trim_with_fades_and_progress() {
    if !ffmpeg_available() {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let input = sample_audio(dir.path());
    let o = Options {
        trim: Some(Trim {
            start: 1.0,
            end: 3.5,
        }),
        fade_in: true,
        fade_out: true,
        suffix: Some("clip".into()),
        ..Options::default()
    };
    let mut seen = Vec::new();
    let out = process_with_progress(&input, &o, &mut |p| seen.push(p)).unwrap();
    assert_eq!(out.outputs[0], dir.path().join("interview (clip).wav"));
    assert!((out.duration_seconds.unwrap() - 2.5).abs() < 0.05);
    assert_eq!(seen.last(), Some(&1.0));

    let bad = Options {
        trim: Some(Trim {
            start: 5.0,
            end: 2.0,
        }),
        ..Options::default()
    };
    assert_eq!(process(&input, &bad).unwrap_err().code(), "invalid_trim");
}

#[test]
fn audio_speech_preset_is_small_mono() {
    if !ffmpeg_available() {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let input = sample_audio(dir.path());
    let out = process(&input, &Preset::SpeechMono.options(Format::Wav).unwrap()).unwrap();
    assert_eq!(out.outputs[0].extension().unwrap(), "m4a");
    // 6 s at 32 kbit/s is about 24 kB.
    assert!(std::fs::metadata(&out.outputs[0]).unwrap().len() < 40_000);
}

#[test]
fn video_presets_and_targets() {
    if !ffmpeg_available() {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let input = sample_video(dir.path());
    let info = probe(&input).unwrap();
    assert_eq!(
        (info.width, info.height, info.has_audio),
        (Some(1280), Some(720), Some(true))
    );

    let small = process(&input, &Preset::Messages.options(Format::Mov).unwrap()).unwrap();
    assert_eq!(small.outputs[0].extension().unwrap(), "mp4");
    assert_eq!(small.height, Some(720), "already 720p: not scaled up");

    let o = Options {
        resolution: Some(360),
        to: Some(Format::Mp4),
        ..Options::default()
    };
    let out = process(&input, &o).unwrap();
    assert_eq!((out.width, out.height), (Some(640), Some(360)));

    let email = Options {
        target_bytes: Some(300_000),
        to: Some(Format::Mp4),
        ..Options::default()
    };
    let out = process(&input, &email).unwrap();
    assert!(std::fs::metadata(&out.outputs[0]).unwrap().len() < 330_000);

    let gif = process(&input, &opts(Format::Gif)).unwrap();
    assert_eq!(gif.outputs[0].extension().unwrap(), "gif");
    let img = image::open(&gif.outputs[0]).unwrap();
    assert_eq!(img.width(), 480);

    let sound = process(&input, &opts(Format::M4a)).unwrap();
    let s = probe(&sound.outputs[0]).unwrap();
    assert_eq!((s.kind, s.width), (Kind::Audio, None));

    let clip = Options {
        trim: Some(Trim {
            start: 1.0,
            end: 2.0,
        }),
        ..Options::default()
    };
    let out = process(&input, &clip).unwrap();
    assert!((out.duration_seconds.unwrap() - 1.0).abs() < 0.1);
}

// MARK: Archives

/// A tiny RAR (v4, stored) holding `notities.txt`; RAR files can't be made with free tools.
const SAMPLE_RAR: &str = "526172211a0700cf907300000d0000000000000042ad7400802c000e0000000e0000000250dec2b600608c5a14300c00200000006e6f7469746965732e74787468616c6c6f20756974207261720ac43d7b00400700";

fn hex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

/// A folder `Reis` with two photos and a note, for packing.
fn sample_tree(dir: &Path) -> PathBuf {
    let root = dir.join("bron");
    std::fs::create_dir_all(root.join("Reis/dag 1")).unwrap();
    std::fs::write(root.join("Reis/notitie.txt"), "café om 9 uur").unwrap();
    std::fs::write(root.join("Reis/dag 1/a.bin"), vec![7u8; 50_000]).unwrap();
    std::fs::write(root.join("Reis/dag 1/b.bin"), vec![9u8; 20_000]).unwrap();
    root
}

/// Packs `what` (inside `from`) with bsdtar; `format` like "zip", "7zip", "gnutar".
fn pack(from: &Path, what: &str, out: &Path, format: &str, extra: &[&str]) {
    let status = std::process::Command::new("/usr/bin/bsdtar")
        .args(["--format", format])
        .args(extra)
        .arg("-cf")
        .arg(out)
        .arg("-C")
        .arg(from)
        .arg(what)
        .stdin(std::process::Stdio::null())
        .status()
        .unwrap();
    assert!(status.success());
}

fn leftovers(dir: &Path) -> Vec<String> {
    std::fs::read_dir(dir)
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| n.starts_with(".qc-partial"))
        .collect()
}

#[test]
fn archive_probe_lists_contents() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path());
    let zip = dir.path().join("reis.zip");
    pack(&src, "Reis", &zip, "zip", &[]);
    let info = probe(&zip).unwrap();
    assert_eq!(info.kind, Kind::Archive);
    assert_eq!(info.files, Some(3));
    assert_eq!(
        info.unpacked_bytes,
        Some(70_000 + "café om 9 uur".len() as u64)
    );
    assert_eq!(info.contents.as_deref(), Some(&["Reis/".to_string()][..]));
    assert!(info.convert_to.is_empty() && info.presets.is_empty());

    assert_eq!(Format::from_path(Path::new("x.tar.gz")), Some(Format::Tar));
    assert_eq!(Format::from_path(Path::new("x.TGZ")), Some(Format::Tar));
    assert_eq!(Format::from_path(Path::new("log.gz")), None);
}

#[test]
fn archive_with_one_folder_unpacks_to_that_folder() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path());
    for (name, format) in [
        ("reis.zip", "zip"),
        ("reis.7z", "7zip"),
        ("reis.tar", "gnutar"),
    ] {
        let archive = dir.path().join(name);
        pack(&src, "Reis", &archive, format, &[]);
        let mut fractions = Vec::new();
        let out = process_with_progress(&archive, &Options::default(), &mut |f| fractions.push(f))
            .unwrap();
        let folder = &out.outputs[0];
        assert_eq!(folder.parent(), Some(dir.path()));
        assert!(
            folder
                .file_name()
                .unwrap()
                .to_string_lossy()
                .starts_with("Reis"),
            "{name}: {folder:?}"
        );
        assert_eq!(
            std::fs::read_to_string(folder.join("notitie.txt")).unwrap(),
            "café om 9 uur"
        );
        assert_eq!(
            std::fs::read(folder.join("dag 1/a.bin")).unwrap().len(),
            50_000
        );
        assert_eq!(fractions.last(), Some(&1.0));
    }
    // Names already taken get a counter, nothing is overwritten.
    assert!(dir.path().join("Reis (1)").is_dir() && dir.path().join("Reis (2)").is_dir());
    assert!(leftovers(dir.path()).is_empty());
}

#[test]
fn archive_with_loose_files_gets_its_own_folder() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path()).join("Reis");
    let archive = dir.path().join("Vakantie 2026.tar.gz");
    pack(&src, ".", &archive, "gnutar", &["-z"]);
    let out = process(&archive, &Options::default()).unwrap();
    assert_eq!(out.outputs, [dir.path().join("Vakantie 2026")]);
    assert!(out.outputs[0].join("dag 1/b.bin").is_file());
    assert!(out.outputs[0].join("notitie.txt").is_file());
}

#[test]
fn rar_with_one_file_unpacks_to_that_file() {
    let dir = tempfile::tempdir().unwrap();
    let rar = dir.path().join("post.rar");
    std::fs::write(&rar, hex(SAMPLE_RAR)).unwrap();
    let out = process(&rar, &Options::default()).unwrap();
    assert_eq!(out.outputs, [dir.path().join("notities.txt")]);
    assert_eq!(
        std::fs::read_to_string(&out.outputs[0]).unwrap(),
        "hallo uit rar\n"
    );
    // A second time: "notities (1).txt", counter before the extension.
    let again = process(&rar, &Options::default()).unwrap();
    assert_eq!(again.outputs, [dir.path().join("notities (1).txt")]);

    let into = dir.path().join("elders");
    let elsewhere = process(
        &rar,
        &Options {
            output: Some(into.clone()),
            ..Options::default()
        },
    )
    .unwrap();
    assert_eq!(elsewhere.outputs, [into.join("notities.txt")]);
}

#[test]
fn locked_broken_and_hostile_archives_are_refused() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path());
    let locked = dir.path().join("geheim.zip");
    pack(
        &src,
        "Reis",
        &locked,
        "zip",
        &["--options", "zip:encryption=zipcrypt", "--passphrase", "x"],
    );
    let err = process(&locked, &Options::default()).unwrap_err();
    assert_eq!(err.code(), "locked", "{err}");

    let broken = dir.path().join("kapot.zip");
    std::fs::write(&broken, b"PK\x03\x04 not really a zip").unwrap();
    assert_eq!(
        process(&broken, &Options::default()).unwrap_err().code(),
        "archive_failed"
    );

    // A zip that tries to write outside the folder ("zip slip").
    let inner = dir.path().join("diep/binnen");
    std::fs::create_dir_all(&inner).unwrap();
    let evil = std::process::Command::new("/usr/bin/bsdtar")
        .args(["--format", "zip", "-cf"])
        .arg(inner.join("kwaad.zip"))
        .args(["-s", ",^,../../,", "-C"])
        .arg(&src)
        .arg("Reis/notitie.txt")
        .status()
        .unwrap();
    assert!(evil.success());
    assert!(process(&inner.join("kwaad.zip"), &Options::default()).is_err());
    assert!(!dir.path().join("Reis").exists());
    assert!(!dir.path().join("diep/Reis").exists());

    for d in [dir.path(), inner.as_path()] {
        assert!(leftovers(d).is_empty(), "{:?}", leftovers(d));
    }
}

#[cfg(target_os = "macos")]
#[test]
fn zip_with_password_unpacks_with_the_right_one() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path());
    for (name, method) in [("oud.zip", "zipcrypt"), ("aes.zip", "aes256")] {
        let zip = dir.path().join(name);
        let encryption = format!("zip:encryption={method}");
        pack(
            &src,
            "Reis",
            &zip,
            "zip",
            &["--options", &encryption, "--passphrase", "geheim"],
        );
        let with = |password: &str| Options {
            password: Some(password.into()),
            ..Options::default()
        };
        assert_eq!(
            process(&zip, &Options::default()).unwrap_err().code(),
            "locked"
        );
        assert_eq!(
            process(&zip, &with("fout")).unwrap_err().code(),
            "wrong_password",
            "{name}"
        );
        assert!(leftovers(dir.path()).is_empty());

        let mut fractions = Vec::new();
        let out = process_with_progress(&zip, &with("geheim"), &mut |f| fractions.push(f)).unwrap();
        let folder = &out.outputs[0];
        assert_eq!(
            std::fs::read_to_string(folder.join("notitie.txt")).unwrap(),
            "café om 9 uur"
        );
        assert_eq!(
            std::fs::read(folder.join("dag 1/a.bin")).unwrap(),
            vec![7u8; 50_000]
        );
        assert!(fractions.len() > 1 && fractions.last() == Some(&1.0));
    }
}

#[cfg(target_os = "macos")]
#[test]
fn downloaded_archive_passes_its_quarantine_on() {
    let dir = tempfile::tempdir().unwrap();
    let src = sample_tree(dir.path());
    let zip = dir.path().join("download.zip");
    pack(&src, "Reis", &zip, "zip", &[]);
    let mark = "0083;6767a1b2;Safari;";
    assert!(
        std::process::Command::new("/usr/bin/xattr")
            .args(["-w", "com.apple.quarantine", mark])
            .arg(&zip)
            .status()
            .unwrap()
            .success()
    );
    let out = process(&zip, &Options::default()).unwrap();
    let read = |p: &Path| {
        let o = std::process::Command::new("/usr/bin/xattr")
            .args(["-p", "com.apple.quarantine"])
            .arg(p)
            .output()
            .unwrap();
        String::from_utf8_lossy(&o.stdout).trim().to_string()
    };
    assert_eq!(read(&out.outputs[0]), mark);
    assert_eq!(read(&out.outputs[0].join("dag 1/a.bin")), mark);
}

/// Files that refuse the mark (access rule, locked, read-only, in a hidden-away
/// folder) must not slip past Gatekeeper.
#[cfg(target_os = "macos")]
#[test]
fn archive_cannot_dodge_the_quarantine() {
    let dir = tempfile::tempdir().unwrap();
    let app = dir.path().join("bron/App");
    std::fs::create_dir_all(app.join("map")).unwrap();
    let files = ["rule", "locked", "readonly", "map/tool"];
    for f in files {
        std::fs::write(app.join(f), "#!/bin/sh\n").unwrap();
    }
    let sh = |program: &str, args: &[&str], path: &Path| {
        let o = std::process::Command::new(program)
            .args(args)
            .arg(path)
            .output()
            .unwrap();
        (
            o.status.success(),
            String::from_utf8_lossy(&o.stdout).trim().to_string(),
        )
    };
    let deny = "everyone deny writeextattr,writeattr,delete,writesecurity";
    assert!(sh("/bin/chmod", &["+a", deny], &app.join("rule")).0);
    assert!(sh("/bin/chmod", &["+a", deny], &app.join("map")).0);
    assert!(sh("/bin/chmod", &["555"], &app.join("readonly")).0);
    assert!(sh("/usr/bin/chflags", &["uchg"], &app.join("locked")).0);
    let tar = dir.path().join("download.tar");
    pack(&dir.path().join("bron"), "App", &tar, "pax", &[]);
    assert!(sh("/usr/bin/chflags", &["nouchg"], &app.join("locked")).0);
    assert!(sh("/bin/chmod", &["-N"], &app.join("rule")).0);
    assert!(sh("/bin/chmod", &["-N"], &app.join("map")).0);

    let mark = "0083;6767a1b2;Safari;";
    assert!(
        sh(
            "/usr/bin/xattr",
            &["-w", "com.apple.quarantine", mark],
            &tar
        )
        .0
    );
    let out = process(&tar, &Options::default())
        .unwrap()
        .outputs
        .remove(0);
    for f in files {
        let (_, got) = sh(
            "/usr/bin/xattr",
            &["-p", "com.apple.quarantine"],
            &out.join(f),
        );
        assert_eq!(got, mark, "{f}");
    }
    let mode = std::fs::metadata(out.join("readonly")).unwrap();
    assert_eq!(
        std::os::unix::fs::PermissionsExt::mode(&mode.permissions()) & 0o777,
        0o555,
        "keeps its own permissions"
    );
    assert!(leftovers(dir.path()).is_empty());
}

// MARK: Files made to overwhelm the Mac

/// A PNG that only says how large it is: enough to refuse it.
fn png_header(dir: &Path, w: u32, h: u32) -> PathBuf {
    let path = dir.join("bomb.png");
    let mut png = std::fs::read(sample_png(dir)).unwrap();
    png[16..20].copy_from_slice(&w.to_be_bytes());
    png[20..24].copy_from_slice(&h.to_be_bytes());
    let crc = png[12..29].iter().fold(!0u32, |crc, &b| {
        (0..8).fold(crc ^ b as u32, |c, _| {
            (c >> 1) ^ (0xEDB8_8320 & (c & 1).wrapping_neg())
        })
    });
    png[29..33].copy_from_slice(&(!crc).to_be_bytes());
    std::fs::write(&path, png).unwrap();
    path
}

#[test]
fn refuses_a_picture_that_takes_all_memory() {
    let dir = tempfile::tempdir().unwrap();
    let bomb = png_header(dir.path(), 60_000, 60_000);
    let err = process(&bomb, &opts(Format::Jpeg)).unwrap_err();
    assert_eq!(err.code(), "too_large", "{err}");
    assert!(!dir.path().join("bomb.jpg").exists() && leftovers(dir.path()).is_empty());
}

#[test]
fn draws_a_huge_page_smaller() {
    let dir = tempfile::tempdir().unwrap();
    let pdf = pdf_with_inherited_resources(dir.path(), "poster.pdf", 1);
    let mut doc = lopdf::Document::load(&pdf).unwrap();
    for page in doc.get_pages().into_values().collect::<Vec<_>>() {
        let size = vec![0.into(), 0.into(), 100_000.into(), 2_000.into()];
        doc.get_dictionary_mut(page).unwrap().set("MediaBox", size);
    }
    doc.save(&pdf).unwrap();
    let out = process(&pdf, &opts(Format::Jpeg)).unwrap();
    // (These pages are turned a quarter.)
    assert!((31_000..=32_000).contains(&out.height.unwrap()));
    assert!((600..=700).contains(&out.width.unwrap()));
}

// MARK: Merging, turning pages, text recognition

/// A PDF whose pages take their size and fonts from the page tree (allowed, and common).
fn pdf_with_inherited_resources(dir: &Path, name: &str, pages: u32) -> PathBuf {
    use lopdf::{Document, Object, Stream, dictionary};
    let mut doc = Document::with_version("1.5");
    let pages_id = doc.new_object_id();
    let font = doc.add_object(dictionary! {
        "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Helvetica",
    });
    let mut kids = Vec::new();
    for n in 1..=pages {
        let ops = format!("BT /F1 24 Tf 72 720 Td (Inherited {n}) Tj ET");
        let content = doc.add_object(Stream::new(dictionary! {}, ops.into_bytes()));
        kids.push(Object::Reference(doc.add_object(dictionary! {
            "Type" => "Page", "Parent" => pages_id, "Contents" => content,
        })));
    }
    doc.objects.insert(
        pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages", "Kids" => kids, "Count" => pages as i64,
            "MediaBox" => vec![0.into(), 0.into(), 612.into(), 792.into()],
            "Resources" => dictionary! { "Font" => dictionary! { "F1" => font } },
            "Rotate" => 90,
        }),
    );
    let catalog = doc.add_object(dictionary! { "Type" => "Catalog", "Pages" => pages_id });
    doc.trailer.set("Root", catalog);
    let path = dir.join(name);
    doc.save(&path).unwrap();
    path
}

fn rotations(path: &Path) -> Vec<i64> {
    let doc = lopdf::Document::load(path).unwrap();
    doc.get_pages()
        .values()
        .map(|&id| {
            let mut dict = doc.get_dictionary(id).unwrap();
            loop {
                if let Ok(r) = dict.get(b"Rotate") {
                    break r.as_i64().unwrap();
                }
                match dict.get(b"Parent").and_then(lopdf::Object::as_reference) {
                    Ok(parent) => dict = doc.get_dictionary(parent).unwrap(),
                    Err(_) => break 0,
                }
            }
        })
        .collect()
}

#[test]
fn merges_pdfs_and_pictures_in_order() {
    let dir = tempfile::tempdir().unwrap();
    let contract = sample_pdf(dir.path(), 3);
    let annex = pdf_with_inherited_resources(dir.path(), "bijlage.pdf", 2);
    let photo = sample_jpeg(dir.path(), "foto.jpg", 300, 200, 90);

    let mut fractions = Vec::new();
    let out = merge(
        &[annex.clone(), photo.clone(), contract.clone()],
        None,
        &mut |f| fractions.push(f),
    )
    .unwrap();
    let merged = &out.outputs[0];
    assert_eq!(merged, &dir.path().join("bijlage (merged).pdf"));
    assert_eq!(fractions.last(), Some(&1.0));
    assert_eq!(
        page_texts(merged),
        [
            "Inherited 1",
            "Inherited 2",
            "",
            "Page 1",
            "Page 2",
            "Page 3"
        ]
    );
    // What the annex's pages inherited came along: size and the turn.
    assert_eq!(rotations(merged)[..2], [90, 90]);
    assert_eq!(probe(merged).unwrap().pages, Some(6));

    assert!(merge(std::slice::from_ref(&contract), None, &mut |_| {}).is_err());
    assert_eq!(
        merge(&[contract.clone(), annex], Some(contract), &mut |_| {})
            .unwrap_err()
            .code(),
        "same_as_input"
    );
}

#[test]
fn turns_pages() {
    let dir = tempfile::tempdir().unwrap();
    let pdf = pdf_with_inherited_resources(dir.path(), "scan.pdf", 3);
    let turn = |turns: Vec<(u32, i32)>| {
        process(
            &pdf,
            &Options {
                rotate: Some(turns),
                suffix: Some("rotated".into()),
                ..Options::default()
            },
        )
    };
    // Inherited 90; everything a quarter back, then page 2 half round.
    let out = turn(vec![(0, -90), (2, 180)]).unwrap();
    assert_eq!(out.outputs, [dir.path().join("scan (rotated).pdf")]);
    assert_eq!(rotations(&out.outputs[0]), [0, 180, 0]);
    assert_eq!(page_texts(&out.outputs[0])[1], "Inherited 2");

    assert_eq!(turn(vec![(0, 45)]).unwrap_err().code(), "invalid_option");
    assert_eq!(turn(vec![(4, 90)]).unwrap_err().code(), "invalid_pages");
}

/// Text recognition needs the qc-ocr helper (mac/Helpers): run with QC_OCR set to it.
#[test]
fn recognises_text_in_scans() {
    if std::env::var_os("QC_OCR").is_none() {
        eprintln!("skipped: set QC_OCR to the qc-ocr helper");
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let pdf = sample_pdf(dir.path(), 1);
    // A "scan": the page as a picture, and that picture as a PDF without text.
    let picture = process(
        &pdf,
        &Options {
            to: Some(Format::Png),
            dpi: Some(150),
            ..Options::default()
        },
    )
    .unwrap()
    .outputs
    .remove(0);
    let scan = process(&picture, &opts(Format::Pdf))
        .unwrap()
        .outputs
        .remove(0);
    assert!(page_texts(&scan).iter().all(String::is_empty));

    let text = process(&scan, &opts(Format::Txt))
        .unwrap()
        .outputs
        .remove(0);
    assert!(std::fs::read_to_string(&text).unwrap().contains("Page 1"));

    let from_photo = process(&picture, &opts(Format::Txt))
        .unwrap()
        .outputs
        .remove(0);
    assert!(
        std::fs::read_to_string(&from_photo)
            .unwrap()
            .contains("Page 1")
    );

    let searchable = process(
        &scan,
        &Options {
            searchable: true,
            suffix: Some("searchable".into()),
            ..Options::default()
        },
    )
    .unwrap()
    .outputs
    .remove(0);
    assert!(page_texts(&searchable)[0].contains("Page 1"));
}
