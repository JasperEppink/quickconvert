#!/bin/bash
# Builds QuickConvert.app: the Rust engine (qc), the Swift app, the icon, and
# puts them together in mac/build/QuickConvert.app.
#
#   ./build.sh            build
#   ./build.sh --install  build and copy to ~/Applications (so Finder's
#                         right-click actions and "start at login" work)
#   ./build.sh --release  build a DMG to hand out: build/QuickConvert-<version>.dmg.
#                         Refuses an ffmpeg with GPL parts (make one with
#                         Support/build-ffmpeg.sh). With QC_DEVELOPER_ID set to a
#                         "Developer ID Application: …" identity it signs for other
#                         Macs; with QC_NOTARY_PROFILE (xcrun notarytool
#                         store-credentials) it also has Apple notarise the DMG.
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
if [ "$MODE" = "--release" ]; then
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

# Sign with, in this order:
# - QC_DEVELOPER_ID, a "Developer ID Application" certificate (paid Apple account):
#   then the app opens on every Mac.
# - the local certificate "QuickConvert Local Signing" when this Mac has one: macOS
#   then recognises every new build as the same app, so permissions such as Full
#   Disk Access stay granted after an update. Only for this Mac.
# - ad hoc: works too, but macOS forgets those permissions with each build.
# Always with the hardened runtime, so no other program can put its code into QuickConvert
# and use its access to files.
RUNTIME=(--options runtime)
ENTITLEMENTS="$MAC/build/App.entitlements"
cp "$MAC/Support/App.entitlements" "$ENTITLEMENTS"
LIBRARIES=()
if [ -n "${QC_DEVELOPER_ID:-}" ]; then
    IDENTITY="$QC_DEVELOPER_ID"
    RUNTIME+=(--timestamp)
    echo "▸ Signing with $IDENTITY"
else
    # `security` fails when there's no such certificate: that's fine, then it's ad hoc.
    IDENTITY="$( (security find-certificate -c "QuickConvert Local Signing" -Z 2>/dev/null || true) | awk '/SHA-1/ {print $3; exit}')"
    if [ -n "$IDENTITY" ]; then
        echo "▸ Signing with QuickConvert Local Signing"
    else
        IDENTITY="-"
        echo "▸ Signing ad hoc (no local certificate; see mac/README.md)"
    fi
    # No team in the signature: our own libraries need an exception (see the file).
    LIBRARIES=(--entitlements "$MAC/Support/OwnLibraries.entitlements")
    /usr/libexec/PlistBuddy -c "Merge $MAC/Support/OwnLibraries.entitlements" "$ENTITLEMENTS" > /dev/null
fi
sign() { codesign --force --sign "$IDENTITY" ${RUNTIME[@]+"${RUNTIME[@]}"} "$@"; }
# Inside out: libraries, helper programs, the Finder extension (sandboxed, as macOS
# requires for extensions), then the app.
for lib in "$APP"/Contents/Frameworks/*.dylib; do
    if [ -e "$lib" ]; then sign "$lib"; fi
done
# Sparkle's own helpers first, as its documentation describes.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$SPARKLE" ]; then
    sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    sign "$SPARKLE/Versions/B/Autoupdate"
    sign "$SPARKLE/Versions/B/Updater.app"
    sign "$SPARKLE"
fi
for tool in qc qc-ocr; do sign --identifier "nl.quickconvert.$tool" "$APP/Contents/MacOS/$tool"; done
for tool in ffmpeg ffprobe; do
    if [ -e "$APP/Contents/MacOS/$tool" ]; then
        sign --identifier "nl.quickconvert.$tool" ${LIBRARIES[@]+"${LIBRARIES[@]}"} "$APP/Contents/MacOS/$tool"
    fi
done
sign --entitlements "$MAC/Extension/Extension.entitlements" "$APPEX"
sign --entitlements "$ENTITLEMENTS" "$APP"
for program in "$APP"/Contents/MacOS/* "$APPEX"; do
    INFO="$(codesign -dv "$program" 2>&1)"
    if ! grep -q "flags=.*runtime" <<<"$INFO"; then
        echo "✗ No hardened runtime: $program" >&2
        exit 1
    fi
done

if [ "$MODE" = "--release" ]; then
    # Nothing handed out may contain your home folder (user name).
    LEAKS="$(grep -rlaF "$HOME" "$APP" || true)"
    if [ -n "$LEAKS" ]; then
        echo "✗ Your home folder is still in: $(sed "s|$APP/||" <<<"$LEAKS" | tr '\n' ' ')" >&2
        exit 1
    fi
    VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")"
    DMG="$MAC/build/QuickConvert-$VERSION.dmg"
    STAGE="$MAC/build/dmg"
    echo "▸ DMG"
    rm -rf "$STAGE" "$DMG"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -volname "QuickConvert" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
    rm -rf "$STAGE"
    if [ -n "${QC_DEVELOPER_ID:-}" ]; then
        codesign --force --sign "$IDENTITY" --timestamp "$DMG"
        if [ -n "${QC_NOTARY_PROFILE:-}" ]; then
            echo "▸ Notarising with Apple (takes a few minutes)"
            xcrun notarytool submit "$DMG" --keychain-profile "$QC_NOTARY_PROFILE" --wait
            xcrun stapler staple "$DMG"
        else
            echo "! Not notarised (no QC_NOTARY_PROFILE): macOS warns when it opens." >&2
        fi
    else
        echo "! Not signed with a Developer ID: on other Macs, macOS blocks this app until it is allowed in System Settings." >&2
    fi
    # The same DMG under a fixed name: the one file of a release, so a link to
    # …/releases/latest/download/QuickConvert.dmg always gets the newest.
    cp "$DMG" "$MAC/build/QuickConvert.dmg"
    if [ -n "${QC_UPDATE_FEED:-}" ]; then
        # The update feed lists the newest DMG (as QuickConvert.dmg), signed with the update
        # key in the keychain (made once with build/Sparkle/bin/generate_keys --account quickconvert).
        echo "▸ Update feed"
        mkdir -p "$MAC/build/releases"
        rm -f "$MAC/build/releases/"*.dmg
        cp "$DMG" "$MAC/build/releases/QuickConvert.dmg"
        "$MAC/build/Sparkle/bin/generate_appcast" --account quickconvert \
            ${QC_DOWNLOAD_URL_PREFIX:+--download-url-prefix "$QC_DOWNLOAD_URL_PREFIX"} "$MAC/build/releases"
        echo "✓ $MAC/build/releases/appcast.xml (for $QC_UPDATE_FEED)"
    fi
    echo "✓ $MAC/build/QuickConvert.dmg"
elif [ "$MODE" = "--install" ]; then
    echo "▸ Installing in ~/Applications"
    mkdir -p "$HOME/Applications"
    pkill -x QuickConvert 2>/dev/null || true
    rm -rf "$HOME/Applications/QuickConvert.app"
    cp -R "$APP" "$HOME/Applications/"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/QuickConvert.app"
    /System/Library/CoreServices/pbs -update
    echo "✓ $HOME/Applications/QuickConvert.app"
else
    echo "✓ $APP"
fi
