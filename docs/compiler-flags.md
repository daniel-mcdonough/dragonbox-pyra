# Compiler flags for the Pyra

> **Type: reference.** How things are and why; not a procedure.

Short version, for anyone who wants the answer and not the reasoning:

```
-march=armv7ve+simd -mfpu=neon-vfpv4 -mfloat-abi=hard -mtune=cortex-a15 -mthumb -O2
```

The rest of this document says why each of those is there, which ones are
measured, and which of the tempting additions are worth nothing.

---

## 1. Start from what Debian gives you, because it is not enough

Debian armhf's baseline is:

    -march=armv7-a+fp -mfloat-abi=hard -mthumb

That baseline exists so packages run on every armhf device, including parts
older and weaker than this one. It costs two things on a Cortex-A15, and both
are silent.

### 1.1 It does not enable NEON

`-march=armv7-a+fp` gives you VFP but **not** Advanced SIMD, and therefore does
not define `__ARM_NEON`.

That macro is what nearly all hand-written NEON in the wild is guarded on. Code
guarded on it does not fail to build and does not warn — it compiles out to the
scalar fallback, and you never find out. This is exactly what happened to the
hand-written NEON audio mixer in Ship of Harkinian: it existed in the tree and
had never once been compiled for this platform.

**This is the single most valuable compiler flag on the platform.** Verify it:

```sh
echo | arm-linux-gnueabihf-gcc -dM -E -march=armv7ve+simd -mfloat-abi=hard - | grep __ARM_NEON
# #define __ARM_NEON__ 1
# #define __ARM_NEON 1
```

Set it in **two** places if you support on-device builds as well as cross
builds: the toolchain file, and the project's own `CMakeLists.txt`. Otherwise a
native build on the device quietly loses it again.

Write the project-side guard generically, not gated on a device name —

```cmake
if(CMAKE_SYSTEM_PROCESSOR MATCHES "^armv7")
    add_compile_options(-march=armv7ve+simd -mfpu=neon-vfpv4 -mfloat-abi=hard)
endif()
```

— so it benefits any 32-bit ARM Linux target and is upstreamable as it stands.

### 1.2 It does not use the hardware divider

