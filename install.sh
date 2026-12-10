#!/bin/bash
# zimacube-fan installer, run on the NAS:
#   curl -fsSL https://raw.githubusercontent.com/tophe75/zimacube-fan/main/install.sh | sudo bash
# Installs the host script, its config, flash.sh, fan-view.sh and uninstall.sh to /DATA/zimacube-fan,
# flashes the C3 with the release's firmware if it runs another version, and runs the script as the
# systemd service zimacube-fan (survives reboots and ZimaOS updates: tested 1.8.0 -> 1.8.1).
# Run it again to update; the config file is never overwritten.
# Options, as environment variables after sudo (e.g. `| sudo ZCF_VERSION=1.3 bash`):
#   ZCF_VERSION   release to install (default: the latest)
#   ZCF_DIR       install folder (default: /DATA/zimacube-fan)
#   ZCF_OLED      oled32 | oled64, for a C3 that doesn't say (blank or pre-1.0 firmware)
#   ZCF_NO_FLASH  1 = leave the C3 alone
#   ZCF_NO_PROMPT 1 = don't ask for the Kuma push URL
set -u

REPO=tophe75/zimacube-fan
DIR=${ZCF_DIR:-/DATA/zimacube-fan}
SERVICE=zimacube-fan
UNIT=/etc/systemd/system/$SERVICE.service
FAN_GLOB='/dev/serial/by-id/usb-Espressif_*'

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
have_tty() { [ -z "${ZCF_NO_PROMPT:-}" ] && { : </dev/tty; } 2>/dev/null; }
port() { ls $FAN_GLOB 2>/dev/null | head -1; }

# ask <command> <reply prefix>: one question to the C3 (the port must not be in use)
ask() {
  local p r; p=$(port); [ -n "$p" ] || return 1
  { exec 4<>"$p"; } 2>/dev/null || return 1
  stty 115200 raw -echo -hupcl <&4 2>/dev/null
  while read -r -t 0.2 -u 4 r; do :; done
  printf '%s\n' "$1" >&4
  while read -r -t 3 -u 4 r; do
    r=${r%$'\r'}
    case $r in "$2"*) echo "$r"; exec 4>&-; return 0 ;; esac
  done
  exec 4>&-; return 1
}

# ---- checks ----
[ "$(id -u)" = 0 ] || die "run as root: curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | sudo bash"
command -v systemctl >/dev/null || die "needs systemd"
command -v curl >/dev/null || die "needs curl"
[ -d "$(dirname "$DIR")" ] || die "$(dirname "$DIR") doesn't exist (set ZCF_DIR to install elsewhere)"
grep -qi '^ID=zimaos' /etc/os-release 2>/dev/null || warn "this isn't ZimaOS; it should work on any Linux with systemd"

# ---- which release ----
VER=${ZCF_VERSION:-}
if [ -z "$VER" ]; then
  VER=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -1)
  [ -n "$VER" ] || die "could not look up the latest release"
fi
RAW=https://raw.githubusercontent.com/$REPO/v$VER
say "zimacube-fan v$VER -> $DIR"

# ---- download everything first: a failed download changes nothing ----
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
for f in host/zimacube-fan.sh host/zimacube-fan.conf.example host/zimacube-fan.service \
         host/flash.sh host/fan-view.sh uninstall.sh; do
  curl -fsSL -o "$TMP/${f##*/}" "$RAW/$f" || die "download failed: $RAW/$f"
done

# ---- stop whatever holds the C3's port ----
systemctl is-active -q "$SERVICE" && { say "stopping $SERVICE"; systemctl stop "$SERVICE"; }
# Manual installs from before v1.3 ran the same script as kuma-nic-temp (systemd unit, systemd-run or nohup).
if systemctl list-units --all --plain --no-legend 'kuma-nic-temp*' 2>/dev/null | grep -q . ||
   [ -f /etc/systemd/system/kuma-nic-temp.service ] || pgrep -f '/kuma-nic-temp\.sh' >/dev/null; then
  say "replacing the old kuma-nic-temp service"
  systemctl disable -q --now kuma-nic-temp 2>/dev/null; systemctl stop kuma-nic-temp 2>/dev/null
  rm -f /etc/systemd/system/kuma-nic-temp.service
  pkill -f '/kuma-nic-temp\.sh' 2>/dev/null
  OLD=1
fi

# ---- files ----
umask 077
mkdir -p "$DIR" && chown root:root "$DIR" && chmod 700 "$DIR" || die "can't create $DIR"
for f in zimacube-fan.sh flash.sh fan-view.sh uninstall.sh; do
  cp "$TMP/$f" "$DIR/$f" && chmod 700 "$DIR/$f" || die "can't write $DIR/$f"
