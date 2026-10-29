# omap-aess: the playback front ends advertise 44.1 kHz, and the engine plays it on the 48 kHz timebase

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-dai.c`, `omap_aess_dai[]`: the
"MM1 Playback", "Tones Playback" and "MMLP Playback" streams (lines 1052, 1108,
1142 in omap-aess-7.3)
**Affects:** every 44.1 kHz stream sent to those front ends
**Severity:** 44.1 kHz streams are set up on a timebase that cannot carry
them. If the engine takes samples at its 48 kHz rate, as the code reads, they
play 8.84% fast, about a semitone and a half sharp. That figure is worked out
from the code; it was not measured. Most music is 44.1 kHz.
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port. The fix is `experiments/aess/0029`. **Not tested on 7.3.**

---

## Summary

On the ABE, 44.1 kHz is not a per-port setting. The whole engine changes
timebase. `omap_aess_write_event_generator(aess, EVENT_44100)` slows the event
counter from 2048 to 2228 (`EVENT_GENERATOR_COUNTER_44100 = 2228 - 1`, which
is 32768 * 6000 / 88200). The schedule slows with it, and so does the McPDM
frame rate, from 96 kHz to 88.2 kHz. That is the only reason `omap-mcpdm.c`
advertises 88200 next to 96000.

**Nothing ever requests `EVENT_44100`.** The only callers pass `EVENT_TIMER`
(firmware load and `omap_aess_wakeup()`) or `EVENT_STOP`. Meanwhile
`omap_aess_pcm_hw_params()` passes `params_rate()` down, so for 44100
`omap_aess_init_pp_io_task()` picks the 44.1 kHz ping-pong task
(`tsk_freq[2]`). The stream is set up for 44.1 kHz while the engine stays on
the 48 kHz timebase.

## Evidence

This was found by reading the code, not by measuring it. In order:

- No caller of `omap_aess_write_event_generator()` passes `EVENT_44100` (see
  *Status* below for the full list). The engine therefore always runs on the
  2048 counter, the 96 kHz schedule.
- If MM_DL samples are consumed at the 48 kHz rate, a 44.1 kHz stream plays
  48000 / 44100 = 1.0884 times too fast: 8.84%, about 1.47 semitones. **This
  speed error was never measured on hardware.** By the time it was understood,
  0029 had already removed 44.1 kHz from the Pyra kernel, and the one A/B clip
  that sounded wrong had faults 0026 and 0030 in it as well.
- `tsk_freq[]` entries are `struct omap_aess_asrc_port`, and index 2 is picked
  for 44100. Whether that task does its own conversion onto the 48 kHz
  schedule, which would make the stream play at the right speed, has not been
  established. If it does, this report shrinks to "the 44.1 kHz timebase is
  dead code", and the advertisement may be fine.
- On the Pyra, PulseAudio was configured with `avoid-resampling = yes` and
  `alternate-sample-rate = 44100`, because the DAI offered 44100, so every
  44.1 kHz file went down this path (development log §29).
- The rate-family switch itself works when it is driven. With the engine run by
  hand from userspace (`device/pyra-aess-run.py`), the 44.1/48 kHz
  event-generator reclock tracked its divisor at a ratio of 0.9193, against
  0.9192 expected. What is missing is the driver path that would call it,
  together with the twl6040 PLL and the McPDM back end.

## Fix

Advertise what works, and let userspace resample. As tested on 5.6
(`experiments/aess/0029`), all three playback front ends become:

    .rates = SNDRV_PCM_RATE_48000,

with a comment on "MMLP Playback" explaining why. Userspace can then see the
constraint, and it no longer depends on a daemon's configuration. On the Pyra,
PulseAudio now converts 44.1 kHz material to 48 kHz with `speex-float-1`.

Doing 44.1 kHz properly would mean switching the event generator with
`EVENT_44100`, retiming the twl6040 PLL to the 88.2 kHz family, and having the
McPDM back end fixup ask for 88200, all together. While one 44.1 kHz stream
held that timebase, every other front end would have to be refused or run at
44.1 too. That is a design decision for the maintainers, and it was not
attempted here.

## How to verify

1. Settle the open question first. Play a 10.000 s, 44.1 kHz file straight to
   the MultiMedia1 LP PCM (`aplay -D hw:<card>,<mm1lp> clip-44k1.wav`) and
   time it, or play a 1 kHz tone at 44.1 kHz and measure the pitch at the
   jack. If the code reads right, expect about 9.19 s, or about 1088 Hz. If it
   is 10.00 s and 1000 Hz, the task converts, and this report should be
   withdrawn.
2. `grep -rn EVENT_44100 sound/soc/ti/` should show only the definition in
   `aess-fw.h` and the `case` in `aess_utils.c`.
3. With the fix, `aplay --dump-hw-params` on the PCM lists only 48000, and
   `plughw` resamples.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff leaves this code as it was:

- `omap-aess-dai.c:1052` (MM1 Playback), `1108` (Tones Playback) and `1142`
  (MMLP Playback) still have
  `.rates = SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000`.
- `EVENT_44100` is defined in `aess-fw.h:486` and handled in
  `omap_aess_write_event_generator()` (`aess_utils.c:177`). The callers are
  `aess_utils.c:204` (`EVENT_TIMER`, in `omap_aess_wakeup()`),
  `omap-aess-pcm.c:519` and `522` (`EVENT_TIMER`, then `EVENT_STOP`, at
  firmware load), `omap-aess-core.c:84` and `omap-aess-dai.c:971`
  (`EVENT_STOP`). None passes `EVENT_44100`.
- `omap_aess_init_pp_io_task()` still switches on `format.f == 44100` to pick
  `tsk_freq[2]` (`aess_port.c:468-472`).
- `omap-mcpdm.c:665` still advertises `SNDRV_PCM_RATE_88200 | 96000`.

## What is not known

- Whether the 7.3 machine driver's `omap_mcpdm_be_hw_params_fixup()` or the
  twl6040 setup does anything with 44.1 that the 5.6 tree did not. Nothing
  found when reading the code, but not traced end to end.
- **Whether the speed error happens at all** (see *Evidence*). This is the
  main open point, and the first step of *How to verify* settles it.
- Whether the "MM1 Playback" (sDMA) and Tones front ends behave the same way
  as MultiMedia1 LP. Only the reasoning is shared; none of them was
  measured.
