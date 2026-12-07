#!/usr/bin/env bash
# Install CamControl.service: the capture systemd starts at every boot.
#
#   ./install.sh                 a frame every ten minutes, from now on
#   ./install.sh -t 5m           ...every five instead
#   ./install.sh -t 5m -motion   ...and one whenever something moves
#   ./install.sh -t 5m -hours 05-19 -weekdays   ...on working days, 05:00-19:00
#   ./install.sh -uninstall      stop it, disable it, remove the unit
#
# The unit is a *user* service — ~/.config/systemd/user/CamControl.service —
# so the capture runs as you, with your /dev/video access and your config.sh.
# Run it again at any time to change the interval: it rewrites the unit and
# restarts the service.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
source "$HELIOS_ROOT/lib/camera.sh"

UNIT="CamControl.service"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_FILE="$UNIT_DIR/$UNIT"

usage() {
  cat <<USAGE
usage: ./install.sh [-t <interval>] [capture options]
       ./install.sh -uninstall

Installs $UNIT as a systemd --user service so a capture starts at
every boot and keeps running with nobody logged in.

  -t, -time <interval>   time between frames: 30s, 10m, 1h (default: 10m)
  -n, -dry-run           print the unit and the command, install nothing
  -uninstall             stop and disable the service, delete the unit
  -h, -help              this text

Every other flag is passed through to run.sh, so the session the service
starts can have anything a hand-typed one can: -motion, -motion-only,
-sensitivity, -2k, -device, -name. See ./run.sh -h.

  ./install.sh -t 10m                  a frame every ten minutes
  ./install.sh -t 5m -motion           ...plus one on movement
  ./install.sh -motion-only -2k        only movement, at 2560x1440
  ./install.sh -t 5m -hours 05-19 -weekdays
                                       working days 05:00-19:00 only; the
                                       service rests (camera closed) outside

Three flags cannot work here and are refused: -b (systemd owns the
process), -I (there is no terminal to type at), -ss (there would be
nothing to supervise).

after installing:
  systemctl --user status CamControl        is it running
  systemctl --user stop CamControl          stop this session
  systemctl --user restart CamControl       stop it and start a fresh one
  journalctl --user -u CamControl -f        watch it start
USAGE
}

TSPEC="10m"; DRYRUN=0; UNINSTALL=0; PASS=()
while (( $# )); do
  case "$1" in
    -t|-time|-interval)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "-t needs a value, e.g. -t 10m"
      TSPEC="$2"; shift 2 ;;
    -n|-dry-run)  DRYRUN=1; shift ;;
    -uninstall)   UNINSTALL=1; shift ;;
    -h|-help)     usage; exit 0 ;;
    -b|-background)
      die "-b cannot be used here: systemd has to own the capture process, or the service thinks the run ended the moment it detached" ;;
    -I|-interactive)
      die "-I cannot be used here: a boot service has no terminal to type commands at. Install without it, then use bin/stop and 'systemctl --user restart CamControl' to retune" ;;
    -ss|-single-shot)
      die "-ss cannot be used here: a single shot ends immediately, leaving the service nothing to supervise. For one picture, run ./run.sh -ss by hand" ;;
    --*)          die_opt "$1" ;;
    *)            PASS+=("$1"); shift ;;
  esac
done

systemd_user() { systemctl --user "$@"; }

