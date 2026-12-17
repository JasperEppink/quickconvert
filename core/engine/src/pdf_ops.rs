//! PDFs: pick, remove or split pages (lopdf), make smaller by reducing the
//! pictures inside (lopdf + image), render pages to images (hayro) and pull
//! out the text (pdf-extract). All pure Rust: nothing to install or ship.

use crate::image_ops;
use crate::output::{Staged, next_to};
use crate::{Error, Format, Options, Outcome, Pages, limits, single_output};
use image::{DynamicImage, GrayImage, RgbImage, RgbaImage};
use lopdf::{Document, Object, ObjectId, Stream, dictionary};
use std::collections::HashSet;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};

pub(crate) fn page_count(path: &Path) -> Result<u32, Error> {
    Ok(load(path)?.get_pages().len() as u32)
}

fn load(path: &Path) -> Result<Document, Error> {
    let doc = Document::load(path)?;
    if doc.is_encrypted() && doc.trailer.get(b"Encrypt").is_ok() && doc.get_pages().is_empty() {
        return Err(Error::Encrypted);
    }
    Ok(doc)
}

pub(crate) fn process(
    input: &Path,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    let to = opts.to.unwrap_or(Format::Pdf);
    match to {
        Format::Pdf => edit(input, opts, progress),
        Format::Jpeg | Format::Png => render(input, to, opts, progress),
        Format::Txt => text(input, opts, progress),
        _ => Err(Error::Unsupported {
            from: Format::Pdf,
            to,
        }),
    }
}

/// Page numbers (1-based) of `all` that `pages` selects; all pages when `None`.
fn selected(pages: Option<&Pages>, all: u32) -> Result<Vec<u32>, Error> {
    let check = |list: &[u32]| match list.iter().find(|&&p| p == 0 || p > all) {
        Some(p) => Err(Error::InvalidPages(format!(
            "page {p} does not exist (the PDF has {all})"
        ))),
        None => Ok(()),
    };
    let keep: Vec<u32> = match pages {
        None | Some(Pages::Split) | Some(Pages::SplitAt(_)) => (1..=all).collect(),
        Some(Pages::Keep(list)) => {
            check(list)?;
            list.clone()
        }
        Some(Pages::Remove(list)) => {
            check(list)?;
            (1..=all).filter(|p| !list.contains(p)).collect()
        }
    };
    if keep.is_empty() {
        return Err(Error::InvalidPages("no pages left".into()));
    }
    Ok(keep)
}

/// For splitting: the page ranges (first, last) of each new PDF; `None` when not splitting.
fn parts(pages: Option<&Pages>, all: u32) -> Result<Option<Vec<(u32, u32)>>, Error> {
    match pages {
        Some(Pages::Split) => Ok(Some((1..=all).map(|p| (p, p)).collect())),
        Some(Pages::SplitAt(starts)) => {
            let mut starts = starts.clone();
            starts.sort_unstable();
            starts.dedup();
            if let Some(bad) = starts.iter().find(|&&p| p < 2 || p > all) {
                return Err(Error::InvalidPages(format!(
                    "can't start a new part at page {bad} (the PDF has {all})"
                )));
            }
            if starts.is_empty() {
                return Err(Error::InvalidPages("no place to cut".into()));
            }
            let firsts = std::iter::once(1).chain(starts.iter().copied());
            let lasts = starts.iter().map(|p| p - 1).chain(std::iter::once(all));
            Ok(Some(firsts.zip(lasts).collect()))
        }
        _ => Ok(None),
    }
}

