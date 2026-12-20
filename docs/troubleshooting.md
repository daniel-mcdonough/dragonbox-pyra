# Troubleshooting

> **Type: instructions.** Steps to follow.

**Quarter-second of LED, then nothing.** You tapped instead of holding. See
step 5. This is by far the most likely "it doesn't boot".

**USB is dead after a warm reboot, and the unit is off the network.** Fix 5 is
not in effect. Check it:

    systemctl status pyra-usb3503-rescue
    journalctl -b -u pyra-usb3503-rescue

A working rescue logs `hub absent from the USB bus, re-resetting` and then `hub
enumerated after 1 s`. If the unit is missing entirely, the prep script never
ran fix 5 — most likely it was run from a copy of the script with its two
payload files left behind, which now aborts rather than half-applying. See fix
5 in `fixes.md` for the diagnosis and the manual rebind. A power cycle with
the machine left off for a few minutes avoids the problem and is the way
back in if you are locked out; forum users saw a quick off/on fail the same
way (fix 5).

**USB dies while running: `disabled by hub (EMI?)`, then `port 2 reset error
-110`.** This is not the warm-reboot case and fix 5 does not cover it. Seen on
2026-10-22, about fifteen seconds after a charger was pulled from the USB3
micro port while cables were being swapped:

    usb usb1-port2: disabled by hub (EMI?), re-enabling...
    ehci-omap 4a064c00.ehci: port 2 reset error -110

Port 2 is the HSIC link to the on-board hub, and once it is in this state none
of the following recovers it, all tried in turn: running
`pyra-usb3503-rescue` by hand; rebinding `ehci-omap` as well; pulsing the hub's
reset line (gpio 144, active low) low by hand, which does bring the hub back
onto the port but the link still times out; and holding the hub in reset across
an `ehci-omap` rebind. **Reboot.** The rescue unit handles the warm boot that
follows.

Do **not** rebind `usbhs_omap` (`4a064000.usbhshost`) to try to reinitialise
the link. On this kernel it removes the EHCI and OHCI children and does not
recreate them, which leaves USB host gone for the rest of the boot, and the
reboot that followed panicked on the way down: PID 1 took a fault inside
`openat` and the kernel died with `Attempted to kill init! exitcode=0x0000000b`.
The machine had to be power-cycled. The faulting address scrolled off the
console and `CONFIG_PSTORE` is not set, so the half-removed devices are the
likely cause rather than a proven one.

**Configure wifi anyway before you reboot remotely.** Fix 5 restores the
ethernet adapter a second or two into the boot, but it is a workaround on a
path you cannot watch, and wifi is a second way in that does not depend on it.

**Still no boot after a proper long press.** Re-check that the card is in the
*left* full-size slot, that you `dd`'d to the whole device (`/dev/sdX`) and not
a partition (`/dev/sdX1`), and that `dd` finished with `conv=fsync` plus a
`sync`. If no LED lights at all, even while you hold the button, see "No LED at
all, even with a long press: the bootloader's RAM check" below.

**The LEDs come on but the screen stays dark, or it hangs early in the boot.**
If prep installed the kernel (fix 19), go back to the stock one from a PC: see
"The card does not boot after prep installed the kernel" below.

**It boots and then powers off.** Fix 2 didn't take — the marker path was wrong.
Pull the card, mount it, and read `/usr/bin/pyra-first-run.sh` to find the
actual guard condition.

**X still segfaults / lightdm fails and there is no desktop.** Read
`/var/log/Xorg.0.log`. Two `AIGLX error` lines about `armsoc` are normal. A
`Segmentation fault at address 0x0` right after them means the X server got
the SGX blob's `libEGL.so.1` (fix 39): check that
`/usr/local/lib/pyra-xorg/libEGL.so.1` and `libGL.so.1` link glvnd's in
`/usr/lib/arm-linux-gnueabihf/`, and that
`/etc/lightdm/lightdm.conf.d/91-pyra-xorg-glx.conf` is the last lightdm file
to set `xserver-command`. An X started by `startx` doesn't get that directory;
start it with `LD_LIBRARY_PATH=/usr/local/lib/pyra-xorg`. To get a desktop
back at once, turn GLX off with fix 4's file:

    printf 'Section "Extensions"\n    Option "GLX" "Disable"\nEndSection\n' |
        sudo tee /etc/X11/xorg.conf.d/20-pyra-glx.conf

Do not chase the `armsoc_dri.so` symlink — it cannot fix this, for
the reasons under fix 1. `/var/log/lightdm/lightdm.log` and
`/var/log/lightdm/x-0.log` tell you whether lightdm or X is the one failing.

