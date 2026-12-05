# llama.cpp on the Pyra

> **Type: reference and procedure.** Building llama.cpp for the Pyra, benchmarking
> it honestly, and what the numbers say.

Short version: build it with NEON or don't bother, and expect a 1.2B model to
generate a little under one token per second. With
`LFM2.5-1.2B-Instruct-Q4_K_M` and two threads, after a thermal soak:

| build | prompt | generation |
| --- | ---: | ---: |
| Debian's default armhf flags | 0.38 tok/s | 0.26 tok/s |
| `-mcpu=cortex-a15 -mfpu=neon-vfpv4` | **2.01 tok/s** | **0.88 tok/s** |

A 100-token reply takes about two minutes. The measurement, its conditions and
the raw logs are in `experiments/llama-cpp/`.

---

## 1. Why the flags matter so much here

Debian's armhf baseline has no NEON (`docs/compiler-flags.md` §1.1), and ggml
adds no flags of its own for 32-bit ARM. Configure with `GGML_NATIVE=OFF` and no
`CMAKE_C_FLAGS`, and every matrix kernel is plain scalar C. That is the
"default" row above. With `-mfpu=neon-vfpv4`, ggml's `__ARM_NEON` paths and FMA
switch on, and generation is 3.4 times faster.

The flags used:

    -mcpu=cortex-a15 -mfpu=neon-vfpv4 -mfloat-abi=hard -mfp16-format=ieee

`-mcpu=cortex-a15` is the same ISA as the `-march=armv7ve+simd
-mtune=cortex-a15` in `docs/compiler-flags.md`. `-mfp16-format=ieee` is there
for ggml's `__fp16` storage type and was not measured on its own.

## 2. Building

Cross-compile on a PC. A native build on the Pyra's two cores takes far longer,
and it needs cmake installed on the card.

    pc/pyra-llama-build.sh

It builds `llama-bench` twice (default and tuned flags) and tinymembench, in a
debian:trixie container, into `../dragonbox-pyra-build/llama/` (or
`$PYRA_BUILD_DIR/llama`). It's pinned to the llama.cpp commit that was
measured; `LLAMA_REF=<commit>` builds another. The binaries link ggml
statically, and libgomp, libstdc++ and libc dynamically. All three are on the
card.

Only `llama-bench` is built. In current llama.cpp, `llama-cli` isn't a target
once the server is turned off. To get it, drop `-DLLAMA_BUILD_SERVER=OFF` and add
the target.

## 3. Benchmarking without fooling yourself

Copy `llama-bench`, the model and `device/pyra-llama-bench.sh` to the card,
then run:

    ./pyra-llama-bench.sh tuned ./llama-bench model.gguf -t 1,2 -p 64 -n 32 -r 3

The script soaks both cores until the temperature levels off, runs the bench
on the `performance` governor, and logs `cpu_thermal` and the clock every 2 s.
Skip the soak and the first test runs on a cool die at 1.5 GHz, the rest don't,
and the 1- and 2-thread columns are no longer comparable.

**The sustained clock is 1.25 GHz.** `pyra-thermal` caps the ceiling at
1250 MHz above 77 °C on `cpu_thermal`, and 1000 MHz above 82 °C. A two-core
load sits on those rungs. Writing `scaling_max_freq` doesn't help, because the
daemon rewrites it every 2 s. `PIN=1` stops the daemon and holds 1.5 GHz, but on
2026-12-04 that reached 97.7 °C inside the soak and was aborted. The Pyra
can't sustain 1.5 GHz on both cores, so a pinned figure would describe a
machine nobody has.

## 4. What limits it

**The CPU, not memory bandwidth.** Generating a token reads every weight once,
so the bandwidth ceiling is roughly streaming-read bandwidth ÷ model size. On
this card that's 2.8–3.4 GB/s (`docs/memory-optimization.md` §1) ÷ 694.76 MiB,
about 4–5 tok/s. The measured 0.88 tok/s uses about a fifth of that, and a
second thread adds 1.7×. A bandwidth-bound workload would gain neither way.

So the levers, in the order worth trying:

1. **The quant type.** Q4_K unpacks with more arithmetic per weight than Q4_0
   or Q8_0, and ARMv7 has no integer dot-product instructions. Q4_0 and Q8_0
   have the simplest 32-bit NEON kernels. Q8_0 reads twice the bytes but may
   still win while compute is the limit. *Not measured yet.*
2. **A smaller model.** Time per token scales with parameter count whether
   the limit is compute or bandwidth.
3. **Two threads, no more.** There are two cores.

Things that won't help: the GPU (SGX544, no usable compute API) and the
Cortex-M4s (`docs/m4-ipu.md`, far slower than an A15). A15-specific repacked
kernels (`Q4_0_4_4` and its successors) exist only for 64-bit ARM.

## 5. The model that was measured

`LFM2.5-1.2B-Instruct-Q4_K_M.gguf`, 730,895,168 bytes, sha256
`b1b3de114215d9507409a662a501a631095a479a419584e8a2ded6304b19b4f5`. LFM2 is a
hybrid convolution/attention architecture; llama.cpp at the pinned commit
supports it.
