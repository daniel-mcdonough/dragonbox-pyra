#!/bin/bash
#
# pyra-llama-bench.sh — run llama-bench on the Pyra after a thermal soak,
# with the CPU temperature and clock logged alongside.
#
#   ./pyra-llama-bench.sh NAME LLAMA-BENCH MODEL.gguf [llama-bench args...]
#   ./pyra-llama-bench.sh tuned ./tuned/llama-bench model.gguf -t 1,2 -p 64 -n 32 -r 3
#   PIN=1 ./pyra-llama-bench.sh ...      hold 1.5 GHz with pyra-thermal stopped
#
# Writes bench-NAME.txt and temps-NAME.log (epoch, cpu_thermal in m°C,
# scaling_cur_freq in kHz, every 2 s) to the current directory.
#
# The soak runs both cores flat out for at least 180 s, then until cpu_thermal
# rises by less than 0.5 °C in 30 s (600 s at most). Without it the first test
# runs at 1.5 GHz on a cool die and the rest do not, so the threads columns are
# not comparable.
#
# By default pyra-thermal keeps deciding the ceiling, which is what anyone
# running a model gets: it caps at 1250 MHz above 77 °C, and a two-core soak
# sits right there. PIN=1 stops it and holds 1500 MHz. The kernel's 100 °C
# passive trip stays armed, and this aborts above 92 °C. Expect it to: on
# 2026-12-04 a pinned soak reached 97.7 °C before a 5 s check caught it, which
# is why the check is now every 2 s. Governor, ceiling and daemon go back on
# every exit path. Needs passwordless sudo.
#
set -u
[ $# -ge 3 ] || { sed -n 3,9p "$0"; exit 2; }
name=$1 bin=$2 model=$3; shift 3

T=/sys/class/thermal/thermal_zone0/temp
G=/sys/devices/system/cpu/cpu0/cpufreq
LIMIT=92000
oldgov=$(cat $G/scaling_governor)

# The bench is killed by PID, never by pkill -f: the pattern would also match
# any shell whose command line names the binary, such as an ssh one-liner
# running this script, and kill it before the governor is put back.
bp=
cleanup() {
	[ -n "$bp" ] && kill $bp 2>/dev/null
	kill $(jobs -p) 2>/dev/null
	wait 2>/dev/null
	[ "${PIN:-0}" = 1 ] && sudo systemctl start pyra-thermal
	echo "$oldgov" | sudo tee $G/scaling_governor >/dev/null
}
trap cleanup EXIT
trap 'exit 1' INT TERM

echo performance | sudo tee $G/scaling_governor >/dev/null
if [ "${PIN:-0}" = 1 ]; then
	sudo systemctl stop pyra-thermal
	echo 1500000 | sudo tee $G/scaling_max_freq >/dev/null
fi

hot() { [ "${PIN:-0}" = 1 ] && [ "$(cat $T)" -gt $LIMIT ]; }

for i in 1 2; do ( while :; do :; done ) & done
start=$(date +%s) prev=$(cat $T) n=0
while sleep 2; do
	hot && { echo "ABORT in soak: $(cat $T) m°C"; exit 1; }
	n=$((n + 1)); [ $((n % 15)) = 0 ] || continue
	now=$(cat $T) el=$(( $(date +%s) - start ))
	echo "soak ${el}s temp=$now freq=$(cat $G/scaling_cur_freq)"
	[ $el -ge 180 ] && [ $((now - prev)) -lt 500 ] && break
	[ $el -ge 600 ] && break
	prev=$now
done
kill $(jobs -p); wait 2>/dev/null

"$bin" -m "$model" "$@" > "bench-$name.txt" 2>&1 & bp=$!
tail -f --pid=$bp "bench-$name.txt" &
: > "temps-$name.log"
while kill -0 $bp 2>/dev/null; do
	echo "$(date +%s) $(cat $T) $(cat $G/scaling_cur_freq)" >> "temps-$name.log"
	hot && { echo "ABORT: $(cat $T) m°C"; kill $bp; }
	sleep 2
done
wait 2>/dev/null; bp=

awk '{ t += $2; if ($2 > m) m = $2; if (f == "" || $3 < f) f = $3; n++ }
	END { printf "during bench: temp avg %.1f max %.1f °C, min freq %d kHz, %d samples\n",
		t / n / 1000, m / 1000, f, n }' "temps-$name.log"
