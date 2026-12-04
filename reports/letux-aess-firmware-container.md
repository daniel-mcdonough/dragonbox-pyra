# omap-aess: the omap_aess-adfw.bin in linux-firmware is the old container format, and the 7.3 loader rejects it with a misleading error

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-pcm.c`, `omap_abe_fw_loaded()`
(`snd_soc_tplg_component_load()` at line 488) and `AESS_FW_NAME`, in
omap-aess-7.3. The related hardening is in `omap-aess-fw.c` (`aess_load_fw()`,
`aess_gain_to_val()`), `aess_ini.c` (`omap_aess_load_fw_param()`) and
`omap5-l4-abe.dtsi`.
**Affects:** any system that has linux-firmware's `omap_aess-adfw.bin`
installed instead of a file generated with the in-tree `asoc-fw` tool
**Severity:** the AESS does not load at all, with an error that suggests a
corrupt file. The hardening items have no observed failure on 7.3.
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port. The 5.6 workaround is `experiments/aess/0014`; the walker is also
`experiments/aess/container-check.c`. **Reproduced on 7.3.7 on the Pyra, 2026-12-04 (`docs/aess-letux-7.3.md`, *Run on hardware*):** `invalid header size ... size 0x1a5e8`, and the whole card fails.

---

## Summary

The driver asks for `omap_aess-adfw.bin` and hands it to
`snd_soc_tplg_component_load()`. The file of that name in linux-firmware
(108008 bytes, firmware version 9590, the one on the Pyra image) is not in the
current topology layout. It is a container of 17 blocks with a **24-byte**
header each:

    magic, abi, type, vendor_type, version, size

`struct snd_soc_tplg_hdr` is **36 bytes**:

    magic, abi, version, type, size, vendor_type, payload_size, index, count

The topology loader reads `size` from the wrong offset and stops at once:

    aess 401f1000.aess: ASoC: invalid header size for type 0 at offset 0x0 size 0x1a5e8.

0x1a5e8 is 108008, the length of the whole file. The file is not corrupt. In
the Pyra's 5.6 tree the failure was hidden by an `#if 0` whose comment reads
"fw loading fails because header size seems to be wrong", and a note elsewhere
concluded that the firmware format had changed. Walking the file with the
24-byte layout lands on all 17 blocks and ends exactly at EOF:

- `VENDOR_FW` (type 1000) at 0xba88: PMEM 8192, CMEM 7852, DMEM 16384,
  SMEM 21600. With the 20-byte `fw_header` these sum to the block's own 54048
  bytes.
- `VENDOR_CONFIG` (type 1001) at 0x18dc0, 6160 bytes.

Loaded by hand from userspace, those two images run the DSP at its specified
4 kHz scheduling rate (3999 loops/s measured).

omap-aess-7.3 ships the generator for a file the loader does accept
(`sound/soc/ti/aess/firmware/asoc-fw`, whose `write_header()` emits the 36-byte
`snd_soc_tplg_hdr`), so the 7.3 design is presumably "regenerate the firmware".
The report is that **nothing stops the linux-firmware file from being picked
up under the same name**, and when it is, the failure looks like corruption.

## Evidence

- On 5.6.19, the error above, word for word. 7.3's `soc_tplg_valid_header()`
  prints the same message from the same check (`sound/soc/soc-topology.c:1986`).
- `experiments/aess/container-check.c` is the walker, built standalone:

      cc -O1 -Wall container-check.c -o container-check
      ./container-check /lib/firmware/omap_aess-adfw.bin

  On the linux-firmware file it reports a legacy container of 17 blocks and
  finds both vendor blocks with header plus images equal to the block size. It
  also checks that a container with a bogus size field is rejected rather than
  walked into.
- `experiments/aess/decode-topology.py` reads the container's other blocks
  (26 mixer elements, 46 DAPM widgets, 205 routes, six coefficient blocks of
  vendor type 1002) back out of the same file. That is how the Pyra recovered
  its controls and graph (patches 0015 and 0019).

## Fix

Two options, smallest first. Which one fits depends on whether the maintainers
want the linux-firmware file to work at all.

**1. Make the mismatch obvious (recommended for 7.3).** Before or after a
failed `snd_soc_tplg_component_load()`, check for the 24-byte layout (magic at
offset 0, and a walk that ends exactly at EOF) and say what it is:

    aess: omap_aess-adfw.bin is the legacy (pre-topology) container from
    linux-firmware; generate one with sound/soc/ti/aess/firmware/asoc-fw

Optionally request a distinct name for the generated topology file, so a
distro's linux-firmware package cannot shadow it. Either way, this is a few
lines and no new loading path.

**2. Load the legacy container as a fallback.** This is what the Pyra runs:
`omap_aess_is_legacy_container()` and `omap_aess_load_container()` in 0014.
They try the topology loader first and touch no driver state until the walk
has reached EOF exactly. On its own this is not enough on 7.3. It loads only
the two vendor blocks, so the kcontrols, the DAPM graph and the equaliser
coefficients that 7.3 gets from the topology would all be missing. On 5.6
those were supplied by 0015 (static controls) and 0019 (a recovered DAPM
graph), and the missing coefficients exposed the bug in
`letux-aess-equaliser-coefficients.md`. That is a lot of code to carry for an
old file, and it is why option 1 is the recommendation.

