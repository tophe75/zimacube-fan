#!/bin/bash
# zimacube-fan host script (run as root on the NAS, e.g. /DATA/zimacube-fan/zimacube-fan.sh). Once a minute it:
#  - reads the NIC temperature and the hottest NVMe drive (Sensor 2),
#  - sends "T <nic> <nvme>" to the zimacube-fan ESP32-C3 on USB serial and reads its reply,
#  - optionally pushes both to Uptime Kuma (ping = NIC degrees C, status down at DOWN_AT).
# Site settings (the Kuma push URL with its token, etc.) live in a config file, never in this script:
# by default the script's own path with .conf instead of .sh (zimacube-fan.conf), or $CONF.
# See zimacube-fan.conf.example. The config is sourced as bash by root: keep it root-owned, mode 600.
trap "" HUP   # the C3 port becomes our controlling tty: an unplug/reset sends SIGHUP

# ---- defaults (override in the config file) ----
KUMA_URL=""                                  # Uptime Kuma push URL incl. token; empty = no push
NIC_MAC=""                                   # NIC to read; empty = first interface with a temperature sensor
NVME_PCI=""                                  # only NVMe drives under this PCI device; empty = all NVMe drives
FAN_GLOB='/dev/serial/by-id/usb-Espressif_*'
DOWN_AT=95                                   # Kuma status "down" at this NIC temperature
INTERVAL=60
NIC_CURVE=""                                 # "<tLow> <tHigh> <dutyMin>"; empty = the firmware's built-in curve
NVME_CURVE=""

CONF=${CONF:-${0%.sh}.conf}
if [ -f "$CONF" ]; then
  # Refuse a config that someone other than root could have written: it runs as root.
  if [ "$(stat -c %u "$CONF")" != 0 ] || [ -n "$(find "$CONF" -perm /022)" ]; then
    echo "$CONF: must be owned by root and not group/world-writable" >&2; exit 1
  fi
  . "$CONF"
fi

FAN=""                                       # by-id path of the port held open on fd 3
FANREPLY=""
CURVE_WARNED=""

# Interface names can swap between boots, so find the NIC by MAC, or by its temperature sensor.
nic_if() {
  local d
  if [ -n "$NIC_MAC" ]; then
    grep -il "$NIC_MAC" /sys/class/net/*/address 2>/dev/null | cut -d/ -f5 | head -1
    return
  fi
  for d in /sys/class/net/*; do
    ls "$d"/device/hwmon/hwmon*/temp1_input >/dev/null 2>&1 && { basename "$d"; return; }
  done
}

# Hottest Sensor 2 (temp3_input) of the NVMe drives. Not Sensor 1/Composite: on Samsung 980s it
# sticks at 83-84 (firmware bug). Drives without a Sensor 2 are skipped.
nvme_temp() {
  local h v max=-1
  for h in /sys/class/hwmon/hwmon*; do
    [ "$(cat "$h/name" 2>/dev/null)" = nvme ] || continue
    if [ -n "$NVME_PCI" ]; then
      case "$(readlink -f "$h")" in */$NVME_PCI/*) ;; *) continue ;; esac
    fi
    v=$(cat "$h/temp3_input" 2>/dev/null)
    [ -n "$v" ] && [ $((v / 1000)) -gt "$max" ] && max=$((v / 1000))
  done
  echo "$max"
}

fan_close() { { exec 3>&-; } 2>/dev/null; FAN=""; }

# Open the port once and keep it open; -hupcl so a close never drops DTR (no C3 reset).
fan_open() {
  FAN=$(ls $FAN_GLOB 2>/dev/null | head -1)
  [ -n "$FAN" ] || return 1
  if { exec 3<>"$FAN"; } 2>/dev/null && stty 115200 raw -echo -hupcl <&3 2>/dev/null; then
    return 0
  fi
  fan_close; return 1
}

# Curve lines sent ahead of every reading. The C3 keeps curves in RAM only, so sending them each
# time also covers a C3 reset that didn't drop the USB port.
curves() {
  [ -n "$NIC_CURVE" ] && printf 'C 1 %s\n' "$NIC_CURVE"
  [ -n "$NVME_CURVE" ] && printf 'C 2 %s\n' "$NVME_CURVE"
}

# Warn once (to the journal) about a curve the C3 rejected or didn't understand (firmware < 1.1).
curve_warn() {
  [ -n "$CURVE_WARNED" ] && return
  CURVE_WARNED=1
  echo "fan curve not applied: $1" >&2
}

# Sets FANREPLY to "OK <nic%> <nic_rpm> <nvme%> <nvme_rpm> <failsafe>" or "".
# Not called in $(...): a subshell would lose the open fd.
fan_send() {
  local try r c want
  FANREPLY=""
  c=$(curves); want=0; [ -n "$c" ] && want=$(printf '%s\n' "$c" | wc -l)
  for try in 1 2; do
    if [ -z "$FAN" ] || [ ! -e "$FAN" ]; then fan_close; fan_open || return 1; fi
    while read -r -t 0.05 -u 3 r 2>/dev/null; do :; done     # drop stale input
    if printf '%s%sT %s %s\n' "$c" "${c:+$'\n'}" "$1" "$2" >&3 2>/dev/null; then
      local got=0
      while read -r -t 3 -u 3 r 2>/dev/null; do
        r=${r%$'\r'}
        case $r in
          CURVE\ *) got=$((got + 1)) ;;
          ERR\ *)   curve_warn "$r" ;;
          OK\ *)    FANREPLY=$r
                    [ "$got" -lt "$want" ] && curve_warn "no CURVE reply (firmware older than 1.1?)"
                    return 0 ;;
        esac
      done
    fi
    fan_close                                # re-plugged or reset C3: reopen once and retry
  done
  return 1
}

while true; do
  IF=$(nic_if)
  raw=""; [ -n "$IF" ] && raw=$(cat /sys/class/net/$IF/device/hwmon/hwmon*/temp1_input 2>/dev/null | head -1)
  nv=$(nvme_temp)
  t=-1; [ -n "$raw" ] && t=$(( raw / 1000 ))
  fan_send "$t" "$nv"                        # every minute, even without a NIC reading
  if [ -n "$FANREPLY" ]; then
    read -r _ fp1 fr1 fp2 fr2 fs <<<"$FANREPLY"
    fmsg="fan NIC $fp1% ${fr1}rpm NVMe $fp2% ${fr2}rpm"
    [ "$fs" = 1 ] && fmsg="$fmsg FAILSAFE"
  else
    fmsg="fan n/a"
  fi
  if [ -n "$KUMA_URL" ] && [ "$t" -ge 0 ]; then
    s=$(cat /sys/class/net/$IF/speed 2>/dev/null)
    st=up; [ "$t" -ge "$DOWN_AT" ] && st=down
    msg="NIC ${t}C ${s}Mb ${IF}, NVMe ${nv}C, $fmsg"
    msg=${msg//%/%25}; msg=${msg// /%20}; msg=${msg//,/%2C}
    curl -fsS -m 10 "$KUMA_URL?status=$st&msg=$msg&ping=$t" >/dev/null 2>&1
  fi
  sleep "$INTERVAL"
done