/// PDF → PDF: keep/remove pages, split, and/or reduce the pictures (`opts.dpi`).
fn edit(input: &Path, opts: &Options, progress: &mut dyn FnMut(f64)) -> Result<Outcome, Error> {
    let doc = load(input)?;
    let all = doc.get_pages().len() as u32;
    let keep = selected(opts.pages.as_ref(), all)?;
    if opts.pages.is_none() && opts.dpi.is_none() && opts.rotate.is_none() {
        return Err(Error::InvalidOption(
            "nothing to do: give pages to keep/remove, split, rotate, or a dpi to shrink".into(),
        ));
    }
    let mut doc = doc;
    if let Some(turns) = &opts.rotate {
        rotate(&mut doc, turns)?;
    }

    if let Some(parts) = parts(opts.pages.as_ref(), all)? {
        let mut outputs = Vec::new();
        for (i, &(first, last)) in parts.iter().enumerate() {
            let mut part = doc.clone();
            let others: Vec<u32> = (1..=all).filter(|&p| p < first || p > last).collect();
            // "Contract (page 3).pdf" per page; "Contract (p. 1-4).pdf" for parts.
            let suffix = match (&opts.pages, first == last) {
                (Some(Pages::Split), _) => format!("{} {first}", crate::word("page")),
                (_, true) => format!("p. {first}"),
                (_, false) => format!("p. {first}-{last}"),
            };
            let path = next_to(input, "pdf", Some(&suffix));
            outputs.push(finish(&mut part, &others, opts, input, path)?);
            progress((i + 1) as f64 / parts.len() as f64);
        }
        return Ok(Outcome {
            outputs,
            width: None,
            height: None,
            duration_seconds: None,
        });
    }

    let remove: Vec<u32> = (1..=all).filter(|p| !keep.contains(p)).collect();
    let path = single_output(input, Format::Pdf, opts)?;
    let out = finish(&mut doc, &remove, opts, input, path)?;
    progress(1.0);
    Ok(Outcome::file(out))
}

/// Removes `remove`, shrinks pictures if asked, and writes the document to `path`.
fn finish(
    doc: &mut Document,
    remove: &[u32],
    opts: &Options,
    input: &Path,
    path: PathBuf,
) -> Result<PathBuf, Error> {
    if !remove.is_empty() {
        doc.delete_pages(remove);
    }
    if let Some(dpi) = opts.dpi {
        shrink_images(doc, dpi, opts.quality);
    }
    doc.prune_objects();
    doc.compress();

    let staged = Staged::new(path);
    {
        let mut w = BufWriter::new(std::fs::File::create(staged.path())?);
        doc.save_modern(&mut w)?;
        w.flush()?;
    }
    if opts.only_if_smaller
        && remove.is_empty()
        && std::fs::metadata(staged.path())?.len() >= std::fs::metadata(input)?.len()
    {
        return Err(Error::NoGain);
    }
    Ok(staged.commit()?)
}

/// Re-encodes the pictures in `doc` as JPEG at `quality`, scaled down to about
/// `dpi`. A picture covering a whole page then has `dpi` pixels per inch; smaller
/// pictures keep more, so nothing ends up below the asked resolution.
/// Returns how many pictures were replaced.
fn shrink_images(doc: &mut Document, dpi: u32, quality: u8) -> usize {
    let longest_inch = doc
        .get_pages()
        .values()
        .filter_map(|&id| media_box(doc, id))
        .map(|(w, h)| w.max(h) / 72.0)
        .fold(0.0_f64, f64::max);
    let longest_inch = if longest_inch > 0.0 {
        longest_inch
    } else {
        11.7
    };
    let max_px = (dpi as f64 * longest_inch).ceil() as u32;

    // Soft masks (transparency) stay as they are.
    let mut masks = HashSet::new();
    for obj in doc.objects.values() {
        if let Ok(stream) = obj.as_stream() {
            for key in [b"SMask".as_slice(), b"Mask"] {
                if let Ok(Object::Reference(id)) = stream.dict.get(key) {
                    masks.insert(*id);
                }
            }
        }
    }

    // Pictures with their number of colour channels, where we understand it.
    let candidates: Vec<(ObjectId, u8)> = doc
        .objects
        .iter()
        .filter(|(id, _)| !masks.contains(id))
        .filter_map(|(&id, obj)| {
            let dict = &obj.as_stream().ok()?.dict;
            let is_image = dict.get(b"Subtype").ok()?.as_name().ok()? == b"Image";
            let image_mask = dict
                .get(b"ImageMask")
                .and_then(Object::as_bool)
                .unwrap_or(false);
            if !is_image || image_mask || dict.has(b"Decode") {
                return None;
            }
            Some((id, channels(doc, dict.get(b"ColorSpace").ok()?)?))
        })
        .collect();

    let mut replaced = 0;
    for (id, n) in candidates {
        if let Some(Object::Stream(stream)) = doc.objects.get_mut(&id)
            && shrink_one(stream, n, max_px, quality).is_some()
        {
            replaced += 1;
        }
    }
    replaced
}

