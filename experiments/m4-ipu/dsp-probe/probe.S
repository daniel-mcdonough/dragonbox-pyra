; probe.S — ask the OMAP5432's DSP what it is.
;
; SPDX-License-Identifier: BSD-3-Clause
;
; Loaded by Linux remoteproc like the M4 demo firmware. It writes one line
; into the trace buffer, which Linux reads from debugfs, and then spins:
;
;   pyra-dsp-probe: csr=0x........ revid=0x........
;   pyra-dsp-probe: mpysp 2.0*3.0=0x........ ierr=0x........
;
; csr is the core's Control Status Register. Bits 31:24 are the CPU ID and
; 23:16 the revision ID (SPRU732 §2.8.4); the TRM (SWPU249AG §5.1) says this
; is a C64x+ derivative. revid is the megamodule's SYS_PD_REVID at 0x01812000
; (TRM Table 5-92), readable only from the DSP itself.
;
; The second line asks whether the core has floating point. MPYSP is a
; C67x/C674x/C66x single-precision multiply and not a C64x+ instruction. A
; core with the floating-point units returns 6.0f, 0x40c00000; one without
; leaves the 0xdeadbeef that was loaded into the destination, and records an
; opcode exception in IERR (internal exceptions are disabled at reset, so it
; is reported and not taken).
;
; Hand-written, one instruction per execute packet and no parallel bars, so
; the only pipeline rules that matter are the 4 delay slots of a load and the
; 5 of a branch. Everything else here is single-cycle. The trace buffer is in
; .bss, which the loader zeroes, so the line is NUL-terminated for free and
; every byte of it was written by the DSP.

	.nocmp

; Store one literal character at *B10++.
	.macro	putc ch
	mvk	.s2	\ch, B5
	stb	.d2t2	B5, *B10++
	.endm

; Store nibble (B4 >> shift) & 15 as a lower-case hex digit at *B10++.
	.macro	nib shift
	shru	.s2	B4, \shift, B5
	and	.l2	15, B5, B5
	cmpltu	.l2	9, B5, B1		; 9 < nibble
	addk	.s2	0x30, B5
  [B1]	addk	.s2	39, B5		; 'a' - '0' - 10
	stb	.d2t2	B5, *B10++
	.endm

; "0x" and the eight hex digits of B4.
	.macro	hex32
	putc	'0'
	putc	'x'
	nib	28
	nib	24
	nib	20
	nib	16
	nib	12
	nib	8
	nib	4
	nib	0
	.endm

	.text
	.global	_start
_start:
	mvkl	.s2	dsp_trace, B10
	mvkh	.s2	dsp_trace, B10

	putc	'p'
	putc	'y'
	putc	'r'
	putc	'a'
	putc	'-'
	putc	'd'
	putc	's'
	putc	'p'
	putc	'-'
	putc	'p'
	putc	'r'
	putc	'o'
	putc	'b'
	putc	'e'
	putc	':'
	putc	' '
	putc	'c'
	putc	's'
	putc	'r'
	putc	'='
	mvc	.s2	CSR, B4
	hex32

	putc	' '
	putc	'r'
	putc	'e'
	putc	'v'
	putc	'i'
	putc	'd'
	putc	'='
	mvkl	.s2	0x01812000, B6
	mvkh	.s2	0x01812000, B6
	ldw	.d2t2	*B6, B4
	nop	4
	hex32

	putc	'\n'

	putc	'p'
	putc	'y'
	putc	'r'
	putc	'a'
	putc	'-'
	putc	'd'
	putc	's'
	putc	'p'
	putc	'-'
	putc	'p'
	putc	'r'
	putc	'o'
	putc	'b'
	putc	'e'
	putc	':'
	putc	' '
	putc	'm'
	putc	'p'
	putc	'y'
	putc	's'
	putc	'p'
	putc	' '
	putc	'2'
	putc	'.'
	putc	'0'
	putc	'*'
	putc	'3'
	putc	'.'
	putc	'0'
	putc	'='
	mvkl	.s2	0x40000000, B8		; 2.0f
	mvkh	.s2	0x40000000, B8
	mvkl	.s2	0x40400000, B9		; 3.0f
	mvkh	.s2	0x40400000, B9
	mvkl	.s2	0xdeadbeef, B7
	mvkh	.s2	0xdeadbeef, B7
	.arch	c674x
	mpysp	.m2	B8, B9, B7
	.arch	c64x+
	nop	5			; MPYSP has 3 delay slots
	mv	.s2	B7, B4
	hex32
	putc	' '
	putc	'i'
	putc	'e'
	putc	'r'
	putc	'r'
	putc	'='
	mvc	.s2	IERR, B4
	hex32
	putc	'\n'

spin:
	b	.s2	spin
	nop	5

; The resource table: one carveout for everything, and the trace buffer.
; Same layout as the M4 firmware's resource_table.c.
	.section .resource_table, "a"
	.align	4
	.global	resource_table
resource_table:
	.word	1			; ver
	.word	2			; num
	.word	0, 0			; reserved
	.word	carveout - resource_table
	.word	trace - resource_table
carveout:
	.word	0			; RSC_CARVEOUT
	.word	0x20000000		; da
	.word	0			; pa, ignored
	.word	0x00100000		; len: 1 MiB
	.word	0			; flags
	.word	0			; reserved
	.ascii	"DSP_MEM_TEXT"
	.space	32 - 12
trace:
	.word	2			; RSC_TRACE
	.word	dsp_trace		; da
	.word	4096			; len
	.word	0			; reserved
	.ascii	"trace:dsp"
	.space	32 - 9

	.bss
	.align	12
	.global	dsp_trace
dsp_trace:
	.space	4096
