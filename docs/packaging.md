# Where each installed file belongs

> **Type: reference.** How things are and why; not a procedure.

Prep installs its own files as loose copies under `/usr/local` and `/etc`, and a
card keeps those copies forever. A bug fixed here after a card was prepared stays
on that card until someone copies the new file over by hand. One example is
`pyra-touch-calibrate`, whose window stayed up while sudo asked for the password.
Files that a package owns are different: they reach every card through `apt
upgrade`. Every card already has the vendor's signed repository
(`packages.pyra-handheld.com trixie/`, key from `pyra-archive-keyring`). Anything
the vendor takes into their packages therefore reaches every card with no
repository of ours.

This page takes every file prep installs and gives it one of five homes:

- **upstream**: a patch to a vendor package. It is drafted in
  `patches/userspace/<package>/`, and prep keeps the file until the vendor ships
  the change.
- **fork**: our rebuild of a vendor package with patches (`+pyraN`), which prep
  installs from a release asset. These exist for `pyra-hacks` and
  `funkeymonkey-pyrainput`.
- **ours**: belongs in a package this project owns. pyra-settings, pyra-sound
  and pyra-backlight are already packages; an "own package" would be a new one.
- **kernel**: tied to the kernel built here. It goes where the kernel goes. Today
  that is prep (fix 19); it would be a kernel package if there ever is one.
- **prep**: an image fix, a setting, a rescue or a guard. Prep is the right
  place. It stays there until the problem it works around is fixed at the source
  (`fixes.md`, "Which fixes are temporary").

Checked against the vendor's trixie packages `pyra-scripts` 0.31, `pyra-misc`
0.6, `pyra-hacks` 0.38 and `pyra-config` 0.39 (source packages from the
archive mirror). The installed files were checked on the r8 release card on
2026-12-13: `dpkg -L` for the vendor packages, and `dpkg -S` over the directories prep writes to.

## How a fork stays installed

Nothing pins it. Prep adds no `apt-mark hold`, no `/etc/apt/preferences.d`
entry and no epoch. apt keeps `pyra-hacks 0.38+pyra6` only because it sorts
above everything the vendor's repository has (0.37 and 0.38). Debian compares
`0.38+pyra6` > `0.38`, but `0.39` > `0.38+pyra6`. The vendor's next upload
therefore replaces the fork at the next `apt upgrade`. `funkeymonkey-pyrainput
0.1.19+pyra2` is in the same position against a vendor 0.1.20. What happens
then:

- `pyra-thermal-guard` puts fixes 6 and 7 back into the new vendor script, if
  its transforms recognise the script. Otherwise it warns.
- `pyra-wheel-guard` and `pyra-input-guard` warn on every package run and change
  nothing. They leave the choice to a person, since the new vendor package may
  have fixed the problem itself. `pyra-input-guard` also writes back the
  `pyrainput.service` unit if the run deleted it.

The ways to hold a fork, and what each costs:

| Way | Effect | Cost |
| --- | --- | --- |
| Do nothing (as now) and warn | the vendor's upload wins; the guard says so | the wheel calibration and the input fixes are lost until someone reinstalls the fork |
| apt pin on `+pyra*` versions (`Pin-Priority: 1001`) | the fork stays installed | a later vendor fix, including a security fix, is held back without a word. Lifting the pin is a manual step that people forget |
| Epoch (`1:0.38+pyra6`) | the fork outranks every vendor version for good | it can't be undone without an epoch of its own, and it hides vendor releases the same way |
| The vendor takes the patches | nothing left to hold | it takes as long as the vendor takes |

The last row is the only one with no cost on the card, so the decision for
every new candidate is **upstream, not fork**. No new fork is proposed here.

## The vendor packages, file by file

### `pyra-scripts` 0.31

Installs `scripts/*` into `/usr/share/pyra/scripts/`. Two of its scripts have a
caller on the trixie image: `libpyrainput.so` calls `pyra-brightkey.sh`, and
`pyra-first-run.sh` calls the calibration and ALSA scripts.

