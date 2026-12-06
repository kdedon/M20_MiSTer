# 8086 test program for the APB bench: 16 KB image at FC000, CS = FC00.
	.code16
	.intel_syntax noprefix
	.text
start:
	cli
	xor	ax, ax
	mov	ss, ax
	mov	sp, 0x8000
	mov	ds, ax
	mov	es, ax
	mov	word ptr [0x0000], 0x1234
	mov	byte ptr [0x0002], 0xAB
	mov	byte ptr [0x0005], 0xCD
	mov	word ptr [0x0007], 0x5678
	# one word from offset 0x10 of every 16 KB page -> 0:0100 + 2p
	xor	bx, bx
	mov	di, 0x100
scan:
	mov	ax, bx
	mov	cl, 10
	shl	ax, cl
	mov	es, ax
	mov	ax, es:[0x10]
	mov	[di], ax
	add	di, 2
	inc	bx
	cmp	bx, 64
	jne	scan
	# I/O window
	mov	dx, 0x4140
	mov	ax, 0x00C8
	out	dx, ax
	mov	dx, 0x4020
	mov	al, 0x5A
	out	dx, al
	mov	dx, 0x4061
	mov	al, 0x3C
	out	dx, al
	mov	dx, 0x4060
	in	al, dx
	mov	[0x200], al
	mov	dx, 0x4140
	in	ax, dx
	mov	[0x202], ax
	mov	dx, 0x4063
	in	al, dx
	mov	[0x204], al
	# odd stack: split word pushes and pops
	mov	sp, 0x7FFF
	mov	ax, 0x1357
	push	ax
	mov	bx, 0x2468
	push	bx
	pop	dx
	pop	si
	mov	[0x206], dx
	mov	[0x208], si
	mov	word ptr [0x20A], 0
	# REP MOVSW at an odd address, after an instruction whose end overlaps the prefix
	xor	ax, ax
	mov	es, ax
	mov	si, 0x100
	mov	di, 0x220
	mov	cx, 9
	.balign	2
	nop
	shr	cx, 1
	rep	movsw
	mov	[0x20E], cx
	# CMC whose SC meets the CMP's flag update
	mov	al, 3
	mul	al
	cmp	al, 0x5B
	cmc
	sbb	ax, ax
	mov	[0x216], ax
	# interrupts: NVI at vector FF, 8259 IR4 at vector 8
	mov	word ptr [0x3FC], offset nvi_h
	mov	word ptr [0x3FE], 0xFC00
	mov	word ptr [0x20], offset vi_h
	mov	word ptr [0x22], 0xFC00
	mov	word ptr [0x300], 0
	mov	dx, 0x4180
	mov	al, 1
	out	dx, al
	sti
wait_int:
	mov	cx, 10
	xor	di, di
count:
	push	cx
	inc	di
	pop	cx
	loop	count
	cmp	di, 10
	je	count_ok
	mov	word ptr [0x20A], 0xBAD0
count_ok:
	cmp	byte ptr [0x300], 0
	je	wait_int
	cmp	byte ptr [0x301], 0
	je	wait_int
	cli
	# INTR timing: the handler logs its return address at 0x240, results to 0x500+,
	# expected values to 0x540+
	mov	word ptr [0x20], offset rec_h
	# POP SS holds INTR off for one instruction (STI covers the POP)
	call	vi_now
	push	ss
	sti
	pop	ss
	mov	word ptr [0x242], 0
pss_ret:
	nop
	cli
	mov	ax, [0x240]
	mov	[0x500], ax
	mov	word ptr [0x540], offset pss_ret
	# INTR is taken right after the instruction that follows STI
	call	vi_now
	sti
	mul	cl
lat_ret:
	nop
	nop
	cli
	mov	ax, [0x240]
	mov	[0x502], ax
	mov	word ptr [0x542], offset lat_ret
	# STI; MOV SS; CLI: no interrupt at all
	mov	word ptr [0x240], 0
	call	vi_now
	xor	ax, ax
	sti
	mov	ss, ax
	cli
	nop
	nop
	mov	ax, [0x240]
	mov	[0x504], ax
	mov	word ptr [0x544], 0
	sti
	nop
cli_ret:
	nop
	cli
	mov	ax, [0x240]
	mov	[0x506], ax
	mov	word ptr [0x546], offset cli_ret
	# STI; HLT resumes on INTR after the HLT
	mov	dx, 0x4180
	mov	al, 4
	out	dx, al
	sti
	hlt
