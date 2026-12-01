#!/bin/sh
# R146: what the fused voltages save. On battery, both arms live in one run:
# A = 1000 and 1500 MHz at the chip's fuses (pyra-undervolt set KHZ fused),
# B = the device tree's. Phase 1: 1000 MHz pinned, stress-ng on 2 cores, 150 s
# blocks; phase 2: 1500 MHz pinned, 1 core (2 cores throttle), 120 s blocks.
# ABBA x2 each. One row a second to fusedwatts.csv; analyse with fusedwatts.py.
#   sudo setsid nohup ./fusedwatts.sh > run.log 2>&1 &
# UV: the pyra-undervolt to call (default the installed one).
set -u
UV=${UV:-pyra-undervolt}
DIR=$(cd "$(dirname "$0")" && pwd)
OUT=$DIR/fusedwatts.csv
PS=/sys/class/power_supply/bq27421-0
C=/sys/devices/system/cpu
R=$(for r in /sys/class/regulator/regulator.*; do [ "$(cat $r/name)" = smps123 ] && echo $r; done)
ARM=-; PHASE=-; SPID=; SAMP=; XPID=

restore() {
	[ -n "$SPID" ] && kill $SPID 2>/dev/null
	pkill -f 'stress-ng --cpu' 2>/dev/null
	[ -n "$SAMP" ] && kill $SAMP 2>/dev/null
	[ -n "$XPID" ] && kill $XPID 2>/dev/null
	for p in $C/cpu*/cpufreq; do [ -f $p/scaling_governor ] && echo ondemand > $p/scaling_governor; done
	systemctl --no-block restart pyra-governor-tune.service 2>/dev/null
	echo "restored $(date +%T)"
}
trap restore EXIT
trap 'exit 1' INT TERM HUP

pin() { for p in $C/cpu*/cpufreq; do [ -f $p/scaling_governor ] || continue
	echo userspace > $p/scaling_governor; echo $1 > $p/scaling_setspeed; done; }
arm() { # A fused, B stock
	if [ $1 = A ]; then $UV set 1000000 fused; $UV set 1500000 fused
	else $UV set 1000000 0; $UV set 1500000 0; fi >/dev/null
	echo $1 > /run/fusedwatts.arm
	echo "arm $1 $PHASE $(date +%T) $(grep -E '^ *(1000000|1500000) ' /sys/module/pyra_undervolt/parameters/table | tr -s ' ' | tr '\n' ';')"
}

echo "start $(date +%T) $(uname -r) bl=$(cat /sys/class/backlight/backlight/brightness) online=$(cat /sys/class/power_supply/bq24297/online)"
[ "$(cat /sys/class/power_supply/bq24297/online)" = 0 ] || { echo "on USB power: stop"; exit 1; }
$UV status >/dev/null 2>&1; [ -d /sys/module/pyra_undervolt ] || $UV set 750000 0 >/dev/null

echo B > /run/fusedwatts.arm; echo - > /run/fusedwatts.phase
echo "t,phase,arm,uA,uV,khz,rail_uv,cpu_mC,gpu_mC,core_mC" > $OUT
( while :; do
	echo "$(date +%s),$(cat /run/fusedwatts.phase),$(cat /run/fusedwatts.arm),$(cat $PS/current_now),$(cat $PS/voltage_now),$(cat $C/cpu0/cpufreq/scaling_cur_freq),$(cat $R/microvolts),$(cat /sys/class/thermal/thermal_zone0/temp),$(cat /sys/class/thermal/thermal_zone1/temp),$(cat /sys/class/thermal/thermal_zone2/temp)"
	sleep 1; done >> $OUT ) & SAMP=$!
( while :; do su pyra -c 'DISPLAY=:0 xset s reset; DISPLAY=:0 xset dpms force on' 2>/dev/null; sleep 20; done ) & XPID=$!

run_phase() { # name khz cores block_s
	PHASE=$1; echo $1 > /run/fusedwatts.phase
	pin $2
	LD_PRELOAD=/usr/lib/arm-linux-gnueabihf/libEGL.so.1 stress-ng --cpu $3 --cpu-method all --verify -t 0 > $DIR/stress-$1.log 2>&1 & SPID=$!
	echo "warm $1 $(date +%T)"; arm B; sleep 120
	for a in A B B A A B B A; do arm $a; sleep $4; done
	kill -INT $SPID; wait $SPID; echo "stress $1 rc=$? $(tail -3 $DIR/stress-$1.log | tr '\n' ' ')"; SPID=
}
run_phase f1000 1000000 2 150
run_phase f1500 1500000 1 120
echo DONE $(date +%T)