fn media_box(doc: &Document, page: ObjectId) -> Option<(f64, f64)> {
    let mut dict = doc.get_dictionary(page).ok()?;
    // MediaBox may be inherited from a parent Pages node.
    for _ in 0..16 {
        if let Ok(obj) = dict.get(b"MediaBox") {
            let arr = match obj {
                Object::Reference(id) => doc.get_object(*id).ok()?.as_array().ok()?,
                o => o.as_array().ok()?,
            };
            let num = |o: &Object| {
                o.as_float()
                    .map(f64::from)
                    .or_else(|_| o.as_i64().map(|i| i as f64))
                    .ok()
            };
            let v: Vec<f64> = arr.iter().filter_map(num).collect();
            return (v.len() == 4).then(|| ((v[2] - v[0]).abs(), (v[3] - v[1]).abs()));
        }
        dict = doc
            .get_dictionary(dict.get(b"Parent").ok()?.as_reference().ok()?)
            .ok()?;
    }
    None
}

/// Colour channels for DeviceGray/DeviceRGB, or ICC-based equivalents. CMYK,
/// indexed and other spaces are left alone.
fn channels(doc: &Document, cs: &Object) -> Option<u8> {
    let cs = match cs {
        Object::Reference(id) => doc.get_object(*id).ok()?,
        o => o,
    };
    match cs {
        Object::Name(n) if n == b"DeviceRGB" => Some(3),
        Object::Name(n) if n == b"DeviceGray" => Some(1),
        Object::Array(a) if a.first()?.as_name().ok()? == b"ICCBased" => {
            let profile = doc
                .get_object(a.get(1)?.as_reference().ok()?)
                .ok()?
                .as_stream()
                .ok()?;
            match profile.dict.get(b"N").ok()?.as_i64().ok()? {
                3 => Some(3),
                1 => Some(1),
                _ => None,
            }
        }
        _ => None,
    }
}

fn shrink_one(stream: &mut Stream, channels: u8, max_px: u32, quality: u8) -> Option<()> {
    let dict = &stream.dict;
    let int = |k: &[u8]| dict.get(k).ok()?.as_i64().ok();
    let (w, h) = (int(b"Width")? as u32, int(b"Height")? as u32);
    if int(b"BitsPerComponent")? != 8 || w.max(h) < 64 {
        return None;
    }
    let filters: Vec<Vec<u8>> = stream
        .filters()
        .ok()?
        .into_iter()
        .map(<[u8]>::to_vec)
        .collect();
    let img = match filters
        .iter()
        .map(Vec::as_slice)
        .collect::<Vec<_>>()
        .as_slice()
    {
        [b"DCTDecode"] => {
            let img =
                image::load_from_memory_with_format(&stream.content, image::ImageFormat::Jpeg)
                    .ok()?;
            let matches = match channels {
                1 => matches!(img, DynamicImage::ImageLuma8(_)),
                _ => matches!(img, DynamicImage::ImageRgb8(_)),
            };
            if !matches || (img.width(), img.height()) != (w, h) {
                return None;
            }
            img
        }
        [b"FlateDecode"] if !dict.has(b"DecodeParms") => {
            // Exactly the pixels it says it has: a stream that holds more isn't a picture.
            let size = w as u64 * h as u64 * channels as u64;
            limits::picture(size).ok()?;
            let raw = stream
                .decompressed_content_with_limit(size as usize + 1024)
                .ok()?;
            match channels {
                1 => DynamicImage::ImageLuma8(GrayImage::from_raw(w, h, raw)?),
                _ => DynamicImage::ImageRgb8(RgbImage::from_raw(w, h, raw)?),
            }
        }
        _ => return None,
    };

    let resized = w.max(h) > max_px;
    let img = image_ops::fit_within(img, max_px);
    let mut jpeg = Vec::new();
    image_ops::encode_jpeg(&mut jpeg, &img, quality, None).ok()?;
    // Keep the original when re-encoding doesn't clearly help.
    if !resized && jpeg.len() as f64 > stream.content.len() as f64 * 0.9 {
        return None;
    }
    stream.dict.set("Width", img.width() as i64);
    stream.dict.set("Height", img.height() as i64);
    stream.dict.set("BitsPerComponent", 8);
    stream.dict.set("Filter", "DCTDecode");
    stream.dict.remove(b"DecodeParms");
    stream.set_content(jpeg);
    stream.allows_compression = false;
    Some(())
}

