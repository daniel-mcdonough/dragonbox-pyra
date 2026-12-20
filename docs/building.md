# Building the display stack from source

> **Type: instructions.** Steps to follow.

Written 2026-09-10, against the trixie card and a Linux PC. Both builds below
were run end to end and both succeed.

This document exists because of one question: the display driver wedges inside
a modeset, `troubleshooting.md` mitigates it rather than fixing it, and fixing
it means compiling something. What to compile, and where, is answered here.

---

## First: you probably do not need to compile anything yet

The hang has never been located, only observed. Compiling before it is located
means guessing at which of two components to patch, and one of them takes ten
seconds to rebuild while the other takes a reboot to test.

**The X log's last line before a hang is one function call away from the kernel.**
In the driver source, `src/drmmode_display.c:404`:

    INFO_MSG("preparing to set mode: %d %d %d %d %d\n", ...);

    err = drmModeSetCrtc(drmmode->fd, drmmode_crtc->crtc_id, ...);

That is a single ioctl. There is no loop between the message and the call, and
nothing else runs in between. So when the log stops after that line and `Xorg`
spins at 99% in state `R` and will not take `SIGKILL`, **it is spinning inside
`DRM_IOCTL_MODE_SETCRTC` in the kernel**, in `omapdrm` or `omapdss`. The
userspace driver is a bystander. Rebuilding it cannot fix this.

**`/proc/PID/stack` cannot supply it, despite `CONFIG_STACKTRACE=y`.** ARM's
`__save_stack_trace` in `arch/arm/kernel/stacktrace.c` returns immediately for
any task other than the caller when `CONFIG_SMP` is set, with a comment saying
it cannot guarantee the task is not running on the other CPU. This kernel is
SMP, so that file is always empty here. Tested on the running unit, on a
healthy X server, before relying on it.

**sysrq does supply it.** `echo l > /proc/sysrq-trigger` sends an NMI to every
CPU and dumps the symbolised backtrace of whatever is running on each, which is
precisely the spinning thread. Confirmed working on this unit, cross-CPU:

    echo 1 | sudo tee /proc/sys/kernel/sysrq     # debugging-dumps bit is off by default
    echo l | sudo tee /proc/sysrq-trigger
    sudo dmesg | tail -60

The machine stays reachable over SSH during a hang, because only X is stuck, so
this can be run while it is happening. `pyra-modeset-hang-trap.sh` automates
all of it: it provokes the hang, notices within about three seconds, takes five
sysrq samples a second apart, and reboots.

### Reproducing it on purpose

`pyra-modeset-hang-trap.sh` runs on the Pyra and does the whole cycle. It arms
sysrq, starts a watchdog, runs `x11perf` in rounds, and fires when `Xorg` is
burning a whole core with `OMAP DISPC` interrupts stopped — confirmed by asking
the X server a question and getting no answer, so a merely busy server is not
mistaken for a wedged one. Then it captures and reboots, which is both the
recovery and the thermal protection.

    sudo ./device/pyra-modeset-hang-trap.sh --selftest    # prove the capture, hang nothing
    sudo ./device/pyra-modeset-hang-trap.sh               # provoke it for real

Run the self-test first. It is what caught the `/proc/PID/stack` problem above,
on a healthy machine, rather than during the one chance to collect the evidence.

Two measurements from 2026-09-10 worth knowing before running it:

- **The DPMS mitigation does not close this path.** With
  `30-pyra-no-dpms.conf` in place and `xset q` reporting DPMS disabled, one
  seven-test `x11perf` run still provoked **36 modesets**. `x11perf` toggles
  DPMS itself, and the server's zeroed blanking timers do not stop it.
- **The hang is a race, and a rare one now.** About 500 modesets were forced on
  2026-09-10, with compositing both off and on, without a single wedge. The two
  hangs on record happened inside runs of about fourteen. The `DSI VC busy`
  error reproduces constantly, 288 times across those runs, so the race is
  being hit and the wedge is a rare branch of it. Something about the state of
  the machine on the day of the two hangs has not been identified yet.

**The stock kernel has no lockup detector.** `CONFIG_SOFTLOCKUP_DETECTOR` and
`CONFIG_DETECT_HUNG_TASK` are both unset, which is why a core spinning for
minutes produces no kernel message at all. Turning them on is a config change,
not a patch, and it makes the kernel print the offending stack by itself after
20 seconds. That is the cheapest first build to make.

---

## Which container, and why not an armhf one

An emulated armhf container works and is the obvious answer, but it is the
wrong one for the kernel. `qemu-user` costs roughly an order of magnitude, and
a 5.6 kernel with this config is around 5,000 objects.

**Cross-compile instead.** A Debian **amd64** container with
`crossbuild-essential-armhf` runs the compiler natively on the PC and emits
armhf, with no emulation anywhere. The full kernel takes about five minutes on
sixteen cores. The same tree built natively on the Pyra's two Cortex-A15s would
take hours, and building it in an emulated container would take longer still.

Which suite matters, and the two builds do not want the same one:

| Build | Container | Why |
| --- | --- | --- |
| the X driver | `debian:trixie` | must match the X server ABI on the card |
| the kernel | `debian:bookworm` | 5.6 does not build with gcc 14. Bookworm's gcc 12 is what upstream used |
| `funkeymonkey-pyrainput` (fix 29) | `debian:trixie` | links against the card's libstdc++ |

The kernel source package agrees: its `Maintainer:` field reads
`pyra <pyra@nspawn-bookworm-armhf>`, so upstream builds it in a bookworm
container too.

`pyra-crossbuild.sh` does all of this. It needs `docker` on the PC and nothing
else — no toolchain installed on the host, no `binfmt` registration, no qemu,
and nothing whatsoever installed on the Pyra. It asks docker for the host's own
platform, because a local tag such as `debian:trixie` can be left pointing at
an armhf image by some unrelated `docker pull`, and the build would then run
under qemu without saying so (found 2026-11-21).

`./pc/pyra-crossbuild.sh pyrainput` builds fix 29's
`funkeymonkey-pyrainput_0.1.19+pyra2_armhf.deb` into `pyrainput/` of the work
tree and prints its SHA-256; it should match the `PYRAINPUT_SHA256` pinned in
prep (`fixes.md`, fix 29). About 4 minutes, most of it apt in the container.

---

## Where the source is

Both source packages are in the Pyra repository, and both were verified against
its `Sources` index over HTTPS:

| Package | Version | Upstream |
| --- | --- | --- |
| `xserver-xorg-video-armsoc-omap5` | 0.6 | `github.com/julbouln/xf86-video-armsoc-omap5` |
| `linux-5.6.19-pyradef` | 5.6.19-pyradef-10 | letux/Pyra tree, 195 MB orig tarball |

`pyra-crossbuild.sh` pins the SHA-256 of each `.dsc` and lets `dpkg-source`
verify the tarballs against it when it unpacks, so the whole chain is checked
from one pinned hash.

There is no `deb-src` line for the Pyra repository in the image, so
`apt-get source` does not work as shipped. The script fetches the `.dsc` and
its tarballs directly instead.

---

## The X display driver

    ./pc/pyra-crossbuild.sh ddx

About two minutes, most of it `apt`. Output is
`xserver-xorg-video-armsoc-omap5_0.6_armhf.deb` plus a `-dbgsym` package, in
`../dragonbox-pyra-build/ddx/`.

It is a genuine compile from the nine `.c` files under `src/`, not a repack of
a prebuilt object. The resulting `omap5_drv.so` is the same size as the
installed one and differs only in bytes, which is what a newer compiler on the
same source should produce.

This is the driver to rebuild for anything **above** the ioctl: the EXA
fallback counting in `improvements.md` item 4, extra instrumentation around the
modeset, or a timeout wrapper. It is not the driver to rebuild for the hang
itself.

