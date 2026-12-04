# omap-aess: which of the Pyra's AESS patches 0013-0032 are reports for omap-aess-7.3

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**Scope:** `experiments/aess/0013`-`0032`, the patches that brought the OMAP5
AESS (ABE) up on the Pyra's 5.6.19 kernel. The development log (private notes;
cited here as "development log §N") and `docs/audio.md` hold the history.
**Checked against:** `omap-aess-7.3`, at the merge commit `ccf9ed1222bd2`
(`letux/aess-v19`, `aess-asoc-fw-v6`, `aess-audio-test-v3` and `aess-abefw-v5`
merged). On 2026-12-04, letux 7.3.7 (`letux-7.3.y`, same AESS files) was booted
on the Pyra, and 0014, 0026, 0029, 0031 and 0032 were reproduced on it; 0028 was
not tested (`docs/aess-letux-7.3.md`, *Run on hardware*). The rest of what is said
about 7.3 comes from reading the code. The first pass was on `omap-aess-7.2`
(`2ce199d13232`, 2026-08-26). The 7.2-to-7.3 diff fixes none of the class c
items below. Line numbers are 7.3's; the few that moved since 7.2 (in
`aess_port.c` and the end of `omap-aess-pcm.c`) moved because of unrelated
insertions above them. Details in `docs/aess-letux-7.3.md`.
**Hardware:** Pyra V5.3, OMAP5432 ES2.0, TWL6040, firmware
`omap_aess-adfw.bin` version 9590 (the linux-firmware file).

---

## How each patch was classified

- **a**: the fault exists only in the Pyra's 5.6 tree. It was a stub, an API
  conversion the 5.6 forward port had not done, a gap in the LC15 dtsi, or a
  knock-on effect of the Pyra's own design. Not a report.
- **b**: the fault was in the 5.6 tree and omap-aess-7.3 already fixes it, or
  does the same job a different way. Not a report.
- **c**: the code that causes the fault is still in omap-aess-7.3. Each of
  these has a report.

The 5.6 tree and 7.3 are different code in places that matter. In 7.3,
`omap-mcpdm.c` knows about the ABE: it has an `mcpdm-abe` DAI, opens and
enables the PDM_DL1/UL1 AESS ports itself, and keeps TI's start and stop order.
The firmware is loaded through the standard topology loader, from a file built
by the in-tree `asoc-fw` generator. The 5.6 tree had neither, and most of
0013-0025 exists to make up for that.

