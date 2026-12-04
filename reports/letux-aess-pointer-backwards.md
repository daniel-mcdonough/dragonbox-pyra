# omap-aess: the MultiMedia1 LP pointer steps back one period before each ping-pong IRQ, and ALSA counts it as a lap

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-pcm.c`, `omap_aess_pcm_pointer()`
(line 450), and `sound/soc/ti/aess/aess_port.c`,
`omap_aess_read_offset_from_ping_buffer()` (lines 1489-1534), in omap-aess-7.3
**Affects:** MultiMedia1 LP, every stream
**Severity:** `hw_ptr` jumps forward a whole buffer 10 to 18 times in 7 s
(56186 frames/s against 48000), and clients see underruns that did not happen.
Inaudible for 48 kHz PulseAudio streams. It produced replayed audio for
resampled streams on the Pyra, but **that crackle turned out to have another
cause** (see `letux-aess-dmem-mmap.md`).
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port. The fix is `experiments/aess/0031`. **Reproduced on 7.3.7 on the Pyra, 2026-12-04 (`docs/aess-letux-7.3.md`, *Run on hardware*):** `hw_ptr` jumps a whole buffer in about 1 ms, 7 times in 6 s, each followed by XRUN; heard as pops.

---

## Summary

The position `omap_aess_pcm_pointer()` returns is the firmware's offset into
the working ping-pong buffer, read from the `PINGPONGDESC` descriptor, plus
`pp->buf_id` periods:

    *n = desc_pp.nextbuffX_Samples - desc_pp.workbuff_Samples;
    *n += pp->buf_id * pp->size / 4;      /* 16-bit stereo */

`pp->buf_id` is advanced only by the ping-pong IRQ (`aess_irq_handler()`,
`pp->buf_id = (pp->buf_id + 1) & 0x03`), and that runs as a threaded handler.
The firmware restarts its offset as soon as it switches buffers, before the
IRQ has been handled. So for one read the offset is near zero while `buf_id`
still names the old buffer, and the position is a whole period behind the
previous one.

ALSA treats any backward step in `pointer()` as a wrap. It credits a full
buffer to `hw_ptr`.

## Evidence

Traced from `/proc/asound/.../status` at 1 ms intervals with 1536-frame
periods (6144-frame ring), `hw_ptr mod 6144`:

    ... 1404 1464 | 0 | 1596 1668 ...

- This happened 10 to 18 times in 7 s of playback.
- The resulting `hw_ptr` advanced at **56186 frames/s against the real
  48000**.
- PulseAudio then saw the fill level go negative, logged underruns that never
  happened, and recovered by rewriting the ring. For a 48 kHz stream the
  rewrite is bit-identical and nothing is heard. For a resampled stream it is
  not.

With the fix the phantom laps are gone, and `hw_ptr` advances at 47980 to
47990 frames/s.

**Be clear about what this did not fix.** On the Pyra this was found while
chasing a crackle on 44.1 kHz music, and it was the first explanation. It was
wrong: with 0031 applied the crackle was exactly as bad as before. The crackle
was DMEM dropping sub-word stores through the mmap (0032). 0031 is kept
because the pointer is wrong without it (development log §35).

## Fix

The DSP never plays backwards. A step back of less than half the ring is this
race, not a wrap, so report the last position until the IRQ catches up. The
true position is at most a few ms ahead of it. As tested on 5.6
(`experiments/aess/0031`):

    struct omap_aess_pingppong *pp = &aess->pingpong;
    snd_pcm_uframes_t n = substream->runtime->buffer_size;
    ...
    if (!pp->first_irq) {
        omap_aess_read_offset_from_ping_buffer(aess, OMAP_AESS_PHY_PORT_MM_DL,
                                               &pingpong);
        offset = (snd_pcm_uframes_t)pingpong;

        if (offset < n && pp->last_pos < n) {
            snd_pcm_uframes_t back = (pp->last_pos + n - offset) % n;

            if (back && back < n / 2)
                offset = pp->last_pos;
        }
    }
    pp->last_pos = offset;
    return offset;

plus `u32 last_pos` in `struct omap_aess_pingppong`, zeroed in
`omap_aess_init_ping_pong_buffer()`.

This is a clamp, not a cure. A cleaner fix would derive the buffer index from
the descriptor's own `counter` (which `omap_aess_read_offset_from_ping_buffer()`
already reads to choose `nextbuff0`/`nextbuff1`) instead of the IRQ-maintained
`buf_id`, so that offset and index come from one read. That was not attempted,
because it needs the relation between `counter` and the four-entry `buf_addr[]`
rotation pinned down (see `letux-aess-pingpong-window.md`), and that was not
done.

## How to verify

1. Play a 48 kHz stream to the MultiMedia1 LP PCM with 1536-frame periods.
2. Sample `hw_ptr` from `/proc/asound/card<N>/pcm<M>p/sub0/status` every
   millisecond for several seconds. Look for `hw_ptr mod buffer_size` stepping
   back by about one period, and compute the `hw_ptr` rate over the run.
   Before the fix, expect a rate well above 48000 frames/s (56186 on the
   Pyra). After, 47980 to 47990.
3. PulseAudio's log at debug level shows the phantom underruns before the fix.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff leaves this code as it was:

- `omap_aess_pcm_pointer()` (`omap-aess-pcm.c:450`) returns the value of
  `omap_aess_read_offset_from_ping_buffer()` directly once `first_irq` is
  clear, with no guard against going backwards.
- `omap_aess_read_offset_from_ping_buffer()` (`aess_port.c:1489-1534`) still
  adds `pp->buf_id * pp->size / 4` (or `/ 8` for 32-bit) to the descriptor
  offset (line 1521).
- `pp->buf_id` is still advanced only in `aess_irq_handler()`
  (`omap-aess-pcm.c:280`), a threaded IRQ (`request_threaded_irq(..., NULL,
  aess_irq_handler, IRQF_ONESHOT, ...)`).

The race is the same code. Not run on 7.3.

## What is not known

- How wide the window is on 7.3. It depends on threaded-IRQ latency, which
  differs from 5.6.19 and between configurations. The race will not go away,
  but the rate may differ from 10 to 18 per 7 s.
- Whether the clamp ever hides a real wrap at very small buffer sizes. With
  four periods of at least 1024 frames, a real step back of less than half the
  ring cannot occur. That was reasoned, not tested at the smallest period.
