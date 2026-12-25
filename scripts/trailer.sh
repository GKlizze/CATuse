#!/bin/zsh
# Films the trailer: scripts/trailer.sh [uk|en] [fps] [half] [act …]  ->  build/trailer/<lang>.mp4
# half 2 makes a small and quick one; with names of acts only those are filmed again. Needs ffmpeg, python3 with numpy and the pictures of the window (Tests/CATuseTests/WindowPictures.swift).
set -euo pipefail
cd "$(dirname "$0")/.."
L=${1:-en} FPS=${2:-60} HALF=${3:-1}; shift $(( $# < 3 ? $# : 3 ))
ALL=(hello yarn post plant bowl love pointer paint all bones goodbye) ACTS=($@); [[ $# -gt 0 ]] || ACTS=($ALL)
OUT=build/trailer; mkdir -p $OUT
if [[ ! -d build/pictures ]]; then CATUSE_PICTURES=$PWD/build/pictures swift test --filter WindowPictures </dev/null >/dev/null; fi
swift build -c release --product catsheet >/dev/null
film() {
  local f=$OUT/$L-$1; rm -f $f.rgba; mkfifo $f.rgba
  .build/release/catsheet trailer $f.rgba $1 --lang $L --fps $FPS --half $HALF & local p=$!
  ffmpeg -y -loglevel error -f rawvideo -pix_fmt rgba -s $((1920 / HALF))x$((1080 / HALF)) -framerate $FPS -i $f.rgba -c:v libx264 -preset veryfast -crf 12 -pix_fmt yuv420p $f.mp4 </dev/null
  wait $p; rm -f $f.rgba
}
# a few at a time: each keeps a processor and the graphics busy
for a in $ACTS; do
  while (( ${#jobstates} >= 5 )); do sleep 0.1; done
  film $a &
done
wait
: > $OUT/$L.txt; for a in $ALL; do echo "file '$L-$a.mp4'" >> $OUT/$L.txt; done
python3 Art/trailer_sound.py $OUT/$L.wav ${ALL/#/$OUT/$L-}
ffmpeg -y -loglevel error -f concat -i $OUT/$L.txt -i $OUT/$L.wav -c:v libx264 -preset slow -crf 20 -tune animation -pix_fmt yuv420p -movflags +faststart -af "volume=8.5dB,alimiter=limit=0.85:level=false" -c:a aac -b:a 160k -shortest $OUT/$L.mp4 </dev/null
# the film without sound that plays by itself in the README
if command -v img2webp >/dev/null; then
  PICS=$(mktemp -d); trap 'rm -rf "$PICS"' EXIT
  ffmpeg -y -loglevel error -i $OUT/$L.mp4 -vf "fps=15,scale=880:-2:flags=lanczos" -compression_level 1 $PICS/%04d.png </dev/null
  img2webp -loop 0 -kmin 9 -kmax 15 -lossy -q 85 -m 3 -d 67 $PICS/*.png -o $OUT/preview-$L.webp >/dev/null 2>&1
fi
ls -la $OUT/*$L.(mp4|webp)
