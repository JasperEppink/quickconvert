# The engine and `qc`

All of QuickConvert's file work happens here, in Rust: `engine/` is the library, `cli/` is
`qc`, a command line around it that reports in JSON lines. The Mac app only runs `qc`, so
another interface (say, for Windows) can reuse all of it.

| Kind | How |
|------|-----|
| Pictures | `image` + libwebp. HEIC and AVIF through macOS's own image engine (`sips`), so nothing extra ships |
| PDF | `lopdf` (pages, shrinking, merging, rotating), `hayro` (pages to pictures), `pdf-extract` (text); all pure Rust |
| Audio/video | ffmpeg: `qc` looks next to itself first (as the app ships it), then in Homebrew and `$PATH`. H.264 and HEVC through macOS's encoders (VideoToolbox); x264/x265 only when those are missing |
| Archives | `bsdtar` (libarchive), part of macOS: zip, RAR (also RAR5), 7z and tar. A zip with a password through libarchive itself |
| Text recognition | the `qc-ocr` helper (`mac/Helpers/qc-ocr.swift`), with macOS's Vision framework; `$QC_OCR` or next to `qc` |

## Using `qc`

```bash
cargo run -p qc -- probe photo.heic contract.pdf video.mov
cargo run -p qc -- convert photo.heic --to jpg --quality 80
cargo run -p qc -- shrink photo.jpg --preset email            # → photo (small).jpg, at most 2048 px
cargo run -p qc -- crop photo.jpg --ratio 16:9                 # → photo (cropped).jpg
cargo run -p qc -- pages contract.pdf --keep 1,3-5             # → contract (p. 1, 3-5).pdf
cargo run -p qc -- pages contract.pdf --split-at 5,9           # → contract (p. 1-4).pdf, (p. 5-8), (p. 9-12)
cargo run -p qc -- pages contract.pdf --split                  # → contract (page 1).pdf, … (every page)
cargo run -p qc -- pages scan.pdf --rotate 1=90,3=180          # or --rotate 90 for every page
cargo run -p qc -- shrink contract.pdf --preset screen
cargo run -p qc -- convert contract.pdf --to png --dpi 150     # one picture per page
cargo run -p qc -- convert contract.pdf --to txt
cargo run -p qc -- merge letter.pdf annex.pdf photo.jpg        # → letter (merged).pdf
QC_OCR=../mac/build/qc-ocr cargo run -p qc -- ocr scan.pdf     # → scan (searchable).pdf
cargo run -p qc -- trim interview.m4a --start 1:05 --end 3:20 --fade-in --fade-out
cargo run -p qc -- shrink video.mov --preset email             # MP4 under 25 MB
cargo run -p qc -- convert video.mov --to gif
cargo run -p qc -- extract photos.zip post.rar                 # → folder "photos", or the one file inside
cargo run -p qc -- extract backup.tar.gz --into ~/Desktop
QC_PASSWORD=secret cargo run -p qc -- extract contract.zip     # the password through the environment
```

`qc <command> --help` shows every option. The words in output names are English; with
`QC_LANG=nl` they're Dutch (`photo (klein).jpg`), see `engine/src/words.rs`.

| Kind | Presets for `shrink` (default in **bold**) |
|------|--------------------------------------------|
| Pictures | `email` 2048 px JPG · `messages` 1280 px JPG · `web` 1600 px WebP · **`smart`** same size, better compression |
| PDF | `screen` 72 dpi · **`email`** 150 dpi · `print` 300 dpi (pictures inside the PDF) |
| Audio | `speech` 64 kbit/s · `speech-mono` 32 kbit/s mono · **`podcast`** 96 kbit/s (AAC) |
| Video | `email` under 25 MB · `messages` 720p · `full-hd` 1080p · **`smart`** HEVC, same size |

## Rules the engine keeps

- **The original always stays.** The result gets a free name next to it, such as
  `photo (small).jpg`, then `(1)`, `(2)` and so on.
- **Never half a file.** The engine writes to a hidden `.qc-partial-…` first and gives the
  file its real name only when it's complete. Stopping `qc` (Cancel in the app) also stops
  ffmpeg and removes unfinished files.
- **Shrinking never makes bigger.** When it gains nothing, `qc` reports `no_gain`.
- **Phone photos come out upright** (EXIF orientation). `probe` and `--rect` measure the
  picture as you see it.
- **Metadata** (camera, date, location) is removed from photos and videos by default; keep
  it with `--keep-metadata`. Audio keeps its title and artist.
- **Extracting is safe.** Paths with `..` or a leading `/` are refused, so an archive never
  writes outside its folder. When the archive came from the internet, everything that
  comes out gets the same quarantine mark (as Archive Utility does), so macOS still checks
  an app from it; a file that can't be marked stops the extraction. `__MACOSX` clutter is
  left out.
- **No bombs.** An archive that doesn't fit on the disk, or a picture over 1 GB in memory, is
  refused beforehand; a huge PDF page is drawn smaller. Meanwhile `qc` watches its own memory
  and the free disk space, and stops in time (`engine/src/limits.rs`). The app's panel warns
  before extracting when an archive doesn't fit or grows suspiciously (over 1 GB and 100 times).
- **Passwords never go on a command line**, which every user of a Mac can read with `ps`.
  The app hands a zip's password to `qc` in `QC_PASSWORD`.

## Protocol

Every line on stdout is one JSON object (JSON Lines), so an app can follow along live.

```json
{"event":"probe","path":"photo.heic","kind":"image","format":"heic","size_bytes":3200000,"width":3024,"height":4032,"convert_to":["jpeg","png","webp","pdf","tiff","gif","bmp","avif"],"presets":["email","messages","web","smart"]}
{"event":"started","input":"video.mov"}
{"event":"progress","input":"video.mov","fraction":0.42}
{"event":"done","input":"video.mov","output":"video (small).mp4","outputs":["video (small).mp4"],"bytes_before":65936044,"bytes_after":22168271,"width":1920,"height":1080,"duration_seconds":20.0}
{"event":"failed","input":"x.pdf","code":"encrypted","message":"the PDF is password-protected"}
```

`probe` also gives `pages` (PDF), `duration_seconds` and `has_audio` (audio/video), and for
archives `files`, `unpacked_bytes` and `contents` (what's at the top; folders end in `/`).
Splitting and PDF → pictures put several files in `outputs`; for extracting, `output` is
the new folder (or the one file).

Error codes: `not_found`, `unknown_format`, `unsupported`, `same_as_input`,
`invalid_crop`, `invalid_pages`, `invalid_trim`, `invalid_option`, `encrypted`,
`pdf_failed`, `no_text`, `no_gain`, `missing_tool`, `tool_failed`, `decode_failed`,
`encode_failed`, `locked` (archive with a password), `wrong_password`, `archive_failed`,
`too_large`, `no_space`, `skipped` (`qc` had to stop at an earlier file), `io`. The app shows its own message for each code. The exit code is `1` when at least one
file failed.

## Tests

```bash
cargo test                                   # PDFs, audio, video and archives are made by the tests themselves
QC_OCR=$PWD/../mac/build/qc-ocr cargo test   # also the text recognition tests
cargo fmt --check && cargo clippy --all-targets -- -D warnings
```

The audio and video tests need ffmpeg (`brew install ffmpeg`).
