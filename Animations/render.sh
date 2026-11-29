#!/bin/bash
# Renders the onboarding clips with HyperFrames and encodes the app's copies (1280x720 H.264, no audio).
set -euo pipefail
cd "$(dirname "$0")"
OUT=../Setlist/Resources/Onboarding
mkdir -p renders "$OUT"
for clip in welcome hotcues rekordbox; do
  (cd "$clip" && npx --yes hyperframes@0.9.106 render -o "../renders/$clip-master.mp4")
  ffmpeg -v error -y -i "renders/$clip-master.mp4" -vf "scale=1280:720:flags=lanczos" \
    -c:v libx264 -crf 22 -preset slow -pix_fmt yuv420p -movflags +faststart -an "$OUT/$clip.mp4"
  echo "$clip → $OUT/$clip.mp4"
done
