use crate::output::Staged;
use crate::{Crop, Error, Format, Options, Outcome, limits, pdf_ops, single_output};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::{CompressionType, FilterType as PngFilter, PngEncoder};
use image::imageops::{self, FilterType};
use image::metadata::Orientation;
use image::{DynamicImage, ImageDecoder, ImageEncoder, ImageFormat, ImageReader, Rgba, RgbaImage};
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::Path;

/// Image formats the pure-Rust `image` backend can both read and write.
pub(crate) fn backend_format(format: Format) -> Option<ImageFormat> {
    Some(match format {
        Format::Jpeg => ImageFormat::Jpeg,
        Format::Png => ImageFormat::Png,
        Format::Webp => ImageFormat::WebP,
        Format::Gif => ImageFormat::Gif,
        Format::Bmp => ImageFormat::Bmp,
        Format::Tiff => ImageFormat::Tiff,
        _ => return None,
    })
}

/// HEIC and AVIF go through macOS's own image engine.
fn via_system(format: Format) -> bool {
    #[cfg(target_os = "macos")]
    {
        crate::apple::handles(format)
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = format;
        false
    }
}

pub(crate) fn can_read(format: Format) -> bool {
    backend_format(format).is_some() || via_system(format)
}

fn can_write(format: Format) -> bool {
    can_read(format) || format == Format::Pdf
}

/// Size as the user sees it: a portrait phone photo stored sideways with an
/// EXIF rotation reports its upright width and height.
pub(crate) fn dimensions(path: &Path, format: Format) -> Option<(u32, u32)> {
    if via_system(format) {
        let tmp = tempfile::Builder::new().suffix(".png").tempfile().ok()?;
        system_decode(path, tmp.path()).ok()?;
        return dimensions(tmp.path(), Format::Png);
    }
    let mut decoder = ImageReader::open(path)
        .ok()?
        .with_guessed_format()
        .ok()?
        .into_decoder()
        .ok()?;
    let (w, h) = decoder.dimensions();
    Some(
        match decoder.orientation().unwrap_or(Orientation::NoTransforms) {
            Orientation::Rotate90
            | Orientation::Rotate270
            | Orientation::Rotate90FlipH
            | Orientation::Rotate270FlipH => (h, w),
            _ => (w, h),
        },
    )
}

#[cfg(target_os = "macos")]
fn system_decode(input: &Path, png: &Path) -> Result<(), Error> {
    crate::apple::to_png(input, png)
}
#[cfg(not(target_os = "macos"))]
fn system_decode(_: &Path, _: &Path) -> Result<(), Error> {
    unreachable!("via_system is false off macOS")
}

/// Decodes `input` and turns it upright. Returns the EXIF too when `keep_metadata`,
/// already marked "upright" so viewers don't rotate it a second time.
pub(crate) fn load(
    input: &Path,
    from: Format,
    keep_metadata: bool,
) -> Result<(DynamicImage, Option<Vec<u8>>), Error> {
    if via_system(from) {
        let tmp = tempfile::Builder::new().suffix(".png").tempfile()?;
        system_decode(input, tmp.path())?;
        return load(tmp.path(), Format::Png, keep_metadata);
    }
    let mut reader = ImageReader::open(input)?.with_guessed_format()?;
    let mut most = image::Limits::default();
    most.max_alloc = Some(limits::MAX_PICTURE);
    reader.limits(most);
    let mut decoder = reader.into_decoder()?;
    // `into_decoder` limits what the decoder uses, not the picture that comes out.
    limits::picture(decoder.total_bytes())?;
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let exif = match keep_metadata {
        true => decoder.exif_metadata().ok().flatten(),
        false => None,
    };
    let mut img = DynamicImage::from_decoder(decoder)?;
    img.apply_orientation(orientation);
    let exif = exif.map(|mut chunk| {
        let _ = Orientation::remove_from_exif_chunk(&mut chunk);
        chunk
    });
    Ok((img, exif))
}

