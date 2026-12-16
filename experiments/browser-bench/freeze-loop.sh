#!/bin/bash
# Repeated Falkon starts under the undervolt points currently set (development log R160).
# Usage: freeze-loop.sh [N]. Copy bmeasure.py to ~ beside it and start it detached.
# Logs each step to ~/r160.progress with sync, so a freeze leaves the last step on disk.
set -u
P=~/r160.progress
N=${1:-12}
log() { echo "$(date +%T) $* temp=$(cat /sys/class/thermal/thermal_zone0/temp) cur=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)" >> $P; sync; }
# after a reboot the session may not be up yet: wait for the display
for _ in $(seq 60); do DISPLAY=:0 xwd -root -out /dev/null 2>/dev/null && break; sleep 5; done
mkdir -p /tmp/r151; cd /tmp/r151 || exit 1
LIVE=https://en.wikipedia.org/wiki/OMAP
FALK=(env QT_XCB_GL_INTEGRATION=none QT_QUICK_BACKEND=software QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu falkon)
stamp=$(date +%s)
for d in ~/.config/falkon ~/.cache/falkon ~/.local/share/falkon; do
  [ -e "$d" ] && mv "$d" "$d.r160-$stamp"
done
# SoC watchdog (60 s) fed as root, as pyra-undervolt-find does: a hard hang reboots by itself
sudo bash -c 'trap "" INT HUP; exec 3> /dev/watchdog || exit 1; trap "printf V >&3; exit 0" TERM; echo $$ > /run/r160-wd.pid; while :; do printf . >&3; sleep 5 & wait $!; done' &
sleep 1
echo 1 | sudo tee /proc/sys/kernel/softlockup_panic >/dev/null; echo 10 | sudo tee /proc/sys/kernel/panic >/dev/null
log "start N=$N points: $(sudo pyra-undervolt status | awk '$4=="changed"{printf "%d:%d ", $1/1000, $3/1000}')"
sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null; sleep 5
for i in $(seq 1 "$N"); do
  rm -f ~/.config/falkon/profiles/*/session.dat* 2>/dev/null
  log "falkon run $i begin"
  python3 ~/bmeasure.py "r160-falkon-$i" 'falkon|QtWebEngine' "$LIVE" -- "${FALK[@]}" >> ~/r160.out 2>&1
  log "falkon run $i end rc=$?"
  sleep 8
done
for d in ~/.config/falkon ~/.cache/falkon ~/.local/share/falkon; do
  rm -rf "$d"
  [ -e "$d.r160-$stamp" ] && mv "$d.r160-$stamp" "$d"
done
sudo kill -TERM "$(cat /run/r160-wd.pid)"
echo 0 | sudo tee /proc/sys/kernel/softlockup_panic >/dev/null; echo 0 | sudo tee /proc/sys/kernel/panic >/dev/null
log "ALL DONE"
