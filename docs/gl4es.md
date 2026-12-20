# Desktop GL through gl4es

> **Type: instructions.** Steps to follow.

Tested 2026-09-09 on the running unit. Works.

Until fix 39 (2026-12-19) the X server's GLX extension was off (fix 4), so
`libGL` from mesa was dead on this image: `glxinfo` said `couldn't find RGB GLX
visual or fbconfig` and `glxgears` said `couldn't get an RGB, Double-buffered
visual`. Fix 39 brings GLX back, in software: mesa's `libGL` now gets llvmpipe,
about a ninth of gl4es's speed ("Software GLX since fix 39" below).

**gl4es gets desktop GL back, and gets it back on the SGX rather than in
software.** It is already installed — `libgl-gl4es-pyra` 1.1.7.1 is in the
image, and `/usr/bin/gl4es` is a three-line wrapper that puts gl4es's own
`libGL.so.1` ahead of mesa's on the library path:

    gl4es glxgears
    gl4es <any GL program>

Since fix 37 the wrapper isn't needed: gl4es's `libGL.so.1` comes first for
every program ("System-wide since fix 37" below).

gl4es implements the `glX*` entry points itself and translates GL to GLES, so
it never asks the X server for GLX, and neither fix 4 nor fix 39 affects it. It picks up
`libEGL.so` and `libGLESv2.so`, which `ldconfig` resolves to the DDK blob in
`/opt/omap5-sgx-ddk-um-linux/lib/` rather than to mesa, so the translation
lands on the hardware.

What it reports:

    OpenGL vendor string: ptitSeb
    OpenGL renderer string: GL4ES wrapper
    OpenGL version string: 2.1 gl4es wrapper 1.1.7
    OpenGL shading language version string: 1.20 via gl4es
    direct rendering: Yes

The `DRI3 1.0` / `present 1.2` lines that `libpvrDRI3WSEGL` prints appear here
too, which is the same proof of hardware window integration as the GLES2 smoke
test in `procedure.md`, section 6.

`glxgears` runs at **~870 FPS** in its default 300x300 window and renders
correctly, gears shaded and depth-tested, on the MATE desktop.

![glxgears under gl4es on the MATE desktop](pyra-gl4es-glxgears.png)

This is better than bookworm, not merely equal to it. Bookworm's GLX here is
software rendered; gl4es is not.

### System-wide since fix 37

Since fix 37, gl4es's `libGL.so.1` is the one `ld.so` finds first, so a program
that links `libGL` gets gl4es without the wrapper (`fixes.md`, fix 37, has the
files and the commands for an older card). Before it, mesa's `libGL` came
first and failed for every program, because fix 4 had turned GLX off. Checked
2026-12-14 on the r8 card, with the files set up by hand as in `fixes.md`, the
same programs run before and after:

