# Kernel changes

> **Type: reference.** How things are and why; not a procedure.

Every change made to the Pyra's kernel, in one place: what each patch does, where it
lives, and which kernels carry it. The diagnosis behind each one is in the patch's own
commit message and in the document named against it. Config and runtime tunables are
in `kernel-notes.md`, not here.

The base is the Letux/Pyra **5.6.19** tree (`linux-5.6.19-pyradef`). Patches are
numbered in the order they were written, which is why the directories do not hold
contiguous runs. Two different patches are numbered 0007.

**As git branches.** `pc/pyra-kernel-tree.sh` builds `../linux-pyra-5.6.19`: `main` is the
stock source package, and each patch set below is one branch stacked on the last, in the
order the builds apply them. That is the form to review or send them in:

| Branch | On | Carries |
| --- | --- | --- |
| `pyra/fixes` | `main` | `patches/*.patch` (not `patches/userspace/`) |
| `pyra/opp` | `pyra/fixes` | 0007 (intermediate OPPs) |
| `pyra/m4-ipu` | `pyra/opp` | `experiments/m4-ipu` |
| `pyra/aess` | `pyra/m4-ipu` | `experiments/aess` |
| `pyra/device` | `pyra/aess` | 0034, `experiments/kbd-led` and `experiments/jack-detect`: the source of `5.6.19-m4-kbdled` |
| `pyra/overclock` | `pyra/opp` | 0008 |
| `pyra/c2-idle` | `pyra/fixes` | the other 0007 |
| `pyra/jack` | `pyra/fixes` | `experiments/jack-detect` alone |

`git log main..pyra/fixes` is the fix series; `git format-patch -s pyra/m4-ipu..pyra/aess`
makes the audio series ready to send. The tree is generated and its hashes are
reproducible: change a patch file here and rerun the script, never commit there.

---

## Which kernel carries what

Every variant is built by `pc/pyra-crossbuild.sh <target>` under its own release name,
so each one installs beside the others instead of replacing them.

`kernel-m4-kbdled` is the shipped kernel. The others are developer builds
(`building.md`, "Which kernel ships").

| Target | Release | Carries |
| --- | --- | --- |
| `kernel-debug` | `5.6.19-softlockup` | Stock source, plus a lockup detector in the config |
| `kernel-fix` | `5.6.19-fix` | `patches/` |
| `kernel-c2` | `5.6.19-c2` | `patches/` + `experiments/c2-idle` |
| `kernel-freq` | `5.6.19-freq` | `patches/` + 0007 (intermediate OPPs) |
| `kernel-oc` | `5.6.19-oc` | `kernel-freq` + 0008 (overclock OPPs) |
| `kernel-m4` | `5.6.19-m4` | `patches/` + 0007 (OPPs) + `experiments/m4-ipu` + `experiments/aess` |
| `kernel-m4demo` | `5.6.19-m4demo` | `patches/` + `experiments/m4-ipu` only. This is what the demo kit ships |
| `kernel-m4-uprobe` | `5.6.19-m4-uprobe` | `kernel-m4` + `UPROBE_EVENTS` |
| `kernel-m4-uprobe-kprobe` | `5.6.19-m4-uprobe-kprobe` | `kernel-m4-uprobe` + `PM_DEBUG`, `PM_ADVANCED_DEBUG` |
| `kernel-m4-kbdled` | `5.6.19-m4-kbdled` | **The shipped kernel.** `kernel-m4-uprobe-kprobe` + 0034 (GPU idle power) + `experiments/kbd-led` + `experiments/jack-detect`. From r4 also `M4_KBDLED_ASKED` (AF_ALG, UVC, task I/O accounting: `kernel-notes.md` §8; r3 lacks them). From r5 also 0055 (rumble), which is in `patches/` |
| `kernel-m4-kbdled-sched` | `5.6.19-m4-kbdled-sched` | The running `5.6.19-m4-kbdled` build (#10, 2026-10-29: same 48 patches, same config, `FW_LOADER_USER_HELPER_FALLBACK` still on) + `SCHEDSTATS` / `SCHED_INFO`, for `/proc/<pid>/task/<tid>/schedstat` (run-queue delay) when measuring games. Config checked against the device's `/boot/config-5.6.19-m4-kbdled`: only those two and the release name differ. Developer build; the undervolt module has its own build for it (`experiments/undervolt/README.md`) |
| `kernel-m4-kbdled-test` | `5.6.19-m4-kbdled-test` | `kernel-m4-kbdled` exactly, under its own release name, so a patch can be tried in a spare slot beside the shipped kernel. Developer build. Built 2026-11-24 with `M4_KBDLED_ASKED` and booted once (`kernel-notes.md` §8); built 2026-11-26 with 0055 (the r5 candidate) and booted once (`kernel-notes.md` §9) |
| `kernel-m4-kbdled-44k1` | `5.6.19-m4-kbdled-44k1` | `kernel-m4-kbdled` without 0029, so the AESS front ends offer 44.1 kHz again. Built 2026-11-28 to measure what the DSP does with a 44.1 kHz stream (it converts, coarsely: `audio.md`); not for everyday use. Developer build |
| `kernel-jack` | `5.6.19-jack` | Stock source + `experiments/jack-detect` only, for a clean A/B on the stock bookworm card |

**The device runs `5.6.19-m4-kbdled-sched`** since 2026-11-07, at the owner's request (boot entry l6,
the base and default: `m4-kbdled` plus schedstat, for measuring games). `5.6.19-m4-kbdled` stays installed
(l5 and l1) and is still the shipped kernel; `sudo pyra-boot-kernel.sh base l5 && sudo pyra-boot-kernel.sh
stock` goes back to it. `5.6.19-m4demo` was removed from `/boot` to make room (no boot entry used it;
`m4demo-kernel.tar.gz` reinstalls it). Before that, the device ran `5.6.19-m4-kbdled` l4
(`5.6.19-m4`) is the fallback. The undervolt module (below) is installed for m4-kbdled
only. The 0034 GPU fix is now built into m4-kbdled; on the device it still loads from
the separately built copy in `updates/` until that kernel is reinstalled. Reinstalled
2026-10-24 from the real build tree with 0037-0039; no `updates/` copy was left on the card.
Reinstalled 2026-10-28 with 0040-0042: booted clean, charger, display, undervolt, both
remoteprocs and the keyboard LED all present. Reinstalled again 2026-10-28 with 0043-0047
(l1 points back at it; previous `user.cfg` saved as `user.cfg.before-kbdled-0043`): no
`vbus init failed`, no new warning, and undervolt, lightdm, both remoteprocs, the keyboard
LED and REG03 `00` all present. That first boot waited about 120 s in the initramfs before
mounting root, with the SD card detected at 2 s. The old m4-kbdled did the same once
earlier that day (74 s); other boots mount root in 9-17 s. Not a kernel change: it
happens on `5.6.19-fix` too. See "Root mounts a minute or two late" in
`troubleshooting.md`. Reinstalled 2026-10-29 with 0048-0049, which fix that cause (shape
A): booted clean, settle no longer waits past the end of udev's queue.