/// Reads `input`, applies crop and resize from `opts`, and writes the result.
pub(crate) fn process(input: &Path, from: Format, opts: &Options) -> Result<Outcome, Error> {
    let to = opts.to.unwrap_or(from);
    if !can_read(from) || !can_write(to) {
        return Err(Error::Unsupported { from, to });
    }
    let out_path = single_output(input, to, opts)?;

    let (mut img, exif) = load(input, from, opts.keep_metadata)?;
    if let Some(crop) = opts.crop {
        let (x, y, w, h) = crop_rect(crop, img.width(), img.height())?;
        img = img.crop_imm(x, y, w, h);
    }
    if let Some(max) = opts.max_side {
        img = fit_within(img, max);
    }

    let staged = Staged::new(out_path);
    save(&img, to, opts.quality, exif, staged.path())?;
    if opts.only_if_smaller
        && std::fs::metadata(staged.path())?.len() >= std::fs::metadata(input)?.len()
    {
        return Err(Error::NoGain);
    }
    Ok(Outcome {
        width: Some(img.width()),
        height: Some(img.height()),
        ..Outcome::file(staged.commit()?)
    })
}

/// Writes `img` as `to` at `path`.
pub(crate) fn save(
    img: &DynamicImage,
    to: Format,
    quality: u8,
    exif: Option<Vec<u8>>,
    path: &Path,
) -> Result<(), Error> {
    match to {
        Format::Pdf => pdf_ops::image_to_pdf(img, quality, path),
        f if via_system(f) => {
            // Hand the system encoder a lossless intermediate.
            let tmp = tempfile::Builder::new().suffix(".png").tempfile()?;
            {
                let mut w = BufWriter::new(File::create(tmp.path())?);
                encode_png(&mut w, img, exif, CompressionType::Fast)?;
                w.flush()?;
            }
            system_encode(tmp.path(), f, quality, path)
        }
        _ => {
            let mut w = BufWriter::new(File::create(path)?);
            encode(&mut w, img, to, quality, exif)?;
            w.flush()?;
            Ok(())
        }
    }
}

#[cfg(target_os = "macos")]
fn system_encode(png: &Path, to: Format, quality: u8, out: &Path) -> Result<(), Error> {
    crate::apple::from_png(png, to, quality, out)
}
#[cfg(not(target_os = "macos"))]
fn system_encode(_: &Path, _: Format, _: u8, _: &Path) -> Result<(), Error> {
    unreachable!("via_system is false off macOS")
}

/// Pixel rectangle `(x, y, width, height)` for `crop` on an image of `w` × `h`.
fn crop_rect(crop: Crop, w: u32, h: u32) -> Result<(u32, u32, u32, u32), Error> {
    match crop {
        Crop::Rect {
            x,
            y,
            width,
            height,
        } => {
            let fits = width > 0
                && height > 0
                && x.checked_add(width).is_some_and(|r| r <= w)
                && y.checked_add(height).is_some_and(|b| b <= h);
            if !fits {
                return Err(Error::InvalidCrop(format!(
                    "{width}×{height} at ({x}, {y}) does not fit in a {w}×{h} image"
                )));
            }
            Ok((x, y, width, height))
        }
        Crop::Ratio {
            width: rw,
            height: rh,
        } => {
            if rw == 0 || rh == 0 {
                return Err(Error::InvalidCrop(format!("ratio {rw}:{rh}")));
            }
            // Largest centred rectangle with this aspect ratio.
            let (rw, rh, w64, h64) = (rw as u64, rh as u64, w as u64, h as u64);
            let (cw, ch) = if w64 * rh > h64 * rw {
                ((h64 * rw / rh).max(1), h64)
            } else {
                (w64, (w64 * rh / rw).max(1))
            };
            let (cw, ch) = (cw as u32, ch as u32);
            Ok(((w - cw) / 2, (h - ch) / 2, cw, ch))
        }
    }
}

/// Scales down so the longest side is at most `max`; never scales up.
pub(crate) fn fit_within(img: DynamicImage, max: u32) -> DynamicImage {
    let (w, h) = (img.width(), img.height());
    if w.max(h) <= max || max == 0 {
        return img;
    }
    let scale = max as f64 / w.max(h) as f64;
    let nw = ((w as f64 * scale).round() as u32).clamp(1, max);
    let nh = ((h as f64 * scale).round() as u32).clamp(1, max);
    img.resize_exact(nw, nh, FilterType::CatmullRom)
}