/// Largest page picture: A0 at 300 dpi fits.
const MAX_PAGE_PIXELS: f32 = 150e6;
const MAX_PAGE_SIDE: f32 = 32_000.0;

/// `scale`, or less when a page of `w` × `h` points would become too large a picture.
fn page_scale(scale: f32, w: f32, h: f32) -> f32 {
    scale
        .min((MAX_PAGE_PIXELS / (w * h).max(1.0)).sqrt())
        .min(MAX_PAGE_SIDE / w.max(h).max(1.0))
}

/// PDF → one image per page: `Contract (pagina 1).jpg`, …
fn render(
    input: &Path,
    to: Format,
    opts: &Options,
    progress: &mut dyn FnMut(f64),
) -> Result<Outcome, Error> {
    use hayro::hayro_interpret::InterpreterSettings;
    use hayro::vello_cpu::color::palette::css::WHITE;
    use hayro::{PixmapSettings, RenderCache, RenderSettings};

    let pdf = hayro::hayro_syntax::Pdf::new(std::fs::read(input)?).map_err(|e| match e {
        hayro::hayro_syntax::LoadPdfError::Decryption(_) => Error::Encrypted,
        other => Error::Pdf(other.to_string()),
    })?;
    let pages = pdf.pages();
    let keep = selected(opts.pages.as_ref(), pages.len() as u32)?;
    let scale = opts.dpi.unwrap_or(150).clamp(18, 600) as f32 / 72.0;
    let settings = InterpreterSettings::default();
    let cache = RenderCache::new();

    let mut outputs = Vec::new();
    let mut size = None;
    for (i, &n) in keep.iter().enumerate() {
        let page = &pages[n as usize - 1];
        let (w, h) = page.render_dimensions();
        let scale = page_scale(scale, w, h);
        let pix = hayro::render(
            page,
            &cache,
            &settings,
            &RenderSettings::default(),
            &PixmapSettings {
                x_scale: scale,
                y_scale: scale,
                bg_color: WHITE,
            },
        );
        let (w, h) = (pix.width() as u32, pix.height() as u32);
        // White background: premultiplied and straight RGBA are the same.
        let rgba = RgbaImage::from_raw(w, h, pix.data_as_u8_slice().to_vec())
            .ok_or_else(|| Error::Pdf(format!("page {n} rendered to an empty image")))?;
        let img = DynamicImage::ImageRgb8(DynamicImage::ImageRgba8(rgba).into_rgb8());
        size.get_or_insert((w, h));

        let suffix = format!("{} {n}", crate::word("page"));
        let path = match (&opts.output, keep.len()) {
            (Some(p), 1) => p.clone(),
            _ => next_to(input, to.extension(), Some(&suffix)),
        };
        let staged = Staged::new(path);
        image_ops::save(&img, to, opts.quality, None, staged.path())?;
        outputs.push(staged.commit()?);
        progress((i + 1) as f64 / keep.len() as f64);
    }
    let (width, height) = size.unzip();
    Ok(Outcome {
        outputs,
        width,
        height,
        duration_seconds: None,
    })
}

