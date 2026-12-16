# Does GLU draw through gl4es?

Yes when the program links `libGL`. No when it links only `libGLU` and dlopens
`libGL` itself. Checked 2026-12-15 on the release card (r8,
`5.6.19-m4-kbdled-sched`, fix 37 in place, `libglu1-mesa` 9.0.2-1.1+b3).

Debian's `libGLU.so.1` lists glvnd's `libOpenGL.so.0` as its GL library, not
`libGL.so.1`. Its 40 GL imports (`glMultMatrixd`, `glTexImage2D`,
`glVertex3f`, ...) carry no symbol versions, so `ld.so` binds them to the first
library in the global scope that defines them.

`glu-probe.c` draws three things through GLU, reads pixels back and prints PASS
or FAIL for each: a quad placed with `gluPerspective` and `gluLookAt`, a texture
uploaded with `gluBuild2DMipmaps`, and a `gluSphere`. There are no GLU headers on
the image, so it declares the prototypes itself. Build and run it on the card:

    G=/usr/lib/arm-linux-gnueabihf/libGLU.so.1
    gcc -Wall -O1 -o glu-probe glu-probe.c -Wl,--no-as-needed -lGL $G -lX11 -ldl
    gcc -Wall -O1 -o glu-probe-dl glu-probe.c $G -lX11 -ldl
    DISPLAY=:0 ./glu-probe                    # links libGL and libGLU
    DISPLAY=:0 ./glu-probe-dl dlopen          # dlopens libGL.so.1, RTLD_LOCAL
    DISPLAY=:0 ./glu-probe-dl dlopen-global   # the same with RTLD_GLOBAL

Without `--no-as-needed`, gcc drops `libGL` from the first build, because the
probe reaches GL through `dlsym`.

| Setup | Result |
| --- | --- |
| links `libGL`, then `libGLU` | all PASS |
| links `libGLU`, then `libGL` | all PASS |
| dlopens `libGL.so.1`, `RTLD_LOCAL` | the quad fills the window (GLU's matrices lost), then a segfault in libc inside `gluBuild2DMipmaps` |
| dlopens it, `RTLD_GLOBAL` | the same |
| dlopen, with `LD_PRELOAD=libGL.so.1` | all PASS |
| dlopen, either flag, with a `libGLU.so.1` whose `NEEDED` says `libGL.so.1` | all PASS |
| links both, with that `libGLU.so.1` | all PASS |

`LD_DEBUG=bindings` shows why. When the program links `libGL.so.1`, gl4es is in
the global scope before `libOpenGL.so.0`, which loads later as GLU's dependency.
So `libGLU` binds `glMultMatrixd` to `/usr/local/lib/pyra-gl4es/libGL.so.1`.
When the program dlopens `libGL`, `libOpenGL.so.0` is already in the scope and
`libGL` is either outside it or after it. GLU's calls then go to glvnd, and with
no glvnd vendor current, glvnd ignores them. The crash fits GLU getting no
answer from `glGetString` (NULL) and handing it to a libc string function. The
backtrace stops in libc, so that cause is inferred, not traced.

The relinked `libGLU.so.1` was made on the PC for the test by overwriting the
`libOpenGL.so.0` string in its `.dynstr` with `libGL.so.1` (shorter, padded with
NULs). Neither the PC nor the card has `patchelf`. The copy was tried from a
directory on `LD_LIBRARY_PATH`, and nothing was installed.

Nothing installed on the card links `libGLU` (`apt-cache rdepends --installed`
names only the `xorg` metapackage, and no binary in `/usr/bin` or `/usr/games`
has it in `NEEDED`). The DBPs known to use it, Fiat Homo and Ante Dominum, link
`libGL.so.1` directly ([docs/verification-log.md](../../docs/verification-log.md)),
which is the working case.