| Vendor file | Called by | Ours | Relation |
| --- | --- | --- | --- |
| `pyra-touchscreen-calibrate.sh` | `pyra-first-run.sh` ("Calibrate touchscreen?") | `pyra-touch-calibrate` (fix 30) | **ours replaces it**. The vendor script runs `xinput_calibrator`, which knows only evdev, and writes the evdev Section it prints over `99-pyra-touchscreen.conf`. That file is `pyra-config-xorg`'s conffile and holds the vendor's libinput matrix. So the script calibrates nothing, deletes the vendor matrix, and makes the next `pyra-config-xorg` upgrade stop at a conffile prompt. Upstream: `pyra-scripts` 0001. |
| `pyra-brightkey.sh` | `libpyrainput.so` (Fn, Fn+Shift brightness) | `pyra-kbdlight.sh` (fix 15) | **side by side**. Ours drives the `pyra::kbd_backlight` LED on the shipped kernel and hands the key to the vendor script when there is no LED. Upstream: `pyra-scripts` 0002 teaches the vendor script the LED. After that, fix 15's script, drop-in and config lines have nothing left to do. |
| `pyra-init-alsa.sh`, `conf/alsa.conf` | `pyra-first-run.sh` | `pyra-audio-route-apply` (fix 9) | **side by side, same routes**. `alsa.conf` already sets the four routes fix 9 sets (`HF DAC` and `HS DAC`). Only the first-run wizard runs it, once, and prep skips the wizard (fix 2). Fix 9's udev rule also wins over any saved state, and fixes the headset race (R109), which a single restore can't. Report: `pyra-image-asound-state-all-off.md`. |
| `nubs.sh`, `tiler.sh`, `init-hwtest.sh`, `letux/*` | nothing on the image | none | not touched. `nubs.sh` writes `/proc/pandora`, which this kernel doesn't have. |
| `omapdrm.conf` (in the source package only) | — | none | not installed by 0.31 |

### `pyra-misc` 0.6

`bqdump24297`, `bqdump274`, `neon_loop2`, `pyra_test_inputs` in
`/usr/share/pyra/bin`. These are test and dump tools. Nothing of ours overlaps
them.

### `pyra-hacks` 0.38 (and our fork `0.38+pyra6`)

| Vendor file | Ours | Relation |
| --- | --- | --- |
| `/usr/share/pyra/scripts/pyra-thermal.sh`, `pyra-thermal.service` | `pyra-thermal-fix.sh`, `pyra-thermal-ladder.sh` (fixes 6, 7), `pyra-thermal-guard` | the fixes edit the vendor file. The fork carries both fixes as patches. **fork** now, and **upstream** via the drafted reports `pyra-hacks-thermal-daemon.md` and `pyra-hacks-thermal-ladder.md` |
| `/usr/bin/pyra_volumed`, `pyra_volumed.service` | fix 12's `pyra-volumed-run`, `/usr/local/bin/pyra_volumed` and the drop-in (only on a card without the fork); fix 35 | fix 12 overrides the vendor daemon with a drop-in. The fork carries it, and prep leaves fix 12 off when the fork is in. **fork**, and **upstream** via `pyra-hacks-volumed-taper.md` (patches 0001-0005) |
| `nubs.rules`, `pyra-wwan.service`, `wwan-off`, `femtocom` | none | not touched |

`charging.rules` and `charging.sh`, which fix 8 overrides, belong to
`pyra-config-udev`, not `pyra-hacks`.

## Every file prep installs

Fix numbers are `fixes.md`'s. "Vendor counterpart" is the packaged file the
entry overrides, or "none".

### `/usr/local`

