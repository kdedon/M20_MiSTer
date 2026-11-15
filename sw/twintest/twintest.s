/ TWINTEST: RS-232 port test for the Olivetti M20 under PCOS 2.x.
/
/ Programs the mainboard 8251 (0xC1) and both twin-card 8251s (0x801,
/ 0x821) for 9600 baud 8N1 through their 8253s, sends a banner on each
/ port, then echoes what each port receives and shows on the screen the
/ byte, the 8251 status and, for the twin channels, the slave 8259's IRR
/ and poll word.  Twin receive bytes are found by polling the slave 8259,
/ not the 8251s.  ESC from the host or any M20 key ends the program.
/
/ Position independent: only relative branches and LDAR, so the PCOS
/ codefile needs no relocations.  The 8259s sit on D1-D8: word I/O with
/ the byte shifted left one bit.
/
/ Registers kept across the program: r12 master IMR word on entry,
/ r13 flags (bit 0 twin card fitted, bit 1 quit).

	.globl	SS
SS = 0

MB_D	= 0x00C1		/ mainboard 8251 data, control at +2
MB_PIT0	= 0x0121		/ mainboard 8253 counter 0 (8251 baud clock)
MB_PITC	= 0x0127
MPIC1	= 0x0142		/ master 8259, A0 = 1 (IMR)
TA_D	= 0x0801		/ twin channel A data, control at +2
TB_D	= 0x0821		/ twin channel B
SPIC0	= 0x0840		/ slave 8259, A0 = 0
SPIC1	= 0x0842		/ slave 8259, A0 = 1
T_PIT0	= 0x0861		/ twin 8253 counter 0 (channel A clock)
T_PIT1	= 0x0863		/ counter 1 (channel B clock)
T_PITC	= 0x0867
T_MODEM	= 0x0881		/ modem status: 0x5F idle, 0xFF without the card

MSKBITS	= 0x0150		/ master IR3, IR5, IR7 in the IMR word

FID_CON	= 17
SC_LOOK	= 9
SC_GET	= 10
SC_PUT	= 11

codefile:
	.word	0			/ configuration type 0: main follows
main:
	jr	start
	.ascii	"TWintest RS-232 test 1.0 \r\0"
	.even

start:
	pop	r0, (rr14)		/ parameter count
	test	r0
	jr	z, noparm
dropparm:
	popl	rr2, (rr14)
	djnz	r0, dropparm
noparm:
	clr	r13
	ldar	rr2, s_title
	calr	puts

/ Mask the RS-232 and twin-card requests at the master while running.
	.word	0x7C01			/ di vi
	in	r0, MPIC1
	ld	r12, r0
	or	r0, $MSKBITS
	out	MPIC1, r0
	.word	0x7C05			/ ei vi
	ldar	rr2, s_imr
	calr	puts
	ld	r0, r12
	srl	r0, $1
	calr	puthex
	calr	crlf

/ Twin card present?
	inb	rl0, T_MODEM
	cpb	rl0, $0xFF
	jr	z, nocard
	set	r13, $0
	ldar	rr2, s_card
	jr	cardok
nocard:
	ldar	rr2, s_nocard
cardok:
	calr	puts
	calr	puthex
	calr	crlf

/ Mainboard: 8253 counter 0 mode 3, count 8 (9615 Hz = 9600 x16).
	ldb	rl0, $0x36
	outb	MB_PITC, rl0
	ldb	rl0, $8
	outb	MB_PIT0, rl0
	clrb	rl0
	outb	MB_PIT0, rl0
	ld	r1, $MB_D
	calr	uinit

	bit	r13, $0
	jr	z, banners

/ Twin card: counters 0 and 1 mode 3, count 8.
	ldb	rl0, $0x36
	outb	T_PITC, rl0
	ldb	rl0, $8
	outb	T_PIT0, rl0
	clrb	rl0
	outb	T_PIT0, rl0
	ldb	rl0, $0x76
	outb	T_PITC, rl0
	ldb	rl0, $8
	outb	T_PIT1, rl0
	clrb	rl0
	outb	T_PIT1, rl0
	ld	r1, $TA_D
	calr	uinit
	ld	r1, $TB_D
	calr	uinit

