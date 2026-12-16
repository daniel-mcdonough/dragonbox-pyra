#!/bin/bash
# log each new X window (id, name, geometry) with its time since launch, for 20 s
export DISPLAY=:0 XDG_CONFIG_HOME=/tmp/r151/xdg XDG_CACHE_HOME=/tmp/r151/xdgc XDG_DATA_HOME=/tmp/r151/xdgd
xwininfo -root -tree | grep -oE '^\s+0x[0-9a-f]+' | sort -u > /tmp/r151/base
t0=$(date +%s.%N)
env QT_XCB_GL_INTEGRATION=none QT_QUICK_BACKEND=software QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu falkon https://en.wikipedia.org/wiki/OMAP >/dev/null 2>&1 &
pid=$!
declare -A seen
while (( $(echo "$(date +%s.%N) - $t0 < 20" | bc) )); do
  while read -r line; do
    id=$(awk '{print $1}' <<<"$line")
    grep -q "^ *$id$" /tmp/r151/base && continue
    key="$line"; [[ -n ${seen[$key]:-} ]] && continue; seen[$key]=1
    printf '%5.1f %s\n' "$(echo "$(date +%s.%N) - $t0" | bc)" "$line"
  done < <(xwininfo -root -tree | grep -E '^\s+0x[0-9a-f]+ ' | grep -v '1x1+')
  sleep 0.1
done
xwd -root -silent > /tmp/r151/wtrace-$1.xwd
pkill -TERM -P $pid; kill $pid; sleep 3; pkill -9 -f QtWebEngineProcess; pkill -9 -x falkon; true
