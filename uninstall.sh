#!/bin/bash
# zimacube-fan uninstaller (installed next to the script by install.sh):
#   sudo /DATA/zimacube-fan/uninstall.sh            stop and remove the service, keep the files
#   sudo /DATA/zimacube-fan/uninstall.sh --purge    also delete the install folder, config included
# The C3 isn't touched. Without data it runs both fans at full speed after 3 minutes (its fail-safe).
set -u
SERVICE=zimacube-fan
UNIT=/etc/systemd/system/$SERVICE.service
DIR=$(dirname "$(readlink -f "$0")")

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

if [ -f "$UNIT" ] || systemctl is-active -q "$SERVICE"; then
  systemctl disable -q --now "$SERVICE" 2>/dev/null
  rm -f "$UNIT"
  systemctl daemon-reload
  echo "removed the $SERVICE service"
else
  echo "no $SERVICE service installed"
fi

if [ "${1:-}" = --purge ]; then
  # only a folder that looks like ours
  if [ -f "$DIR/zimacube-fan.sh" ] && [ "$(basename "$DIR")" = zimacube-fan ]; then
    rm -rf "$DIR" && echo "deleted $DIR"
  else
    echo "not deleting $DIR: doesn't look like a zimacube-fan install folder" >&2; exit 1
  fi
else
  echo "kept $DIR (delete it with --purge)"
fi
echo "The C3 now runs both fans at full speed after 3 minutes without data."