/ Slave 8259: ICW1 edge, cascade, ICW4; ICW2 0x50; ICW3 id 7; ICW4
/ 8086, normal EOI; all masked.
	ld	r0, $0x22
	out	SPIC0, r0
	ld	r0, $0xA0
	out	SPIC1, r0
	ld	r0, $0x0E
	out	SPIC1, r0
	ld	r0, $0x02
	out	SPIC1, r0
	ld	r0, $0x1FE
	out	SPIC1, r0

banners:
	ld	r1, $MB_D
	ldb	rl4, $0x4D		/ 'M'
	calr	banner
	bit	r13, $0
	jr	z, stats
	ld	r1, $TA_D
	ldb	rl4, $0x41		/ 'A'
	calr	banner
	ld	r1, $TB_D
	ldb	rl4, $0x42		/ 'B'
	calr	banner

stats:
	ld	r1, $MB_D
	ldb	rl4, $0x4D
	calr	status
	bit	r13, $0
	jr	z, echo
	ld	r1, $TA_D
	ldb	rl4, $0x41
	calr	status
	ld	r1, $TB_D
	ldb	rl4, $0x42
	calr	status

/ Transmitter requests through the slave: TxRDY rose at the end of each
/ banner, so with only IR1 (then IR3) unmasked a poll answers 0x81 (0x83).
	ldar	rr2, s_irr
	calr	puts
	calr	getirr
	calr	puthex
	calr	crlf
	ldar	rr2, s_txpa
	calr	puts
	ld	r0, $0x1FA		/ IMR 0xFD: IR1 only
	ld	r2, $0xC2		/ specific EOI IR1
	calr	polltest
	ldar	rr2, s_txpb
	calr	puts
	ld	r0, $0x1EE		/ IMR 0xF7: IR3 only
	ld	r2, $0xC6		/ specific EOI IR3
	calr	polltest
	calr	crlf
	ld	r0, $0x1F4		/ IMR 0xFA: IR0 RxRDY A, IR2 RxRDY B
	out	SPIC1, r0

echo:
	ldar	rr2, s_echo
	calr	puts

loop:
	inb	rl0, MB_D+2
	bitb	rl0, $1
	jr	z, twin
	ld	r1, $MB_D
	ldb	rl4, $0x4D
	clrb	rh4
	calr	rxchar
twin:
	bit	r13, $0
	jr	z, keys
	ld	r0, $0x18		/ OCW3 poll
	out	SPIC0, r0
	in	r0, SPIC0
	srl	r0, $1
	bitb	rl0, $7
	jr	z, keys
	ldb	rh4, rl0
	ld	r1, $TA_D
	ldb	rl4, $0x41
	cpb	rl0, $0x80
	jr	z, twinrx
	ld	r1, $TB_D
	ldb	rl4, $0x42
	cpb	rl0, $0x82
	jr	z, twinrx
	ldar	rr2, s_stray		/ a request that is not a receiver
	calr	puts
	calr	puthex
	calr	crlf
	jr	twineoi
twinrx:
	calr	rxchar
twineoi:
	ldb	rl0, rh4		/ specific EOI for the polled level
	andb	rl0, $7
	orb	rl0, $0x60
	clrb	rh0
	add	r0, r0
	out	SPIC0, r0
keys:
	calr	kbhit
	test	r0
	jr	nz, quit
	bit	r13, $1
	jr	z, loop

quit:
	bit	r13, $0
	jr	z, restore
	ld	r0, $0x1FE		/ slave: all masked
	out	SPIC1, r0
restore:
	.word	0x7C01			/ di vi
	in	r0, MPIC1
	and	r0, $~MSKBITS
	ld	r1, r12
	and	r1, $MSKBITS
	or	r0, r1
	out	MPIC1, r0
	.word	0x7C05			/ ei vi
	ldar	rr2, s_done
	calr	puts
	clr	r5
	ret

/ ---- port routines: r1 = data port, control at r1 + 2 ----