done
cp "$TMP/zimacube-fan.conf.example" "$DIR/" && chmod 644 "$DIR/zimacube-fan.conf.example"

CONF=$DIR/zimacube-fan.conf
if [ -f "$CONF" ]; then
  say "keeping $CONF"
elif [ -f /DATA/kuma-nic-temp.conf ]; then
  say "taking over the settings in /DATA/kuma-nic-temp.conf"
  cp /DATA/kuma-nic-temp.conf "$CONF"
else
  cat >"$CONF" <<EOF
# zimacube-fan settings (created by install.sh v$VER). All settings: zimacube-fan.conf.example.
# After a change: systemctl restart $SERVICE
NIC_CURVE='45 65 30 2'
NVME_CURVE='45 70 30 2'
EOF
  if have_tty; then
    printf 'Uptime Kuma push URL (optional; Enter to skip, input is hidden): ' >/dev/tty
    read -rs url </dev/tty; echo >/dev/tty
    url=${url%%\?*}
    case $url in
      "") ;;
      *\'*|*' '*) warn "that URL has a quote or space; not saved. Add KUMA_URL to $CONF by hand." ;;
      http://*|https://*) printf "KUMA_URL='%s'\n" "$url" >>"$CONF"; say "Kuma push URL saved" ;;
      *) warn "not an http(s) URL; not saved. Add KUMA_URL to $CONF by hand." ;;
    esac
  fi
fi
chown root:root "$CONF" && chmod 600 "$CONF"

# ---- firmware ----
if [ -n "${ZCF_NO_FLASH:-}" ]; then
  say "ZCF_NO_FLASH: leaving the C3 alone"
elif [ -z "$(port)" ]; then
  warn "no C3 found at $FAN_GLOB: plug it in, then run $DIR/flash.sh $VER (or this installer again)"
else
  cur=$(ask "VER?" "VER ")
  case "$cur" in
    "VER $VER "*) say "C3 already runs $VER" ;;
    *)
      size=${ZCF_OLED:-}
      case "$cur" in *oled=32*) size=${size:-oled32} ;; *oled=64*) size=${size:-oled64} ;; esac
      if [ -z "$size" ] && have_tty; then
        printf 'Which display? 1 = 0.91" 128x32, 2 = 0.96" 128x64 [1]: ' >/dev/tty
        read -r a </dev/tty; case $a in 2) size=oled64 ;; *) size=oled32 ;; esac
      fi
      [ -n "$size" ] || { size=oled32; warn "can't tell the display size; using oled32 (set ZCF_OLED=oled64 for the 0.96\")"; }
      say "flashing firmware $VER ($size); C3 now: ${cur:-no VER answer}"
      "$DIR/flash.sh" "$VER" "$size" || die "flashing failed; the rest is installed. Retry: $DIR/flash.sh $VER $size"
      ;;
  esac
fi

# ---- service ----
sed -e "s#/DATA/zimacube-fan/#$DIR/#" -e "s#^RequiresMountsFor=.*#RequiresMountsFor=$DIR#" \
  "$TMP/zimacube-fan.service" >"$UNIT" && chmod 644 "$UNIT" || die "can't write $UNIT"
systemctl daemon-reload
systemctl enable -q --now "$SERVICE" || die "the service didn't start: journalctl -u $SERVICE"
sleep 6                                      # the script's first exchange with the C3 is done by then
systemctl is-active -q "$SERVICE" || die "the service stopped: journalctl -u $SERVICE"
st=$(ask "?" "OK ")

echo
say "installed: $SERVICE is $(systemctl is-active "$SERVICE") and enabled (starts at boot)"
if [ -n "$st" ]; then
  read -r _ d1 r1 d2 r2 fs <<<"$st"
  echo "    C3: NIC fan $d1% ${r1}rpm, NVMe fan $d2% ${r2}rpm$([ "$fs" = 1 ] && echo ', fail-safe (no fresh data yet)')"
elif [ -n "$(port)" ]; then
  echo "    C3: no answer this time; check with: sudo $DIR/fan-view.sh"
fi
cat <<EOF
    settings:      $CONF  (then: sudo systemctl restart $SERVICE)
    live view:     sudo $DIR/fan-view.sh
    log:           journalctl -u $SERVICE
    new firmware:  sudo $DIR/flash.sh latest   (or run this installer again)
    remove:        sudo $DIR/uninstall.sh [--purge]
EOF
[ -n "${OLD:-}" ] && echo "    The old /DATA/kuma-nic-temp.* files are no longer used; delete them when you're happy (the .conf holds your Kuma token)."
exit 0