| Program | Before (mesa's `libGL`) | With gl4es first |
| --- | --- | --- |
| `glxinfo -B`, `glxgears` | `couldn't find RGB GLX visual` | GL4ES wrapper, 2.1; `glxgears` ~830-900 FPS |
| `glmark2` 2023.01 (`--visual-config stencil=8`) | `GLX version >= 1.3 is required` | runs; `build` 435-438 FPS (`glmark2-es2` on the blob: 437) |
| SDL2 2.32.4 renderer, default | software, 51 fps | `opengl` through gl4es, 605 fps |
| SDL2 `SDL_WINDOW_OPENGL` window | `GLX is not supported` | GL 2.1 context on the SGX |
| `glmark2-es2` (GLES2, the blob directly) | 438 FPS `build` | unchanged |
| Firefox ESR 153 | `glxtest`: `GLX extension missing` | `glxtest` sees GL4ES 2.1; starts and draws pages as before (WebGL not checked) |
| GTK3 `GtkGLArea` (`gtk3-demo`, glarea) | no context | a context, but the demo's GLSL 1.30 shader does not compile on GL 2.1 |
| MATE: `mate-session-check-accelerated` | `No hardware 3D support` | `GL4ES wrapper`; the session manager keeps gl4es loaded; panel, marco, caja don't load it |
| Falkon 25.04 (Qt 6.8) | segfault, EGL 3005 | the same: Qt6 loads glvnd's `libGLX`/`libOpenGL`, never `libGL` (`qt-gles.md`). Since fix 39 it runs on llvmpipe (below) |
| mpv 0.40 | segfault | the same. It has no GLX path: it crashes in lavapipe (Vulkan, the default) or in the blob's WSEGL from its DRM context. `--vo=sdl` plays on the SGX through gl4es (fix 38, below) |
| GLU 9.0.2 (`experiments/glu` probe) | no context | draws when the program links `libGL`; if it dlopens `libGL` instead, GLU's calls are lost and `gluBuild2DMipmaps` segfaults ("GLU", below) |
| X server | loads `libglx.so` and glvnd's `libGL` even with GLX off | loaded no GL library (`Disable "glx"`); since fix 39 it loads glvnd's `libGL` on purpose |

SDL numbers: `sdlprobe` (200 64×64 sprites per frame, 800×480, vsync off), 1.5
GHz, SoC 73-74 °C, measured. With batching on (`SDL_RENDER_BATCHING=1`) the
renderers compare as `opengles2` on the blob 617 fps, `opengl` through gl4es
605, software 134. So GL through gl4es costs about 2 % against GLES2 here. SDL2
turns batching off when a program names a driver with `SDL_RENDER_DRIVER`, and
`opengl` then gives 284 fps and `opengles2` 302. Before fix 37 neither GL
renderer existed: SDL loads `libGL` first, finds no GLX and gives up on GL of
any kind, GLES2 included.

The cost: `libavdevice` links `libGL.so.1`, so every ffmpeg-based program
(`ffmpeg`, `ffplay`, mpv) loads gl4es at start. `ffmpeg -version` took 605 ms
against 410 ms (five runs each, measured).

gl4es prints `LIBGL:` lines to stderr from every GL program. `LIBGL_NOBANNER=1`
silences them.

GTK 4 does not go near this. It uses GLES through EGL and is on cairo anyway
(fix 34). The `gl4es` wrapper still works and changes nothing now. A launcher that
sets `LD_LIBRARY_PATH` to a bundled `lib/` holding its own `libGL.so.1` still
gets its own.

**`libgl-dev` and `libGL.so`.** A program that dlopens `libGL.so` before
`libGL.so.1` (glmark2 does) gets glvnd's once `libgl-dev` is installed, because
that package adds the unversioned link. The wrapper doesn't help, because
gl4es's directory has no `libGL.so`. Fix 37 links that name to gl4es too.

### mpv

mpv 0.40's `gpu` and `gpu-next` outputs can't run here. The `auto` context
tries Vulkan and crashes in lavapipe; `--gpu-context=drm` crashes in the blob's
`libpvrDRI3WSEGL` (`XGetXCBConnection`); `x11egl` is refused by the blob
(`Failed to setup EGL`). This mpv build lists no GLX context, so gl4es can't
serve it. Its SDL output can: SDL2's renderer is `opengl` through gl4es, on the
SGX (`[vo/sdl] Using opengl` in `mpv -v`). Fix 38 makes it the default in
`/etc/mpv/mpv.conf`.

Measured 2026-12-15 on the r8 card (`5.6.19-m4-kbdled-sched`), a 30 s
1280×720 30 fps H.264 test clip made with ffmpeg's `testsrc2`, software decode,
fullscreen, 20 s of playback, CPU time from `/proc/<pid>/stat`, SoC 70-80 °C:

| Output | mpv CPU (s) | Xorg CPU (s) | Dropped of 600 | Colors |
| --- | --- | --- | --- | --- |
| `sdl` (gl4es, SGX) | 17.6-17.9 | 0.44 | 0 at 1.5 GHz; 7-9 windowed or fullscreen at a 1.25 GHz thermal cap | right |
| `xv` (GC320) | 15.4 | 1.9-2.0 | 0 | red and blue swapped |
| `xv` with `--vf=format=uyvy422` | 98 | 1.3 | 242 | right |
| `x11` (software) | 32.9-33.9 | 0.89 | 517 | right |
| `gpu`, `gpu-next` (any context), `drm` | crash or refused | | | |

So `sdl` and `xv` cost about the same, 18 s against 17 s of CPU for 20 s of
video, and only `sdl` shows the right colors. The Xv adaptor lists UYVY, YUY2,
YV12 and I420; mpv sends a planar format for `yuv420p`, and the driver swaps
the chroma planes on that path (`rendering-guidelines.md` §1.7). The packed
UYVY path has the right colors, but mpv's conversion to it costs more than the
decode. Battery current was not measured. 1080p was not tried.

`mpv` prints `[vo/sdl] Warning: this legacy VO has bad performance` on every
start; on this card it is the output that works. The `LIBGL:` lines on stderr
come from gl4es (`LIBGL_NOBANNER=1` silences them).

### GLU

Debian's `libGLU.so.1` lists glvnd's `libOpenGL.so.0` as its GL library, not
`libGL.so.1`. Its GL calls carry no symbol versions, so they bind to whichever
library comes first in the global scope. Checked 2026-12-15 on the r8 card with
a probe that places a quad with `gluPerspective`/`gluLookAt`, uploads a texture
with `gluBuild2DMipmaps` and draws a `gluSphere`, reading pixels back
(`experiments/glu`):

- **The program links `libGL.so.1`** (in either order against `libGLU`): GLU
  draws through gl4es. `LD_DEBUG=bindings` shows `libGLU` bound to gl4es's
  `libGL.so.1`. This is how most programs link, and how Fiat Homo and Ante
  Dominum do (`dbp.md`). The `gl4es` wrapper behaves the same.
- **The program links `libGLU` and dlopens `libGL`** (`RTLD_LOCAL` or
  `RTLD_GLOBAL`): GLU's calls go to glvnd, which drops them with no vendor
  current. The matrices stay identity, and `gluBuild2DMipmaps` segfaults.
  `LD_PRELOAD=libGL.so.1` cures it. So does a `libGLU.so.1` whose `NEEDED`
  names `libGL.so.1`, tried from `LD_LIBRARY_PATH` and not installed.

No program on the card links GLU, and none of the tested DBPs is in the second
case. For a DBP that is, `package.user_prerun` (`dbp.md`) can export
`LD_PRELOAD=libGL.so.1`.

gl4es's own package ships no GLU (`dpkg -L libgl-gl4es-pyra`).

### Software GLX since fix 39

Fix 39 turns the X server's GLX back on, with mesa's software provider
(`fixes.md`, fix 39, has the crash and the cure). The ld.so order from fix 37
is unchanged, so a program that links `libGL` still gets gl4es on the SGX.
What changes is the fallback: a program that misses gl4es now gets llvmpipe
instead of no window. Qt6 is the main case (Falkon runs with no environment
set), and so is a program that loads mesa's `libGL` by full path.

To run a program on mesa's software GL on purpose (a "mesa-only" DBP, or to
compare), put glvnd's `libGL` first:

    LD_LIBRARY_PATH=/usr/local/lib/pyra-xorg glxinfo -B    # llvmpipe, GL 4.5

