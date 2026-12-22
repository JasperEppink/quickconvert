# QuickConvert for macOS

A menu bar app in Swift/SwiftUI. It does nothing with files itself: it runs the `qc` engine
(`../core`) that ships inside it, and reads its JSON lines.

```bash
./build.sh            # → build/QuickConvert.app
./build.sh --install  # and puts it in place of the installed app (/Applications, else ~/Applications)
./build.sh --release  # a DMG to hand out, see ../RELEASE.md
```

It builds with only the Command Line Tools: `build.sh` uses `swift build --build-system
native`, copies ffmpeg with its libraries into the app (`Support/bundle-ffmpeg.py`) and
signs everything.

| File | What |
|------|------|
| `main.swift` | start-up: menu bar icon, Finder services, shelf, ⌥Space (optional) |
| `Model.swift` | every choice in the panel → a `qc` command; progress and result |
| `Catalog.swift` | tabs, formats, presets, quick actions and messages |
| `Engine.swift` | starting `qc`, reading its JSON lines, cancelling |
| `PanelView.swift`, `Tools.swift`, `Style.swift` | the panel: start, edit, done and error screens |
| `PanelWindow.swift` | the floating window under the icon |
| `Shelf.swift` | the shelf at the right edge of the screen while dragging |
| `Toast.swift` | the notice at the top right, with progress |
| `System.swift` | shortcut, Finder selection, open at login, Finder services, About |
| `Previews.swift` | thumbnails, waveforms, video frames, PDF pages (through macOS itself) |
| `Placement.swift` | where results go; estimated size beforehand |
| `Welcome.swift` | the welcome screen: how folder access works, where results go |
| `Updates.swift` | automatic updates with Sparkle (only in a build with `QC_UPDATE_FEED`) |
| `Diagnostics.swift` | the macOS log (subsystem `nl.quickconvert.app`) |
| `Snapshots.swift` | `--snapshot`: screens to PNG files, for checking |
| `Helpers/qc-ocr.swift` | text recognition (Vision) for `qc`: text from scans and photos, searchable PDFs |
| `Extension/FinderSync.swift` | the **QuickConvert ▸** menu in Finder (a Finder extension in its own sandbox) |
| `Localization/` | translations: `nl.lproj` is Dutch |
| `Support/build-ffmpeg.sh` | an ffmpeg that may be handed out (LGPL, without x264/x265 or network code) |
| `Support/fetch-sparkle.sh` | gets Sparkle once into `build/Sparkle` (framework and tools) |
| `Support/make-notices.py` | `Licenses.txt` in the app: all software by others, with their license texts |
| `Support/demos/` | the animations in the main README and the videos for posts, made from the app's own screens by `make.sh` |
| `Support/make-signing-cert.sh` | a local signing certificate, so macOS keeps permissions across builds |
| `Support/sign-and-pack.sh` | the last part of `build.sh`: signing, the DMG and the update feed |
| `Support/dmg-settings.py`, `make-dmg-background.swift`, `dmg-requirements.txt` | the DMG window (app, arrow, Applications), laid out by dmgbuild in `build.sh` |
| `Support/import-certificate.sh` | the signing certificate on GitHub's machines |
| `Support/check-sources.py`, `check-feed.py` | checks before a release, see ../RELEASE.md |
| `Support/App.entitlements` | what the app needs under the hardened runtime: asking Finder what's selected |
| `Support/OwnLibraries.entitlements` | only without a Developer ID: lets the hardened runtime load the app's own libraries |

The Finder extension is built without Xcode: `build.sh` compiles it with `swiftc` (with
`_NSExtensionMain` as its entry point), together with `Catalog.swift`, so the menu knows
the same actions as the app. It sits in the app as `Contents/PlugIns/QuickConvertFinder.appex`,
signed with the sandbox macOS requires for extensions. In that sandbox it does nothing with
files: each menu item calls the app's Finder service (`NSPerformService`), the same one that's
under Services. So the app needs no second way in.

SwiftUI's `@State` (and `#Preview`) are macros that only come with Xcode. That's why the
screens keep their state in `@Observable` models instead.

## Texts and languages

Every text is English in the code: `Text("…")`, `Button("…")` and other SwiftUI views
look it up by themselves; other places use `L("…")` (in `Catalog.swift`). Interpolated
values become format specifiers in the key, so `L("\(n) files")` looks up `"%lld files"`.
`Localization/nl.lproj` holds the Dutch translation:

- `Localizable.strings`: the app's texts;
- `ServicesMenu.strings`: the names of the Finder services (the code calls them by their
  English names, which therefore must not change);
- `InfoPlist.strings`: texts from `Info.plist`.

The app follows the Mac's language and tells `qc` (`QC_LANG`), so the words in file names
match. To check a translation, show the screens in that language; texts missing from the
translation come out in CAPITALS:

```bash
build/QuickConvert.app/Contents/MacOS/QuickConvert --snapshot /tmp/shots "home; shot:home; welcome" \
  -AppleLanguages "(nl)" -NSShowNonLocalizedStrings YES
```

## Screens without a screen

The app can draw its screens into PNG files without showing them, so they can be checked
without screen-recording rights. Only a plain `./build.sh` can do this; `--install` and
`--release` leave it out, so no other program can operate the app people use:

```bash
build/QuickConvert.app/Contents/MacOS/QuickConvert --snapshot /tmp/shots \
  "open:$PWD/photo.jpg; shot:convert; tab:1; shot:shrink; tab:2; set:ratio=16:9; shot:crop; dark; run; shot:done"
```

Steps: `open:` (`load:` doesn't wait for the previews), `tab:`,
`set:<format|preset|ratio|pdfMode|pages|cuts|rotate|trim|quality|location|password>=…`,
`run`, `start`, `finish`, `wait:`, `shot:`, `dark`, `light`, `home`, `welcome`, `access:yes|no`,
`shelf:`, `quick:<action>:<path>`, `toast`, and for testing updates `updatecheck` and
`updateinstall`. Snapshot mode puts the app's settings back as they were when it's done.
With `QC_NO_GLASS=1` the panel is drawn without Liquid Glass, which doesn't show the
background in a snapshot; with `QC_SNAPSHOT_CLEAR=1` screens come on a transparent background.

When the app's look changes, `Support/demos/make.sh` makes the animations in the main README
again (`--video` also makes videos for posts, in `build/demos`).
