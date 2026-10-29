# omap-aess: with no coefficients loaded, the equaliser setup writes a stack buffer into the filters

*Draft for submission to the letux omap-aess maintainers
(https://github.com/goldelico/omap-aess). Review before sending; nothing here
has been posted anywhere.*

**File:** `sound/soc/ti/aess/omap-aess-fw.c`, `aess_mixer_set_equ_profile()`
(lines 464-509 in omap-aess-7.3)
**Affects:** all six equalisers (DL1, DL2 left and right, sidetone, AMIC,
DMIC), whenever their coefficients were not loaded from the topology
**Severity:** on the Pyra's 5.6 tree, every equaliser ran on stack contents.
On 7.3 it is **latent**: it happens only if the firmware file has no
coefficient block for an equaliser.
**Tested on:** Pyra V5.3 (OMAP5432 ES2.0), 5.6.19 with the Pyra's AESS forward
port. The fix is `experiments/aess/0028`. **Not tested on 7.3.**

---

## Summary

    struct omap_aess_filter params;     /* on the stack, not initialised */
    ...
    params.equ_length = aess->equ.dl1.profile_size;
    src_coeff = aess->equ.dl1.coeff_data;
    ...
    src_coeff += profile * params.equ_length;
    memcpy(params.coef.type1, src_coeff, params.equ_length);

    omap_aess_write_filter(aess, id, &params);

`coeff_data` and `profile_size` are filled in only by `aess_load_coeffs()`,
from the topology's coefficient blocks. If a block is missing, `coeff_data` is
NULL and `profile_size` is 0. The `memcpy` then copies nothing, and
`omap_aess_write_filter()` writes `fw_info.map[id].bytes` from the
uninitialised `params.coef.type1` into the filter's memory, through
`omap_aess_write_map()`.

`aess_mixer_set_equ_profile()` is not only called when the user changes a
control. `aess_reconfigure_profile()` calls it for all six equalisers on every
first open (`aess_restore_context()`) and on resume.

## Evidence

On the Pyra's 5.6 tree the firmware was loaded through a legacy-container path
that skips the coefficient blocks (see `letux-aess-firmware-container.md`). So
every equaliser was loaded from the stack at every first open. Found by
inspection while chasing a "tinny" sound (development log §27, §29).

**It was not the cause of that sound.** The tinniness was the McPDM slot mask,
which 7.3 already has right. The firmware image's own default coefficients are
flat: DL1 is a single tap of `0x040002` at tap 12 of 25 against
`UNITY = 0x040000`. DL2 left/right and the sidetone are the same, and the two
mic filters hold a real halfband. So with the fix, leaving the firmware's
defaults in place is the right behaviour.

## Fix

If there are no coefficients, leave the ones the firmware image placed there.
As tested on 5.6 (`experiments/aess/0028`), before the `memcpy`:

    if (!src_coeff || !params.equ_length) {
        dev_dbg(aess->dev,
                "no equaliser coefficients for id %u, keeping the firmware's\n",
                id);
        return 0;
    }

While here, two cheap checks would be worth adding. They were not part of
0028 and have not been tested:

- `profile < num_profiles` before `src_coeff += profile * equ_length`, so an
  out-of-range enum value cannot read past `coeff_data`.
- `equ_length <= sizeof(params.coef.type1)` (`NBEQ1 = 25` words), so a
  topology with a larger profile cannot overrun the stack buffer.

## How to verify

On 7.3 this needs a firmware file without one or more coefficient blocks. One
way is an `asoc-fw` build with one of the `-p coeffs/*.so` plugins left out.

1. Without the fix, open and close a PCM, then read the corresponding CMEM
   coefficient region (`OMAP_AESS_CMEM_DL1_COEFS_ID` and friends) through
   `/dev/mem` or debugfs. Expect contents that change from boot to boot.
2. With the fix, the region matches the firmware image after every open.

## Status in omap-aess-7.3

Read at `ccf9ed1222bd2`. First read at the 7.2 merge `2ce199d13232`; the 7.2-to-7.3 diff leaves this code as it was:

- `aess_mixer_set_equ_profile()` (`omap-aess-fw.c:464`) has no NULL or zero
  check. It does the `memcpy` at line 506 and calls `omap_aess_write_filter()`
  at line 508.
- `omap_aess_write_filter()` writes `param->coef.type1` with
  `omap_aess_write_map(aess, id, src)`, using the map entry's full `bytes`.
- `aess_reconfigure_profile()` calls it for all six ids
  (`omap-aess-pcm.c:146-174`). It runs from `aess_restore_context()` at first
  open (line 205) and from resume (line 805).
- `aess_load_coeffs()` (line 574) is the only writer of `coeff_data`. The
  in-tree `asoc-fw` script (`firmware/asoc-fw/scripts/abegen.sh`) passes all
  six coefficient plugins, so **a firmware built the documented way does not
  trigger this**. That is why it is marked latent.

## What is not known

- Whether any firmware file anyone uses on 7.3 lacks coefficient blocks. The
  linux-firmware `omap_aess-adfw.bin` does carry them: six blocks of type 5,
  vendor type 1002, sized 512/512/512/156/240/240. But 7.3 cannot load that
  file at all (see the container report).
- The size of `fw_info.map[id].bytes` for each coefficient id, compared with
  `sizeof(params.coef)`. If any map entry is larger than the union, the write
  also reads past `params` on the stack. Not checked.
