; fpu module: the dense operand grid (grid_* cases, see fpu.c and
; docs/cases/fpu.md). Every one of the 28 common arithmetic opmodes, from
; FPn and from (A0) as .X .S .D .L, over a fixed table of special and
; boundary operands, in all 16 FPCR rounding mode x precision combinations
; (exception enables clear). Each test records FP0, FPSR and the exception
; vector it took (0 = none) and folds them into an FNV-1a style hash.
; The instructions are static stubs (no self-modifying code), so a JIT
; compiles them like any other code. gcc ABI: arguments on the stack,
; d0-d1/a0-a1 scratch.
	machine	68040
	fpu	1

	xdef	_fpu_grid_block
	xdef	_fpu_grid_trap
	xdef	_fpu_grid_stubs
	xdef	_fpu_grid_x
	xdef	_fpu_grid_s
	xdef	_fpu_grid_d
	xdef	_fpu_grid_l
	xdef	_fpu_grid_pi
	xdef	_fpu_grid_fpsr_in

GB_STUB		equ	0	; code of the stub (one instruction, then RTS)
GB_SRC		equ	4	; first source operand
GB_SSTRIDE	equ	8	; bytes per source operand
GB_NSRC		equ	12	; source operands
GB_DST		equ	16	; first destination (extended, 12 bytes each)
GB_NDST		equ	20	; destinations
GB_DSTEP	equ	24	; destination step K (1..)
GB_DPHASE	equ	28	; destination phase: source i uses j = (i+phase) mod K, +K, ...
GB_FPCR		equ	32
GB_REC		equ	36	; record buffer (5 longs per test) or 0
GB_ISREG	equ	40	; nonzero: the source is FP1 (loaded from GB_SRC)
GB_HASH		equ	44	; in: seed, out: hash
GB_NTRAP	equ	48	; out: tests that took an exception
GB_NREC		equ	52	; out: tests run

	section	.text,code

; ULONG fpu_grid_block(struct gblk *b): runs one block, returns the hash
_fpu_grid_block:
	movem.l	d2-d7/a2-a6,-(sp)
	move.l	48(sp),a5
	moveq	#0,d7			; test index in the block
	move.l	GB_HASH(a5),d6
	clr.l	GB_NTRAP(a5)
	move.l	GB_SRC(a5),a3
	move.l	GB_NSRC(a5),d5
	moveq	#0,d4			; source index
.src:
	move.l	d4,d3
	add.l	GB_DPHASE(a5),d3
	divu.w	GB_DSTEP+2(a5),d3
	clr.w	d3
	swap	d3			; first destination index
.dst:
	cmp.l	GB_NDST(a5),d3
	bhs.s	.nexts
	move.l	d3,d0
	mulu.w	#12,d0
	move.l	GB_DST(a5),a2
	add.l	d0,a2
	bsr.s	grid_one
	add.l	GB_DSTEP(a5),d3
	bra.s	.dst
.nexts:
	add.l	GB_SSTRIDE(a5),a3
	addq.l	#1,d4
	subq.l	#1,d5
	bne.s	.src
	move.l	d6,GB_HASH(a5)
	move.l	d7,GB_NREC(a5)
	move.l	d6,d0
	movem.l	(sp)+,d2-d7/a2-a6
	rts

; one test: a3 = source, a2 = destination, a5 = block, d7 = index, d6 = hash
grid_one:
	fmove.l	#0,fpcr
	fmovem.x (a2),fp0		; raw loads: no conversion, no traps
	tst.l	GB_ISREG(a5)
	beq.s	.mem
	fmovem.x (a3),fp1
.mem:
	move.l	d7,d0			; starting FPSR: index mod 3
	divu.w	#3,d0
	clr.w	d0
	swap	d0
	lsl.w	#2,d0
	lea	_fpu_grid_fpsr_in,a0
	move.l	(a0,d0.w),d0
	fmove.l	d0,fpsr
	clr.l	grid_vec
	move.l	sp,grid_sp
	move.l	a3,a0
	move.l	GB_STUB(a5),a1
	fmove.l	GB_FPCR(a5),fpcr
	jsr	(a1)
	fmove.l	fpsr,d1
	fmovem.x fp0,grid_res
	bra.s	grid_fold

