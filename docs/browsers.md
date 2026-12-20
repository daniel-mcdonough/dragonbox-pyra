# Which web browser to use

> **Type: reference.** What was measured, and what to install.

Measured 2026-11-23 on a card made with `--release` (kernel `5.6.19-m4-kbdled`,
CPU ceiling 1.5 GHz, `ondemand` governor, 4 GB, no swap). Recorded in the development log, R98. Falkon was measured on 2026-12-16 (R151).

**Use Firefox ESR:** `sudo apt install firefox-esr`. It is the only full browser
in trixie's armhf archive that renders on this card as installed and gets security updates. NetSurf is a light second
choice for pages that need little JavaScript. Chromium and Epiphany both start
and then fail. Falkon starts as installed since fix 39 (before it, only with
Qt's GL turned off), and its engine gets no security updates (see "Falkon"). Dillo runs but shows a blank page on a modern site.

A prepared card ships no browser and no `x-www-browser` alternative. Installing
`firefox-esr` sets both.

**Pyrafox** (a Firefox build for the Pyra, from the DBP repository) also works:
it is a little quicker than Firefox ESR and uses about the same memory, but
security updates come only when its author rebuilds it. See "Pyrafox" below.

## Results

The test page was the English Wikipedia article "OMAP": once live over WiFi and
once as a local copy (`wget -p -k`, 824 KB), opened with `file://`. All runs
started with the page URL on the command line, on the MATE desktop.

- **Window:** seconds from launch to the first visible new window.
- **Settled:** seconds until the whole process tree used less than 10% of one core
  for 3 s.
- **PSS:** the process tree's proportional memory (shared pages split between
  processes). RSS counts shared pages once per process and overstates a
  multi-process browser.
- **Cold:** page cache dropped and a fresh profile. **Warm:** the same profile
  started again.

| Browser (trixie armhf) | Result | Window, cold / warm | Settled, warm | PSS, warm | RSS, warm |
| --- | --- | --- | --- | --- | --- |
| `firefox-esr` 153.7.0esr | **Renders both pages correctly** | 15.0 s / 4.6–5.1 s | never (see below) | 437–447 MiB | ~1.0 GiB |
| Pyrafox 160.0.1-pyra (DBP, not Debian) | **Renders the live page correctly** | 15.2 s / 3.1 s | not measured | 473 MiB | ~1.0 GiB |
| `falkon` 25.04.1 (Qt 6.8.2 WebEngine), with the software-mode env | **Renders both pages correctly**; without the env it crashes at start | 12.7 s / 4.7–5.6 s | never | 281–312 MiB | 417–521 MiB |
| `netsurf-gtk` 3.11 | Renders both; simplified layout, little JS | 1.6 s / 0.6 s | 4.4 s | 43 MiB | 69 MiB |
| `dillo` 3.0.5 | **Fails:** window opens, page area stays blank on both copies | 1.0 s / 0.6 s | 0.7–0.8 s | 12 MiB | 19 MiB |
| `epiphany-browser` 48.5 | **Fails:** aborts at start, no window | — | — | — | — |
| `chromium` 156.0.8078.108 | **Fails:** black window, nothing rendered | 39.0 s / 26.3–31.9 s | 33–41 s | 313–389 MiB | 1.3–1.6 GiB |

NetSurf's own status bar gave the page load as 2.8 s (live) and 4.1 s (local).
Firefox's first start opens a privacy-notice tab as well, and that run used
613 MiB PSS. The `MemAvailable` drop was 287–292 MiB warm and 552 MiB on the
first start.

### Firefox ESR

It works, but it is not light:

- **It keeps a core busy.** It never met the settle test within 150 s. With the
  Wikipedia page open and no input, the tree used 71% of one core between
  60 and 90 s after launch. The main process alone used 31% in `top`.
- **Rendering is in software.** It maps mesa's `libGL`. Fix 4 removed GLX, so
  rendering falls back to the CPU. This was not confirmed in `about:support`.
  (Measured before fixes 37 and 39, which change what Firefox's GL probe finds;
  not re-measured.)
  Scrolling, video and WebGL were not measured.
- **Watch the tab count.** About 450 MiB for one page is affordable in 4 GB with
  roughly 3.5 GB available at idle, but there is no swap, and the OOM killer
  ends an overshoot. `memory-optimization.md` §5 covers zram as the cheap
  cushion.

The forum's reports of Firefox ESR crashing (2023–2025) were on the older
images, and none of these runs crashed.

### Pyrafox

Measured 2026-11-26 on the R99 test card (kernel r4, the same CPU settings as
above). Development log R120.

jedi23's Firefox build for the Pyra, built with PGO and ThinLTO: the DBP is at
`https://pyra-handheld.com/repo/apps/372`. Version 160.0.1-pyra (uploaded 2026-11-23,
`repo/packages/Pyrafox/415/download`, MD5 `2660872c417f57dd6dd57b1f0bc7c50a`) installs like
any DBP (`dbp.md`). It declares no Debian dependencies. It bundles its own NSS, NSPR and
SQLite, and every library it needs resolves on trixie. Start it from the menu
(Internet, "Pyrafox"). Its profile is kept in `dragonbox/appdata/Pyrafox/profile`.