**Nothing here patches it, and the machine does not run this build.** The
installed driver is the distribution package from the Pyra repository, and it
is meant to stay that way; this target exists so that future work has a way in.
The fix this project made for the X server's startup crash is a configuration
change, fix 39, which gives the X server glvnd's `libEGL` (fix 4 turned GLX off
before it). If you are trying to reproduce the
machine rather than experiment on it, skip this section entirely.
Checked on 2026-09-11: `omap5_drv.so` on the device is the 2023 file from
`xserver-xorg-video-armsoc-omap5 0.6`, not the one built here.

Install and roll back, with the X server stopped:

    sudo systemctl stop lightdm
    sudo dpkg -i xserver-xorg-video-armsoc-omap5_0.6_armhf.deb
    sudo systemctl start lightdm

    # back to stock
    sudo tar xzf /pyra-stock-backup/xorg-drivers.tar.gz -C /

---

## The kernel

### Which kernel ships

**`5.6.19-m4-kbdled` is the shipped kernel** (owner decision, 2026-10-29):

    ./pc/pyra-crossbuild.sh kernel-m4-kbdled     # kernel/m4-kbdled-kernel.tar.gz

It carries all of `patches/` (including 0048-0049, the late root mount),
`0007` from `experiments/thermals-and-frequency/` (five steps below the rated
1.5 GHz, so the ceiling is unchanged), the M4 stack, the AESS audio series,
`0034` (SGX idle), the keyboard light as an LED and the jack-detect patches.
It does not carry `0008`, the 2 GHz overclock. Its config turns off
`CONFIG_FW_LOADER_USER_HELPER_FALLBACK` (the `-NAME` entry in its
`pyra-crossbuild.sh` target; the build fails if it comes back on), which is
shape B of the late root mount (`troubleshooting.md`). `docs/kernel-changes.md` has
the full table. `pc/pyra-push-kernel.sh` sends its tarball by default, the
release workflow builds it, and prep installs it into slot `l5` as the base
(fix 19, `fixes.md`), from the pinned release download or `--kernel FILE`. "The keyboard-LED kernel" below says what to
expect on it.

**Every other `kernel-*` target is a developer build:** `kernel`,
`kernel-debug`, `kernel-fix`, `kernel-c2`, `kernel-freq`, `kernel-oc`,
`kernel-m4`, `kernel-m4demo`, `kernel-m4-uprobe`, `kernel-m4-uprobe-kprobe`,
`kernel-m4-kbdled-sched`, `kernel-m4-kbdled-test`, `kernel-m4-kbdled-44k1` and `kernel-jack`.
`kernel-m4-kbdled-test` is the shipped build under the release name
`5.6.19-m4-kbdled-test`, for trying a patch in a spare slot beside the shipped
kernel (the installer will not install over a running release of the same
name). They stay buildable because the history in this document
and the A/B tests depend on them, but the user docs don't point at them.
Don't hand `kernel-oc` to anyone: its 2 GHz table needs modified cooling
(`known-limitations.md` §2.4). `kernel-c2` hangs the machine.

### Building the stock source

    ./pc/pyra-crossbuild.sh kernel               # zImage, modules, dtbs
    ./pc/pyra-crossbuild.sh kernel bindeb-pkg    # the same, as .debs

About five minutes for a full build on sixteen cores, and seconds for an
incremental one after an edit. The tree is unpacked once into
`../dragonbox-pyra-build/kernel/src/` and built in place afterwards.

Three things about this tree are worth knowing before editing it:

- **`omapdrm`, `omapdss` and the panel driver are built in, not modules.**
  `CONFIG_DRM_OMAP=y`, and `modules.builtin` lists `omapdrm.ko`, `omapdss.ko`
  and `panel-boe-w677l.ko`. So a fix in the modeset path means a whole kernel
  and a reboot to test it. There is no module to swap.
- **The SGX kernel module is in tree.** `pvrsrvkm_omap5_sgx544_116` lives at
  `drivers/gpu/drm/pvrsgx/1.14.3699939/` in this source and rebuilds with
  everything else, so a kernel rebuild does not break the GLES2 path.
- **The shipped `.config` is the one that built the running kernel**, and
  `arch/arm/configs/pyra_defconfig` is beside it. `CONFIG_OMAP2_DSS_DEBUG` and
  `CONFIG_OMAP2_DSS_DEBUGFS` are both off, and turning them on is the other
  obvious instrumentation build.

The build needs `libyaml-dev` and the `openssl` binary in the container beyond
what the source package's `Build-Depends` lists. The script installs both.
Without them the build stops at `scripts/dtc/yamltree.c` and at
`certs/signing_key.pem` respectively.

### A kernel that reports lockups

    ./pc/pyra-crossbuild.sh kernel-debug

Built and staged 2026-09-10. This is the stock source and the stock config with
the lockup detectors turned on and **nothing else changed**, which is the whole
point: the fault it exists to catch is a timing race, so anything that perturbs
timing works against it.

| | |
| --- | --- |
| version | `5.6.19-softlockup` |
| kernel | `kernel/src/arch/arm/boot/zImage` |
| ready to install | `kernel/softlockup-kernel.tar.gz`, 23 MB |
| symbols | `kernel/src/vmlinux`, for resolving addresses out of a report |

The config delta against stock is exactly this and no more:

    CONFIG_DEBUG_KERNEL=y
    CONFIG_LOCKUP_DETECTOR=y
    CONFIG_SOFTLOCKUP_DETECTOR=y
    CONFIG_DETECT_HUNG_TASK=y
    CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=30
    CONFIG_GENERIC_IRQ_DEBUGFS=y
    CONFIG_LOCALVERSION="-softlockup"

Both panic-on-lockup options are off, so it prints and carries on rather than
dying. Two detectors rather than one, because the two plausible shapes of this
fault need different ones: the softlockup detector catches a busy loop, and the
hung-task detector catches an uninterruptible sleep, which is what a missing
timeout in a `wait_for_*` would look like instead.

`GENERIC_IRQ_DEBUGFS` is the odd one out: it has nothing to do with lockups and
costs nothing at runtime. It fills in `/sys/kernel/debug/irq/irqs/<n>`, which
carries an interrupt's enable depth. Without it, an interrupt somebody disabled
and never re-enabled is indistinguishable from one that is armed and idle,
because `handle_edge_irq()` increments the counter in `/proc/interrupts` only
after it has checked whether the interrupt is disabled. The case that made this
worth turning on, a nub that stopped reporting, turned out not to need it: the
interrupt being watched belonged to a different device. The option stays
because it is free and the next question of this shape will be a real one.

One thing to know before editing that block: the whole config sequence is
inside a single-quoted string handed to the container, so a comment there
cannot contain an apostrophe.

`DEBUG_KERNEL` pulls several other debug options on by default, and the build
turns four of them back off: `DEBUG_PREEMPT`, `RCU_TRACE`, `SCHED_DEBUG` and
`DEBUG_MISC`. `DEBUG_PREEMPT` is the one that matters, since it adds work to
every `preempt_disable`. The build checks all of this and refuses to continue if
any of it fails to stick, rather than quietly producing a kernel that does not
do what it says.

**What it buys, and what it does not.** After 20 seconds of a spinning core
the kernel prints `BUG: soft lockup - CPU#N stuck for Ns!` with the symbolised
backtrace of the spinning thread, into `dmesg`, by itself. The stock kernel
cannot produce that at all, and the hung-task half of it earned its keep
immediately: it found the two SD workers that have been stuck since boot on
every boot this machine has ever done.

But it will not catch the display hang, and it is better to know that than to
wait for a report that is not coming. The soft lockup detector does not watch
for a busy CPU. Each core's watchdog timer queues a job on that core's stopper
thread, which is real-time priority; the job updates a timestamp, and a stale
timestamp is what declares the lockup. This kernel is `CONFIG_PREEMPT=y`, so a
kernel loop that does not hold off preemption is preempted by that stopper
thread like anything else and the timestamp never goes stale. The loops the
display hang is now pinned to hold a mutex and nothing more, so they are
preemptible and invisible to it.

