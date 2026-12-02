#!/bin/sh
# R146: what pyra-undervolt-find's 1000 MHz point saves over the chip's fuse.
# On battery, both arms in one run: A = 1000 MHz at 980 mV (the finder's),
# B = at the fuse (1030 mV). 1000 MHz pinned, stress-ng on 2 cores, 2 min
# warm-up, then (ABBA) x3 in 150 s blocks. One row a second to foundwatts.csv
# (read builtins, one fork a second); analyse with ../fused/fusedwatts.py.
#   sudo setsid nohup ./foundwatts.sh > run.log 2>&1 &
set -u
UV=${UV:-pyra-undervolt}
A_UV=${A_UV:-980000}
DIR=$(cd "$(dirname "$0")" && pwd)
OUT=$DIR/foundwatts.csv
PS=/sys/class/power_supply/bq27421-0
C=/sys/devices/system/cpu
R=$(for r in /sys/class/regulator/regulator.*; do [ "$(cat $r/name)" = smps123 ] && echo $r; done)
SPID=; SAMP=; XPID=

restore() {
	[ -n "$SPID" ] && kill -INT $SPID 2>/dev/null
	pkill -f 'stress-ng --cpu' 2>/dev/null
	[ -n "$SAMP" ] && kill $SAMP 2>/dev/null
	[ -n "$XPID" ] && kill $XPID 2>/dev/null
	$UV set 1000000 $A_UV > /dev/null
	for p in $C/cpu*/cpufreq; do [ -f $p/scaling_governor ] && echo ondemand > $p/scaling_governor; done
	systemctl --no-block restart pyra-governor-tune.service 2>/dev/null
	echo "restored $(date +%T)"
}
trap restore EXIT
trap 'exit 1' INT TERM HUP

pin() { for p in $C/cpu*/cpufreq; do [ -f $p/scaling_governor ] || continue
	echo userspace > $p/scaling_governor; echo $1 > $p/scaling_setspeed; done; }
arm() { # A found, B fused
	if [ $1 = A ]; then $UV set 1000000 $A_UV; else $UV set 1000000 fused; fi > /dev/null
	echo $1 > /run/foundwatts.arm
	echo "arm $1 $(date +%T) $(grep -E '^ *1000000 ' /sys/module/pyra_undervolt/parameters/table | tr -s ' ')"
}

echo "start $(date +%T) $(uname -r) bl=$(cat /sys/class/backlight/backlight/brightness) online=$(cat /sys/class/power_supply/bq24297/online)"
[ "$(cat /sys/class/power_supply/bq24297/online)" = 0 ] || { echo "on USB power: stop"; exit 1; }

echo B > /run/foundwatts.arm
echo "t,phase,arm,uA,uV,khz,rail_uv,cpu_mC,gpu_mC,core_mC" > $OUT
( n=$(date +%s); while :; do
	read a < /run/foundwatts.arm; read ua < $PS/current_now; read uv < $PS/voltage_now
	read khz < $C/cpu0/cpufreq/scaling_cur_freq; read rv < $R/microvolts
	read t0 < /sys/class/thermal/thermal_zone0/temp; read t1 < /sys/class/thermal/thermal_zone1/temp
	read t2 < /sys/class/thermal/thermal_zone2/temp
	echo "$n,f1000,$a,$ua,$uv,$khz,$rv,$t0,$t1,$t2"
	n=$((n + 1)); sleep 1; done >> $OUT ) & SAMP=$!
( while :; do su pyra -c 'DISPLAY=:0 xset s reset; DISPLAY=:0 xset dpms force on' 2>/dev/null; sleep 20; done ) & XPID=$!

pin 1000000
LD_PRELOAD=/usr/lib/arm-linux-gnueabihf/libEGL.so.1 stress-ng --cpu 2 --cpu-method all --verify -t 0 > $DIR/stress.log 2>&1 & SPID=$!
echo "warm $(date +%T)"; arm B; sleep 120
for a in A B B A A B B A A B B A; do arm $a; sleep 150; done
kill -INT $SPID; wait $SPID; echo "stress rc=$? $(tail -3 $DIR/stress.log | tr '\n' ' ')"; SPID=
echo DONE $(date +%T)
