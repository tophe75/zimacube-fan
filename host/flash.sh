#!/bin/bash
# Flash zimacube-fan firmware onto the C3 while it stays plugged into the NAS (run as root).
#   flash.sh latest                 download the latest release, display size from the C3 (VER?)
#   flash.sh 1.3                    a given release
#   flash.sh 1.3 oled64             same, for the 0.96" 128x64 build
#   flash.sh /path/to/x.factory.bin flash a local file
# Stops the zimacube-fan service while flashing (it holds the port), then starts it again.
# The fans run at full speed while the C3 resets and flashes (no PWM signal = full speed).
# esptool: used from PATH if installed, else run in a throwaway python:3-slim Docker container.
set -u

REPO=tophe75/zimacube-fan
SERVICE=zimacube-fan
SCRIPT=${SCRIPT:-$(dirname "$(readlink -f "$0")")/zimacube-fan.sh}
FAN_GLOB='/dev/serial/by-id/usb-Espressif_*'

die() { echo "flash.sh: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root"
[ $# -ge 1 ] || die "usage: flash.sh <version> [oled32|oled64] | <file.factory.bin>"

port() { ls $FAN_GLOB 2>/dev/null | head -1; }

# Ask the C3 something (port must be free). Prints the first answer line starting with $2.
ask() {
  local p r; p=$(port); [ -n "$p" ] || return 1
  exec 4<>"$p" || return 1
  stty 115200 raw -echo -hupcl <&4 2>/dev/null
  while read -r -t 0.2 -u 4 r; do :; done
  printf '%s\n' "$1" >&4
  while read -r -t 3 -u 4 r; do
    r=${r%$'\r'}
    case $r in "$2"*) echo "$r"; exec 4>&-; return 0 ;; esac
  done
  exec 4>&-; return 1
}

# ---- stop the service first: it holds the port ----
was_running=""
if systemctl is-active -q "$SERVICE"; then
  was_running=1
  transient=$(systemctl show -p Transient --value "$SERVICE")
  echo "stopping $SERVICE"
  systemctl stop "$SERVICE"
fi
restart() {
  [ -n "$was_running" ] || return 0
  echo "starting $SERVICE"
  if [ "$transient" = yes ]; then
    systemd-run -q --unit="$SERVICE" --collect "$SCRIPT"
  else
    systemctl start "$SERVICE"
  fi
}
trap restart EXIT

PORT=$(port); [ -n "$PORT" ] || die "no C3 found at $FAN_GLOB"
before=$(ask "VER?" "VER ") || before="(no VER answer: older firmware?)"
echo "C3 on $PORT, now: $before"

# ---- the firmware file ----
if [ -f "$1" ]; then
  BIN=$(readlink -f "$1")
else
  VER=$1
  if [ "$VER" = latest ]; then
    VER=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -1)
    [ -n "$VER" ] || die "could not look up the latest release"
  fi
  SIZE=${2:-}
  if [ -z "$SIZE" ]; then
    case $before in *oled=32*) SIZE=oled32 ;; *oled=64*) SIZE=oled64 ;;
      *) die "the C3 did not answer VER? (firmware from before 1.0), so give the size: oled32 or oled64" ;; esac
  fi
  case $SIZE in oled32|oled64) ;; *) die "size must be oled32 or oled64" ;; esac
  DIR=$(mktemp -d /tmp/zimacube-fan.XXXXXX)
  BIN=$DIR/zimacube-fan-$VER-$SIZE.factory.bin
  URL=https://github.com/$REPO/releases/download/v$VER/zimacube-fan-$VER-$SIZE.factory.bin
  echo "downloading $URL"
  curl -fsSL -o "$BIN" "$URL" || die "download failed"
fi
[ "$(head -c1 "$BIN" | od -An -tx1 | tr -d ' ')" = e9 ] || die "$BIN is not an ESP32 image"

# ---- flash ----
DEV=$(readlink -f "$PORT")
echo "flashing $(basename "$BIN") ($(stat -c %s "$BIN") bytes) to $DEV"
ARGS="--chip esp32c3 -p $DEV write_flash 0"
if command -v esptool >/dev/null; then
  esptool $ARGS "$BIN"
elif command -v esptool.py >/dev/null; then
  esptool.py $ARGS "$BIN"
elif command -v docker >/dev/null; then
  docker run --rm --device="$DEV" -v "$(dirname "$BIN")":/fw:ro python:3-slim \
    sh -c "pip install -q --root-user-action=ignore --disable-pip-version-check esptool && \
           python -m esptool $ARGS /fw/$(basename "$BIN")"
else
  die "no esptool and no docker"
fi
rc=$?
[ $rc = 0 ] || die "esptool failed ($rc). The C3's ROM bootloader can't be overwritten: just run this again."

# ---- check ----
for i in $(seq 15); do [ -n "$(port)" ] && break; sleep 1; done
sleep 2
after=$(ask "VER?" "VER ") || die "flashed, but no VER answer from the C3"
echo "C3 now: $after"