/ Reset the 8251 to the mode state, 8N1 x16, TxEN DTR RxE ER RTS.
uinit:
	push	(rr14), r2
	ld	r2, r1
	inc	r2, $2
	clrb	rl0
	outb	(r2), rl0
	outb	(r2), rl0
	outb	(r2), rl0
	ldb	rl0, $0x40
	outb	(r2), rl0
	ldb	rl0, $0x4E
	outb	(r2), rl0
	ldb	rl0, $0x37
	outb	(r2), rl0
	inb	rl0, (r1)		/ drop a stale byte
	pop	r2, (rr14)
	ret

/ Send rl0 when TxRDY is set; give up after 65536 status reads.
txc:
	push	(rr14), r2
	push	(rr14), r3
	push	(rr14), r4
	ld	r2, r1
	inc	r2, $2
	clr	r4
txwait:
	inb	rl3, (r2)
	bitb	rl3, $0
	jr	nz, txgo
	djnz	r4, txwait
	jr	txout
txgo:
	outb	(r1), rl0
txout:
	pop	r4, (rr14)
	pop	r3, (rr14)
	pop	r2, (rr14)
	ret

/ Send the string at rr2.
txs:
	pushl	(rr14), rr2
	push	(rr14), r0
txsnext:
	ldb	rl0, (rr2)
	testb	rl0
	jr	z, txsend
	calr	txc
	inc	r3, $1
	jr	txsnext
txsend:
	pop	r0, (rr14)
	popl	rr2, (rr14)
	ret

/ Banner on port r1, letter rl4.
banner:
	ldar	rr2, b_head
	calr	txs
	ldb	rl0, rl4
	calr	txc
	ldar	rr2, b_tail
	calr	txs
	ret

/ "<letter> status xx" once the transmitter is idle again.
status:
	push	(rr14), r2
	push	(rr14), r3
	push	(rr14), r5
	ld	r2, r1
	inc	r2, $2
	clr	r3
stwait:
	inb	rl0, (r2)
	bitb	rl0, $2			/ TxEMPTY
	jr	nz, stshow
	djnz	r3, stwait
stshow:
	inb	rl5, (r2)
	ldb	rl0, rl4
	calr	putc
	ldar	rr2, s_st
	calr	puts
	ldb	rl0, rl5
	calr	puthex
	calr	crlf
	pop	r5, (rr14)
	pop	r3, (rr14)
	pop	r2, (rr14)
	ret

/ Slave poll with IMR word r0 and EOI word r2; prints the poll byte.
polltest:
	out	SPIC1, r0
	ld	r0, $0x18
	out	SPIC0, r0
	in	r0, SPIC0
	srl	r0, $1
	calr	puthex
	bitb	rl0, $7
	jr	z, ptnone
	out	SPIC0, r2
ptnone:
	ret

/ Slave IRR into rl0.
getirr:
	ld	r0, $0x14		/ OCW3 read IRR
	out	SPIC0, r0
	in	r0, SPIC0
	srl	r0, $1
	ret

/ A byte is waiting on port r1 (letter rl4, slave poll byte rh4 or 0):
/ read it, echo it (CR as CR LF) and show it.
rxchar:
	push	(rr14), r2
	push	(rr14), r5
	push	(rr14), r6
	ld	r2, r1
	inc	r2, $2
	inb	rl5, (r2)		/ status with RxRDY set
	inb	rl6, (r1)
	ldb	rl0, rl5
	andb	rl0, $0x38		/ PE OE FE
	jr	z, rxnoerr
	ldb	rl0, $0x37		/ error reset
	outb	(r2), rl0
rxnoerr:
	ldb	rl0, rl6
	calr	txc
	cpb	rl6, $0x0D
	jr	nz, rxshow
	ldb	rl0, $0x0A
	calr	txc
rxshow:
	ldb	rl0, rl4
	calr	putc
	ldar	rr2, s_rx
	calr	puts
	ldb	rl0, rl6
	calr	puthex
	cpb	rl6, $0x20
	jr	ult, rxnochar
	cpb	rl6, $0x7E
	jr	ugt, rxnochar
	ldb	rl0, $0x20
	calr	putc
	ldb	rl0, $0x27
	calr	putc
	ldb	rl0, rl6
	calr	putc
	ldb	rl0, $0x27
	calr	putc
