#!/bin/bash
# The last part of build.sh, for the app in mac/build/QuickConvert.app: signs it and, with
# --release, makes the DMG and the update feed. Building runs other people's code (crates,
# Homebrew's libraries); this part doesn't. So GitHub can do it on a machine of its own,
# the only one that gets the keys (see .github/workflows/release.yml).
#
#   Support/sign-and-pack.sh             sign
#   Support/sign-and-pack.sh --release   sign, and make build/QuickConvert.dmg
#
# build.sh describes QC_DEVELOPER_ID, QC_NOTARY_PROFILE, QC_UPDATE_FEED and
# QC_DOWNLOAD_URL_PREFIX. QC_UPDATE_KEY_FILE is a file with the private update key, or - to
# read it from standard input; without it the key comes from the keychain.
set -euo pipefail

MODE="${1:-}"
MAC="$(cd "$(dirname "$0")/.." && pwd)"
APP="$MAC/build/QuickConvert.app"
APPEX="$APP/Contents/PlugIns/QuickConvertFinder.appex"

# Sign with, in this order:
# - QC_DEVELOPER_ID, a "Developer ID Application" certificate (paid Apple account):
#   then the app opens on every Mac.
# - the local certificate "QuickConvert Local Signing" when this Mac has one: macOS
#   then recognises every new build as the same app, so permissions such as access
#   to folders stay granted after an update. Only for this Mac.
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
    echo "▸ DMG"
    # build.sh made the window (app, arrow, Applications) as build/dmg-template.dmg, with the
    # unsigned app in it. Here only the signed app goes in, with macOS's own tools.
    TEMPLATE="$MAC/build/dmg-template.dmg"
    if [ ! -f "$TEMPLATE" ]; then
        echo "✗ No $TEMPLATE: build.sh --release or --release-unsigned makes it" >&2
        exit 1
    fi
    RW="$MAC/build/dmg-rw.dmg"
    MOUNT="$(mktemp -d)"
    rm -f "$DMG" "$RW"
    hdiutil convert -quiet "$TEMPLATE" -format UDRW -o "$RW"
    hdiutil attach -quiet -nobrowse -noautoopen -noverify -mountpoint "$MOUNT" "$RW"
    rm -rf "$MOUNT/QuickConvert.app"
    ditto "$APP" "$MOUNT/QuickConvert.app"
    # ditto doesn't always stop at a full disk: check that everything arrived, signed.
    codesign --verify --deep --strict "$MOUNT/QuickConvert.app"
    rm -rf "$MOUNT/.fseventsd"
    hdiutil detach -quiet "$MOUNT"
    hdiutil convert -quiet "$RW" -format UDZO -o "$DMG"
    rm -f "$RW"
    rmdir "$MOUNT"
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
        KEY=(--account quickconvert)
        if [ -n "${QC_UPDATE_KEY_FILE:-}" ]; then KEY=(--ed-key-file "$QC_UPDATE_KEY_FILE"); fi
        "$MAC/build/Sparkle/bin/generate_appcast" "${KEY[@]}" \
            ${QC_DOWNLOAD_URL_PREFIX:+--download-url-prefix "$QC_DOWNLOAD_URL_PREFIX"} "$MAC/build/releases"
        echo "✓ $MAC/build/releases/appcast.xml (for $QC_UPDATE_FEED)"
    fi
    echo "✓ $MAC/build/QuickConvert.dmg"
fi