fn encode(
    writer: &mut impl Write,
    img: &DynamicImage,
    to: Format,
    quality: u8,
    exif: Option<Vec<u8>>,
) -> Result<(), Error> {
    let quality = quality.clamp(1, 100);
    let alpha = img.color().has_alpha();
    match to {
        Format::Jpeg => encode_jpeg(writer, img, quality, exif)?,
        Format::Png => encode_png(writer, img, exif, CompressionType::Best)?,
        Format::Webp => {
            // libwebp: lossy at `quality`; the pure-Rust encoder only does lossless.
            let (w, h) = (img.width(), img.height());
            let data = if alpha {
                let px = img.to_rgba8();
                webp::Encoder::from_rgba(px.as_raw(), w, h).encode_simple(false, quality as f32)
            } else {
                let px = img.to_rgb8();
                webp::Encoder::from_rgb(px.as_raw(), w, h).encode_simple(false, quality as f32)
            }
            .map_err(|e| Error::Encode(format!("webp: {e:?}")))?;
            writer.write_all(&data)?;
        }
        other => {
            let format = backend_format(other).ok_or(Error::Unsupported {
                from: other,
                to: other,
            })?;
            // Every remaining encoder accepts 8-bit RGB(A).
            let img = match alpha {
                true => DynamicImage::ImageRgba8(img.to_rgba8()),
                false => DynamicImage::ImageRgb8(img.to_rgb8()),
            };
            let mut buf = std::io::Cursor::new(Vec::new());
            img.write_to(&mut buf, format)?;
            writer.write_all(buf.get_ref())?;
        }
    }
    Ok(())
}

/// JPEG bytes; transparent parts become white. Grey pictures stay one channel.
pub(crate) fn encode_jpeg(
    writer: &mut impl Write,
    img: &DynamicImage,
    quality: u8,
    exif: Option<Vec<u8>>,
) -> Result<(), Error> {
    let mut enc = JpegEncoder::new_with_quality(writer, quality.clamp(1, 100));
    if let Some(exif) = exif {
        let _ = enc.set_exif_metadata(exif);
    }
    if matches!(img, DynamicImage::ImageLuma8(_)) {
        let px = img.to_luma8();
        enc.write_image(
            px.as_raw(),
            px.width(),
            px.height(),
            image::ExtendedColorType::L8,
        )?;
        return Ok(());
    }
    let rgb = match img.color().has_alpha() {
        true => DynamicImage::ImageRgba8(flatten_on_white(img)).into_rgb8(),
        false => img.to_rgb8(),
    };
    enc.write_image(
        rgb.as_raw(),
        rgb.width(),
        rgb.height(),
        image::ExtendedColorType::Rgb8,
    )?;
    Ok(())
}

fn encode_png(
    writer: &mut impl Write,
    img: &DynamicImage,
    exif: Option<Vec<u8>>,
    compression: CompressionType,
) -> Result<(), Error> {
    let mut enc = PngEncoder::new_with_quality(writer, compression, PngFilter::Adaptive);
    if let Some(exif) = exif {
        let _ = enc.set_exif_metadata(exif);
    }
    if img.color().has_alpha() {
        let px = img.to_rgba8();
        enc.write_image(
            px.as_raw(),
            px.width(),
            px.height(),
            image::ExtendedColorType::Rgba8,
        )?;
    } else {
        let px = img.to_rgb8();
        enc.write_image(
            px.as_raw(),
            px.width(),
            px.height(),
            image::ExtendedColorType::Rgb8,
        )?;
    }
    Ok(())
}

/// JPEG has no transparency: put transparent pixels on white instead of black.
fn flatten_on_white(img: &DynamicImage) -> RgbaImage {
    let mut base = RgbaImage::from_pixel(img.width(), img.height(), Rgba([255, 255, 255, 255]));
    imageops::overlay(&mut base, &img.to_rgba8(), 0, 0);
    base
}
