#!/bin/bash
# Runs TOTAL Falkon starts of freeze-loop.sh under one undervolt setting from the PC (development log R161),
# starting a new leg with the remaining count after each watchdog reboot. Freeze-loop.sh and bmeasure.py
# must already be in the Pyra's home. Usage: PYRA_HOST=pyra@<address> freeze-series.sh LABEL TOTAL [KHZ UV ...]
# (each pair is applied with pyra-undervolt set before every leg, since a reboot brings the kept points back).
# Prints one line per leg and per freeze; the tally (clean+frozen starts per leg) is LABEL.tally here.
LABEL=$1; TOTAL=$2; shift 2; SETS=("$@")
T=${TALLY_DIR:-.}/$LABEL.tally; touch "$T"
H=${PYRA_HOST:?set PYRA_HOST}; SSH="ssh -o ConnectTimeout=8 -o BatchMode=yes $H"
done_n() { awk '{s+=$1} END{print s+0}' "$T"; }
while [ "$(done_n)" -lt "$TOTAL" ]; do
  rem=$((TOTAL - $(done_n)))
  until $SSH true 2>/dev/null; do sleep 20; done
  # restore the owner's profile dirs a killed loop left moved aside, then apply the setting
  $SSH 'for d in ~/.config/falkon ~/.cache/falkon ~/.local/share/falkon; do o=$(ls -d "$d".r160-* 2>/dev/null | head -1); [ -n "$o" ] && { rm -rf "$d"; mv "$o" "$d"; }; done
        mkdir -p ~/r161; [ -e ~/r160.progress ] && mv ~/r160.progress ~/r161/$(date +%s).progress; true'
  for ((i=0; i<${#SETS[@]}; i+=2)); do $SSH "sudo pyra-undervolt set ${SETS[i]} ${SETS[i+1]}" >/dev/null; done
  pts=$($SSH "sudo pyra-undervolt status | awk '\$4==\"changed\"{printf \"%d:%d \", \$1/1000, \$3/1000}'")
  boot=$($SSH cat /proc/sys/kernel/random/boot_id)
  $SSH "setsid nohup ~/freeze-loop.sh $rem >/dev/null 2>&1 < /dev/null &"
  echo "$LABEL leg: $rem starts, points: ${pts:-stock}"
  miss=0
  while :; do
    sleep 60
    out=$($SSH 'cat /proc/sys/kernel/random/boot_id; tail -1 ~/r160.progress' 2>/dev/null)
    if [ -z "$out" ]; then miss=$((miss+1)); [ $miss -eq 6 ] && echo "$LABEL: no answer for 6 min (watchdog did not reset?)"; continue; fi
    b=$(head -1 <<<"$out"); last=$(tail -1 <<<"$out")
    if [ "$b" != "$boot" ]; then
      until $SSH true 2>/dev/null; do sleep 20; done
      ok=$($SSH 'grep -c "end rc" ~/r160.progress')
      echo "$((ok+1)) 1 freeze" >> "$T"   # ok clean starts, then the start that froze
      echo "$LABEL: FREEZE after $ok clean starts in this leg; last: $last"
      break
    fi
    if grep -q "ALL DONE" <<<"$last"; then
      ok=$($SSH 'grep -c "end rc" ~/r160.progress'); echo "$ok 0 clean" >> "$T"
      echo "$LABEL: leg finished, $ok clean"; break
    fi
  done
done
f=$(awk '{f+=$2} END{print f+0}' "$T"); echo "$LABEL TOTAL: $(done_n) starts, $f freezes"
