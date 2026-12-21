#!/bin/bash
# Builds QuickConvert.app: the Rust engine (qc), the Swift app, the icon, and
# puts them together in mac/build/QuickConvert.app.
#
#   ./build.sh            build
#   ./build.sh --install  build and put it in place of the installed app: /Applications if
#                         it's there, else ~/Applications (so Finder's right-click
#                         actions and "start at login" work)
#   ./build.sh --release  build a DMG to hand out: build/QuickConvert-<version>.dmg.
#                         Refuses an ffmpeg with GPL parts (make one with
#                         Support/build-ffmpeg.sh). With QC_DEVELOPER_ID set to a
#                         "Developer ID Application: …" identity it signs for other
#                         Macs; with QC_NOTARY_PROFILE (xcrun notarytool
#                         store-credentials) it also has Apple notarise the DMG.
#   ./build.sh --release-unsigned
#                         the app of --release, up to signing. GitHub makes releases this
#                         way: Support/sign-and-pack.sh then does the rest on another machine.
#
# QC_UPDATE_FEED=<url of appcast.xml>: the app looks there for updates (Sparkle), and
# --release writes that appcast (QC_DOWNLOAD_URL_PREFIX: where the DMGs will be).
# Without it the app has no updates and never looks online.
set -euo pipefail

MODE="${1:-}"

MAC="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$MAC")"
APP="$MAC/build/QuickConvert.app"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

echo "▸ Engine (qc)"
# Rust puts source paths in the binary (for error messages): keep your home folder,
# and with it your user name, out of what gets handed out.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=~ --remap-path-prefix=$HOME/.cargo/registry/src=crates --remap-path-prefix=$ROOT=quickconvert"
(cd "$ROOT/core" && cargo build --release --quiet)

echo "▸ Sparkle (updates)"
"$MAC/Support/fetch-sparkle.sh"

echo "▸ App"
# The default build system needs Xcode; the native one works with only the Command Line Tools.
# -file-prefix-map: source paths in the binary (for error messages) without your home folder.
# --snapshot (screens to PNG files) is only in a plain build, not in the app people use.
SNAPSHOTS=(-Xswiftc -DQC_SNAPSHOTS)
if [ -n "$MODE" ]; then SNAPSHOTS=(); fi
(cd "$MAC" && swift build -c release --build-system native ${SNAPSHOTS[@]+"${SNAPSHOTS[@]}"} -Xswiftc -file-prefix-map -Xswiftc "$MAC=quickconvert" 2>&1 \
    | grep -v "has been deprecated" || true)
test -x "$MAC/.build/release/QuickConvert"

echo "▸ Finder extension"
# An app extension can't be made with SwiftPM; swiftc can, with the extension entry point.
# Catalog.swift comes along, so the menu offers the same actions as the app.
mkdir -p "$MAC/build"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name QuickConvertFinder -parse-as-library \
    "$MAC/Extension/FinderSync.swift" "$MAC/Sources/QuickConvert/Catalog.swift" \
    -file-prefix-map "$MAC=quickconvert" \
    -framework FinderSync -Xlinker -e -Xlinker _NSExtensionMain -o "$MAC/build/QuickConvertFinder"

echo "▸ Text recognition (qc-ocr)"
# A small helper with macOS's Vision framework; qc calls it like it calls ffmpeg.
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -file-prefix-map "$MAC=quickconvert" \
    "$MAC/Helpers/qc-ocr.swift" -o "$MAC/build/qc-ocr"

echo "▸ Icon"
ICONSET="$MAC/build/AppIcon.iconset"
if [ ! -f "$MAC/build/AppIcon.icns" ] || [ "$MAC/Support/make-icon.swift" -nt "$MAC/build/AppIcon.icns" ]; then
    rm -rf "$ICONSET"
    swift "$MAC/Support/make-icon.swift" "$ICONSET"
    iconutil -c icns "$ICONSET" -o "$MAC/build/AppIcon.icns"
    rm -rf "$ICONSET"
fi

