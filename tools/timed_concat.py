#!/usr/bin/env python3
"""Put timestamped frames on one constant clock for ffmpeg's concat demuxer.

usage: timed_concat.py FRAMES_DIR OUT_LIST TIMES_OUT -fps N [-cut SEC] [-speed SEC]
                      [-from ISO] [-to ISO]
prints: frames= segments= span= shown= cut= median= speed= duration=

Each frame is shown for the time that really passed until the next one, divided
by a single speed factor, so a second of video covers the same amount of real
time everywhere. Frames captured 12 s apart and frames captured 50 s apart keep
that ratio instead of each getting the same instant on screen.

A gap longer than -cut is dead time -- the camera was off, asleep or starved --
and is dropped rather than held: the frame before it stays for one normal
interval, then the clock jumps forward. -speed defaults to the median interval
times the playback rate, so a typical frame lasts exactly one playback frame.

OUT_LIST is the ffmpeg concat list and TIMES_OUT is "name<TAB>time<TAB>start<TAB>
hold" for tools/gen_ass.py, both with times already in video seconds.

Flags take one dash, like every other command in this repo.
"""
import argparse
import datetime
import statistics
import sys

from frames import list_frames

TICK_RATE = 1200     # concat timestamp resolution, ticks per second


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("frames")
    ap.add_argument("out_list")
    ap.add_argument("times_out")
    ap.add_argument("-fps", type=float, required=True)
    ap.add_argument("-cut", type=float, default=0)
    ap.add_argument("-speed", type=float, default=0)
    ap.add_argument("-from", dest="start")
    ap.add_argument("-to", dest="end")
    a = ap.parse_args()

    frames = list_frames(a.frames)
    # Both ends are inclusive: filenames have one-second resolution, so asking
    # for 16:45 means the frame taken at 16:45 is in.
    if a.start:
        begin = datetime.datetime.fromisoformat(a.start)
        frames = [f for f in frames if f[1] >= begin]
    if a.end:
        end = datetime.datetime.fromisoformat(a.end)
        frames = [f for f in frames if f[1] <= end]
    if len(frames) < 2:
        sys.exit(f"need two timestamped frames in {a.frames}"
                 f"{' for that time range' if a.start or a.end else ''}")
    gaps = [(tb - ta).total_seconds()
            for (_pa, ta), (_pb, tb) in zip(frames, frames[1:])]

    live = [g for g in gaps if a.cut <= 0 or g <= a.cut]
    median = statistics.median(live)
    # A typical frame gets one playback frame of screen time; everything else
    # scales from the same clock.
    speed = a.speed if a.speed > 0 else median * a.fps
    # One hold per frame, so the last frame is in the list too; the concat
    # demuxer ignores the final duration, but the frame must still be shown.
    holds = [g if a.cut <= 0 or g <= a.cut else median for g in gaps] + [median]

    span = (frames[-1][1] - frames[0][1]).total_seconds()
    shown = sum(holds[:-1])          # holds[-1] is the last frame's own screen time
    segments = 1 + sum(1 for g in gaps if a.cut > 0 and g > a.cut)

    with open(a.out_list, "w") as f, open(a.times_out, "w") as times:
        f.write("ffconcat version 1.0\n")
        start = 0.0
        for (p, t), h in zip(frames, holds):
            hold = h / speed
            # Absolute, so the list does not care where ffmpeg is run from.
            f.write(f"file '{p.resolve()}'\n")
            # Without this each still is read on image2's default 25 fps
            # clock, so above 25 fps two frames can round onto the same tick
            # and ffmpeg silently drops one. 1200 divides 24/25/30/48/60, so
            # holds stay exact. ("option" needs ffmpeg 5.0 or newer.)
            f.write(f"option framerate {TICK_RATE}\n")
            f.write(f"duration {hold:.6f}\n")
            times.write(f"{p.name}\t{t.isoformat()}\t{start:.6f}\t{hold:.6f}\n")
            start += hold

    print(f"frames={len(frames)}")
    print(f"segments={segments}")
    print(f"span={span:.0f}")
    print(f"shown={shown:.0f}")
    print(f"cut={span - shown:.0f}")
    print(f"median={median:.1f}")
    print(f"speed={speed:.1f}")
    print(f"duration={shown / speed:.1f}")


if __name__ == "__main__":
    main()
