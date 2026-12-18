#!/bin/bash
# Builds an ffmpeg that may be handed out with QuickConvert: LGPL only, without
# x264/x265 (GPL, and H.264/HEVC patents; the app uses macOS's own encoders for
# those), without network code, just ffmpeg and ffprobe. build.sh then ships this
# one instead of Homebrew's.
#
#   Support/build-ffmpeg.sh             downloads ffmpeg-$VERSION.tar.xz from ffmpeg.org
#   Support/build-ffmpeg.sh <tarball>   uses a source tarball you already have
#   Support/build-ffmpeg.sh --version   only says which version it would build
#
# Libraries from Homebrew: brew install lame opus libvpx dav1d
# Result: mac/build/ffmpeg (keep the tarball: it is the source to offer with a release).
set -euo pipefail

VERSION="${FFMPEG_VERSION:-9.1}"
if [ "${1:-}" = "--version" ]; then echo "$VERSION"; exit 0; fi
MAC="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$MAC/build/ffmpeg-src"
PREFIX="$MAC/build/ffmpeg"
TARBALL="${1:-$MAC/build/ffmpeg-$VERSION.tar.xz}"
mkdir -p "$MAC/build"

if [ ! -f "$TARBALL" ]; then
    echo "▸ Downloading ffmpeg $VERSION from ffmpeg.org"
    curl -fL --proto '=https' -o "$TARBALL.part" "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"
    mv "$TARBALL.part" "$TARBALL"
fi
echo "▸ Broncode: $(basename "$TARBALL"), sha256 $(shasum -a 256 "$TARBALL" | cut -d' ' -f1)"

rm -rf "$WORK" "$PREFIX"
mkdir -p "$WORK"
tar -xf "$TARBALL" -C "$WORK" --strip-components 1

BREW="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
# Only Homebrew's libraries: another package manager's (MacPorts) must not slip in;
# zlib then comes from macOS itself.
export PKG_CONFIG_LIBDIR="$BREW/lib/pkgconfig"
unset PKG_CONFIG_PATH
cd "$WORK"
echo "▸ Configureren"
./configure --prefix="$PREFIX" --cc=clang \
    --enable-shared --disable-static \
    --disable-programs --enable-ffmpeg --enable-ffprobe \
    --disable-doc --disable-debug --disable-network --disable-autodetect \
    --enable-videotoolbox --enable-audiotoolbox --enable-zlib \
    --enable-libmp3lame --enable-libopus --enable-libvpx --enable-libdav1d \
    --extra-cflags="-I$BREW/include" --extra-ldflags="-L$BREW/lib" > "$MAC/build/ffmpeg-configure.log"
# The build folder (with your user name in it) would end up inside the binaries, in
# the text `ffmpeg -version` shows and the data folder: put a neutral one there.
# Installing still goes to $PREFIX (config.mak).
sed -i '' "s|$PREFIX|/usr/local|g" config.h
if grep -q -e "--enable-gpl" -e "--enable-nonfree" ffbuild/config.mak 2>/dev/null; then
    echo "✗ configure koos GPL- of nonfree-onderdelen" >&2
    exit 1
fi
echo "▸ Building (a few minutes)"
make -j"$(sysctl -n hw.ncpu)" > "$MAC/build/ffmpeg-make.log" 2>&1
make install > /dev/null
cp COPYING.LGPLv2.1 "$PREFIX/"
"$PREFIX/bin/ffmpeg" -hide_banner -version | head -1
LINKS="$(otool -L "$PREFIX/bin/ffmpeg" "$PREFIX"/lib/*.dylib)"  # whole, not piped into grep -q (pipefail)
# (Library references to $PREFIX/lib are fine: build.sh rewrites those when it copies them.)
LEAKS="$(strings -a "$PREFIX/bin/ffmpeg" "$PREFIX"/lib/*.dylib | grep -F "$HOME" | grep -v "^$PREFIX/lib/" || true)"
if [ -n "$LEAKS" ]; then
    echo "✗ The build folder is still in ffmpeg: $(head -1 <<<"$LEAKS")" >&2
    exit 1
fi
if grep -q /opt/local/ <<<"$LINKS"; then
    echo "✗ gekoppeld aan bibliotheken uit MacPorts (/opt/local)" >&2
    exit 1
fi
LICENCE="$("$PREFIX/bin/ffmpeg" -hide_banner -L | tr '\n' ' ')"
case "$LICENCE" in
    *"Lesser General Public"*) echo "✓ $PREFIX (LGPL)" ;;
    *) echo "✗ $PREFIX is not LGPL" >&2; exit 1 ;;
esac
