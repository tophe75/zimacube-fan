#!/bin/bash
# zimacube-fan viewer: shows what the C3's OLED shows, refreshed every 5 s (Ctrl-C to stop). Run as root.
# Reads the same config as kuma-nic-temp.sh (next to this script, or $CONF) for NIC_MAC / NVME_PCI.
# Shares the C3's port with the running kuma-nic-temp service; if both ask at the same moment, the
# worst case is one retry there or one "--" refresh here.
CONF=${CONF:-$(dirname "$(readlink -f "$0")")/kuma-nic-temp.conf}
NIC_MAC=""; NVME_PCI=""; FAN_GLOB='/dev/serial/by-id/usb-Espressif_*'
if [ -f "$CONF" ]; then
  if [ "$(stat -c %u "$CONF")" != 0 ] || [ -n "$(find "$CONF" -perm /022)" ]; then
    echo "$CONF: must be owned by root and not group/world-writable" >&2; exit 1
  fi
  . "$CONF"
fi
PORT=$(ls $FAN_GLOB 2>/dev/null | head -1)
[ -n "$PORT" ] || { echo "no C3 found at $FAN_GLOB" >&2; exit 1; }

nic_t() {
  local d i=""
  if [ -n "$NIC_MAC" ]; then i=$(grep -il "$NIC_MAC" /sys/class/net/*/address | cut -d/ -f5 | head -1)
  else for d in /sys/class/net/*; do ls $d/device/hwmon/hwmon*/temp1_input >/dev/null 2>&1 && { i=${d##*/}; break; }; done; fi
  [ -n "$i" ] && echo $(( $(cat /sys/class/net/$i/device/hwmon/hwmon*/temp1_input | head -1) / 1000 ))
}
nvme_t() {
  local h v max=-1
  for h in /sys/class/hwmon/hwmon*; do
    [ "$(cat $h/name 2>/dev/null)" = nvme ] || continue
    [ -n "$NVME_PCI" ] && case "$(readlink -f $h)" in */$NVME_PCI/*) ;; *) continue ;; esac
    v=$(cat $h/temp3_input 2>/dev/null); [ -n "$v" ] && [ $((v/1000)) -gt $max ] && max=$((v/1000))
  done; echo $max
}
ask() {   # ask <command> <reply prefix>
  local r; exec 4<>"$PORT" || return; stty 115200 raw -echo -hupcl <&4
  printf '%s\n' "$1" >&4
  while read -r -t 2 -u 4 r; do r=${r%$'\r'}; case $r in "$2"*) echo "$r"; break ;; esac; done
  exec 4>&-
}

while true; do
  st=$(ask "?" "OK "); read -r _ d1 r1 d2 r2 fs <<<"$st"
  cv=$(ask "C?" "CURVE")
  printf '\033[H\033[2J'
  printf '%-4s %3sC %3s%% %4srpm\n' NIC "$(nic_t)" "${d1:---}" "${r1:---}"
  printf '%-4s %3sC %3s%% %4srpm\n' NVMe "$(nvme_t)" "${d2:---}" "${r2:---}"
  case $fs in 1) echo "DATA LOST - FULL SPEED" ;; 0) echo "data ok" ;; *) echo "no answer (collision?)" ;; esac
  echo "${cv:-CURVE n/a}   $(date +%T)"
  sleep 5
done