For that fault the capture is `echo l` to sysrq while the machine is still
hung, which is what `pyra-modeset-hang-trap.sh` does and what
`troubleshooting.md` describes.

### Installing it

Nothing here touches the stock kernel. `/boot` has 195 MB free and this needs
about 27 MB of it.

    scp softlockup-kernel.tar.gz device/pyra-install-debug-kernel.sh pyra@<address>:
    sudo ./device/pyra-install-debug-kernel.sh

`pyra-install-debug-kernel.sh` does everything in this section: it refuses a
tarball that would destroy `/lib`, checks `/boot` has room, extracts, runs
`depmod` and `update-initramfs`, and writes the `user.cfg` entry below by
copying the stock `append` line verbatim rather than retyping it. It re-checks
that `/lib` is still a symlink immediately after extraction and stops before
the entry is written if it is not. Running it twice replaces the entry instead
of stacking a second one.

By hand, it is:

    sudo tar xzf softlockup-kernel.tar.gz -C / --keep-directory-symlink
    sudo depmod -a 5.6.19-softlockup
    sudo update-initramfs -c -k 5.6.19-softlockup

The initrd is not in the tarball and cannot be: it has to be built on the device
against the device's own userspace.

**`--keep-directory-symlink` is not optional.** trixie is usr-merged, so `/lib`
is a symlink to `usr/lib`, and GNU tar extracting an archive that contains a
`./lib/` directory entry deletes that symlink and puts a real directory there.
Every binary then loses its interpreter and nothing on the system can start,
including the shell needed to repair it. An earlier version of the tarball had
exactly that layout and did exactly that to the card on 2026-09-10. The build now stages under `usr/lib` and refuses to produce a
tarball containing a `./lib/` entry, so the flag is belt as well as braces.

Then add this to `/boot/extlinux/user.cfg`, which exists and is empty. The
`append` line is copied verbatim from the stock `l0` entry in `linux.cfg`, with
only the three paths changed:

    label l1
        menu label trixie, kernel 5.6.19-softlockup (lockup detector)
        linux /vmlinuz-5.6.19-softlockup
        append root=PARTUUID=21a4c285-02 console=ttyO2,1500000n8 console=tty0 vram=12M omapfb.vram=0:8M,1:4M omapfb.rotate_type=0 omapdss.def_disp=lcd rootwait twl4030_charger.allow_usb=1 musb_hdrc.preserve_vbus=1 log_buf_len=8M ignore_loglevel earlyprintk drm_kms_helper.fbdev_rotation=8 drm.force_hw_rotation fastboot
        fdtdir /dtb/linux-image-5.6.19-softlockup
        initrd /initrd.img-5.6.19-softlockup

Do not edit `linux.cfg`; it is meant to be regenerated and would lose the entry.

### There is no boot menu on this machine

The entry above is correct and necessary, but you cannot pick it from a menu,
because the Pyra never shows one.