if (( UNINSTALL )); then
  (( ${#PASS[@]} == 0 )) || die "-uninstall takes no other options"
  if [[ ! -f "$UNIT_FILE" ]]; then
    info "$UNIT is not installed (no $UNIT_FILE)"
    exit 0
  fi
  systemd_user disable --now "$UNIT" >/dev/null 2>&1 || true
  rm -f "$UNIT_FILE"
  systemd_user daemon-reload
  ok "removed $UNIT"
  info "sessions/ was not touched, and lingering is still on for $USER"
  info "turn lingering off too with: loginctl disable-linger $USER"
  exit 0
fi

# --- checks ----------------------------------------------------------------

[[ $EUID -ne 0 ]] || die "do not run this with sudo: it installs a --user service, and as root it would land in root's systemd and never see your camera or your sessions/"

systemd_user is-system-running >/dev/null 2>&1 ||
  die "no systemd --user manager here (XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-unset}); log in on the console or over ssh as $USER and retry"

# The same rule run.sh and the live console apply, caught now rather than ten
# seconds at a time in a restart loop at boot.
SECS="$(interval_secs "$TSPEC")" || die "$SECS"

for a in ${PASS[@]+"${PASS[@]}"}; do
  case "$a" in
    -d|-duration)
      warn "-duration in a boot service: when the run ends the service restarts and opens a *new* session ten seconds later. That is a session every N, not one that stops." ;;
  esac
done

need ffmpeg; need python3; need v4l2-ctl
id -nG | tr ' ' '\n' | grep -qx video ||
  warn "$USER is not in the 'video' group, so the service may not be able to open the camera: sudo usermod -aG video $USER (then reboot)"

DEV="$(cam_detect 2>/dev/null || true)"
if [[ -n "$DEV" ]]; then
  info "camera    : $DEV  ($(cam_card "$DEV"))"
else
  warn "no camera found right now; the service will retry every 10s, so plugging one in later is enough (bin/cameras says why a node was rejected)"
fi

# On a fresh clone the folder is not there yet, and df has nothing to measure.
mkdir -p "$SESSIONS_DIR"
check_space "$SESSIONS_DIR"

# What will actually run, resolved by run.sh itself.
RUN=("$HELIOS_ROOT/run.sh" -t "$TSPEC" ${PASS[@]+"${PASS[@]}"})
info "interval  : $TSPEC = ${SECS}s"
# run.sh -n resolves the whole line without running it; its own startup chatter
# is dropped here and only let through if it refuses one of the pass-through
# flags, where it is the message that explains the refusal.
if ! CMDLINE="$("${RUN[@]}" -n 2>/dev/null)"; then
  "${RUN[@]}" -n >/dev/null || true
  die "run.sh refused those options; nothing was installed"
fi
info "command   : $CMDLINE"

read -r -d '' UNIT_TEXT <<UNITFILE || true
[Unit]
Description=CamControl time-lapse capture
Documentation=file://$HELIOS_ROOT/README.md
# No give-up: the retry below may be needed many times over a long boot, and
# the default (5 tries in 10s) would stop trying before the camera appears.
StartLimitIntervalSec=0

[Service]
Type=simple
WorkingDirectory=$HELIOS_ROOT
ExecStart=${RUN[*]}
# A USB camera is often not enumerated yet when the user manager starts at
# boot: capture exits, and the retry ten seconds later finds it.
Restart=always
RestartSec=10
# SIGTERM to bin/capture alone, exactly as bin/stop does it, so its own
# cleanup closes ffmpeg and writes session.json before anything is reaped.
KillMode=mixed
TimeoutStopSec=30

[Install]
WantedBy=default.target
UNITFILE

if (( DRYRUN )); then
  info "would write $UNIT_FILE:"
  printf '%s\n' "$UNIT_TEXT"
  exit 0
fi

# A session started by hand holds the camera; the restart below would fail on
# a busy device and leave systemd retrying against it.
if cur="$(resolve_session 2>/dev/null)" && session_is_running "$cur"; then
  warn "session $(basename "$cur") is running by hand and holds the camera; stop it with bin/stop if the service cannot open the device"
fi

# --- install ---------------------------------------------------------------

mkdir -p "$UNIT_DIR"
printf '%s\n' "$UNIT_TEXT" > "$UNIT_FILE"
systemd_user daemon-reload
ok "wrote $UNIT_FILE"

# Without lingering, the user manager only exists while you are logged in —
# the service would start at login, not at boot.
if [[ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null || true)" == "yes" ]]; then
  info "lingering : already on for $USER"
elif loginctl enable-linger "$USER" 2>/dev/null; then
  ok "lingering enabled for $USER (your user manager now starts at boot)"
else
  info "lingering needs root; asking sudo for: loginctl enable-linger $USER"
  if sudo loginctl enable-linger "$USER"; then
    ok "lingering enabled for $USER (your user manager now starts at boot)"
  else
    warn "could not enable lingering: the service will start when you log in, but NOT at boot. Fix it later with: sudo loginctl enable-linger $USER"
  fi
fi

systemd_user enable "$UNIT" >/dev/null
systemd_user restart "$UNIT"
sleep 2

if systemd_user is-active --quiet "$UNIT"; then
  ok "$UNIT is running, and will start again at every boot"
else
  warn "$UNIT is not active — see: journalctl --user -u CamControl -n 30"
fi

cat >&2 <<DONE

  systemctl --user status CamControl        is it running
  systemctl --user stop CamControl          stop this session
  systemctl --user restart CamControl       stop it and start a fresh one
  journalctl --user -u CamControl -f        watch it start

Frames go to $SESSIONS_DIR; bin/status reports on the live session and
sessions/<id>/capture.log is its own log. Change the interval by running
this again: ./install.sh -t 5m
DONE