---

## `patches/`: in every kernel except stock and debug

**0001 — omapdrm/dsi: bound the two RX FIFO drain loops.** Two loops in the DSI driver
spin with no limit and no timeout while waiting for the receive FIFO to empty. If the bit
never clears, X pins a core at 100%, cannot be killed, and only a reboot recovers. This
is the candidate fix for the display wedge during modesets. It caps both loops, so the
worst case is a failed modeset. *Candidate: it cannot be confirmed until the wedge stops
happening.* Report: `reports/kernel-omapdrm-dsi-unbounded-rx-drain.md`.

**0002 — omapdrm/dispc: say why the runtime PM put failed.** A bare `WARN_ON` threw
away the error code. It fired twice in 1587 test modesets. This only prints the value,
so the next occurrence says what went wrong. Diagnostic, no behaviour change.

**0003 — mmc: txs02612: do not register hosts the driver cannot serve.** The driver
registers two card hosts even when it has no MMC controller to multiplex, because the
check that should stop it reads `if (1 || ...)`. Their rescan workers hang from boot,
which stops suspend before it gets as far as freezing tasks and leaves the desktop
frozen. This makes the driver refuse to register. Fixes suspend.
Report: `reports/kernel-mmc-txs02612-phantom-hosts.md`.

**0004 — mfd: palmas: hold the interrupt across system suspend.** On resume the PMIC's
interrupt is re-enabled one phase before the i2c bus is usable. The handler can't read
or acknowledge it, so every resume logs hundreds to thousands of `Failed to read IRQ
status: -13`. This keeps the interrupt held until the bus is back. Fixes the interrupt
storm on resume. Report: `reports/kernel-mfd-palmas-resume-irq-storm.md`.

**0005 — input: as5013: restart the poll on resume.** The analogue nubs have no
interrupt line on the Pyra, so the 25 ms poll is the only thing that ever reads them.
Suspend cancels the poll and resume never restarts it, so the nubs die for good after the
first suspend. This restarts it. Report: `reports/kernel-input-as5013-poll-not-restarted.md`.

**0006 — input: tca8418: do not leave the chip asserting an edge-triggered line.** The
keyboard controller's interrupt is a level signal, but it is wired as edge-triggered.
A key pressed between emptying the FIFO and acknowledging the interrupt leaves the line
held low, so no further edge ever arrives and the keyboard goes silent with nothing in
the log. This keeps servicing the chip until it is quiet. Fixes the keyboard going dead.
Report: `reports/kernel-input-tca8418-lost-interrupt.md`.

