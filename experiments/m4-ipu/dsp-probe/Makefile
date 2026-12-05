#
# Builds omap5-dsp-fw.xe64T, a probe that makes the OMAP5432's DSP report
# its own CSR and revision register (probe.S).
#
# SPDX-License-Identifier: BSD-3-Clause
#
# Needs GNU binutils for tic6x-elf, which no distribution packages. Build it
# once from the GNU source (any recent release; 2.44 was used):
#
#   configure --target=tic6x-elf --prefix=<dir> --disable-nls \
#             --disable-gdb --disable-sim --disable-gprofng
#
# and point C6X at <dir>/bin/tic6x-elf-. .xe64T is the name the device tree's
# firmware-name asks for; it is an ordinary ELF.
#
C6X     ?= ../../../../dragonbox-pyra-build/c6x/tools/bin/tic6x-elf-
TARGET  = omap5-dsp-fw.xe64T

$(TARGET): probe.o dsp.ld
	$(C6X)ld -T dsp.ld -o $@ probe.o
	$(C6X)readelf -h -l $@ | grep -E 'Data|Machine|Entry|LOAD'

probe.o: probe.S
	$(C6X)as -march=c64x+ -mlittle-endian -mno-dsbt -mno-pic -o $@ $<

clean:
	rm -f probe.o $(TARGET)

.PHONY: clean
