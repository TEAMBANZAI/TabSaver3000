#!/bin/bash
# Starts the real tray app on throwaway folders, then reads and clicks its menu over D-Bus.
# Usage: xvfb-run dbus-run-session -- ./tray_test.sh path/to/tabsaver3000
set -euo pipefail
T=$(mktemp -d)
export XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data TABSAVER_SOURCE=$T/profile/Default/Sessions
mkdir -p "$TABSAVER_SOURCE" && echo one > "$TABSAVER_SOURCE/Session_1"
B=$T/data/TabSaver3000/Backups
"$1" & pid=$!
trap 'kill $pid 2>/dev/null || true; rm -rf "$T"' EXIT
sleep 3
kill -0 $pid || { echo "the app stopped"; exit 1; }
[ "$(ls "$B" | wc -l)" = 1 ] || { echo "no automatic first backup"; exit 1; }
grep -q "^Exec=\"$1\"" "$T/config/autostart/tabsaver3000.desktop" || { echo "not set to open at login"; exit 1; }
"$1"   # a second copy must leave straight away

name=$(gdbus call --session -d org.freedesktop.DBus -o / -m org.freedesktop.DBus.ListNames | grep -o 'org.kde.StatusNotifierItem[^'"'"']*' | head -1)
menu() { gdbus call --session -d "$name" -o /StatusNotifierItem/menu -m com.canonical.dbusmenu.GetLayout -- 0 -1 '[]'; }
menu | grep -oE "'label': <'[^']*'>" | cut -d"'" -f4
id=$(menu | grep -oE "\(?<?\(?(int32 )?[0-9]+, \{[^}]*'label': <'Back Up Now'>" | grep -oE "[0-9]+, \{" | tail -1 | grep -oE "[0-9]+")
gdbus call --session -d "$name" -o /StatusNotifierItem/menu -m com.canonical.dbusmenu.Event -- "$id" clicked "<''>" 0 > /dev/null
sleep 2
[ "$(ls "$B" | wc -l)" = 2 ] || { echo "clicking Back Up Now (item $id) didn't make a backup"; exit 1; }
echo "tray app ok"
