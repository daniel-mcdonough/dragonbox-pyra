/*
 * dsp.ld — everything in one 1 MiB carveout at DSP address 0x20000000.
 *
 * The DSP reaches L3 only from 0x11000000 up; below that is its own
 * internal map (TRM SWPU249AG §5.3.4). 0x20000000 is where TI's own OMAP
 * DSP firmware put its code. The entry point must be 1 KB aligned, because
 * the boot address register drops the low ten bits (omap_remoteproc.c).
 */
OUTPUT_FORMAT("elf32-tic6x-le")
ENTRY(_start)

MEMORY
{
	CARVEOUT (rwx) : ORIGIN = 0x20000000, LENGTH = 1M
}

SECTIONS
{
	.text 0x20000000 : { *(.text) } > CARVEOUT
	.resource_table : ALIGN(4) { KEEP(*(.resource_table)) } > CARVEOUT
	.bss : ALIGN(4096) { *(.bss) } > CARVEOUT
	/DISCARD/ : { *(.c6xabi.attributes) *(.comment) }
}