| patch | what it fixes | class | reason |
| --- | --- | --- | --- |
| 0013 | build the AESS DAI links | a | `omap_abe_add_aess_dai_links()` was an empty stub in the Pyra 5.6 tree. In 7.3 it calls `snd_soc_card_new_dai_links_with_nodes()` for the FE, McPDM, McBSP and DMIC links (`omap-abe-twl6040.c:883`). |
| 0014 | load the firmware's own container format | **c** | 7.3 still loads only through `snd_soc_tplg_component_load()` (`omap-aess-pcm.c:488`). The linux-firmware file of the same name uses the old 24-byte block header and fails exactly as it did on 5.6. → `letux-aess-firmware-container.md` |
| 0015 | add the AESS mixer controls | a | Needed only because 0014's legacy-container path does not parse the control blocks. In 7.3 the topology creates the controls. One leftover: the `aess_gain_to_val(gain)` macro still uses `val` in its body (`omap-aess-fw.c:53`), so it works only because every caller has a local named `val`. Latent; noted in the container report. |
| 0016 | McPDM: one DAI per path | a | The Pyra 5.6 McPDM had no ABE DAI at all. 7.3 has `mcpdm-abe` with a fixed whole-link mask, which 0030 later showed is the correct design anyway. |
| 0017 | run the AESS init sequence (`#if 0`) | b | 7.3 runs `omap_aess_init_mem()`, `reset_hal`, `load_fw` and the event-generator tick unconditionally in `omap_abe_fw_loaded()` (`omap-aess-pcm.c:467-528`). |
| 0018 | memory banks are 8 KiB; reg sizes one byte short; no bounds check | b (residual c) | The 4 KiB PMEM/CMEM mapping that oopsed on 5.6 is gone. 7.3's `omap5-l4-abe.dtsi` maps all four banks as `0xffff`. Still there: those sizes are one byte short of 64 KiB, the comments say "CMEM 6KiB" when the firmware's CMEM image is 7852 bytes, and `omap_aess_load_fw_param()` (`aess_ini.c:184`) copies each image without comparing it with the bank. With this firmware nothing overflows today. Folded into the container report as hardening; not a report of its own. |
| 0019 | add the DAPM graph | a | Recovered by hand because the legacy container's widget and route blocks were not parsed. In 7.3 the graph comes from the topology, through the `asoc-fw` DAPM plugin `abe-dl1dl2-twl6040`. |
| 0020 | dts: restore the AESS routes the LC15 dtsi dropped | a | Specific to `omap5-letux-cortex15-common.dtsi` in the Pyra tree. 7.3's machine driver adds `"Headset Playback" <- "PDM_DL1"` and `"Handsfree Playback" <- "PDM_DL2"` from code (`aess_audio_map[]`, `omap-abe-twl6040.c:595`). |
| 0021 | convert the PCM ops to component callbacks | a | 5.6 API conversion. 7.3's `omap_aess_component` already uses per-callback members. |
| 0022 | open the McPDM back-end ports | b | In 7.3, `omap_aess_dai_probe()` still skips PDM_DL1/UL1, and correctly so: `omap_mcpdm_probe()` opens them (`omap-mcpdm.c:535-546`). |
| 0023 | enable the McPDM back-end ports | b | Same. `enable_be_port()` skips McPDM because `omap_mcpdm_prepare()` enables PDM_DL1/UL1 itself (`omap-mcpdm.c:486-489`). |
| 0024 | keep a direct McPDM reference link; fix the firmware-missing fallback | a | A debugging aid in the Pyra machine driver, plus a bug in its `omap_abe_load_fw()`, which 7.3 does not have. 7.3 registers the legacy links next to the AESS links anyway. |
| 0025 | start McPDM after the AESS port (TRM: port, wait 250 us, McPDM) | b | 7.3's `omap_mcpdm_prepare()` enables PDM_DL1/UL1, sleeps 250-300 us and only then calls `omap_mcpdm_start()` (`omap-mcpdm.c:485-496`). The four BE trigger calls that 5.6 had under `#ifdef FIXME` are live in 7.3's `playback_trigger()`. The order is right as written; not tested on hardware. |
| 0026 | size the ping-pong buffer from the firmware | **c** | `period_bytes_max` is still 24 KiB and the buffer still spans four periods from `D_PING`. Any period over 6144 bytes runs past the 24576-byte region. → `letux-aess-pingpong-window.md` |
| 0027 | McPDM: stop the ABE back ends from the trigger | a | The static burst at the end of a stream came from the Pyra design, where 0023 disabled the PDM port in the FE trigger while McPDM ran until `close()`. In 7.3 the McPDM driver owns the port and disables it at shutdown, waits 250 us, then stops McPDM (`omap-mcpdm.c:318-333`). The `close_streams()` skip it also fixed cannot happen in 7.3, because nothing stops McPDM before shutdown. |
| 0028 | do not write uninitialised equaliser coefficients | **c** (latent) | `aess_mixer_set_equ_profile()` still copies `params` from the stack into CMEM when no coefficients were loaded (`omap-aess-fw.c:464-509`). On 7.3 this needs a topology without coefficient blocks, so it is latent. → `letux-aess-equaliser-coefficients.md` |
| 0029 | do not advertise 44.1 kHz | **c** | MM1, Tones and MM1 LP still offer `SNDRV_PCM_RATE_44100` (`omap-aess-dai.c:1052, 1108, 1142`), and nothing passes `EVENT_44100` to the event generator. Measured on 5.6 (2026-11-28): such a stream plays at the right speed, because the engine stays on its 48 kHz timebase and converts, but coarsely (sidebands up to -47 dB at 1 kHz). An earlier draft predicted 8.84% fast from the code; the measurement disproved it. → `letux-aess-44k1.md` |
| 0030 | McPDM: pop every downlink slot plus the command word | b | Already in 7.3: the ABE DAI sets `MCPDM_PDM_DN_MASK \| MCPDM_CMD_INT` (`omap-mcpdm.c:373`). 0030 was taken from this tree. |
| 0031 | never report the pointer going backwards | **c** | `omap_aess_read_offset_from_ping_buffer()` and `omap_aess_pcm_pointer()` are unchanged in 7.3 (`aess_port.c:1489-1534`, `omap-aess-pcm.c:450`). → `letux-aess-pointer-backwards.md` |
| 0032 | do not map DMEM into userspace; write it with 32-bit stores | **c** | 7.3 still advertises `SNDRV_PCM_INFO_MMAP` and `io_remap_pfn_range()`s DMEM into the process (`omap-aess-pcm.c:71, 424-448`). → `letux-aess-dmem-mmap.md` |

### Not a patch: the codec power-cycled every five seconds

None of 0013-0032 deals with this. It is PulseAudio's `module-suspend-on-idle`,
whose five-second default closes the PCM. The TWL6040 then powers down and up,
and its headset driver pops each time. Recorded at the jack: -1.9 dBFS on open
and -3.7 dBFS on close through the DSP, -1.0 / -3.1 dBFS on the direct link.
The pop is the same on both paths, so it is the codec, not the AESS
(development log §33). The Pyra works around it in userspace with
`timeout=300` in `device/pulse/pyra-aess.pa`. `twl6040_hs_dac_event()` is the
same code in 7.3. Not an omap-aess report.

## Reports, in suggested order of importance

| file | patch | effect on the Pyra before the fix |
| --- | --- | --- |
| `letux-aess-dmem-mmap.md` | 0032 | any resampled stream (most music) replays ring contents 128/256/384 ms old and crackles; `plughw` at 44.1 kHz plays silence; reading the monitor gets SIGBUS |
| `letux-aess-pingpong-window.md` | 0026 | with ALSA's default period, half of the ring is outside `D_PING`; pulsing noise, and other DMEM is overwritten |
| `letux-aess-44k1.md` | 0029 | 44.1 kHz streams stay on the 48 kHz timebase and are converted in the DSP: right speed, but sidebands every 108.3 Hz, 47 dB below a 1 kHz tone and 30 dB below a 10 kHz one (measured 2026-11-28). Low severity, a quality issue |
| `letux-aess-pointer-backwards.md` | 0031 | hw_ptr advances at 56186 frames/s against 48000; phantom underruns (not the cause of the crackle) |
| `letux-aess-firmware-container.md` | 0014 (+0015, 0018 leftovers) | the linux-firmware `omap_aess-adfw.bin` cannot be loaded |
| `letux-aess-equaliser-coefficients.md` | 0028 | every equaliser ran on stack contents (on 5.6; latent on 7.3) |

Each report says what was checked in 7.3 and what is not known. They were found and measured
on 5.6.19. On 7.3.7 (2026-12-04) all but the equaliser one were reproduced; see
each report's *Tested on* line.
