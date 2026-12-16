#!/bin/bash
# Makes the animations in the README and the videos for posts, from the app's own screens, so
# they can be made again when the app changes. Build the app first (mac/build.sh). Needs
# img2webp and ffmpeg (brew install webp ffmpeg). Nothing appears on your screen.
#
#   make.sh [how|tour]                 → docs/images/how.webp and tour.webp, or one of them
#   make.sh [how|tour|promo] --video     also mac/build/demos/*.mp4, for posts: 60 fps, 1080p
# As a video, the tour starts with the promo's last picture, so it can follow it. In the README
# it starts with the files.
set -euo pipefail
export LC_ALL=en_US.UTF-8

HERE="$(cd "$(dirname "$0")" && pwd)"
MAC="$(dirname "$(dirname "$HERE")")"
IMAGES="$(dirname "$MAC")/docs/images"
DIR="$MAC/build/demos"
APP="$MAC/build/QuickConvert.app/Contents/MacOS"
FILES="$DIR/files"
[ -x "$APP/QuickConvert" ] || { echo "✗ Build the app first: mac/build.sh" >&2; exit 1; }
for t in img2webp ffmpeg; do
    command -v "$t" >/dev/null || { echo "✗ $t is missing: brew install webp ffmpeg" >&2; exit 1; }
done

ONE=""; VIDEO=""
for a in "$@"; do if [ "$a" = "--video" ]; then VIDEO=1; else ONE="$a"; fi; done

