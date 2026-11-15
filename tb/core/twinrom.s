/ Boot ROM stub: PSA at <04>0000, SC handler writing console bytes to
/ port 0x51, then the codefile at r_code.
	.globl	SS
SS = 0
CON = 0x0051
r_psa:
	.word	0, 0xC000, 0x8400, r_start	/ reset
	.word	0, 0xC000, 0x8400, r_bad	/ extended instruction
	.word	0, 0xC000, 0x8400, r_bad	/ privileged instruction
	.word	0, 0xC000, 0x8400, r_sc		/ system call
	.word	0, 0xC000, 0x8400, r_bad	/ segment trap
	.word	0, 0xC000, 0x8400, r_bad	/ NMI
	.word	0, 0xC000, 0x8400, r_bad	/ NVI
	.word	0, 0xC000, 0x8400, r_bad	/ VI
r_start:
	ld	r0, $0x0400
	ldctl	PSAPSEG, r0
	clr	r0
	ldctl	PSAPOFF, r0
	ld	r14, $0x0200
	ld	r15, $0xFFF0
	ldar	rr2, r_back
	pushl	(rr14), rr2
	clr	r0
	push	(rr14), r0
	ldar	rr4, r_code
	inc	r5, $2
	jp	(rr4)
r_back:
	ldb	rl0, $0x04
	outb	CON, rl0
r_stop:
	nop
	jr	r_stop
r_bad:
	ldb	rl0, $0x15
	outb	CON, rl0
r_badl:
	jr	r_badl
r_sc:
	ld	r1, (rr14)
	cpb	rl1, $11
	jr	nz, r_look
	outb	CON, rl7
	iret
r_look:
	clrb	rh7
	iret
	.even
r_code:
