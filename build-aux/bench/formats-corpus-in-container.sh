#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Runs inside shotwell-bench:p9 (called by make-formats-corpus.sh) with the corpus volume at /corpus. Makes three
# corpus sets from real photographs of the set real3k and from the files of Wikimedia Commons in the set
# formats (see docs/import-measurements/fetch-formats.py):
#
#   formats-good  the images of every format the application can import, in the variants that decide what the
#                 import does (alpha, 16 bits, grayscale, CMYK, palette, interlaced, small and tiny pictures,
#                 animated ones, the eight EXIF orientations of a JPEG)
#   formats-bad   every kind of file that cannot be imported (cut at several places, empty, random bytes,
#                 a name that says another format), for each format
#   videos        short videos in the containers that the application takes, and the same cut or empty
#
# Everything is made from fixed inputs and fixed seeds, so the sets are the same each time.
set -euo pipefail
src=/corpus/sets/real3k/photos
com=/corpus/sets/formats/photos
good=/corpus/sets/formats-good/photos
bad=/corpus/sets/formats-bad/photos
vid=/corpus/sets/videos/photos
rm -rf /corpus/sets/formats-good /corpus/sets/formats-bad /corpus/sets/videos
mkdir -p "$good" "$bad" "$vid"
work=$(mktemp -d); cd "$work"

mapfile -t jpgs < <(find "$src" -type f | sort); first=${jpgs[0]}; second=${jpgs[700]}
convert "$first" -auto-orient -resize 1600x1600 -strip a.png
convert "$second" -auto-orient -resize 1200x1200 -strip b.png
convert a.png -resize 300x300 small.png
# a transparency that is not all or nothing
convert a.png \( -size 1600x1067 radial-gradient:white-black \) -alpha off -compose CopyOpacity -composite alpha.png
convert alpha.png -resize 300x300 alpha_small.png

# --- JPEG
convert a.png -quality 90 "$good/jpeg_baseline.jpg"
convert a.png -quality 90 -interlace Plane "$good/jpeg_progressive.jpg"
convert a.png -quality 90 -colorspace Gray "$good/jpeg_gray.jpg"
convert a.png -quality 90 -colorspace CMYK "$good/jpeg_cmyk.jpg"
convert a.png -quality 90 -sampling-factor 4:4:4 "$good/jpeg_444.jpg"
convert small.png -quality 90 "$good/jpeg_small_300.jpg"
convert a.png -resize 100x100 -quality 90 "$good/jpeg_100.jpg"
convert a.png -resize 1x1\! -quality 90 "$good/jpeg_1x1.jpg"
convert a.png -resize 512x512 -quality 90 "$good/jpeg_512.jpg"
convert a.png -resize 513x513 -quality 90 "$good/jpeg_513.jpg"
convert b.png -rotate 90 -quality 90 -resize 400x1200 "$good/jpeg_portrait.jpg"
for o in top-left top-right bottom-right bottom-left left-top right-top right-bottom left-bottom; do
    convert a.png -quality 90 -orient $o "$good/jpeg_orient_$o.jpg"
