# Undervolting the CPU operating points

**Status 2026-12-02: stock by default (owner).** No measured voltage is shipped: every chip differs, and
the numbers below are one unit's. `device/pyra-undervolt-find` tests the owner's own Pyra and changes
nothing unless the owner then runs `keep`. The 2026-09-28 stepping and the 870 mV default it set (applied
from boot 2026-09-29 to 2026-12-02) are history below.

**How it is applied.** `device/pyra-undervolt` (in `/usr/local/sbin`) sets nothing by default: with no kept
result and no `POINTS`, `apply` says "stock voltages" and does not even load the module. A kept result
(`pyra-undervolt-find keep`, in `/var/lib/pyra-undervolt/found`, for the kernel it was found on) and any
`POINTS` set by hand in `/etc/default/pyra-undervolt` (`kHz:uV` or `kHz:fused`) are applied at boot by the
unit, before `pyra-governor-tune`. It loads the module from `/usr/local/lib/pyra-undervolt/` and does nothing
on a kernel the module was not built for. Changes on the fly: `sudo pyra-undervolt set 750000 880000`;
`sudo pyra-undervolt off` puts every point back until the next boot; `sudo pyra-undervolt-find forget` for
good. `build-module.sh` copies a new build to `device/lib/`, and `pyra-install-helpers.sh` installs it.
**If a Pyra with a kept result crashes or computes wrong, suspect it first.** The 2026-09-26 mechanism check
is below the results.