- **It renders.** The live Wikipedia page drew completely: text, images,
  Wikipedia's donation banner, and the toolbar. The local copy was not tried.
  There were no crashes in seven starts.
- **Rendering is in software (confirmed).** `about:support`'s data (read through
  Marionette) gives the compositor as `WebRender (Software)`. WebRender, the
  WebRender compositor and partial present are all `blocklisted:FEATURE_FAILURE_GLXTEST_FAILED`,
  and hardware compositing is "blocked by platform". Firefox's GPU probe (`gfxtest glx`) prints
  `libEGL missing methods` and `GLX extension missing`. So it never tries the SGX's EGL.
  The only GL library it maps is glvnd's `libGL.so.1`, and it maps no SGX library at all. That also means fix 21 (the SGX
  window system's double close) doesn't apply to it. The SGX's `libEGL.so.1` exports only
  the EGL 1.4 core functions. It has no `eglGetPlatformDisplay` export, and its extensions were not queried.
  Whether Firefox would use it if the probe were bypassed was not tried.
- **Animation runs at 60 fps.** `requestAnimationFrame` gave 181 frames in 3.0 s, twice.
  `about:support` lists the display as `1280x720@3Hz`, but that label is wrong (xrandr says
  60.00 Hz), and it doesn't slow anything down. Pages see a 1045x588 screen at a device
  pixel ratio of 1.22.
- **Compared with Firefox ESR:** the window opens faster warm (3.1 s against
  4.6–5.1 s), and the cold start is the same, 15.2 s against 15.0 s. Memory is
  about the same, 473 MiB PSS warm and 619 MiB on the first start. It still
  keeps a core busy: the tree used 56% of one core between 60 and 90 s after
  a warm start (Firefox ESR: 71%), and 141% on the first start, which also
  opens the privacy-notice tab and syncs its settings. Each figure is one run, so the
  speed difference from Firefox ESR is small and not established.
- **Updates are manual.** It is Firefox 160 built as Nightly. Security fixes
  come only with a new DBP from its author, and nothing installs it for you:
  you download the new `.dbp` yourself. Four builds were published between
  2026-09-10 and 2026-11-23.

### Falkon

**Since fix 39 (2026-12-19) Falkon starts and draws pages with no environment
set.** The X server's software GLX gives Qt6 llvmpipe (`qt-gles.md`). Checked
with a local page on the r8 card. The measurements below are from before fix 39,
with the software-mode env, and were not repeated. The env and the desktop-file
copy are still what to use on a card without fix 39.

Measured 2026-12-16 on the r8 release card (kernel `5.6.19-m4-kbdled-sched`,
stock CPU voltages, the other settings as above), with Firefox ESR
153.8.0esr measured again in the same session for comparison. Development log R151.

Falkon 25.04.1 (`sudo apt install falkon`, Qt 6.8.2 WebEngine) crashes at start
as installed: trixie's armhf Qt6 asks EGL for desktop GL, and the SGX has only
GLES (`qt-gles.md`, "Qt6 is the desktop GL build"). With Qt's GL turned off it
runs and draws in software:

    QT_XCB_GL_INTEGRATION=none QT_QUICK_BACKEND=software \
      QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu falkon

- **It renders.** The live page and the local copy both drew completely, in
  every run with the env. Without it, it segfaults before the window draws.
- **It starts faster cold and uses less memory.** Window 12.7 s cold against
  Firefox ESR's 15.9 s that session; warm 4.7–5.6 s against 4.6–4.7 s. One tab
  takes 281–312 MiB PSS warm (two runs) and 297 MiB cold; Firefox ESR took
  439–465 MiB warm and 556 MiB cold. The live page's title appeared within
  4 s of the window.
- **It doesn't go idle either.** Between 60 and 90 s after launch the tree used
  20–62% of one core (Firefox ESR: 20–145%). Both swing between runs with
  the same page, so neither is lighter on CPU by these figures.
- **Its engine gets no security updates.** Firefox ESR comes from
  `trixie-security` (153.8.0esr-1~deb13u1 on this card). Falkon's engine,
  `libqt6webenginecore6`, is still trixie's release version 6.8.2+dfsg-4, with
  nothing newer in `trixie-security` or `trixie-updates`. Debian lists the Qt5
  QtWebEngine as "only for use on trusted content" (`debian-security-support`,
  `security-support.deb13`); the Qt6 one isn't listed, but it hasn't been patched either.
- **It takes over `x-www-browser`.** Falkon's alternative has priority 80 and
  Firefox ESR's 70, so installing Falkon makes `x-www-browser` (and
  `sensible-browser`) point at `/usr/bin/falkon`, which crashes. If Firefox ESR
  is installed too, put it back:
  `sudo update-alternatives --set x-www-browser /usr/bin/firefox-esr`.
- After it was killed with SIGTERM, Falkon reopened the previous session's tabs
  on the next start.