rxnochar:
	ldar	rr2, s_st
	calr	puts
	ldb	rl0, rl5
	calr	puthex
	testb	rh4
	jr	z, rxend
	ldar	rr2, s_rirr
	calr	puts
	calr	getirr
	calr	puthex
	ldar	rr2, s_poll
	calr	puts
	ldb	rl0, rh4
	calr	puthex
rxend:
	calr	crlf
	cpb	rl6, $0x1B
	jr	nz, rxret
	set	r13, $1
rxret:
	pop	r6, (rr14)
	pop	r5, (rr14)
	pop	r2, (rr14)
	ret

/ ---- console, through PCOS ----

/ Write rl0 to the console, CR as CR LF (the PCOS console returns the
/ cursor on CR and moves down on LF).  PCOS calls may change any
/ register, so the wrappers keep r0-r13.
putc:
	calr	conout
	cpb	rl0, $0x0D
	jr	nz, putcend
	push	(rr14), r0
	ldb	rl0, $0x0A
	calr	conout
	pop	r0, (rr14)
putcend:
	ret

conout:
	sub	r15, $28
	ldm	(rr14), r0, $14
	ld	r8, $FID_CON
	ldb	rl7, rl0
	sc	SC_PUT
	ldm	r0, (rr14), $14
	add	r15, $28
	ret

crlf:
	push	(rr14), r0
	ldb	rl0, $0x0D
	calr	putc
	pop	r0, (rr14)
	ret

/ The string at rr2.
puts:
	pushl	(rr14), rr2
	push	(rr14), r0
putsnext:
	ldb	rl0, (rr2)
	testb	rl0
	jr	z, putsend
	calr	putc
	inc	r3, $1
	jr	putsnext
putsend:
	pop	r0, (rr14)
	popl	rr2, (rr14)
	ret

/ rl0 as two hex digits.
puthex:
	push	(rr14), r0
	push	(rr14), r0
	and	r0, $0x00F0
	srl	r0, $4
	calr	hexd
	pop	r0, (rr14)
	and	r0, $0x000F
	calr	hexd
	pop	r0, (rr14)
	ret
hexd:
	cpb	rl0, $10
	jr	ult, hexd09
	addb	rl0, $7
hexd09:
	addb	rl0, $0x30
	calr	putc
	ret

/ r0 = 1 when a key was waiting at the console (and is consumed), else 0.
kbhit:
	sub	r15, $26
	ldm	(rr14), r1, $13
	ld	r8, $FID_CON
	sc	SC_LOOK
	clr	r0
	testb	rh7
	jr	z, kbnone
	ld	r8, $FID_CON
	sc	SC_GET
	ld	r0, $1
kbnone:
	ldm	r1, (rr14), $13
	add	r15, $26
	ret

/ ---- text ----
s_title:	.ascii	"TWINTEST: M20 RS-232 port test, 9600 baud 8N1\r\0"
s_imr:		.ascii	"Master IMR \0"
s_card:		.ascii	"Twin RS-232 card found, modem status \0"
s_nocard:	.ascii	"No twin RS-232 card, mainboard port only; port 881 \0"
s_st:		.ascii	" status \0"
s_irr:		.ascii	"Slave IRR \0"
s_txpa:		.ascii	"TxRDY poll: A \0"
s_txpb:		.ascii	"  B \0"
s_echo:		.ascii	"Echoing. ESC from the host or any key here ends.\r\0"
s_rx:		.ascii	" rx \0"
s_rirr:		.ascii	" IRR \0"
s_poll:		.ascii	" poll \0"
s_stray:	.ascii	"Slave poll \0"
s_done:		.ascii	"Done.\r\0"
b_head:		.ascii	"\r\nM20 RS-232 test: port \0"
b_tail:		.ascii	", 9600 8N1. Type to echo, ESC ends.\r\n\0"
	.even
