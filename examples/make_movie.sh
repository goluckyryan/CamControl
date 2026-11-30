#!/usr/bin/env bash
# Example from sessions/helios_moving/. Copy it into a folder of day folders
# (as bin/pull-session makes, i.e. sessions/<name>/) and edit the settings.
# Movie of this folder's day folders. Edit the settings below, then run:
#   ./make_movie.sh            (from anywhere; paths are relative to this file)
set -euo pipefail

# ── settings ────────────────────────────────────────────────────────────────
# One line per day: "YYYY-MM-DD  HH:MM-HH:MM [HH:MM-HH:MM ...]".
# Ranges include the start, exclude the end. No range = the whole day.
# Gaps between ranges and between days are cut, so pieces play back to back.
DAYS=(
  "2026-11-23  08:00-12:10  12:36-15:00"
  "2026-11-24  06:12-10:00"
#  "2026-11-30  06:00-17:00"
)

FPS=48            # playback rate; one frame = one 60 s capture, so 24 fps = 24 min per second
TIMESTAMP=1       # 1 = burn in the capture time, 0 = clean picture
DEFLICKER=1       # 1 = smooth brightness changes between frames
CRF=18            # quality, lower is better (18 visually lossless, 23 smaller)
OUT="movie_${DAYS[0]:0:10}..${DAYS[-1]:0:10}_${FPS}fps.mp4"   # written in this folder
# ────────────────────────────────────────────────────────────────────────────

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"

args=("$HERE" -fps "$FPS" -crf "$CRF" -out "$HERE/$OUT")
for d in "${DAYS[@]}"; do args+=(-day "$d"); done
(( TIMESTAMP )) || args+=(-no-timestamp)
(( DEFLICKER )) && args+=(-deflicker)

exec "$REPO/bin/days-movie" "${args[@]}"
