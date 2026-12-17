# Browser benchmark: Falkon against Firefox ESR

The scripts behind `docs/browsers.md`, "Falkon" (2026-12-16, development log R151). They run on the
card, in the logged-in MATE session's display, over ssh. Results: `verification-log.md`, 2026-12-16.

- `bmeasure.py LABEL NAMEPAT URL -- CMD...` starts one browser on URL and polls `/proc` every 0.25 s
  for 90 s. Its process tree is the launched PID's descendants plus any process whose name matches
  NAMEPAT. It prints the window time, the settle time (under 10% of one core for 3 s), the tree's CPU
  between 60 and 90 s, PSS and RSS from `smaps_rollup` at 90 s and the `MemAvailable` drop. Then it
  saves `xwd -root` to `/tmp/r151/LABEL.xwd`, the browser's output to `LABEL.log`, and kills the tree.
- `brun.sh` is the batch: it fetches the page with `wget -p -k -E` for the local copy, then runs
  Falkon and Firefox ESR cold (caches dropped, profiles moved aside), warm twice and on the local
  copy, and plain `falkon` last as the crashing control. Start it detached
  (`setsid nohup bash ~/brun.sh > ~/run.out 2>&1 < /dev/null &`), so an ssh drop doesn't leave the
  profiles moved aside.
- `freeze-loop.sh [N]` (development log R160) runs N warm Falkon starts (default 12) under whatever
  undervolt points are set. It feeds the SoC watchdog the way `pyra-undervolt-find` does, so a
  hard hang reboots by itself in about 70 s. It sets `softlockup_panic=1 panic=10` for the run,
  and syncs a line per step to `~/r160.progress`, so after a freeze the last line shows the run
  it died in. It waits for the display first: after a reboot the session takes a while to come
  up, and until then `bmeasure.py` fails in seconds.
  The watchdog reset is proven (R161): a freeze came back by itself, SPL printing `watchdog reset`.
  A killed loop leaves the Falkon profile moved aside as `*.r160-<stamp>`.
- `freeze-series.sh LABEL TOTAL [KHZ UV ...]` (development log R161) drives `freeze-loop.sh` from the
  PC until TOTAL starts are done under one setting: after each watchdog reboot it puts the profile
  back, reapplies the `pyra-undervolt set` pairs (a reboot brings the kept points back) and starts a
  leg with the remaining count. Needs `PYRA_HOST`; keeps a per-leg tally in `LABEL.tally`.
- `wtrace.sh NAME` starts Falkon with empty XDG directories under `/tmp/r151` and logs each new
  X window with its time for 20 s.

Two traps found while measuring:

- **Qt maps a 3x3 "Qt Selection Owner" window within a second**, before Falkon has drawn
  anything, and even when it then segfaults. `bmeasure.py` takes the first new window, so its
  Falkon window times (0.3-2.4 s) are wrong; `wtrace.sh`'s window manager frame is the real one.
  Firefox maps nothing early, and its times agree with R98's `xdotool --onlyvisible` method.
- **Falkon reopens the previous session's tabs after SIGTERM**, so a warm run after a killed one
  has two or more tabs. Delete `session.dat*` in its profile between runs.
