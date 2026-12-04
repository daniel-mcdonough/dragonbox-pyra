# omap-aess: the MultiMedia1 LP ring is four periods long, and the default period puts half of it outside D_PING

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-pcm.c`: `omap_aess_hardware`
(lines 70-84) and `omap_aess_pcm_open()`. The four-buffer rotation itself is in
`sound/soc/ti/aess/aess_port.c`, `omap_aess_init_ping_pong_buffer()` and
`omap_aess_set_ping_pong_buffer()`.
**Affects:** MultiMedia1 LP, with any period larger than 6144 bytes. That
includes the period ALSA picks by default.
**Severity:** pulsing noise in place of audio, and writes into DMEM that
belongs to other firmware data
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port. The fix is `experiments/aess/0026`. **On 7.3.7 on the Pyra, 2026-12-04 (`docs/aess-letux-7.3.md`, *Run on hardware*):** `PERIOD_BYTES` up to 24576 with 4 periods; unconstrained aplay picks a 49152-byte ring. The DMEM overwrite itself was not read back on 7.3.

---

## Summary

The ping-pong port does not use two buffers. `omap_aess_init_ping_pong_buffer()`
fills `pp->buf_addr[0..3]` at `D_PING + i * period_bytes`, and
`omap_aess_set_ping_pong_buffer()` hands the firmware
`pp->buf_addr[pp->buf_id_next]` with `buf_id_next = (buf_id_next + 1) & 0x03`.
`omap_aess_pcm_hw_params()` sets `dma_bytes = period_size * 4`. So the ring the
DSP reads, and the ring ALSA writes, is **four periods** starting at `D_PING`.
It is not the two buffers that "ping-pong" suggests, nor the two that the
`n_buffers = 2` argument sets up in `base_address[]`.

The 9590 firmware reserves 24576 bytes for `D_PING` (0x4000-0x9FFF). Four
periods fit only if a period is at most 6144 bytes. `omap_aess_hardware`
allows `period_bytes_max = 24 KiB` and `buffer_bytes_max = 48 KiB` with
`periods_min = periods_max = 4`, so ALSA is free to choose up to 12288-byte
periods, and by default it does.

## Evidence

On the Pyra, ALSA picked a 12288-byte period. The ring then spanned 49152
bytes. `buf_addr[2]` and `buf_addr[3]` came out at 0xA000 and 0xD000, both past
the end of `D_PING` and in the middle of other DMEM. The DSP replayed the first
buffers while the writes corrupted what followed (development log §27).

What it sounded like: real audio became a pulsing noise. A steady sine sounded
fine, which is why this survived so long in testing with tones. A sine is
the same whether one buffer is played once or replayed forever.

PulseAudio on the Pyra asks for 4 x 2048-frame fragments of S16_LE stereo,
which is 8192-byte periods. That is also over the limit: 32768 bytes against
24576.

With the fix, the same music clip played as music. Confirmed by ear; there is
no recording of the before/after for this one.

## Fix

Cap the period at a quarter of the region. Take the region's size from the
firmware's own map at `open()`, so that a different firmware cannot quietly
bring the bug back. As tested on 5.6 (`experiments/aess/0026`):

    .period_bytes_max = 6 * 1024,
    .buffer_bytes_max = 6 * 1024 * 4,

and in `omap_aess_pcm_open()`:

    if (dai->id == OMAP_AESS_DAI_MM1_LP) {
        struct snd_pcm_hardware hw = omap_aess_hardware;
        u32 ping = aess->fw_info.map[OMAP_AESS_DMEM_PING_ID].bytes;

        /* Four rotating buffers have to fit the reserved region. */
        if (ping / 4 < hw.period_bytes_max)
            hw.period_bytes_max = ping / 4;
        hw.buffer_bytes_max = hw.period_bytes_max * 4;

        snd_soc_set_runtime_hwparams(substream, &hw);
    }

With 4 KiB `period_bytes_min` left as it is, the allowed periods for S16_LE
stereo are 1024 to 1536 frames. PulseAudio settled on 1536.

Another option would be to make the rotation really use two buffers, which
would allow periods up to 12288 bytes. It was not tried, because the
firmware's ping-pong descriptor and the IRQ handler's
`buf_id = (buf_id + 1) & 0x03` both assume four.

## How to verify

1. Open the MultiMedia1 LP PCM with no period constraint (for example
   `aplay -D hw:<card>,<mm1lp> -v music-48k.wav`) and read the chosen
   `period_size` from `-v`. Anything above 1536 frames for S16_LE stereo
   (6144 bytes) is in the bad range.
2. Play music, not a tone. Before the fix, expect pulsing noise.
3. Read back DMEM above 0xA000 while it plays (the Pyra's
   `device/pyra-aess-trace.py sweep` does this read-only through `/dev/mem`)
   and compare it with the firmware image. Before the fix, data that belongs
   elsewhere changes.
4. With the fix, `-v` shows 1536 or less and the music is clean.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff leaves this code as it was:

- `omap_aess_hardware` is unchanged: `period_bytes_max = 24 * 1024`,
  `periods_min = periods_max = 4`, `buffer_bytes_max = 24 * 1024 * 2`
  (`omap-aess-pcm.c:79-83`).
- `omap_aess_pcm_open()` calls `snd_soc_set_runtime_hwparams()` with that
  table as it is.
- `omap_aess_init_ping_pong_buffer()` still fills four `buf_addr[]` entries at
  `addr.offset + i * size_bytes` (`aess_port.c:1609-1610`), and
  `omap_aess_set_ping_pong_buffer()` still cycles `buf_id_next & 0x03`
  (`aess_port.c:1467-1468`).
- `omap_aess_pcm_hw_params()` still sets `dma_bytes = period_size * 4`
  (`omap-aess-pcm.c:360`).
- The in-tree 9590 firmware headers give `D_PING_ADDR 16384`,
  `D_PING_sizeof 24576` (`firmware/abefw/include/009590/abe_dm_addr.h`), the
  same layout as the linux-firmware file the Pyra runs.

So the arithmetic is the same on 7.3. Not run there.

## What is not known

- What the DMEM between 0xA000 and 0xFFFF holds in the 9590 map, and so which
  firmware functions the overflow damaged. Only the audible result is known.
- Whether a newer firmware generated by `abefw` would make `D_PING` larger.
  The open-time check above would follow it if so.