**Other kernels.** `PYRA_KERNEL_SUFFIX=m4-kbdled-sched ./build-module.sh` builds the module for that developer kernel in the build tree (the default kernel's module here is left alone) and copies it to `device/lib/5.6.19-m4-kbdled-sched/`; `pyra-install-helpers.sh` installs it to `/usr/local/lib/pyra-undervolt/<release>/`, which `pyra-undervolt` takes first when it matches `uname -r`. So the finder and a kept result work on that kernel too.

## 2026-09-28: the 750 MHz point (SoH's shipped clock, Shipwright report 11 §11.14)

**Stepping** (`stepping/`, logs in `stepping/results-2026-09-28/`), 5.6.19-m4-kbdled, on the charger,
from the table's 950 mV in 10 mV steps. Each step: `stress-ng --cpu 2 --cpu-method all --verify` for
180 s (die ~62-70 °C), then SoH's frozen Market fixture pinned at 750 MHz in `RenderThread` 2, with
`SOH_BENCH_DUMP`.

| mV | stress-ng | Market frames |
| --- | --- | --- |
| 950 (3 runs) | pass | reference |
| 940, 930 | pass | pass (masked, across processes; see below) |
| 920 … 850 | pass | pass: 6 segments in one process, 12 frames, 0 pixels apart |

- **Nothing failed down to 850 mV, where the module stops** (it refuses more than 100 mV below the
  device tree). The chip's edge is somewhere below that and unknown.
- **The frame check has to be in-process.** Two stock runs differ in ~6,000 pixels, all in the
  dancing NPCs: the fixture freezes after a settle counted in rendered frames, so the dance phase
  depends on the frame rate. The first check (mask the pixels where the two stock runs differ)
  stopped 920 mV on 7 pixels of a fern uncovered by a new pose. Each step from 920 on instead runs
  six segments of one process (`bench.sh ab` of a no-op CVar against itself) and requires every
  segment to draw the same frozen frame: a stock control passed, 0 pixels.
- stress-ng from Debian links EGL and dies on the DDK's `libEGL` (`undefined symbol:
  eglCreatePlatformWindowSurface`); `LD_PRELOAD=/usr/lib/arm-linux-gnueabihf/libEGL.so.1` fixes it.
- The per-step screen is ~5 minutes: enough to find a hard edge, not a stability proof. 870 mV is
  30 mV above the last step tested and so at least 30 mV above any failure.

**Watts** (`../power-budget/thermcost.sh undervolt`, on battery, one game process at 30/750 in mode
2, the voltage switched live): 950 against 870 mV.

| | 950 mV | 870 mV | Δ |
| --- | --- | --- | --- |
| ABBA, 4 blocks each | 4.174 W | 4.015 W | **−0.159 W (t −18.7)** |
| 10-min holds (950, 870, 950 again) | 4.212, 4.144 W | 4.024 W | −0.154 W against their mean |
| CPU die, holds | 63.0, 63.8 °C | 61.9 °C | **−1.5 °C** (gpu −1.2, core −1.1) |
| frames lost, holds | 0.71%, 0.57% | 0.68% | none |

The stock holds drifted +0.8 °C over the run, so the temperature is ±0.4 °C. 0.16 W is ~3.8% of the
game's total and ~11% of what it costs above the desktop (1.4 W). Against the owner's 30/1000 of
09-28 (4.51 W, 67.6 °C, a separate run) 30/750 with the GL thread and 870 mV reads −0.49 W and −5.7 °C
(hold against hold; different runs, so ± the run-to-run drift).

**Soak, 2026-09-29 (device clock), as shipped** (the boot service's 870 mV, pinned at 750 MHz through
`pyra-cpu-pin`, on the charger): `stress-ng --cpu 2 --cpu-method all --vm 1 --vm-bytes 256M --vm-method all
--verify -t 60m`: **passed, 0 failures** (cpu 747,585 bogo ops, vm 18.8 M); the rail read 870000 µV at every
30 s sample, die 47-62 °C. The kernel log had four `DSI error: VC(n) busy` lines at 05:01, a known display
message (`docs/troubleshooting.md`) seen 20 times in the previous boot, before the unit existed.

**Real play, 2026-09-29, as shipped** (Shipwright report 08 §8.50): the owner playing SoH at 30/750 with the GL
thread, ~20 min over 8 scenes, die 48-65 °C. No crash, hang or kernel fault; the rail read 870 mV at every
10 s sample; the owner saw nothing wrong. 870 mV stays. Frames over 40 ms ran higher than the 950 mV sessions
of 09-28 (the Market 2.55% against 0.84-0.99%), which one session cannot pin on the voltage.

**870 against 950 mV in one game process, in play** (Shipwright report 08 §8.51, `docs/pyra/tools/voltflip.sh`):
the point flipped every 30 s for ~24 min, the owner playing without knowing which was on. No difference: frames
over 40 ms −0.13 points (t −0.64, MDE 0.41, 42 block pairs), main-thread CPU t 0.69. The earlier session's high
Market was the play. Note: a live `pyra-undervolt set` stalls a running game for about a second (governor change,
~0.2 s at the next clock up); the boot service sets the point once, so shipped play never sees it.


Checked on the device:
- `smps123` follows the table exactly at 250/500/625/750/875/1000/1250 MHz (pinned,
  read back from the regulator). The voltage really does scale with the clock.
- `set 625000 890000`: the rail reads 890000 uV at 625 MHz. After `restore`, 625 MHz
  reads 900000 uV again, the module is unloaded and the governor is back on ondemand.
- Each refusal fired with its own message: the running point, 945 mV (off the grid),
  960 mV at 750 (above the device tree), 840 mV at 750 (more than 100 mV below it),
  and 1250 MHz (above the limit).
- 890 mV at 625 MHz ran for about a second at the desktop: that says nothing about
  stability.

## The chip's own fused voltages and body bias (read 2026-11-30)

TI fuses a per-chip minimum voltage (AVS class 0) for some points into the control module. U-Boot reads
these (`OMAP5_ES2_PROD_*_VMIN` in its `arch-omap5/clock.h`; the low 16 bits are millivolts). One V5.3
unit, OMAP5432 ES2.0 (`ID_CODE` 0x1B99802F), read with `sudo busybox devmem <addr> 32`:

| fuse | address | value | mV | table here |
|---|---|---|---|---|
| MPU 1000 MHz | 0x4a0021c4 | 0x03E00400 | **1024** | 1050 |
| MPU 1500 MHz | 0x4a0021c8 | 0x038004C0 | **1216** | 1250 |
| MM nominal | 0x4a0021a4 | 0x03F00403 | 1027 | (smps45 reads 1030) |
| MM overdrive | 0x4a0021a8 | 0x03E00407 | 1031 | – |
| CORE nominal | 0x4a0021d8 | 0x000003E1 | 993 | (smps8 reads 1000) |

- **Only 1000 and 1500 MHz have a fuse.** Every other CPU point is a table value with nothing per-chip behind it.
- **U-Boot applies the fuses to CORE and MM, and Linux leaves those rails alone,** so both already run
  at this chip's fused voltage rounded up to the 10 mV grid. Linux replaces the MPU voltage with the
  device-tree table, which sits 26-34 mV above the fuses.
- **The fused values are about 100 mV above the measured floors** (Askarus's 1000/920 and 1500/1130 below).
  They are TI's per-chip guarantee across temperature and ageing, not the edge.
- **Body bias is left in forward bias (FBB) at every MPU clock.** `ti_abb` fails to probe for both rails
  (`can't request region`: the `prm` node at 0x4ae07c00 already claims the range). The registers read as
  U-Boot left them: `PRM_ABBLDO_MPU_SETUP` 0x3F05 (FBB selected, enabled) and `_CTRL` 0x11 (FBB active).
  Both fuses set the FBB bit (0x02000000), so FBB is what TI fused against. FBB makes the transistors
  faster and leakier, so every floor measured here holds only with FBB on. A kernel that fixes the ABB
  probe (bypass at low clocks) would need its floors measured again.
- **`devmem2` reads every address as 0 on this card,** chip ID included. Use `busybox devmem`.

**Applied, 2026-11-30 (R146 step 1).** The module reads both fuses at load (`parameters/fused`, rounded up to
the grid: 1030 and 1220 mV here) and allows 1500 MHz down to its fuse and no further. `pyra-undervolt set KHZ
fused`, or `KHZ:fused` in `POINTS`, applies one. On the release card (kernel r5, CI-signed, so the module loads
with a taint warning): 1210 mV at 1500 and any change at 1250 were refused; `smps123` read 1030000 at 1000 MHz
and 1220000 at 1500, every other clock unchanged. `stress-ng --cpu 2 --cpu-method all --verify`, 180 s each,
**0 failures at 1500 MHz** (pyra-thermal bounced it 1500/1250, die 60-79 °C) **and at 1000 MHz** (65-69 °C).
`POINTS` held both fused points from 2026-11-30; since 2026-12-01 it is empty in `device/pyra-undervolt`
(stock by default, above), and a card has no `/etc/default/pyra-undervolt` unless its owner writes one.

**Watts, 2026-11-30** (`fused/fusedwatts.sh`, analysed by `fused/fusedwatts.py`; on battery, both arms switched
live, ABBA x2, stress-ng --verify running throughout: **0 failures in 22 + 18 min**, no kernel fault):

| phase | fused against stock | steps | die |
|---|---|---|---|
| 1000 MHz pinned, 2 cores, 150 s blocks | **−0.078 W** (block means −0.084) | −0.071 −0.086 −0.100 −0.056, t −8.3 | −2 °C |
| 1500 MHz pinned, 1 core, 120 s blocks | no result (−0.036 block means, steps +0.001) | sd 0.085 | same |

1500 MHz cannot be measured this way: even one loaded core spends only 49-78% of each block at 1500 (the
thermal daemon caps it to 1250 at a die of ~74 °C), and the share drifts upward through the run whatever the arm.
From V² the fused point is worth ~5% of the CPU's switching power at 1500, under the noise here.

## The floor finder (`device/pyra-undervolt-find`, R146 step 2, 2026-11-30)

`sudo pyra-undervolt-find run [MHZ...]` (default 750 1000; MHz or kHz) steps each point at or below 1000 MHz down
from the table in 10 mV steps to the module's floor, **and never below the chip's fused voltage** where the
point has one (`parameters/fused`; 1000 MHz, 1030 mV here; since R163, 2026-12-18, for the reason at the end of
this section). Each step: pinned, `stress-ng --cpu 2 --cpu-method all
--verify` for `STEP_S` (120 s), then `HOP_S` (60 s) more with the clock hopping to the neighbours every second.
A step fails on a stress-ng error, a new oops line in the kernel log, or a crash; it is not counted if the
thermal cap kept the clock off the point more than 10% of the time. The last clean step plus `MARGIN`
(30 mV), or the fuse itself when the steps reach it clean, is soaked for `SOAK_S` (20 min, a hop every 30 s), 10 mV higher after each failed soak. The soaked
voltages go to `/var/lib/pyra-undervolt/found` with the kernel release; `pyra-undervolt apply` lays them over
`POINTS` on that kernel only (another kernel, e.g. one where `ti_abb` probes and body bias changes, starts
over). A run itself changes nothing for good: at the end every point is back where it was and the result waits in
`/var/lib/pyra-undervolt/candidate`; `keep` makes it the kept result (and enables the unit), `discard` drops
it. `status` lists every step, the result and what is kept; `forget [MHZ...]` drops tests and kept points. On a terminal the output is a section per clock with one line per step, a countdown for the running step and a summary table; without one (systemd-run) the same lines, plain.
Started from a terminal, `run` explains the risk and asks first; without one it needs `-y`.

**Crashes.** For the run it sets `kernel.panic=10`, `panic_on_oops=1`, `softlockup_panic=1` and feeds
`/dev/watchdog` (the OMAP watchdog, 60 s, `WATCHDOG_NOWAYOUT` off so a magic close disarms it). Before each
step it writes the step and the boot id to `find-mark` and syncs. Nothing touches the boot configuration until
a point's soak passes, so the reboot comes up on `POINTS`; the next `run` sees a mark from another boot,
records that step as a crash, and goes on. A hangup or Ctrl-C restores the governor, the sysctls and the
point, and disarms the watchdog. Run it under `systemd-run` (or on the console), not a bare ssh session.

**Checked on the release card (5.6.19-m4-kbdled-sched, on the charger):**
- The watchdog resets the board: one write to `/dev/watchdog` without a feed, reset after ~63 s, back in 30.
- A short run at 750 MHz (`STEP_S=20 HOP_S=8 SOAK_S=40`): 950 to 850 mV all clean (the floor), soak at
  880 clean, `found` written, `pyra-undervolt status` showed it; governor, sysctls and watchdog restored.
- A real crash: `echo c > /proc/sysrq-trigger` in the middle of the 940 mV step. The kernel panicked and
  rebooted by itself; the boot came up at the configured 870 mV; the next `run` recorded "750000 940000 step
  crash" and, with no room for the margin under the table, left the point at 950.

**The full run (default lengths, on the charger, 2026-11-30/12-01, about 2 h 10 min):**

| point | steps (120 s pinned + 60 s hopping) | soak, 20 min | result | table | fused |
|---|---|---|---|---|---|
| 750 MHz | 950 to 850 mV, all clean (the floor), die 61-67 °C | 880 mV clean | **880 mV** | 950 | – |
| 1000 MHz | 1050 to 950 mV, all clean (the floor), die 66-77 °C | 980 mV clean | **980 mV** | 1050 | 1030 |

No crash, oops or thermal-cap step. `found` holds `750000:880000 1000000:980000`; after a reboot the unit
applied both over `POINTS` (1500 MHz stays at its fuse). The first soak at 880 mV read as a failure because
stress-ng had a fixed `-t` that the soak's hops outran; stress-ng now runs until the finder stops it
(01c1c9e). The first reboot also exposed a race in `pyra-undervolt`: ondemand moved onto 1000 MHz between
the check and the write (EBUSY, the unit failed); a refused direct write now falls back to the pinned way.

**The low points (on the charger, 2026-12-01, about 2 h 45 min plus one crash):**

| point | steps | soak, 20 min | result | table |
|---|---|---|---|---|
| 250 MHz | 750 to 650 mV, all clean (the floor) | 680 mV clean | **680 mV** | 750 |
| 375 MHz | 790 to 730 clean; **720 mV hung** (no oops, nothing logged; the watchdog reset it ~85 s into the step) | 760 mV clean | **760 mV** | 800 |
| 500 MHz | 850 to 750 mV, all clean (the floor) | 780 mV clean | **780 mV** | 850 |

The first real edge on this chip, and the crash path end to end: the reboot came up on the boot points, the
next `run` recorded "375000 720000 step crash" and soaked 760. The edge depends on the clock, not on a voltage
floor of the SRAMs: 250 MHz ran at 650 mV where 375 MHz hung at 720. 375 MHz is the clock the desktop sits on
most (60% of an idle boot's time, 250 MHz 28%, 500 MHz 8%: `cpufreq/stats/time_in_state`).

**What the low points save at idle** (`idle/idlewatts.sh`, on battery, 2026-12-02, idle desktop, panel on at
brightness 10, ondemand; arm A = 250/375/500 MHz at 680/760/780 mV, B = the table, switched live, (ABBA) x4 in
180 s blocks): **−0.013 W** on block means (A 2.635, B 2.648 W, 0.5% of the total), switch steps −0.014 W
(sd 0.021, t −1.9, 8 switches). The clock mix held at 250/375/500 = 92% in every block (`time_in_state`, in
`idle/run.log`). So the gain is a few tens of mW at most and not cleanly above the noise. A first run
(`idle/*-v1*`) is void: its sampler forked ~11 processes a second, which kept ondemand off the idle clocks
(its `khz` column showed 0% at 250/375).

**What the finder's 1000 MHz point saves under load** (`found/foundwatts.sh`, on battery, 2026-12-02, 1000 MHz
pinned, `stress-ng --cpu 2 --verify`, arm A = 980 mV, B = the fuse's 1030, (ABBA) x3 in 150 s blocks): **−0.209 W**
on the switch steps (−0.223 … −0.192, sd 0.014, **t −37.5**), −0.229 W on block means (A 4.350, B 4.579 W, 5% of
the total); the die ran ~2.5-3 °C cooler in each A block than the B blocks either side; 32 min of stress, 0
failures, no kernel fault. With the fuse's −0.078 W against the table (above), 980 mV is about −0.29 W against
the device tree's 1050 at full load.

**375 MHz dropped (owner, 2026-12-02).** The idle desktop's main clock, the only point with a crash 40 mV
under its result, and worth ~0.01 W: `pyra-undervolt-find forget 375000` puts it back to the table (800 mV).
`found` is now `250000:680000 500000:780000 750000:880000 1000000:980000`.

**What it can find here.** 750 and 1000 MHz (and 250 and 500) are clean to the module's floor (100 mV under the device tree), so
on this chip the finder returns floor + margin, not the edge: 880 mV at 750 MHz (10 mV over the hand-picked
870) and 980 mV at 1000 MHz, 50 mV under TI's fuse. Finding the true edge would need the floor relaxed in
the module; the gain below it is a few tens of mW, against more crashes on the card, so it stays.

**But the kept points froze the card under a browser load** (development log R151, R160, 2026-12-16). Repeated
Falkon starts at the four kept points hung the card twice, both times within the first three starts, with nothing
on the serial console. The next 12 starts at the same points passed, and so did splits of the points
(`docs/troubleshooting.md`, the kept-undervolt section; `docs/verification-log.md`, 2026-12-16). The stress-ng
soak never failed at any of these points, all the way down to the module's floor. So a clean finder run doesn't
prove a point holds under a mixed load. A phase that could catch this (idle-to-burst on one core, the
clock ramping from the lowest point) isn't written yet, because nothing shows which part of the browser
load triggers the hang.

**The point is 1000 MHz at 980 mV** (development log R162, 2026-12-17). With 1000 MHz at its fused 1030 mV and
the other three kept, 120 Falkon starts passed without a freeze (`docs/verification-log.md`). So on this unit
the finder's 1000 MHz result, the only one under a fuse, is the one the browser load breaks; the stress-ng
soak can't see the fuse's margin there.

**So the finder stops at the fuse** (R163, 2026-12-18). A step below a point's fuse is never tried; a point
clean down to its fuse is soaked at the fuse, without the margin (TI's per-chip value already has one).
Results from an older finder under a fuse are not used: `run` skips the point and says to `forget` it,
`keep` leaves it out of what it keeps, and `status` warns about a kept one. Checked on the release card
(5.6.19-m4-kbdled-sched, on the charger, `STEP_S=20 HOP_S=8 SOAK_S=40`, under `systemd-run`, from empty
results): `run 1000` tested 1050, 1040 and 1030 mV (all clean, die 56-60 °C), soaked 1030 (clean, 62 °C) and
proposed `1000000:1030000`; governor and `kernel.panic` restored; `discard`. With the earlier results in place,
`run 1000` refused their 980 mV and `status` warned about the kept 980.

## Other units, from the forum (2024)

Not measured here; claims from Askarus's 2024 runs on the vendor OS, worth
reading before anyone extends the undervolt to more points.

- **Floors across 10 units, each OPP enabled alone:** 250 MHz 670 mV, 500/770,
  750/810, 1000/920, 1250/1010, 1500/1130 mV, against their table's
  750/850/950/1050/1100/1250 (https://pyra-handheld.com/boards/posts/1719761/,
  https://pyra-handheld.com/boards/posts/1719816/). Their 810 mV at 750 MHz is
  independent evidence for the margin under this unit's 870 mV.
- **Points that hold alone fail together.** Minimums found with one OPP
  enabled "fell apart once I tested multiple frequencies together": 250 MHz
  booted at 0.69 V alone but needed 0.75 V with other OPPs present, and one
  unit of 36 was clearly weaker (https://pyra-handheld.com/boards/posts/1719736/,
  https://pyra-handheld.com/boards/posts/1719745/). hns put it down to the
  order of clock and voltage changes when stepping up from a slow clock
  (https://pyra-handheld.com/boards/posts/1719766/). So a soak for a new point
  needs the governor moving between OPPs, not only a pin; the single-point
  stepping above would not catch this.
- The Palmas SMPS step in 10 mV (some 20 mV), the LDOs in 50 mV (hns, same
  thread), which agrees with the 10 mV grid here.
- Below 40 MHz the display corrupts; 1.9 GHz froze; 1.8 GHz at 1300 mV was
  usable with a temperature curve.

## Why

The CPU's voltage comes from `operating-points` on `cpu0` (patch 0007's table,
`experiments/thermals-and-frequency/`). Those are device-tree values, not voltages
calibrated for this chip. The 625 and 875 MHz points are another owner's
interpolation. Switching power goes with V², so every 10 mV at 0.90 V is ~2% of
the CPU's switching power, and leakage falls as well. SoH ships at 20 fps and
625 MHz (Shipwright report 08 §8.45), so 625 MHz / 0.900 V is the first point to try.

Only the CPU rail (`smps123`) is touched. Leave the GPU/multimedia rail and the
core rail alone.

## What is here

| file | runs on | what |
|---|---|---|
| `pyra_undervolt.c`, `Kbuild` | – | module: rewrites one point's voltage in the live OPP table |
| `build-module.sh` | PC | builds and signs `pyra_undervolt.ko` against `src-m4-kbdled` (docker, out of tree) |
| `undervolt.sh` | device | `load`, `table`, `set <kHz> <uV>`, `restore` |

**How the module works.** 5.6 has `dev_pm_opp_adjust_voltage()` but does not
export it. The module finds it with `kallsyms_lookup_name()`, which 5.6 still
exports. The other route, `dev_pm_opp_remove()` + `dev_pm_opp_add()`, is wrong
on this kernel for a point from the device tree: remove drops an OPP-table
reference that only add takes. The OPP table is shared by both cores
(cpufreq-dt calls `dev_pm_opp_set_sharing_cpus` for a v1 table), so one change
covers both.

**What it refuses:**
- points above 1000 MHz, except down to the chip's fuse where it has one (1500 MHz; see below);
- any voltage above the device tree's, or more than 100 mV below it;
- voltages off the Palmas SMPS's 10 mV grid (510 mV + n × 10 mV). The OPP core
  checks the grid when it adds a point, but not when it adjusts one.
- changing the point the CPU is running on. The OPP core applies a voltage only
  on a transition to that point, so `undervolt.sh set` pins one step above,
  changes the point, and pins back onto it.

Unloading the module (`undervolt.sh restore`) or rebooting puts every point back.

**Readback:** `omapconf` reads every rail as 0.000 V. The regulator's sysfs
`microvolts` asks the Palmas driver for its voltage register, so it shows the
voltage the PMIC was told to produce, not a measurement. It still confirms that
the change reached the PMIC.

## Procedure

1. `undervolt.sh load`; pin a few clocks; confirm `smps123` follows the table.
2. At 625 MHz, step down 10 mV at a time from 0.900 V. At each step:
   - a CPU stress test that checks its own results, on both cores
     (`stress-ng --cpu 2 --cpu-method all --verify`), cold and hot-soaked;
   - SoH's frozen Market fixture with `SOH_BENCH_DUMP`: the frames must be
     pixel-identical to a dump taken at 0.900 V.
3. At the first failure, stop. Take the last clean step and add 20-30 mV of
   margin. Failures from too little voltage are wrong results, not clean crashes.
4. `thermcost` ABBA at 20 fps / 625 MHz: stock voltage against the chosen one.

**Risk.** A voltage below this chip's need gives silent miscomputation and then
a crash. It cannot damage the silicon (only too much voltage does), but a crash
during a card write can corrupt the filesystem. Keep card writes to a minimum
while stepping, and `sync` before each step.
