#!/bin/bash
# Fetches Sparkle (automatic updates) into mac/build/Sparkle, once: the framework that
# goes into the app, and the tools to make signing keys and the update feed.
set -euo pipefail
VERSION="2.10.1"
SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
MAC="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$MAC/build/Sparkle"
[ -d "$DEST/Sparkle.framework" ] && exit 0
mkdir -p "$MAC/build"
TARBALL="$MAC/build/Sparkle-$VERSION.tar.xz"
if [ ! -f "$TARBALL" ]; then
    echo "▸ Downloading Sparkle $VERSION"
    curl -fsSL --proto '=https' -o "$TARBALL.part" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
    mv "$TARBALL.part" "$TARBALL"
fi
ACTUAL="$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)"
if [ -n "$SHA256" ] && [ "$ACTUAL" != "$SHA256" ]; then
    echo "✗ The Sparkle download doesn't match (sha256 $ACTUAL)" >&2
    exit 1
fi
rm -rf "$DEST"
mkdir -p "$DEST"
tar -xf "$TARBALL" -C "$DEST"
echo "▸ Sparkle $VERSION in $DEST (sha256 $ACTUAL)"