hlt_ret:
	cli
	mov	ax, [0x240]
	mov	[0x508], ax
	mov	word ptr [0x548], offset hlt_ret
	# INTR during REP STOSW: return address is the prefix, CX continues
	xor	ax, ax
	mov	es, ax
	mov	di, 0x600
	mov	cx, 200
	mov	ax, 0xA55A
	mov	dx, 0x4180
	mov	al, 6
	out	dx, al
	mov	al, 0x5A
	sti
rep_ret:
	rep	stosw
	cli
	mov	[0x50C], cx
	mov	word ptr [0x54C], 0
	mov	ax, [0x240]
	mov	[0x50A], ax
	mov	word ptr [0x54A], offset rep_ret
	# single step: the trap handler logs return addresses at 0x262+, expected at 0x2A0+
	push	word ptr [0x04]
	push	word ptr [0x06]
	mov	word ptr [0x04], offset tf_h
	mov	word ptr [0x06], 0xFC00
	mov	word ptr [0x2C0], offset int_h
	mov	word ptr [0x2C2], 0xFC00
	mov	word ptr [0x260], 0
	mov	word ptr [0x2A0], offset tf2
	mov	word ptr [0x2A2], offset tf3
	mov	word ptr [0x2A4], offset tf5
	mov	word ptr [0x2A6], offset int_h
	mov	word ptr [0x2A8], offset tf7
	mov	word ptr [0x2AA], offset tfp
	mov	word ptr [0x2AC], offset tfq
	mov	word ptr [0x2AE], offset tf8
	mov	word ptr [0x2B0], offset tf8
	mov	word ptr [0x2B2], offset tf8
	mov	word ptr [0x2B4], offset tf9
	mov	word ptr [0x2B6], offset tf10
	mov	di, 0x7A0
	pushf
	pop	ax
	mov	bx, ax
	or	ah, 1
	push	bx
	push	ax
	popf			# TF on: no trap after the POPF itself
tf1:	nop
tf2:	mov	ax, ss
tf3:	mov	ss, ax		# no trap after MOV SS
	nop
tf5:	int	0xB0		# trap at the handler, which runs untraced
	nop
tf7:	mov	cx, 2
tfp:	push	cx		# odd SP: the trap waits for the split write
tfq:	pop	cx
tf8:	rep	stosb		# a trap after every iteration
tf9:	popf			# TF off: still traps after it
tf10:
	pop	word ptr [0x06]
	pop	word ptr [0x04]
	cmp	word ptr [0x2FE], 2
	je	end_halt
	mov	dx, 0x4180
	mov	al, 2
	out	dx, al
	mov	dx, 0x7FFA
	sti			# the 8086 reset must clear IF
	out	dx, ax
	hlt
# CLI; HLT stays halted with INTR raised
end_halt:
	mov	dx, 0x4180
	mov	al, 5
	out	dx, al
	hlt
	mov	word ptr [0x20A], 0xBAD1
	jmp	end_halt
# raise VI (held until acknowledged) and let it settle with IF = 0
vi_now:
	mov	dx, 0x4180
	mov	al, 3
	out	dx, al
	mov	cx, 100
1:	loop	1b
	ret
rec_h:
	push	bx
	mov	bx, sp
	mov	bx, [bx+2]
	mov	[0x240], bx
	mov	[0x244], cx
	pop	bx
	iret
tf_h:
	push	bx
	push	si
	mov	bx, sp
	mov	bx, [bx+4]
	mov	si, [0x260]
	mov	[si+0x262], bx
	add	word ptr [0x260], 2
	pop	si
	pop	bx
	iret
int_h:
	iret
# NVI handler on its own odd stack, as the APB ROM's tick handler
nvi_h:
	push	ds
	mov	[0x210], ss
	mov	[0x212], sp
	mov	[0x214], ax
	cli
	xor	ax, ax
	mov	ss, ax
	mov	sp, 0x6549
	push	word ptr [0x214]
	push	bx
	push	cx
	push	dx
	pushf
	mov	bx, 0x8888
	mov	cx, 0x7777
	mov	dx, 0x6666
	inc	byte ptr [0x300]
	popf
	pop	dx
	pop	cx
	pop	bx
	pop	ax
	cli
	mov	ss, [0x210]
	mov	sp, [0x212]
	pop	ds
	sti
	iret
vi_h:
	mov	[0x20C], sp
	inc	byte ptr [0x301]
	iret
	.org	0x3FF0
	ljmp	0xFC00, 0
	.org	0x4000