echo "▸ Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$MAC/.build/release/QuickConvert" "$APP/Contents/MacOS/QuickConvert"
cp "$ROOT/core/target/release/qc" "$APP/Contents/MacOS/qc"
cp "$MAC/build/qc-ocr" "$APP/Contents/MacOS/qc-ocr"
cp "$MAC/Support/Info.plist" "$APP/Contents/Info.plist"
# Build number: the number of commits, so every release is higher than the last
# (updates go by it).
# QC_VERSION / QC_BUILD_NUMBER override them (testing an update).
BUILD_NUMBER="${QC_BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
if [ -n "${QC_VERSION:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $QC_VERSION" "$APP/Contents/Info.plist"
fi
if [ -n "${QC_UPDATE_FEED:-}" ]; then
    /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $QC_UPDATE_FEED" "$APP/Contents/Info.plist"
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$MAC/build/Sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$MAC/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# Languages: English is in the code, the others in Localization/<language>.lproj.
cp -R "$MAC"/Localization/*.lproj "$APP/Contents/Resources/"
APPEX="$APP/Contents/PlugIns/QuickConvertFinder.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp "$MAC/build/QuickConvertFinder" "$APPEX/Contents/MacOS/QuickConvertFinder"
cp "$MAC/Extension/Info.plist" "$APPEX/Contents/Info.plist"
# The Finder extension has the app's version and build number.
for KEY in CFBundleShortVersionString CFBundleVersion; do
    /usr/libexec/PlistBuddy -c "Set :$KEY $(/usr/libexec/PlistBuddy -c "Print :$KEY" "$APP/Contents/Info.plist")" "$APPEX/Contents/Info.plist"
done
for LPROJ in "$MAC"/Localization/*.lproj; do
    mkdir -p "$APPEX/Contents/Resources/$(basename "$LPROJ")"
    cp "$LPROJ/Localizable.strings" "$APPEX/Contents/Resources/$(basename "$LPROJ")/"
done
# Debug symbols point at the build folder's object files: not needed in the app.
strip -S "$APP/Contents/MacOS/QuickConvert" "$APP/Contents/MacOS/qc" "$APP/Contents/MacOS/qc-ocr" "$APPEX/Contents/MacOS/QuickConvertFinder"

# ffmpeg (audio and video) ships inside the app, so it also works without Homebrew.
# Our own build (Support/build-ffmpeg.sh: LGPL, no x264/x265) comes first, then Homebrew's.
FFMPEG="${QC_FFMPEG:-}"
[ -z "$FFMPEG" ] && [ -x "$MAC/build/ffmpeg/bin/ffmpeg" ] && FFMPEG="$MAC/build/ffmpeg/bin/ffmpeg"
[ -z "$FFMPEG" ] && FFMPEG="$(command -v ffmpeg || true)"
[ -z "$FFMPEG" ] && [ -x /opt/homebrew/bin/ffmpeg ] && FFMPEG=/opt/homebrew/bin/ffmpeg
if [ -n "$FFMPEG" ]; then
    echo "▸ Bundling ffmpeg ($FFMPEG)"
    python3 "$MAC/Support/bundle-ffmpeg.py" "$APP" "$FFMPEG"
else
    echo "▸ No ffmpeg found: audio and video only work once ffmpeg is installed (brew install ffmpeg)"
fi
if [ "$MODE" = "--release" ] || [ "$MODE" = "--release-unsigned" ]; then
    if [ ! -x "$APP/Contents/MacOS/ffmpeg" ]; then
        echo "✗ No ffmpeg in the app: make one with Support/build-ffmpeg.sh" >&2
        exit 1
    fi
    # Ask the original: the copy in the app is unsigned until the end, and macOS stops it.
    # Read it whole first: with pipefail, `ffmpeg | grep -q` fails when grep stops early.
    FFMPEG_CONFIG="$("$FFMPEG" -hide_banner -version)"
    if grep -q -e "--enable-gpl" -e "--enable-nonfree" <<<"$FFMPEG_CONFIG"; then
        echo "✗ This ffmpeg ($FFMPEG) has GPL parts (x264/x265) and can't be handed out like this." >&2
        echo "  Make your own ffmpeg with Support/build-ffmpeg.sh." >&2
        exit 1
    fi
fi

echo "▸ Licenses"
python3 "$MAC/Support/make-notices.py" "$APP" "$ROOT/core" "$FFMPEG"

if [ "$MODE" = "--release" ] || [ "$MODE" = "--release-unsigned" ]; then
    # The DMG window: the app, an arrow and Applications, laid out by dmgbuild (pinned with
    # hashes). Here, and not where the keys are: sign-and-pack.sh only puts the signed app in.
    echo "▸ DMG window"
    VENV="$MAC/build/dmgbuild"
    if [ ! -x "$VENV/bin/dmgbuild" ]; then
        python3 -m venv "$VENV"
        "$VENV/bin/pip" install --quiet --require-hashes --no-deps --only-binary=:all: \
            -r "$MAC/Support/dmg-requirements.txt"
    fi
    swift "$MAC/Support/make-dmg-background.swift" "$MAC/build/dmg-background"
    # Room for the signatures that come later.
    SIZE="$(( $(du -sm "$APP" | cut -f1) + 40 ))M"
    rm -f "$MAC/build/dmg-template.dmg"
    "$VENV/bin/dmgbuild" -s "$MAC/Support/dmg-settings.py" -D app="$APP" -D size="$SIZE" \
        -D background="$MAC/build/dmg-background/background.png" QuickConvert "$MAC/build/dmg-template.dmg"
fi

if [ "$MODE" = "--release-unsigned" ]; then
    echo "✓ $APP (not signed yet)"
    exit 0
fi
PACK=()
if [ "$MODE" = "--release" ]; then PACK=(--release); fi
"$MAC/Support/sign-and-pack.sh" ${PACK[@]+"${PACK[@]}"}

if [ "$MODE" = "--install" ]; then
    # One copy only: replace the one that's there (a release from the DMG is in /Applications),
    # so the Finder menu, start at login, updates and folder access all belong to that one.
    DEST="$HOME/Applications"
    [ -d /Applications/QuickConvert.app ] && DEST=/Applications
    echo "▸ Installing in $DEST"
    mkdir -p "$DEST"
    pkill -x QuickConvert 2>/dev/null || true
    rm -rf "$DEST/QuickConvert.app"
    cp -R "$APP" "$DEST/"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/QuickConvert.app"
    /System/Library/CoreServices/pbs -update
    echo "✓ $DEST/QuickConvert.app"
    if [ "$DEST" = /Applications ] && [ -d "$HOME/Applications/QuickConvert.app" ]; then
        echo "! There's a second copy in ~/Applications: move it to the Trash, or macOS mixes the two up." >&2
    fi
elif [ "$MODE" != "--release" ]; then
    echo "✓ $APP"
fi
