/ Prelude for the twintest stub ROM: leaves the serial devices as ROM 2.0f
/ and PCOS leave them, and worse, before TWINTEST runs.
/   mainboard  8253 ch0 0x36 count 8, ch1 0x76 count 0x40; 8251 reset,
/              mode 0xCE (8N2), command 0x15 (TxEN RxE ER, DTR and RTS
/              off), data register read (ROM 2.0f clock_init, EC5)
/   twin A     8251 given one 0x00: sync mode, waiting for a sync character
/   twin B     8251 8N1 x16, command 0x08 (break, TxEN off), a byte pending
/   twin 8253  ch0 control word with no count (stopped), ch1 LSB only
/   slave 8259 ICW1 only
/ Falls through into the codefile's main.
	.globl	SS
SS = 0

	.word	0			/ configuration word, skipped by the stub
	ldb	rl0, $0x36
	outb	0x0127, rl0
	ldb	rl0, $8
	outb	0x0121, rl0
	clrb	rl0
	outb	0x0121, rl0
	ldb	rl0, $0x76
	outb	0x0127, rl0
	ldb	rl0, $0x40
	outb	0x0123, rl0
	clrb	rl0
	outb	0x0123, rl0
	outb	0x00C3, rl0
	outb	0x00C3, rl0
	outb	0x00C3, rl0
	ldb	rl0, $0x40
	outb	0x00C3, rl0
	ldb	rl0, $0xCE
	outb	0x00C3, rl0
	ldb	rl0, $0x15
	outb	0x00C3, rl0
	inb	rl0, 0x00C1

	clrb	rl0
	outb	0x0803, rl0

	outb	0x0823, rl0
	outb	0x0823, rl0
	outb	0x0823, rl0
	ldb	rl0, $0x40
	outb	0x0823, rl0
	ldb	rl0, $0x4E
	outb	0x0823, rl0
	ldb	rl0, $0x08
	outb	0x0823, rl0
	ldb	rl0, $0x55
	outb	0x0821, rl0

	ldb	rl0, $0x36
	outb	0x0867, rl0
	ldb	rl0, $0x76
	outb	0x0867, rl0
	ldb	rl0, $0x99
	outb	0x0863, rl0

	ld	r0, $0x22
	out	0x0840, r0
	.even
