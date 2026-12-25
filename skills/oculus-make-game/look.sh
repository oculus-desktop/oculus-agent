#!/bin/sh
# Loads a Cabinet game on an off-screen display, saves a picture and prints what it wrote to the console.
# usage: look.sh ~/Cabinet/NAME [FILE.png]     the last line is the picture
set -eu
dir=$(realpath "${1:?usage: look.sh ~/Cabinet/NAME [FILE.png]}")
command -v mutter >/dev/null || { echo "look.sh: run this on the system, not in a toolbox or a sandbox" >&2; exit 1; }
folder="${XDG_CACHE_HOME:-$HOME/.cache}/oculus-look"
mkdir -p "$folder"
file=$(realpath -m "${2:-$folder/$(basename "$dir").png}")
rm -f "$file"

socket=oculus-look-$$
log="$folder/$(basename "$dir").log"
mutter --headless --wayland --no-x11 --wayland-display="$socket" --virtual-monitor 1280x800 >"$log" 2>&1 &
compositor=$!
trap 'kill $compositor 2>/dev/null || true' EXIT INT TERM
i=0
while [ ! -S "$XDG_RUNTIME_DIR/$socket" ] && [ $i -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
[ -S "$XDG_RUNTIME_DIR/$socket" ] || { echo "look.sh: the off-screen display did not start, see $log" >&2; exit 1; }

WAYLAND_DISPLAY=$socket timeout 60 flatpak run --nosocket=fallback-x11 --filesystem="$(dirname "$file")" \
    com.oculusdesktop.Cabinet --snapshot "$dir" "$file" || true
[ -s "$file" ] || { echo "look.sh: no picture was made" >&2; exit 1; }
echo "$file"