Cortex-A15 has `udiv` and `sdiv` in hardware (`idiva` and `idivt` are both in
the device's feature list). Baseline ARMv7-A does not assume they exist, so GCC
emits a call to `__aeabi_uidiv` in libgcc for every integer division.

Measured: `perf` on the untuned build showed **1.6% of time in `__aeabi_uidiv`**.
Rebuilding for `armv7ve` put **591 hardware divide instructions** into a binary
that had none.

`-march=armv7ve` is "ARMv7-A with virtualization extensions", which implies the
integer divide instructions. It is the flag that turns that 1.6% into roughly
nothing.

The honest caveat: **the effect was never isolated.** 1–2% was below the noise
floor of the measurement rig at the time (±13%), so this is justified on
mechanism rather than by a measured delta. A rig that resolves 0.40% now exists
(`profiling-guide.md`), so it could be confirmed properly if anyone cares to.

### 1.3 What on the stock image uses NEON anyway

The baseline in §1.1 decides what the *compiler* may emit. A library can still
use NEON if its authors wrote NEON code and pick it at run time from the CPU's
feature bits. The A15 reports `neon`, so those paths turn on without a rebuild.
Everything else in the image is scalar.

Measured 2026-12-05 on the release card (Debian 13 armhf): each library's
`.text` disassembled as both Thumb and ARM, counting NEON-only mnemonics
(`vld1`–`vld4`, `vst1`–`vst4`, `vmull`, `vqadd`, `vtbl`, `vzip` and similar)
per KB of code. Decoding the wrong instruction set gives a noise floor of
about 0.05/KB for Thumb and 0.6–2/KB for ARM.

| library | NEON | per KB | what it covers |
| --- | --- | ---: | --- |
| pixman 0.44 | **yes**, hand-written ARM assembly | 17.6 (ARM) | X's software rendering: composite, fill, blit |
| libjpeg-turbo | **yes** | 11.0 (Thumb) | JPEG decode and encode |
| libavcodec 61 (ffmpeg) | **yes**, about 12 000 instructions | 1.5 (Thumb) | video and audio decode |
| glibc | **yes**, a little | 0.13 (Thumb) | `memcpy`/`memset` variants chosen at run time |
| OpenSSL 3 | **yes**, by its build attributes (ARM-mode assembly, inside the ARM noise) | 2.2 (ARM) | crypto: ssh, https |
| liborc | at run time | — | generates NEON code on the fly for GStreamer and PulseAudio |
| zlib, libpng, libm, libstdc++, Xorg, SDL2, speexdsp, libpulsecommon | no sign above noise | ≤ 0.2 (Thumb) | |

Everything not in the "yes" rows is compiled C and C++ on the §1.1 baseline:
games, emulators, Python, the desktop, most libraries. So is the
`armsoc-omap5` X driver.

**The kernel doesn't change this.** Kernel code is built without FP or NEON
on every architecture. `5.6.19-m4-kbdled-sched` has `CONFIG_KERNEL_MODE_NEON=y`,
which lets specific modules use NEON, but no NEON crypto or CRC module is
enabled. The only user is the RAID XOR module (`XOR_BLOCKS=m`), which was not
loaded on the card.

**Pyrafox (Firefox 160.0.1 DBP) uses NEON where it counts.** It is built for
the §1.1 baseline (`readelf -A`: VFPv3-D16, no SIMD tag) and is mostly ARM
mode, with run-time NEON paths. Measured 2026-12-06 on the stock bookworm
card (Debian 12) with `perf record -a`, about 20 s per test. Each sample was
classified from the raw instruction bytes. ARM or Thumb mode was judged from
the surrounding words, because objdump guesses wrong here (see below):

| test | libxul share of all samples | of those, on a NEON instruction |
| --- | ---: | ---: |
| VP9 video, 480p | 43% | 23% |
| AV1 video, 480p | 43% | 19% |
| page of large JPEGs | 32% | 3% |

During video, nearly all of the NEON time is one routine in the WebRender
software compositor (`SwComposite` and `Renderer` threads), which looks like
YUV→RGB conversion. Decoding does not use Pyrafox's bundled codecs. It goes
through the system ffmpeg instead. VP9 runs in bookworm's `libavcodec59`,
with 42% of its samples on NEON instructions. AV1 goes from there to
bookworm's `libdav1d6`, with 40% on NEON. Trixie's `libdav1d7` 1.5.1 carries
the same ARM-mode NEON assembly: about 25% of its `.text` is NEON words, the
same as bookworm's, and Debian's armhf build log assembles all 17
`src/arm/32/*.S` files. The same tests on the release card (Debian 13,
`libavcodec61`, `libdav1d7`) match bookworm. libxul is 46% of all samples
with 24% of those on NEON for VP9, and 44% with 22% for AV1. libavcodec has
39% of its samples on NEON for VP9, and libdav1d has 42% for AV1.

**Counting NEON in a stripped library can mislead.** GNU objdump chooses ARM
or Thumb from the nearest exported symbol. In a Thumb-built library, the
hidden ARM-mode assembly behind it therefore gets decoded as Thumb, and its
NEON disappears from the count: about 200 NEON instructions instead of about
12 000 for dav1d. llvm-objdump with `--triple=armv7` also undercounted
trixie's dav1d. A count near zero is not proof of no NEON. Check the raw
bytes: in ARM mode, NEON instructions are 32-bit words whose top byte is
`0xF2`, `0xF3`, or `0xF4` (loads and stores). Compiled Thumb code has 1–3% of
such words, while hand-written NEON assembly reaches about 25% of `.text`.

**Built with the §2 flags so far:** Ship of Harkinian
(`Shipwright-pyra`'s toolchain file), llama.cpp (`pc/pyra-llama-build.sh`,
`docs/llama-cpp.md`), and the mupen64 test harness.

**What that means for rebuilding.** The NEON that matters to the desktop
(pixman, video, JPEG, `memcpy`, crypto) is already live. Rebuilding ordinary
packages with these flags buys the hardware divider and A15 scheduling, a few
percent at most. The big wins come from code that carries its own NEON behind
`__ARM_NEON` and so compiled it out: llama.cpp got 3.4×, and the SoH audio
mixer (§1.1) was the same story. Emulators and game engines are the likely
candidates. Dormant NEON is not automatically worth having, though: speexdsp
(PulseAudio's resampler) has it compiled out, and building it in saves 0.08% of
a core (`experiments/speexdsp-neon/`). Measure first.

To repeat the count for one library (on a PC, with LLVM installed):

```sh
llvm-objdump -d --triple=thumbv7-linux-gnueabihf --mattr=+neon,+vfp4 lib.so |
  grep -c -E '\b(vld[1-4]|vst[1-4]|vmull|vqadd|vqsub|vshrn|vqmovn|vtbl|vzip|vuzp|vrhadd|vhadd|vpadd|vqdmulh|vmovl)\.'
```

Repeat with `--triple=armv7-linux-gnueabihf` for hand-written ARM-mode
assembly, and divide by the size of `.text`. `readelf -A` alone is not
enough: pixman and ffmpeg write their assembly so the library isn't tagged as
needing NEON, and they report no `Tag_Advanced_SIMD_arch`.

---

## 2. The flags, one at a time

### `-march=armv7ve+simd`

ARMv7-A plus virtualization extensions plus Advanced SIMD. Gets you NEON and
hardware divide in one flag.

**Cost:** the binary will not run on an ARMv7 part without the divide
instructions — older Cortex-A8 and A9 devices, most notably. If you need one
binary for a fleet of armhf handhelds, use `-march=armv7-a+neon-vfpv4` instead
and accept the libgcc division calls.

### `-mfpu=neon-vfpv4`

Redundant with `+simd` on modern GCC, harmless, and worth spelling out because
plenty of build systems still key off `-mfpu`. `neon-vfpv4` is the correct
value: it gives NEON **with** fused multiply-add, which `neon` alone (which
means `neon-vfpv3`) does not.

### `-mfloat-abi=hard`

Non-negotiable. The whole userspace is hard-float; a soft-float object will not
link against it.

### `-mtune=cortex-a15`

Tunes scheduling for this core without restricting the instruction set. Prefer
this over `-mcpu=cortex-a15`, which also sets the architecture and pins the
binary to this part.

Do not expect much from it. The A15 is **out-of-order** — it reorders around the
compiler's scheduling decisions. Instruction scheduling flags matter far more on
an in-order A7 or A8 than they do here.

### `-mthumb`

Debian's default, and keep it. Thumb-2 code is roughly 25–30% smaller than ARM
code at similar performance, and **instruction cache footprint is a real concern
on this part specifically**: 32 KB of L1 I-cache per core, and the Spectre v2
workaround on the A15 invalidates the *entire* I-cache on every `switch_mm`
(see `kernel-notes.md` §5). Smaller code refills faster.

### `-O2`, not `-O3`

`-O3` adds aggressive loop unrolling and vectorisation that inflate code size,
and on a 32 KB I-cache with a permanent invalidation tax that trade is not
obviously good. **No win from `-O3` was measured here.**

This is a judgement, not a measurement — and it is the flag most worth
re-testing now that a 0.40% rig exists. If you do test it, test `-O3` on the
hot translation units only, not the whole tree.

### `-ffast-math`

Reasonable for games; it is what the Switch build of Ship of Harkinian already
uses. It relaxes IEEE semantics, so do not apply it to code that depends on NaN
propagation, signed zero, or reproducible floating point across platforms —
which includes anything doing deterministic simulation or replay.

---

## 3. What is not worth adding

**LTO.** Unmeasured here. Plausible on paper for the same I-cache reason as
`-mthumb`, and it substantially increases build time and memory on a cross
build. If you try it, measure it; do not assume it. Two forum ports used it,
neither measured: ptitSeb's Doom 3 "faster build (using lto)"
(https://pyra-handheld.com/boards/posts/1695695/), and jedi23's Firefox
rebuild with PGO, ThinLTO and frame pointers off, "slightly noticeable
performance improvements" (https://pyra-handheld.com/boards/posts/1726809/).

**`-funroll-loops`.** See `-O3`. Code size on a 32 KB I-cache.

**PGO.** Would probably pay on the Fast3D-style interpreter loop that dominates
this class of workload, and nobody has measured it (jedi23's Firefox build
above is the one anecdote). Recorded as an idea, not a
recommendation.

**A blanket archive rebuild with these flags.** This one is a genuine trap and
it is worth stating plainly, because it is the obvious idea and it is wrong.

The two libraries that would matter most **already dispatch NEON at runtime**.
`libpixman-1.so.0` carries an `arm-neon` path and selects it on this CPU.
ffmpeg does the same. PulseAudio detects NEON and logs `sconv_neon.c`,
`mix_neon.c` and `remap_neon.c` initialising. Rebuilding any of them buys close
to nothing, and the cost is permanent divergence from the Debian archive — a
maintenance burden that outlasts the speedup.

**Rebuild the thing you profiled, not the archive.** What is worth targeting is
code with no runtime dispatch and a hot inner loop: emulator cores,
decompression, specific image and audio codecs, and your own project.

---

## 4. Cross-building

The practical setup used here is a Docker container with
`arm-linux-gnueabihf-gcc` and a CMake toolchain file. Two things that are easy
to get wrong:

**Link against the right GLES library.** `find_library(GLESv2)` finds libglvnd's
`libGLESv2.so`, whose `DT_NEEDED` is `libGLESv2.so.2`. The DDK's SONAME is
`libGLESv2.so.**1**`. A build that links glvnd compiles cleanly, links cleanly,
and then **fails at runtime with shader compilation errors and an empty info
log** — which looks like a shader bug and is a linkage bug. Point the build at
the DDK explicitly. Full detail in `gpu-optimization.md` §7.

**A program that links GLES directly and an SDL that `dlopen`s GLES must resolve
to the same library.** They do not by default on this machine.

---

## 5. Verifying a build actually got what you asked for

Do all four. Each of these has caught a real mistake on this project.

```sh
# 1. NEON really enabled?
echo | arm-linux-gnueabihf-gcc -dM -E $YOUR_FLAGS - | grep __ARM_NEON

# 2. Hardware divide actually emitted?
arm-linux-gnueabihf-objdump -d yourbinary | grep -cE '\b(udiv|sdiv)\b'

# 3. NEON instructions actually present?
arm-linux-gnueabihf-objdump -d yourbinary | grep -cE '\bv(mla|mul|add|ld1|st1)\b'

# 4. Right GLES SONAME?
arm-linux-gnueabihf-readelf -d yourbinary | grep GLESv2
# want: libGLESv2.so.1   not: libGLESv2.so.2
```

And on the device, at startup, print `GL_RENDERER` and check it is non-NULL and
contains `PowerVR`. The silent-NULL context failure mode looks exactly like
success until the first draw.

---

## 6. A trap in hand-written NEON

NEON intrinsics are **not** portable between AArch32 and AArch64, and the usual
`__ARM_NEON` guard does not distinguish them.

The Ship of Harkinian audio mixer was guarded correctly on `__ARM_NEON`, but its
body used `vmull_high_n_s16` and `vmull_high_s16` — **A64-only intrinsics**. On
aarch64 targets `__ARM_NEON` is always defined, so it compiled everywhere it was
tested. On armhf it is a hard compile error:

    error: implicit declaration of function 'vmull_high_n_s16'

So that path had **never** been buildable on 32-bit ARM, and it failed loudly
rather than degrading to the scalar reference.

If you are porting hand-written NEON from a 64-bit target, assume every
`*_high_*` intrinsic needs rewriting. A high-half widening multiply is a
widening multiply of the upper four lanes — `vmull_s16(vget_high_s16(a), ...)`.
