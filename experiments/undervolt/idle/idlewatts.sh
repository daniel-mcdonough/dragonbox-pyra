#!/bin/sh
# R146: what the finder's low points save at the idle desktop. On battery, both
# arms live in one run: A = 250/375/500 MHz at the found voltages
# (/var/lib/pyra-undervolt/found), B = the device tree's. The governor stays on
# ondemand, nothing else runs, the panel is kept on. 2 min warm-up, then
# (ABBA) x4 in 180 s blocks. One row a second to idlewatts.csv; analyse with
# ../fused/fusedwatts.py idlewatts.csv. The sampler reads with the shell's
# read builtin, one fork (sleep) a second: the first version forked ~11
# processes a second, which kept ondemand off the idle clocks it measures,
# and its khz column saw only its own bursts. The real clock mix of each block
# is in run.log, from cpufreq/stats/time_in_state.
#   sudo setsid nohup ./idlewatts.sh > run.log 2>&1 &
set -u
UV=${UV:-pyra-undervolt}
DIR=$(cd "$(dirname "$0")" && pwd)
OUT=$DIR/idlewatts.csv
PS=/sys/class/power_supply/bq27421-0
C=/sys/devices/system/cpu
R=$(for r in /sys/class/regulator/regulator.*; do [ "$(cat $r/name)" = smps123 ] && echo $r; done)
. /var/lib/pyra-undervolt/found
LOW=$(echo $FOUND_POINTS | tr ' ' '\n' | grep -E '^(250000|375000|500000):')
SAMP=; XPID=

restore() {
	[ -n "$SAMP" ] && kill $SAMP 2>/dev/null
	[ -n "$XPID" ] && kill $XPID 2>/dev/null
	for pt in $LOW; do $UV set ${pt%%:*} ${pt#*:} > /dev/null; done
	echo "restored $(date +%T)"
}
trap restore EXIT
rm -f /run/idlewatts.tis
trap 'exit 1' INT TERM HUP

# the clock mix since the last call, in % of time
mix() {
	cp $C/cpu0/cpufreq/stats/time_in_state /run/idlewatts.tis.new
	[ -f /run/idlewatts.tis ] && echo "  mix $(paste /run/idlewatts.tis /run/idlewatts.tis.new |
		awk '{ d = $4 - $2; t += d; v[NR] = $1 / 1000 ":" d } END { for (i = 1; i <= NR; i++) { split(v[i], x, ":"); if (x[2]) printf "%s=%.0f%% ", x[1], 100 * x[2] / t } }')"
	mv /run/idlewatts.tis.new /run/idlewatts.tis
}

arm() { # A found, B stock
	for pt in $LOW; do
		if [ $1 = A ]; then $UV set ${pt%%:*} ${pt#*:}; else $UV set ${pt%%:*} 0; fi
	done > /dev/null
	echo $1 > /run/idlewatts.arm
	mix
	echo "arm $1 $(date +%T) $(grep -E '^ *(250000|375000|500000) ' /sys/module/pyra_undervolt/parameters/table | tr -s ' ' | tr '\n' ';')"
}

echo "start $(date +%T) $(uname -r) bl=$(cat /sys/class/backlight/backlight/brightness) online=$(cat /sys/class/power_supply/bq24297/online) low=$(echo $LOW)"
[ "$(cat /sys/class/power_supply/bq24297/online)" = 0 ] || { echo "on USB power: stop"; exit 1; }
[ -n "$LOW" ] || { echo "no found low points: stop"; exit 1; }

echo B > /run/idlewatts.arm
echo "t,phase,arm,uA,uV,khz,rail_uv,cpu_mC,gpu_mC,core_mC" > $OUT
T=/sys/devices/system/cpu/cpu0/cpufreq
( n=$(date +%s); while :; do
	read a < /run/idlewatts.arm; read ua < $PS/current_now; read uv < $PS/voltage_now
	read khz < $T/scaling_cur_freq; read rv < $R/microvolts
	read t0 < /sys/class/thermal/thermal_zone0/temp; read t1 < /sys/class/thermal/thermal_zone1/temp
	read t2 < /sys/class/thermal/thermal_zone2/temp
	echo "$n,idle,$a,$ua,$uv,$khz,$rv,$t0,$t1,$t2"
	n=$((n + 1)); sleep 1; done >> $OUT ) & SAMP=$!
( while :; do su pyra -c 'DISPLAY=:0 xset s reset; DISPLAY=:0 xset dpms force on' 2>/dev/null; sleep 20; done ) & XPID=$!

echo "warm $(date +%T)"; arm B; sleep 120
for a in A B B A A B B A A B B A A B B A; do arm $a; sleep 180; done
mix
echo DONE $(date +%T)