| File | Fix | Vendor counterpart | Decision |
| --- | --- | --- | --- |
| `bin/pyra-touch-calibrate`, `share/applications/xinput_calibrator.desktop` | 30 | `pyra-scripts`' `pyra-touchscreen-calibrate.sh`; `xinput-calibrator`'s menu entry (the same file name, so ours shadows it) | **upstream** (`pyra-scripts` 0001, which ships the tool and its own `pyra-touch-calibrate.desktop`). The vendor would still have to drop or hide `xinput-calibrator`'s entry, because the two names differ |
| `bin/pyra-info` | 31 | none | **prep**. It reads `/etc/dragonbox-pyra-prep`, so it describes this project's cards. If an own package is ever made, this is the first file for it |
| `bin/pyra-gles` | 13 | none | **prep**. Its proper fix is a glvnd vendor in the DDK (`pyra-ddk-no-glvnd-vendor.md`), not a script in a package |
| `bin/pyra_volumed`, `sbin/pyra-volumed-run`, `src/pyra-volumed/pyra_volumed.c` | 12 | `pyra-hacks`' `pyra_volumed` | **fork**. Prep installs these only when the fork is absent |
| `sbin/pyra-thermal-fix.sh`, `sbin/pyra-thermal-ladder.sh` | 6, 7 | `pyra-hacks`' `pyra-thermal.sh` (edited in place) | **fork**, then **upstream**. They stay in prep for the guard, and for a card that has the vendor package |
| `sbin/pyra-thermal-guard`, `sbin/pyra-wheel-guard`, `sbin/pyra-input-guard`, `sbin/pyra-wsegl-guard` | 6/7, 26, 29, 21 | none | **prep**. Each one guards a change prep made to a vendor package. It goes away when that change is upstream |
| `sbin/pyra-wsegl-fdfix.sh` | 21 | `dri3wsegl-pyra`'s `libpvrDRI3WSEGL.so` (binary patch) | **prep** until the DDK drops the second `close()` (`pyra-ddk-dri3-wsegl-double-close.md`) |
| `sbin/pyra-kbdlight.sh` | 15 | works beside `pyra-scripts`' `pyra-brightkey.sh` | **prep** until `pyra-scripts` 0002 ships. Then retire it, with its drop-in and its two `/etc/pyrainput.cfg` lines |
| `sbin/pyra-audio-route-apply` | 9 | `pyra-scripts`' `pyra-init-alsa.sh` sets the same routes, but only from the first-run wizard | **prep** (`pyra-image-asound-state-all-off.md`) |
| `sbin/pyra-charge-current-apply` | 8 | `pyra-config-udev`'s `charging.rules`, `charging.sh` | **prep**, report `pyra-hacks-charge-current.md`. The right fix is BC1.2 detection in the driver |
| `sbin/pyra-audio-select.sh`, `share/pyra-audio/zz-pyra-aess.conf` | 17 | `pyra-config-pulseaudio`'s `pyra.pa`, which it keeps for the stock kernel | **kernel** |
| `sbin/pyra-boot-kernel.sh`, `sbin/pyra-install-debug-kernel.sh` | 19 | none | **kernel** |
| `sbin/pyra-usb3503-rescue`, `sbin/pyra-keypad-rescue` | 5, 18 | none | **prep** (kernel workaround; stock-kernel rescue) |
| `sbin/pyra-governor-tune.sh` | 16 | none | **prep** (setting) |
| `sbin/pyra-first-boot` | 33 | `pyra-first-run`'s wizard, which prep marks done | **prep** (image setup for `--release`) |
| `sbin/pyra-grow-root` | `--grow-on-boot` | none | **prep** |

### Units, udev rules, desktop entries and other `/etc` files

