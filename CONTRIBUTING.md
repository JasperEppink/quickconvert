# Contributing to QuickConvert

Thanks for wanting to help! Bug reports, ideas, translations and code are all welcome.

## Reporting a bug or asking for something

Open an [issue](../../issues/new/choose). For a bug, say what you did, what you expected
and what happened, which macOS and which QuickConvert version (under the gear → *About
QuickConvert*), and what kind of file it was. Please don't attach private files; a file
that shows the same problem is perfect.

The one exception: if you find a way someone could abuse QuickConvert (say, an archive that
writes files outside its folder), please report it privately under
[Security → Report a vulnerability](../../security/advisories/new), so it can be fixed before
others know about it.

## Changing the code

For anything bigger than a small fix, open an issue first, so we can agree on the
approach before you spend time on it.

### Building it yourself

You need macOS 26 or later with the Command Line Tools (`xcode-select --install`), Rust
(`brew install rustup && rustup default stable`) and ffmpeg (`brew install ffmpeg`).
A full Xcode isn't needed.

```bash
mac/Support/make-signing-cert.sh   # once per Mac
mac/build.sh --install             # builds everything, in place of the installed QuickConvert
```

`build.sh` builds the engine and the app, and copies ffmpeg with its libraries into the app,
so it also works on a Mac without Homebrew. `--install` replaces the QuickConvert you have
(in `/Applications`, or else `~/Applications`), so there is only ever one copy: Finder's
actions, start at login and folder access then all belong to it.
macOS forgets which folders the app may use with every new build unless the app keeps the
same signature: `make-signing-cert.sh` makes a local certificate for that, which `build.sh` then
uses.

### How it's made

```
core/     Rust: the engine
  engine/   all the file work (formats, converting, PDF, audio/video, archives, …)
  cli/      qc: a command line that runs the engine and answers in JSON
mac/      Swift/SwiftUI app: menu bar panel, edge shelf, Finder menu and services
```

- `core/` is the engine. **All file work belongs here**: the app never opens files itself,
  it gives `qc` a command and reads the result back as JSON lines. Pictures and PDFs are
  pure Rust; audio and video go through ffmpeg, with H.264 and HEVC from macOS's own
  encoders (VideoToolbox); archives through `bsdtar`, which comes with macOS; text
  recognition through macOS's Vision framework. See [core/README.md](core/README.md).
- `mac/` is the app. See [mac/README.md](mac/README.md).
- The project builds without Xcode, so SwiftUI macros such as `@State` and `#Preview`
  aren't available: screens keep their state in `@Observable` models.
- Releases are made as described in [RELEASE.md](RELEASE.md).

### Before you open a pull request

```bash
cd core
cargo fmt
cargo clippy --all-targets -- -D warnings
cargo test
cd ..
mac/build.sh
```

GitHub runs the same checks on every pull request. Some more things that help:

- Keep a pull request to one change, and say what it changes and why.
- New engine behaviour gets a test in `core/engine/src/tests.rs`; tests make their own
  sample files.
- For changes you can see, add a screenshot. The app can draw its screens without showing
  them (`--snapshot`, see [mac/README.md](mac/README.md#screens-without-a-screen)).
- New texts are English in the code; add the Dutch translation too if you can (see below),
  or say so in the pull request and someone else will.

## Translations

The app is in English and Dutch. Every text is English in the code, and each language has
its own folder in `mac/Localization/`.

- **Improving a translation:** change the right-hand sides in
  `mac/Localization/<language>.lproj/Localizable.strings`.
- **Adding a language:** copy `mac/Localization/nl.lproj` to `<code>.lproj` (for example
  `de.lproj`), translate the right-hand sides of the three files in it, and add the code to
  `CFBundleLocalizations` in `mac/Support/Info.plist`. The words `qc` puts in file names
  ("photo (small).jpg") are in `core/engine/src/words.rs`.

Keep the `%@` and `%lld` placeholders: they're filled in with a name or a number. When a
translation needs them in another order, number them: `%1$@`, `%2$lld`. To check, show the
screens in that language (see [mac/README.md](mac/README.md#texts-and-languages)).

## License

QuickConvert is licensed under the [GPL 3.0 or later](LICENSE). By contributing, you agree
that your contribution is licensed the same way.