**To make the menu entry work**, for one user and without root, copy the desktop
file and prefix its `Exec` lines:

    mkdir -p ~/.local/share/applications
    sed 's|^Exec=falkon|Exec=env QT_XCB_GL_INTEGRATION=none QT_QUICK_BACKEND=software QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu falkon|' \
      /usr/share/applications/org.kde.falkon.desktop > ~/.local/share/applications/org.kde.falkon.desktop

Checked 2026-12-16 with `gio launch` on the copy: Falkon opened and loaded
the page. Whether other programs' links reach it depends on the default
browser, which this didn't test. A Falkon upgrade doesn't update the copy. Delete it to
go back to the packaged one.

**Prep doesn't ship this** (decided 2026-12-16, R151). A prep launcher would
steer people to an engine without security updates when Firefox ESR has them,
and a desktop override in `/usr/local/share/applications` misses
`x-www-browser` and the terminal, so Falkon would still crash from those. The
measured gains over Firefox ESR (a quicker cold start, about 150 MiB less)
don't outweigh that. Fix 38 (mpv) is different: there the shipped default is
the only working one, and mpv's package gets updates.

The scripts are in `experiments/browser-bench`. How the Falkon window was timed: `xwininfo -root -tree` every 0.1 s, taking the
window manager's frame around the "Falkon Browser" window. Qt maps a 3x3
"Selection Owner" window within a second even when Falkon then crashes, so
the first new window is the wrong one to time. The cold run dropped caches and
used empty `XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` directories.

### NetSurf

It is the right tool when RAM or battery matters more than JavaScript: a tenth of
Firefox's memory, and a window in under a second. Wikipedia's icons show as
pink boxes, and the page lays out in one column. Scripted sites will not work.

### Why the others fail

- **Epiphany** is GTK4 with WebKitGTK 6.0 (2.54.3). It aborts with
  `malloc(): invalid size (unsorted)` in GTK4's GL renderer, and
  `WEBKIT_DISABLE_DMABUF_RENDERER=1`, `WEBKIT_DISABLE_COMPOSITING_MODE=1` and
  `LIBGL_ALWAYS_SOFTWARE=1` do not change that. With `GSK_RENDERER=cairo` the
  window stays up, but WebKit's web process crashes on every page. Those
  switches plus `WEBKIT_SKIA_ENABLE_CPU_RENDERING=1` do not help either.
  WebKitGTK 4.1 (GTK3, 2.50.4) is on the image already for `yelp`, and yelp does
  stays running for 20 s (whether it rendered was not checked). A GTK3 WebKit browser might work, but none was tried.
- **Chromium**'s GPU process exits at start (`ANGLE Display::initialize error
  12289: GLX is not present`, then signal 6). The renderer is then terminated
  for "bad Mojo message", and the window stays black. These flags all give the
  same result: `--disable-gpu`; `--disable-gpu --disable-gpu-compositing
  --disable-software-rasterizer`; `--use-gl=angle --use-angle=swiftshader`;
  `--use-gl=egl`. It also needs half a minute to show that black window.
  The GPU can't be had at all: with ANGLE pointed at the SGX's EGL and two
  driver traps worked around, Chromium 156 still refuses the context because
  the SGX has no GLES 3 (2026-12-12; `qt-gles.md`, "Two more blob traps").
- **Dillo** 3.0.5 fetches the page (its status bar counts the bytes) but draws
  nothing visible of current Wikipedia. It is only useful for plain HTML.

Vivaldi, which forum users recommended for the older images, is not in Debian
and was not tried.

### A prompt to unlock the "login keyring"

On the r5 release card, Chromium's first start asked for the login keyring's
password. The password that worked was `pyra`, the image's original one, not the
one set at the first login (see `troubleshooting.md`, "Asked for a keyring password that is not yours").
Release images from fix 33 on create the keyring with the user's own password.

## Security

A browser runs code from strangers, which is the case that makes Spectre v2 a
live risk on this machine. `kernel-notes.md` §5 (the Spectre v2
workaround) covers why the kernel keeps that mitigation and what it costs. The
browser is Debian's package, so `apt upgrade` brings its security updates.
Pyrafox doesn't get them that way. You replace the `.dbp` when its author
publishes a new build.

## How it was measured

A Python script on the card launched each browser with the URL and polled
`/proc` every 0.25 s. For the window it ran `xdotool search --onlyvisible`. It
summed `utime + stime` for CPU and `smaps_rollup` for PSS and RSS over the
process tree, found by parent PID plus any new process whose name matched the
browser. Then it saved an `xwd` screenshot, which was used to judge whether the
page rendered. The browsers and `xdotool` were removed afterwards, except
`firefox-esr`.

Pyrafox (R120) was measured the same way, but by shell polling: `xwininfo -root
-tree` every 0.25 s for the window, `utime + stime` over the tree from 60 to 90 s,
and `smaps_rollup` at 90 s. The cold run had dropped caches and an empty profile.
`gfxInfo` and the frame rate were read over Marionette (`--marionette` with
`MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1`; the
`-remote-allow-system-access` flag alone did not allow chrome scripts here). The screenshot was `xwd -id` of the window.
