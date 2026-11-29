#!/bin/bash
#
# pcm-rate.sh — play a clip straight to an AESS PCM and report how fast it
# really plays: the hw_ptr advance in frames per second, and the wall time.
#
#   ./pcm-rate.sh clip.wav [PCM] [STATUS_DIR]
#
# PCM defaults to hw:L15,5 (MultiMedia1 LP), STATUS_DIR to that PCM's
# /proc/asound/L15/pcm5p/sub0. Suspend PulseAudio's sink first
# (`pactl suspend-sink aess 1`), or the open fails with "busy". A clip played
# at its own rate advances hw_ptr at that rate and takes its own length; used
# for the 44.1 kHz measurement in reports/letux-aess-44k1.md.
#
set -euo pipefail
clip=$1
pcm=${2:-hw:L15,5}
st=${3:-/proc/asound/L15/pcm5p/sub0}

s=$(date +%s.%N)
aplay -q -D "$pcm" "$clip" &
ap=$!
sleep 2
grep -E "rate|period_size|buffer_size" "$st/hw_params"
read -r _ _ a < <(grep ^hw_ptr "$st/status")
t0=$(date +%s.%N)
sleep 4
read -r _ _ b < <(grep ^hw_ptr "$st/status")
t1=$(date +%s.%N)
wait $ap
e=$(date +%s.%N)
python3 -c "print('hw_ptr %.0f frames/s; wall %.3f s' % (($b - $a) / ($t1 - $t0), $e - $s))"