**0033 — ARM: kprobes: avoid fortify_panic() when copying the optprobe template.** A
backport of upstream ARM 9019/1. With `KPROBES` and `FORTIFY_SOURCE` both on, placing a
kprobe panics, because `memcpy` thinks the 96-byte assembly template is a 4-byte `u32`.
This makes kprobes usable for profiling. Not our bug, and the fix is upstream's. See
`building.md`, patch 7.

**0040 — mmc: omap_hsmmc: fix the busy-timeout overflow on 32-bit.** A backport of
upstream `f64ea900e4bd`, found in jedi23's M4 kernel (see `m4-ipu.md`), which carried
it first. `busy_timeout * NSEC_PER_MSEC` is worked out in 32 bits, so a
busy timeout above 4294 ms wraps to a much smaller one. The controller then gives up on
a long erase or SANITIZE early. Measured on the Pyra on 2026-10-27, the SD card's erase
asks for 250 ms, so ordinary discards never reach the overflow. The eMMC's trim and
sanitize timeouts weren't measured. One limit remains, in mainline too:
`set_data_timeout()` only handles up to 2^32 controller cycles (about 86 s at 50 MHz).
Every value from 2^27 cycles (2.7 s) upward should get the maximum hardware timeout,
but past 2^32 its bit-31 loop picks the wrong one.

**0041 — drm/omap: dmm_tiler: fix the error code when probe fails.** A backport of
upstream `723ae803218d`, also found in jedi23's M4 kernel, which carried it first. If
the refill buffer can't be allocated, probe tears everything
down and still returns 0, the result of the `dma_set_coherent_mask()` call before it. The
TILER then looks bound while it is freed. This only matters when that allocation fails,
which has never been seen here.

**0042 — power: supply: bq2429x: only apply battery currents the device tree gives.**
jedi23's fix, published in his M4 kernel by 2026-10-21 and taken from there; the
REG03 analysis and testing are ours. This charger driver is letux-only. Two
`if (!of_property_read_u32(...));` tests
end in a stray semicolon, so the pre-charge and termination setters always run, using an
uninitialised local when the property is missing. The Pyra's battery node has neither
property, so every probe writes stack garbage into REG03. `bq2429x_init_registers()`
sets both fields to 128 mA later in the same probe, which hides the bug unless the probe
defers or fails in between.

**0040–0042 tested 2026-10-28** on the V5.3 unit, as `5.6.19-fix` booted once from l1. It
booted in about 135 s to the desktop with the display, HDMI connector and TILER in use, no
new `BUG:` or `WARNING:` (only the `omap_l3_noc` one every kernel prints). The charger
probed, REG03 read `00` (128 mA / 128 mA) and the battery reported Full. A kprobe trace of
`fstrim` showed the erase's 250 ms busy timeout passed through unchanged. In the built
code, `set_data_timeout()` now reads the timeout's high word, and the charger probe
branches on the property read instead of ignoring it. Not exercised: a busy timeout above
4294 ms (none occurs on this card), and the TILER allocation failure.

**0043–0047 — usb: dwc3: omap: five mainline fixes to the OTG port's glue driver.**
Backports of upstream `e17b02d49709`, `ac01df343e5a`, `2aa765a43817`, `533561a8aad5` and
`7d3934884bab`, in that order. jedi23's M4 kernel carries equivalents, which is how they
were found (see `m4-ipu.md`); these are the upstream commits, not his diff.

- **0043** sets the controller's VBUS-off and ID-float states at probe when no cable
  is present. Before, only the asserted states were ever written, so the controller
  started out with whatever state the bootloader left.
- **0044** only disables the VBUS regulator if it is on. On the Pyra that regulator is
  `otg_path`. `dwc3_omap_complete()` sets ID-float on every resume and disabled a
  regulator nobody had enabled, which is the `unbalanced disables for otg_path`
  warning in `troubleshooting.md`. 0043 adds the same disable at probe, so the two
  go together.
- **0045** removes the child devices when requesting the IRQ fails, instead of
  leaking them.
- **0046** and **0047** fetch the VBUS regulator as optional and return
  `-EPROBE_DEFER` without printing it. `otg_path` only exists from about 3 s into
  boot, so the driver defers twice and stock printed `vbus init failed` each time.
  `dev_err_probe()` is v5.9, so 0046 open-codes it (noted in the header).