/// PDF → plain text. A scan has no text inside: then the text is recognised (OCR).
fn text(input: &Path, opts: &Options, progress: &mut dyn FnMut(f64)) -> Result<Outcome, Error> {
    let bytes = std::fs::read(input)?;
    // pdf-extract panics on some malformed files; treat that as unreadable.
    let text = std::panic::catch_unwind(|| pdf_extract::extract_text_from_mem(&bytes))
        .map_err(|_| Error::Pdf("could not read the text".into()))?
        .map_err(|e| match e.to_string().to_lowercase() {
            m if m.contains("encrypt") || m.contains("decrypt") => Error::Encrypted,
            m => Error::Pdf(m),
        })?;
    if text.trim().is_empty() {
        return if crate::ocr_ops::available() {
            crate::ocr_ops::text(input, opts, progress)
        } else {
            Err(Error::NoText)
        };
    }
    let staged = Staged::new(single_output(input, Format::Txt, opts)?);
    std::fs::write(staged.path(), text.trim_start())?;
    Ok(Outcome::file(staged.commit()?))
}

/// One picture as a one-page PDF, the page about A4-sized with the picture's shape.
pub(crate) fn image_to_pdf(img: &DynamicImage, quality: u8, path: &Path) -> Result<(), Error> {
    let mut doc = image_document(img, quality)?;
    doc.compress();
    let mut w = BufWriter::new(std::fs::File::create(path)?);
    doc.save_to(&mut w)?;
    w.flush()?;
    Ok(())
}

/// A one-page document holding `img` as JPEG.
fn image_document(img: &DynamicImage, quality: u8) -> Result<Document, Error> {
    let gray = matches!(img, DynamicImage::ImageLuma8(_));
    let mut jpeg = Vec::new();
    image_ops::encode_jpeg(&mut jpeg, img, quality, None)?;

    let (w, h) = (img.width() as f32, img.height() as f32);
    let scale = 842.0 / w.max(h);
    let (pw, ph) = (w * scale, h * scale);

    let mut doc = Document::with_version("1.5");
    let pages_id = doc.new_object_id();
    let mut picture = Stream::new(
        dictionary! {
            "Type" => "XObject",
            "Subtype" => "Image",
            "Width" => img.width() as i64,
            "Height" => img.height() as i64,
            "ColorSpace" => if gray { "DeviceGray" } else { "DeviceRGB" },
            "BitsPerComponent" => 8,
            "Filter" => "DCTDecode",
        },
        jpeg,
    );
    picture.allows_compression = false;
    let picture_id = doc.add_object(picture);
    let content = format!("q {pw:.2} 0 0 {ph:.2} 0 0 cm /Im0 Do Q");
    let content_id = doc.add_object(Stream::new(dictionary! {}, content.into_bytes()));
    let page_id = doc.add_object(dictionary! {
        "Type" => "Page",
        "Parent" => pages_id,
        "MediaBox" => vec![0.into(), 0.into(), pw.into(), ph.into()],
        "Contents" => content_id,
        "Resources" => dictionary! { "XObject" => dictionary! { "Im0" => picture_id } },
    });
    doc.objects.insert(
        pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages",
            "Kids" => vec![page_id.into()],
            "Count" => 1,
        }),
    );
    let catalog_id = doc.add_object(dictionary! { "Type" => "Catalog", "Pages" => pages_id });
    doc.trailer.set("Root", catalog_id);
    Ok(doc)
}

/// Page attributes a page may take from the page tree above it (PDF spec 7.7.3.4).
const INHERITED: [&[u8]; 4] = [b"Resources", b"MediaBox", b"CropBox", b"Rotate"];

/// `key` of page `id`, looking up the page tree when the page doesn't have it itself.
fn inherited(doc: &Document, id: ObjectId, key: &[u8]) -> Option<Object> {
    let mut node = doc.get_dictionary(id).ok()?;
    for _ in 0..64 {
        if let Ok(value) = node.get(key) {
            return Some(value.clone());
        }
        let parent = node.get(b"Parent").and_then(Object::as_reference).ok()?;
        node = doc.get_dictionary(parent).ok()?;
    }
    None
}