| File | Fix | Vendor counterpart | Decision |
| --- | --- | --- | --- |
| `/etc/udev/rules.d/91-pyra-touch-fuzz.rules` | 30 | none (it acts after libinput's `90-libinput-fuzz-override.rules`) | **upstream** (`pyra-config` 0001, into `pyra-config-udev`) |
| `org.mate.power-manager` override `99_pyra_power.gschema.override` | 24 | `pyra-config-desktop`'s `99_pyra.gschema.override` | **upstream** (`pyra-config` 0002). The vendor kernel can't hibernate either |
| `/usr/share/X11/xkb/symbols/pyra` (patched, `.dist` diverted), `/etc/console-setup/pyra-fn.kmap` fragment | 28 | `pyra-config-xorg`'s keymap | **upstream** for the X half (`pyra-config` 0003; prep applies the same change from `patches/userspace/pyra-config-xorg/0001`, written against the installed path). The console half is **prep**: it adds what Debian's keymap leaves out |
| `pyrainput.service` (written only if the package lacks it), `pyrainput.service.d/pyra-kbdlight.conf` | 3, 15 | `funkeymonkey-pyrainput` (trixie build has no unit) | **fork** (`0.1.19+pyra2` ships the unit); the drop-in retires with fix 15 |
| `/etc/dpkg/dpkg.cfg.d/pyra-{thermal,wheel,input,wsegl}-guard` | as their guards | none | **prep** |
| `pyra-usb3503-rescue.service` | 5 | none | **prep** |
| `pyra-governor-tune.service` | 16 | none | **prep** |
| `pyra-audio-select.service`, `/etc/pulse/pyra-aess.pa`, the `pyra-aess` profile set and `pyra-speaker`/`pyra-headphones` paths | 17 | `pyra-config-pulseaudio` (kept for the stock kernel) | **kernel** |
| `pyra-first-boot.service` | 33 | `pyra-first-run.service` (done) | **prep** |
| `pyra-ssh-hostkeys.service` | 23 | none (the image ships shared keys) | **prep** |
| `emergency.service.d/`, `rescue.service.d/pyra-sulogin-force.conf` | 2 | none | **prep** |
| `/etc/udev/rules.d/95-pyra-audio-route.rules`, `pulseaudio.service.d/20-pyra-audio-route.conf` | 9 | `alsa-utils`' `90-alsa-restore.rules` | **prep** |
| `pulseaudio.service.d/`, `pulseaudio.socket.d/10-no-greeter.conf` (user units) | 10 | none | **prep** (`pyra-image-greeter-pulseaudio.md`) |
| `/etc/udev/rules.d/omap5-sgx-ddk-um-linux.rules` | 11 | the DDK's rule of the same name in `/lib` (masked) | **prep** (`pyra-ddk-services-udev-race.md`) |
| `/etc/udev/rules.d/60-pyra-charge-current.rules`, `/etc/udev/rules.d/charging.rules`, `/etc/default/pyra-charge-current` | 8 | `pyra-config-udev`'s `charging.rules` (masked) | **prep** |
| `/etc/lightdm/lightdm.conf.d/91-pyra-xorg-glx.conf`, `/usr/local/lib/pyra-xorg/` (two links) | 39 | none (lightdm's `xserver-command`) | **prep** (workaround, `mesa-dril-egl-null-platform-display.md`); replaces fix 4's `20-pyra-glx.conf`, written only when fix 39 can't run |
| `/etc/xdg/pyra/autostart/polkit-ukui-authentication-agent-1.desktop`, `/etc/X11/Xsession.d/56pyra_mate-no-accel-check` | 25 | `pyra-meta-mate`'s dependency order (polkit) | **prep**. The polkit half has its upstream patch (`patches/userspace/pyra-meta-polkit/`) |
| `99_pyra_kbdlight.gschema.override` | 20 | none | **prep** (setting) |
| `/usr/share/mate-panel/layouts/pyra-backlight.layout`, `99_pyra_panel.gschema.override` | 22 | `pyra-config-desktop`'s `pyra.layout` (copied, with the applet added) | **ours**: it could ship in the `pyra-backlight` package, which it only makes sense with |
| `/etc/xdg/pyra/autostart/mate-volume-control-status-icon.desktop` | 27 | MATE's entry (hidden) | already **ours**: the `pyra-sound` package links it, and prep only checks it |
| `/etc/modprobe.d/pyra-m4-noautoboot.conf` | 19 | none | **kernel** |
| `init-top/pyra-fw-nofallback`, `init-top/pyra-settle-nudge` | 14 | none | **prep** (stock-kernel rescue) |
| `local-premount/pyra-grow-root`, `hooks/pyra-grow-root` | `--grow-on-boot` | none | **prep** |
| `update_initramfs=all` in `update-initramfs.conf` | 36 | `initramfs-tools`' conffile | **prep** (only matters with two kernels) |
| `GSK_RENDERER=cairo` in `/etc/environment` | 34 | none | **prep** (workaround, cause unknown) |

Not prep's, though they turn up in `/usr/local` or `/etc` on a working card:
`pyra-undervolt*` and its drop-ins, `pyra-soh`, and `pyra-boot-revert.service`.
`pyra-boot-revert.service` is written at run time by `pyra-boot-kernel.sh
--once`. `99-zz-pyra-touch-calibration.conf` is written by
`pyra-touch-calibrate` when a user saves. The `zz-l7-skip.conf` drop-ins and
`/etc/sudoers.d/90-pyra-nopasswd` were added by hand on one card.
`/usr/local/games/*` comes from the vendor image or the DBP Installer.
(`scripts.md`, "What the release card carries", marks the helpers.)

## The upstream candidates

| Patch | Package | Retires | Draft report |
| --- | --- | --- | --- |
| `pyra-scripts/0001` | `pyra-scripts` | fix 30's tool and menu entry | drafted, not published |
| `pyra-scripts/0002` | `pyra-scripts` | fix 15 | drafted, not published |
| `pyra-config/0001` | `pyra-config-udev` | fix 30's udev rule | drafted, not published |
| `pyra-config/0002` | `pyra-config-desktop` | fix 24 | drafted, not published |
| `pyra-config/0003` | `pyra-config-xorg` | fix 28's X half | drafted, not published |
| `pyra-hacks-thermal/`, `pyra-hacks-volumed/` | `pyra-hacks` | fixes 6, 7, 12, 35 and the fork | `reports/` (drafted earlier) |
| `funkeymonkey-pyrainput/` | `funkeymonkey-pyrainput` | fixes 3, 29 and the fork | `reports/` for 0001; 0002-0004 not drafted |
| `pyra-meta-polkit/0001` | `pyra-meta` | fix 25's polkit half | `reports/pyra-meta-polkit-ukui-timeout.md` |

The vendor's git server is not public, so `pyra-scripts` 0001-0002 and
`pyra-config` 0001-0003 are `git format-patch` output against the 0.31 and
0.39 source packages. Each series applies with `git am` to a tree unpacked
from the archive's `.tar.xz`. The patched `pyra-scripts` builds with
`dpkg-buildpackage` in a Debian trixie container (2026-12-13). `pyra-scripts`
0002 was run on the Pyra against the LED (development log, R142). 0001's
tool and the three `pyra-config` changes were each checked on the hardware as
prep installs them (`fixes.md`, fixes 24, 28 and 30), but not as packaged.
`pyra-config` 0003 gives the keymap whose SHA-256 prep pins as fixed.

`pyra-scripts` 0001 adds a Python dependency to a package whose 0.31 removed
one. The report says so and offers a package of its own as the alternative.

## If this project packages its own files

There is not much to package. Once the upstream candidates land, the
user-facing tools left in `/usr/local` are `pyra-info` and `pyra-gles`. A
package changes some paths:

- Files move to `/usr/bin`, `/usr/sbin` and `/usr/share/applications`.
  Shadowing by name in `/usr/local` stops working, so a menu override needs
  `dpkg-divert` or a differently named entry with the original hidden
  (`NoDisplay=true` via an `/etc/xdg` copy).
- Fixes 30 and 31, and their selftest checks, would change to match.

Where the packages would come from is the **owner's** decision. The options:

| Option | Reaches existing cards | Cost |
| --- | --- | --- |
| No repository: `.deb` release assets, as pyra-settings, pyra-sound and pyra-backlight are now | only by a manual download and `apt install ./x.deb` | none beyond today. dpkg owns the files, and `pyra-info` can report the version |
| Our own signed apt repository, its key and `sources.list` entry added by prep | yes, through `apt upgrade` | a signing key to keep safe for years, hosting, and a repository to maintain. Every card would then trust that key for any package, which is a large trust grant for a small project |
| The vendor hosts our packages in `packages.pyra-handheld.com` | yes, with no new key on the card | depends on the vendor agreeing; slowest |
| Upstream only (this page's choice for every candidate) | yes, once the vendor ships | the vendor's pace; prep keeps the file until then |