; exception: _fpu_grid_trap returns here (stack as it was before the JSR)
grid_resume:
	move.l	grid_sp,sp
	lea	grid_fbuf_end,a0
	fsave	-(a0)			; takes the 040/060 out of its exception state
	fmove.l	fpsr,d1
	fmovem.x fp0,grid_res
	frestore grid_null		; FPU reset
	addq.l	#1,GB_NTRAP(a5)
grid_fold:
	fmove.l	#0,fpcr
	move.l	grid_res,d0
	and.l	#$ffff0000,d0		; the pad word of the memory format is undefined
	move.l	d0,grid_res
	move.l	d1,grid_res+12
	move.l	grid_vec,grid_res+16
	lea	grid_res,a0
	moveq	#4,d2
.fold:
	move.l	(a0)+,d0
	eor.l	d0,d6
	mulu.l	#$01000193,d6
	dbra	d2,.fold
	move.l	GB_REC(a5),d0
	beq.s	.norec
	move.l	d0,a1
	move.l	d7,d0
	mulu.w	#20,d0
	add.l	d0,a1
	lea	grid_res,a0
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
.norec:
	addq.l	#1,d7
	rts

; raw handler for vectors 11, 13, 48-55 and 60 while a block runs: keeps
; the vector number and resumes at grid_resume (any frame format: the PC is
; at offset 2, the format/vector word at offset 6)
_fpu_grid_trap:
	move.l	d0,-(sp)
	moveq	#0,d0
	move.w	4+6(sp),d0
	and.w	#$0fff,d0
	lsr.w	#2,d0
	move.l	d0,grid_vec
	move.l	(sp)+,d0
	move.l	#grid_resume,2(sp)
	rte

; ---------------------------------------------------------------- stubs
; 5 source modes x 28 opmodes, 8 bytes each: the instruction, RTS, NOP
GSTUB	macro	; opcode, extension
	dc.w	\1,\2,$4e75,$4e71
	endm
GOPS	macro	; opcode, extension base
	GSTUB	\1,\2|$00	; fmove
	GSTUB	\1,\2|$40	; fsmove
	GSTUB	\1,\2|$44	; fdmove
	GSTUB	\1,\2|$22	; fadd
	GSTUB	\1,\2|$62	; fsadd
	GSTUB	\1,\2|$66	; fdadd
	GSTUB	\1,\2|$28	; fsub
	GSTUB	\1,\2|$68	; fssub
	GSTUB	\1,\2|$6c	; fdsub
	GSTUB	\1,\2|$23	; fmul
	GSTUB	\1,\2|$63	; fsmul
	GSTUB	\1,\2|$67	; fdmul
	GSTUB	\1,\2|$20	; fdiv
	GSTUB	\1,\2|$60	; fsdiv
	GSTUB	\1,\2|$64	; fddiv
	GSTUB	\1,\2|$04	; fsqrt
	GSTUB	\1,\2|$41	; fssqrt
	GSTUB	\1,\2|$45	; fdsqrt
	GSTUB	\1,\2|$18	; fabs
	GSTUB	\1,\2|$58	; fsabs
	GSTUB	\1,\2|$5c	; fdabs
	GSTUB	\1,\2|$1a	; fneg
	GSTUB	\1,\2|$5a	; fsneg
	GSTUB	\1,\2|$5e	; fdneg
	GSTUB	\1,\2|$38	; fcmp
	GSTUB	\1,\2|$3a	; ftst
	GSTUB	\1,\2|$01	; fint
	GSTUB	\1,\2|$03	; fintrz
	endm

	cnop	0,4
_fpu_grid_stubs:
	GOPS	$f200,$0400		; FP1,FP0
	GOPS	$f210,$4800		; (A0).X,FP0
	GOPS	$f210,$4400		; (A0).S,FP0
	GOPS	$f210,$5400		; (A0).D,FP0
	GOPS	$f210,$4000		; (A0).L,FP0

	section	.data,data
	cnop	0,4
grid_null:	dc.l	0,0,0
_fpu_grid_fpsr_in:
	dc.l	$00000000,$0fff0000,$000000f8
_fpu_grid_pi:				; FP0 of the monadic tests
	dc.l	$40000000,$c90fdaa2,$2168c235
