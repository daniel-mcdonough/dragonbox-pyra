# omap-aess: 44.1 kHz on the playback front ends is converted in the DSP, coarsely

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-dai.c`, `omap_aess_dai[]`: the
"MM1 Playback", "Tones Playback" and "MMLP Playback" streams (lines 1052, 1108,
1142 in omap-aess-7.3)
**Affects:** every 44.1 kHz stream sent to those front ends
**Severity:** low, a quality issue. A 44.1 kHz stream plays at the right
speed: the engine stays on its 48 kHz timebase and converts. The conversion
leaves sidebands every 108.3 Hz around each tone, the strongest 47 dB below it;
all residue together is 43.5 dB below the tone, against 69.9 dB for the same
tone sent at 48 kHz and 68.1 dB for 44.1 kHz resampled by PulseAudio
(`speex-float-1`). Measured 2026-11-28 (see *Evidence*). An earlier draft
said 44.1 kHz played 8.84% fast; that came from reading the code and the
measurement shows it is wrong.
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port, without `experiments/aess/0029` and with 0026 and 0030. **Not tested on
7.3.**

---

## Summary

On the ABE, native 44.1 kHz is not a per-port setting. The whole engine
changes timebase. `omap_aess_write_event_generator(aess, EVENT_44100)` slows
the event counter from 2048 to 2228 (`EVENT_GENERATOR_COUNTER_44100 = 2228 - 1`,
which is 32768 * 6000 / 88200). The schedule slows with it, and so does the
McPDM frame rate, from 96 kHz to 88.2 kHz. That is why `omap-mcpdm.c`
advertises 88200 next to 96000.

**Nothing ever requests `EVENT_44100`.** The only callers pass `EVENT_TIMER`
(firmware load and `omap_aess_wakeup()`) or `EVENT_STOP`. For a 44100 stream,
`omap_aess_pcm_hw_params()` passes `params_rate()` down and
`omap_aess_init_pp_io_task()` picks the 44.1 kHz ping-pong task
(`tsk_freq[2]`). That task converts onto the 48 kHz schedule: the stream plays
at the right speed. It does it coarsely. The residue sits at multiples of
108.33 Hz from the tone, which is (48000 - 44100) / 36, a period tied to the
engine's 36-slot schedule, so it looks like a step pattern rather than a
filtered conversion.

## Evidence

Measured 2026-11-28 on the 5.6.19 forward port with only 0029 reverted (0026
and 0030, the faults mixed into an earlier listening test, kept in). Direct to
the MultiMedia1 LP PCM (`hw:<card>,5`, no `plughw`, PulseAudio suspended); the
headphone output into a PC line-in at 48 kHz, tone kept at about 0.25 FS so
the input never clips.

| test | 48 kHz stream | 44.1 kHz stream | if 44.1 kHz played fast |
| --- | --- | --- | --- |
| 1000 Hz sine, measured pitch | 999.93 Hz | 999.91 Hz | 1088.4 Hz |
| wall time of the clip | 10.07 s for 10 s | 60.10 s for 60 s | 55.1 s for 60 s |
| `hw_ptr` advance, from `/proc/asound/<card>/pcm5p/sub0/status` | 47 980 frames/s | 44 053 frames/s | about 48 000 frames/s |
| residue, all but the tone | -69.9 dB | -43.5 dB | |
| strongest component besides the tone | -74 dB at 2 kHz | -47 dB at 891.5 Hz, -48 dB at 1108.3 Hz | |

The 44.1 kHz recording shows sidebands at 1000 Hz +/- n x 108.3 Hz for n = 1
to 5, falling from -47 dB to -74 dB. The 48 kHz recording has none. The same
44.1 kHz file played through PulseAudio into a 48 kHz sink with
`speex-float-1` measured 999.93 Hz and -68.1 dB of residue.

The rate-family switch itself works when it is driven. With the engine run by
hand from userspace (`device/pyra-aess-run.py`), the 44.1/48 kHz
event-generator reclock tracked its divisor at a ratio of 0.9193, against
0.9192 expected. What is missing is the driver path that would call it,
together with the twl6040 PLL and the McPDM back end.

## Fix

Two options, a choice for the maintainers:

- **Advertise 48 kHz only and let userspace resample** (what the Pyra does,
  `experiments/aess/0029`). All three playback front ends become
  `.rates = SNDRV_PCM_RATE_48000,`. A good userspace resampler beats the DSP's
  conversion by about 25 dB here, at a CPU cost the DSP would have saved.
- **Keep 44.1 kHz and document the conversion**, for setups where CPU matters
  more than the residue. Then nothing needs changing, but a note at the
  `.rates` lines would stop the next reader taking the advertisement for
  native 44.1 kHz.

Native 44.1 kHz would mean switching the event generator with `EVENT_44100`,
retiming the twl6040 PLL to the 88.2 kHz family, and having the McPDM back end
fixup ask for 88200, all together. While one 44.1 kHz stream held that
timebase, every other front end would have to be refused or run at 44.1 too.
That was not attempted here.

## How to verify

1. Play a 1 kHz tone at 44.1 kHz straight to the MultiMedia1 LP PCM
   (`aplay -D hw:<card>,<mm1lp> tone-44k1.wav`) and record the jack. Expect
   1000 Hz with sidebands at 1000 +/- 108.3 Hz near -47 dB; the same tone at
   48 kHz has none.
2. `grep -rn EVENT_44100 sound/soc/ti/` should show only the definition in
   `aess-fw.h` and the `case` in `aess_utils.c`.
3. With the 48 kHz-only fix, `aplay --dump-hw-params` on the PCM lists only
   48000, and `plughw` resamples.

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

- Whether the residue is the firmware's conversion as designed, or something
  in the 5.6 forward port (the ping-pong sizing of 0026, the McPDM slot
  handling of 0030) shaping it. It was measured only with those fixes in.
- Whether the 7.3 machine driver's `omap_mcpdm_be_hw_params_fixup()` or the
  twl6040 setup does anything with 44.1 that the 5.6 tree did not. Nothing
  found when reading the code, but not traced end to end.
- Whether the "MM1 Playback" (sDMA) and Tones front ends behave the same way
  as MultiMedia1 LP. Only MultiMedia1 LP was measured.
- What the DSP's conversion saves in CPU against `speex-float-1` on the same
  stream. Not measured.