/// Several PDFs and pictures, in this order, as one PDF. Bookmarks and form
/// fields of the inputs are not kept; everything on the pages is.
pub(crate) fn merge(
    inputs: &[PathBuf],
    output: PathBuf,
    quality: u8,
    progress: &mut dyn FnMut(f64),
) -> Result<PathBuf, Error> {
    if inputs.len() < 2 {
        return Err(Error::InvalidOption(
            "merging needs at least two files".into(),
        ));
    }
    let mut merged = Document::with_version("1.7");
    let mut pages: Vec<ObjectId> = Vec::new();
    for (i, input) in inputs.iter().enumerate() {
        if !input.is_file() {
            return Err(Error::NotFound(input.clone()));
        }
        let format = Format::from_path(input).ok_or_else(|| Error::UnknownFormat(input.clone()))?;
        let mut doc = match format {
            Format::Pdf => load(input)?,
            f if f.kind() == crate::Kind::Image => {
                let (img, _) = image_ops::load(input, f, false)?;
                image_document(&img, quality)?
            }
            f => {
                return Err(Error::Unsupported {
                    from: f,
                    to: Format::Pdf,
                });
            }
        };
        doc.renumber_objects_with(merged.max_id + 1);
        let ids: Vec<ObjectId> = doc.get_pages().into_values().collect();
        // Pages leave their tree: give each what it inherited from it.
        for &id in &ids {
            let missing: Vec<(&[u8], Object)> = INHERITED
                .iter()
                .filter(|key| doc.get_dictionary(id).is_ok_and(|d| !d.has(key)))
                .filter_map(|key| Some((*key, inherited(&doc, id, key)?)))
                .collect();
            if let Ok(page) = doc.get_dictionary_mut(id) {
                for (key, value) in missing {
                    page.set(key, value);
                }
            }
        }
        // Everything except the document structure (catalog, page tree, bookmarks).
        for (id, object) in doc.objects {
            let kind = object
                .as_dict()
                .ok()
                .and_then(|d| d.get(b"Type").ok())
                .and_then(|t| t.as_name().ok())
                .map(<[u8]>::to_vec);
            match kind.as_deref() {
                Some(b"Catalog" | b"Pages" | b"Outlines" | b"Outline") => {}
                _ => {
                    merged.objects.insert(id, object);
                }
            }
        }
        merged.max_id = merged.max_id.max(doc.max_id);
        pages.extend(ids);
        progress((i + 1) as f64 / inputs.len() as f64 * 0.9);
    }

    let pages_id = merged.new_object_id();
    for &id in &pages {
        if let Ok(page) = merged.get_dictionary_mut(id) {
            page.set("Parent", pages_id);
        }
    }
    merged.objects.insert(
        pages_id,
        Object::Dictionary(dictionary! {
            "Type" => "Pages",
            "Count" => pages.len() as i64,
            "Kids" => pages.iter().map(|&id| Object::Reference(id)).collect::<Vec<_>>(),
        }),
    );
    let catalog_id = merged.add_object(dictionary! { "Type" => "Catalog", "Pages" => pages_id });
    merged.trailer.set("Root", catalog_id);
    merged.prune_objects();
    merged.renumber_objects();
    merged.compress();

    let staged = Staged::new(output);
    {
        let mut w = BufWriter::new(std::fs::File::create(staged.path())?);
        merged.save_modern(&mut w)?;
        w.flush()?;
    }
    progress(1.0);
    Ok(staged.commit()?)
}

/// Turns pages a quarter, half or three quarters, clockwise. Page 0 means every page.
fn rotate(doc: &mut Document, turns: &[(u32, i32)]) -> Result<(), Error> {
    let pages = doc.get_pages();
    let all = pages.len() as u32;
    for &(page, degrees) in turns {
        if degrees % 90 != 0 {
            return Err(Error::InvalidOption(format!(
                "{degrees}°: turn by 90, 180 or 270"
            )));
        }
        let ids: Vec<ObjectId> = if page == 0 {
            pages.values().copied().collect()
        } else {
            vec![*pages.get(&page).ok_or_else(|| {
                Error::InvalidPages(format!("page {page} does not exist (the PDF has {all})"))
            })?]
        };
        for id in ids {
            let now = inherited(doc, id, b"Rotate")
                .and_then(|o| o.as_i64().ok())
                .unwrap_or(0);
            let new = (now + degrees as i64).rem_euclid(360);
            if let Ok(dict) = doc.get_dictionary_mut(id) {
                dict.set("Rotate", new);
            }
        }
    }
    Ok(())
}
