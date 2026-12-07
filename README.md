# CamControl

Camera control for a moving machine. The project started as a
time-lapse rig for watching **Helios** move — take a still every few minutes
with fixed camera settings, then turn the stills into a movie — and has grown
into the general camera-control tool it is now: fixed-parameter stills,
motion-triggered frames, and the movie tools around them. The `helios_` session
filenames are the name it was born under.

Built and tested on a Raspberry Pi 5 (Debian 13) with a **Logitech C920e**, a
**Logitech Brio 100**, a **Logitech Brio 4K** and a **4K SPL6418** (a Philips
4000-series unit; it enumerates as `XIFT SPL6418`). The full list is in
[Tested cameras](#tested-cameras).
The only things it needs are ffmpeg, v4l2-ctl and Python 3 — see
[Requirements](#requirements) for the packages.

## Requirements

| | |
|---|---|
| ffmpeg | `apt install ffmpeg` — capture, the stills, and every movie |
| v4l2-ctl | `apt install v4l-utils` — device detection and the `FIX_*` camera controls |
| Python 3 | stdlib only — f-strings and `pathlib` are the newest features used, so anything 3.6+ works (Debian 13 / Ubuntu ship 3.11+) |
| Pillow | **optional** — only `bin/folder-movie`, and only when a folder mixes image formats: `apt install python3-pil` (or `pip install Pillow`) |

There is no venv and no `requirements.txt`: the shell tools fail fast with a
`need ffmpeg`-style message when a binary is missing, and the Python tools
import nothing third-party except that one optional `PIL`.

Capture resolution is not configured per camera: `MAX_WIDTH`/`MAX_HEIGHT` in
`config.sh` are a **ceiling**, and the largest mode at or below it is chosen. The
shipped default is 2560x1440 — the largest honest 16:9 mode of the SPL6418,
whose "4K" is only an in-camera upscale (see Troubleshooting) — and a 1080p
camera like the C920e still shoots 1080p without changing anything.

`-4k`, `-2k` and `-1k` move that ceiling for one run without editing anything:
3840×2160, 2560×1440 or 1920×1080. They are still a ceiling and not a demand, so
they never make a camera produce a mode it does not have — but unlike the config
value they *say so* when the camera cannot reach the number, because a `-4k` that
quietly recorded 1080p would look exactly like one that worked. Every tool that
opens the camera takes them: `run.sh`, `bin/capture`, `bin/shot`, `bin/preview`,
and `bin/cameras`, where `bin/cameras -4k` answers "what would I actually get?"
without taking a frame.

## Tested cameras

These are the cameras the rig has actually run on. Any camera auto-detects via
`bin/cameras`; this is the set where the quirks below are already worked around.

| camera | honest max mode | notes |
|---|---|---|
| Logitech C920e | 1920×1080 | clean MJPEG; full auto/manual controls |
| Logitech Brio 100 | 1920×1080 | true 1080p; fixed focus; per-frame APP noise hushed by card name |
| Logitech Brio 4K | 3840×2160 | `046d:085e`, card `Logitech BRIO`. Real 4K — **but only on a USB 3 port, reached with a USB 3 cable**: on a USB 2.0 link it advertises nothing above 1080p (see Troubleshooting). No APP-field noise |
| 4K SPL6418 (Philips) | 2560×1440 | “4K” is an in-camera upscale; exposure manual-only; white balance is an index, not Kelvin |

Per-camera control ranges and the silent-clamp gotcha are in
[The ranges differ between cameras](#the-ranges-differ-between-cameras).

## Quickstart

Every flag in this rig takes **one** dash, long names included: `-motion`, not
`--motion`.

```sh
./bin/cameras                # what will be used, and why
./run.sh -ss                 # one still, with your settings; check the aim
./run.sh -t 5m -b            # record a frame every 5 minutes, in the background
./run.sh -t 5m -motion       # ...plus one whenever something moves
./run.sh -motion-only        # ...and nothing unless something moves
./run.sh -t 5m -I            # ...and type 'shot' / 'status' / 'stop' at it
./bin/status                 # how it is going
./bin/stop                   # stop it
./bin/make-movie             # newest session -> mp4
```

## How a frame is taken

Every frame is taken the same way, and there is no calibration anywhere:

1. open the camera
2. write the `FIX_*` values from `config.sh`
3. stream for `SHOT_SETTLE_SEC` (8 s) so those values take hold
4. keep the last frame, close the camera

The settle in step 3 is not optional and not calibration. **Controls written to
an idle camera are silently discarded** — this camera re-meters whenever a
stream opens — so the values have to go in while it is running, and they need a
few seconds to take. The values are written several times across that window,
because how soon the camera starts listening after a cold open varies.

Because nothing is inferred per frame, every frame of every run uses identical
settings. A brightness change across a long run is the scene changing, not the
camera changing its mind.

## Setting the exposure

Pin it in `config.sh`:

```sh
FIX_EXPOSURE="700"     # higher is brighter, 3..2047 on a C920e
FIX_WB="4500"          # optional; blank leaves white balance on auto
FIX_FOCUS="0"          # optional; blank leaves focus on auto
FIX_GAIN=""            # optional
```

A blank value is left on **auto** rather than frozen, so setting only
`FIX_EXPOSURE` pins exposure and leaves the rest alone — where the camera has an
auto mode to leave it in. The SPL6418 has none for exposure: it reports
`auto_exposure` as Manual Mode only and rejects every other setting, so on that
camera exposure is always manual whether or not you pin it.

### The ranges differ between cameras

They are not even the same *kind* of number. Run
`v4l2-ctl -d /dev/video0 --list-ctrls-menus` for the camera actually attached:

| control | C920e | Brio 100 | SPL6418 |
|---|---|---|---|
| `exposure_time_absolute` | 3..2047 | 5..2500 | 1..12287, but only moves the image over roughly **1..30**; flat above that |
| `white_balance_temperature` | 2000..6500, in Kelvin | 2800..7500, in Kelvin | **1..5, an index** — not Kelvin |
| `focus_absolute` | 0..250 step 5 | **absent**; fixed focus | **absent**; focus is fixed and `FIX_FOCUS` is ignored |
| `gain` | 0..255 | 0..255 | 0..255 |
| `auto_exposure` | auto or manual | auto or manual | **manual only** |

The white balance row is the one that bites. A driver **clamps an out-of-range
value silently** — no error, no non-zero exit — so `FIX_WB="4500"` written to an
SPL6418 becomes `5` and shows up only as a wrong-looking picture. Capture now
warns when it writes a value the camera will clamp:

```
warning: white_balance_temperature=4500 is outside this camera's range 1..5
and will be clamped; run 'v4l2-ctl -d ... --list-ctrls-menus' for the real ranges
```

The value is still written — the clamp stays the driver's decision, not ours.

To find a value, take single shots and look at them:

```sh
./run.sh -ss                 # -> shot-<timestamp>.jpg here
./run.sh -ss try.jpg         # -> a filename you choose
```

`bin/preview` is different: it stays on **auto**, to show what the camera would
pick for itself. `-ss` shows what *you* have picked. On a camera with no auto
exposure mode, such as the SPL6418, the two differ only by the other `FIX_*`
values — preview cannot put exposure back on auto because there is no auto.

**The camera quantises exposure to its own ladder** (…156, 312, 624, 1250…) and
snaps to the nearest rung, so asking for 700 gives 624 and 1024 gives 1250.
`bin/shot` prints the value the camera actually ran at. It is the same value on
every frame, which is what matters.

If no `FIX_*` value is set at all, capture warns and the camera meters every
shot itself — brightness will then vary frame to frame by roughly 7x, which no
amount of post-processing repairs.

## The interval

Give `run.sh` a time with a unit — `s`, `m` or `h`:

```sh
./run.sh -t 30s
./run.sh -t 5m
./run.sh -t 1h -duration 8h         # hourly, for eight hours
./run.sh -t 5m -b                   # detached; stop with bin/stop
./run.sh -t 5m -n                   # print the command instead of running it
```

**Minimum 1 second** — frame filenames have one-second resolution, so anything
faster would write two frames into the same name; under 2 s `bin/capture` warns
that jitter could cost a frame. An interval under ~29 s also leaves no room for
the motion watcher at all (below). The default lives in `INTERVAL_SEC` in `config.sh`, and is recorded
in each session's `session.json`, which every other tool reads — so old
sessions keep reporting correctly if you change the default later.

Shots fire on a schedule anchored to the session start, so the time each shot
takes cannot accumulate into drift over days.

Longer intervals make **shorter** films from the same wall-clock run:

| interval | speedup at 24 fps | 1 h becomes | 24 h becomes |
|---|---|---|---|
| 30 s | 720x | 5 s | 2 min |
| 5 min | 7200x | 0.5 s | 12 s |
| 1 h | 86400x | — | 1 s |

Use `-fps` to pull a long-interval session back to a watchable length:
`./bin/make-movie -fps 8`.

Storage, measured at 1080p `-q:v 2` (~180 kB per frame):

| interval | frames/day | per day | per week | per month |
|---|---|---|---|---|
| 30 s | 2880 | ~520 MB | ~3.6 GB | ~15 GB |
| 5 min | 288 | ~52 MB | ~0.36 GB | ~1.6 GB |
| 1 h | 24 | ~4 MB | ~30 MB | ~130 MB |

At 4K a frame measures ~560 kB, so roughly 3x that:

| interval | frames/day | per day | per week | per month |
|---|---|---|---|---|
| 30 s | 2880 | ~1.6 GB | ~11 GB | ~48 GB |
| 5 min | 288 | ~160 MB | ~1.1 GB | ~4.8 GB |
| 1 h | 24 | ~13 MB | ~94 MB | ~400 MB |

A 30-second interval at 4K fills a disk in a way a 5-minute one does not; check
`df -h` before committing to a long fast run. `MIN_FREE_MB` refuses to start
below 2 GB free, which is a floor, not a budget for the run ahead.

## Working hours only

`-hours` and `-days` limit when frames are taken. Outside that window the
camera is closed: no timed frames and no motion watching. The session itself
keeps running, so a boot service or a week-long run is still one session.

```sh
./run.sh -t 5m -hours 05-19 -weekdays     # Mon-Fri 05:00-19:00, nothing else
./install.sh -t 10m -hours 05-19 -weekdays
./run.sh -motion-only -hours 19-05        # nights only: someone in the hall
```

- **Hours** use the 24 h clock. The start is included and the end is not, so
  `05-19` takes a frame at 05:00:00 but not at 19:00:00. Minutes are fine too
  (`5:30-19:00`). If the end is earlier than the start, the window runs
  overnight (`19-05`), and it counts as part of the day it starts on.
- **Days** accept `mon-fri` (or `-weekdays`), `weekend`, `mon,wed,fri`,
  `fri-mon`, or `1-5` with 1 = Monday.
- **On by default:** `config.sh` ships with `ACTIVE_HOURS="05-19"` and
  `ACTIVE_DAYS="mon-fri"`, so every run and the boot service rest overnight
  and at weekends. `-always` ignores them for one run (e.g. a weekend test
  shot); empty them in `config.sh` to shoot around the clock again.
- The first frame of each window lands **on its opening minute** (05:00:00),
  and the interval counts on from there. The grid is not carried across a
  closed stretch.
- The log says `resting` when the window closes and `active` when it opens.
  `bin/status` reports the same, and does not count the night as missing
  frames.
- `bin/make-movie` already drops gaps longer than 1.5 intervals, so nights and
  weekends are cut out of the film.
- A `shot` typed at an `-I` session is still taken outside the window. The
  `hours` and `days` commands change the window while the session runs.
- Holidays are not known: a public holiday on a weekday is shot like any
  other weekday.

## Motion-triggered frames

`-motion` also watches the scene between the scheduled frames and takes an
extra still when something moves. `MOTION=1` in `config.sh` turns it on for
every session instead, so you do not have to remember the flag:

```sh
./run.sh -t 5m -motion
./bin/capture -interval 300 -motion -sensitivity 1.5 -cooldown 30
```

The capture device belongs to whoever has it open, so there is no background
watcher. In the idle gap between scheduled frames, `bin/capture` opens the
camera's *small* mode — the largest one at or below
`MOTION_MAX_WIDTH`/`MOTION_MAX_HEIGHT` — pipes the frames, scaled down and
greyscaled, through `tools/motion_watch.py`, and closes again. A trigger is
`MOTION_SENS` percent of the picture changing **against
both** of the two previous frames: that is what a one-frame sensor glitch
cannot survive, and what a lamp switching on does not qualify as (a step is
a change of scene, not motion). The shutter also never fires off the watcher
alone twice in a hurry: `MOTION_COOLDOWN_SEC` spaces motion frames.

Motion frames go into the same `frames/` folder through exactly the shot
path described above — same fixed settings, same settle — so in the movie
they are indistinguishable from timed frames except that they arrive off
the grid. The grid itself never moves for a motion frame. (`-hot` changes
only *how fast* the frame is saved, and defaults on for `-motion-only`,
off for `-motion`; see below.)

Things worth knowing:

- Watching only happens in an idle gap of `SHOT_SETTLE_SEC + 5` (13 s) or
  more; below that the camera is in a shot or in the handover back from the
  watcher. A shot also streams `SHOT_SETTLE_SEC`, so an interval under ~29 s
  leaves no window at all and `bin/capture` says so at startup — a 30 s
  interval clears the floor by a second or two, a 5 m one spends almost the
  whole gap watching. Motion-only sessions watch for the entire session, so
  no interval can starve them.
- The watcher re-writes the `FIX_*` controls on every open (the camera
  re-meters when a stream starts, and a brightness step reads as the whole
  scene moving) and ignores the first `MOTION_WARMUP_SEC` seconds of each
  window while that lands.
- Tuning signal: when a watch window ends with its peak change above half
  the trigger level, the watcher prints `motion: none (N frames, peak
  P%)`. It goes to the terminal, or to `supervisor.log` in a background
  session. Wind-blown foliage and night headlights are the classic false
  triggers; raise `MOTION_SENS` when the log says the scene "almost" moves.
  Measured the other way: with `FIX_EXPOSURE` set, the differ's own noise
  floor is ~0.003% (one stray pixel per frame at worst), so dropping to
  `-sensitivity 0.5` or `0.2` for a dim or distant subject carries a
  thirty-fold safety margin against noise-only triggers.
- `session.json` records `motion: {enabled, timed, sensitivity,
  cooldown_sec, delay_sec, triggered}` and `bin/status` prints a one-line summary.

### Motion only

`-motion-only` drops the clock entirely: **no frames are recorded unless
something moves.** It implies `-motion`, ignores `-t` — there are no timed
frames, the value only travels into `session.json` — and follows the same
cooldown and settle rules. `MOTION_ONLY=1` in `config.sh` makes it the default.

```sh
./run.sh -motion-only                    # until stopped
./run.sh -motion-only -duration 8h -b    # eight hours of watching, detached
```

The watcher runs in bounded windows (`MOTION_WINDOW_SEC`, default 600 s)
rather than one endless stream, so the camera is released periodically and
the `FIX_*` values are re-written. Note what that costs: **every reopen is
blind for about 3 s** (stream open plus `MOTION_WARMUP_SEC`), so motion in
the first seconds of a session or window cannot be seen — windows are long
by default precisely to make those blind moments rare.

By default `-motion-only` also watches in *hot* mode (`-hot`, or
`MOTION_HOT=1`): the stream runs at full shot resolution and ffmpeg keeps the
newest frame's JPEG in RAM (`/dev/shm`) the whole time — the camera's MJPEG
frames ARE JPEGs, so this is a packet copy, not a re-encode, and the held
frame is exactly what the camera saw. A trigger then saves that frame with a
file move: **sub-second, and it shows the scene at the moment of the
trigger**, not 8 s after it — the one-second hold below is what pushes that
moment slightly later. The cost is continuous CPU (about one core while
watching); `-no-hot` (`MOTION_HOT=0`) goes back to the small watcher and the
slow reopen, and is what `-motion` uses by default — there a timed frame is
always due soon anyway, and motion frames deliberately stay pixel-identical to
timed ones. Leaving `MOTION_HOT` empty in `config.sh` is what picks hot for
motion-only and cold for `-motion`.

A hot trigger is also *held back* for a moment: the shipped `MOTION_DELAY_SEC`
of 1 keeps the watch stream open a second after the trigger and saves the
frame from that moment — the walking subject has reached the frame instead of
having just entered its edge. The hold never runs past the end of the watch
window, so a scheduled shot is never late; the frame it saves is simply the
one at deadline. `-delaySec 0` saves the triggering frame itself. Set the
hold by how fast the subject is: a car is gone again inside a second, so it
wants 0 or close to it, while someone walking is only properly in shot a
second or two after they first trip the differ.

Without hot mode a motion-triggered frame is still a full shot: the
watcher hands the camera to `take_shot`, which streams `SHOT_SETTLE_SEC`
before keeping the frame, so the picture is several seconds old when it
lands. For a fixed scene that is free; for a moving subject it means the
person may be gone from the frame. `MOTION_SETTLE_SEC` shortens just the
motion frames' settle (minimum 2 s; it applies to non-hot watchers only,
since a hot frame is a frame already watched rather than one still to be
settled). The hold above still applies here — it just postpones the reopen
instead of advancing a held frame.

After a real trigger, `capture.log` shows `Broken pipe` lines from ffmpeg —
it was writing to the watcher when the decision was made. That is the
trigger path working, not a fault (same for the odd `overread 8` line when
the camera's final frame is cut short). An empty scene means an empty
session — that is the feature, not a failure; `bin/status` will not nag about
overdue frames in this mode, and it measures the capture rate from the frames
that actually arrived instead of projecting from a cadence. Beware before
committing to a long run: with no interval to lean on, disk use is entirely up
to the scene, and a busy street at `-sensitivity 1` is not the same bargain
as a still bedroom. The movie's "speedup" number also stops meaning much —
motion-only sequences have no uniform speed to describe.

## Commands

| | |
|---|---|
| `run.sh -t <time>` | record; `30s`, `5m`, `1h` — add `-motion` to also shoot on movement, `-motion-only` to shoot *only* on movement, `-I` to type commands at it while it runs |
| `run.sh -ss [out.jpg]` | one still with your fixed settings |
| `bin/cameras` | list video devices, show which is chosen and why |
| `bin/preview [out.jpg]` | one still on **auto**, to check framing |
| `bin/shot [out.jpg]` | one still with your **fixed** settings (same as `-ss`) |
| `bin/capture` | run a session (`run.sh` is the friendlier front door) |
| `bin/stop [session]` | stop a running session |
| `bin/status [session]` | frames, gaps, capture rate, disk |
| `bin/make-movie [session]` | session frames -> mp4 |
| `bin/folder-movie FOLDER` | **any** folder of images -> mp4 |
| `bin/resize-movie FILE` | re-encode an existing video smaller, e.g. 4K -> 1K |
| `bin/to-gif FILE` | video -> animated GIF, palette built for that video |
| `bin/pull-session HOST ID DEST` | copy a remote session's new frames here, filed into one folder per day |
| `bin/days-movie DEST` | day folders -> mp4, optionally the same hours of each day |
| `install.sh -t <time>` | record at every boot, unattended — see [Running at boot](#running-at-boot) |

`run.sh` takes `-t` / `-time`, `-ss` / `-single-shot`, `-n` / `-dry-run` and
`-h` / `-help`; everything else is passed straight through to `bin/capture`.

`bin/capture` takes `-i` / `-interval N`, `-d` / `-duration N`, `-device PATH`,
`-name NAME`, `-b` / `-background`, `-I` / `-interactive` (see
[Talking to a session while it runs](#talking-to-a-session-while-it-runs)),
and `-motion` / `-motion-only` /
`-no-motion` with `-sensitivity N` (percent, greater than 0, up to 100), `-cooldown N`
(seconds), `-delaySec N` (save the frame N seconds after the trigger, min
0.1), and `-hot` / `-no-hot` (save the watched frame directly, or reopen
and settle).

`bin/make-movie` takes `-fps N`, `-speed N`, `-cut SEC`, `-from WHEN`,
`-to WHEN`, `-timestamp`, `-deflicker`, `-preset P`, `-crf N`, `-out PATH`.
`bin/folder-movie` takes
`-fps N`, `-timestamp`, `-deflicker`, `-preset P`, `-crf N`, `-out PATH`,
`-size WxH` and `-recursive`; it plays every image for the same instant, since
a folder from elsewhere has no clock in it.

`-from` and `-to` take a date or date and time (`2026-11-04`,
`"2026-11-04 16:45"`), both ends inclusive, so a slice can be rendered without
touching the frames. A range gets its own default filename
(`helios_<session>_<from>..<to>.mp4`) rather than overwriting the whole
session's movie; `-out PATH` sets the name outright.

`bin/resize-movie` re-encodes one existing video at a smaller size instead of
building one from frames: `-1k` / `-2k` / `-4k` fit it inside the same ceilings
`run.sh` uses, the aspect ratio is kept and the source is never touched. The
default name is `<name>_1K.mp4` beside the input; `-out PATH` overrides it and
is refused if it would overwrite the input.

A session's frames are not evenly spaced: motion triggers add frames between the
scheduled ones, and a camera that was off adds gaps. `bin/make-movie` reads the
time out of every filename and holds each frame for the time that really passed
until the next one, scaled by one speed factor — so a second of video covers the
same amount of real time everywhere instead of every frame getting an equal
instant. `-speed N` sets how many real seconds one second of video covers
(default: the median spacing times `-fps`), and `-cut SEC` drops dead gaps
(camera off or asleep) instead of holding the last frame through them; `-cut 0`
keeps every gap. Both are printed before the encode.

`bin/to-gif` turns a video into an animated GIF (`<name>.gif` beside it by
default). It builds a palette from the video itself and redraws only the changed
part of each frame. By default it keeps every frame, up to 50 fps (the fastest
rate GIF viewers play), at 640 px wide with a light denoise and `bayer`
dithering. Sensor noise changes every pixel of every frame and GIF stores all of
it, so the denoise roughly halves the file. `-width W`, `-fps N`, `-start T`,
`-dur T`, `-colors N`, `-dither bayer|none|sierra2_4a`, `-no-denoise`, `-loop N`
and `-out PATH` adjust it. `-skip N` keeps 1 frame in every N but still plays at
`-fps`, so the GIF is N times shorter and faster with motion just as smooth;
lowering `-fps` instead keeps the length and makes motion choppier. Expect about 1.6 MB per second of GIF at 640 wide and
24 fps; width and fps are the main levers on size.

Every default these flags override lives in `config.sh`; all of them are
listed in [Every value config.sh controls](#every-value-configsh-controls).

## Running at boot

```bash
./install.sh -t 10m          # a frame every ten minutes, from every boot on
```

That writes `~/.config/systemd/user/CamControl.service` and starts it. It is a
**user** service, so the capture runs as you, with your `/dev/video` access and
your `config.sh` — no root, nothing in `/etc`.

Anything `run.sh` accepts can go with it, and the interval is checked before
anything is installed:

```bash
./install.sh -t 5m -motion   # five-minute frames, plus one on movement
./install.sh -motion-only -2k
./install.sh -n -t 10m       # print the unit and the command, install nothing
./install.sh -uninstall      # stop it, disable it, delete the unit
```

Three flags are refused: `-b` (systemd has to own the process), `-I` (there is
no terminal to type at) and `-ss` (nothing to supervise).

Once it is in:

| | |
|---|---|
| `systemctl --user status CamControl` | is it running |
| `systemctl --user stop CamControl` | stop this session — the same clean stop as `bin/stop` |
| `systemctl --user restart CamControl` | stop it and start a fresh session |
| `journalctl --user -u CamControl -f` | watch it start |

`bin/status`, `bin/stop` and `bin/make-movie` all work on the service's session
exactly as on a hand-typed one; its own log is `sessions/<id>/capture.log`, and
only the startup lines before the session folder exists go to the journal.

Three things worth knowing:

- **Lingering.** A user service only exists while you are logged in, so
  `install.sh` turns on lingering (`loginctl enable-linger`) — it asks for sudo
  if it has to. Without it the capture starts when you log in, not at boot.
- **It retries.** A USB camera is often not enumerated yet when the user
  manager starts at boot, so the unit is `Restart=always` with a ten-second
  gap: a camera plugged in later is picked up, and a reboot while the service
  runs simply opens a new session on the way back.
- **It never stops on its own.** `MIN_FREE_MB` (`config.sh`) is checked when a
  session *starts*, not while it runs, so a `-t 10m` left alone for months will
  eventually fill the disk — at which point the service fails its start check
  and keeps retrying rather than overrunning. Clear out old `sessions/` folders,
  or point `SESSIONS_DIR` at a disk you can afford.

To change the interval, run the installer again — it rewrites the unit and
restarts the service:

```bash
./install.sh -t 5m
```

## Talking to a session while it runs

`-I` (or `-interactive`) makes a session read commands from your terminal
while it captures. It is a way to change your mind mid-run, not to change what
the run *is*: timed, motion, and motion-only each decide their own cadence and
none of them can be switched into another. `-I` therefore stays in the
foreground — `-b` is ignored, because a detached session has no terminal left
to type into.

While it runs, the session waits behind a `> ` prompt. It means the console
is listening, not that the camera is free: a command is carried out at the top
of the loop that owns the camera, so the session's own output can land before
the prompt returns.

```sh
./run.sh -t 5m -I                      # frames every 5 min, and you have the wheel
./run.sh -motion-only -I               # nothing recorded unless something moves
```

| command | what it does |
|---|---|
| `shot` | take a frame now |
| `interval T` | time between timed frames, as `-t` (`30s`, `5m`, `1h`); the next frame is one new interval later. No effect under `-motion-only` |
| `delay N` | motion hold, as `-delaySec` |
| `sens N` | motion sensitivity, as `-sensitivity` |
| `cooldown N` | motion spacing, as `-cooldown` |
| `quality N` | JPEG quality of later frames |
| `exposure N` `wb N` `focus N` `gain N` | the `FIX_*` value, for later frames |
| `hours H` / `days D` | the active window, as `-hours` / `-days`; `all` lifts it |
| `more T` | end `T` later than planned (`30m`, `8h`) |
| `never` | drop the `-duration` end time |
| `status` | frames, next shot, when it ends |
| `stop` | stop, same as Ctrl-C |

Type `help` for that list. `#` starts a comment, so a line can be
`delay 3  # it was too eager`.

Three things about the timing are worth knowing, all because the camera can
only be held by one thing at a time:

A **`shot` lands on the schedule, it does not become the schedule.** In a timed
run the grid stays anchored to the session start, so taking one at 2 minutes
past does not move the 5-minute frame; in a motion-only run there is no grid to
disturb. Either way it counts as a frame for the cooldown, which is what keeps
the watcher from firing again a second later on the same movement.

An **`interval T` re-times the grid from the moment it lands.** The old anchor
is abandoned, so the next timed frame is `T` after the command rather than a
target computed from the session start. That keeps a shorter interval from
firing an immediate catch-up frame and a longer one from leaving a stale gap.
Under `-motion-only` there is no grid, so the command only warns.

A **watcher value takes effect one window later**, so ending the window in
progress is the cheapest way to make that "later" mean now. You pay a camera
reopen — the same handover that happens at every window boundary anyway. A
frame already streaming is never thrown away: `status` while a shot is in
flight waits for it, because the alternative is losing a frame to a question.

`quality`, `interval` and the `FIX_*` commands change what comes after them, so
a session driven that way is deliberately not uniform end to end. Whatever the
session ended up using is what `session.json` records — retuned values
overwrite the ones at startup, and a run extended with `more` records the
longer duration — so the movie and `bin/status` describe the frames you have
rather than the plan you started with. (`tools/frames.py` measures gaps against
the one interval recorded at the end, so a cadence changed mid-run makes that
report approximate across the change.)

The commands go through a folder of one-line files under the session
(`cmd/`), not a pipe the session polls: the process spends its waiting time
asleep or inside the watcher, both of which have to be woken rather than read
from. A command is written, the session is poked, and the command is carried
out at the top of the loop that owns the camera. That is why a command lands
between actions rather than in the middle of one, and it is why a session is
still obedient when typed at from the other side of an ssh session that
dropped — if the terminal goes away, the session says so and carries on
recording.

## Every value config.sh controls

Defaults are the ones shipped; a command-line flag overrides the file for one
run. Only `SESSIONS_DIR`, `MOTION_SETTLE_SEC`, `MOTION_DELAY_SEC` and
`MOTION_HOT` look at the environment first — the rest are plain assignments, so
an exported variable of the same name is overwritten by the file.

| | default | meaning | flag |
|---|---|---|---|
| **Cadence** | | | |
| `INTERVAL_SEC` | 300 | seconds between frames; minimum 1 s, see [The interval](#the-interval) | `-t` in `run.sh`, `-i` in `bin/capture`, `interval` in a running `-I` session |
| `DURATION_SEC` | 0 | stop after this long (s/m/h suffix ok); 0 = until stopped | `-duration` |
| `SHOT_SETTLE_SEC` | 8 | streaming seconds per shot before the frame is kept | — |
| `ACTIVE_HOURS` | `05-19` | take frames only in these hours; empty = all day. See [Working hours only](#working-hours-only) | `-hours`, `-always`, `hours` in `-I` |
| `ACTIVE_DAYS` | `mon-fri` | take frames only on these days; empty = every day | `-days`, `-weekdays`, `-always`, `days` in `-I` |
| **Motion** | | | |
| `MOTION` | 0 | 1 = watch for motion in **every** session, not only `-motion` ones | `-motion`, `-no-motion` |
| `MOTION_ONLY` | 0 | 1 = shoot only on motion; no timed frames | `-motion-only` |
| `MOTION_SENS` | 2 | percent of the picture that must change to trigger (0 < N ≤ 100) | `-sensitivity` |
| `MOTION_COOLDOWN_SEC` | 5 | minimum spacing between two motion frames | `-cooldown` |
| `MOTION_DELAY_SEC` | 1 | after a trigger, keep watching this long and save the frame from then (min 0.1; 0 saves the triggering frame) | `-delaySec` |
| `MOTION_HOT` | empty | 1/0 = save the watched frame directly / reopen and settle; empty chooses per mode (on for motion-only, off for `-motion`) | `-hot`, `-no-hot` |
| `MOTION_MAX_WIDTH`<br>`MOTION_MAX_HEIGHT` | 640×360 | ceiling for the small watching mode — the largest the camera offers at or below it. Non-hot watching only: hot mode streams at the shot mode | — |
| `MOTION_WARMUP_SEC` | 2 | seconds ignored at the start of every watch window, while the re-written `FIX_*` values land | — |
| `MOTION_WINDOW_SEC` | 600 | longest one watching stream stays open before the camera is released and reopened | — |
| `MOTION_SETTLE_SEC` | empty | settle for a motion-triggered frame, empty = `SHOT_SETTLE_SEC` (min 2); non-hot watchers only | — |
| **Image** | | | |
| `MAX_WIDTH` × `MAX_HEIGHT` | 2560×1440 | **ceiling** on frame size; the largest mode at or below it is used (shipped at the SPL6418's largest honest 16:9 mode; see Troubleshooting) | `-4k` 3840×2160, `-2k` 2560×1440, `-1k` 1920×1080 |
| `JPEG_QUALITY` | 2 | ffmpeg `-q:v` for the stills: 2 best, 31 worst | — |
| **Camera** | | | |
| `DEVICE` | empty | device path, ideally a `/dev/v4l/by-id/...` symlink; empty = auto-detect | `-device` |
| `FIX_EXPOSURE` | 350 | `exposure_time_absolute`; 3..2047 on a C920e, effectively 1..30 on the SPL6418 | — |
| `FIX_WB` | empty | `white_balance_temperature`; Kelvin on a C920e, an index 1..5 on the SPL6418 | — |
| `FIX_FOCUS` | empty | `focus_absolute`, 0..250 step 5; the control is absent on the SPL6418 | — |
| `FIX_GAIN` | empty | `gain`, 0..255 | — |
| `ZOOM` | empty | `zoom_absolute`, 100..500 | — |
| `PAN` / `TILT` | empty | `pan_absolute` / `tilt_absolute`, −36000..36000 step 3600 | — |
| `POWER_LINE_FREQ` | 2 | anti-banding under artificial light: 1 = 50 Hz, 2 = 60 Hz | — |
| `WARMUP_SEC` | 4 | seconds `bin/preview` streams before it keeps a frame; capture does not use it — every shot settles on `SHOT_SETTLE_SEC` | — |
| **Movie** | | | |
| `OUT_FPS` | 24 | playback rate; speedup = interval × fps | `-fps` |
| `CRF` | 18 | libx264 quality, lower is better | `-crf` |
| `PRESET` | medium | libx264 speed/size tradeoff | `-preset` |
| **Paths and safety** | | | |
| `SESSIONS_DIR` | `sessions/` | where sessions are written; absolute, or relative to the repo | env only |
| `MIN_FREE_MB` | 2048 | refuse to start a session below this much free space | — |

`ZOOM`, `PAN`, `TILT` and `POWER_LINE_FREQ` go in on every camera open, just
before the `FIX_*` values, and a control the camera does not have is skipped —
as is `FIX_FOCUS` on the SPL6418, which has none. `exposure_dynamic_framerate`
is always turned off where it exists: left on, the camera stretches exposure
by quietly dropping framerate, and both the cadence and the look drift
mid-run. The watcher's lowest framerate, `MOTION_MIN_FPS`, is internal to
`lib/common.sh` and is not in `config.sh`.

## A session

Sessions live under `sessions/` in the repo — change `SESSIONS_DIR` in
`config.sh` to put them on another disk (absolute path, or relative to
the repo; a background run follows it too). An env override wins over
the file for a one-off: `SESSIONS_DIR=/mnt/usb/sessions ./run.sh -t 5m`.
Whatever the setting is, all commands (`capture`, `status`, `stop`,
`make-movie`) read the same folder, so point every command at the same
place or none will find the other's sessions.

```
sessions/2026-09-30_112400/
├── frames/20260930-112412.jpg ...   # the movie is built from these
├── session.json                     # device, interval, settings, gaps
├── controls.json                    # what the camera was configured with
├── capture.log                      # ffmpeg output
├── cmd/                             # only while an -I session runs: typed commands
└── helios_<id>.mp4
```

Frames are named by wall clock, so they sort chronologically and a restart
cannot overwrite one. Nothing is ever deleted.

## Turning any folder of images into a movie

`bin/folder-movie` is independent of sessions — point it at any directory:

```sh
./bin/folder-movie ~/Pictures/screenshots -fps 12 -timestamp
./bin/folder-movie ./shots -recursive -deflicker -out demo.mp4
```

It handles the things that break a naive `ffmpeg -pattern_type glob`:

- **Ordering.** If every filename contains a timestamp it sorts by that; otherwise
  it uses a natural sort, so `img2` comes before `img10` rather than after it.
- **Mixed formats.** A folder holding both JPEG and PNG cannot be read by one
  decoder, and the concat demuxer silently drops the odd ones out. Mixed folders
  are converted to PNG once, losslessly, before encoding.
- **Mixed sizes.** Images are scaled and padded to the first one's size, so nothing
  is cropped.

Accepts jpg, jpeg, png, bmp, tif, tiff, webp, gif.

## Pulling a session from another Pi

`bin/pull-session` copies a session from a remote capture box over ssh and
files the frames into one folder per day (`YYYY-MM-DD-ddd`, e.g.
`2026-11-23-mon`), by the date in each filename:

```sh
./bin/pull-session pi5-dudu 2026-11-18_172715 helios_moving            # once
./bin/pull-session pi5-dudu 2026-11-18_172715 helios_moving -every 10  # keep up while it runs
```

```
sessions/helios_moving/
├── 2026-11-18-wed/ 2026-11-19-thu/ ...   # YYYYMMDD-HHMMSS.jpg, one folder per day
├── session.json  controls.json   # copied from the remote session
└── .incoming/                    # staging; empty between runs
```

It reads `~/CamControl/sessions/<ID>/frames/` on `HOST` (any name ssh accepts,
key login required) and transfers only the frames not already filed, so it is
safe to re-run or put on a timer, and it never changes anything on the remote
side. A bare `DEST` name means `sessions/<name>`. Frames are staged in `.incoming/`
and moved into place afterwards; an interrupted run is finished by the next.
A name already filed is never overwritten. If its contents differ, the new copy
is left in `.incoming/` with a warning. `-dry-run` shows what would happen.

`bin/make-movie` expects a session's single `frames/` folder, so for this
layout use `bin/days-movie`. It picks a range of days, and optionally the same
hours of each day, then hands them to `bin/make-movie`. Nothing is copied: the
frames are linked into a throwaway session that is removed afterwards.

```sh
./bin/days-movie helios_moving -from 2026-11-23 -to 2026-11-25 -hours 06:00-17:00
# -> sessions/helios_moving/helios_moving_2026-11-23..2026-11-25_0600-1700.mp4
```

For different hours on different days, list each day with `-day` instead
(repeatable, any number of ranges per day, no range = the whole day):

```sh
./bin/days-movie helios_moving -day "2026-11-23 06:00-17:00" \
                               -day "2026-11-24 06:00-09:00 13:00-17:00" -fps 30
```

`examples/make_movie.sh` keeps such a list, plus the frame rate and other
settings, at the top of a script: copy it into the folder of day folders, edit,
and run it. `examples/make_gif.sh` does the same for `bin/to-gif`, converting
the newest movie in that folder by default.

`-from`/`-to` are days, inclusive (default: the first/last day folder).
`-hours A-B` keeps frames from A up to but not including B, so `06:00-17:00` is
exactly 11 hours (660 frames a day at 60 s). The overnight gaps are longer than
`-cut`, so they are dropped and the days play back to back. The capture-time
stamp is on by default (`-no-timestamp` turns it off). `-fps`, `-speed`, `-cut`,
`-deflicker`, `-preset`, `-crf` and `-out` are passed to `bin/make-movie`. At the
default speed each frame is one playback frame, so at 24 fps the three days above
make 1980 frames, 82.5 s of video.

## Troubleshooting

**"No usable capture device found"** — this Pi has 17 video nodes that are not
cameras (the ISP and HEVC decoder), plus the webcam's own metadata node.
`bin/cameras` lists every one with the reason it was rejected. If the webcam is
missing from that list it is not enumerating: check `lsusb` for it.

**Frames too dark or too bright** — that is `FIX_EXPOSURE`. Take a `-ss` shot,
adjust, repeat. Remember the camera snaps to its own ladder.

**`-4k` records 1080p / a 4K camera offers no 4K modes** — check the USB link
before suspecting the camera. A Logitech Brio on a High-Speed (USB 2.0) link
drops every mode above 1920×1080 out of `v4l2-ctl --list-formats-ext` entirely;
from v4l2's side that is indistinguishable from a camera that has no 4K, which
is why `-4k` warns with the link speed when it finds one:

```
warning: -4k asked for a 3840x2160 ceiling, but Logitech BRIO offers no mode
  above 1920x1080 — recording at 1920x1080
warning: ...and it is on a 480 Mbps USB 2.0 link; a 4K webcam advertises its
  4K modes only on a USB 3 port, reached with a USB 3 cable
```

This is the camera's own doing, not the driver's: ask the device directly and
the short mode list is right there in its USB descriptors, with no v4l2 in the
way.

```
lsusb -v -d 046d:085e 2>/dev/null | grep bcdUSB                    # 2.10 = High Speed, 3.xx = SuperSpeed
lsusb -v -d 046d:085e 2>/dev/null | awk '/wWidth/{w=$2} /wHeight/{print w"x"$2}' | sort -u
```

A Brio at `bcdUSB 2.10` advertises nothing above 1920x1080; at `3.xx` it adds
2560x1440, 3840x2160 and 4096x2160. So there is no mode for any software to
select, and no setting that recovers one.

Both ends of the link matter, and the port is usually not the culprit. An xHCI
controller exposes its High-Speed and SuperSpeed root hubs as a *pair* of buses
(`lsusb -t`, or compare `/sys/bus/usb/devices/usb*/speed`); if the camera is on
the 480 M bus and the matching port of its 10000 M twin is empty, that socket
can do SuperSpeed and the link simply did not come up. Suspect, in order: a USB
2.0 cable (no SuperSpeed pairs in it at all), a USB 2.0 hub or extension in the
path, then a front-panel socket wired to a USB 2.0 header. Re-plug and re-run
`bin/cameras -4k`.

**4K frames that are not sharp** — the SPL6418's sensor is 5MP: the
2592x1944 mode is its native readout, and the 3840x2160 frame is an in-camera
upscale of a 16:9 crop of it. Measured, a 4K frame downscaled to 1080p holds
no more real detail than the camera's own 1080p mode. Nothing is wrong with
the settings; the pixels are UHD, the detail is 1080p-class. That is why the
shipped `MAX_WIDTH`/`MAX_HEIGHT` sit at 2560×1440: the sensor's real 16:9
detail lives in a ~2592x1458 strip, and 1440p **downsamples** that strip
rather than stretching it — the same framing the 4K mode fakes, at the same
real detail, in smaller files. The native 2592×1944 mode is the full 4:3
readout — same horizontal view plus ceiling and floor — if you would rather
keep the whole sensor and crop when editing. 3840×2160 remains available and
changes nothing but file size. Do not reach for the camera's `sharpness`
control either: on this firmware it is inverted (0, the default, is the
sharpest; raising it blurs on purpose), and CamControl never writes it.

**Changing `FIX_EXPOSURE` does nothing** — on an SPL6418 the control only moves
the image over roughly 1..30, and is flat from there to its advertised maximum of
12287. A value like 350 sits well inside that plateau, so large changes to it
look like no change at all. Work in the low end.

**`FIX_FOCUS` seems ignored** — the SPL6418 exposes no focus control at all, so
there is nothing to write; `bin/cameras` and `v4l2-ctl --list-ctrls-menus` show
what the attached camera actually has.

**`misses` in `bin/status`** — a shot that produced no frame in its 8 s window,
usually the camera being slow to start or busy. The next interval just tries
again; `capture.log` has the ffmpeg output.

**`Dequeued v4l2 buffer contains corrupted data` in `capture.log`** — normal for a
C920e. ffmpeg discards those buffers before they become files.

**`unable to decode APP fields` while capturing** — the SPL6418 writes private
APP metadata into every MJPEG frame. ffmpeg's decoder errors on those fields
but decodes the image itself, so the frame is fine and the capture succeeds;
it is the last of the metadata that failed, not the picture. `bin/shot`,
`bin/capture` and `bin/preview` drop exactly these lines for cameras whose
card name matches (the C920e does not produce them); any other ffmpeg output
still shows. See `cam_hush_stderr` in `lib/camera.sh`.

**Gaps in the video** — `bin/status` reports any gap larger than 1.5x the
interval, with the timestamp. `bin/make-movie` cuts those dead gaps instead of
holding the last frame through them, and prints how much time it left out; the
clock is uniform across the rest.

## Layout

```
run.sh                    front door: -t for an interval, -ss for one shot
install.sh                install CamControl.service: that same run, at every boot
config.sh                 all defaults, including the FIX_* camera settings
lib/common.sh             paths, logging, interval validation, disk guard
lib/camera.sh             device detection, format probe, applying fixed controls,
                          range-checking a value before the driver clamps it,
                          silencing one camera's per-frame metadata noise
lib/motion.sh             opening/closing the watching stream and killing it
tools/motion_watch.py     the frame differ that decides whether something moved
bin/                      the commands above
tools/pick_format.py      choose a capture mode from the camera's advertised list
tools/frames.py           frame listing and gap detection
tools/session_report.py   frame stats
tools/session_update.py   update session.json
tools/gen_ass.py          timestamp overlay as subtitles (images never rewritten)
tools/build_sequence.py   stage an arbitrary folder as an ordered sequence
tools/timed_concat.py     lay timestamped frames on one uniform clock
tools/active_window.py    the -hours / -days window: is it open now, and until when
examples/                 per-folder movie and GIF scripts to copy and edit
```

Encoding is software `libx264`: the Pi 5 has **no** hardware H.264 encoder. ffmpeg
lists `h264_v4l2m2m`, `h264_vaapi`, `h264_nvenc` and `h264_vulkan`, but none has
backing hardware on this board and all fail at runtime.

That is slow but not prohibitive at 4K: measured ~2.6 frames/s at `crf 18 preset
medium`, so a 288-frame day encodes in under two minutes and a 2880-frame day in
about twenty. Drop to `-preset fast` if that matters.

The repo is still named after its first job: `HELIOS_ROOT` in `lib/common.sh`
is the repo root, and sessions are written out as `helios_<id>.mp4` — the
time-lapse origin, kept as history.