**Nubs still dead.** `systemctl status pyrainput` on the device. If the unit
failed to start, confirm `/usr/sbin/funkeymonkey`,
`/usr/lib/funkeymonkey/libpyrainput.so` and `/etc/pyrainput.cfg` all exist.
If it runs but a game left the nubs or buttons remapped, see "Nubs, d-pad or
game buttons dead after a game or DBP crashed" below. If `pyrainput.service`
is missing altogether after a package run, the vendor's `funkeymonkey-pyrainput`
replaced fix 29's and took the unit with it: `pyra-input-guard` should have put
fix 3's back (`journalctl -t pyra-input-guard`); `sudo dpkg -i` the fixed
`.deb` restores both. A hardware input tester reads the devices directly and
conflicts with pyrainput, so stop it first (`sudo systemctl stop pyrainput`;
EvilDragon, 2021-06-09, https://pyra-handheld.com/boards/posts/1693625/).

**The screen freezes, every window stops responding, and the case gets hot.**
Probably the display wedge: the X server stuck in a modeset with one core at
100%, which `kill -9` does not stop. The kernel is fine, so ssh still works:
save the evidence and then `sudo systemctl reboot`, as in "The X server can
hang in a modeset" below. Without ssh or another way in, hold the power button
for a hard power-off; avoid that while the card might be writing. Don't leave
it spinning: one pinned core took the SoC past its 100°C passive trip. Seen
twice, on 2026-09-10; `patches/0001` targets it but is not yet confirmed.

**General principle:** the device powers itself off faster than you can debug on
it. Pull the card, mount it on the PC, read the logs there
(`/var/log/Xorg.0.log`, `journalctl --directory=/mnt/pyra/var/log/journal`).
That is the working debug loop for this image.

---

## No LED at all, even with a long press: the bootloader's RAM check

Some Pyra CPU boards fail their DDR3 setup at power-on: never, now and then
("one out of 50 boots", EvilDragon, https://pyra-handheld.com/boards/posts/1693139/),
or every time. The bootloader's first stage (SPL, the `MLO` file) writes one
test word to RAM, reads it back, and powers the unit off if it differs. The team
reworked the RAM setup in 2023 (pimaster's DLL and leveling changes, commits
`a8898441`, `17601d31`, `cccad406`, `f3697cdd` and `a4a4272e` in
`packages/pyra-uboot`, 2023-03-31 and 2023-04-01; thread
https://pyra-handheld.com/boards/threads/looking-for-help-u-boot-ram-timings.99797/).
With it, 74 boards set aside as dead booted and 16 still did not (Askarus,
https://pyra-handheld.com/boards/posts/1719423/). Those are the units the team
says "need the new bootloader" (https://pyra-handheld.com/boards/posts/1720056/).

**This card has that fix.** Booting from the card runs the card's own SPL, not
the eMMC's (`building.md`, "There is no boot menu on this machine"). The card's
is `u-boot-pyra` 0.1.5 (built 2024-09-11), which contains the 2023 rework. Its
`MLO` and `u-boot.img` on the card are byte-identical to the vendor's 0.1.5
package, and no published U-Boot is newer: upstream's last change is 0.1.4
(2023-08-21), with the same RAM code. So a unit whose eMMC carries an older
U-Boot gets the fixed RAM setup from the card. Checked 2026-11-22
(`verification-log.md`). No failing board has been tried with the card; the
signs below come from the source.

**How to tell it from a short press.** The long-press check runs later, in
U-Boot proper, after the RAM check has passed:

| What you see | What it is |
|---|---|
| LEDs light for about a quarter-second, then go off | A tap, not a hold. U-Boot's power-button check turned the unit off (step 5) |
| Side LEDs yellow, then green | Normal boot |
| No LED at all, even holding the button for several seconds | The RAM check failed in SPL, before anything lights the LEDs. A flat battery looks the same, so charge first |

The serial console tells you for certain (the micro-USB beside the USB3 port;
0.1.5 runs at 1500000 baud). A failed check prints eight `READBACK xxxxxxxx`
lines, then `Memory test failed, powering off`.

**What to do:**

1. Power it on again a few times. On many boards the failure is intermittent.
2. If it never boots from the card, take the card out and boot the eMMC. If the
   eMMC boots, its U-Boot may be a build the team flashed and never published.
   Report it with the serial output and the eMMC's version line (`dd` the first
   8192 sectors of `/dev/mmcblk0` through `strings`, as in `building.md`). Don't
   copy the eMMC's bootloader onto the card or the card's onto the eMMC. Neither
   build is known to suit this case, and a bad eMMC bootloader leaves the unit
   bootable only from a card.
3. If neither boots, it is one of the boards the new bootloader does not save.
   That is a matter for the team (DragonBox support).

## The card does not boot after prep installed the kernel

Fix 19 makes the card boot the shipped kernel, `5.6.19-m4-kbdled`, from slot
`l5`. The stock kernel is still on the card as `l0`. U-Boot shows no menu on
the screen (`building.md`, "There is no boot menu on this machine"), and a
kernel that never reaches userspace can't switch itself back, so the switch is
made on a PC:

    sudo mount /dev/sdX1 /mnt                          # p1, the boot partition
    sudo sed -i 's/^default l5$/default l0/' /mnt/extlinux/extlinux.conf
    grep ^default /mnt/extlinux/extlinux.conf          # default l0
    sudo umount /mnt && sync

Editing that file by hand is safe here: nothing on this image regenerates it.
The card now boots the stock kernel, with every other fix in place. Once it is
up, `sudo pyra-boot-kernel.sh base l0` makes that stick: the base is what
`pyra-boot-kernel.sh stock` and the one-shot revert return to. The `l5` entry
stays on the card, and `sudo pyra-boot-kernel.sh debug l5 --once` tries it again
for a single boot. Please report what the kernel did, with
`journalctl -b -1 -k` from a boot that got far enough to write a journal.

---

## Root mounts a minute or two late, with nothing on screen

A healthy boot mounts the root filesystem 6-17 s in. Some boots sit in the
initramfs instead and mount it at about 70 s or about 126 s. The SD card is
detected at 2 s either way. In the journal of 27 boots from 2026-09-30 to
2026-10-28 (measured from the kernel timestamps, `_SOURCE_MONOTONIC_TIMESTAMP`;
journald's own receive times put all of early boot at the switch-root moment
and hide the gap), 7 were slow. They happened on `5.6.19-fix` as well as
`m4-kbdled` (and since on `5.6.19-pyradef`, below), so this is not a kernel patch. There are two shapes, and the wait
is the same in both: `init-top/udev` in the initramfs runs `udevadm settle`, which
gives up after 120 s, and root is mounted only after that.

**Shape B, explained: the USB ethernet adapter waits 60 s for firmware that is
not there.** Only cold boots, 2 of 13 (boots on 2026-10-24 and 2026-10-28). When
the RTL8153 adapter behind the on-board hub enumerates while the initramfs's udev
is still running, `r8152` asks for `rtl_nic/rtl8153a-4.fw`. It is not in the
initramfs or on the card. The stock kernel and the developer builds have
`CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y` (the shipped `5.6.19-m4-kbdled` has it
off since 2026-10-31, see below), so the failed direct load falls back to
the sysfs interface and waits its 60 s timeout for a helper that systemd-udev
does not provide. Meanwhile the probe holds the device lock, the udev worker
loading `r8152` blocks behind it, and the firmware uevent that the initramfs's
`50-firmware.rules` would cancel is queued behind that same device:

    7.048 r8152 1-2.1:1.0: Direct firmware load for rtl_nic/rtl8153a-4.fw failed with error -2
    7.054 r8152 1-2.1:1.0: Falling back to sysfs fallback for: rtl_nic/rtl8153a-4.fw
   60.647 INFO: task kworker/0:1:12 blocked for more than 30 seconds.
   60.809 (rtl8152_set_mac_address [r8152]) from (set_ethernet_addr [r8152]) ... (rtl8152_probe [r8152])
   60.957 INFO: task (udev-worker):1715 blocked for more than 30 seconds.
   61.069 (driver_register) from (usb_register_driver) ... (do_init_module)
   69.607 r8152 1-2.1:1.0: unable to load firmware patch rtl_nic/rtl8153a-4.fw (-11)
   69.728 usbcore: registered new interface driver r8152
   70.650 F2FS-fs (mmcblk1p2): Mounted with checkpoint version = 435fe6e8

On the other cold boot, `r8152` gave up at 69.7 s in the same way, but root still
waited until 126.6 s with nothing logged. That boot also had a second, silent
waiter, which looks like shape A below.

The same 60 s wait happens on **every** boot, but normally the adapter
enumerates only after `pyra-usb3503-rescue` runs in the real root, so the wait
only delays the wired network: on a fast boot the adapter gets carrier around
88 s (`carrier on` at 88.5 s on 2026-10-28, `unable to load firmware patch ... (-11)`
at 85.0 s). Other firmware fallbacks (remoteprocs, wifi config, `regulatory.db`)
are cancelled by udev within a second, because nothing is queued ahead of them.
A live rebind of `r8152` shows the same thing: udev cancels its fallback in 6 ms.
The 60 s wait needs a blocked udev queue, and a boot-time probe supplies one.

The fix is `device/etc/initramfs-tools/scripts/init-top/pyra-fw-nofallback`,
which sets `/proc/sys/kernel/firmware_config/ignore_sysfs_fallback` to 1 before
udev starts. The knob overrides `force_sysfs_fallback`, which is 1 on these
kernels. The setting survives switch_root. Install it as its header says. With it
installed (2026-10-28, warm reboot), the knob reads 1 after boot, the log says
`Ignoring firmware sysfs fallback due to sysctl knob`, `r8152` fails the load
with -2 at once, and the adapter has carrier at 41 s instead of 88 s. Five cold
boots with the adapter plugged in then mounted root at 9.5, 6.5, 7.6, 6.1 and
8.2 s, with carrier at 22-25 s. On two of them `r8152` probed inside the
initramfs, which is the shape B trigger, and gave up on the firmware within
10 ms:

    7.177 r8152 1-2.1:1.0: Direct firmware load for rtl_nic/rtl8153a-4.fw failed with error -2
    7.185 Ignoring firmware sysfs fallback due to sysctl knob
    7.192 r8152 1-2.1:1.0: unable to load firmware patch rtl_nic/rtl8153a-4.fw (-2)
    9.467 F2FS-fs (mmcblk1p2): Mounted with checkpoint version = 435fe8d2

`pyra-install-helpers.sh` installs the hook and rebuilds the initrd of every
kernel in `/boot` (`procedure.md` section 9, step 5), and prep does the same
offline as fix 14 (`fixes.md`), together with `pyra-settle-nudge`. Without it,
the workaround is to unplug the adapter for a cold boot.

The shipped `5.6.19-m4-kbdled` is built without
`CONFIG_FW_LOADER_USER_HELPER_FALLBACK` (2026-10-31), so on it a missing firmware
file fails at once with no fallback, hook or not. The hook stays for the stock
`5.6.19-pyradef`. The old builds of m4-kbdled still have the fallback; `grep
FW_LOADER_USER_HELPER_FALLBACK /boot/config-5.6.19-m4-kbdled` says which one a
card has. Five cold boots of that build with the adapter
plugged in and the hook left out of its initrd (2026-10-31) mounted root at
7.2-8.4 s; `r8152` probed inside the initramfs on all five and failed the load
within 7 ms (`verification-log.md`).

**Shape A, worked around: `udevadm settle` sleeps through the end of the
queue.** The cause and the fix are under "2026-10-29" at the end of this
section; the paragraphs before it are how it was narrowed down. 120 s of silence after a warm reboot. 5 of 12 warm
reboots (boots on 2026-10-19, 20, 24 and two on 2026-10-28), root at 126-128 s.
The log stops after the EHCI root hub comes up and resumes with the root mount:

    6.567 hub 1-0:1.0: USB hub found
    6.571 hub 1-0:1.0: 3 ports detected
   35.048 host1_vbus_power: supplied by modem_vbus_hdmi_power      (regulator cleanup, every boot)
   35.131 otg_path: disabling
  127.046 F2FS-fs (mmcblk1p2): recover fsync data on readonly fs

That is exactly `udevadm settle`'s 120 s, with no hung-task report, no firmware
fallback and no USB error. The on-board hub is absent from the initramfs, but it
is absent on every warm reboot, fast or slow (fix 5 re-resets it later), so that
is not the difference. The waiter is something that sleeps interruptibly, which
the hung-task detector does not report. Four warm reboots on 2026-10-28 with a
diagnostic in place were all fast (6.3-9.5 s). The fifth, with the shape B fix
also in place, showed the same silence at a smaller size: the root hub at
6.75 s, then nothing until the root mount at 23.4 s. The SD card had been there
since 2.2 s, so those 16.6 s were spent in initramfs userspace. The F2FS `recover fsync data on readonly fs` line before each root mount is on
all 32 journaled boots, fast and slow, so it is not a clue. The diagnostic,
which then sampled only at 40 and 90 s, missed it. The diagnostic is
`experiments/initramfs-wait/pyra-settle-diag`. If the initramfs is still running
at 15, 30, 60 or 100 s, it writes every process's state and wchan to
`/run/initramfs/settle-diag.txt` and triggers SysRq-T, so every task's stack is in
the journal after a `pyra-settle-diag` line. The dump goes only to the ring
buffer, not the screen. It is not installed anywhere now (removed from the trixie
card 2026-10-29); to chase a new slow boot, install it as its README says and
check after the slow boot:

    sudo cat /run/initramfs/settle-diag.txt
    sudo journalctl -k -b -g pyra-settle-diag

**2026-10-28, two more shape A boots.** A warm reboot into the stock-config
`5.6.19-pyradef` (l0, no fix and no diagnostic in its initramfs) showed the
whole 120 s: root hub at 6.5 s, silence, root at 127.3 s. So the wait is not in
any of our patches. The next warm reboot, into `m4-kbdled`, was caught by the
diagnostic's 15 s sample and **never finished booting**: the console froze at
20.9 s at the end of the SysRq-T dump. Nothing answered on the network after
7 minutes, and it took a power cycle. Its log was lost with it, because no
journald runs in the initramfs, so the only record is a photo of the panel. That
shows the root mount itself still running and waiting, not finished:

    (rcu_barrier) from (kmem_cache_destroy+0x3c/0x1f8)
    (kmem_cache_destroy) from (f2fs_recover_fsync_data+0x530/0x2794)
    (f2fs_recover_fsync_data) from (f2fs_fill_super+0x1540/0x1c14)
    ... (mount_bdev) (f2fs_mount) (vfs_get_tree) (do_mount) (sys_mount)
    workqueue events: in-flight dbs_work_handler, pending drm_fb_helper_dirty_work

The task's name and state line scrolled off the top. The console redraw
(`drm_fb_helper_dirty_work`) was queued behind the cpufreq governor's work on
CPU0.

**That `rcu_barrier` was the diagnostic's own doing, and F2FS is not the
waiter.** The kernel runs the whole SysRq-T handler inside `rcu_read_lock()`
(`__handle_sysrq` in `drivers/tty/sysrq.c`). Every root mount ends its fsync
recovery with `kmem_cache_destroy()`, which calls `rcu_barrier()` because the
kernels have `CONFIG_MEMCG_KMEM=y` (`flush_memcg_workqueue` in
`mm/slab_common.c`). So a mount that starts while a dump is printing waits
until the dump ends. The dump was printing to every console, because the
cmdline carries `ignore_loglevel`: measured 2026-10-28 on the running system,
with fbcon hidden behind X so only the serial console was printing, one
SysRq-T write took 5.28 s. In the initramfs, fbcon also draws each of the
~3900 lines. The journal (42 boots, 2026-10-02 to 2026-10-28,
kernel timestamps) settles the F2FS question:

- On every boot, slow or fast, `recover fsync data on readonly fs` (printed as
  recovery starts) and `Mounted with checkpoint` are 36-77 ms apart. The 70 s
  and 126-128 s waits all come before recovery starts.
- Every slow boot followed a clean shutdown (`Journal stopped` in the previous
  boot), so there was no fsync data left over from an unclean stop.

Why the frozen boot never recovered is not known. The diagnostic now keeps the
dump off the consoles (it turns `ignore_loglevel` off and sets the console
loglevel to 1 around the SysRq write, then puts both back). On the running
system the same write then took 0.03 s, and the full dump was in the journal.

**2026-10-28, shape A caught: `udevadm settle` waits for udevd to answer its
PING, with the queue already empty.** The sixth of six owner-approved warm
reboots into `m4-kbdled` (after 10 min up; the five after about 1 min up were
fast, root at 6.5-10.6 s) mounted root at 126.2 s. All four samples ran, at 16,
31, 61 and 101 s, and the boot finished normally, with the dumps only in the
journal. The samples are kept in
`experiments/initramfs-wait/settle-diag-2026-10-28-shapeA.txt`. At every sample:

- `/run/udev/queue` does not exist, so udev's event queue is empty. Workers come
  and go (one at 16 s, another at 31 s), so udevd is still handling events.
- No task is in D state. No firmware fallback is pending.
- `udevadm settle` (from `init-top/udev`) and `systemd-udevd` both sleep in
  `do_epoll_wait`. SysRq-T shows nothing else holding up the boot.

In systemd 257 (`src/udev/udevadm-settle.c`), settle runs as root, so it first
connects to `/run/udev/control`, sends PING, and waits up to `MAX(5 s, timeout)`
(120 s) for udevd to close the connection (`udev_ctrl_wait`). Only then does it
watch `/run/udev` and check for the queue file. That check comes after the
inotify watch is set up, so with the queue empty it would return at once. A
settle that sleeps for 120 s with no queue file has to be the one still waiting
on the PING. On the udevd side, the listening control socket runs at
`SD_EVENT_PRIORITY_IDLE` and takes one connection at a time (`udev-manager.c`,
`udev-ctrl.c`). **The PING conclusion was wrong; see 2026-10-29 below.** The
reasoning missed that settle's second phase also waits up to 120 s.

**2026-10-29: settle got its PING answer and then missed the queue file's
deletion.** The diagnostic now records the fds and their `fdinfo`, and a
0.2 s timeline of `/run/udev/queue` and the settle process
(`/run/initramfs/settle-timeline.txt`). Two catches on `m4-kbdled`, both warm
reboots after about 11 min up:

- Root at 26.6 s (kernel timestamp). At the 15 s sample, `udevadm settle` had
  no socket open at all: its fds were an epoll, an inotify and a timerfd. So
  it was past the PING and in its second phase, waiting for an `IN_DELETE` in
  `/run/udev`, with `/run/udev/queue` already gone. udevd's control listener
  was still in its epoll set (`tfd: 3 events: 19`), idle. Samples are in
  `experiments/initramfs-wait/settle-diag-2026-10-29-30s.txt`.
- Root at 16.7 s. Timeline: the queue file appeared at 6.23 s and was gone by
  6.86 s, while settle stayed. settle's inotify watch was on the right inode
  (`/run/udev`, mask `0x200`, `IN_DELETE`). After the 15 s sample the diagnostic
  created and deleted a dummy file in `/run/udev` at 15.79 s. settle was gone
  by 15.84 s. Samples and timeline are in
  `experiments/initramfs-wait/settle-diag-2026-10-29-poke.txt`.

settle re-checks the queue file on every `IN_DELETE` in the directory. So
its own inotify path works. What fails is its wakeup for the deletion of
the queue file itself. The kernel does send that event: `vfs_unlink` calls
`fsnotify_unlink` in this 5.6.19, and udevd removes the file with a plain
`unlink`. Any later `IN_DELETE` in `/run/udev` frees settle. That can be a
later uevent that makes udevd create and delete the file again, which is
probably what ended the 26.6 s boot, or it can be the timeout. With neither,
settle sleeps the full 120 s, and that is the whole of shape A.

**2026-10-29, the cause: a 5.6 kernel bug, `IN_DELETE` before `d_delete()`.**
The wakeup is not lost. A kprobe trace of a stuck boot
(`experiments/initramfs-wait/settle-trace-2026-10-29-stuck.txt`) shows the
`IN_DELETE` for `queue` reaching settle's inotify group, settle woken, the
32-byte event read, and settle's lookup of `/run/udev/queue`. settle then went
back to sleep, which it only does when `access()` finds the file. In 5.6.19
`vfs_unlink()` sends the notification before `d_delete()`. When settle is
woken on the CPU udevd is running on, it preempts udevd in that gap and finds
the old dentry still cached. Both misses on that boot were same-CPU wakeups.
The delete that freed settle, and the one on a fast traced boot, woke it on
the other CPU. A userspace test reproduces it outside boot
(`experiments/initramfs-wait/inotify-delete-race.c`): on the Pyra, 1964 of
2000 `IN_DELETE`s with both processes on one CPU still found the file, against
4 and 83 of 2000 across CPUs. On a 7.2 kernel it was 0 of 6000. (Those cross-CPU
counts include a test artifact, since fixed: with it fixed, 3 and 12.) Mainline
introduced this in v5.3 (49246466a989) and fixed it in v5.17 (a37d9a17f099,
"fsnotify: invalidate dcache before IN_DELETE event"). systemd is not at
fault. `pyra-settle-nudge` works because its extra delete wakes settle again
after `d_delete()` has run.

**Fixed in `5.6.19-m4-kbdled` by `patches/0048`-`0049` (2026-10-29),** backports
of a37d9a17f099 and its follow-up (`kernel-changes.md`). The race test reads 0 of
2000 in every case (1956-1986 same-CPU on the unpatched kernel). On five
nudge-less warm reboots settle left on the queue file's first deletion, including
one where it preempted udevd in the old window. The other installed kernels (l2
`fix`, l3 `freq`, l4 `m4`) and the stock cards predate it, so the nudge stays in
the initramfs config; on m4-kbdled it never fires. A backport request is drafted in
`reports/kernel-fsnotify-delete-before-d-delete.md`. Any other program that
reads `IN_DELETE` as "the name is gone" can trip on the same bug on these
kernels.

**Workaround, for the kernels without 0048:**
`device/etc/initramfs-tools/scripts/init-top/pyra-settle-nudge`. It starts a
background watcher before `init-top/udev`. While settle runs, the watcher checks
every 0.5 s. When the queue file has been absent for two checks in a row, it
creates and deletes `/run/udev/.pyra-settle-nudge`, at most once every 2 s. It
logs to `/run/initramfs/settle-nudge.log`. `pyra-install-helpers.sh` installs
it with `pyra-fw-nofallback` (`procedure.md` section 9, step 5). It does not weaken
settle's guarantee: settle still leaves only when its own check finds no queue
file, so a busy queue is waited out as before. A shorter `udevadm settle
--timeout` was the other option. It would also let root mount while events are
still queued, and it would still lose the time up to the timeout. The first
reboot with the nudge installed was a stuck one: the queue was gone at 7.13 s,
the watcher nudged at 7.83 s, settle was gone by 7.97 s, and root mounted at
8.7 s.

Check after a slow boot:

    sudo cat /run/initramfs/settle-nudge.log

`nudged` lines mean the wait was this shape and the watcher cut it short. A
slow boot with no `nudged` line and no `settle exited` line is something else.

---

## Crashes, freezes or wrong results with a kept undervolt: suspect it first

Only if you ran `pyra-undervolt-find` and then `keep` (or set `POINTS` in `/etc/default/pyra-undervolt` by
hand): the CPU's points then run below the device tree from every boot (`device/pyra-undervolt.service`,
`experiments/undervolt/README.md`). The finder's soak is ~20 minutes per point, but too little voltage fails as
silent wrong results first and a crash later, and a crash mid-write can damage the card. So before anything
else:

    sudo pyra-undervolt status              # "changed" rows = a point below the table
    sudo pyra-undervolt set 750000 900000   # more margin on one point, on the fly
    sudo pyra-undervolt off                 # stock until the next boot
    sudo pyra-undervolt-find forget 750     # drop one kept point (750 MHz) for good
    sudo pyra-undervolt-find forget         # back to stock for good

A kernel the module was not built for never loads it, so it is stock too. If the fault goes away at stock
voltage, drop that point.

Seen twice, 2026-12-16 (development log R151, R160), with the finder's kept points (250 MHz 680 mV,
500 MHz 780 mV, 750 MHz 880 mV, 1000 MHz 980 mV) on `5.6.19-m4-kbdled-sched`. Both times repeated Falkon
starts on one page froze the machine within the first three starts. Ssh and ping were dead, and only a long
press on the power button got it back. The journal stopped about a minute before the hang. The logged serial
console showed nothing at all, no oops and no soft-lockup report, even with `kernel.softlockup_panic=1`: the
CPU just stops, which points at voltage rather than software. In 16 starts at stock voltage it never froze.

It is intermittent, so one clean batch proves little. At all four kept points it froze twice, then passed 12
starts in a row. With only the three lower points kept it passed 8, and with only 1000 MHz kept it passed 12
(measured 2026-12-16). A 40-start series at all four kept points on 2026-12-17 froze once, in start 5, then
passed the other 35. Together that's 3 freezes in about 58 starts, roughly 1 in 20, but the rate varies a lot
between batches: 2 in the first 6 starts, then 1 in the next 52. At that rate a clean batch can't clear a
point: an innocent point still passes 40 starts with a 13-37% chance (rate 1 in 20 to 1 in 40). Clearing one
needs ~60-120 clean starts, about 1.5-3 hours per point. The finder's stress-ng soak passed all four points.

**The 1000 MHz point is the one.** On 2026-12-17 the same series ran 120 starts with 1000 MHz raised to the
chip's fused 1030 mV and the three lower points kept: 0 freezes. If 1000 MHz were innocent, 120 clean starts
would come up only ~5% of the time at 1 in 40, ~0.2% at 1 in 20 (estimated from the rates above). The same 120
starts clear the three lower points as far as this load goes. The kept 980 mV sat 50 mV below the fuse
(`experiments/undervolt/README.md`), so on this unit 1000 MHz needs its fused voltage:

    sudo pyra-undervolt set 1000000 fused   # on the fly
    sudo pyra-undervolt-find forget 1000    # for good: 1000 MHz back to the table's 1050 mV
    # or, for the fuse for good: forget 1000, then POINTS="1000000:fused" in /etc/default/pyra-undervolt,
    # or forget 1000, then run 1000 again: the finder stops at the fuse since 2026-12-18

If you see hangs like this, run stock (`sudo pyra-undervolt off`) or give every point more margin. To test a
change, run long series with the SoC watchdog fed, the way `experiments/browser-bench/freeze-series.sh` does.
A hang then reboots by itself in about a minute (seen 2026-12-17: U-Boot SPL prints `watchdog reset`), and the
kept points come back with the boot.

---

## Solved: the load average that sat at ~2

On the stock kernel two kworkers on the `events_freezable` workqueue sit
permanently in `D` state:

    D   36  kworker/1:1+events_freezable
    D 1309  kworker/1:2+events_freezable

Linux counts uninterruptible tasks in the load average, so two of them pin it
near 2.0 while the CPU is about 80% idle and nothing is actually slow. It is
present from the very first boot of this image, before any of the fixes here
are applied, so it is not something this procedure introduces.

It was written off here as a cosmetic oddity of unknown cause. It was not
cosmetic and the cause turned out to matter: those two workers are the rescans
of the two phantom SD hosts, and the same two workers are what makes this
machine refuse to suspend. Both sections below have the full story.

**Fixed by `patches/0003`.** On `5.6.19-fix`, verified 2026-09-11: no task in
`D` state at all, four MMC hosts instead of six, and the load average settles
where an idle machine's should.


---

## The X server can hang in a modeset, spinning a core, unkillable

Seen twice on 2026-09-10 on the trixie card, kernel 5.6.19-pyradef, X 21.1.16
with the `omap5` DDX. **Reproducible**, and understood well enough to avoid.

The symptoms, in the order they are noticed:

- Every X client hangs. `xdpyinfo`, `xwininfo` and `x11perf` all block forever
  and have to be killed. New clients hang too, so the display cannot be
  recovered from the desktop.
- `Xorg` sits in state `R` at **99% of one core** and stays there.
- `/var/log/Xorg.0.log` stops mid-modeset. The last line written is
  `(II) OMAP5(0): preparing to set mode: 0 0 8 720 1280` with nothing after it.
- The display controller has stopped. `OMAP DISPC` in `/proc/interrupts` goes
  from about 10 a second to **zero**, so there are no more vblanks and whatever
  the driver is waiting for will never arrive.

**`SIGKILL` does not work.** The process spins inside the kernel without
reaching a signal check, so `kill -9` leaves it running and
`systemctl restart lightdm` gets stuck with the unit `deactivating` forever
while it waits for a server that will never exit.

On a fanless handheld this is a thermal problem and not only an annoyance. One
core pinned at 100% held `cpu_thermal` between 85 and 97°C on an otherwise idle
desktop, and it touched 101.5°C, past the 100°C passive trip.

### What triggers it

Every modeset is a chance to hit this, and **every DPMS transition is a
modeset.** Counting `preparing to set mode` in the X log while poking one thing
at a time:

| action | modesets |
| --- | --- |
| three ordinary windows opened and closed | 0 |
| `xset s off`, `xset s default` | 0 |
| `xset -dpms` | 1 |
| `xset dpms force off` | 1 |
| `xset dpms force on` | 2 |
| one `x11perf` run | 2 |

Each one reprograms the mode and re-applies the rotation property to all four
display planes, which is what `TilerRotation 270` costs. An ordinary desktop
session does three at startup and then none, so this is not something normal use
runs into quickly.

A milder, recoverable blank screen may be a variant or a different fault: in
2021 spy-d's screen went black after 15-30 min idle, logging `omapdss DSI
error: VC(0-3) busy` at that moment, with ssh still working, and `restart
lightdm` brought it back (https://pyra-handheld.com/boards/posts/1694318/).
Here the VC-busy lines are per-boot noise and lightdm's restart hangs, so
this is not the same picture. Not seen on this unit.

`x11perf` is the reliable way to reproduce it, because it disables and restores
DPMS around every single test. A seven-test suite is fourteen modesets and both
hangs happened inside one. **Do not run `x11perf` on this machine** until the
driver is fixed; use a benchmark that leaves DPMS alone.

Two hypotheses that were tested and are wrong. It is not idle blanking as such:
the second hang happened with `xset s off -dpms` already in effect, because
`x11perf` toggles DPMS itself regardless. And it is not the compositor:
`compositing-manager false` gives exactly the same two modesets per run.

### Mitigation

Stop the transitions from happening. Both halves are needed, because MATE has
its own display timers independent of the X server's:

    # X server, permanent, applies at next X start
    /etc/X11/xorg.conf.d/30-pyra-no-dpms.conf   with BlankTime/StandbyTime/
                                                SuspendTime/OffTime all "0"

    # MATE, per-user
    gsettings set org.mate.power-manager sleep-display-ac 0
    gsettings set org.mate.power-manager sleep-display-battery 0

    # this session only
    xset s off -dpms

The cost is that the screen never blanks on its own, which on a battery handheld
is a real cost. It buys not having to reboot, and not having a core pinned at
100% inside a closed case. Reverse it by deleting the config file and setting
the two timers back to 1800 and 600.

This is a mitigation and not a fix. Any program that toggles DPMS still triggers
the modeset, and a modeset can still wedge.

### Recovery

**A reboot is the only recovery found.** `sudo systemctl reboot` works normally;
it is only the X server that is stuck, not the kernel. Without ssh or a second
way in, holding the power button is
the hard power-off that is left. It skips the clean shutdown, so do it while
nothing is writing to the card; the tested card backup is the fallback
(`card-backup-restore.md`).

Keep the evidence first, because it is gone afterwards:

    sudo cp /var/log/Xorg.0.log ~/Xorg-modeset-hang-$(date +%Y%m%d-%H%M).log
    sudo dmesg > ~/dmesg-modeset-hang-$(date +%Y%m%d-%H%M).log

**Do not reboot before taking a backtrace.** The machine stays usable over SSH
while the X server is wedged, and this is the only moment the stack can be
read. Three dumps, a second apart, because it catches whatever is running at
that instant:

    for i in 1 2 3; do echo l | sudo tee /proc/sysrq-trigger; sleep 1; done
    sudo dmesg | tail -120

Do not expect the lockup detector to have done this for you. See below.

### What is spinning: the search is down to two loops

It is **the kernel** that spins, not the X driver. The log line the hang stops
on is one `drmModeSetCrtc` call away from the kernel, so `Xorg` is stuck inside
`DRM_IOCTL_MODE_SETCRTC` in `omapdrm`. Three things follow from the symptoms
and together they describe the fault precisely:

- It is a **busy loop, not a wait.** The task is in state `R` and accumulates
  CPU time. A driver waiting on a completion or an interrupt would be in `D`
  and would cost nothing.
- **Interrupts are still on.** CPU time is only credited on timer ticks, so a
  process that reaches 99% is being ticked. This matters: it means the
  kernel's own soft lockup detector can see it.
- **There is no signal check in the loop**, or `SIGKILL` would land.

So: an unbounded busy-wait in the modeset path. Every wait in that path was
then read, in `dss/dsi.c`, `dss/dispc.c`, `dss/dss.c`, `omap_crtc.c`,
`omap_irq.c` and `omap_dmm_tiler.c`. All of them are bounded — by an iteration
count, a `jiffies` deadline, or a `wait_for_completion_timeout` — except two,
which are bounded by nothing at all:

    dsi_vc_flush_receive_data()   dss/dsi.c
    dsi_vc_flush_long_data()      dss/dsi.c

Both drain the DSI receive FIFO by spinning on `RX_FIFO_NOT_EMPTY`, bit 20 of
`DSI_VC_CTRL`, reading a word out of the FIFO each time round:

    while (REG_GET(dsi, DSI_VC_CTRL(channel), 20, 20)) {
            val = dsi_read_reg(dsi, DSI_VC_SHORT_PACKET_HEADER(channel));
            ...
    }

No limit, no timeout, no way out if the bit does not clear.

**They sit directly under every display enable.** `dsi_vc_write_common()` ends
every synchronous DCS write with a bus turnaround and then checks that bit; if
it is set it calls the drain. `dsi_vc_send_bta()` checks it before every
turnaround and does the same. The panel driver sends its whole initialisation
sequence through that path each time the display is powered on, which is what
a DPMS transition does.

**And writes on this panel are already known to fail.** The driver tolerates
it explicitly — `panel-boe-w677l.c` logs `failed to configure panel` and
carries on, with the comment *"can fail if the ssd can't forward long
commands"*. A turnaround that timed out leaves a reply arriving with nobody
waiting for it, which is exactly the state the drain loop exists to clean up.
The recovery path for a known-flaky transfer is the one place in the driver
with no way to give up.

This is a hypothesis with a good fit, not a demonstration. What makes it worth
acting on anyway is that bounding the loops is correct regardless of whether it
is the fault: a display controller that stops answering should cost a failed
modeset, not a reboot. `patches/0001` caps both loops at 256 reads and lets the
callers' existing `-EIO` paths unwind, and prints `rx fifo will not drain` on
the way out, so if it ever was the fault the log will say so.

### The lockup detector will not catch this, and why

This was assumed and it is wrong, so it is worth stating plainly. The
`5.6.19-softlockup` kernel has been running for days with the soft lockup
detector armed at a 10 second threshold, and if the hang had happened it would
most likely have reported nothing.

(That kernel was removed from the card on 2026-09-20 to make room in `/boot`;
`kernel/softlockup-kernel.tar.gz` on the PC still installs it without a
recompile. The reasoning below does not depend on it being present.)

The detector does not watch for a busy CPU. It works by having each core's
watchdog timer queue a job on that core's stopper thread, which is real-time
priority and preempts everything; the job updates a timestamp, and the next
timer that finds the timestamp stale declares a soft lockup. This kernel is
built `CONFIG_PREEMPT=y`. A kernel loop that does not hold off preemption gets
preempted by the stopper thread like anything else, the timestamp is updated,
and the detector sees a healthy core.

The two drain loops hold a mutex and nothing else, so they are preemptible. The
detector is blind to exactly this shape of fault. It still earns its place —
it is what found the two SD workers stuck since boot, which the stock kernel
reported not at all — but it is not the instrument for this.

**What does work is sysrq, while the machine is still hung.** `echo l` sends an
inter-processor interrupt to every core and prints a backtrace of whatever that
core is running, which for a spinning loop is the loop. That is the capture
`pyra-modeset-hang-trap.sh` takes, and it is why the sysrq mask on this build
was raised to include the debugging-dump bit. Take it before rebooting; see
Recovery above.

**And the patched kernel answers for itself.** If the drain loops are the
fault, `5.6.19-fix` turns the hang into a line in the log:

    sudo dmesg | grep "rx fifo will not drain"

Present means the diagnosis was right and the machine survived something that
used to need a reboot. A hang with that line absent means the loop was not it,
and the sysrq dump is what says where to look next.

### Two settings that make a live capture worth more

Both are installed on this build in `/etc/sysctl.d/90-pyra-lockup-capture.conf`:

| setting | stock | here | why |
| --- | --- | --- | --- |
| `kernel.sysrq` | 438 | 446 | 438 leaves out `0x8`, the debugging dumps, which is the bit `echo l` and `echo w` need |
| `kernel.softlockup_all_cpu_backtrace` | 0 | 1 | if the detector ever does fire, dump both cores rather than one |

    echo l | sudo tee /proc/sysrq-trigger    # backtrace every CPU
    echo w | sudo tee /proc/sysrq-trigger    # every blocked task

The journal is persistent, so whatever is captured survives the reboot that
recovers the machine: `journalctl -k -b -1`.

### Two measurements that turned out not to be the fault

Both were counted over 1587 deliberate modesets on 2026-09-11, which did not
reproduce the hang but did measure the machinery. An earlier version of this
section put more weight on them than they turned out to deserve.

**The DSI virtual channels reporting busy is harmless.** Over 400 display
power-ons, `dsi_vc_initial_config()` found the `VC_BUSY` bit set on all four
channels every single time — 1600 errors, a clean 400 out of 400 each:

| channel | times busy at configure | out of |
| --- | --- | --- |
| VC(0) | 400 | 400 |
| VC(1) | 400 | 400 |
| VC(2) | 400 | 400 |
| VC(3) | 400 | 400 |

It looks alarming and is not. Later in the same enable, `dsi_vc_config_source()`
waits on that same bit properly, with a 500 ms deadline, and returns `-EIO` if
it is still set. That message never appeared once in 400 enables. So the bit
clears on its own; the earlier check simply runs before the block has settled
and reports a state that is about to go away. It is noise in the log, not a
fault, and making the first check wait would add seconds to every display
power-on for nothing.

**The runtime PM warning is probably unrelated.** `dispc_runtime_put()` failed
twice in 1587 modesets, from the atomic commit worker:

    WARNING: CPU: 0 PID: 4083 at drivers/gpu/drm/omapdrm/dss/dispc.c:667 commit_tail+0x9c/0x194
    Workqueue: events_unbound commit_work

Rare in about the right proportion to a fault seen twice in weeks, which is why
it was worth a second look. But the likely return values, `-EBUSY` and
`-EAGAIN`, both mean only that the device declined to idle and stayed powered,
which is harmless while the display is on. The error was also not latched —
runtime PM remembers a failed callback and would then have failed on every
subsequent put, and it did not. `patches/0002` prints the value so the next
occurrence settles it, but it is no longer the leading candidate.

### One more thing the display does on every boot

The L3 interconnect reports an error during the panel's power-on, once, at
about 2.6 seconds:

    44000000.ocp:L3 Custom Error: MASTER MPU TARGET L4WAKEUP (Idle):
        Data Access in User mode during Functional access
      l3_interrupt_handler
      ...
      w677l_regulator            <- the panel driver toggling its supply GPIO
      w677l_enable
      omapdss_device_enable
      omap_encoder_enable
      drm_atomic_helper_commit_modeset_enables

The CPU touched a register on the wakeup interconnect while that target was
clock-gated. The L3 answers with an error rather than hanging, so it is
survivable and the display comes up anyway, but it means the panel enable path
touches at least one module without holding it awake. Not chased further.

### The mitigation does not cover everything

It does **not** stop a program that toggles DPMS itself. Measured on
2026-09-10, with the config file in place and `xset q` reporting DPMS disabled,
a single seven-test `x11perf` run still provoked 36 modesets. The mitigation
protects an ordinary session, which never toggles DPMS by hand. It does not
make `x11perf` safe to run.

`pyra-modeset-hang-trap.sh` automates provoking the hang and capturing it, and
`building.md` has the patch set and how to build a kernel carrying it.

### A second loop with the same symptoms: the 2D GPU's command buffer wait

Seen once on 2026-11-11 on the release card (`5.6.19-m4-kbdled-test`, stock
`armsoc-omap5` 0.6), after an HDMI monitor was plugged in under X. It looks
just like the hang above. `Xorg` sits in `R` at about 85 % system time,
`SIGKILL` stays pending (`SigPnd` bit 9), and `systemctl stop lightdm` sits in
`deactivating` past its final SIGKILL. But it spins somewhere else, so
`patches/0001` doesn't cover it. Repeated `echo l > /proc/sysrq-trigger`
backtraces put `Xorg` here every time:

    etnaviv_ioctl_gem_submit -> etnaviv_cmdbuf_init
        -> bitmap_find_free_region / prepare_to_wait_event

Before it, dmesg has `etnaviv-gpu 59000000.bb2d: MMU fault status 0x00000002`
and `recover hung GPU!`: the X driver's EXA (`Viv2DEXA`) sent the GC320 a blit
that faulted. The loop is in `drivers/gpu/drm/etnaviv/etnaviv_cmdbuf.c`. When
the command buffer pool is full, `etnaviv_cmdbuf_init` waits with
`wait_event_interruptible_timeout` and gives up only on a return of 0 (timeout).
With a signal pending, the wait returns `-ERESTARTSYS` straight away, and the
code goes back to `retry`. That makes it a busy loop that a pending SIGKILL
keeps going instead of ending. The pool stays full because the hung GPU never
retires its buffers.

**Patched by `patches/0051`-`0052`** (built 2026-11-11, not yet confirmed
against this fault). 0052 returns the wait's negative value, so a pending
signal ends the ioctl and a SIGKILL can be delivered. 0051 comes first because
the error path had a bug of its own: it freed granules the failed allocation
never got, at offset 0 of the pool, where the GC320's ring buffer is. Mainline
has both bugs. The repro didn't fault the GC320 again: four HDMI plug-ins under
X on the patched kernel, each with X's mode set failing (next section), so X
never drew to the monitor. Whether X is killable after a real fault is still
open.

Recovery is a reboot. A clean one waits forever on the X server, so sync and
force it: `sync; sudo systemctl reboot -f`. That boot came back normally. To
avoid it while testing HDMI, stop lightdm with no monitor attached
(`experiments/hdmi-signal`).

## An HDMI monitor shows nothing above 640x480

Open (2026-11-11). This is separate from the X driver's rotation trouble
(a monitor blacking out the built-in screen), which a patched driver fixes
outside master. Here the fault is below X. With X stopped and modes set straight
on DRM with `modetest`, a monitor shows a clean picture only at 640x480 and
720x480. From 1024x768 up, it shows black, or colour bars with static. At 720p
and 1080p the monitor stays synced (no "no signal" message) but the screen is
black. Two monitors and two cable paths behaved the same way. A worse cable
moves the cut-off lower.

Ruled out: X (the same failure without it), HPD, DDC and the TPD12S015's
control pins (the EDID reads and the low modes work), the PLL's DCO range, and
its fractional divider, and the two PLL settings TI's older kernels used
(PHY_CLKINEN on, and M2 = 3 with a 1950 MHz DCO at 1024x768; the second may have
lengthened the time between drop-outs a little, but the picture still dropped).
The PLL and PHY registers, read live, match what the driver computes. What's
left is analog: the HDMI PHY's drive or supply settings, the board, or the
unit's micro-HDMI connector. The HDMI core's PHY I2C master, which sets a
Synopsys PHY's swing on other SoCs, gets no answer on OMAP5. TI's public TRMs (OMAP543x
and AM572x) leave out the HDMI PHY's register descriptions, so its drive and supply
fields can't be decoded from them. TI's own vendor kernels (3.8 to 4.19) don't name
those fields either. They differ from 5.6 only in the PLL's operating point and one
PLL bit, PHY_CLKINEN (both tried, above), and TI's 3.8 driver marks the PHY's LDO field reserved on OMAP5.
`experiments/hdmi-signal` has the method, the register dumps, the fields that can be
decoded, the vendor-kernel comparison, and what's still to try.

Under X (stock `armsoc-omap5` 0.6, seen 2026-11-11 on four plug-ins), MATE
grows the X screen to 2640x1080 (the rotated panel plus 1920 to its right), and
then both mode sets fail: `drm failed to set mode: No space left on device` in
`/var/log/Xorg.0.log`, for the panel and for HDMI. The monitor stays dark, the
output reads `connected` but not enabled, and the panel keeps its picture. The
screen stays 2640 wide, which is why part of the panel shows the edge of the
taskbar after the cable is pulled.

The `ENOSPC` doesn't come from omapdrm. It comes from the DRM core's legacy
SETCRTC check, `drm_mode_setcrtc` → `drm_crtc_check_viewport` →
`drm_framebuffer_check_src_coords`, which refuses a mode whose viewport doesn't
fit inside the framebuffer. If the CRTC's primary plane is rotated 90 or 270
degrees, the viewport's width and height are swapped first. Two things in the
stock X driver set this up (reproduced 2026-11-11 on `5.6.19-m4-kbdled-test`
with `drm.debug=0x04` and `xrandr --output HDMI-1 --mode 1920x1080 --right-of`
the panel):

1. `armsoc_dumb.c` allocates the rotated (TILER) scanout buffer with width and
   height swapped. A 3200x1080 screen gets a 1080x3200 buffer. The panel's
   rotated viewport is 1280x720, which doesn't fit in a buffer 1080 wide:
   `Invalid source coordinates 1280x720+0+0 (fb 1080x3200)`.
2. `drmmode_revert_mode` then resizes the buffer to the panel's unrotated mode
   (720x1280, so a 1280x720 buffer). The driver also sets the panel's rotation
   on every plane, so HDMI's viewport is turned too:
   `1080x1920+1280+0 (fb 1280x720)`. MATE's own 2640x1080 layout fails the
   same way (`fb 1080x2640`).

After that, the screen is 2640 (or 3200) wide in X, but the only framebuffer
Xorg holds is 1280x720, as `/sys/kernel/debug/dri/0/framebuffer` shows. That
explains the leftover taskbar edge. TILER limits play no part.
`ddx-patches/0002` on branch `hdmi-r51` fixes all three: buffers in the size X
draws, rotation per CRTC, and a revert that never resizes the screen. It
isn't on master yet.

With `0.6+pyra1` (0001-0002) installed (release card, 2026-11-11), there's no
`ENOSPC` at X start or on hotplug: both CRTCs are set on every plug-in, and the
panel stays rotated. The 1080p monitor is still black, which is the signal fault
above. Two problems are left on the X side:

- With no `monitors.xml`, MATE places HDMI at the panel's unrotated width
  (`1920x1080+720+0`, a 2640x1080 screen). The rotated panel is 1280 wide, so
  its right part also shows on the monitor and the wallpaper overlaps there. Fix by hand:
  `xrandr --output HDMI-1 --pos 1280x0`.
- Any X screen resize that reallocates the scanout buffer blanks every output on
  `0.6+pyra1`. HDMI off (3200x1080 to 1280x720) is enough, with the panel alone.
  The KMS state is right (planes on the new framebuffer, right viewports), and
  `xwd -root` still has the taskbar. Cause: the GC320 2D backend imports the
  scanout buffer into etnaviv once, at X start, and kept drawing into that old
  buffer after a resize, while the planes scanned out the new one, cleared to
  black. Fixed by `ddx-patches/0003` (`0.6+pyra2`, branch `hdmi-r51`). On
  `0.6+pyra1` the workaround is to hold the screen at one size:
  `xrandr --fb 3200x1080 --output HDMI-1 --mode 640x480 --pos 1280x0`.

What works today: the kernel console on a monitor at 640x480 with X stopped,
and with `0.6+pyra2`, the X desktop on a monitor at 640x480 beside the panel
(`xrandr --output HDMI-1 --mode 640x480 --right-of Unknown16-1`).
There's no desktop on an external monitor yet.


---

## Reading a TILER framebuffer with the CPU through `/dev/dri` hangs the machine

Seen 2026-11-11 on the release card (`5.6.19-m4-kbdled-test`, X running on
`0.6+pyra1`). A root script took X's scanout framebuffer (a 3200x1080 TILER
buffer) with `DRM_IOCTL_MODE_GETFB`, mapped it with `DRM_IOCTL_MODE_MAP_DUMB`
and `mmap` on `/dev/dri/card0`, and read 1280x720 pixels. It never returned.
The mouse pointer still moved (the cursor is a plane), but clicks did nothing.
sshd stopped answering, ping answered only now and then, and the serial
console printed nothing. The journal of that boot shows an RCU stall: the
script's `python3` running on CPU 1 for about 30,000 jiffies. The card
rebooted about a minute later.

Recovery: hold power to force it off. A one-time boot entry falls back to the
default on the next boot.

Don't read a scanout buffer that way. To see what the panel shows, ask
someone to look, or have X draw something known.

## The WiFi driver can flood the kernel log and starve the machine

Seen once, on the night of 2026-09-27/28, kernel `5.6.19-m4-kbdled`, WiFi firmware Rev 8.9.0.0.83
(PHY Rev 8.2.0.0.243), associated to the home access point with power save **on**. The machine was idle:
the game had exited and the only traffic, ssh, went over USB ethernet. **Not reproduced**; the trigger is
unknown.

**Seen again on 2026-10-01/02**, same kernel and firmware, same shape: idle on the desktop from ~21:40
(idle-dim's last entries are 21:40 dim and 23:55 wake), ssh timing out in the banner exchange on both
interfaces while USB ethernet answered ping in 0.7 ms, the desktop dead. The power button's shutdown stopped
on a black console with a cursor, and the machine was held off. The journal again kept only the storm (2,318
traces from 00:18 to 00:20, the last three boots in `--list-boots`), plus one thing the first time did not
show: `watchdog: BUG: soft lockup - CPU#1 stuck for 22s! [kworker/1:1]` and an RCU self-detected stall, with
CPU 0 in `console_unlock`, i.e. printing the traces. The trigger is lost again; mitigation 1 below is what
would have kept it. The hard power-off cost nothing: F2FS replayed one journal file's fsync data (`err = 0`)
and the root fsck passed.

The symptoms, in the order they were noticed:

- ssh on both interfaces (USB ethernet and WiFi) times out **during the banner exchange**, yet both
  addresses answer ping in under 2 ms. The kernel is alive; userspace is not being scheduled.
- The desktop is mostly unresponsive: the mouse does nothing. The power button still brings up MATE's
  shutdown dialog, and the keyboard backlight still reacts to keys (the idle-dim service is alive).

What the journal showed afterwards (`sudo journalctl -b -1`; the journal is readable only with sudo):
`mac80211` in a hardware-restart loop. `ieee80211_restart_work` → `ieee80211_reconfig` →
`cfg80211_shutdown_all_interfaces` → the station teardown on disassociation, and every step failing
mac80211's own check:

    WARNING: CPU: 1 PID: 4122 at net/mac80211/driver-ops.h:17 drv_sta_state+0x290/0x62c
    wlan0:  Failed check-sdata-in-driver check, flags: 0x4
    Workqueue: events_freezable ieee80211_restart_work

**2,048 full stack traces in the last two minutes of the boot**, ~17 a second. That load is the likely
reason userspace starved; not proven.

**Why it happened is not known.** A hardware restart is what `wlcore` asks mac80211 for after a firmware
failure. The first error (the firmware fault or watchdog that started it) is not in the journal, because
the storm wrote over it (next paragraph). What is known of this chip in general, and *not* evidenced here:
`wl18xx` firmware faults are usually a firmware watchdog, an SDIO bus error, or a power-save transition,
and the restart path on 5.x kernels mishandles an interface that is still associated, which is this
warning. Also noted, relevance unknown: every boot logs `Direct firmware load for
ti-connectivity/wl18xx-conf.bin failed with error -2`, so the driver runs on its built-in default
configuration.

**The storm erased the evidence, and every earlier boot with it.** The Pyra image ships
`/usr/lib/systemd/journald.conf.d/Pyra-maxuse.conf` with `SystemMaxUse=50M`. At ~17 traces a second
journald rotated a fresh 6.5 MB file every ~10 s and vacuumed the oldest to stay under 50 MB, so the
journal kept only the storm's last two minutes and `--list-boots` lost all history. There is no text
log to fall back on either: the image forwards to syslog (`syslog.conf`, `ForwardToSyslog=yes`) but no
syslog daemon is installed.

### Recovery

- **The power button's shutdown dialog works.** Its countdown ends in a normal, clean shutdown, even
  though the dialog cannot be clicked (the mouse is dead) and could not be brought into focus from the
  Pyra's keyboard. Let it run out. This is how the machine was recovered; it booted normally afterwards (the card was not fsck'd).
- If ssh answers (it did not here), take the radio down, which ends the restart loop:
  `sudo nmcli radio wifi off`, or `sudo modprobe -r wl18xx wlcore_sdio wlcore`.
- If the dialog's shutdown stalls on a black console (2026-10-02), holding the power button is what is left.
- Do not hold the power button while the card might be writing (the journal was writing 6.5 MB files
  every ~10 s). The tested card backup is the fallback (`card-backup-restore.md`).

### Mitigation

Each changes the system image, so each is the owner's call. Only 1 is applied (2026-10-02).

1. **Keep the evidence: give the journal room. Installed 2026-10-02** as
   `device/etc/systemd/journald.conf.d/Pyra-maxuse.conf` (`SystemMaxUse=1G`, `SystemMaxFileSize=64M`);
   journald reports `max 1G`. It must have **the image's file name**: a file in `/etc` replaces the one of
   the same name in `/usr/lib`, while drop-ins of different names apply in name order across both
   directories, so a `90-...conf` sorts before `Pyra-maxuse.conf` (`9` < `P`) and loses to its 50M (tried).
   The root filesystem has ~109 GB free. With 1 GB the same storm would have left ~2 hours of it and the
   boots before it, not 2 minutes. Journald does not rate-limit kernel messages (its `RateLimit*`
   settings apply per service), so size is the lever.
2. **Take WiFi out of long sessions.** When USB ethernet is connected, `sudo nmcli radio wifi off` for the
   session and `on` afterwards. It removes the driver from the picture entirely. It also removes the
   second way in that the start of this document recommends for remote reboots, so turn it back on before
   rebooting remotely.
3. **Turn WiFi power save off** (hypothesis: power-save transitions are one of this chip's known firmware
   fault triggers; nothing here shows it was the trigger). Per connection:
   `sudo nmcli connection modify <name> 802-11-wireless.powersave 2`, then reconnect. Costs some idle
   power, not measured.
4. **If it recurs with the journal kept:** the first `wlcore` error before the first `cut here` is the
   trigger. Look for `wlcore: ERROR`, `firmware watchdog`, `Hardware recovery in progress`, or SDIO
   (`mmc`) errors.

## Fixed: the machine would not sleep, and trying froze the desktop

**Fixed by `patches/0003` and confirmed on hardware on 2026-09-11.** Everything
below describes the stock kernel, and is kept because it is what you will see
if you are still on one. The confirmation is at the end of the section.

**Symptom.** Idle suspend never happens. Some time later the screen comes back
to a bare background with a working mouse pointer and no desktop and no login
prompt. The pointer moves, nothing else responds. SSH still works.

**What is actually happening.** The suspend started and never finished, and the
desktop is frozen because of it. `systemd-sleep` freezes `user.slice` before it
writes to `/sys/power/state`, and thaws it afterwards. There is no afterwards.
The X server lives in `system.slice` so it keeps running and keeps drawing the
hardware cursor, which is why the pointer still moves over a dead desktop.

**Where it stops.** In the kernel's MMC suspend hook, waiting forever. Taken
with `echo w > /proc/sysrq-trigger` on a live machine stuck this way:

    systemd-sleep   D
      state_store            <- writing "mem" to /sys/power/state
      pm_suspend
      __pm_notifier_call_chain
      mmc_pm_notify          <- the MMC subsystem's suspend hook
      __cancel_work_timer
      __flush_work
      wait_for_completion    <- never returns

`mmc_pm_notify()` cancels each host's card-detect work and waits for it to
finish. On this machine two of those never finish, so suspend cannot even get
as far as freezing tasks. `dmesg` shows it stopping exactly there, with no
`Freezing user space processes` line after it:

    PM: suspend entry (deep)
    Filesystems sync: 0.104 seconds

**Why those two never finish.** They are not real card slots. See the SD mux
section below. Two phantom MMC hosts get registered with no controller behind
them, their rescans block forever in `sdio_reset`, and every suspend attempt
then waits on those rescans.

**Recovering a session that is already frozen**, without rebooting:

    sudo systemctl thaw user.slice

The desktop comes straight back. The stuck `systemd-sleep` cannot be killed —
it is blocked in an uninterruptible kernel wait — so suspend stays broken until
the next boot, and NetworkManager stays in its ASLEEP state with WiFi
unmanaged. Put WiFi back with:

    sudo nmcli device set wlan0 managed yes

**Stopping it happening again, on a kernel without the fix.** Refuse the
operation outright rather than relying on desktop settings:

    sudo systemctl mask sleep.target suspend.target hybrid-sleep.target \
                        suspend-then-hibernate.target hibernate.target

With those masked, an idle timeout fails immediately instead of freezing the
session, because `systemd-suspend.service` never starts and so nothing ever
freezes `user.slice`. Undo with `systemctl unmask`.

### Confirmed working on `5.6.19-fix`

The five sleep targets are unmasked on this build. Both kinds of sleep were
tested with the real-time clock armed to wake the machine by itself, so nothing
depended on a wake key working:

    echo +30 | sudo tee /sys/class/rtc/rtc0/wakealarm
    echo mem | sudo tee /sys/power/state

Suspend-to-idle first, then suspend to RAM. Both returned 0 and both came back.
The kernel now gets past the point it used to stop at, and finishes:

    PM: suspend entry (deep)
    Freezing user space processes ... (elapsed 0.010 seconds) done.
    printk: Suspending console(s)
    Restarting tasks ... done.
    PM: suspend exit

The `Freezing user space processes` line is the one that never used to appear.
Afterwards the session is running rather than frozen, which is the failure this
whole section is about:

    $ systemctl show user.slice -p FreezerState
    FreezerState=running

The desktop, the display manager and both network interfaces all survived, and
nothing was left in `D` state. NetworkManager came back connected on WiFi and
ethernet rather than stuck in its ASLEEP state, so the `nmcli device set wlan0
managed yes` recovery above is no longer needed either.

### Two suspends in a row: `Wakeup pending. Abort CPU freeze`

If you test suspend twice back to back, the second attempt fails immediately
and the write to `/sys/power/state` returns an error:

    PM: suspend entry (deep)
    Freezing user space processes ... done.
    Wakeup pending. Abort CPU freeze

This is correct kernel behaviour and not a fault. The wake that ended the
first round is still outstanding, and the kernel will not suspend into an
unhandled wakeup event, because doing so is how a machine sleeps through the
very key press that was meant to wake it.

The way out is the `wakeup_count` protocol. Reading the count and writing it
back is how userspace says it has seen every wakeup so far, and the write
fails while one is outstanding, so looping on it is the wait:

    count=$(cat /sys/power/wakeup_count)
    echo "$count" | sudo tee /sys/power/wakeup_count    # fails if one is pending
    echo mem | sudo tee /sys/power/state

`pyra-sleep-test.sh` does this between rounds. If it ever gives up there, a
wakeup source really is stuck on, and this says which:

    grep -v '	0	' /sys/kernel/debug/wakeup_sources

### Every game button wakes the machine, the shoulder buttons included

On the shipped kernel, any of the 14 game buttons wakes the Pyra from
suspend: A/B/X/Y, the d-pad, both nub clicks and all four shoulder buttons.
The board device tree gives every button under `pyra-game-buttons` the
`gpio-key,wakeup` property, and the `gpio-keys` driver arms the wake
interrupt for each button that has it. With the lid closed, a shoulder button
pressed against a bag or the case is enough to wake it.

Tested on `5.6.19-m4-kbdled`, 2026-11-12, suspend to RAM with the RTC armed
60 s out as a backstop. Each shoulder button was pressed once while the
machine was asleep:

| button | woke after | interrupt count that rose | `pm_wakeup_irq` |
| --- | --- | --- | --- |
| left top | 6 s | `Left-Shoulder-Top` only | 119 (`4805d000.gpio`) |
| left bottom | 3 s | `Left-Shoulder-Bottom` only | 97 (`4ae10000.gpio`) |
| right top | 4 s | `Right-Shoulder-Top` only | 119 |
| right bottom | 3 s | `Right-Shoulder-Bottom` only | 119 |

`/sys/power/pm_wakeup_irq` names the GPIO bank, not the button. The per-button
lines in `/proc/interrupts` (`Left-Shoulder-Top` and so on) say which one it
was. `pyra-game-buttons/power/wakeup_count` stayed at 0 throughout, so it is
no use for telling whether a button woke the machine.

**Turning it off at runtime, for all 14 at once.** No reboot and no kernel
change:

    echo disabled | sudo tee /sys/devices/platform/pyra-game-buttons/power/wakeup

The same test with that set: a press on left shoulder top, then one on A.
Both rounds slept the full 45 s backstop and were woken by IRQ 152, the
Palmas PMIC that carries the RTC. The button interrupt counts did not move.
`enabled` puts it back. The setting does not survive a reboot. To make it
stick, write it from a boot-time unit or a udev rule:

    ACTION=="add", SUBSYSTEM=="platform", KERNEL=="pyra-game-buttons", ATTR{power/wakeup}="disabled"

The match keys are the ones `udevadm info -a` reports for the device. The rule
itself has not been booted with.

It works because the OMAP GPIO driver sets `IRQCHIP_MASK_ON_SUSPEND`. With
device wake off, `gpio_keys_suspend()` arms none of the buttons, so the core
masks their lines at suspend, and masking a line also clears its bit in the
bank's hardware wake-enable register (`omap_set_gpio_irqenable()`). Nothing
else on the machine is affected: the lid is the separate `pyra-lid-wakeup`
device, and the keyboard and power button are other drivers.

**Per button, the 5.6 driver offers nothing at runtime.** `gpio-keys` reads
each button's wake flag from the device tree once, at probe, and exposes no
sysfs control for it. Its `disabled_keys` attribute is not a substitute: it
disables the button's interrupt outright, so the button stops working while
the machine is awake too. Leaving only some buttons as wake sources takes one
of two things:

- **A device tree edit.** Delete `gpio-key,wakeup` from the chosen nodes,
  either in the source or directly in the installed blob with `fdtput` from
  the `device-tree-compiler` package:

      sudo fdtput -d /boot/dtb/linux-image-5.6.19-m4-kbdled/omap5-letux-cortex15-v5.3+pyra-v5.3.dtb \
          /pyra-game-buttons/left_shoulder_top gpio-key,wakeup

  That file is for a V5.3 mainboard. `/boot/dtb/linux-image-*/` holds one per
  board revision, so edit the one your board boots (`board-revision.md` says
  which). It takes effect at the
  next boot. A new kernel install replaces the blob,
  so the edit has to be made again. The `fdtput` form is not tested on
  hardware. The node and property names are the ones read back from
  `/proc/device-tree` on the running kernel. The same edit in the dts source
  (`/delete-property/ gpio-key,wakeup;` on the four shoulder-button nodes)
  stopped wakes in a bag and on lid close for a forum user on bookworm
  (johnicboom, 2025, https://pyra-handheld.com/boards/posts/1723713/).
- **A driver change**, `patches/0053`. It gives every `gpio-keys` device
  writable `wakeup_keys` and `wakeup_switches` files, in the keycode-list
  format `disabled_keys` uses. The device tree supplies the starting set.
  In `kernel-5.6.19-r3` and later (prep installs r4), not in r2 or earlier; see `kernel-changes.md`.

**With `patches/0053`, per button at runtime.** The Pyra's game-button codes:

| code | button | code | button |
| --- | --- | --- | --- |
| 54 | left shoulder bottom | 104 | Y |
| 126 | left shoulder top | 107 | B |
| 97 | right shoulder bottom | 109 | X |
| 100 | right shoulder top | 103, 108, 105, 106 | d-pad up, down, left, right |
| 102 | A | 273, 272 | left nub click, right nub click |

Everything except the shoulder buttons:

    echo 102-109,272-273 | sudo tee /sys/devices/platform/pyra-game-buttons/wakeup_keys

Reading the file gives the current set. A code the device does not have is
refused with `Invalid argument`, and the setting is left as it was. The
change takes effect at the next suspend, and it does not survive a reboot.
On the image, the Pyra Settings app (fix 26) does this from its wake page and
saves the set; its `pyra-settings-apply.service` writes it back at every boot.
By hand, make it stick the same way as `power/wakeup` above. `power/wakeup` still
switches the whole device: with it `disabled`, no button wakes the machine,
whatever `wakeup_keys` says.

Tested on `5.6.19-m4-kbdled-test` (the shipped build plus 0053),
2026-11-12, with the set above and a 45 s RTC backstop. Left shoulder top
slept the full 46 s. A woke it after 9 s, through `48051000.gpio` (IRQ 113),
the bank A is on. Right shoulder bottom slept the full 47 s.

Through the app on the r3 CI release image, 2026-11-18: the set changed in
the app showed in `wakeup_keys`, was written back after a reboot, and the
buttons left out stayed masked while A still woke the machine
(`verification-log.md`).

**The other wake sources.** Every device whose `power/wakeup` reads `enabled`
on the release card (2026-11-12, `find /sys/devices -path '*/power/wakeup'`):

| device | what it is |
| --- | --- |
| `pyra-game-buttons` | the 14 game buttons, above |
| `pyra-lid-wakeup` | the lid, a switch (`SW_LID`, code 0) |
| `user-buttons` | one button, `BTN1`, code 169 |
| `palmas_power_button` | the power button |
| `palmas@48:rtc` | the real-time clock alarm |
| `bq24297` | the charger |
| four `*.mmc` hosts, `wl18xx` | card detect and the WiFi radio |
| four `*.serial` ports, one USB port | consoles and the USB hub path |

The keyboard (`tca8418`) is not among them. That a key press does not wake the
machine follows from it, but was not tried. The lid node in the device tree
also has a `wwan_wakeup` key (code 240), but `pyra-lid-wakeup` registers only
the lid switch: its `keys` file is empty.

Closing the lid does not suspend the machine on the release image. MATE's
`org.mate.power-manager` keys `button-lid-battery` and `button-lid-ac` are both
`blank`, so the lid only blanks the screen. Idle sleep is off too
(`sleep-computer-battery` and `sleep-computer-ac` are 0). The shoulder-button problem above applies when the machine was
suspended some other way and the lid was then closed.

### Fixed: the interrupt storm that made every resume noisy

Waking up used to produce a burst of kernel messages. It was survivable and
everything worked afterwards, and it was never caused by the suspend fix; it
was simply not visible before, because suspend never got far enough to resume
from. Most of it is now gone.

| message | before | after | what it is |
| --- | --- | --- | --- |
| `dummy 0-0049: Failed to read IRQ status: -13` | 231 to 6500 | 0 | the PMIC's interrupt handler retrying over an i2c bus that has not resumed yet |
| `Unbalanced enable for IRQ 144` | 1 | 1 | IRQ 144 is `SGX ISR`, so this is the PowerVR graphics driver |
| `unbalanced disables for otg_path` | 1 | 1 (0 with `0044`) | a regulator reference count in the USB OTG path |
| `DSI error: VC(n) busy when trying to configure it!` | 4 | 4 | the display link is re-initialised with all four channels still marked busy |

**The first one is fixed by `patches/0004`.** The device at i2c address `0x49`
is a second address block of the Palmas PMIC at `0x48`. The chain is worth
writing down because none of the four links is obvious on its own.

The Palmas node is a wakeup source, so the i2c core registers its interrupt as
the device's wake interrupt. `suspend_device_irq()` deliberately leaves an
armed wakeup interrupt enabled and unmasked, which is how the PMIC gets to wake
the machine at all.

On the way back, `resume_device_irqs()` re-enables the line at the end of
`dpm_resume_noirq()`. Runtime power management for the i2c controller is not
restored until `pm_runtime_enable()` in `device_resume_early()`, one phase
later. In between, every transfer on that bus fails: `omap_i2c_xfer_common()`
calls `pm_runtime_get_sync()`, which returns `-EACCES` while runtime power
management is disabled. That is where the `-13` comes from, and it is not an
i2c error at all.

The interrupt is level triggered and its handler is threaded with
`IRQF_ONESHOT`. `regmap_irq_thread()` cannot read the status registers, so it
cannot acknowledge the interrupt, so it returns `IRQ_NONE`, so the oneshot
unmask hands back a line that is still asserted. Round it goes until the i2c
controller is resumed.

The measurement that settled it counts hardware deliveries rather than log
lines:

    awk '/ palmas$/{print $2+$3}' /proc/interrupts

One RTC alarm, a single nested interrupt, produced 233 deliveries of the parent
interrupt and 231 messages. With `patches/0004` the same wake delivers it
twice. The patch holds the interrupt off for the duration of the suspend and
re-enables it in the driver's resume callback, which runs after
`device_resume_early()` has put the bus back. Nothing is masked at the
wakeup generator in the meantime, so the chip can still wake the machine, and
the delivery that does the waking is latched pending and replayed.

How long the storm ran varied a great deal, because it lasts exactly as long as
the noirq resume phase does. A quiet machine gave 231 messages in 23
milliseconds; one with the USB ethernet adapter and more modules loaded gave
6500 over seven seconds.

**The SGX and DSI warnings are not fixed.** `Unbalanced enable for IRQ 144` comes from
`resume_irqs()` finding the SGX interrupt already enabled. The PowerVR driver
in `drivers/staging/pvr` requests that interrupt and never disables it, so
where the extra enable comes from was not determined. It is one line per
resume and has no visible effect.

**The `otg_path` warning is fixed by `patches/0044`**, a backport of mainline
`ac01df343e5a`. On every resume `dwc3_omap_complete()` sets the OTG port's ID to
floating, and the driver disabled the VBUS regulator, `otg_path`, without
having enabled it. 0044 skips the disable when the regulator is off. It is in
every kernel built from `patches/` after 2026-10-28; see `kernel-changes.md`.

The DSI one is worth a second look for a different reason. It comes from
`dsi_vc_initial_config()`, which reads `DSI_VC_CTRL`, finds `VC_BUSY` set, says
so, and configures the channel anyway. All four channels report busy on every
resume, so suspend leaves the display link in exactly the confused state that
the two unbounded drain loops behind `patches/0001` are there to survive. That
makes suspend and resume the most promising way found so far to provoke the
display hang deliberately, which roughly 2100 ordinary modesets never managed.
It has not provoked it yet: across the seven suspend cycles run on
`5.6.19-fix` so far, the `rx fifo will not drain` message that `patches/0001`
would print has not appeared once.

### Suspend to RAM is not as deep as its name suggests

Every suspend logs this, in both the stock and the patched kernel:

    Powerdomain (core_pwrdm) didn't enter target state 1
    Powerdomain (abe_pwrdm) didn't enter target state 1
    Powerdomain (dss_pwrdm) didn't enter target state 1
    Powerdomain (emu_pwrdm) didn't enter target state 0
    Powerdomain (l3init_pwrdm) didn't enter target state 1
    Could not enter target state in pm_suspend
    A possible cause could be an old bootloader - try u-boot >= v2012.07

preceded by seven clocks that refused to stop, five in `l4per_cm` and two in
`l3init_cm`. The machine does sleep and does resume, but the system-on-chip
never reaches the state it was asked for, so `mem` saves much less power than
it should. The bootloader hint is stale: this card runs U-Boot 2016.11, far
newer than the version it suggests. Identified, not chased, and it is a
battery-life question rather than a correctness one.

### There is no standby state on this machine, and there cannot be

Linux names three sleep states. `standby`, the shallow one that keeps the
system-on-chip powered and only stops the clocks, is not one of the two this
machine offers:

    $ cat /sys/power/state
    freeze mem

Writing `standby` there is refused, and nothing happens. That is not a missing
kernel option. Every OMAP board declares a single valid suspend state, in
`arch/arm/mach-omap2/pm.c`:

    static const struct platform_suspend_ops omap_pm_ops = {
            ...
            .valid  = suspend_valid_only_mem,
    };

`suspend_valid_only_mem()` returns true for `PM_SUSPEND_MEM` and nothing else,
and the platform's own `omap_pm_enter()` returns `-EINVAL` for any other state,
so the two refusals agree.

This is not new and it is not particular to this chip. `arch/arm/mach-omap1`
does the same thing, with the same helper and the same single case, so no OMAP
generation in this tree has ever offered standby. Nor is it an OMAP oddity:
twelve platforms in the whole of `arch/arm` implement the state, and TI is
among them only through `drivers/soc/ti/pm33xx.c`, which is the Sitara parts
rather than the OMAPs. The state is mostly a relic of the ACPI S1 that the
kernel's own documentation maps it to.

Offering `standby` would mean writing a second low-power sequence for the power
and reset controller, and there is little reason to want one: the sequence that
already exists does not reach the state it asks for, as the messages above say,
so a deliberately shallower one would be starting from behind.

### The shallow state the chip does have, and does not use here

Standby names a machine with its clocks stopped and its logic still powered.
The processor can do that, and mainline uses it, just not through
`/sys/power/state`. It is a cpuidle state, entered and left thousands of times
a second without anything being suspended. On this kernel there is only one,
and it is the shallowest possible:

    $ cat /sys/devices/system/cpu/cpuidle/current_driver
    omap5_idle
    $ cat /sys/devices/system/cpu/cpu0/cpuidle/state0/desc
    CPUx WFI, MPUSS ON

Mainline has a second one, `C2`, which puts both cores and the subsystem around
them into retention. This kernel comments it out in
`arch/arm/mach-omap2/cpuidle44xx.c`, and that is a change carried by the Pyra's
kernel tree, not by upstream: mainline 5.6 has it enabled, and so does mainline
today. Whether to turn it back on is `docs/improvements.md` item 12, along with
the reasons to be careful about it.

What you have instead are the two ends:

| State | What it is | What it costs |
| --- | --- | --- |
| `freeze` | Suspend to idle. Tasks are frozen, devices suspended, the cores park in their deepest idle state. Nothing in the power controller is touched. | Resumes instantly and from anything. Saves the least. |
| `mem` | Suspend to RAM, which on this board means the `deep` path. Non-boot CPUs go down, the power controller is asked for its low-power state and declines part of it. | About two seconds each way. Needs a wake source that survives it. |

`mem` has a second switch behind it. `/sys/power/mem_sleep` decides what `mem`
means, and if it is set to `s2idle` then writing `mem` quietly does the same
thing as writing `freeze`:

    $ cat /sys/power/mem_sleep
    s2idle [deep]

The bracketed one is what you will get. Nothing in the result of the write says
which happened, which is why `device/pyra-sleep-test.sh` reads the path back
out of the kernel log afterwards rather than assuming.

### Testing either of them

`device/pyra-sleep-test.sh` is the whole test. It arms the real-time clock
first, so nothing depends on a wake key working; it detaches, so running it
over SSH survives the connection dropping; and it checks that `user.slice`
thawed afterwards, which is the thing the old fault broke.

    sudo ./pyra-sleep-test.sh                    # freeze, then mem
    sudo ./pyra-sleep-test.sh --mode mem         # only suspend to RAM
    sudo ./pyra-sleep-test.sh --seconds 60       # stay down longer

A good run says which path the kernel took and that the session came back:

    returned 0 after 21s of wall clock
    user.slice FreezerState: running
    the kernel took the 'deep' path
    RESULT mem: ok, slept and resumed with the session intact

Do not use `/proc/uptime` to work out how long it was really asleep. That clock
counts the time spent suspended, so it advances by the full sleep either way.
The kernel log timestamps do not count it, which is why a thirty second deep
suspend shows about two seconds between `PM: suspend entry` and `PM: suspend
exit`. Those two seconds are the cost of going down and coming back, not the
time spent down.

### What it saves, which is not measured

Nobody has measured the difference between the two, or between either of them
and an idle machine, on this card (one forum figure for bookworm is in
`power-testing.md` §3). The messages above give good reason to expect `mem` to be
disappointing, since the parts of the chip that hold the most power refuse to
enter their target state.

The only instrument on board is the fuel gauge's coulomb counter, and it is
only usable on battery:

    cat /sys/class/power_supply/bq27421-0/charge_now    # in uAh
    cat /sys/class/power_supply/bq27421-0/current_now   # signed, uA

With the charger connected the battery reads `Charging` with a positive
current, and any before-and-after comparison measures the charger. Unplug it,
read `charge_now`, sleep for an hour with `--seconds 3600`, read it again, and
the difference over the elapsed hours is the average draw. An hour is the right
order: over thirty seconds the counter's own resolution swamps the answer.

## Fixed: the nubs stopped on the first suspend and stayed stopped

The pointer stopped responding to the nub and stayed dead until the machine was
rebooted. Seen on 2026-09-10 and 2026-09-11, both on days of repeated suspend
testing, which turned out to be the whole of it. This is not intermittent. Every
suspend kills both nubs, and they never come back by themselves.

**The chips are fine throughout.** Both nubs are AS5013 magnetic joysticks on
i2c bus 1, at `0x40` for the left and `0x41` for the right. Read them directly
while the nub is dead and they answer normally: the control register at `0x0f`
reads `0xf1`, which is the driver's expected mode with data waiting, and the
axis registers at `0x10` and `0x11` still track the stick. Nothing is reading
them.

**The driver polls, and suspend cancels the poll.** The device tree gives the
as5013 nodes no interrupt gpio, so probe takes its else branch, sets the
client's interrupt number to zero and sets up a delayed work item instead. From
then on a 25 ms poll is the only thing that ever reads the joystick. The suspend
callback cancels that work, correctly, because i2c is unusable while suspended.
The resume callback re-enables the interrupt and stops. It never schedules the
work again. Since the interrupt number is zero, re-enabling it does nothing at
all, which is why the resume path looks like it is doing something.

Only opening the input device reschedules the poll. That is why restarting the
input daemon appears to repair the hardware, and why rebooting does. Both end in
a fresh open.

**Fixed by `patches/0005`**, which schedules the work again on resume, guarded so
that a suspend before anything has opened the device does not start a poll the
driver would never have started. Confirmed on hardware on 2026-09-11 across
three suspend cycles, one to idle and two to RAM.

### How to see it

The i2c controller the nubs sit on carries almost nothing else, so its interrupt
count is a direct read-out of whether the poll is alive. Two nubs at 25 ms gives
about 450 interrupts a second.

    a=$(awk '/48072000.i2c/{print $2}' /proc/interrupts); sleep 2
    b=$(awk '/48072000.i2c/{print $2}' /proc/interrupts); echo $(( (b-a)/2 ))

On the unpatched kernel that reads about 450 before a suspend, exactly 0 after
the resume, and about 450 again after `sudo systemctl restart pyrainput`. On the
patched kernel it stays at about 450 throughout. Nobody has to touch the nub for
this measurement, which is its main virtue.

### The wrong turn, recorded because it was convincing

The first day of this was spent on the wrong interrupt. `/proc/interrupts` has
two promising lines:

    184:  29  0  4805d000.gpio  27  Edge  Left-Nub
    185:   0  0  4805d000.gpio  21  Edge  Right-Nub

Those are the nub *click* buttons, on gpio-keys, and they have nothing to do
with the analog axes. The joystick driver would have named its own line
`as5013`, and there is no such line, which is the fact that unravelled it. The
zero on the right nub means nobody clicks the right nub. A counter that moves
only when a human is touching the hardware invites exactly this kind of
mistake, and the earlier version of this section built a plausible theory about
unbalanced `disable_irq()` calls on top of it.

`CONFIG_GENERIC_IRQ_DEBUGFS` was turned on in the build to read that line's
enable depth. It is still on and still worth having, but it is not what settled
this.

## Fixed: the built-in keyboard stops dead, and nothing is logged

The keyboard stops responding completely, at the login prompt or in a session.
No error appears anywhere. The input daemon is running and healthy, the key
controller's interrupt is not disabled, and the chip answers on the bus.

**The chip is holding its interrupt line asserted with your keystrokes queued
behind it.** Read three registers on the TCA8418 at i2c `1-0034`:

    sudo i2cget -y -f 1 0x34 0x02      # interrupt status
    sudo i2cget -y -f 1 0x34 0x03      # queued key events

Stuck, those read `0x01` and a non-zero count. Ten events were queued in the
case that produced this section.

**Why it cannot recover by itself.** That pin is a level. The chip holds it
asserted for as long as anything is queued, and asserting it again when it is
already asserted produces no transition. The device tree describes it as
`IRQ_TYPE_EDGE_FALLING` and the driver takes its trigger type from there, so
the kernel only ever hears the moment the pin becomes asserted. Once the driver
finishes a pass with the chip still asserting, the pin never returns high and
no further interrupt can be delivered, ever. The count in `/proc/interrupts`
freezes:

    grep tca8418 /proc/interrupts

Nothing is logged because the handler is never entered. That silence is what
makes this hard to recognise; a level-triggered line in the same state would
storm instead, which is what the PMIC did.

**The race.** The handler drains the FIFO until it reads an empty slot, and
only then writes the register that acknowledges. A key pressed between those
two i2c transfers leaves a fresh event queued and the status set again. On this
machine the window is wide, because both nubs are polled on the same bus every
25 ms and keypad transfers queue behind them.

**Rebinding the driver does not help.** The chip keeps its FIFO and its status
across an unbind, and nothing in the driver's startup path clears them, so it
reattaches to a chip that is already asserting and is dead from that moment.
Confirmed: after an unbind and rebind the two registers still read `0x01` and
ten events.

**Fixed by `patches/0006`**, which services the chip in a loop until it reports
nothing pending, so an event arriving mid-drain is handled in the same
invocation instead of waiting for an edge that cannot come, and which does the
same once at the end of probe so the driver always starts from a released pin.

### Dead after a resume, even with `patches/0006`

The same signature, but straight after a suspend: the pointer moves, the unlock
dialog's clock ticks, and typing does nothing. `INT_STAT` reads `0x01`, events
are queued, and the tca8418 count is frozen. The shipped `5.6.19-m4-kbdled`
from kernel release `kernel-5.6.19-r1` has it; `kernel-5.6.19-r2` and later fix it.

It happens when a key changes state while the machine is asleep: a key held
into the suspend and released during it is the reliable way, and the Suspend
button in MATE's shutdown dialog hits it about one time in four. The chip
queues the event and asserts its pin, but the edge comes while the GPIO bank is
not latching edges for this line, which is not a wakeup source, so the kernel
never marks it pending and nothing replays it at resume. From then on it is the
stuck pin above. 0006 cannot help, because its loop only runs when the handler
is entered, and the driver had no resume callback at all.

**Fixed by `patches/0050`**, which services the chip on resume. Reproduced and
checked on hardware: `verification-log.md`, 2026-11-11.

Recovery is the same as below. Clearing only the status also works and keeps
the queued keystrokes: the chip re-asserts for them, that edge is seen, and the
handler drains the queue (count up by one, queue empty):

    sudo i2cset -f -y 1 0x34 0x02 0x0f

### Getting the keyboard back without that kernel

You need another way in, because the keyboard is the broken thing: ssh, or the
touchscreen with an on-screen keyboard. A card prepared with
`pc/pyra-trixie-prep.sh` has it in `/usr/local/sbin` (fix 18):

    sudo pyra-keypad-rescue

It reads the queued events out and clears the status, which releases the pin.
The queued keystrokes are discarded. It changes nothing if the chip is not
stuck. To confirm, press keys while watching the count:

    grep tca8418 /proc/interrupts

By hand, if the script is not installed, it is a read of register `0x04` per
queued event followed by `sudo i2cset -y -f 1 0x34 0x02 0xff`.

## Fixed: two of the six SD hosts were phantoms, and they were what broke suspend

`mmc1` and `mmc2` have no hardware behind them. Everything real works: the
full-size card slot, the eMMC and the WiFi radio each have their own host, and
a second card slot shares the eMMC's controller through a hardware mux switched
by hand:

    cat /sys/devices/platform/txs02612/switch     # eMMC or uSD

The phantoms come from a stub node kept deliberately at the root of the device
tree, with the comment *"keep this as long as the txs02612 driver does not
exist/work as mmc slave driver"*. The driver finds no controller for it and
says so plainly at boot:

    txs02612 txs02612: failed to get mmc phandle in /txs02612 node
    txs02612 txs02612: could not get access to host port, using manual mode

and then registers two card hosts anyway, because of a forced condition left in
`drivers/mmc/host/txs02612.c`:

    if (1 || !IS_ERR_OR_NULL(data->host)) {

The `1 ||` makes the test meaningless. Two hosts appear, the MMC core tries to
reset a card on each, and those requests never complete. The workers sit in
uninterruptible sleep from early boot onwards. On the stock kernel nothing says
so; the lockup-detector kernel reports them within 30 seconds of boot.

This costs no CPU. Blocked is not spinning. What it costs is suspend, above.

**The fix is one deletion**: drop the `1 || ` so the driver refuses to register
hosts it cannot serve. It is `patches/0003`, and `CONFIG_MMC_TXS02612=y` in
every kernel here, so there is no module to blacklist and it needs a rebuild.

**Confirmed on `5.6.19-fix`, 2026-09-11.** The driver still probes, still fails
to find its controller, and still says so, but now it stops there instead of
registering hosts anyway:

    txs02612 txs02612: probe
    txs02612 txs02612: failed to get mmc phandle in /txs02612 node
    txs02612 txs02612: could not get access to host port, using manual mode
    txs02612 txs02612: probed

Six MMC hosts became four, and all four are real controllers at distinct
addresses. Nothing was lost with the phantoms: the eMMC and the card the system
booted from are both present, WiFi is up, and the manual mux control still
reads and writes:

    $ cat /sys/devices/platform/txs02612/switch
    eMMC

No task is left in `D` state, which also settles the load average above.

## No sound: the desktop offers only a "Dummy Output"

PulseAudio could not open the card, fell back to `auto_null`, and will not
retry for the rest of the session. The usual cause is a script that does not
match the booted kernel: AESS kernels (`-m4`, `-m4-kbdled`) need
`pyra-aess.pa`, and every other kernel needs the packaged `pyra.pa`. Since
2026-10-28, `pyra-audio-select.service` chooses at each boot. Check:

    pyra-audio-select.sh --check                  # "ok", or which MISMATCH
    systemctl status pyra-audio-select.service    # what the boot step chose

Recovery, once `--check` says `ok`: `systemctl --user restart pulseaudio.service`.
A card made with the prep script has the service (fix 17); if it is not
installed, run `device/pyra-install-helpers.sh`. Every
other cause (routes off, the greeter holding the card) is in `audio.md`,
*Diagnosing silence*.

## A game's log dies with `Bad file descriptor`, or a save holds log lines

A GLES program lost a file to the SGX window system's double close, which fix
21 patches out (`fixes.md`). Check which library build is in place:

    sudo pyra-wsegl-fdfix.sh status     # "/usr/lib/libpvrDRI3WSEGL.so: fixed"

`stock` means it was never patched, it was rolled back (a third line says
so), or a package run put the vendor's file back and the dpkg guard
(`pyra-wsegl-guard`) is missing: `sudo pyra-wsegl-fdfix.sh install`, then
restart the program (or the desktop session, for programs already running).
After a reinstall with the guard in place, programs started before it still
have the stock build until they restart. `unknown` is a package version the script does not know; it will
not patch it. Back up saves first: a damaged save is not repaired by the fix.

If a program misbehaves with the patched library, `sudo pyra-wsegl-fdfix.sh
rollback` puts the stock file back, checked against its SHA-256, and keeps
the guard from re-patching it; `install` undoes both.

## A DBP won't start: `Unable to set up AuFS union`, or a "missing dependencies" dialog

`Unable to set up AuFS union. This is likely a bug.` means `dbp-run` couldn't
create `dragonbox/appdata/<id>`. The `dragonbox/` directory has to be writable
by your user. Rebooting doesn't fix it. The dependency dialog appears for
nearly every older DBP, because dbp doesn't know Debian's renamed (t64)
packages. Press Launch. [dbp.md](dbp.md) covers both, plus the mount and
input mapping a crashed DBP leaves behind.

## A DBP does nothing when started from the menu

Read `/tmp/dbpout/dbprun-<id>-stderr.log`. A missing library shows there as
`error while loading shared libraries: <name>`. A launcher that reports a problem
through zenity shows nothing either, because zenity 4 aborts in GTK4's GL renderer
on this card (`malloc(): ...` or `free(): ...` in the log). `GSK_RENDERER=cairo`
makes zenity work. [dbp.md](dbp.md), "zenity crashes", and "CorsixTH" for a case
with both.

If the log says `/mnt/dbp/union/<id>/<launcher>: No such file or directory`,
`dbpd` no longer mounts that package. Seen 2026-11-27 after a killed game's
leftover mount was removed with `sudo umount`. Restarting `dbpd` didn't clear
it; rebooting did. [dbp.md](dbp.md), "When a program is killed or crashes".

## A DBP launched from an exFAT card: kernel BUG, then nothing answers

The window never opens, `dmesg` shows `kernel BUG at fs/buffer.c:3082!` with
`exfat_write_begin` and `aufs_fill_super` in the trace, and `dbp-cmd list`
hangs. The 5.6 kernel's staging exFAT driver can't hold AuFS's index file
([dbp.md](dbp.md), "exFAT crashes the kernel"). Seen 2026-11-23. What
worked:

    kill <pid of the stuck dbp-run>
    sudo systemctl restart dbpd            # dbp-cmd answers again
    sudo umount -l /mnt/dbp/images/<id>    # "target is busy" without -l
    sudo umount -l /media/$USER/<label>

then take the card out and **reboot**. Nothing short of a reboot frees the
image mount, its loop device or the card: the oops left a half-built AuFS
superblock holding them. Don't run `sync` before the reboot: it segfaulted
with a second oops. Reformat the card ext4 or f2fs before using it for DBPs
again.

## Two cards from the image in the Pyra: the wrong root

Every card written from the trixie image, prepared or not, has the same disk
id, so the same `root=PARTUUID=21a4c285-02`. With two such cards in, the
bootloader and kernel come from the left slot, but the kernel mounts whichever
card's `-02` partition it finds first as `/`, and `/etc/fstab` does the same
for `/boot`. Seen 2026-11-23: the release card in the left slot, an older dev
card in the right. The machine came up with the left card's kernel
(`5.6.19-m4-kbdled`) on the right card's root and `/boot`. Its ssh host key
was the right card's, which is the first sign. It booted only because that
card had the same kernel's modules.

Check with `findmnt / /boot`: on a normal boot both are `/dev/mmcblk1p*`, the
left slot. To recover, power off, take the right card out and boot again;
nothing was written to the left card's root.

Only one card from the image goes in at a time. A second card for DBPs or
storage should be formatted fresh (ext4 or f2fs), not written from the image.
**Fresh means a new partition table.** Running `mkfs` on an old image card's
second partition keeps the MBR, so the disk id and `PARTUUID=21a4c285-02` stay,
and the kernel can still take that card's new, empty filesystem as `/`. Wipe
the table first (on a PC, `sudo wipefs -a /dev/sdX`, then make one partition),
or use a card that never held the image. If you need two image cards in at
once, give one a new disk id from a PC first. That breaks its own boot until
its `extlinux.conf`, `user.cfg` and `fstab` are changed to match, so it's for
a card you won't boot from.

Prep doesn't give each card its own disk id (owner's decision, 2026-11-23).
A fresh id at prep time would still be shared by every card written from one
release image. Only a change at first boot would fix that, and it would add a
step at the point where a card is most likely to fail to boot. The case needs two
image cards in at once, which nothing in normal use requires.

## Asked for a keyring password that is not yours

On a card made from the release image, a program that stores a secret
(Chromium, for one) can open "Authentication required: the password you use to
log in to your computer no longer matches that of your login keyring". Seen on
the r5 release card on 2026-11-23, two days after its first-login password
change.

The password that unlocks it is `pyra`, the image's original password. That
means the keyring file `~/.local/share/keyrings/login.keyring` is encrypted with
the published default. Anyone who can copy the file can read what is stored in
it.

The cause is the expired first-login password, confirmed from that card's journal
(`fixes.md`, fix 33). lightdm signs in with `pyra`, and `pam_gnome_keyring` keeps
it. Its part of the password change cannot reach the keyring daemon yet, so it
gives up without a word. The session then creates the keyring with the kept
`pyra`. It affects cards made from a release image prepared before fix 33 (r5
and earlier). From fix 33 on, the password is chosen before the first login and
the keyring is created with it. A password changed later at the greeter (for
example after `sudo chage -d 0`) misses the keyring the same way, on any card.

To fix it, give the keyring your own password. Open Passwords and Keys
(`seahorse`, if installed), right-click "Login", choose Change Password, enter
`pyra` as the old one and your login password as the new one. Or, with no secrets
worth keeping, delete `~/.local/share/keyrings/login.keyring` and log in again,
and it is recreated with your login password.

## Root is locked: no root password, and a forgotten user password

Prep locks root (fix 2): the vendor image's root password is `root`, on every
card, and a locked root accepts no password at all. So `su` and a console login
as root refuse. Use `sudo -i` from your own account, which is in the `sudo`
group.

**A boot that stops in emergency or rescue mode** ("You are in emergency
mode") opens a root shell on the console without asking for a password. Prep's
drop-ins set `SYSTEMD_SULOGIN_FORCE=1` for both units; without them, `sulogin`
says the root account is locked and the boot goes no further. Fix what failed,
often a line in `/etc/fstab`, then `systemctl default` or reboot.

**A card prepared before root was locked** still has root's password `root`.
Lock it and add the drop-ins with the fix 2 row of `procedure.md` section 9.
Check with `sudo passwd -S root`, which should print `L` after the name.

**A forgotten password for your own account.** Set a new one from a Linux PC
with the card in a reader. `openssl passwd -6` asks for it twice and prints its
hash. `chpasswd -e -R` (shadow-utils) writes that hash into the card's shadow
file:

    sudo mount /dev/sdX2 /mnt/pyra                       # p2, the f2fs rootfs
    printf '%s:%s\n' yourusername "$(openssl passwd -6)" | sudo chpasswd -e -R /mnt/pyra
    sudo umount /mnt/pyra && sync

The login keyring keeps the old password. Change it or delete it as in "Asked
for a keyring password that is not yours", above.

## Nubs, d-pad or game buttons dead after a game or DBP crashed

Many launchers (DBPs, emulators) run `sudo pyrainputctl overload <file>`
before the program and `sudo pyrainputctl no-overload` after it. The file
changes what the input daemon exports: GBA.emu's turns the pyraInput Gamepad
off (`gamepad.export = 0`) and keeps the keyboard. If the program crashes or
is killed, `no-overload` never runs and the game's mapping stays. Get it back
with:

    sudo pyrainputctl no-overload

`pyrainputctl` needs no password for the `sudo` group. The overload is written
to `/etc/pyrainput.cfg` (`profile.9` and `profile.current = 9` lines), which
the daemon reads again at every start. A reboot does not fix it, unless the
overload file has gone missing: a DBP's own copy disappears when its union
mount does, and the daemon skips a profile file it cannot open (from the
0.1.19 source, not tested). `sudo pyrainputctl enable gamepad` (or `keypad`,
`mouse`) also works, but leaves the overload in place with its other settings.
Checked 2026-11-21 on the r5 card with GBA.emu's overload file and its
launcher's two commands, the script killed in between: A and the d-pad sent
keys only, nothing on the gamepad, until `no-overload` (`verification-log.md`,
2026-11-21, R77).

`pyrainputctl` edits with `sed -ie`, which leaves a copy of the previous file
as `/etc/pyrainput.cfge`. It is harmless and can be deleted.

## A nub stays off centre in games, or Usr1, Fn+Usr1 and Fn+Esc do nothing

Both are bugs in the input daemon, funkeymonkey-pyrainput 0.1.19, the same on
bookworm and trixie. Prep's fix 29 installs 0.1.19+pyra2, which fixes both:
`dpkg-query -W funkeymonkey-pyrainput` says which one a card has. On a card
with the vendor's 0.1.19 (prepped before fix 29, with `--no-pyrainput`, or
after a package run put it back, which `pyra-input-guard` reports), install the
fixed `.deb` (`fixes.md`, fix 29) with `sudo dpkg -i`, or use the workaround
below.

**The nub sticks.** The daemon sends a nub's position to the pyraInput Gamepad
only while it is outside `nubs.deadzone` (10 of ±255), and sends nothing
inside it. A nub let go quickly lands inside the deadzone and the gamepad
keeps its last value: measured 2026-11-21, a released right nub reading -2,6
left the gamepad at -14,-248, nearly full deflection, until the next move. The
desktop pointer is not affected; it has its own deadzone. Workaround: put

    nubs.deadzone = -1

in `/etc/pyrainput.cfg` (system-wide) or in a game's overload file, then
`sudo systemctl reload pyrainput`. Every value then reaches the gamepad,
including the resting one, which is a few counts off zero (up to -30 on one
axis of the test unit), so the game's own deadzone has to absorb it. The
source fix is
`patches/userspace/funkeymonkey-pyrainput/0002-nub-axis-zero-inside-deadzone.patch`.

**The desktop pointer drifts.** That is the pointer's own deadzone,
`mouse.deadzone` in `/etc/pyrainput.cfg`, then `sudo systemctl reload
pyrainput` (EvilDragon, https://pyra-handheld.com/boards/posts/1686894/). Not
tuned here. EvilDragon also blamed over-tight screws near the heatsink and in
the battery bay, which squeeze the nubs on cases made without spacers
(https://pyra-handheld.com/boards/posts/1714732/); gorillero loosened them and
saw no change (https://pyra-handheld.com/boards/posts/1721158/).

**Usr1, Fn+Usr1, Fn+Esc, and d-pad right on the gamepad.** Four key names in
the daemon look up nothing, so Usr1 and Fn+Usr1 send no key, Fn+Esc sends no
SysRq (PrtScrn), and d-pad right is a keyboard key only, never the gamepad's
hat (left, up and down work). There is no configuration workaround: key
remapping in `/etc/pyrainput.cfg` only accepts names the map already holds.
`patches/userspace/funkeymonkey-pyrainput/0003-key-names-usr1-fn-esc-dpad-right.patch`
fixes them. With it, checked on the r5 card: Usr1 sends `KEY_PAUSE`, Fn+Usr1
`KEY_SCALE`, Fn+Esc `KEY_SYSRQ`, and d-pad right moves the hat. The brightness
key in the same row runs the brightness script by design and sends no key.

## Fn+D (`_`), Fn+' (`:`) or other Fn symbols type nothing, or the wrong thing

A card prepped with fix 28 (`fixes.md`) has both fixes below, under X and on
the console. The manual steps are for a card prepped before it, or set up
without prep.

The Fn layer is made by the input daemon, not by the keyboard: for Fn+letter
it sends a spare keycode (Fn+D is keycode 197, Fn+' is 196), and the X
layout and the console keymap each decide what that keycode types. Fn plus
a key in the bottom row (Z X C V B N , .) sends the ordinary keycode for
`= - [ ] \ ` ; /`, so those work everywhere.

**On the desktop (X), with pyra-config-xorg 0.38 or later** (the trixie card
has 0.39), every Fn symbol types, but three things are wrong:

- `_` and `:` are also Alt while the key is down. A key pressed before you
  let go of D or ' arrives as Alt+key: in mate-terminal `my_bar` typed fast can
  come out as `my_` plus Alt+b, which moves bash back a word; xterm types `â`.
- Shift+Fn+D and Shift+Fn+' type nothing, so `MY_VAR` typed with Shift held
  loses its underscore. Let go of Shift for the `_`.
- Fn+R types è and Fn+T types é, but the keycaps print é on R and è on T.

`patches/userspace/pyra-config-xorg/0001-fn-d-and-fn-apostrophe-not-alt-r-t-accents.patch`
fixes all three. Divert the package's file so an upgrade doesn't put it back,
patch the copy, then reboot:

    sudo dpkg-divert --add --rename --divert /usr/share/X11/xkb/symbols/pyra.dist /usr/share/X11/xkb/symbols/pyra
    sudo cp /usr/share/X11/xkb/symbols/pyra.dist /usr/share/X11/xkb/symbols/pyra
    sudo patch -d / -p1 < 0001-fn-d-and-fn-apostrophe-not-alt-r-t-accents.patch

`sudo rm /usr/share/X11/xkb/symbols/pyra && sudo dpkg-divert --remove --rename
/usr/share/X11/xkb/symbols/pyra` undoes it. The forum reports of `_` and `:`
missing entirely come from bullseye and early bookworm images:
pyra-config-xorg 0.36 put both symbols on keycodes the daemon never sends.
0.38 (September 2024) moved them. On such an image, `sudo apt install
pyra-config-xorg` and reboot. The forum's old workaround, `setxkbmap
-symbols pyra`, is not needed on 0.38 or later; it was reported to break the
Pyra key (not checked here).

**On the console (tty1-tty6)**, the Debian keymap has nothing on most of the
daemon's keycodes. Fn+E to Fn+P, Fn+A to Fn+L, Fn+' and Fn+M type nothing;
Fn+Q sends `ESC [ M` and Fn+W sends Delete. Use the bottom row with Shift
instead: Shift+Fn+X `_`, Shift+Fn+, `:`, Shift+Fn+. `?`, Shift+Fn+Z `+`,
Shift+Fn+C `{`, Shift+Fn+V `}`, Shift+Fn+B `|`, Shift+Fn+N `~`. The fix is
`device/etc/console-setup/pyra-fn.kmap`, which gives every Fn key its keycap
symbol:

    cat pyra-fn.kmap | sudo tee -a /etc/console-setup/remap.inc
    sudo touch /etc/default/keyboard
    sudo setupcon --save-only

and reboot. `setupcon` rebuilds the cached keymap only when
`/etc/default/keyboard` is newer than it, hence the `touch`; without it
nothing changes.

**In the initramfs rescue shell** the daemon isn't running, so there is no
Fn layer at all, and the keyboard has no key for `-`, `/`, `_` or `:`. It
types letters, digits, Shift+digit, `' " , < . >`, space and Enter. A USB
keyboard should work there (USB HID is built into the kernel and the USB
host modules are in the initramfs; not tested).

Checked 2026-11-21 on the r5 card (`verification-log.md`, 2026-11-21, R78).
The keycodes were injected through a uinput keyboard, the same path the
daemon uses, so the daemon's Fn+key-to-keycode step is taken from its
source (`pyraKeyMap.cpp`), not pressed by hand.

## Right-click does nothing on tray icons (X thinks the left button is held)

**Symptom.** Right-clicking the sound icon (or another tray icon) opens nothing,
though the icon is there and its tooltip works.

**Cause.** X's master pointer reports button 1 held while nothing is pressed.
GTK sees the right-click with the left button "down" in its state, decides it is
not a context-menu click, and never asks the icon for its menu. Seen once,
2026-11-28 on the r6 card, after a long session; what left the button down is
not known. The kernel showed no button or touch down on any input device, and
no X input device held it either: disabling and re-enabling the touchscreen,
the pyraInput mouse and the game buttons, a tap on the screen and a synthetic
left click all left it stuck.

**Check.** From a terminal in the session, `python3` with `libXi`'s
`XIQueryPointer` on device 2 (the Virtual core pointer) lists button 1 in its
button mask. (`xinput` is not installed on the card; the core `XQueryPointer`
mask reads 0 and does not show it.)

**Fix.** Log out and back in, or reboot. That restarts X, which clears it.

## Touchscreen calibration does nothing, or the pointer jitters while the stylus is held

**Calibration.** X drives the TSC2007 with the libinput driver. libinput takes
a calibration only as a matrix: the `libinput Calibration Matrix` property,
set from an X config with `Option "CalibrationMatrix"`. `pyra-config-xorg`'s
`/etc/X11/xorg.conf.d/99-pyra-touchscreen.conf` sets one, and on the trixie
card it is applied (`xinput list-props "TSC2007 Touchscreen"` shows its values;
`verification-log.md`, 2026-11-21, R81). The "Calibrate Touchscreen" menu entry runs
`xinput_calibrator` 0.8.0, which only knows the evdev driver: it reads pointer
positions already corrected by that matrix, works out evdev min/max values,
and suggests a `MatchDriver "evdev"` snippet that libinput never reads. So
nothing it prints changes anything.

Use `pyra-touch-calibrate` instead, from the menu or a terminal in the desktop
session. It sets the matrix to
identity, shows five crosses (hold each until it turns green), fits an affine
matrix to them, applies it at once, and saves it with sudo to
`/etc/X11/xorg.conf.d/99-zz-pyra-touch-calibration.conf`. X reads that file
after the vendor's, and its matrix wins (the Xorg log lists `Applying
InputClass "Pyra touchscreen calibration"` after `"TSC2007 Touchscreen"`), so
the vendor file stays untouched and a package upgrade asks nothing. A fit
whose worst point is more than 20 px out, or Esc, restores the previous matrix.
It sets the property through libXi (Python's ctypes), so it needs no `xinput`.

A card prepped with fix 30 has it as `/usr/local/bin/pyra-touch-calibrate`, and
the menu's "Calibrate Touchscreen" opens it in a terminal in place of
`xinput_calibrator`. On a card without fix 30, copy `device/pyra-touch-calibrate`
over and run it from a terminal.

    pyra-touch-calibrate             # calibrate, apply, save
    pyra-touch-calibrate --no-save   # until X restarts
    pyra-touch-calibrate --show      # current, vendor and saved matrices
    pyra-touch-calibrate --reset     # delete the saved file, back to the vendor matrix

Measured on the owner's unit (2026-11-21): worst point after the fit 7.1 px
and 3.9 px in two runs; the saved matrix was back after `systemctl restart
lightdm`. The vendor matrix misses the same taps by about 5 px at the centre
and 7-11 px near a corner (computed from those taps), so it was made on a
different unit or panel. Expect that on yours too.

**Stuck on "Point 5 of 5", Esc does nothing, nothing saved.** This happens with
copies from before 2026-11-28 when sudo asks for a password, which a release card does.
After the last cross, the tool closed its window but did not run GTK's loop
again, so X never removed the window. The frozen fullscreen window stayed on top
of the terminal, where sudo was waiting for the password, and Esc no longer
reached anything. A card with a `NOPASSWD` sudo rule never shows this, because
sudo returns at once and the process exits. Fixed by letting GTK run until X has
removed the window. On an affected card, press Alt+Tab. That brings the terminal
and its password prompt to the front. Type the password and the save goes
through. The frozen window disappears when the tool exits. Typing without Alt+Tab
does not work, because the keys go to the frozen window. Tested 2026-11-28 with a
password-asking stand-in for sudo. To avoid the prompt instead, run `sudo -v &&
pyra-touch-calibrate` in one terminal. Debian's sudo caches the password per
terminal for 15 minutes (`sudo -V` as root: timestamp type `tty`), so the save
does not ask again. Running `sudo -v` first does not help the menu entry: it
opens a new terminal, which has no cached password.

X reads `xorg.conf.d` only when it starts. `--reset`, or deleting the saved
file, changes the live matrix, but X keeps the config it started with. Each time
it re-adds the touchscreen, it applies that config again, until X restarts. A
`udevadm trigger` that reaches the touchscreen makes X re-add it. Seen on
2026-11-21 (R89): a trigger brought back a matrix whose file had been deleted
since X started. Run `--reset` again, or restart X.

The evdev axes look wrong but work: `ABS_X` runs 0..719 and spans the 1280 px
width, and `ABS_Y` runs 0..1279 and spans the 720 px height (the DT's
`touchscreen-swapped-x-y` swaps the ranges, while the driver's scaling already
produced screen-oriented values). libinput normalises each axis to the screen,
so the only effect is that one `ABS_X` step is 1.78 px.

**Jitter.** The noise is in the hardware readings, and libinput takes away the
filter that would hide it. Held firmly and still for 4 s, the raw `evtest`
position changed in 75 of 77 reports (22 reports/s), standard deviation 3.9 px
across and 2.8 px down, range 12 x 10 px. Landing and lifting the stylus, at
low pressure, the range reached 176 px across. The positions that `libinput
debug-events` produced matched the raw reports one for one (99 of 99, once
repeats were dropped), so libinput adds no noise and smooths nothing.

The DT asks for kernel smoothing (`touchscreen-fuzz-x/-y = <5>`), but
libinput's udev rule `90-libinput-fuzz-override.rules` moves fuzz out of the
kernel for touchscreens (`LIBINPUT_FUZZ_00=5` and `LIBINPUT_FUZZ_01=5` in
`udevadm info /dev/input/event4`, kernel fuzz 0 in `evtest`). libinput 1.28's
touchscreen path then doesn't use those values. With the kernel fuzz put back
to 5 by hand (`EVIOCSABS`), two firm holds sent about 7 reports/s and moved
by no more than 1 px. The owner thought the pointer looked steadier. Those holds
were short (1.5 s), so take that as a sign, not a figure. Whether part of the
remaining noise is the hand rather than the ADC would need a weighted stylus to
tell.

Fix 30 keeps the kernel fuzz with `/etc/udev/rules.d/91-pyra-touch-fuzz.rules`
(`fixes.md` has how it works). Check it with `sudo evtest /dev/input/event4`,
which should list `Fuzz 5` under `ABS_X` and `ABS_Y`. With it, the Xorg log has
`(EE) ... libinput bug: kernel fuzz of 5 even with LIBINPUT_FUZZ_00 present`
(and `_01`) each time X opens the touchscreen. That is expected: libinput 1.28
logs it whenever the kernel fuzz isn't 0, and then leaves the filtering to the
kernel. To go back to libinput's behaviour, delete the rule and reboot.

If a mass `udevadm trigger` (every input device at once) leaves the touchscreen
dead in X, with `not using input device '/dev/input/event4'` and `Couldn't
init device "TSC2007 Touchscreen"` in the Xorg log, trigger the touchscreen
alone: `sudo udevadm trigger --action=change /sys/class/input/event4`. Seen once
on 2026-11-21 (R89), with fix 30's rule in place, while X re-added `mouse0` and
`event4` together. A trigger of the touchscreen alone, with the same rule,
re-added it cleanly every time.

## `ldconfig: /lib/libpvrDRI3WSEGL.so is not a symbolic link` during `apt install`

Expected, and nothing to fix. The vendor package `dri3wsegl-pyra` installs the
library as a regular file named after its own SONAME, and ldconfig expects a
file with that name to be a symlink. `/lib` is `/usr/lib` on trixie, so it is
the package's `/usr/lib/libpvrDRI3WSEGL.so`. Any package run that triggers
ldconfig prints it, with fix 21's patched copy or the stock one.

## A Vulkan program, or a GTK 4 program, aborts with `malloc(): ...` or `corrupted size`

The SGX has no Vulkan driver. The only Vulkan device on the card is mesa's
software one, lavapipe (`llvmpipe (LLVM 19.1.7, 128 bits)`). In trixie's mesa
25.0.7 it corrupts the heap on armhf, so any program that draws with it aborts
after its first commands, with a different glibc heap error each run. `vkcube`
does, and so does any GTK 4 program, which falls back to Vulkan because it
gets no GL from the SGX (`fixes.md`, fix 34). `vulkaninfo` only lists devices,
so it works and proves nothing.

Nothing makes lavapipe usable here. Mesa 26.2 fixes the allocation. With the
same correction made to 25.0.7 in memory, lavapipe still crashed, in its JIT
code. 26.2 itself is untested (2026-11-27, `verification-log.md` R131). GTK 4 programs are covered by fix 34's `GSK_RENDERER=cairo`. A program
with no other renderer than Vulkan cannot run on this card. To make Vulkan
programs fail cleanly ("no device") instead of crashing, run them with
`VK_DRIVER_FILES=/nonexistent`.

## mpv crashes (`Segmentation fault`) on every video

mpv's default output tries Vulkan (lavapipe, above) and then the SGX blob's
EGL, and crashes in either. Fix 38 makes prep install `/etc/mpv/mpv.conf` with
`vo=sdl`, which draws on the SGX through gl4es. A card prepared before fix 38
has no such file: `printf 'vo=sdl\nao=pulse,\n' | sudo tee /etc/mpv/mpv.conf`, or
`mpv --vo=sdl FILE` once. A `vo=` line in `~/.config/mpv/mpv.conf` overrides it,
so check there if it still crashes. `--vo=xv` plays too but with red and blue
swapped (`gl4es.md`, "mpv").

## `Xorg.0.log` ends with `double free` and `Caught signal 6` on every exit

Every time the X server stops (logout, `systemctl stop lightdm`, shutdown, an
`xinit` client quitting), the log ends:

    (II) UnloadModule: "libinput"
    ...
    (EE) Caught signal 6 (Aborted). Server aborting
    (EE) Server terminated with error (1). Closing log file.

and the server's stderr (the journal, for an `xinit` X) has
`free(): double free detected in tcache 2`. It happens with GLX on or off.
lightdm's X logs to `/var/log/Xorg.0.log` (`.old` after the next start) only.

**Cause:** the display driver, `xserver-xorg-video-armsoc-omap5` 0.6
(`omap5_drv.so`). Its modeset function (`drmmode_set_mode_major`) calls
`xf86RandRInit()` when the CRTC has no RandR CRTC yet. That is true on the first
modeset, which the driver makes before `xf86CrtcScreenInit()`. RandR's screen
setup then runs twice and wraps the screen's CloseScreen twice. At exit,
`RRCloseScreen` frees the RandR screen private, the chain comes back into
`RRCloseScreen`, and it frees the same private again (backtraces with Debian's
debug symbols, 2026-12-20, `verification-log.md` R166).

**What it breaks:** less than it looks. The abort happens after the server has
let go of the display. X still puts its VT back in text mode with the keyboard
on before it dies: after `sudo systemctl stop lightdm`, the console showed on
tty7 and Ctrl+Alt+F1 gave a login prompt (measured 2026-12-20). A crash report
tool or a core dump setting will collect one dump per logout. `xinit` still
exits 0 (measured), so a systemd unit that runs `xinit` with
`Restart=on-failure` does not restart a session the user quit.

**If the console is unusable after X stopped** (a black or frozen screen, no
typing), something started on X's VT while X still had it. That is what hid
the rescue shell on r11 (fix 2). Over ssh: `sudo chvt 1`, or start the display
manager again (`sudo systemctl start lightdm`).

**Fix:** a two-hunk patch to the driver,
`patches/userspace/xf86-video-armsoc-omap5/0001-drmmode-no-xf86RandRInit-in-the-first-modeset.patch`.
With it the log ends `Server terminated successfully (0)` and `xrandr` reports
the panel's rotation as before. It is not in the image: the card runs the
Pyra repository's driver, unmodified. To try it: unpack the 0.6 source
package (`building.md`, "the X display driver"), `patch -p1` it, build with
`dpkg-buildpackage -aarmhf -us -uc -b` and `dpkg -i` the result. A vendor
upload of the package replaces it.

## The volume wheel does nothing after `systemctl rescue`

pyra-sound's wheel bar doesn't move, but sound plays and the icon works. Rescue
mode stopped `pyra_volumed`, and `systemctl default` didn't start it again:

    systemctl is-active pyra_volumed sound.target    # inactive inactive

`sudo systemctl start sound.target` brings the wheel back, and so does a
reboot. The pyra-hacks fork from `0.38+pyra6` (fix 35 in `fixes.md`) has
`systemctl default` start it; `dpkg-query -W pyra-hacks` shows which you have.

## The volume wheel is silent for half its travel, or `THE VOLUME WHEEL IS NOT CALIBRATED` after `apt`

A package run replaced the `pyra-hacks` fork that fix 26 installed, with the
vendor's 0.38 (a downgrade) or a newer vendor release. The vendor daemon maps
the wheel linearly (fix 12 in `fixes.md` has why the lower half is then
silent) and does not read `/etc/pyra_volumed.conf`, so pyra-settings' wheel
page does nothing either. The dpkg hook `pyra-wheel-guard` prints the banner
after every package run until it is dealt with. Check:

    dpkg-query -W pyra-hacks    # a fork is 0.38+pyraN

Either put the fork back, with its `.deb` from the pyra-hacks release
`v0.38+pyra6` (prep's `HACKS_URL`, checked against `HACKS_SHA256`):

    sudo dpkg -i pyra-hacks_0.38+pyra6_armhf.deb

or, to keep the vendor package, apply fix 12 from a copy of this repository:
`sudo device/pyra-volumed/install.sh`. If a newer vendor release is the cause,
apt replaces the fork again on the next upgrade, until the fork is rebased onto
it. The banner stops either way.

## The screen never dims, and MATE's setting for it does nothing

**It dims the keyboard instead.** `mate-power-backlight-helper` searches
`/sys/class/backlight` for a device whose name it recognises — it knows about
`intel_backlight`, `nv_backlight`, `nvidia_backlight` and `gmux_backlight` —
finds none of them here, and falls back to whatever the directory hands it
first. This machine has two entries, `backlight` and `keyboard-backlight`, and
the helper picks the keyboard. Every request to dim the screen adjusts the
keyboard lamp and the panel never changes.

You can watch it happen. Ask the helper what it is looking at:

    $ sudo mate-power-backlight-helper --get-brightness
    2
    $ sudo mate-power-backlight-helper --get-max-brightness
    8
    $ cat /sys/class/backlight/backlight/actual_brightness        # the screen
    13
    $ cat /sys/class/backlight/keyboard-backlight/actual_brightness
    2

That is almost certainly why the image ships `backlight-enable=false` in
`/usr/share/glib-2.0/schemas/99_pyra.gschema.override`. The feature was aimed
at the wrong device, so it was turned off. Turning it back on does not help,
and does make the keyboard light flicker at you.

**Nothing is wrong with the hardware or the permissions.** The panel backlight
takes fifteen steps and responds instantly, and a session can drive it without
root through logind:

    busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
        org.freedesktop.login1.Session SetBrightness ssu backlight backlight 6

**The fix is `pyra-idle-dim`**, which names the device instead of guessing and
goes through logind, so it needs no privileges. It ships in the
`pyra-backlight` package, in its own repository, which enables it as a user
service for everyone. Prep installs it (fix 22); on a card prepped without it:

    ./build-deb.sh                                   # on the PC, in a checkout of pyra-backlight
    sudo apt install ./pyra-backlight_0.8_all.deb    # on the Pyra
    systemctl --user start pyra-idle-dim.service     # or log out and in

It listens for the session manager's idle signal, so **the delay is whatever
`org.mate.session idle-delay` says** and nothing in the service duplicates that
setting. The stock value is 30 minutes:

    gsettings set org.mate.session idle-delay 5

`PYRA_DIM_PERCENT` in the unit file sets how far down it goes, 20 percent of
maximum by default. Leave `backlight-enable` false; this replaces it rather
than working alongside it.

To check it without waiting for a real idle timeout, drive the session state by
hand and watch the brightness follow:

    gdbus call --session --dest org.gnome.SessionManager \
        --object-path /org/gnome/SessionManager/Presence \
        --method org.gnome.SessionManager.Presence.SetStatus 3   # idle
    gdbus call --session --dest org.gnome.SessionManager \
        --object-path /org/gnome/SessionManager/Presence \
        --method org.gnome.SessionManager.Presence.SetStatus 0   # awake

## fsck finds damage before the grow, on a card that has booted only once

Seen 2026-10-29 and 2026-10-30 (development log, those dates). **The card was fine; the reader lied.** Two prepared
cards booted the shipped kernel cleanly once, then went into a generic USB SD reader ("Generic SD/MMC") for the
grow. `fsck.f2fs` found 15 inodes whose node footers were zeroed or held text: files the boot only *read*
(`libuuid.so.1`, `udisksd`, `mtp-probe`, the lightdm greeter's `.desktop`, Python `.pyc` files, console fonts).

What was measured on the second card (2026-10-30):

- The card read back byte-identical to the image after writing it (`cmp`), so the write was good.
- Read with direct I/O (`dd iflag=direct`), each of the 15 "damaged" blocks held a valid inode with the right
  footer. The image had zeros there. The boot had done what F2FS does: under `relatime`, reading an old file
  rewrites its inode, and F2FS writes that to a new block and updates the node table.
- fsck through the reader saw the new node table, but read the pre-boot zeros at the new blocks. It also reported
  an older checkpoint version (`435f6420`) than the card held (`435f643e`). Dropping the page cache did not help.
- A direct-I/O copy of the card (`dd iflag=direct`), checked with `fsck.f2fs -f --dry-run` on a read-only loop
  device, was **clean**. The grow then ran without errors through a laptop's built-in SD slot.

So buffered reads through that reader returned stale data from before the card was swapped, and direct reads did
not. On the first card, the grow's old repairing fsck (`fsck.f2fs -f`) acted on those stale reads and unlinked
healthy files into `lost_found`, so that card really was damaged, by the repair.

**How to spot it:** fsck reports unreachable inodes or `footer.ino[0x0]` on a card that booted and shut down
cleanly, and the files are ones the system reads at boot. The grow now stops before any write
(`fsck.f2fs found damage; nothing was written`); before 2026-10-29 it repaired.

**What to do:**

1. Don't repair. Copy the card with direct I/O and check the copy, which takes the reader's read path out:

       sudo dd if=/dev/sdX of=card.img bs=4M count=1792 iflag=direct status=progress
       LOOP=$(sudo losetup -f --show -r -o $((526336*512)) card.img)
       echo n | sudo fsck.f2fs -f --dry-run "$LOOP"; sudo losetup -d "$LOOP"

   Clean means the card is fine and the reader is the problem.
2. Grow through an SD host controller (a built-in laptop slot, `/dev/mmcblk*`), not that reader.
   `grow-rootfs.md` has the other reason to avoid USB readers.

## The card will not mount: `Failed to get valid F2FS checkpoint`

Seen 2026-09-10. The symptom, from the Pyra's own boot:

    F2FS-fs (mmcblk3p2): invalid crc_offset: 295978
    F2FS-fs (mmcblk3p2): invalid crc_offset: 0
    F2FS-fs (mmcblk3p2): Failed to get valid F2FS checkpoint
    mount: mounting /dev/mmcblk3p2 on /root failed: Structure needs cleaning
    Failed to mount /dev/mmcblk3p2 as root file system.

The initramfs then drops to a BusyBox shell, which is statically linked and
works fine, so the machine is not dead and the card can be examined in place.

### It is the card reader, and it happened weeks ago

`295978` is not a plausible offset inside a 4 KB block. Reading the raw block
tells you why: it starts `55534243`, which is ASCII `USBC`, the USB Bulk-Only
Transport command wrapper signature, followed by a transfer tag. That is a USB
bridge chip's own protocol structure sitting where filesystem metadata belongs.

`pyra-verify-card-metadata.sh` counts them. On this card there were 85, spread
across the checkpoint packs, the segment table and the node address table, with
tags running in one unbroken sequence. One sustained write, through a bad USB
reader, into the metadata area of the grown filesystem. `grow-rootfs.md` has the
prevention, which is to do that write through a real SD host controller and to
run the check afterwards.

**The corruption is on the card, not in the reading.** Confirmed by reading the
same four blocks through three independent paths, which agreed byte for byte:
the Pyra's own MMC controller, the USB reader on two different ports, and a
laptop's built-in SDHCI slot.

### What can be recovered, and what cannot

**The checkpoint can be.** f2fs writes each checkpoint block twice, once at the
start of its pack and an identical copy at the last block of the pack. Where the
leading block is corrupt the trailing copy is usually intact, and copying it
back over the leading one restores a valid checkpoint:

    # blocks 519 and 1031 are the trailing copies of the packs at 512 and 1024
    sudo dd if=/dev/sdX2 of=/tmp/cp.bin bs=4096 skip=1031 count=1 iflag=direct
    sudo dd if=/tmp/cp.bin of=/dev/sdX2 bs=4096 seek=1024 count=1 \
            conv=fsync,notrunc oflag=direct

Verify a candidate before writing it: a real checkpoint block has the value 4092
at byte offset 164, and a CRC32 at that offset, seeded with `0xF2F52010` and
computed over the preceding 4092 bytes, that matches what is stored there.

**The node address table mostly cannot.** It has two copies too, selected by the
checkpoint's `nat_bitmap`, with a block at address A pairing with A plus or
minus half the NAT span. But a block whose partner was never written holds
zeros, which is no use. Of 59 corrupt NAT blocks here, 25 had an intact partner
and 34 had an empty one. Each block maps about 455 inodes, so even a perfect
reconstruction left roughly 15,000 of 148,754 inodes unmapped, and those files
come back without names or not at all.

**`fsck.f2fs -f -y` is not the answer on its own.** With the checkpoint restored
it runs to completion, 31 minutes on this card, and fixes the segment table. It
cannot invent the missing node table entries, so the root inode stays
unreachable and the mount then fails with `Failed to read root inode` instead.

### What to do

Reflash. The image, the twelve fixes, the grow and the verification are all
scripted in this repository, so a rebuild is bounded work with a known outcome,
while this recovery is not. Image the card first if anything on it matters, and
do the rewrite through an SD host controller rather than the reader that caused
it.

### A trap worth knowing

If the card was in a USB reader that cannot write reliably, writes will appear
to succeed and silently not land. Always read the block back and compare after
writing. On this card, a checkpoint block written through the USB reader read
back unchanged three times running, and the identical write through a laptop's
SD slot landed first time.
