# llama.cpp on the Pyra, measured

Does llama.cpp run usefully on the Pyra's two Cortex-A15s, and what do compile
flags buy? **NEON flags make it 3.4 times faster. Even so, a 1.2B model
generates under one token per second, and the limit is the CPU, not memory
bandwidth.** `docs/llama-cpp.md` has the how-to and what to try next.

Measured 2026-12-04 on the release card (`5.6.19-m4-kbdled-sched`,
`pyra-undervolt` on, `pyra-thermal` running), over USB ethernet, mains power.

| | |
| --- | --- |
| llama.cpp | `e339c7d31d5c8eeba9d874277289071a4600c6f3`, `llama-bench` only |
| Built by | `pc/pyra-llama-build.sh` (gcc 14.2, debian:trixie cross, static ggml) |
| Model | `LFM2.5-1.2B-Instruct-Q4_K_M.gguf`, 694.76 MiB, 1.17 B params, sha256 `b1b3de11…b19b4f5` (full hash in `docs/llama-cpp.md`) |
| Governor | `performance`; ceiling decided by `pyra-thermal` |
| Soak | both cores busy for ≥ 180 s until `cpu_thermal` stopped rising, then the bench |

## Result

| build | flags | threads | prompt (t/s) | generation (t/s) |
| --- | --- | ---: | ---: | ---: |
| default | none: Debian armhf, ARMv7 + VFPv3-D16, **no NEON** | 1 | 0.23 (pp32) | 0.16 (tg16) |
| default | | 2 | 0.38 (pp32) | 0.26 (tg16) |
| tuned | `-mcpu=cortex-a15 -mfpu=neon-vfpv4 -mfloat-abi=hard -mfp16-format=ieee` | 1 | 1.21 (pp64) | 0.51 (tg32) |
| tuned | | 2 | **2.01** (pp64) | **0.88** (tg32) |

`llama-bench -r 2` for default, `-r 3` for tuned; every ± was 0.00–0.03.
Generation is 3.2× (1 thread) and 3.4× (2 threads) faster tuned. The prompt
lengths differ (32 against 64 tokens, to keep the scalar run under an hour), so
the prompt ratio of 5.3× is approximate; generation is like for like.

Clock while each bench ran (`scaling_cur_freq`, every 2 s):

| build | 1.5 GHz | 1.25 GHz | 1.0 GHz | `cpu_thermal` avg / max |
| --- | ---: | ---: | ---: | --- |
| default | 25% | 62% | 13% | 76.5 / 82.8 °C |
| tuned | 1% | 76% | 23% | 76.7 / 83.6 °C |

The tuned build ran at a slightly *lower* clock, so 3.4× understates it
a little.

## What this says

**It is compute-bound.** 0.88 tokens/s × 694.76 MiB read per token is about
0.64 GB/s of weights, against 2.8–3.4 GB/s of streaming NEON reads measured on
the same card (`tinymembench-cool.txt`). That's about a fifth. A second thread
adds 1.7×, which a bandwidth-bound workload would not get. Q4_K unpacks with
more arithmetic per weight than Q4_0 or Q8_0, and ARMv7 has none of the integer
dot-product instructions newer kernels lean on, so the quant type is the next
lever, not more flags.

**The sustained clock is 1.25 GHz, not 1.5.** `pyra-thermal` caps at 1250 MHz
above 77 °C on `cpu_thermal`, and a two-core load sits on that rung, dropping
to 1000 MHz above 82 °C. A third run with the daemon stopped and 1.5 GHz held
reached **97.7 °C during the soak** and was aborted by the script's 92 °C
guard (checked every 5 s then, which is why it overshot; the committed
`device/pyra-llama-bench.sh` checks every 2 s). So there is no 1.5 GHz figure,
and on this fanless case there is not going to be a sustained one.

## Bandwidth, for the arithmetic

tinymembench at `a2cf6d7`, single thread, `performance` governor, started at
43 °C (it warmed to 79 °C and spent part of the run at 1.25 GHz):

| test | MB/s |
| --- | ---: |
| standard `memcpy` | 926.5 |
| NEON read | 2784.0 |
| NEON read, 64-byte prefetch | 3384.7 |
| NEON copy, prefetched | 1082.9 |

This corrected `docs/memory-optimization.md` §1, which had quoted a 1 MB
(L2-resident) `memcpy` of 2130 MB/s as DRAM bandwidth.

## Caveats

- One model, one quant, one run of each configuration.
- The runs used an earlier draft of `device/pyra-llama-bench.sh`: same soak
  rule and logging, 5 s guard interval, and no governor restore on exit (done
  by hand afterwards).
- The committed script was then run on the card in both modes: 2 threads gave
  2.02 pp16 / 0.90 tg8, in line with the table, and `PIN=1` aborted at 92.1 °C
  with the daemon and governor put back.
- The first tinymembench run (in `run-tuned-and-pinned.log`) came straight after
  the default bench, hot; its figures are about 10% below the cool run.

## Files

| file | what |
| --- | --- |
| `bench-default.txt`, `bench-tuned.txt` | `llama-bench` tables |
| `temps-default.log`, `temps-tuned.log` | epoch, `cpu_thermal` m°C, `scaling_cur_freq` kHz, every 2 s during the bench |
| `run-default.log` | the default run's soak and table, as printed |
| `run-tuned-and-pinned.log` | the hot tinymembench excerpt, the tuned run, and the aborted pinned run (starts with the tail of the default run) |
| `tinymembench-cool.txt` | full tinymembench output, cool start |
