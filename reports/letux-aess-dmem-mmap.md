# omap-aess: MultiMedia1 LP maps DMEM into userspace, and DMEM drops 16- and 8-bit stores

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-pcm.c`: `omap_aess_hardware.info`
(line 71) and `omap_aess_pcm_mmap()` (lines 424-448) in omap-aess-7.3
**Affects:** the MultiMedia1 LP (ping-pong) front end, for any client that
writes the ring through mmap without whole-word stores
**Severity:** audible corruption of most music on the Pyra (anything
PulseAudio resamples), silence from alsa-lib's rate plugin, SIGBUS when the
ring is read back
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port (`experiments/aess/0013`-`0032`). The fix is `experiments/aess/0032`.
**Reproduced on 7.3.7 on the Pyra, 2026-12-04 (`docs/aess-letux-7.3.md`, *Run on hardware*):** MMAP offered, 16/8-bit stores 6144/6144 wrong, 32-bit none.

---

## Summary

For MultiMedia1 LP, `runtime->dma_area` is the AESS's own DMEM:
`omap_aess_pcm_hw_params()` sets it to `io_base + dst`, where `dst` is the
`D_PING` region. `omap_aess_pcm_mmap()` then `io_remap_pfn_range()`s that DMEM,
uncached, into the process, and `SNDRV_PCM_INFO_MMAP | MMAP_VALID` is
advertised, so ALSA and PulseAudio use it by default.

DMEM keeps only 32-bit stores. A 16- or 8-bit store to it is dropped without a
fault. Whole-period `memcpy` from an aligned buffer survives. Anything else
loses samples, and the DSP plays whatever the previous lap of the ring left
there.

## Evidence

`experiments/aess/dmem-store-width.c` opens `hw:L15,5` (MultiMedia1 LP) with
`MMAP_INTERLEAVED`, S16_LE, 48 kHz, 4 x 1536-frame periods. It writes the
6144-word ring through the mapping with a pattern, never starts the stream,
and reads it back:

| writes | words wrong, of 6144 |
| --- | --- |
| 32-bit stores | 0 |
| 16-bit stores | 6144 |
| 8-bit stores | 6144 |
| `memcpy`, whole ring | 0 |
| `memcpy`, odd-sized chunks | 4 |

What it did to real playback, recorded at the headphone jack and fitted against
the source in 250 ms windows (development log §35):

- A 48 kHz file at full and at half level was clean throughout.
- The same music at 44.1 kHz, resampled to 48 kHz by PulseAudio, was clean for
  about 2 s. After that the residual was as loud as the music.
- CPU clock made no difference: still bad pinned at 1.5 GHz, still clean at
  500 MHz.
- **The bad stretches are old audio.** Each 10 ms window of the recording was
  searched for within +/-20000 frames of the source. One window in five came
  from exactly 128, 256 or 384 ms earlier, which is one, two or three laps of
  the 6144-frame ring. It sounds like a scratched record.
- `plughw:L15,5` with alsa-lib's rate converter played **silence**, because
  the rate plugin writes 16-bit samples into the mapping.
- Recording PulseAudio's sink monitor (`aess.monitor`) killed PulseAudio with
  **SIGBUS**, because it reads the mapping back.

PulseAudio's resampler is not at fault. The same stream into a null sink,
recorded digitally, matched an offline resample to -55 dB.

## Fix

Stop offering mmap for this front end, and do the stores in the driver with
32-bit writes. As tested on 5.6 (`experiments/aess/0032`):

- Drop `SNDRV_PCM_INFO_MMAP` and `SNDRV_PCM_INFO_MMAP_VALID` from
  `omap_aess_hardware`, and drop the `.mmap` op, so ALSA offers read/write
  access only.
- Add a copy op that bounces through a small stack buffer and writes DMEM with
  `__iowrite32_copy()`, rather than trusting the default `copy_from_user()`
  into `dma_area` to stay word-aligned. Every frame is 4 or 8 bytes, so `pos`
  and `bytes` are whole words. Reject anything that is not.
- The op is shared by every front end on the component, and only MM1 LP has
  DMEM behind `dma_area`, so the other front ends keep the plain copy.

On 5.6 that was `.copy_user`. **7.3 has the iov_iter form instead**:

    int (*copy)(struct snd_soc_component *component,
                struct snd_pcm_substream *substream, int channel,
                unsigned long pos, struct iov_iter *iter,
                unsigned long bytes);

So in 7.3 the loop would be `copy_from_iter(chunk, n, iter)` followed by
`__iowrite32_copy(dst, chunk, n / 4)`. That port is straightforward but has
not been compiled.

Results on 5.6 with the fix, on the running unit:

| check | before | after 0032 |
| --- | --- | --- |
| mmap of `hw:L15,5` | granted, drops sub-word stores | refused |
| PulseAudio, 44.1 kHz music, mmap left on | crackle | 650 of 650 windows clean |
| recording `aess.monitor` | PulseAudio dies of SIGBUS | works |
| `plughw:L15,5`, 48 kHz file | plays | plays |
| `plughw:L15,5`, 44.1 kHz file | plays silence | **fails to open** |

The last row is the one cost. alsa-lib's rate plugin cannot settle hw params
against a read/write-only slave with exactly four periods ("Unable to install
hw params", period 1411 against 1536). It played silence before, so nothing
that used to work stopped working.

A way to keep mmap, not attempted: keep the ring in normal RAM and copy each
period into DMEM from the ping-pong IRQ. The cost is that the firmware may then
read a period the application has not finished writing.

## How to verify

1. On an unpatched kernel, build `experiments/aess/dmem-store-width.c`
   (`gcc -O2 -Wall -o dmem-store-width dmem-store-width.c -lasound`) and run it
   with PulseAudio suspended (`pasuspender -- ./dmem-store-width`). The card
   name and the device number in the source (`hw:CARD=L15,DEV=5`) are the
   Pyra's; change them to the MultiMedia1 LP PCM on your board. Expect 6144
   of 6144 wrong for 16- and 8-bit stores.
2. Play a 44.1 kHz music file through PulseAudio on that PCM with mmap
   enabled, and listen for crackle starting about 2 s in. `aplay -D plughw:...`
   with a 44.1 kHz file should play silence.
3. With the fix, step 1 should fail at `mmap_begin`, which is the point, and
   step 2 should be clean.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff leaves this code as it was:

- `omap_aess_hardware.info` still includes `SNDRV_PCM_INFO_MMAP |
  SNDRV_PCM_INFO_MMAP_VALID` (`omap-aess-pcm.c:71`).
- `omap_aess_pcm_mmap()` is unchanged apart from `vm_flags_set()`. It maps
  `aess->dmem_l4 + OMAP_AESS_BANK_DMEM_PP_OFFSET (0x4000) + offset`,
  `pgprot_noncached` (`omap-aess-pcm.c:424-448`), and it is wired up as
  `.mmap` (line 825).
- `omap_aess_pcm_hw_params()` still points `dma_area` at
  `io_base[0] + dst` (line 358). `dst` comes from `OMAP_AESS_DMEM_PING_ID`,
  which is 0x4000 in the 9590 firmware (`abe_dm_linux.h`:
  `OMAP_ABE_D_PING_ADDR 0x4000`).
- There is no `.copy` op, so even with mmap off, ALSA's default copy would
  write into the ioremapped DMEM with `copy_from_iter()`. That is word-sized
  only as long as alignment happens to hold.

The mechanism is the same memory with the same store-width rule, so this is
expected to reproduce on 7.3. It has not been run there.

## What is not known

- **Why** DMEM drops sub-word stores: whether that is the AESS's L4/L3
  interface or a documented restriction. It is only measured. The same rule
  shows up as asynchronous external aborts when DMEM is copied byte by byte
  through `/dev/mem`.
- Whether the in-kernel accessors are affected. `aess_mem.h`'s
  `omap_aess_write()` and `omap_aess_clear()` use plain `memcpy` and `memset`
  on `__iomem`. The word-aligned, word-multiple copies the driver does should
  come out as word stores on ARM. Whether any `fw_info.map[]` entry has an odd
  `bytes` or offset that would end in a byte store has not been checked.
- The PulseAudio and ALSA behaviour above is from the Pyra's userspace (Debian
  trixie, PulseAudio). Other clients have not been tried.
