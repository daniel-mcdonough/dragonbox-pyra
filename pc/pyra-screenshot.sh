#!/bin/sh
# Take a screenshot of the Pyra's X display and save it as a PNG on this PC.
#
#   ./pyra-screenshot.sh pyra@192.168.0.10
#   PYRA_HOST=pyra@192.168.0.10 ./pyra-screenshot.sh
#   ./pyra-screenshot.sh -o shot.png pyra@192.168.0.10
#   ./pyra-screenshot.sh -w pyra@192.168.0.10     # active window only
#
#   -o FILE     where to save (default ~/Desktop/pyra-YYYYmmdd-HHMMSS.png)
#   -w          grab the focused window instead of the whole screen
#
# The Pyra captures with xwd (in the image; ImageMagick is not) and streams
# the dump over ssh, so nothing is written on the device. The PC converts it
# with ImageMagick. `xwd -root` can fail with BadDrawable when a window goes
# away mid-grab, so a failed grab is retried a few times.

set -eu

HOST=${PYRA_HOST:-}
OUT=
WINDOW=0

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
die()   { echo "pyra-screenshot: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
	case $1 in
	-o) [ $# -ge 2 ] || die "-o needs a file"; OUT=$2; shift 2 ;;
	-w) WINDOW=1; shift ;;
	-h|--help) usage ;;
	-*) echo "unknown option: $1" >&2; usage 2 ;;
	*) HOST=$1; shift ;;
	esac
done

[ -n "$HOST" ] || die "no host: pass one or set PYRA_HOST"

if command -v magick >/dev/null 2>&1; then CONVERT=magick
elif command -v convert >/dev/null 2>&1; then CONVERT=convert
else die "ImageMagick (magick or convert) is needed on this PC"
fi

if [ -z "$OUT" ]; then
	DESK=$(xdg-user-dir DESKTOP 2>/dev/null || true)
	[ -n "$DESK" ] && [ -d "$DESK" ] || DESK=$HOME/Desktop
	mkdir -p "$DESK"
	OUT=$DESK/pyra-$(date +%Y%m%d-%H%M%S).png
fi

# The remote command runs as the logged-in desktop user, whose ~/.Xauthority
# lets it open :0.
if [ "$WINDOW" = 1 ]; then
	REMOTE='export DISPLAY=:0
id=$(xprop -root _NET_ACTIVE_WINDOW | sed "s/.*# //")
case $id in 0x*) ;; *) echo "no active window" >&2; exit 1 ;; esac
xwd -id "$id" -frame -silent'
else
	REMOTE='DISPLAY=:0 xwd -root -silent'
fi

TMP=$(mktemp "${TMPDIR:-/tmp}/pyra-shot.XXXXXX")
trap 'rm -f "$TMP"' EXIT INT TERM

tries=0
until ssh "$HOST" "$REMOTE" > "$TMP" && [ -s "$TMP" ]; do
	tries=$((tries + 1))
	[ $tries -lt 3 ] || die "grab failed on $HOST"
	sleep 1
done

"$CONVERT" "xwd:$TMP" "$OUT"
echo "$OUT"