echo "▸ Sample files"
rm -rf "$FILES" "$DIR"/{thumbs,shots,frames,icon.iconset}
mkdir -p "$FILES" "$DIR/thumbs" "$DIR/shots"
swiftc -O -swift-version 5 "$HERE"/*.swift -o "$DIR/demos"
"$DIR/demos" samples "$DIR/thumbs"
mv "$DIR/thumbs/sunset.jpg" "$FILES/"
"$APP/qc" merge "$DIR"/thumbs/page{1,2,3,4,5,6}.jpg --out "$FILES/scan.pdf" >/dev/null
thumb() { sips -Z "$1" -s format png "$2" --out "$DIR/thumbs/$3.png" >/dev/null; }
thumb 400 "$FILES/sunset.jpg" sunset
thumb 1300 "$FILES/sunset.jpg" sunset-large
for p in 1 2 3 4 5 6; do thumb 400 "$DIR/thumbs/page$p.jpg" "page$p"; thumb 900 "$DIR/thumbs/page$p.jpg" "large$p"; done
iconutil -c iconset "$MAC/build/AppIcon.icns" -o "$DIR/icon.iconset"
cp "$DIR/icon.iconset/icon_512x512@2x.png" "$DIR/thumbs/icon.png"

thumb 900 "$DIR/thumbs/sea.jpg" sea
# An iPhone photo, and a video of 150 MB.
sips -s format heic -s formatOptions 80 "$FILES/sunset.jpg" --out "$FILES/IMG_2041.heic" >/dev/null
ffmpeg -loglevel error -y -loop 1 -i "$DIR/thumbs/sea.jpg" -f lavfi -i "anoisesrc=d=40:c=pink:a=0.03" -t 40 -r 30 \
    -vf "crop=1920:1080:'240+200*sin(t/6)':'135+60*sin(t/4)',noise=alls=14:allf=t,format=yuv420p" \
    -c:v libx264 -preset veryfast -b:v 30M -minrate 30M -maxrate 30M -bufsize 60M -c:a aac -shortest "$FILES/holiday.mov"

echo "▸ Screens of the app"
PHOTO="$FILES/sunset.jpg"
snapshot() {
    QC_SNAPSHOT_CLEAR=1 "$APP/QuickConvert" --snapshot "$DIR/shots" "$1" -AppleLanguages "(en)" -AppleLocale en_US >/dev/null 2>&1
}
STEPS="light; home; shot:home; shelf:$PHOTO|none|shelf; shelf:$PHOTO|image.email|shelf-hot; shelf:$PHOTO|open|shelf-more"
for p in 00 10 20 30 40 50 60 70 80 90 99; do STEPS+="; toast:toast-busy-$p|Shrink for Email|sunset.jpg|0.$p"; done
STEPS+="; open:$PHOTO; shot:convert; tab:2; shot:crop; set:ratio=16:9; shot:crop-wide; run; shot:crop-done"
STEPS+="; open:$FILES/scan.pdf; shot:pages; set:pdfMode=2; shot:split; set:cuts=3; shot:split-1; set:cuts=3,5; shot:split-2; run; shot:split-done"
snapshot "$STEPS"
thumb 400 "$FILES/sunset (cropped).jpg" sunset-cropped
# The sizes in the animations are what the app really makes of the files.
done_with() { # <original> <result>: "sunset (small).jpg is done|378 kB · −88%"
    python3 - "$FILES/$1" "$FILES/$2" <<'EOF'
import os, sys
was, now = (os.path.getsize(p) for p in sys.argv[1:])
change = round((now / was - 1) * 100)
size = f"{now / 1e6:.1f} MB" if now >= 1e6 else f"{round(now / 1000)} kB"
print(f"{os.path.basename(sys.argv[2])} is done|{size} · {'−' if change < 0 else '+' if change else ''}{abs(change)}%")
EOF
}
"$APP/qc" shrink "$PHOTO" --preset email >/dev/null
STEPS="light; toast:toast-done|$(done_with sunset.jpg "sunset (small).jpg")"
"$APP/qc" convert "$FILES/IMG_2041.heic" --to jpg >/dev/null
"$APP/qc" shrink "$FILES/holiday.mov" --preset email >/dev/null
STEPS+="; toast:toast-heic-done|$(done_with IMG_2041.heic IMG_2041.jpg); toast:toast-mov-done|$(done_with holiday.mov "holiday (small).mp4")"
for p in 00 10 20 30 40 50 60 70 80 90 99; do
    STEPS+="; toast:toast-heic-busy-$p|Convert to JPG|IMG_2041.heic|0.$p; toast:toast-mov-busy-$p|Shrink for Email|holiday.mov|0.$p"
done
for f in "heic IMG_2041.heic image.jpg image.email image.png" "mov holiday.mov video.email" "pdf scan.pdf pdf.email pdf.split"; do
    read -r name file actions <<<"$f"
    STEPS+="; shelf:$FILES/$file|none|$name"
    for a in $actions; do STEPS+="; shelf:$FILES/$file|$a|$name-${a#*.}"; done
done
snapshot "$STEPS"

frames() {
    rm -rf "$DIR/frames"
    local n k; n="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo 4)"
    for ((k = 0; k < n; k++)); do "$DIR/demos" "$1" "$DIR" "$DIR/frames" "$2" "$3" "$k/$n" & done
    wait
}
webp() { # <file> <animation> <pixels per point> <frames per second>
    echo "▸ $1.webp"
    frames "$2" "$3" "$4"
    # A full frame every few frames: otherwise faint traces of earlier ones stay behind.
    img2webp -loop 0 -lossy -q 80 -m 5 -kmin 3 -kmax 7 -d $((1000 / $4)) "$DIR"/frames/*.png -o "$IMAGES/$1.webp" >/dev/null 2>&1
    rm -rf "$DIR/frames"
}
video() {
    echo "▸ $1.mp4"
    frames "$@"
    ffmpeg -loglevel error -y -framerate "$3" -i "$DIR/frames/%04d.png" -vf "scale=out_color_matrix=bt709" -c:v libx264 -preset slow -crf 17 \
        -pix_fmt yuv420p -color_primaries bt709 -color_trc iec61966-2-1 -colorspace bt709 -movflags +faststart "$DIR/$1.mp4"
    rm -rf "$DIR/frames"
}
for a in how tour promo; do
    if [ -n "$ONE" ] && [ "$ONE" != "$a" ]; then continue; fi
    case "$a" in
        how) webp how how 1.5 25; [ -z "$VIDEO" ] || video how 2 50 ;;
        tour) webp tour loop 0.6 30; [ -z "$VIDEO" ] || video tour 1 60 ;;
        promo) [ -z "$VIDEO" ] || video promo 1 60 ;;
    esac
done
for f in "$IMAGES"/*.webp "$DIR"/*.mp4; do [ -e "$f" ] && echo "✓ $f  $(($(stat -f %z "$f") / 1000)) kB"; done
