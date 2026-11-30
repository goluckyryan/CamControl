#!/usr/bin/env bash
# Example from sessions/helios_moving/. Copy it into a folder of day folders
# (as bin/pull-session makes, i.e. sessions/<name>/) and edit the settings.
# Turn a movie in this folder into a GIF. Edit the settings below, then run:
#   ./make_gif.sh                 newest .mp4 in this folder
#   ./make_gif.sh some_movie.mp4  that one instead
set -euo pipefail

# ── settings ────────────────────────────────────────────────────────────────
WIDTH=640         # pixels; height follows. 960 is about 2.5x the size
FPS="12"            # empty = the movie's own rate (every frame kept, max 50);
                  # 25 or 50 play at exactly the right speed in a GIF
SKIP=3            # keep 1 frame in every SKIP, still played at FPS:
                  # 2 = half as long and twice as fast, motion as smooth
START=""          # empty = from the beginning; seconds or MM:SS
DUR=""            # empty = to the end; seconds or MM:SS
DITHER=bayer      # bayer | none | sierra2_4a (smoother, ~50% bigger)
DENOISE=1         # 1 = light denoise (about half the size), 0 = off
LOOP=0            # 0 = forever, -1 = play once, N = repeat N times
OUT=""            # empty = same name as the movie, .gif
# ────────────────────────────────────────────────────────────────────────────

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"

if (( $# )); then
  IN="$1"
  [[ -f "$IN" ]] || IN="$HERE/$1"      # a bare name means one in this folder
else
  IN="$(ls -t "$HERE"/*.mp4 2>/dev/null | head -1)"
  [[ -n "$IN" ]] || { echo "no .mp4 in $HERE" >&2; exit 1; }
fi
[[ -f "$IN" ]] || { echo "no such file: $1" >&2; exit 1; }

args=("$IN" -width "$WIDTH" -skip "$SKIP" -dither "$DITHER" -loop "$LOOP")
[[ -n "$FPS" ]]   && args+=(-fps "$FPS")
[[ -n "$START" ]] && args+=(-start "$START")
[[ -n "$DUR" ]]   && args+=(-dur "$DUR")
[[ -n "$OUT" ]]   && args+=(-out "$HERE/$OUT")
(( DENOISE ))     || args+=(-no-denoise)

exec "$REPO/bin/to-gif" "${args[@]}"
