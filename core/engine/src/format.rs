use serde::Serialize;
use std::path::Path;

/// Broad category of a file; decides which actions the UI offers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Image,
    Pdf,
    Audio,
    Video,
    /// Plain text; only produced (from PDFs), never read.
    Text,
    /// Zip, RAR, 7z, tar: only unpacked.
    Archive,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Format {
    // Images
    Jpeg,
    Png,
    Webp,
    Gif,
    Bmp,
    Tiff,
    Heic,
    Avif,
    // Documents
    Pdf,
    // Audio
    Mp3,
    M4a,
    Wav,
    Flac,
    Ogg,
    Aac,
    Aiff,
    // Video
    Mp4,
    Mov,
    Mkv,
    Webm,
    Avi,
    // Text
    Txt,
    // Archives
    Zip,
    Rar,
    #[serde(rename = "7z")]
    SevenZ,
    /// Also compressed: .tar.gz, .tgz, .tar.bz2, .tar.xz, …
    Tar,
}

impl Format {
    /// Parses a format name or file extension, e.g. "jpg", "JPEG", "heif".
    pub fn parse(name: &str) -> Option<Self> {
        use Format::*;
        Some(
            match name.trim_start_matches('.').to_ascii_lowercase().as_str() {
                "jpg" | "jpeg" => Jpeg,
                "png" => Png,
                "webp" => Webp,
                "gif" => Gif,
                "bmp" => Bmp,
                "tif" | "tiff" => Tiff,
                "heic" | "heif" => Heic,
                "avif" => Avif,
                "pdf" => Pdf,
                "mp3" => Mp3,
                "m4a" => M4a,
                "wav" => Wav,
                "flac" => Flac,
                "ogg" | "oga" => Ogg,
                "aac" => Aac,
                "aif" | "aiff" | "aifc" => Aiff,
                "mp4" | "m4v" => Mp4,
                "mov" => Mov,
                "mkv" => Mkv,
                "webm" => Webm,
                "avi" => Avi,
                "txt" | "text" => Txt,
                "zip" => Zip,
                "rar" => Rar,
                "7z" => SevenZ,
                "tar" | "tgz" | "tbz" | "tbz2" | "txz" => Tar,
                _ => return None,
            },
        )
    }

    pub fn from_path(path: &Path) -> Option<Self> {
        let ext = path.extension()?.to_str()?;
        // "backup.tar.gz": the compression is on the outside, the format is tar.
        if matches!(ext.to_ascii_lowercase().as_str(), "gz" | "bz2" | "xz") {
            let inner = Path::new(path.file_stem()?).extension()?.to_str()?;
            return inner.eq_ignore_ascii_case("tar").then_some(Format::Tar);
        }
        Self::parse(ext)
    }

    /// Preferred file extension when writing this format.
    pub fn extension(self) -> &'static str {
        use Format::*;
        match self {
            Jpeg => "jpg",
            Png => "png",
            Webp => "webp",
            Gif => "gif",
            Bmp => "bmp",
            Tiff => "tiff",
            Heic => "heic",
            Avif => "avif",
            Pdf => "pdf",
            Mp3 => "mp3",
            M4a => "m4a",
            Wav => "wav",
            Flac => "flac",
            Ogg => "ogg",
            Aac => "aac",
            Aiff => "aiff",
            Mp4 => "mp4",
            Mov => "mov",
            Mkv => "mkv",
            Webm => "webm",
            Avi => "avi",
            Txt => "txt",
            Zip => "zip",
            Rar => "rar",
            SevenZ => "7z",
            Tar => "tar",
        }
    }

    pub fn kind(self) -> Kind {
        use Format::*;
        match self {
            Jpeg | Png | Webp | Gif | Bmp | Tiff | Heic | Avif => Kind::Image,
            Pdf => Kind::Pdf,
            Mp3 | M4a | Wav | Flac | Ogg | Aac | Aiff => Kind::Audio,
            Mp4 | Mov | Mkv | Webm | Avi => Kind::Video,
            Txt => Kind::Text,
            Zip | Rar | SevenZ | Tar => Kind::Archive,
        }
    }
}