; extended operands: sign+exponent.pad, mantissa hi, mantissa lo (54):
; zeros, infinities (j set and clear), QNaN/SNaN with payloads and j clear,
; max/min normal, denormals, pseudo-denormals, unnormals, rounding ties
; at S/D/X precision, integer-boundary values for FINT
_fpu_grid_x:
	dc.l	$00000000,$00000000,$00000000,$80000000,$00000000,$00000000
	dc.l	$7fff0000,$00000000,$00000000,$ffff0000,$00000000,$00000000
	dc.l	$7fff0000,$c0000000,$00000000,$ffff0000,$c1234567,$89abcdef
	dc.l	$7fff0000,$a0000000,$00000000,$ffff0000,$80000000,$00000001
	dc.l	$7fff0000,$ffffffff,$ffffffff,$7fff0000,$80000000,$00000000
	dc.l	$7fff0000,$00000000,$00000001,$7fff0000,$40000000,$00000000
	dc.l	$3fff0000,$80000000,$00000000,$bfff0000,$80000000,$00000000
	dc.l	$3fff0000,$c0000000,$00000000,$40000000,$c0000000,$00000000
	dc.l	$c0000000,$c0000000,$00000000,$40000000,$80000000,$00000000
	dc.l	$3ffd0000,$aaaaaaaa,$aaaaaaab,$3ffb0000,$cccccccc,$cccccccd
	dc.l	$7ffe0000,$ffffffff,$ffffffff,$fffe0000,$ffffffff,$ffffffff
	dc.l	$00010000,$80000000,$00000000,$80010000,$80000000,$00000000
	dc.l	$00000000,$00000000,$00000001,$00000000,$40000000,$00000000
	dc.l	$00000000,$7fffffff,$ffffffff,$80000000,$00000123,$456789ab
	dc.l	$00000000,$80000000,$00000000,$80000000,$ffffffff,$ffffffff
	dc.l	$3fff0000,$40000000,$00000000,$c0050000,$00001234,$00000000
	dc.l	$40000000,$00000000,$00000000,$00010000,$00000001,$00000000
	dc.l	$3fff0000,$80000000,$00000001,$3fff0000,$80000080,$00000000
	dc.l	$3fff0000,$80000000,$00000400,$bfff0000,$ffffff7f,$ffffffff
	dc.l	$3fff0000,$ffffffff,$fffff800,$40000000,$a0000000,$00000000
	dc.l	$c0000000,$a0000000,$00000000,$3ffe0000,$80000000,$00000000
	dc.l	$bffe0000,$c0000000,$00000000,$403d0000,$c0000000,$00000001
	dc.l	$403e0000,$80000000,$00000001,$407e0000,$ffffff80,$00000000
	dc.l	$43fe0000,$ffffffff,$fffffc00,$3f810000,$80000000,$00000000
	dc.l	$3f800000,$ffffffff,$ffffffff,$3c010000,$80000000,$00000000
	dc.l	$3bcd0000,$80000000,$00000000,$50000000,$9abcdef0,$12345678
	dc.l	$20000000,$fedcba98,$76543210,$ffff0000,$7fffffff,$ffffffff
; single (19): zeros, infinities, QNaN/SNaN, max, min normal, denormals, ties
_fpu_grid_s:
	dc.l	$00000000,$80000000,$7f800000,$ff800000,$7fc00000,$ffc12345,$7fa00000,$ff800001
	dc.l	$3f800000,$bf800000,$3eaaaaab,$7f7fffff,$00800000,$00000001,$807fffff,$00400000
	dc.l	$40200000,$4b000001,$c0200000
; double (20): the same classes
_fpu_grid_d:
	dc.l	$00000000,$00000000,$80000000,$00000000,$7ff00000,$00000000,$fff00000,$00000000
	dc.l	$7ff80000,$00000000,$fff80000,$12345678,$7ff40000,$00000000,$fff00000,$00000001
	dc.l	$3ff00000,$00000000,$bff00000,$00000000,$3fd55555,$55555555,$7fefffff,$ffffffff
	dc.l	$00100000,$00000000,$00000000,$00000001,$800fffff,$ffffffff,$00080000,$00000000
	dc.l	$40040000,$00000000,$3ff00000,$00000001,$3ff00000,$10000000,$47efffff,$ffffffff
; long (9): 0, +-1, extremes, values not exact in single
_fpu_grid_l:
	dc.l	$00000000,$00000001,$ffffffff,$7fffffff,$80000000,$01000001,$12345679,$fffffffd,$00ffffff

	section	.bss,bss
	cnop	0,4
grid_vec:	ds.l	1
grid_sp:	ds.l	1
grid_res:	ds.l	5
grid_fbuf:	ds.b	256
grid_fbuf_end:
