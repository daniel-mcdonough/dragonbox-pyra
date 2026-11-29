#!/bin/bash
#
# pcm-cpu.sh — CPU of one playback path, over 30 s from 5 s in.
#
#   ./pcm-cpu.sh dsp|pa CLIP.wav [PCM]
#
# dsp: aplay straight to PCM (default hw:L15,5), PulseAudio's aess sink
#      suspended for the run, so a 44.1 kHz clip is converted by the DSP
#      (needs a kernel that offers 44100, i.e. without 0029).
# pa:  paplay through PulseAudio; a 44.1 kHz clip is resampled into the
#      48 kHz sink, a 48 kHz clip isn't.
# Prints the player's plus PulseAudio's utime+stime as % of one core, and
# the whole system's busy share. Clip at least 40 s long. Used for the CPU
# table in reports/letux-aess-44k1.md.
#
set -euo pipefail
mode=$1 clip=$2 pcm=${3:-hw:L15,5}

tot() { awk '/^cpu /{print $2+$3+$4+$7+$8, $5+$6}' /proc/stat; }
pt() {
	local s=0 p
	for p in "$@"; do
		[ -r "/proc/$p/stat" ] && s=$((s + $(awk '{print $14+$15}' "/proc/$p/stat")))
	done
	echo "$s"
}

pa=$(pgrep -x pulseaudio || true)
case $mode in
dsp) pactl suspend-sink aess 1; aplay -q -D "$pcm" "$clip" & pl=$! ;;
pa)  paplay "$clip" & pl=$! ;;
*)   echo "usage: $0 dsp|pa CLIP.wav [PCM]" >&2; exit 2 ;;
esac
hz=$(getconf CLK_TCK)
sleep 5
read -r b0 i0 < <(tot)
# $pa unquoted on purpose: empty when PulseAudio is not running
# shellcheck disable=SC2086
p0=$(pt "$pl" $pa)
sleep 30
read -r b1 i1 < <(tot)
# shellcheck disable=SC2086
p1=$(pt "$pl" $pa)
wait "$pl"
[ "$mode" = dsp ] && pactl suspend-sink aess 0
python3 -c "print('$mode: player+pulseaudio %.1f%% of one core; system busy %.0f%%' % \
	(($p1 - $p0) * 100 / ($hz * 30), 100 * ($b1 - $b0) / (($b1 - $b0) + ($i1 - $i0))))"
