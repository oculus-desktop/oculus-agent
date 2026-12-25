#!/bin/sh
# Takes a picture of an installed app's window without opening anything on the person's screen.
# usage: look.sh [--dark] APP_ID [FILE.png]     prints the file
set -eu
style=io.elementary.stylesheet.blueberry
scheme=light
if [ "${1:-}" = --dark ]; then style=$style:dark; scheme=dark; shift; fi
id=${1:?usage: look.sh [--dark] APP_ID [FILE.png]}
command -v mutter >/dev/null || { echo "look.sh: run this on the system, not in a toolbox or a sandbox" >&2; exit 1; }

# Under the home folder: the app's sandbox is given this one folder for the run
folder="${XDG_CACHE_HOME:-$HOME/.cache}/oculus-look"
mkdir -p "$folder"
file=$(realpath -m "${2:-$folder/$id-$scheme.png}")
rm -f "$file"

socket=oculus-look-$$
log="$folder/$id.log"
mutter --headless --wayland --no-x11 --wayland-display="$socket" --virtual-monitor 1280x800 >"$log" 2>&1 &
compositor=$!
trap 'kill $compositor 2>/dev/null || true' EXIT INT TERM
i=0
while [ ! -S "$XDG_RUNTIME_DIR/$socket" ] && [ $i -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
[ -S "$XDG_RUNTIME_DIR/$socket" ] || { echo "look.sh: the off-screen display did not start, see $log" >&2; exit 1; }

WAYLAND_DISPLAY=$socket timeout 60 flatpak run --nosocket=fallback-x11 --filesystem="$(dirname "$file")" \
    --env=OCULUS_LOOK="$file" --env=OCULUS_LOOK_SCHEME="$scheme" --env=GTK_THEME="$style" "$id" >>"$log" 2>&1 || true
[ -s "$file" ] || { echo "look.sh: no picture was made; the app's messages are in $log" >&2; exit 1; }
echo "$file"