done
# --- PNG
convert a.png "$good/png_rgb.png"
convert alpha.png "$good/png_rgba.png"
convert a.png -depth 16 "$good/png_16bit.png"
convert a.png -colors 64 PNG8:"$good/png_palette.png"
convert a.png -colorspace Gray "$good/png_gray.png"
convert a.png -interlace PNG "$good/png_interlaced.png"
convert small.png "$good/png_small.png"
convert alpha_small.png "$good/png_rgba_small.png"
# --- TIFF
convert a.png -compress LZW "$good/tiff_lzw.tif"
convert a.png -compress None "$good/tiff_none.tif"
convert alpha.png "$good/tiff_rgba.tif"
convert a.png -depth 16 "$good/tiff_16bit.tif"
convert a.png -colorspace Gray "$good/tiff_gray.tif"
convert small.png "$good/tiff_small.tif"
# --- BMP
convert a.png BMP3:"$good/bmp_24.bmp"
convert alpha.png -define bmp:format=bmp4 "$good/bmp_32.bmp"
convert a.png -colors 200 BMP3:"$good/bmp_8bit.bmp"
convert small.png BMP3:"$good/bmp_small.bmp"
# --- GIF
convert a.png -colors 128 "$good/gif_static.gif"
convert small.png -colors 64 "$good/gif_small.gif"
convert -delay 20 a.png \( a.png -negate \) \( a.png -flop \) -loop 0 -resize 600x600 "$good/gif_animated.gif"
# --- WebP
convert a.png -quality 80 "$good/webp_lossy.webp"
convert a.png -define webp:lossless=true "$good/webp_lossless.webp"
convert alpha.png -quality 80 "$good/webp_alpha.webp"
convert small.png -quality 80 "$good/webp_small.webp"
convert -delay 20 a.png \( a.png -negate \) -loop 0 -resize 600x600 "$good/webp_animated.webp"
# --- the others
heif-enc -q 80 a.png -o "$good/heic_photo.heic" >/dev/null 2>&1 || echo "no heic"
heif-enc -q 80 small.png -o "$good/heic_small.heic" >/dev/null 2>&1 || true
avifenc -q 60 a.png "$good/avif_photo.avif" >/dev/null 2>&1
avifenc -q 60 alpha.png "$good/avif_alpha.avif" >/dev/null 2>&1
avifenc -q 60 small.png "$good/avif_small.avif" >/dev/null 2>&1
cjxl a.png "$good/jxl_photo.jxl" -d 1 >/dev/null 2>&1
cjxl alpha.png "$good/jxl_alpha.jxl" -d 1 >/dev/null 2>&1
cjxl small.png "$good/jxl_small.jxl" -d 1 >/dev/null 2>&1
convert a.png -alpha off a.ppm; opj_compress -i a.ppm -o "$good/jp2_photo.jp2" >/dev/null 2>&1
convert small.png -alpha off s.ppm; opj_compress -i s.ppm -o "$good/jp2_small.jp2" >/dev/null 2>&1
# --- SVG: two of our own and the ones of Commons
cat > "$good/svg_shapes.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" width="800" height="600" viewBox="0 0 800 600"><rect width="800" height="600" fill="#fc0"/><circle cx="400" cy="300" r="200" fill="#36c" fill-opacity="0.6"/><path d="M100 500 L400 100 L700 500 Z" fill="none" stroke="#000" stroke-width="12"/></svg>
SVG
cat > "$good/svg_tiny.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" width="64" height="48"><rect width="64" height="48" fill="#c33"/></svg>
SVG
for f in svg_00.svg svg_01.svg; do cp "$com/$f" "$good/commons_$f"; done
for f in png_00.png tif_00.tif webp_00.webp gif_00.gif; do cp "$com/$f" "$good/commons_$f"; done

# --- the files that cannot be imported
cut_file() { # SRC DEST BYTES
    head -c "$3" "$1" > "$2"
}
declare -A sample=( [jpg]="$good/jpeg_baseline.jpg" [png]="$good/png_rgb.png" [tif]="$good/tiff_lzw.tif" [bmp]="$good/bmp_24.bmp"
    [gif]="$good/gif_static.gif" [webp]="$good/webp_lossy.webp" [avif]="$good/avif_photo.avif" [jxl]="$good/jxl_photo.jxl"
    [jp2]="$good/jp2_photo.jp2" [heic]="$good/heic_photo.heic" )
for ext in "${!sample[@]}"; do
    s="${sample[$ext]}"; [ -f "$s" ] || continue
    size=$(stat -c %s "$s")
    cut_file "$s" "$bad/${ext}_cut_half.$ext" $((size / 2))
    cut_file "$s" "$bad/${ext}_cut_header.$ext" 40
    cut_file "$s" "$bad/${ext}_cut_late.$ext" $((size - 100))
    : > "$bad/${ext}_empty.$ext"
    python3 -I - "$bad/${ext}_random.$ext" <<'PY'
