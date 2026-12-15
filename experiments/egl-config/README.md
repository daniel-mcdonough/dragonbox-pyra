# Does the SGX blob's eglChooseConfig match exactly?

No. Checked 2026-12-14 on the release card (DDK 1.14@3699939) because
`glmark2-es2` failed with `Failed to find suitable EGL config`, and the docs
blamed the blob for treating size attributes as exact.

`eglchoose-probe.c` sends a set of loose requests to `eglChooseConfig` and
prints how many configs each gets. It uses no EGL headers (the image has none).
Build and run it on the card:

    gcc -Wall -O1 -o eglchoose-probe eglchoose-probe.c -ldl
    DISPLAY=:0 ./eglchoose-probe

| Request | Configs |
| --- | --- |
| nothing | 3 |
| red/green/blue 1 | 3 |
| red/green/blue 5 6 5 | 3 |
| depth 16 | 2 |
| depth 24 | 2 |
| depth 32 | 0 |
| alpha 0 | 3 |
| stencil 1 | 2 |
| RGBA 8888, depth 24, stencil 8, window, ES2 | 2 |
| RGB 888, depth 16, window, ES2 | 2 |
| buffer 16 | 3 |

Size requests are minimums, as EGL 1.4 section 3.4.1 says. `depth 16` gets the
depth-24 configs and `5 6 5` gets the 8-bit ones. Only `depth 32` is empty,
because no config has it. The blob's 16 configs: RGB 888 / RGBA 8888, buffer 32,
depth 0 or 24 with stencil 8, some with 4x MSAA, for ES1, ES2 and pbuffers.

A replacement `libEGL.so.1` with a spec-conformant `eglChooseConfig` was built
and run in front of the blob. It returned the same configs for every request
above. glmark2 still failed, because glmark2 scores the configs itself and
rejects any config that has a stencil it didn't ask for. The cure is
`--visual-config stencil=8` ([docs/gl4es.md](../../docs/gl4es.md)). The shim
was dropped.