**0043–0047 tested 2026-10-28** on the V5.3 unit, as `5.6.19-fix` booted once from l1,
against a baseline on `5.6.19-m4-kbdled` the same evening. At boot the two
`vbus init failed` lines are gone, `omap-dwc3` and `dwc3` still bind, and there is no new
warning (only `omap_l3_noc`). Two suspend-to-RAM cycles resumed with no
`unbalanced disables for otg_path`; the baseline printed it on its one cycle, from
`dwc3_omap_complete()`. The SGX IRQ 144 and DSI busy warnings are unchanged.
Device mode, on a second boot of the same kernel: with `g_serial` loaded, a phone and
then the PC each enumerated and configured the Pyra at high speed through the OTG port.
The PC bound it as `0525:a4a7` on `ttyACM0`, and text went both ways. Unplugging the
phone took the ID-float path that 0044 guards; the whole boot logged no dwc3 or
regulator warning. The OTG port is the **wide** USB 3.0 micro-B socket; the narrow
micro-USB beside it is the FTDI serial console and never reaches dwc3, which is why
the first attempt, through that port, saw nothing. A narrow plug in the wide socket is
enough for USB 2.0. Not exercised: host mode (the one path where `otg_path` is turned
on). It needs an adapter that grounds ID; with the micro-to-A adapter tried, a phone
took the host role itself, and a controller dongle got no power, extcon staying at
`USB-HOST=0` both times. On the vendor's stock kernel, forum users got partway:
a mouse worked through an OTG cable and anything bigger failed (TrashyMG,
https://pyra-handheld.com/boards/posts/1693342/), and xhci enumerated a
SuperSpeed root hub and then logged `Cannot enable` for a USB3 SSD (rosietastic,
2021, `5.6.19-daveiii-pyradef`, https://pyra-handheld.com/boards/posts/1693339/). Also not exercised: the IRQ failure path. Unloading `g_serial`
while the PC still had `ttyACM0` configured gave a `WARN_ON(cdev->config)` in
`__composite_unbind()`. That is the gadget core removing a configured gadget without a
disconnect first, which 0043-0047 do not touch; the same unload with nothing connected
was silent. It was not checked on the unpatched kernel.

**0048–0049 — fsnotify: send `IN_DELETE` after `d_delete()`.** Backports of mainline
`a37d9a17f099` ("fsnotify: invalidate dcache before IN_DELETE event") and its follow-up
`29044dae2e74` ("fsnotify: fix fsnotify hooks in pseudo filesystems"), both v5.17 and
`Cc: stable # v5.3+`. They are taken from the 5.4.y stable backports (`33a9ba52d5ea`,
`5463cfd83397`): 5.4's `fsnotify_link()` makes the same `fsnotify()` call as 5.6.19's,
which is what the upstream backporting note says the new `fsnotify_delete()` must match.

- **0048** sends the delete event from `d_delete_notify()`, after `d_delete()`, in
  `vfs_unlink()`, `vfs_rmdir()` and btrfs's subvolume delete. Before, a process woken by
  `IN_DELETE` on the unlinking task's CPU ran before `d_delete()` and still found the
  name. That is why `udevadm settle` sometimes slept through the end of udev's queue
  at boot (shape A in `troubleshooting.md`). Applies with line offsets only.
- **0049** does the same for the pseudo filesystems that delete their own dentries
  (configfs, devpts, nfsd's nfsdfs, sunrpc's rpc_pipefs): `d_drop()` first, then the
  hook. It also adds a missing `fsnotify_unlink()` to nfsdfs. 5.6.19's
  `nfsd_client_rmdir()` has no `dput()` there yet, so that hunk's context is adjusted
  (noted in the header). `simple_recursive_removal()` already notifies after
  `d_invalidate()` and needs nothing.

**0048–0049 tested 2026-10-29** on the V5.3 unit, built into `5.6.19-m4-kbdled` and
installed over it (the other targets get them at their next build). With
`experiments/initramfs-wait/inotify-delete-race.c`, 2000 deletions per case, every case
read 0 with the file still there, against 1956 and 1986 same-CPU, 3 and 12 cross-CPU
and 1137 unpinned on the unpatched `5.6.19-m4` the same morning. Five warm reboots with
`pyra-settle-nudge` moved out and `pyra-settle-trace` in: settle exited 1-2 ms after
the queue file's one deletion every time (root at 8.26 s on the one boot where it was
read, 6.58 s on the boot after the card was restored). On one of them (boot 3)
settle was woken on udevd's CPU and preempted it inside `fsnotify_add_event()`, the
sequence that left settle asleep twice on the stuck boot traced in `experiments/initramfs-wait/`. This time its lookup found
no file and it exited. No new warning at boot, nor after a pty was opened and closed (devpts, 0049). Not
exercised: the configfs, nfsd and rpc_pipefs paths that 0049 changes.

**0050 — input: tca8418: service the chip on resume.** The keyboard driver had no PM
callbacks. A key that changes state while the machine is asleep queues an event and
asserts the chip's pin, but the edge comes while the GPIO bank isn't latching it, so it is
never replayed and the keyboard is dead after the resume: 0006's stuck pin, reached
through suspend, where 0006's loop never runs. This services the chip in a resume
callback with the interrupt disabled, and sets the client data in probe for it.
Report: `reports/kernel-input-tca8418-lost-interrupt.md` (patch 2 of that series).

**0050 tested 2026-11-11** on the V5.3 unit, as `5.6.19-m4-kbdled-test` (`kernel-m4-kbdled`
under its own release name) booted once from l1: a key let go of while asleep left the
keyboard working 3 of 3, against dead on the shipped `5.6.19-m4-kbdled` (`verification-log.md`).
It ships from `kernel-5.6.19-r2` on; fix 19 pins r4. Checked again on r2 itself 2026-11-12: a key
held into a suspend and let go during it left the keyboard working.

**0051 — drm/etnaviv: set `cmdbuf->suballoc` only once the allocation succeeded.**
`etnaviv_cmdbuf_init()` stored the pool pointer before looking for space, and the submit
cleanup frees whatever a cmdbuf with that pointer holds. After a failed allocation it freed
granules at offset 0 of the pool, which belong to the GC320's ring buffer, so a later
submit could be given the same memory. Only the 10 s timeout reached it before 0052.

**0052 — drm/etnaviv: return from the cmdbuf space wait when a signal is pending.** With the
command buffer pool full (a hung GC320 never retires its buffers), the wait returns
`-ERESTARTSYS` at once when a signal is pending, and the code went back to `retry`. That is
a busy loop no signal can end, and an unkillable `Xorg` (`troubleshooting.md`, "A second
loop with the same symptoms"). 0052 returns the error. Mainline still has both bugs.

**0051-0052 built 2026-11-11** into `5.6.19-m4-kbdled-test` (with 0050) and booted from l1 on
the V5.3 unit. The desktop ran normally on it (the X driver submits GC320 work every frame).
The HDMI hotplug that faulted the GC320 once didn't fault it again in four tries, so the
fix itself isn't confirmed on hardware yet (`verification-log.md`).

**0053 — Input: gpio-keys: let userspace choose which buttons wake the system.** The wake
flag of each button was read from the device tree at probe, and only `power/wakeup`, which
switches every button on the device at once, could change anything afterwards. On the Pyra
all 14 game buttons wake it, the shoulder buttons included, so a shoulder button pressed
against a bag wakes it with the lid shut. 0053 adds `wakeup_keys` and `wakeup_switches`
beside `disabled_keys`, in the same keycode-list format. Writing a list makes exactly those
buttons wakeup sources; the device tree's set is where it starts, so nothing changes until
userspace writes. The masking of the other lines at suspend is left to the irqchip, which on
OMAP clears their bank wake bits (`IRQCHIP_MASK_ON_SUSPEND`). Mainline has no such control.
Use: `troubleshooting.md`, "Every game button wakes the machine".

**0053 tested 2026-11-12** on the V5.3 unit, as `5.6.19-m4-kbdled-test` booted once from l1:
the three devices' `wakeup_keys` read back their device tree sets, a code the device lacks
was refused and left the setting alone, and with the shoulder buttons taken out of the set
a shoulder press slept through to the 45 s RTC backstop twice while A woke it in 9 s. It ships
from `kernel-5.6.19-r3` (run 44223360396) on; fix 19 pins r4. r2 and earlier lack it.

**0054 — power: supply: bq2429x: don't clear the fault register from sysfs.** REG09, the
charger's fault register, latches a fault until it is read. The driver reads it from its
interrupt under `var_lock`, keeps it as `r9`, and acts on it. The `registers` sysfs file
read all eleven registers straight off the chip, without the lock, and threw REG09 away. A
read landing between a fault and the driver's own read cleared the latch, so the driver
never saw that fault and the kernel log never showed it. `pyra-chgwatch.sh` reads the file
once a second in its default mode. 0054 prints the driver's cached `r9` for reg 09 and holds
`var_lock` for the whole dump. The other ten registers are still read live (none of them
clear on read). Reg 09 shows `00` until the driver's first read, which comes at the first
charger interrupt (the probe doesn't read it when it has the interrupt). letux-current has
the same fault in its regmap version of the driver (`reports/letux-bq2429x-registers-clears-reg09.md`).

**0054 tested 2026-11-20** on the V5.3 unit, as `5.6.19-m4-kbdled-test` booted once from l1:
through a charger unplug and replug, `registers` reg 09 equalled the driver's last `r9=` on
all 118 one-second samples, `10` (UNPLUG) included (`verification-log.md`). It ships
from `kernel-5.6.19-r4` (run 45350444408) on; r3 and earlier lack it.

**0055 — Input: twl6040-vibra: drive only the motor the board has, from its start level.**
The Pyra has one vibration motor, on the TWL6040's right channel. The device tree gives the
left channel a motor resistance of 999999, meaning none. The stock driver enabled both channels,
and switching the motorless left driver on and off clicks in the speakers. It sent the weak
magnitude only to the left, so weak-only rumble moved nothing. It also scaled magnitude onto
codes 0-51, while this motor starts only at 25-32. 0055 treats a motor resistance of 100000 or
more as no motor, never enables that channel, and plays max(strong, weak) on the right. It maps
any nonzero magnitude onto `min_code`..`max_code`, module parameters in
`/sys/module/twl6040_vibra/parameters/` that can be changed at run time. The defaults are 32 and
56, and writes above 60 are refused. Code 64 trips the right driver's overcurrent detection
every time, while 62 never did with the battery at 3.84 V. The drive rises with battery
voltage, so 56 leaves room for a full battery. `max_code=0` gives back the stock cap, now
computed in 64 bits (the left channel's overflowed `int`). `min_code=0` gives back the stock
linear mapping. `enable=N` stops playing effects (it takes effect at the next effect change),
so a settings page can switch rumble off. pyra-settings 0.18's Rumble page sets `enable` and
`max_code` (Light 44, Medium 50, Strong 56, Max 60) through `/etc/modprobe.d/pyra-settings-rumble.conf`; prep's
fix 26 pins 0.18. Measurements: `verification-log.md`, "rumble in Ship of Harkinian", "patches/0055"
and "pyra-settings 0.18 Rumble page";
limits: `known-limitations.md` 2.10. It ships from
`kernel-5.6.19-r5` (r4 + 0055, nothing else; run 45958723755), which fix 19 pins; r4 and earlier lack it. Cross-built into `5.6.19-m4-kbdled-test` and booted once 2026-11-26 (`verification-log.md`,
"0055 built in, kernel r5 candidate"). A card that ran 0055 as a module in
`/lib/modules/5.6.19-m4-kbdled/updates/` must delete it and run `depmod -a 5.6.19-m4-kbdled` after
installing r5, or the old module keeps loading in place of the built-in one.

**`patches/proposed/vsys-max-4350000.patch` (draft, in no kernel).** It raises the charger's
vsys `regulator-max-microvolt` from 4200000 to 4350000 in `pyra-mainboard-common.dtsi`. The
driver then sets VREG to 4.192 V instead of 4.048 V (capped by the battery's 4.2 V). Every
part fitted on VSYS on a standard board is rated for 4.35 V (table in
`experiments/charging/README.md`, "Can VSYS take 4.35 V?"). The 4G modem is not: it switches
off at 4.25 V, which is why the DT says 4.2 V (same section), so the patch must not reach a 4G
board. `patches/proposed/` is outside the `patches/*.patch` glob, so neither
`pyra-crossbuild.sh` nor `pyra-kernel-tree.sh` applies it. To take it, the owner gives it the
next number in `patches/` and it gets one logged charge on a Pyra first. Owner, 2026-11-20:
keep 4.048 V. Release kernels don't carry it, and it stays a draft.

---

## `experiments/m4-ipu/`: in all m4 kernels, and the demo kit

The OMAP5's two Cortex-M4s and its DSP, made visible to Linux. Booted 2026-09-20; both M4s
run code. Full story in `m4-ipu.md`. The same four files are in
`dragonbox-pyra-build/kernel/patches/` and are identical to these.

**0009 — remoteproc/omap: backport the device tree driver from v5.9.** 5.6.19's
`omap_remoteproc.c` is the 2011 platform-data driver, which can't probe on a device-tree
SoC, so `CONFIG_OMAP_REMOTEPROC` built dead code. This replaces it wholesale with the v5.9
driver.

**0010 — ARM: dts: omap5: add the ipu and dsp nodes.** The SoC-level description of the two
remote processors, taken verbatim from v5.9. Left disabled.

**0011 — ARM: dts: pyra: enable the ipu and dsp.** Enables both on the Pyra V5.3 board with
upstream's reusable memory carveouts (8 MB DSP, 56 MB IPU), modelled on `omap5-uevm.dts`.
The pages go back to the allocator whenever the processor is stopped.

**0012 — iommu/omap: do not sleep while holding the iommu spinlocks.** Starting the IPU
produced two "scheduling while atomic" BUGs every time, because the attach path resumes a
device that sleeps in its reset while two spinlocks are held. This turns both locks into
mutexes, since every path that takes them can already sleep. Mainline has the same
locking, but not the sleep: v5.8 made the reset poll in `omap_prm.c` atomic, which is the
upstream fix for the same splat. So this is a 5.6 bug with a latent upstream remainder,
not a live upstream bug. jedi23's M4 kernel fixes the same splat the other way, with
atomic omap-prm polls, and comparing against it on 2026-10-27 is what corrected this
paragraph. `0012` itself (2026-09-20) predates his work.
Report: `reports/kernel-iommu-omap-sleep-under-spinlock.md`.

---

## `experiments/aess/`: in all m4 kernels except m4demo

Brings up the OMAP5's audio DSP (the AESS/ABE) between the CPU and the McPDM link to the
codec. Upstream left it dead. **Status 2026-09-24: it plays, and it is the audio path of
the m4 kernels.** Most of the code was recovered from the unbuilt `sound/soc/omap/`
rather than written new. Details in `experiments/aess/README.md` and `audio.md`. Reports
are indexed in `reports/letux-aess-INDEX.md`.

| # | What it does |
| --- | --- |
| 0013 | **Build the AESS DAI links.** The function that should create them was an empty stub, so the AESS component was never bound, its probe never ran, and every register access was silently dropped. One root cause behind several apparent bugs. |
| 0014 | **Load the firmware's own container format.** `omap_aess-adfw.bin` from linux-firmware was rejected as an invalid topology file. This parses the container it actually is. |
| 0015 | **Add the mixer controls.** The firmware boots with all 36 gains muted, and nothing in userspace could raise them. This adds the gains as ordinary ALSA controls. |
| 0016 | **McPDM: one DAI per path.** McPDM had one DAI that could express "headset" or "headset + speakers" but never "speakers" alone. This splits it so the ABE can drive DL1 and DL2 independently. |
| 0017 | **Run the AESS init sequence.** The memory and scheduler setup sat inside an `#if 0`, so closing any PCM hit a NULL map, oopsed and left the card wedged. Written from the first boot's failure. |
| 0018 | **The memory banks are 8 KiB, not 4.** Probe died in `memcpy` loading firmware parameters past a wrongly sized bank. |
| 0019 | **Add the DAPM graph.** The card came up but opening a PCM returned -EINVAL, because there was no routing path from a front end to a back end. This adds the playback graph. |
| 0020 | **dts: restore the AESS audio routes.** Routes the codec's downlink streams to the AESS back ends in the board device tree. |
| 0021 | **Convert the PCM ops to component callbacks.** They were commented out, so the platform supplied no period or buffer limits and every open failed hw_refine. |
| 0022 | **Open the McPDM back-end ports.** The stream ran and the DSP processed it, but nothing fed McPDM's FIFO, so it was silent. |
| 0023 | **Enable the McPDM back-end ports.** Port enable skipped McPDM with "handled by the McPDM driver", and no driver handled it. Without this the DSP's downlink tasks were never scheduled. |
| 0024 | **Keep a known-good reference path.** `legacy_link=1` adds the direct, DSP-bypassing McPDM link as a second PCM, so "the DSP is silent" can be told apart from "the codec or speakers are silent". |
| 0025 | **Start McPDM after the AESS port.** Follows TI's documented start order: AESS port, wait 250 µs, then the serial port. |
| 0026 | **Size the ping-pong buffer from the firmware.** The firmware cycles four buffers, not two, so real audio came out as pulsing noise. A steady sine hid it. |
| 0027 | **Stop McPDM from the trigger.** Playback ended in a burst of static, because McPDM kept sending stale FIFO contents until close. |
| 0028 | **Don't write uninitialised equaliser coefficients.** With the legacy firmware container, every equaliser was loaded from uninitialised stack memory. Now the firmware's own coefficients are left in place. |
| 0029 | **Don't advertise 44.1 kHz.** The DSP converts a 44.1 kHz stream onto its 48 kHz timebase at the right speed, but coarsely: sidebands every 108.3 Hz, the worst at -47 dB, where PulseAudio's `speex-float-1` leaves -68 dB (measured 2026-11-28; an earlier "8.8% fast" here was worked out from code and wrong). Native 44.1 kHz needs the whole ABE timebase changed, so this offers 48 kHz only and leaves resampling to userspace. |
| 0030 | **Pop every downlink slot for the ABE.** The DSP writes six samples per frame and McPDM popped four, which aliased everything around a 2.67 kHz carrier. |
| 0031 | **Never report the pointer going backwards.** For one read per buffer switch the position was a period behind. ALSA took that as a wrap, PulseAudio thought it underran and rewrote the ring, and resampled audio skipped back 128 to 384 ms like a scratched record. |
| 0032 | **Don't map DMEM into userspace.** DMEM keeps only 32-bit stores, so mmap'd writes of any other width lost samples (crackle, or silence through alsa-lib's rate plugin). This drops mmap and copies with 32-bit stores. |
| 0036 | **Keep OPP100 when no widget reports a level.** The speakers had never played through the DSP. Four times a second during playback the driver recalculated the firmware's OPP from DAPM widgets that this tree never fills in, got 0 from a shift by `fls(0) - 1`, and dropped the task network to OPP50, which runs the headset path but not the handsfree one. Built into `5.6.19-m4-kbdled` and installed 2026-10-20. |

---

## Smaller device-tree and driver changes

**0007 (`thermals-and-frequency/`) — ARM: dts: omap5: add the intermediate OPPs below
1.5 GHz.** Fills the 250 MHz gaps between the six stock CPU steps with five more, on the
same voltage curve, so ramps are finer and the thermal cap has more places to land. The
stock steps keep their voltages. *In `kernel-freq` and all m4 kernels, so it is on the
running kernel.* The directory's README still says nothing in it was ever booted; that
predates m4 picking up 0007.

**0008 (`thermals-and-frequency/`) — ARM: dts: omap5: add the OPPs above the part's
rating.** Raises the ceiling from 1.5 to 2 GHz on a 1.5 GHz-rated part, using voltages
from a third-party unit with a modified heatsink. *Only in `kernel-oc`. Never booted
here, deliberately.* The risk is to hardware, not just stability.

**0035 (`kbd-led/`) — ARM: dts: pyra v5.3: make the keyboard light an LED.** The keyboard
light was a second `pwm-backlight`, so desktop tools that pick "the" backlight drove the
keyboard instead of the panel. This declares it as `pyra::kbd_backlight`, which UPower and
systemd look for. *In `kernel-m4-kbdled`, the running kernel.* It moves the sysfs path,
so anything hard-coding `/sys/class/backlight/keyboard-backlight` breaks.
Report: `reports/pyra-kernel-kbd-backlight.md`.

**0037 (`jack-detect/`) — ARM: dts: pyra v5.2/v5.3: make the jack-detect line an input.**
The TS3A227E headset detector's interrupt, line 14 of the PCAL6524 expander, reaches the
kernel configured as an output, so its IRQ request fails with `-EIO` and the detector never
probes. A `gpio-hog` makes it an input before anything asks. On its own this changes
nothing audible: the sound card still takes its jack from the TWL6040, which is 0038's job
(`experiments/jack-detect/README.md`). *In `kernel-jack` and `kernel-m4-kbdled`.*

**0038 (`jack-detect/`) — ASoC: ti: omap-abe-twl6040: take the jack from the TS3A227E.**
An optional `ti,jack-detect` phandle on the card makes the TS3A227E an auxiliary
device; it creates the headset jack (with the four headset buttons) and reports into
it, and the TWL6040's always-"inserted" comparator is no longer asked. The V5.2 and
V5.3 board files set it. Boards without it are unchanged. Selects
`SND_SOC_TS3A227E`. *In `kernel-jack` and `kernel-m4-kbdled`.*

**0039 (`jack-detect/`) — ASoC: ts3a227e: clear pending events at probe and resume.**
A plug change during suspend raised the chip's interrupt line while its IRQ was off;
behind the edge-only expander the event was lost, the line stayed asserted, and every
later event was lost too, across warm reboots as well. Resume and probe now read the
event registers to release the line and report the jack as it is. A generic driver
bug, not Pyra-specific. *In `kernel-jack` and `kernel-m4-kbdled`.*

**0034 (`gpu-power/`) — pvrsgx: let the SGX power domain go off at idle.** The GPU driver
takes a runtime-PM reference at probe and only gives it back at remove, so the GPU never
powers down while the driver is loaded. That costs about 0.22 W at desktop idle. This
balances the reference and lets the power domain autosuspend after 100 ms. *Built into
`kernel-m4-kbdled`*, the running kernel. Before that it ran as a separately built module at
`/lib/modules/5.6.19-m4-kbdled/updates/`, installed 2026-09-26; a card that still has that
file loads it ahead of the built-in one, so delete it and run `depmod -a 5.6.19-m4-kbdled`
after installing a rebuilt m4-kbdled. Kept in `experiments/gpu-power/` rather than
`patches/` because it has not had a long soak in ordinary use.
Report: `reports/kernel-pvrsrvkm-runtime-pm-reference.md`.

**`undervolt/pyra_undervolt.ko` — out-of-tree module, not a patch.** Changes one CPU
operating point's voltage at runtime. The 750 MHz point runs at 870 mV (stock 950),
saving 0.16 W with no change in frame output. Applied at boot by `device/pyra-undervolt`
since 2026-09-29. It refuses to act on any kernel but `5.6.19-m4-kbdled`, so booting l4
undoes it.

---

## Tried and rejected

**0007 (`c2-idle/`) — ARM: OMAP5: enable the C2 retention idle state.** The Letux tree
`#if 0`s out OMAP5's deeper CPU idle state, which mainline keeps, and upstream measured
it saving about 0.8 W on the uEVM. Restoring it **hung the machine** 48 and 74 seconds
after boot, with no log output. Built only as `kernel-c2`. Kept with its result in
`experiments/c2-idle/RESULT.md` so nobody repeats it.

---

## Not kernel changes, but kept beside them

These live in the same experiment directories and are easy to mistake for kernel
patches:

- `kms-plane/armsoc-0001-leavevt-drop-drm-master.patch`: the X armsoc display driver, not the kernel.
- `gpu-tools/apitrace-pyra-waitnative.patch`: apitrace's `eglretrace`.