import random, sys
open(sys.argv[1], "wb").write(random.Random(sys.argv[1].split("/")[-1]).randbytes(20000))
PY
    printf 'not an image at all\n' > "$bad/${ext}_text.$ext"
    # the first bytes are right, the middle is not
    python3 -I - "$s" "$bad/${ext}_corrupt_middle.$ext" <<'PY'
import random, sys
data = bytearray(open(sys.argv[1], "rb").read()); r = random.Random(1)
for _ in range(200):
    data[r.randrange(len(data) // 4, len(data) - 8)] = r.randrange(256)
open(sys.argv[2], "wb").write(bytes(data))
PY
done
# a name that says another format
cp "$good/png_rgb.png" "$bad/png_named_jpg.jpg"
cp "$good/jpeg_baseline.jpg" "$bad/jpeg_named_png.png"
cp "$good/jpeg_baseline.jpg" "$bad/jpeg_named_tif.tif"
cp "$good/tiff_lzw.tif" "$bad/tiff_named_jpg.jpg"
cp "$good/gif_static.gif" "$bad/gif_named_png.png"
# a RAW file cut, empty, and a name of a RAW file on a JPEG
raw=$(ls /corpus/sets/s1-n9-Canon_EOS_100D/photos/DCIM/*/*.CR2 /corpus/sets/s1-n9-Canon_EOS_100D/photos/*.CR2 2>/dev/null | head -1 || true)
if [ -n "$raw" ]; then
    size=$(stat -c %s "$raw")
    cut_file "$raw" "$bad/raw_cut_half.cr2" $((size / 2)); cut_file "$raw" "$bad/raw_cut_header.cr2" 100; : > "$bad/raw_empty.cr2"
fi
cp "$good/jpeg_baseline.jpg" "$bad/jpeg_named_cr2.cr2"
cp "$good/jpeg_baseline.jpg" "$bad/jpeg_named_dng.dng"
# a JPEG cut at the places of its structure: after SOI, after the first marker, inside the scan header
for n in 2 4 20 600 5000; do cut_file "$good/jpeg_baseline.jpg" "$bad/jpeg_cut_$n.jpg" $n; done

# --- videos
mk() { ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=duration=2:size=320x240:rate=25" -f lavfi -i "sine=frequency=440:duration=2" "${@:3}" "$vid/$1"; }
mk video_h264.mp4 x -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest
mk video_h264.mov x -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest
mk video_vp9.webm x -c:v libvpx-vp9 -c:a libvorbis -shortest
mk video_h264.mkv x -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest
mk video_mpeg4.avi x -c:v mpeg4 -c:a mp3 -shortest 2>/dev/null || mk video_mpeg4.avi x -c:v mpeg4 -c:a pcm_s16le -shortest
mk video_theora.ogv x -c:v libtheora -c:a libvorbis -shortest
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=duration=1:size=64x48:rate=10" -c:v libx264 -pix_fmt yuv420p "$vid/video_tiny.mp4"
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=duration=2:size=320x240:rate=25" -c:v libx264 -pix_fmt yuv420p -metadata:s:v rotate=90 "$vid/video_rotated.mp4"
cp "$com/webm_00.webm" "$vid/commons_webm_00.webm"
size=$(stat -c %s "$vid/video_h264.mp4")
head -c $((size / 2)) "$vid/video_h264.mp4" > "$vid/video_cut_half.mp4"
head -c 100 "$vid/video_h264.mp4" > "$vid/video_cut_header.mp4"
: > "$vid/video_empty.mp4"
printf 'not a video\n' > "$vid/video_text.mp4"
cp "$good/jpeg_baseline.jpg" "$vid/jpeg_named_mp4.mp4"

for set in formats-good formats-bad videos; do echo "$set: $(ls /corpus/sets/$set/photos | wc -l) files, $(du -sh /corpus/sets/$set/photos | cut -f1)"; done