**U-Boot has no display driver.** Booting from this card, the Pyra runs the
card's own U-Boot, from the raw area at the front of the card before
partition 1. The boot ROM tries the card slot before the eMMC, so a card with
a bootloader wins; a 2026 forum claim that the eMMC always boots first
(https://pyra-handheld.com/boards/posts/1725133/) is wrong on this unit, as
pimaster says from the TRM (https://pyra-handheld.com/boards/posts/1724464/)
and as `procedure.md` §5 shows. The card's U-Boot is 2016.11 from the vendor's `u-boot-pyra` 0.1.5 (built 2024-09-11).
The eMMC carries its own copy, which varies by unit: the one tested has a
2016.11 build from December 2020, and units built later may have a newer one.
Search either image for `vidconsole` or `usb_kbd` and nothing comes back, while
`sysboot`, `pxelinux.cfg` and `Enter choice:` are all there (both checked
2026-11-21). So the extlinux menu is
written to the serial console on `ttyO2` and never reaches the LCD. The card's
0.1.5 runs that line at 1500000 baud, like the kernel: its source sets
`CONFIG_BAUDRATE 1500000`, and its changelog says the default moved there in
0.1.5 (read 2026-11-22; not yet watched on the wire). Older builds used 115200:
a forum user reached U-Boot at that rate (https://pyra-handheld.com/boards/posts/1696012/),
and the SPL banner they posted next is the same January 2021 build as the tested
unit's eMMC (https://pyra-handheld.com/boards/posts/1696066/). There is no `usb_kbd` in it either, so even a visible menu could not be
answered from the built-in keyboard.

**And `timeout 30` is three seconds, not thirty.** extlinux timeouts are in
tenths of a second, and U-Boot's `pxe` code follows that convention.

The practical effect is that the machine appears to boot straight into the
stock kernel with no prompt of any kind, which is exactly what it does. To
check any of this yourself:

    # the card is /dev/mmcblk1 when booted from it; the eMMC is /dev/mmcblk0
    sudo dd if=/dev/mmcblk1 bs=512 count=8192 2>/dev/null | strings -n 6 \
        | grep -iE "^U-Boot( SPL)? 20|vidconsole|usb_kbd|sysboot|Enter choice"

**So a test kernel has to be made the default**, and `pyra-boot-kernel.sh` is
what does it:

    sudo pyra-boot-kernel.sh status
    sudo pyra-boot-kernel.sh debug --once    # next boot only
    sudo pyra-boot-kernel.sh debug           # every boot
    sudo pyra-boot-kernel.sh debug l4 --once # another slot, next boot only
    sudo pyra-boot-kernel.sh stock           # back to the base kernel

`--once` replaces the safety the menu was supposed to provide. It arms
`pyra-boot-revert.service`, a one-shot ordered before `sysinit.target` that
puts `default` back to the base kernel (`l0` until `base` names another; see
"Boot slots" below) early in the next boot. A test kernel that boots
gets exactly one boot; forgetting to change it back is not a way to end up
stranded on a debug kernel.

The unit disarms itself when it fires: it runs `pyra-boot-kernel.sh stock`,
and `stock` always disables it, whoever runs it. So on the test boot, and on
every boot after, `status` says "next boot: <base>" and "one-shot revert:
disarmed". Before 2026-11-23 the unit stayed enabled after firing, set the
base to itself on every boot, and `status` kept saying "enabled" until
someone ran `stock` by hand; installing the current script is enough to fix
a card in that state, because the unit runs the installed script.

What `--once` cannot cover is a kernel that never reaches userspace, because
nothing running on the device can. Recover that by putting the card in a PC,
mounting partition 1, and changing one word in `extlinux.conf`. Editing that
file by hand is safe here: `extlinux-update` is not installed and there is no
`/etc/default/extlinux`, so nothing regenerates it.

To remove it later, delete the `user.cfg` entry, `/boot/*-5.6.19-softlockup`,
`/boot/dtb/linux-image-5.6.19-softlockup/` and
`/lib/modules/5.6.19-softlockup/`.

### Boot slots: a base kernel and a fallback

`pyra-boot-kernel.sh` has two entries of its own: the test slot `l1`, which a
plain `debug` selects, and the base, which `stock` and the one-shot revert
return to (`pyra-boot-kernel.sh base` names it, and it is stored in
`/boot/extlinux/pyra-base-label`). Any other slot can be booted once with
`debug LABEL --once`, or every boot with `debug LABEL` or by making it the base.

By default the installer writes `l1`. `--slot LABEL` writes that entry instead
and leaves `l1` and every other entry alone, so the scripts alone can give a
card the kernel it runs every day plus one to fall back to:

    sudo pyra-install-debug-kernel.sh --slot l5 m4-kbdled-kernel.tar.gz  # the everyday kernel
    sudo pyra-install-debug-kernel.sh --slot l4 m4-kernel.tar.gz         # the fallback
    sudo pyra-boot-kernel.sh base l5 && sudo pyra-boot-kernel.sh stock

and `sudo pyra-boot-kernel.sh debug l4 --once` tries the fallback for one boot.
When the base misbehaves, `sudo pyra-boot-kernel.sh base l4 && sudo
pyra-boot-kernel.sh stock` moves the machine to the fallback for good. `l0`, the distro
kernel in `linux.cfg`, stays a third choice either way. The labels above are
the ones the trixie card uses; any lower-case letters and digits will do.

The rules:

- A slot that already exists is replaced where it stands, so the other
  entries keep their order; a new slot goes at the end of `user.cfg`. With no
  `--slot`, `l1` is replaced the same way, which is the old behaviour.
- A label in `linux.cfg` (`l0`) is refused: that file is the distro's.
- `default` in `extlinux.conf` has to be `l1`, the base, or the slot being
  written, as before. Writing the slot the default points at changes what the
  next boot runs, the same as writing `l1` while `l1` is the default.
- The kernel a slot pointed at before keeps its files in `/boot`. The
  installer says whether another entry still boots it, or whether it has just
  lost its last one, and the removal commands it prints leave the files alone
  while another entry boots the same release (on the trixie card `l1` and `l5`
  both boot `5.6.19-m4-kbdled`).
- `debug LABEL` takes any `user.cfg` slot, and `l0`, the first entry in
  `linux.cfg`. It refuses the base (`stock` is what that means) and the other
  `linux.cfg` entries, which are boot modes of the distro kernel rather than
  kernels: `l0h` boots with `init=` a hardware-test script, so systemd never
  runs, the revert never fires, and one boot would become every boot.
- `pc/pyra-push-kernel.sh --slot LABEL` hands the label to the installer, with
  or without `--install`; with no `--slot`, the installer writes `l1` as before.

Checked on the trixie card on 2026-10-29 (`docs/verification-log.md`, both
"installer boot slots" and "a one-boot try of any slot").

### Install it beside the stock kernel, not over it

The build produces `KERNELRELEASE=5.6.19-pyradef`, **the same string the
running kernel uses**, so installing it as is overwrites `/boot/vmlinuz` and
`/lib/modules/5.6.19-pyradef` and leaves no fallback on the card.

Give a test kernel its own name instead. Set `CONFIG_LOCALVERSION` in the tree
to match:

    PYRA_KERNELRELEASE=5.6.19-test ./pc/pyra-crossbuild.sh kernel bindeb-pkg

Then add a second `extlinux` entry. `/boot/extlinux/user.cfg` exists and is
empty, and is the file meant for hand-written entries — `linux.cfg` is
regenerated and will lose anything put in it. Copy the `append` line from
`linux.cfg`'s `l0` entry verbatim, changing only the kernel, initrd and dtb
paths.

**Then select it with `pyra-boot-kernel.sh`, not from the menu.** There is no
menu on this hardware; see above. Use `debug --once` so the machine returns
itself to the stock kernel on the following boot.

If a test kernel wedges the display before the menu is usable, the serial
console on `ttyO2` at 1500000 is already enabled on every boot entry.
It carries the kernel's messages only. Every entry lists `console=tty0` after
`console=ttyO2,1500000n8`, so `/dev/console` is the LCD, and whatever the
initramfs scripts write there (the first-boot grow's progress, for
one) shows on the screen and not on the serial line (measured 2026-11-01).

---

## The patch set, and the kernel that carries it

**A developer build.** The shipped kernel, `5.6.19-m4-kbdled`, carries all of
`patches/` and more ("Which kernel ships" above). This section describes
`kernel-fix`, the build with `patches/` and nothing else, which is what the
first six patches were tested on.

The first six changes in `patches/` are below, plus a seventh, `0033`, added
2026-09-25 (see 7 below). `0040`-`0049` came later and are described in
`kernel-changes.md`. They are applied
in order by `./pc/pyra-crossbuild.sh kernel-fix`, which builds exactly what
`kernel-debug` builds — same source, same compiler, same lockup detector —
and then puts the patches on top. It lands as `5.6.19-fix`, in its own source
tree, so the unpatched `5.6.19-softlockup` build stays reproducible.

    ./pc/pyra-crossbuild.sh kernel-fix

Built, staged, installed and confirmed on hardware 2026-09-11.

| | |
| --- | --- |
| version | `5.6.19-fix` |
| kernel | `kernel/src-fix/arch/arm/boot/zImage` |
| ready to install | `kernel/fix-kernel.tar.gz`, 23 MB |
| symbols | `kernel/src-fix/vmlinux`, for resolving addresses out of a report |

The build reports each patch as it goes, and the result carries all six:

      applied  0001-omapdrm-dsi-bound-the-rx-fifo-drain-loops.patch
      applied  0002-omapdrm-dispc-report-the-runtime-pm-errno.patch
      applied  0003-mmc-txs02612-refuse-phantom-hosts.patch
      applied  0004-mfd-palmas-hold-the-irq-across-suspend.patch
      applied  0005-input-as5013-restart-the-poll-on-resume.patch
      applied  0006-input-tca8418-service-until-the-chip-is-quiet.patch

Install it the same way as the lockup-detector kernel, with
`pyra-install-debug-kernel.sh`. It reads the release name out of the tarball,
so name the tarball you mean — with both of them sitting in `/home/pyra` it
refuses to guess:

    scp ../dragonbox-pyra-build/kernel/fix-kernel.tar.gz pyra@<address>:
    sudo ./device/pyra-install-debug-kernel.sh fix-kernel.tar.gz
    sudo pyra-boot-kernel.sh debug --once

`pc/pyra-push-kernel.sh` does the copy, and with `--install --reboot` the whole
sequence, which is worth having once you are rebuilding often:

    ./pc/pyra-push-kernel.sh --install --reboot pyra@<address>

It reads the release name out of the tarball the same way, adds
`--replace-running` by itself when that name matches what the device is running,
waits for the machine to come back and checks that it came back on the kernel
you just sent. Without `--install` it copies and stops, and prints the command
to finish by hand.

A rebuilt kernel keeps the same release name, so reinstalling one while
running it collides with the module tree you are using. That is refused by
default. While iterating on patches, which is the case where you want it
anyway, pass `--replace-running` and reboot straight afterwards.

There is one test slot in the boot configuration, `l1`, and installing points
it at the kernel you just installed. The older test kernel's files stay in
`/boot` but drop out of the configuration, so going back to it means running
the installer again with its tarball. The stock kernel is never touched and
stays the default.

The patch step is idempotent. A patch already present in the tree is reported
as `already` and skipped, one that will not apply stops the build rather than
producing a kernel that is missing a fix it claims to have.

### 1. Bound the two DSI receive-FIFO drain loops

`0001-omapdrm-dsi-bound-the-rx-fifo-drain-loops.patch`. This is the candidate
fix for the modeset hang, and the reasoning is in `troubleshooting.md`.

`dsi_vc_flush_receive_data()` and `dsi_vc_flush_long_data()` spin on a status
bit with no iteration limit and no timeout. They are the only unbounded
busy-waits left anywhere in the modeset path, they are reached from every DCS
write the panel driver makes while the display is being enabled, and a loop
there never reaches a signal check. The patch caps both at 256 reads and lets
the callers' existing `-EIO` paths unwind.

**How to know it worked.** You cannot prove a negative here, but you can watch
for the give-up message, which is new and appears only in the case that used
to hang:

    sudo dmesg | grep "rx fifo will not drain"

If that line ever appears, the diagnosis was right and the machine survived
something that previously needed a reboot.

### 2. Print the error the display controller is failing with

`0002-omapdrm-dispc-report-the-runtime-pm-errno.patch`. Evidence, not a fix.

`dispc_runtime_put()` fired twice in 1587 modesets, from the atomic commit
worker, and the assertion was bare, so the return value that would identify
the failure was thrown away. `-EBUSY` or `-EAGAIN` would mean the device
simply declined to idle, which is unremarkable; anything else would mean the
suspend callback itself failed.

Worth pairing with a look at what runtime PM thinks, across a modeset:

    watch -n0.5 cat /sys/devices/platform/44000000.ocp/*/*/58000000.dss/power/runtime_status

### 3. Stop the mux driver registering hosts it cannot reach

`0003-mmc-txs02612-refuse-phantom-hosts.patch`. This is the fix for suspend.

`drivers/mmc/host/txs02612.c` fails to find its controller, says so, and then
registers two card hosts regardless because of a forced condition someone left
in. Deleting `1 || ` is the whole change. The sysfs `switch` control that
selects between the eMMC and the second card slot is created earlier in the
same function, so it survives. `CONFIG_MMC_TXS02612=y`, so there is no module
to blacklist and this genuinely needs a rebuild.

**How to know it worked.** Boot it and look for the two hosts:

    ls /sys/class/mmc_host/          # expect mmc1 and mmc2 to be gone
    ps -eo stat,comm | grep '^D'     # expect no kworker stuck in D state

then unmask the sleep targets and try to suspend.

### 4. Stop the PMIC's interrupt storming on every resume

`0004-mfd-palmas-hold-the-irq-across-suspend.patch`. This is the fix for the
noise on resume.

The Palmas interrupt is left enabled across suspend because it is a wakeup
source, and `resume_device_irqs()` hands it back one phase before runtime power
management is restored on the i2c controller it has to talk to. Every register
read in that window returns `-EACCES`, so the handler cannot acknowledge a
level interrupt it cannot read, and the line re-fires until the bus comes back.
The patch gives the driver suspend and resume callbacks that hold the interrupt
off over exactly that window. `troubleshooting.md` has the full chain.

**How to know it worked.** Count deliveries rather than log lines, across one
suspend:

    awk '/ palmas$/{print $2+$3}' /proc/interrupts
    sudo pyra-sleep-test.sh --mode mem --seconds 20
    awk '/ palmas$/{print $2+$3}' /proc/interrupts

Expect a difference of about two, and no `Failed to read IRQ status` in
`dmesg`. Before the patch, the same wake gave 233 deliveries and 231 messages.

**The power button still wakes the machine.** This was the one thing the patch
could plausibly have broken, since it holds off the interrupt the button arrives
on. Confirmed on 2026-09-11: suspended to RAM, woken by the button, with the
button's delivery count moving by one across the wake.

### 5. Bring the mouse nubs back after a suspend

`0005-input-as5013-restart-the-poll-on-resume.patch`. Without it the first
suspend of the session kills both nubs until something reopens the input
device.

The device tree wires no interrupt to the joystick chips, so the driver falls
back to a 25 ms poll, which is then the only thing that ever reads them. The
suspend callback cancels that poll because i2c is unusable while suspended. The
resume callback re-enables an interrupt that does not exist and never restarts
the poll. The patch schedules it again, guarded so that a suspend before
anything has opened the device does not start a poll the driver would never
have started.

**How to know it worked.** The nubs' i2c controller carries almost nothing
else, so its interrupt rate says whether the poll is running, and you do not
need to touch the nub to read it:

    a=$(awk '/48072000.i2c/{print $2}' /proc/interrupts); sleep 2
    b=$(awk '/48072000.i2c/{print $2}' /proc/interrupts); echo $(( (b-a)/2 ))

About 450 a second means the poll is alive. Read it before a suspend and after
the resume: both should say about 450. Before the patch the second reading is
exactly zero, and stays zero until `sudo systemctl restart pyrainput`.

### 6. Stop the built-in keyboard going silent

`0006-input-tca8418-service-until-the-chip-is-quiet.patch`. Without it the key
matrix controller can be left holding its interrupt line asserted with
keystrokes queued, after which no further interrupt is possible and the
keyboard is dead with nothing in the log.

The line is edge triggered in the device tree but the chip drives it as a
level, so the driver gets one chance per edge to empty it. A key pressed
between the last queue read and the acknowledgement wastes that chance. The
patch keeps servicing until the chip reports nothing pending, and does the same
once at the end of probe, because the chip keeps its queue across an unbind and
the old startup path never cleared it.

`0050-input-tca8418-service-the-chip-on-resume.patch` closes the other way
in. The driver had no resume callback, and a key that changes state while the
machine is asleep raises its edge when nothing is listening for it, so the
chip comes out of the suspend already asserting. The patch services the chip
on resume, with the interrupt disabled so a running handler and the callback
never read the queue at once. `kernel-5.6.19-r1` has 0006 alone; 0050 ships from
`kernel-5.6.19-r2`.

**How to know it worked.** Press keys and watch the count move:

    grep tca8418 /proc/interrupts

A count frozen while you type is the fault. For 0050, hold a key, suspend with
an RTC wake, and let go while it sleeps:

    sudo rtcwake -m no -s 45
    sudo systemd-run --on-active=3 --timer-property=AccuracySec=100ms systemctl suspend

After the wake the count should rise on the first key, and
`sudo i2cget -f -y 1 0x34 0x02` should read `0x00`. Without 0050 it reads
`0x01` and the keyboard is dead. Without the `AccuracySec`, systemd may start
the suspend up to a minute late, after you have already let go.
Tested 3 of 3 on 2026-11-11 (`verification-log.md`). `device/pyra-keypad-rescue` clears it on a
machine not yet running this kernel.

### 7. Kprobes that do not panic the kernel

`0033-arm-kprobes-avoid-fortify-panic-when-copying-optprobe-template.patch`,
a clean backport of upstream `9fa2e7af3d53a` (ARM: 9019/1, v5.10), taken from
letux-kernel unmodified. It is numbered 0033 only because 0007–0032 are taken
by the experiment directories, which are gathered into the same flat directory
at build time. It touches nothing they touch, so the order does not matter.

Without it, the first kprobe the kernel optimises hits `fortify_panic`:
`detected buffer overflow in memcpy`, then `kernel BUG at lib/string.c:1129`.
The optprobe template's start label is declared as one 4-byte opcode, and
`FORTIFY_SOURCE` believes the declaration. The copy is really about 100 bytes
and entirely legal. Any 32-bit ARM kernel with both `OPTPROBES` and
`FORTIFY_SOURCE` has it; the OMAP5 has nothing to do with it. Every kernel
here has both options. Hit on `5.6.19-m4` on 2026-09-25, from `kprobe_events` on
pvrsrvkm functions. The dying task held the kprobe mutex, so every later kprobe
access hung until a reboot.

**On a kernel without it**, run this before placing any kprobe. Probes then
run unoptimised (a breakpoint trap instead of a branch), which is slower but
safe:

    echo 0 | sudo tee /proc/sys/debug/kprobes-optimization

**How to know it worked.** On the patched kernel, leave that sysctl at 1, place a
probe, and read `/sys/kernel/debug/kprobes/list`: the entry is tagged
`[OPTIMIZED]` and nothing appears in `dmesg`.

**Confirmed 2026-09-25** on `5.6.19-m4-uprobe-kprobe`, the first kernel built with
it. The four pvrsrvkm kprobes that had BUG()ed `5.6.19-m4` were all listed
`[OPTIMIZED]`, with optimisation left on, fired under tracing, were removed cleanly,
and left nothing in `dmesg`.

## The experiment kernel, and why it is not in the patch set

**A developer build.** Not shipped.

**Tried on 2026-09-12, and it hangs the machine within two minutes.**
`experiments/c2-idle/RESULT.md` has the evidence. Everything below still
describes how to build and boot it, because that machinery is what any future
experiment will use, but do not run this one expecting a working computer.

One more change exists, in `experiments/c2-idle/` rather than in `patches/`,
and it gets its own build target and its own release name:

    ./pc/pyra-crossbuild.sh kernel-c2

That builds the six-patch kernel plus `0007`, and lands it as `5.6.19-c2`, in
its own source tree at `kernel/src-c2`. Everything in `patches/` is carried, so
this is the fix kernel with one experiment on top, not a different kernel.

**What it changes.** This kernel tree removes OMAP5's second cpuidle state with
two bare `#if 0` blocks and no comment, leaving the processor with only
wait-for-interrupt and the whole subsystem powered. Mainline does not do that,
now or in 5.6. The patch takes the blocks out. `docs/improvements.md` item 12
has the reasoning and the measurement upstream reported when the state was
added.

**Why it is separate.** A silent `#if 0` around a low-power state is what
somebody leaves behind when they find that it hangs. Keeping it out of
`patches/` means the fix kernel cannot inherit it by accident, and the separate
release name means both are installed and bootable at once.

**How to run it without losing the machine.** There is one test boot slot, so
installing this takes the slot the fix kernel is using. Install it, then arm a
single boot rather than making it the default:

    ./pc/pyra-push-kernel.sh \
        --tarball ../dragonbox-pyra-build/kernel/c2-kernel.tar.gz \
        --install pyra@<address>
    ssh pyra@<address> 'sudo pyra-boot-kernel.sh stock'
    ssh pyra@<address> 'sudo pyra-boot-kernel.sh debug --once'
    ssh pyra@<address> 'sudo systemctl reboot'

The one-shot arms a service that puts the default back to the stock kernel
early in the next boot, so a machine that hangs after some idle time comes back
on the stock kernel when you power-cycle it. A kernel that never reaches
userspace at all is the case this does not cover; that one needs the card in a
PC.

**How to know whether it helped.**

    ./pyra-idle-profile.sh 3600

on each kernel, on an idle machine, on battery. It prints the idle states the
kernel offers, how often each was entered and how much of the window was spent
in it, and what the battery did meanwhile. It refuses to pretend the power
figures mean anything while the charger is connected.

**Going back.** Reinstall the fix kernel's tarball, which points the test slot
at it again, and set the default back:

    ./pc/pyra-push-kernel.sh --install pyra@<address>
    ssh pyra@<address> 'sudo pyra-boot-kernel.sh debug'

## The two frequency kernels

**Developer builds.** Not shipped. The shipped kernel carries `0007` but not
`0008`.

Added 2026-09-12, from `experiments/thermals-and-frequency/`. Neither has been
booted. They use the same machinery as the experiment above, so everything in
that section about one-shot boots and going back applies unchanged; only the
tarball names differ.

    ./pc/pyra-crossbuild.sh kernel-freq    # 5.6.19-freq, the fix set plus 0007
    ./pc/pyra-crossbuild.sh kernel-oc      # 5.6.19-oc,   the same plus 0008

Both are the fix kernel with a device tree change on top, in their own source
trees at `kernel/src-freq` and `kernel/src-oc`. What they change is one
property: the CPU operating points on `cpu@0`.

**Why two and not one.** `0007` adds five frequency steps between the six the
board ships with, at the voltages the board already uses either side of them,
and raises no ceiling. `0008` raises the ceiling to 2 GHz, past the part's
1.5 GHz rating, on voltages measured on somebody else's unit. Those are not the
same risk and they answer different questions, so they are not the same build.
The one worth running first is `kernel-freq`, against item 1 of
`improvements.md`: the governor's complaint is partly that 250 MHz is the
smallest step it has.

**Watch `/boot`.** It was 41% used with three kernels installed. Each of these
is a fourth and a fifth, and there is one test boot slot, so installing either
takes the slot whatever is in it was using.

**`kernel-oc` alone is not an overclock.** The extra points exist but
`pyra-thermal.sh` on the device caps the maximum frequency, and it caps it at
1500. Leave it capped on the first boot: that way the device tree is tested
before anything actually runs faster, which is one variable rather than two.
The directory's README has the rest, including a defect in the published
example of that script that raises the hot-battery charge current more than
threefold.

## The M4 kernel

**A developer build.** Not shipped; the shipped kernel is built on it.

Added 2026-09-20, from `experiments/m4-ipu/`. **Booted, and both Cortex-M4s
have run code on it.** Same machinery as the two above; only the tarball name
differs.

    ./pc/pyra-crossbuild.sh kernel-m4      # 5.6.19-m4, in kernel/src-m4

It is the fix kernel plus four patches and seven config symbols: a backport of
v5.9's device tree `omap_remoteproc` driver, the SoC-level `ipu` and `dsp`
nodes, this board's carveouts and enablement, and a fix for an upstream
`omap-iommu` bug that sleeps while holding two spinlocks. Like the frequency
kernels it starts from `patches/` 0001–0006, so everything `docs/` records
about the display, suspend, the nubs and the keyboard still holds and the M4
work is the only thing that changed.

`docs/m4-ipu.md` is the whole story, including the firmware that runs on the
cores and why it needs no TI toolchain. Two things worth knowing before
building it:

**`OMAP_REMOTEPROC=m` does not keep the cores untouched at boot.** udev loads
the module from the device tree modalias, the driver probes, and `auto_boot` is
true — so once `omap5-ipu-fw.xem4` exists in `/lib/firmware`, both M4s start
during every boot with nothing typed. `pyra-install-debug-kernel.sh` writes a
`modprobe.d` blacklist for it when the kernel has the module, and the M4
scripts load it on request.

**Do not give the IPU a timer.** The obvious template, `omap5-uevm.dts`, gives
it `ti,watchdog-timers = <&timer9>`, and timer9 on a Pyra is the display
backlight PWM. The backlight wins that fight, so the screen is never at risk;
what you get is `-EBUSY` when starting the processor, with nothing to connect
it to a backlight.

### Watch /boot, and prune it

`/boot` is 238 MB and four kernels are installed on this card — stock, `fix`,
`freq` and `m4`. Each install needs about 17 MB there plus an initrd of 13 MB,
and **a kernel that drops out of the boot configuration keeps its files** — there is one test slot, so the kernel it used
to point at becomes invisible rather than removed. That is how this card
reached 68% used with an orphaned `5.6.19-softlockup` in it.

To find orphans, compare what is installed against what anything boots:

    ls /boot/vmlinuz-* | sed 's|/boot/vmlinuz-||'
    sudo grep -h 'linux /vmlinuz' /boot/extlinux/*.conf /boot/extlinux/*.cfg

Removing one is five paths, and the `dtb` directory is the one people forget —
it is another 7 MB in `/boot`:

    REL=5.6.19-something
    sudo rm -f  /boot/{vmlinuz,initrd.img,System.map,config}-$REL
    sudo rm -rf /boot/dtb/linux-image-$REL /usr/lib/modules/$REL

Check first that it is neither `uname -r` nor named in any boot entry. It is
reversible as long as the build tarball is still on the PC, which costs no
recompile.

**The installer's space check used to be wrong about this**, and said so in a
way that sent you to delete kernels you did not need to. It charged `/boot` for
the whole uncompressed tarball, but only `./boot/` lands there — for the M4
kernel that is 17 MB of 54, the other 36 being modules bound for the root
filesystem. It now measures each half against the filesystem it actually lands
on, and checks the root one too, which nothing did before.

## The keyboard-LED kernel

**The shipped kernel.** `5.6.19-m4-kbdled` is `5.6.19-m4-uprobe-kprobe` (same patches, same config,
checked by diff) plus one device-tree change,
`experiments/kbd-led/0035-arm-dts-pyra-make-the-keyboard-light-an-led.patch`.
The change declares the keyboard light as a `pwm-leds` LED,
`/sys/class/leds/pyra::kbd_backlight`, instead of a second `pwm-backlight`.
With that, `/sys/class/backlight` holds only the panel, and desktop software
stops finding the keyboard when it looks for the screen. The why, the
measurements and what it breaks are in `reports/pyra-kernel-kbd-backlight.md`.

    ./pc/pyra-crossbuild.sh kernel-m4-kbdled
    ./pc/pyra-push-kernel.sh --install --tarball ../dragonbox-pyra-build/kernel/m4-kbdled-kernel.tar.gz

It changes only the V5.3 board file,
`omap5-letux-cortex15-v5.3+pyra-v5.3.dts`, so the other board revisions'
device trees in the same build are unchanged. The node it replaces lives in
`pyra-mainboard-common.dtsi`, not in `letux-lc15-evm-v1.0.dtsi`, which has a
node of the same name with a different period and different pins. The first
build of this patch copied the wrong one, and dtc caught it.

Installed in `l1` and booted twice on 2026-09-26. **Since then it is the
default**: it has its own entry, `l5` (a copy of the `l1` entry, the same way
`m4` got `l4`), and `l5` is the base kernel that `pyra-boot-kernel.sh stock`
and the one-shot revert return to. `l4` (`m4`) is still there as the
fallback: `sudo pyra-boot-kernel.sh base l4 && sudo pyra-boot-kernel.sh stock`.

`l1` and `l5` boot the same files. The next test kernel installed into `l1`
repoints `l1` and leaves `l5` alone. The removal commands the installer prints
check for that: while another entry boots the same release they say to keep
the files.

What to expect on it:

- The stock Fn keyboard-brightness script, `pyra-brightkey.sh`, hard-codes
  `/sys/class/backlight/keyboard-backlight`, which is gone. Prep's fix 15
  points the keys at `pyra-kbdlight.sh`, which drives the LED in the same nine
  steps as before (`fixes.md`); the `pyra-backlight` applet does too.
- MATE's power manager now reaches the keyboard light through UPower and
  applies its stock keyboard settings, whatever `backlight-enable` says. On
  battery it halves the light at each power change, cuts it by 75 % when idle
  and puts its 50 % back on the next touch, overriding a level set with the Fn
  keys or the applet. Prep's fix 20 turns that off with
  `kbd-backlight-battery-reduce false`; on AC MATE leaves the light alone
  unless "Dim display when idle" is ticked (`procedure.md` §8, measured
  2026-10-31).
- The light starts off on the first boot, and after that systemd restores
  the saved level.
- `palmas-gpadc` logs one failed conversion about 26 s into every boot of
  this kernel, and did not on the five boots before it. Not traced; the ADC
  reads normally afterwards.

To make room for it in `/boot`, the files of `5.6.19-m4-uprobe` were removed
there. No boot entry used them any more, and
`../dragonbox-pyra-build/kernel/m4-uprobe-kernel.tar.gz` reinstalls them.
Its modules are still in `/usr/lib/modules`.

## The release image in CI

`.github/workflows/release-image.yml` builds the release image on a hosted
`ubuntu-24.04` runner. It runs by hand only (`workflow_dispatch`), and its
build step is the same command as on a PC:

    sudo env PYRA_VENDOR_7Z=<archive> ./pc/pyra-image-build.sh --out <name>.img \
        -- --release --grow-on-boot --kernel <m4-kbdled-kernel.tar.gz>

The workflow adds only what a PC already has: the host tools, the vendor
archive, and the kernel tarball. The vendor archive is downloaded from the URL
in `pc/pyra-vendor-image.sh` and cached under its pinned SHA-256. The build
script checks the archive and the image inside it, as it does on a PC. The
kernel is the `kernel-m4-kbdled` artifact of a Kernel release run, and the
workflow's one input is that run's ID: not a tag or release name, which the
artifact download cannot find. Give the run that built the release prep pins
(`kernel-5.6.19-r5`, run 45958723755; r4 was run 45350444408, r3 run 44223360396, r2 run 43135826496, r1 run 42940820801), so prep reports the tarball as that
release rather than "a local build". Taking the pinned release's asset instead
of a run ID is not done yet.

The workflow's result is a workflow artifact. It holds the image compressed with
`xz -6`, the build script's `.sha256` of the uncompressed image (for
`sha256sum -c` after `unxz`), a `.sha256` of the `.xz`, the `.info` manifest,
and the prep and fsck logs. On 2026-11-01, `xz -T0 -6` brought a 6 GiB release
image to 936 MB in 90 s on the build PC (measured). That is under GitHub's
2 GiB limit for a release asset, so the image is hosted as a GitHub release.

The workflow passes no `--backlight`, so prep downloads the pinned
pyra-backlight release (fix 22) and, since the vendor image lacks it,
`gir1.2-matepanelapplet-4.0` from Debian, both checked against their SHA-256s.
The runner needs network for both, as it does for the vendor image.

It passes no `--settings` either, and should not: the image gets pyra-settings
and the pyra-hacks fork only from prep's pins (fix 26), never from a `.deb` the
workflow hands prep, which no checksum in the repository would cover. Prep pins
pyra-settings v0.19; if an image ends up without it, the build step prints a
warning. pyra-sound (fix 27) comes from prep's pin the same way (v0.4), with
the same warning. The `.info` names the versions prep installed
(`installed_pyra-backlight=`, `installed_pyra-settings=`, `installed_pyra-hacks=`,
`installed_pyra-sound=`,
read from the image's dpkg status), so a download is recorded as well as a file.

**Publishing it.** Give the run a second input, `release_tag`, named
`image-<name>` (for example `image-2026.11-r1`):

    gh workflow run release-image.yml -f kernel_run_id=<ID> -f release_tag=image-<name>

A second job, the only one allowed to write to the repository, checks the
`.xz` against its `.sha256` again. It then creates a **draft** release for that
tag at the commit built, with the `.img.xz`, both `.sha256` files and the
`.info` attached, and the `.info` in the notes. A draft is visible only to the
repository's maintainers, and the tag does not exist until the draft is
published. Write the image to a card from the draft, boot it on a Pyra and
check it (below). Only then publish the draft from the Releases page. The tag is checked before the build starts, so
a name not starting with `image-` fails at once rather than after the build. The
prefix also keeps it clear of `kernel-*`, which starts the Kernel release
workflow when the tag is created. Without `release_tag`, the workflow publishes
nothing.

**Checking a draft on a Pyra.** After the first boot (the password window, the
first login), run the release check from the PC with the draft's `.info`:

    ./pc/pyra-release-check.sh --sudo --info pyra-trixie-release-<commit>.info pyra@<address>

It copies `device/pyra-release-check` to the card, runs it as root (`--sudo`
asks for the password chosen at first boot) and removes the copy. Each line is
PASS, FAIL, SKIP or NOTE, and it exits 1 on any FAIL. It reads only. It checks
the boot entry and kernel, the system state and failed units, the grow (the
partition and filesystem fill the card; on the first boot also the grow log's
capacity check and both fsck runs, which are gone from `/run` after a reboot,
so run it before rebooting), the first-boot facts (host keys and machine-id not
the vendor's, `systemd-firstboot` masked, the password set), root locked with
the sulogin-force drop-ins, the prep marker against the `.info`'s commit and
release flag, the running kernel against the marker's `kernel_build` (FAIL when
another kernel booted; NOTE on a marker written before the key existed), the
pinned package versions against the `.info`, the dpkg guards and fixes 6, 7,
14, 21, 28, 30, 32, 34, 35, 36, 37 (gl4es first in `ld.so`'s cache, no `libGL`
in the X server) and 38 (`vo=sdl`). Changes prep doesn't make (a NOPASSWD sudo
line, another kernel in `/boot`) print as NOTE, not FAIL. Without `--sudo` the
root-only checks SKIP, unless the card's sudo needs no password. It ends with a
checklist for a person at the Pyra: the password window, windows drawing, the
rumble motor felt, the console rescue shell and a password change at the
greeter. Record the output and the checklist in `verification-log.md`.

**Checking a download.** A `.sha256` beside a file only shows that the file
arrived intact. Anyone who re-hosts a modified image can publish matching
hashes. So both workflows also attest what they build, with `actions/attest`:
GitHub signs a statement, through Sigstore and with no key for anyone to keep,
saying which repository, workflow and commit produced each file's SHA-256. The
Release image workflow attests the `.img.xz`, both `.sha256` files and the
`.info` on every run. The Kernel release workflow attests each build's
tarball, config and patch list in the build job, so a manual run's artifacts
are covered as well as a tagged release's. Check a download with the GitHub CLI
(`gh`, version 2.49 or later):

    gh attestation verify pyra-trixie-release-<commit>.img.xz \
        --repo daniel-mcdonough/dragonbox-pyra \
        --signer-workflow daniel-mcdonough/dragonbox-pyra/.github/workflows/release-image.yml

    gh attestation verify m4-kbdled-kernel.tar.gz \
        --repo daniel-mcdonough/dragonbox-pyra \
        --signer-workflow daniel-mcdonough/dragonbox-pyra/.github/workflows/kernel-release.yml

It exits 0 for a file this workflow built. A changed file, or one built by any
other repository or fork, fails with `no attestations found` or a 404 and exits
non-zero. To check the uncompressed image after `unxz`, verify its `.sha256`
the same way, then run `sha256sum -c` on it. `gh` needs network for the check
(the attestation and Sigstore's trust root). `gh attestation download` saves
the bundle for a later `--bundle` check. Both release notes print the command.

Tested 2026-11-19 on a PC, with the same command against a public release that
carries attestations (the `gh` CLI's own armv6 tarball, signed by
`cli/cli/.github/workflows/deployment.yml`): the genuine file exited 0. A copy
with one byte changed at offset 1000 exited 1 with `no attestations found`.
The genuine file checked against `--repo daniel-mcdonough/dragonbox-pyra` exited
1 with a 404. Releases built before the change (kernel-5.6.19-r1 to r3, every image
so far) carry no attestation, and `gh attestation verify` fails on them.

**The first attested release**, `kernel-5.6.19-r4` (run 45350444408), checked
2026-11-24 on a PC with `gh` 2.104.0: the downloaded `m4-kbdled-kernel.tar.gz`
(SHA-256 `a09fabbc…5ea0`, the same as the release's `SHA256SUMS`) exited 0 with
the command above, `--signer-workflow` included; the certificate names
`kernel-release.yml@refs/tags/kernel-5.6.19-r4` and that run. A copy with one
byte changed at offset 1000 exited 1 with a 404.

`kernel-5.6.19-r5` (run 45958723755), checked 2026-11-27 the same way: SHA-256
`e4c80747…2848e`, the same as its `SHA256SUMS`, and the command above exited 0.

**First run on GitHub** (artifact built 2026-11-11 02:01 UTC from `ef8b2dc`):
it produced the artifact. Both `.sha256` files verified after download, and
the image booted on a Pyra (`verification-log.md`, 2026-11-10).

**Measured on hosted runners** (2026-11-18, from the job logs and the jobs API
of the first four runs, all `ubuntu-24.04` runners). On every run
`modprobe f2fs` worked at once: it printed nothing, and the
`linux-modules-extra` fallback never ran. Step times, in minutes and seconds:

| Run | Date | Commit | Build | Compress | Build job | Draft release job |
| --- | --- | --- | --- | --- | --- | --- |
| 42942941255 | 2026-11-11 | `ef8b2dc` | 2:38 | 4:19 | 8:14 | 1:47 |
| 43138203935 | 2026-11-12 | `5c5b4a4` | 3:17 | 4:47 | 8:45 | 0:43 |
| 44230398383 | 2026-11-18 | `ef6ee24` | 2:59 | 4:30 | 8:24 | 0:50 |
| 44238538079 | 2026-11-18 | `1bd7e2b` | 2:49 | 3:59 | 7:49 | 1:47 |

A whole run takes about ten minutes. Host tools (apt) takes 23-39 s. The
vendor archive's download adds about 40 s when the cache misses (the first
run). The commits are the published export's, not this repository's.

**What the runner must allow, and how the workflow checks it.** The workflow
checks each of these before the build, so that a gap fails early with a
clear error:

| Need | Why | Checked by |
| --- | --- | --- |
| root | loop devices and mounts | hosted runners have passwordless `sudo` |
| `losetup --partscan` | the image's two partitions | the build script stops on a missing `p2` |
| f2fs in the kernel | the vendor rootfs is f2fs | `modprobe f2fs`. If that fails, the workflow installs `linux-modules-extra-$(uname -r)` and tries again, then checks `/proc/filesystems` |
| qemu-user-static, binfmt flag `F` | prep runs the image's armhf tools in a chroot (fixes 14, 19, 20, 22, 24, 26, 27, 28). The chroot can't see the host's `qemu-arm-static`, so the kernel must have opened it when it was registered | the `flags:` line of `/proc/sys/fs/binfmt_misc/qemu-arm`. Prep's own `in_chroot /bin/true` check then runs as on a PC |
| 12 GiB free in the work tree | archive (862 MB), sparse 6 GiB image (3.7 GiB used), its `.xz` | `df` before the download |
| time | measured: about 8-9 minutes for the build job (table above) | `timeout-minutes: 120` |

The f2fs row is the one a runner image change could break: runner images use
a cloud kernel flavour. The four runs above loaded f2fs without the fallback.
If a later runner image drops it and the extra-modules package doesn't help, don't work around it inside the
workflow. Write the image with a FUSE f2fs or a VM instead, and treat that as
a change of build shape. The other option is a self-hosted runner, which
needs only the same packages as a PC.

`pyra-image-push.sh` and `pyra-image-write.sh` copy and write images on the
owner's machines, so they stay out of CI. A CI image is written the same way
once it is unpacked.

**Checking a change on a PC.** The workflow's `Build` and `Compress` steps are
plain shell with `$WORK` as their tree. To run them unchanged on a PC, point
`WORK` at a directory that holds `vendor/pyra-trixie-t1-brokenxorg.7z` and
`kernel/m4-kbdled-kernel.tar.gz`, set `GITHUB_SHA` to the commit and
`GITHUB_ENV` to a scratch file, and run each step's `run:` text with `bash -e`.
GitHub runs `run:` steps on Linux the same way.

Done on 2026-11-01 at the workflow's first commit (measured on the build PC,
16 threads). The build took about three minutes and ended with fsck clean and
no prep warnings. `xz` took about another two minutes. The `.xz` (936 MB)
passed `sha256sum -c` against its `.sha256`, and the unpacked image matched the
build script's `.sha256`. Over the same image, `zstd -T0 -19` came out larger
(993 MB) and slower (161 s against xz's 90 s), so the workflow uses xz. On a
hosted runner (4 vCPUs) the build took about as long as on the PC, and `xz`
took about three times as long (table above).

## Backups

Taken 2026-09-10, before anything was installed. Two copies, because a card
that will not boot cannot be fixed over SSH:

| Where | What |
| --- | --- |
| `/pyra-stock-backup/` on the card | `boot-5.6.19-pyradef.tar.gz`, `modules-5.6.19-pyradef.tar.gz`, `xorg-drivers.tar.gz`, the full `dpkg -l`, and SHA-256 of the stock kernel and driver |
| `../dragonbox-pyra-build/stock-backup/` on the PC | the same files |

Each tarball restores from `/` with paths intact:

    sudo tar xzf /pyra-stock-backup/boot-5.6.19-pyradef.tar.gz -C /
    sudo tar xzf /pyra-stock-backup/modules-5.6.19-pyradef.tar.gz -C /
    sudo tar xzf /pyra-stock-backup/xorg-drivers.tar.gz -C /

From the PC, with the card mounted, the same tarballs extract to the mounted
rootfs — but note that `/boot` is a separate ext4 partition, so mount both.

The stock packages are also still downloadable from the Pyra repository, and
the OS on the eMMC is untouched and remains the last resort.
