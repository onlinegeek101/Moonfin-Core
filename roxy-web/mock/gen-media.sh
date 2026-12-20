#!/bin/sh
# Builds the mock server's test media into $1 (default ./media): a 10 minute
# 1080p H.264/AAC movie, an fMP4 HLS copy of it, and 120 poster/backdrop
# image variants at the sizes server.mjs serves, in JPEG and WebP.
set -e
OUT=${1:-media}
mkdir -p "$OUT/img" "$OUT/hls"
[ -f "$OUT/movie.mp4" ] || ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=size=1920x1080:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 600 \
  -c:v libx264 -preset veryfast -b:v 8M -g 48 -keyint_min 48 -sc_threshold 0 -c:a aac -b:a 192k -movflags +faststart "$OUT/movie.mp4"
[ -f "$OUT/hls/main.m3u8" ] || ffmpeg -hide_banner -loglevel error -i "$OUT/movie.mp4" -c copy -f hls -hls_time 6 -hls_playlist_type vod \
  -hls_segment_type fmp4 -hls_fmp4_init_filename init.mp4 -hls_segment_filename "$OUT/hls/seg%d.m4s" "$OUT/hls/main.m3u8"
i=0
while [ $i -lt 120 ]; do
  if [ ! -f "$OUT/img/b${i}_1920.webp" ]; then
    # Fractal detail on smooth color fields compresses about like real key
    # art, so byte sizes land near real posters and backdrops.
    X=$(awk "BEGIN{print -0.78 + ($i % 12) * 0.012}"); Y=$(awk "BEGIN{print 0.05 + int($i / 12) * 0.015}")
    ffmpeg -hide_banner -loglevel error -f lavfi -i "mandelbrot=s=1920x1080:start_scale=0.4:start_x=$X:start_y=$Y,hue=h=$((i * 29 % 360))" -frames:v 1 -y "$OUT/img/base.png"
    for s in 240 360 540 810; do
      ffmpeg -hide_banner -loglevel error -i "$OUT/img/base.png" -vf "crop=720:1080,scale=-2:$s" -q:v 3 -y "$OUT/img/p${i}_$s.jpg"
      ffmpeg -hide_banner -loglevel error -i "$OUT/img/base.png" -vf "crop=720:1080,scale=-2:$s" -c:v libwebp -quality 90 -y "$OUT/img/p${i}_$s.webp"
    done
    for s in 480 960 1440 1920; do
      ffmpeg -hide_banner -loglevel error -i "$OUT/img/base.png" -vf "scale=$s:-2" -q:v 3 -y "$OUT/img/b${i}_$s.jpg"
      ffmpeg -hide_banner -loglevel error -i "$OUT/img/base.png" -vf "scale=$s:-2" -c:v libwebp -quality 90 -y "$OUT/img/b${i}_$s.webp"
    done
  fi
  i=$((i+1))
done
rm -f "$OUT/img/base.png"
echo media ready in "$OUT"