### Related hardening, from 0014, 0015 and 0018

None of these has a failure observed on 7.3. They are listed because they are
still in the code and are cheap:

- **The firmware block is not checked against its own images.** 7.3's
  `aess_load_fw()` copies `fw_header` and keeps `fw_data`, but does not check
  that `sizeof(fw_header) + pmem + cmem + dmem + smem == payload_size`. 0014
  adds that check. If the sizes disagree, the block was not parsed the way its
  author laid it out, and loading it writes garbage into the DSP.
- **Images are not checked against the banks.** `omap_aess_load_fw_param()`
  (`aess_ini.c:184`) writes `pmem_size`, `cmem_size`, `smem_size` and
  `dmem_size` bytes into `io_base[bank]` with no comparison against what was
  mapped. On 5.6 the dtsi mapped PMEM and CMEM as `0x1000`, and the 8192-byte
  PMEM image oopsed probe in `memcpy`. 0018 records `resource_size()` per bank
  in `omap_aess_engine_probe()`, and refuses an image that does not fit, with
  a message such as "firmware PMEM image is 8192 bytes but the bank maps only
  4096".
- **DT sizes.** 7.3's `omap5-l4-abe.dtsi` (and `omap4-l4-abe.dtsi`) now map
  every bank as `0xffff`, so the 9590 images fit. Those lengths are one byte
  short of 64 KiB (`0x10000`), and the comments say "CMEM 6KiB" when the CMEM
  image alone is 7852 bytes. Measured on an OMAP5432 ES2.0: writing at
  +0x1000 in PMEM or CMEM is retained and does not alias to offset 0, and the
  full 8192- and 7852-byte images read back identical. The banks are at least
  8 KiB. Their real size was not measured. 7.3 added comments on these
  lines without changing them: a FIXME that the `0xfff` lengths (the `mpu`
  and L3 interconnect regions) should be `0x1000`, the same one-short
  pattern, and a CHECKME that the SMEM L3 address `0x490ce000` looks like a
  typo for `0x490c0000`.
- **`aess_gain_to_val(gain)` uses `val`.** `omap-aess-fw.c:53`:

      #define aess_gain_to_val(gain) \
          ((val + OMAP_AESS_MAX_GAIN) / OMAP_AESS_GAIN_SCALE)

  It compiles only because every caller has a local named `val`. 0015 changes
  the body to `(gain)`.

## How to verify

1. Install linux-firmware's `omap_aess-adfw.bin` (108008 bytes) on a 7.3
   kernel and load the AESS. Expect the `invalid header size ... size 0x1a5e8`
   error and no AESS card.
2. Run `container-check` on the same file to confirm that it is the legacy
   layout and is intact.
3. With option 1, the log names the problem. With option 2 (plus static
   controls and graph), the DSP loads; on 5.6 the log reads
   `AESS firmware is a legacy container, 17 blocks` and
   `AESS mem P 8192 C 7852 D 16384 S 21600 bytes`.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff adds only DT comments here (below):

- `omap_abe_fw_loaded()` calls only `snd_soc_tplg_component_load()`, and on
  failure logs "loading toplogy from AESS FW failed" and returns the error
  (`omap-aess-pcm.c:488-493`). There is no fallback and no format hint.
- `AESS_FW_NAME` is `"omap_aess-adfw.bin"` (`omap-aess-pcm.c:48`), the same
  name linux-firmware uses.
- The in-tree generator writes standard 36-byte headers
  (`firmware/asoc-fw/src/lib.c`, `write_header()`: `hdr.size = sizeof(hdr)`).
  Its script names the output `omap4_abe_new`
  (`firmware/asoc-fw/scripts/abegen.sh`). How that file is meant to end up as
  `/lib/firmware/omap_aess-adfw.bin` was not found in the tree.
- `aess_load_fw()` uses `hdr->payload_size` (an improvement on the 5.6 tree,
  which used `hdr->size`), but has no image-sum check.
- `omap_aess_load_fw_param()` has no bounds check. The DT lengths are `0xffff`.
- `aess_gain_to_val()` is unchanged.

## What is not known

- What 7.3 actually does on the failure, which depends on the build:
  - Built as a module, probe returns the error ("firmware exists but was not
    loaded"), and the card presumably fails to bind.
  - Built in, `request_firmware_nowait()`'s callback ignores the return value,
    and probe carries on with no firmware in the DSP.

  Neither has been run.
- Whether a 7.3 system built the documented way ever sees the linux-firmware
  file. That depends on the distribution's packaging and on the order of the
  firmware search path, not on the kernel.
- Whether the file `asoc-fw` generates from the in-tree 9590 sources has the
  same images as the linux-firmware file. Not compared.
