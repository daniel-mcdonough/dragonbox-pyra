# speexdsp with NEON: measured, not worth it

PulseAudio on the Pyra converts 44.1 kHz streams to the 48 kHz sink with
`speex-float-1` (`docs/audio.md`). speexdsp has a NEON inner product for that
path (`resample_neon.h`), but only builds it when the compiler flags already
allow NEON. There is no run-time check, and Debian's armhf flags don't allow it,
so the packaged library has none. **Rebuilt with NEON it is 6% faster, on a
resampler that uses 1.3% of a core: a saving of 0.08% of a core.** Not worth
carrying a rebuilt package for.

Measured 2026-12-05 on the release card (Debian 13, speexdsp 1.2.1-3).

## Method

Debian's source (`apt-get source speexdsp`, 1.2.1-3) cross-built twice in a
debian:trixie container with `crossbuild-essential-armhf`:

| build | CFLAGS | `USE_NEON` |
| --- | --- | --- |
| debian | `dpkg-buildflags` for armhf (`-g -O2` plus hardening) | 0 |
| neon | the same plus `-march=armv7ve+simd -mfpu=neon-vfpv4 -mtune=cortex-a15` | 1 |

The control build exists so a difference can't come from the build itself.
`rsbench.c` does what PulseAudio does: `speex_resampler_init(2, 44100, 48000,
1)` and `speex_resampler_process_interleaved_float` over 10 ms blocks of a
stereo sine, timed with `CLOCK_PROCESS_CPUTIME_ID`. It was run against the
system library and, through `LD_LIBRARY_PATH`, the two builds: 300 s of audio
per run, five alternating rounds, `performance` governor, pinned to cpu1. The
clock stayed at 1.5 GHz throughout.

## Result

| library | CPU for 300 s of audio | share of a core |
| --- | ---: | ---: |
| system (Debian package) | 3.801–3.806 s | 1.27% |
| debian (control rebuild) | 3.769–3.772 s | 1.26% |
| neon | 3.572–3.576 s | **1.19%** |

Spread between rounds was under 0.2%. All three produce the same output
checksum. The raw log is `results-2026-12-05.txt`.

## Why so little

`speex-float-1` filters with 16 taps, so the inner product NEON speeds up is
short, and loop overhead and per-sample bookkeeping take most of the time.

This also corrects a reading of `docs/audio.md`. The 4.6% of a core that
`speex-float-1` was found to add, measured end to end under `ondemand`, is
mostly not the resampling arithmetic. The arithmetic is 1.3% at 1.5 GHz. The
rest is PulseAudio's own work on a resampled stream (format conversion to
float and back, extra buffering), at whatever clock `ondemand` chose.