That directory is the one fix 39 makes for the X server. Measured 2026-12-19
(r8 card, `-sched`): `glxgears` 90-102 FPS on llvmpipe against 858-864 on gl4es.
glmark2 `build` was 432 and `glmark2-es2` 431, the same as with GLX off. The
full table is in fix 39.

### Programs that need GLX, and what to do about them

Before fix 37, a program that linked `libGL.so.1` and was started without the
wrapper got glvnd's `libGL`. glvnd asks the X server for GLX, and fix 4 had turned GLX
off, so there was no window at all (since fix 39 it would get llvmpipe). On bookworm the same program ran in
software, slowly. Two kinds of program do this:

- **A DBP from a developer who runs gl4es system-wide.** ptitSeb replaces
  mesa's `libGL` with gl4es on their own Pyra and so forgets the wrapper
  (https://pyra-handheld.com/boards/posts/1703338/: DuckStation build 01
  gave a black screen until it was repacked with `gl4es`).
- **A "mesa-only" program,** one whose author found that it ran with mesa
  and not with gl4es: Ice Field Frenzy
  (https://pyra-handheld.com/boards/posts/1715635/), ft2-clone run in
  mesa mode to dodge audio trouble
  (https://pyra-handheld.com/boards/posts/1704299/).

What it looks like, on the card (r5 release image, 2026-11-21):

| Program | Prints |
| --- | --- |
| SDL2 program (a test program, `SDL_CreateWindow` with `SDL_WINDOW_OPENGL`) | `SDL_CreateWindow: GLX is not supported` |
| SDL 1.2 program (Ice Field Frenzy 1.0.0.2, DBP from the repo) | `Unable to open graphics mode!` (its own message; SDL's error is `Couldn't find matching GLX visual`) |
| plain GLX (`glxinfo`, `glxgears`) | the messages at the top of this page |

**The fix is fix 37.** On a card without it, start a DBP's launcher from a
terminal with the wrapper in front:

    gl4es /usr/local/games/<Exec>

`dbp-run` passes the environment through to the program (checked with Ice
Field Frenzy's launcher, 2026-11-21). `LD_LIBRARY_PATH=/usr/lib/arm-linux-gnueabihf/gl4es`
does the same as the wrapper (checked with the SDL2 test program). The SDL2 test
program then reported `GL_RENDERER: GL4ES wrapper`.

**A "mesa-only" program may only be asking for something gl4es doesn't
have.** Ice Field Frenzy fails under the wrapper too, with the same message.
It asks SDL for a 32-bit depth buffer (`SDL_GL_DEPTH_SIZE` 32), and every
gl4es config has depth 24 (next section). Mesa's software GLX presumably
offers a deeper one; since fix 39 that can be tried with the `LD_LIBRARY_PATH`
line above (not checked). Clamp the request with a small preload
library. gcc is on the image:

    mkdir -p ~/.local/lib
    cat > /tmp/sdl-depth24.c <<'EOF'
    #define _GNU_SOURCE
    #include <dlfcn.h>
    /* SDL_GL_DEPTH_SIZE is 6 in SDL 1.2. gl4es offers depth 24 only. */
    int SDL_GL_SetAttribute(int a, int v) {
      int (*real)(int, int) = dlsym(RTLD_NEXT, "SDL_GL_SetAttribute");
      if (a == 6 && v > 24) v = 24;
      return real(a, v);
    }
    EOF
    gcc -shared -fPIC -O1 -o ~/.local/lib/sdl-depth24.so /tmp/sdl-depth24.c -ldl
    LD_PRELOAD=~/.local/lib/sdl-depth24.so gl4es /usr/local/games/runicefieldfrenzy.sh

With that, Ice Field Frenzy opens fullscreen at 1280x720 and draws its title
screen on the SGX (checked 2026-11-21, through its DBP launcher).
`SDL_GL_DEPTH_SIZE` is 6 in SDL2 too, so the same library should serve an SDL2
program (not tried). To find what a program asks for, log its
`SDL_GL_SetAttribute` calls the same way.

The forum's ft2-clone test build was not tried. The repository now has
ft2-clone 2.26 (2026), which draws with GLES2 on the SGX directly and needs
neither gl4es nor GLX. It plays clean on kernel r4, and so do Farox's
gl4es demos that warned of audio noise ([dbp.md](dbp.md), "Sound-heavy DBPs").
The old trouble predates the AESS fixes.

What does not help:

- `SDL_VIDEO_X11_FORCE_EGL=1`. SDL2 then opens desktop GL through EGL, but
  `libEGL.so.1` is the SGX blob, which has no desktop GL:
  `SDL_CreateWindow: Could not create GLES window surface`.

### Fullscreen crashes under gl4es that a window doesn't have

jedi23's Fade to Black port (F2BGL, https://pyra-handheld.com/boards/posts/1714399/)
crashed under gl4es in fullscreen, "mostly" when gameplay started, with
`ERROR: I/O error on seeking to offset #####!`. It never crashed in a window
or under mesa. That is very likely fix 21's descriptor double-close, but it
can't be shown on this card.

What fits: f2bgl (upstream source, commit `0b84f41`) creates its window,
sets the swap interval and only then opens its data files. It handles `SDL_WINDOWEVENT_RESIZED` by resizing. When
the window changes size, the SGX window system rebuilds its buffers, and the
stock library then closes descriptor numbers it no longer owns. A test program
in f2bgl's order (open eight files after the swap interval, then resize the
window) lost one data file in 3 of 3 runs with the stock library: the file's
descriptor closed from `libpvrDRI3WSEGL.so+0x154d` and its next `fseek`
returned -1. That is the call behind f2bgl's message. With fix 21's library it
lost none in 3 of 3 runs (2026-11-21). Mesa doesn't go through that library.
The guess is that on jedi23's desktop the window manager resized the window
after it went fullscreen, and a window that keeps its size never triggers it.

Why it can't be shown here: the game data is commercial, the DBP needs
`libfluidsynth.so.1` (trixie has `.so.3`), and on this card's MATE a
`SDL_WINDOW_FULLSCREEN_DESKTOP` window already has its full size when created
and isn't resized later, so the trigger doesn't happen here at all. jedi23 was
on buster or bullseye. Bullseye's library has the same bug (fix 21), and
`pyra-wsegl-fdfix.sh` patches it.

### glmark2 needs `--visual-config stencil=8`

`glmark2-es2` and `gl4es glmark2` both stop with

    Error: Failed to find suitable EGL config      (GLX FB config, under gl4es)
    Error: Error: Couldn't get GL visual config!
    Error: main: Could not initialize canvas

The driver is not what refuses. glmark2 picks the config itself. It takes every
config the driver returns and scores each against its default request: depth 1
or more, stencil **0**. A config whose stencil wasn't asked for scores −1000, as
does one with no depth, and glmark2 gives up unless the best score is above zero
(`src/gl-visual-config.cpp` and `src/gl-state-egl.cpp`, glmark2 2023.01). The
SGX has no depth-without-stencil config, because every depth-24 config also has
stencil 8. So every config scores negative. Asking for the stencil fixes both
builds (2026-12-14, release card, glmark2 2023.01+dfsg-2):

    glmark2-es2 --visual-config stencil=8          # SGX 544MP, build scene ~400 fps
    gl4es glmark2 --visual-config stencil=8        # GL4ES wrapper, same

`glmark2-es2` is a GLES2 program, so don't put `gl4es` in front of it. gl4es only
translates desktop GL, and the run fails the same way with it or without it.

**The blob's `eglChooseConfig` follows the spec.** An earlier version of this
section said it matched exactly. That is wrong: a probe
(`experiments/egl-config/`) shows that size requests are minimums. `depth 16` gets
the two depth-24 configs, `red/green/blue 1` and `5 6 5` get the 8-bit ones, and
only `depth 32` gets nothing, because no config has it. The blob offers 16 EGL
configs: RGB 888 and RGBA 8888 at buffer 32 with depth 0 or 24+8, some with
4× MSAA, for ES1, ES2 and pbuffers. A spec-conformant `eglChooseConfig` shim was
built and tested and changed nothing, so it isn't kept.

A program that asks for depth 32 through GLX under gl4es fails inside gl4es's GLX
visual matching, not in EGL. gl4es itself asks EGL for depth 24. The SDL preload
under "Programs that need GLX" is the cure for that case.

Older gl4es made it worse: with gl4es 1.1.5, DuckStation logged
`EGL_BAD_ATTRIBUTE` and `No EGL configs found` and failed to start, and Stunt
Car Remake logged `No EGL configs found (depth=24, stencil=8)` and segfaulted;
updating gl4es fixed both
(https://pyra-handheld.com/boards/posts/1703368/,
https://pyra-handheld.com/boards/posts/1695646/). Several DBPs say to update
gl4es or get artifacts or crashes. The card has `libgl-gl4es-pyra`
1.1.7.1 (checked 2026-11-21), newer than those reports.

### glmark2 results, and why ten scenes fail

Full run under gl4es, 800x600, score **246**. The scenes that run, run at
hardware speeds:

| Scene | FPS |
| --- | --- |
| pulsar | 597 |
| texture (nearest / linear) | 431 / 427 |
| build (vbo) | 413 |
| bump (height) | 407 |
| shading (blinn-phong / gouraud) | 332 / 323 |
| ideas | 203 |
| bump (high-poly) | 172 |
| jellyfish | 148 |
| desktop (shadow) | 133 |
| buffer (all three) | 86 – 106 |
| shadow | 87 |
| desktop (blur) | 70 |
| terrain | 3 |
| refract | 1 |

`terrain` and `refract` are the two heaviest scenes in the suite and are simply
too much for an SGX 544; that is a hardware result, not a translation problem.

Ten scenes — `conditionals`, `function`, `loop`, `effect2d`, `shading=phong` —
fail to start with:

    ERROR: 0:31: Syntax error, 'HIGHP_OR_DEFAULT' macro redefinition

**This is a glmark2 bug and gl4es is not involved.** glmark2 assembles these
shaders by substitution and ends up emitting its precision preamble twice in a
single shader, once at the top and once again inside `main()`. Desktop GL
drivers tolerate an identical redefinition; GLSL ES forbids redefining a macro
at all, and the SGX compiler enforces that. Confirmed by dumping the converted
source with `LIBGL_DBGSHADERCONV=1` — gl4es's output is correct GLSL ES 100 with
the `#if defined(GL_ES)` guards intact — and then by running the same scenes
through `glmark2-es2`, native GLES2 with no gl4es at all, which fails with the
identical error at the same macros.

So the score understates gl4es. Do not read those ten failures as translation
limits.

`LIBGL_SHADERNOGLES=1`, `LIBGL_NOHIGHP=1` and `LIBGL_NOERROR=1` were each tried
against the failing scenes and none of them help, which is consistent with the
fault being in glmark2's generated source rather than in the conversion.

### Reproducing this

`mesa-utils`, `glmark2-x11` and `glmark2-es2-x11` were installed from the
trixie archive for these tests and are not in the base image.

    sudo apt-get install mesa-utils glmark2-x11 glmark2-es2-x11
    DISPLAY=:0 gl4es glxinfo -B
    DISPLAY=:0 gl4es glxgears

`LIBGL_NOBANNER=1` silences gl4es's forty-line startup report;
`LIBGL_DEBUG=1` expands it.

### The other half: programs that link GLES2 directly

gl4es is for programs that want desktop GL. A program that links the archive's
`libGLESv2` instead — which is every Qt5 toolkit program — gets glvnd's
dispatcher rather than the blob, and draws nothing at all, with no error.
`docs/qt-gles.md` has the diagnosis and the one-symlink cure.

---

