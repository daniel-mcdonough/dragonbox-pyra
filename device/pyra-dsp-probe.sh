#!/bin/bash
#
# pyra-dsp-probe.sh — start the OMAP5432's DSP once with the probe firmware
# (experiments/m4-ipu/dsp-probe/) and print what it reports about itself:
# its CSR, whose top byte is the CPU ID, and the megamodule revision.
#
#   sudo ./pyra-dsp-probe.sh [omap5-dsp-fw.xe64T]
#
# Needs a kernel with the remoteproc work (5.6.19-m4-kbdled and its
# successors). THE FIRMWARE IS ALWAYS REMOVED AGAIN on exit: remoteproc's
# auto_boot would otherwise start the DSP at every boot.
#
set -uo pipefail
FW_DEST=/lib/firmware/omap5-dsp-fw.xe64T
SRC=${1:-$(dirname "$0")/omap5-dsp-fw.xe64T}
[ "$(id -u)" = 0 ] || { echo "needs root: debugfs and /lib/firmware" >&2; exit 2; }
[ -f "$SRC" ] || { echo "no firmware at $SRC" >&2; exit 2; }
[ -e "$FW_DEST" ] && { echo "$FW_DEST already exists; not touching it" >&2; exit 2; }

RP=
cleanup() {
	[ -n "$RP" ] && [ "$(cat "$RP/state" 2>/dev/null)" = running ] && echo stop > "$RP/state"
	rm -f "$FW_DEST"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

modprobe omap_remoteproc
for r in /sys/class/remoteproc/remoteproc*; do
	case "$(cat "$r/name")" in *dsp*) RP=$r ;; esac
done
[ -n "$RP" ] || { echo "no DSP remoteproc: kernel without the M4/DSP work?" >&2; exit 1; }
[ "$(cat "$RP/state")" = offline ] || { echo "$RP is $(cat "$RP/state"), not offline" >&2; RP=; exit 1; }
mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug

mark=$(( $(dmesg | wc -l) + 1 ))
install -m 0644 "$SRC" "$FW_DEST"
echo start > "$RP/state" || exit 1
sleep 1
echo "state: $(cat "$RP/state")"
echo "trace:"
sed 's/^/    | /' "/sys/kernel/debug/remoteproc/${RP##*/}/trace0"
echo stop > "$RP/state"
echo "state after stop: $(cat "$RP/state")"
echo "kernel log:"
dmesg | tail -n +"$mark" | sed 's/^/    /'
