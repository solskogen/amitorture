; fpu module: hand-written helpers (see fpu.c). Called only when the probe
; found an FPU. gcc ABI: arguments on the stack, d0-d1/a0-a1 scratch.
	machine	68040
	fpu	1

	xdef	_fpu_exec
	xdef	_fpu_pred
	xdef	_fpu_pred_fpsr
	xdef	_fpu_ftrap_handler
	xdef	_fpu_pcr_get
	xdef	_fpu_pcr_set
	xdef	_fpu_frestore_null_test
	xdef	_fpu_frames
	xdef	_fpu_frestore_bad
	xdef	_fpu_bad_frame
	xdef	_fpu_bad_v14
	xdef	_fpu_bad_oldv14
	xdef	_fpu_bad_a0
	xdef	_fpu_fmovem_static
	xdef	_fpu_fmovem_predec
	xdef	_fpu_dyn_run
	xdef	_fpu_dyn_buf
	xdef	_fpu_ctl_rw
	xdef	_fpu_const_regs
	xdef	_fpu_const_buf
	xdef	_fpu_reset
	xdef	_fpu_after_trap
	xdef	_fpu_trap_run
	xdef	_fpu_trap_tab
	xdef	_fpu_n_trap
	xdef	_fpu_trap_idx
	xdef	_fpu_exc_run
	xdef	_fpu_exc_tab
	xdef	_fpu_n_exc
	xdef	_fpu_exc_idx
	xdef	_fpu_live_fadd
	xdef	_fpu_live_fcmp
	xdef	_fpu_live_ftst
	xdef	_fpu_live_fadd_sig
	xdef	_fpu_fbcc_long_run
	xdef	_fpu_fbcc_long_loop
	xdef	_fpu_ea_order_a
	xdef	_fpu_ea_order_b
	xdef	_fpu_ea_order_v50
	xdef	_fpu_ea_order_icr
	xdef	_fpu_ea_order_cnt
	xdef	_fpu_060_trap_v
	xdef	_fpu_060_oldvec
	xdef	_fpu_060_trap_a0
	xdef	_fpu_060_mid55
	xdef	_fpu_060_unimp11
	xdef	_fpu_060_pre50
	xdef	_fpu_d_denx
	xdef	_fpu_d_none
	xdef	_fpu_guard_v49
	xdef	_fpu_guard_inex_cnt
	xdef	_fpu_guard_call
	xdef	_fpu_guard_call_bra
	xdef	_fpu_guard_call_null
	xdef	_fpu_guard_calc
	xdef	_fpu_guard_copies
	xdef	_fpu_guard_bra_target
	xdef	_fpu_guard_bra_jump
	xdef	_fpu_guard_bra_src
	xdef	_fpu_guard_loop
	xdef	_fpu_guard_inline
	xdef	_fpu_ea_modes_run
	xdef	_fpu_ea_illegal_imm
	xdef	_fpu_ea_illegal_imm_insn
	xdef	_fpu_fnop_fpiar_quiet
	xdef	_fpu_fnop_fpiar_pend
	xdef	_fpu_fnop_fpiar_div
	xdef	_fpu_fnop_fpiar_fnop
	xdef	_fpu_fbcc_fpiar_quiet
	xdef	_fpu_fbcc_fpiar_qinsn
	xdef	_fpu_fbcc_fpiar_pend
	xdef	_fpu_fbcc_fpiar_pdiv
	xdef	_fpu_fbcc_fpiar_pinsn

	xref	_fpu_optab
	xref	_fpu_predtab
	xref	_fpu_trapcnt

	section	.text,code

; ---------------------------------------------------------------- vectors
; void fpu_exec(const struct fvec *v, struct fout *o)
;   fvec: op.w flags.w fpcr.l src[3] dst[3] ...; fout: res[3] fpsr res2[3]
_fpu_exec:
	movem.l	d2/a2,-(sp)
	move.l	12(sp),a0
	move.l	16(sp),a1
	moveq	#0,d0
	move.l	d0,(a1)
	move.l	d0,4(a1)
	move.l	d0,8(a1)
	move.l	d0,12(a1)
	move.l	d0,16(a1)
	move.l	d0,20(a1)
	move.l	d0,24(a1)
	fmove.l	d0,fpcr
	fmovem.x 8(a0),fp1		; raw loads: no conversion, no traps
	fmovem.x 20(a0),fp0
	fmovem.x zero12,fp2
	lea	8(a0),a2		; source memory operand
	move.l	4(a0),d2		; FPCR for the operation
	move.w	(a0),d0
	lsl.l	#2,d0
	lea	_fpu_optab,a0
	move.l	(a0,d0.l),a0
	fmove.l	#0,fpsr
	fmove.l	d2,fpcr
	jsr	(a0)			; d1 = 1: result in fp0
	fmove.l	fpsr,d0
	fmove.l	#0,fpcr
	move.l	d0,12(a1)
	tst.w	d1
	beq.s	.mem
	fmovem.x fp0,(a1)
.mem:	fmovem.x fp2,16(a1)
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2/a2
	rts

; ---------------------------------------------------------------- predicates
; ULONG fpu_pred(ULONG idx, ULONG fpsr_in): idx = family*32 + predicate
; (0 FBcc, 1 FScc, 2 FDBcc, 3 FTRAPcc). Returns the outcome; FPSR after in
; fpu_pred_fpsr.
_fpu_pred:
	move.l	d2,-(sp)
	move.l	8(sp),d0
	lsl.l	#2,d0
	lea	_fpu_predtab,a0
	move.l	(a0,d0.l),a0
	move.l	12(sp),d0
	fmove.l	#0,fpcr
	jsr	(a0)
	move.l	d1,_fpu_pred_fpsr
	fmove.l	#0,fpsr
	move.l	(sp)+,d2
	rts

_fpu_ftrap_handler:			; vector 7 (FTRAPcc taken)
	addq.l	#1,_fpu_trapcnt
	rte

; ---------------------------------------------------------------- 68060 PCR
_fpu_pcr_get:
	dc.w	$4e7a,$0808		; movec pcr,d0
	rts
_fpu_pcr_set:
	move.l	4(sp),d0
	dc.w	$4e7b,$0808		; movec d0,pcr
	rts

; ---------------------------------------------------------------- reset
_fpu_reset:				; FRESTORE a null frame: FPU reset
	frestore nullframe
	rts

; ---------------------------------------------------------------- FRESTORE null
; void fpu_frestore_null_test(ULONG out[3+24])
;   out[0..2] = FPCR FPSR FPIAR after the reset, out[3..26] = FP0-FP7
_fpu_frestore_null_test:
	move.l	4(sp),a0
	fmove.l	#$00000030,fpcr		; RP, no enables
	fmove.l	#$0f00fff8,fpsr
	fmove.l	#$12345678,fpiar
	fmove.l	#1,fp0
	fmove.l	#2,fp1
	fmove.l	#3,fp2
	fmove.l	#4,fp3
	fmove.l	#5,fp4
	fmove.l	#6,fp5
	fmove.l	#7,fp6
	fmove.l	#8,fp7
	frestore nullframe
	fmovem.l fpcr/fpsr/fpiar,(a0)
	fmovem.x fp0-fp7,12(a0)
	rts

; ---------------------------------------------------------------- FSAVE frames
; void fpu_frames(ULONG out[32])
;   out[0]  bytes FSAVE -(An) wrote after a null FRESTORE; out[1..3] frame
;   out[4]  bytes after one FP instruction (idle);           out[5..7] frame
;   out[8]  FSAVE idle (An) / FRESTORE (An) / FSAVE round trip: frame1 long 0
;   out[9]  second frame long 0;  out[10] FPCR out[11] FPSR out[12] FPIAR
;   out[13..15] FP3 after the round trip
_fpu_frames:
	movem.l	d2/a2,-(sp)
	move.l	12(sp),a1
	frestore nullframe
	lea	fbuf1_end,a0
	move.l	a0,d2
	fsave	-(a0)
	sub.l	a0,d2
	move.l	d2,(a1)
	move.l	(a0),4(a1)
	move.l	4(a0),8(a1)
	move.l	8(a0),12(a1)
	fmove.l	#1,fp0			; any FP instruction: null -> idle
	fnop				; wait for it to finish: a 68882 still
					; executing would save a busy frame
	lea	fbuf1_end,a0
	move.l	a0,d2
	fsave	-(a0)
	sub.l	a0,d2
	move.l	d2,16(a1)
	move.l	(a0),20(a1)
	move.l	4(a0),24(a1)
	move.l	8(a0),28(a1)
	; round trip through an idle frame
	fmove.l	#$00000020,fpcr		; RM
	fmove.x	fp0,fp3
	fdiv.l	#3,fp3			; FP3 = 1/3 rounded toward minus infinity
	fmove.l	#$08000000,fpsr		; N
	fmove.l	#$00c0ffee,fpiar
	fnop				; idle (not busy) frame for the round trip
	lea	fbuf1,a0
	fsave	(a0)
	frestore (a0)
	lea	fbuf2,a2
	fsave	(a2)
	move.l	(a0),32(a1)
	move.l	(a2),36(a1)
	frestore (a2)
	fmovem.l fpcr/fpsr/fpiar,40(a1)
	fmovem.x fp3,52(a1)
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2/a2
	rts

; FRESTORE of an invalid frame (run under amt_try): format error, vector 14.
; Postincrement (A0)+ must leave A0 unchanged when the format error traps.
_fpu_frestore_bad:
	lea	_fpu_bad_frame,a0
	frestore (a0)+
	rts
_fpu_bad_v14:
	move.l	a0,_fpu_bad_a0
	move.l	_fpu_bad_oldv14,-(sp)
	rts

; ---------------------------------------------------------------- FMOVEM.X
; void fpu_fmovem_static(const ULONG *src96, ULONG *dst96)
_fpu_fmovem_static:
	move.l	4(sp),a0
	move.l	8(sp),a1
	fmovem.x (a0),fp0-fp7
	fmovem.x fp0-fp7,(a1)
	rts
; ULONG fpu_fmovem_predec(const ULONG *src96, ULONG *dst_end): returns the
; final address register; memory gets FP0 lowest ... FP7 highest
_fpu_fmovem_predec:
	move.l	4(sp),a0
	move.l	8(sp),a1
	fmovem.x (a0)+,fp0-fp7
	fmovem.x fp0-fp7,-(a1)
	move.l	a1,d0
	rts
; dynamic register lists (run under amt_try; unimplemented EA on the 060)
; fpu_dyn_buf: [0..95] source FP0-FP7, [96..191] store area, [192] mask
; store: mask $A5 (control mode: bit 7 = FP0) -> FP0, FP2, FP5, FP7
; then load back with mask $5A from the source into FP1 FP3 FP4 FP6, and
; store everything statically to [208..303]
_fpu_dyn_run:
	lea	_fpu_dyn_buf,a0
	fmovem.x (a0),fp0-fp7
	moveq	#0,d0
	move.b	192(a0),d0
	lea	96(a0),a1
	fmovem.x d0,(a1)
	moveq	#0,d1
	move.b	193(a0),d1
	lea	(a0),a1
	fmovem.x (a1)+,d1
	lea	208(a0),a1
	fmovem.x fp0-fp7,(a1)
	rts

; ---------------------------------------------------------------- control regs
; void fpu_ctl_rw(ULONG out[3]): writes all ones to FPCR, FPSR, FPIAR and
; reads each back (FPCR is cleared again before FPSR is written)
_fpu_ctl_rw:
	move.l	4(sp),a0
	moveq	#-1,d0
	fmove.l	d0,fpcr
	fmove.l	fpcr,(a0)
	fmove.l	#0,fpcr
	fmove.l	d0,fpsr
	fmove.l	fpsr,4(a0)
	fmove.l	#0,fpsr
	fmove.l	d0,fpiar
	fmove.l	fpiar,8(a0)
	fmove.l	#0,fpiar
	rts

; ---------------------------------------------------------------- constant registers
; void fpu_const_regs(ULONG out[6], ULONG do_fseq): 68k registers set from
; constants (moveq, move.l #imm, lea) just before FPU instructions that read or
; write them, in one straight-line block, so a JIT translates it as one block
; and still has the constants in its own state when it compiles the FPU
; instruction.
;   out[0] FPCR after fmove.l d0,fpcr (d0 = $10)
;   out[1] d1 after fmove.l fp0,d1 (fp0 = 7 from moveq #7,d1; d1 = 5 before)
;   out[2] FPIAR after fmove.l d2,fpiar (d2 = $12345678)
;   out[3] a1 after fmove.s (a1)+,fp1 (a1 = fpu_const_buf before)
;   out[4] fp1 as an integer (2: fpu_const_buf holds 2.0)
;   out[5] d3 after fseq d3 (only when do_fseq != 0; FScc is unimplemented on
;          strict 68060: d3 = -1 before; the last result, 2.0, is not zero)
_fpu_const_regs:
	move.l	4(sp),a0
	movem.l	d2-d3,-(sp)
	moveq	#7,d1
	fmove.l	d1,fp0
	move.l	#$10,d0
	fmove.l	d0,fpcr
	fmove.l	fpcr,(a0)
	fmove.l	#0,fpcr
	moveq	#5,d1
	fmove.l	fp0,d1
	move.l	d1,4(a0)
	move.l	#$12345678,d2
	fmove.l	d2,fpiar
	fmove.l	fpiar,8(a0)
	lea	_fpu_const_buf,a1
	fmove.s	(a1)+,fp1
	move.l	a1,12(a0)
	fmove.l	fp1,16(a0)
	tst.l	16(sp)			; do_fseq (past saved d2-d3, return PC, out)
	beq.s	.no_fseq
	moveq	#-1,d3
	fseq	d3
	move.l	d3,20(a0)
.no_fseq:
	movem.l	(sp)+,d2-d3
	rts

; ---------------------------------------------------------------- after a trap
; void fpu_after_trap(ULONG out[8]): FSAVE first (takes the FPU out of its
; exception state), then FPSR, FPIAR; then a null FRESTORE resets the FPU.
;   out[0] = bytes written by FSAVE -(An), out[1..3] = frame longs 0..2,
;   out[4] = FPSR, out[5] = FPIAR
_fpu_after_trap:
	move.l	d2,-(sp)
	move.l	8(sp),a1
	lea	fbuf1_end,a0
	move.l	a0,d2
	fsave	-(a0)
	sub.l	a0,d2
	move.l	d2,(a1)
	move.l	(a0),4(a1)
	move.l	4(a0),8(a1)
	move.l	8(a0),12(a1)
	fmove.l	fpsr,16(a1)
	fmove.l	fpiar,20(a1)
	frestore nullframe
	move.l	(sp)+,d2
	rts

; ---------------------------------------------------------------- trap table
; entry (20 bytes): start, next, name, data, vector.w, fpumask.w
TENT	macro	; name, vector, mask, data
	dc.l	t_\1, t_\1_e, tn_\1, \4
	dc.w	\2, \3
	endm

; void fpu_trap_run(void) (under amt_try): entry fpu_trap_idx, with
; FP0-FP2 = 1.0, D0 = $80, A0 = the entry's data
_fpu_trap_run:
	move.l	_fpu_trap_idx,d0
	mulu.w	#20,d0
	lea	_fpu_trap_tab,a1
	add.l	d0,a1
	fmove.l	#0,fpcr
	fmove.l	#1,fp0
	fmove.l	#1,fp1
	fmove.l	#1,fp2
	fmove.l	#0,fpsr
	move.l	12(a1),a0
	move.l	(a1),a1
	move.l	#$80,d0
	jmp	(a1)

t_fsin:		fsin.x	fp1,fp0
t_fsin_e:	rts
t_fcos:		fcos.x	fp1,fp0
t_fcos_e:	rts
t_ftan:		ftan.x	fp1,fp0
t_ftan_e:	rts
t_fasin:	fasin.x	fp1,fp0
t_fasin_e:	rts
t_facos:	facos.x	fp1,fp0
t_facos_e:	rts
t_fatan:	fatan.x	fp1,fp0
t_fatan_e:	rts
t_fsinh:	fsinh.x	fp1,fp0
t_fsinh_e:	rts
t_fcosh:	fcosh.x	fp1,fp0
t_fcosh_e:	rts
t_ftanh:	ftanh.x	fp1,fp0
t_ftanh_e:	rts
t_fatanh:	fatanh.x fp1,fp0
t_fatanh_e:	rts
t_fetox:	fetox.x	fp1,fp0
t_fetox_e:	rts
t_fetoxm1:	fetoxm1.x fp1,fp0
t_fetoxm1_e:	rts
t_ftwotox:	ftwotox.x fp1,fp0
t_ftwotox_e:	rts
t_ftentox:	ftentox.x fp1,fp0
t_ftentox_e:	rts
t_flogn:	flogn.x	fp1,fp0
t_flogn_e:	rts
t_flognp1:	flognp1.x fp1,fp0
t_flognp1_e:	rts
t_flog2:	flog2.x	fp1,fp0
t_flog2_e:	rts
t_flog10:	flog10.x fp1,fp0
t_flog10_e:	rts
t_fsincos:	fsincos.x fp1,fp2:fp0
t_fsincos_e:	rts
t_fgetexp:	fgetexp.x fp1,fp0
t_fgetexp_e:	rts
t_fgetman:	fgetman.x fp1,fp0
t_fgetman_e:	rts
t_fscale:	fscale.x fp1,fp0
t_fscale_e:	rts
t_fmod:		fmod.x	fp1,fp0
t_fmod_e:	rts
t_frem:		frem.x	fp1,fp0
t_frem_e:	rts
t_fint:		fint.x	fp1,fp0
t_fint_e:	rts
t_fintrz:	fintrz.x fp1,fp0
t_fintrz_e:	rts
t_fmovecr:	fmovecr	#0,fp0
t_fmovecr_e:	rts
t_fsin_mem:	fsin.x	(a0),fp0		; memory source: EA in the frame
t_fsin_mem_e:	rts
t_fscc:		dc.w	$f240,$0001		; fseq d0
t_fscc_e:	rts
t_fdbcc:	dc.w	$f248,$0001,2		; fdbeq d0,*+4
t_fdbcc_e:	rts
t_ftrapcc:	dc.w	$f27c,$0001		; ftrapeq (FP0=1: not taken)
t_ftrapcc_e:	rts
t_fmovem_dyn:	fmovem.x d0,(a0)		; dynamic list
t_fmovem_dyn_e:	rts
t_fmove_imm_x:	dc.w	$f23c,$4800,$3fff,0,$8000,0,0,0	; fmove.x #1.0,fp0
t_fmove_imm_x_e: rts
t_fmovem_l_imm:	dc.w	$f23c,$9800,0,0,0,0	; fmovem.l #0,#0,fpcr/fpsr
t_fmovem_l_imm_e: rts
t_packed_in:	fmove.p	(a0),fp0
t_packed_in_e:	rts
t_packed_out:	fmove.p	fp0,(a0){#3}
t_packed_out_e:	rts
t_denorm_x:	fadd.x	(a0),fp0
t_denorm_x_e:	rts
t_denorm_s:	fmove.s	(a0),fp0
t_denorm_s_e:	rts
t_unnorm_x:	fmove.x	(a0),fp0
t_unnorm_x_e:	rts
t_fsadd:	fsadd.x	fp1,fp0
t_fsadd_e:	rts
t_fdmul:	fdmul.x	fp1,fp0
t_fdmul_e:	rts
t_fssqrt:	fssqrt.x fp1,fp0
t_fssqrt_e:	rts

; ---------------------------------------------------------------- exception table
; entry (24 bytes): start, fnop, name, data(src X, dst X), vector.w,
; FPCR enable.w, FPSR exception bit.w, fpumask.w
XENT	macro	; name, vector, enable, excbit, mask, data
	dc.l	x_\1, x_\1_e, xn_\1, \6
	dc.w	\2, \3, \4, \5
	endm

; void fpu_exc_run(void) (under amt_try): entry fpu_exc_idx: FP1 = src,
; FP0 = dst from data (raw), FPCR = the enable (RN, X), then the operation
; and an FNOP to bring out a deferred exception.
_fpu_exc_run:
	move.l	_fpu_exc_idx,d0
	mulu.w	#24,d0
	lea	_fpu_exc_tab,a1
	add.l	d0,a1
	fmove.l	#0,fpcr
	move.l	12(a1),a0
	fmovem.x (a0),fp1
	fmovem.x 12(a0),fp0
	lea	24(a0),a0		; extra memory operand
	moveq	#0,d0
	move.w	18(a1),d0
	fmove.l	#0,fpsr
	cmp.w	#$8000,d0		; BSUN: NAN set in the FPSR first
	bne.s	.nb
	fmove.l	#$01000000,fpsr
.nb:	fmove.l	d0,fpcr
	move.l	(a1),a1
	jmp	(a1)

x_ovfl:		fmul.x	fp1,fp0
x_ovfl_e:	fnop
		rts
x_unfl:		fmul.x	fp1,fp0
x_unfl_e:	fnop
		rts
x_dz:		fdiv.x	fp1,fp0
x_dz_e:		fnop
		rts
x_operr:	fsqrt.x	fp1,fp0
x_operr_e:	fnop
		rts
x_inex2:	fdiv.x	fp1,fp0
x_inex2_e:	fnop
		rts
x_snan:		fadd.x	fp1,fp0
x_snan_e:	fnop
		rts
x_bsun:		dc.w	$f292,2			; fbgt.w *+2 (predicate GT sets BSUN)
x_bsun_e:	fnop
		rts
x_inex1:	fmove.p	(a0),fp0
x_inex1_e:	fnop
		rts
x_ovfl_dis:	fmul.x	fp1,fp0
x_ovfl_dis_e:	fnop
		rts
x_unfl_dis:	fmul.x	fp1,fp0
x_unfl_dis_e:	fnop
		rts
x_operr_int:	fmove.l	fp0,d0
x_operr_int_e:	fnop
		rts
x_operr_int_mem: fmove.l fp0,(a0)
x_operr_int_mem_e: fnop
		rts

; ---------------------------------------------------------------- pred_live_arith
; Straight-line FADD/FCMP/FTST directly followed by FBcc/FScc in the same block
; (no FMOVE.L Dn,FPSR in between). Tests live FP_RESULT predicates, CCR and FPSR.
; Macro uses d0=outcome bits, d1=ccr_err, d2=ccr scratch, d3=fscc scratch,
; d4=do_fscc, a1=out[4].
LIVE_FB	macro	; pred, bit, ccr_val, tag
	move.w	#\3,ccr
	dc.w	$f280+\1
	dc.w	.t_\4-*
	dc.w	$42c2			; untaken: move ccr,d2
	bra.s	.d_\4
.t_\4:	dc.w	$42c2			; taken: move ccr,d2
	bset	#\2,d0
.d_\4:	cmp.w	#\3,d2
	beq.s	.c_\4
	or.w	#1,d1
.c_\4:
	endm

LIVE_FS	macro	; pred, bit, ccr_val, tag
	move.l	#$a5a5a500,d3
	move.w	#\3,ccr
	dc.w	$f243,\1		; fscc d3
	dc.w	$42c2			; move ccr,d2
	cmp.w	#\3,d2
	beq.s	.fc_\4
	or.w	#2,d1
.fc_\4:	cmp.l	#$a5a5a5ff,d3
	beq.s	.ft_\4
	cmp.l	#$a5a5a500,d3
	beq.s	.fd_\4
	bset	#12,d0			; corrupt FScc byte/upper bits
	bra.s	.fd_\4
.ft_\4:	bset	#\2,d0
.fd_\4:
	endm

LIVE_BODY macro	; pfx
	LIVE_FB	$02,0,$15,\1_ogt
	LIVE_FB	$04,1,$0a,\1_olt
	LIVE_FB	$01,2,$15,\1_eq
	LIVE_FB	$08,3,$0a,\1_un
	LIVE_FB	$07,4,$15,\1_or
	LIVE_FB	$0e,5,$0a,\1_ne
	tst.l	d4
	beq.w	.ns_\1
	LIVE_FS	$02,7,$15,\1_sogt
	LIVE_FS	$04,8,$0a,\1_solt
	LIVE_FS	$01,9,$15,\1_seq
	LIVE_FS	$08,10,$0a,\1_sun
.ns_\1:	fmove.l	fpsr,4(a1)		; FPSR after non-signaling predicates
	LIVE_FB	$12,6,$15,\1_gt		; signaling GT ($12)
	tst.l	d4
	beq.w	.nd_\1
	LIVE_FS	$12,11,$0a,\1_sgt
.nd_\1:	fmove.l	fpsr,8(a1)		; FPSR after signaling predicates
	move.l	d0,(a1)
	move.l	d1,12(a1)
	endm

; void fpu_live_fadd(const ULONG *src, const ULONG *dst, ULONG *out, ULONG do_fscc)
_fpu_live_fadd:
	movem.l	d2-d4/a2,-(sp)
	move.l	20(sp),a0		; src
	move.l	24(sp),a2		; dst
	move.l	28(sp),a1		; out
	move.l	32(sp),d4		; do_fscc
	fmove.l	#0,fpcr
	fmovem.x (a0),fp1
	fmovem.x (a2),fp0
	fmove.l	#0,fpsr
	moveq	#0,d0
	moveq	#0,d1
	fadd.x	fp1,fp0
	LIVE_BODY fa
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2-d4/a2
	rts

; void fpu_live_fcmp(const ULONG *src, const ULONG *dst, ULONG *out, ULONG do_fscc)
_fpu_live_fcmp:
	movem.l	d2-d4/a2,-(sp)
	move.l	20(sp),a0		; src
	move.l	24(sp),a2		; dst
	move.l	28(sp),a1		; out
	move.l	32(sp),d4		; do_fscc
	fmove.l	#0,fpcr
	fmovem.x (a0),fp1
	fmovem.x (a2),fp0
	fmove.l	#0,fpsr
	moveq	#0,d0
	moveq	#0,d1
	fcmp.x	fp1,fp0
	LIVE_BODY fc
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2-d4/a2
	rts

; void fpu_live_ftst(const ULONG *src, ULONG *out, ULONG do_fscc)
_fpu_live_ftst:
	movem.l	d2-d4,-(sp)
	move.l	16(sp),a0		; src
	move.l	20(sp),a1		; out
	move.l	24(sp),d4		; do_fscc
	fmove.l	#0,fpcr
	fmovem.x (a0),fp1
	fmove.l	#0,fpsr
	moveq	#0,d0
	moveq	#0,d1
	ftst.x	fp1
	LIVE_BODY ft
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2-d4
	rts

; void fpu_live_fadd_sig(const ULONG *src, const ULONG *dst, ULONG *out)
; FADD.X immediately followed by signaling FBGT.W (zero instructions in between).
_fpu_live_fadd_sig:
	movem.l	d2/a2,-(sp)
	move.l	12(sp),a0
	move.l	16(sp),a2
	move.l	20(sp),a1
	fmove.l	#0,fpcr
	fmovem.x (a0),fp1
	fmovem.x (a2),fp0
	fmove.l	#0,fpsr
	moveq	#0,d0
	moveq	#0,d2
	move.w	#$15,ccr
	fadd.x	fp1,fp0
	dc.w	$f292			; fbgt.w (signaling $12)
	dc.w	.sig_t-*
	dc.w	$42c2			; untaken: move ccr,d2
	bra.s	.sig_d
.sig_t:	dc.w	$42c2			; taken: move ccr,d2
	moveq	#1,d0
.sig_d:	fmove.l	fpsr,4(a1)
	move.l	d0,(a1)
	move.l	d2,8(a1)
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2/a2
	rts

; ---------------------------------------------------------------- pred_fbcc_long
; FBcc.L (32-bit displacement): forward (positive) and backward (negative) branches.
FLSTUB	macro	; pred
fl_\1:
	fmove.l	d0,fpsr
	moveq	#0,d0
	moveq	#0,d2
	move.w	#$15,ccr
	dc.w	$f2c0+\1		; FBcc.L forward
	dc.l	fl_\1_ft-*
	dc.w	$42c2			; untaken: move ccr,d2
	bra.s	fl_\1_fd
fl_\1_ft:
	dc.w	$42c2			; taken: move ccr,d2
	moveq	#1,d0
fl_\1_fd:
	fmove.l	fpsr,d1
	bra.s	fl_\1_bgo
fl_\1_bt:
	dc.w	$42c3			; taken: move ccr,d3
	bset	#1,d0
	bra.s	fl_\1_bd
fl_\1_bgo:
	moveq	#0,d3
	move.w	#$0a,ccr
	dc.w	$f2c0+\1		; FBcc.L backward (negative disp)
	dc.l	fl_\1_bt-*
	dc.w	$42c3			; untaken: move ccr,d3
fl_\1_bd:
	fmove.l	fpsr,d4
	lsl.w	#8,d2
	or.w	d3,d2
	rts
	endm

	FLSTUB	$00
	FLSTUB	$01
	FLSTUB	$02
	FLSTUB	$04
	FLSTUB	$07
	FLSTUB	$08
	FLSTUB	$0e
	FLSTUB	$0f
	FLSTUB	$12
	FLSTUB	$17
	FLSTUB	$18

; ULONG fpu_fbcc_long_run(ULONG idx, ULONG fpsr_in, ULONG *fpsr_out, ULONG *ccr_out)
_fpu_fbcc_long_run:
	movem.l	d2-d4,-(sp)
	move.l	16(sp),d0		; idx (0..10)
	lsl.l	#2,d0
	lea	fl_tab(pc),a0
	move.l	(a0,d0.l),a0
	move.l	20(sp),d0		; fpsr_in
	fmove.l	#0,fpcr
	jsr	(a0)
	move.l	24(sp),a1		; fpsr_out[2]
	move.l	d1,(a1)
	move.l	d4,4(a1)
	move.l	28(sp),a1		; ccr_out
	and.l	#$ffff,d2
	move.l	d2,(a1)
	fmove.l	#0,fpsr
	movem.l	(sp)+,d2-d4
	rts

fl_tab:
	dc.l	fl_$00, fl_$01, fl_$02, fl_$04, fl_$07, fl_$08
	dc.l	fl_$0e, fl_$0f, fl_$12, fl_$17, fl_$18

; ULONG fpu_fbcc_long_loop(void): backward FBOGT.L countdown from 10 to 0
_fpu_fbcc_long_loop:
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	fmove.l	#10,fp0
	fmove.l	#1,fp1
	moveq	#0,d0
.fll:	addq.l	#1,d0
	fsub.x	fp1,fp0
	dc.w	$f2c2			; fbogt.l .fll (negative 32-bit disp)
	dc.l	.fll-*
	fmove.l	#0,fpsr
	rts

; ---------------------------------------------------------------- exc_ea_read_order
; LONG fpu_ea_order_a(const void *addr): OPERR enabled (none raised), FMOVE.B (A0),FP0
_fpu_ea_order_a:
	move.l	4(sp),a0
	fmove.l	#$2000,fpcr
	bsr.s	ea_read_a
	fmove.l	#0,fpcr
	fmove.l	fp0,d0
	fmove.l	#0,fpsr
	rts
ea_read_a:
	fmove.b	(a0),fp0
	rts

; void fpu_ea_order_b(const void *addr): DZ pending (6888x), then FMOVE.B (A0),FP0
_fpu_ea_order_b:
	move.l	4(sp),a0
	bsr.s	ea_pend_b
	bsr.s	ea_read_b
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	rts
ea_pend_b:
	fmove.l	#$0400,fpcr		; DZ enabled
	fmove.l	#1,fp1
	fdiv.l	#0,fp1			; pending DZ
	rts
ea_read_b:
	fmove.b	(a0),fp0
	rts

; Vector 50 handler for exc_ea_read_order Subcheck B:
; reads CIA-B ICR BEFORE FSAVE clears pending DZ and RTE retries FMOVE.B (A0),FP0.
_fpu_ea_order_v50:
	move.b	$bfdd00,_fpu_ea_order_icr
	move.l	a0,-(sp)
	lea	fbuf1_end,a0
	fsave	-(a0)
	move.l	(sp)+,a0
	fmove.l	#0,fpcr
	addq.l	#1,_fpu_ea_order_cnt
	rte

; ---------------------------------------------------------------- trap060_an_commit_rollback
_fpu_060_trap_v:
	move.l	a0,_fpu_060_trap_a0
	move.l	_fpu_060_oldvec,-(sp)
	rts

_fpu_060_mid55:
	fmove.l	#0,fpcr
	fmove.l	#1,fp0
	fmove.l	#0,fpsr
	lea	d_denx,a0
	fadd.x	(a0)+,fp0		; mid-instruction vec 55: A0 stays d_denx+12
	rts

_fpu_060_unimp11:
	fmove.l	#0,fpcr
	fmove.l	#1,fp0
	fmove.l	#0,fpsr
	lea	d_none,a0
	fsin.x	(a0)+,fp0		; unimp vec 11: A0 rolled back to d_none
	rts

_fpu_060_pre50:
	fmove.l	#0,fpsr
	fmove.l	#$0400,fpcr		; DZ enabled
	fmove.l	#1,fp1
	fdiv.l	#0,fp1			; pending DZ
	lea	d_none,a0
	fmove.x	(a0)+,fp0		; pre-instruction vec 50: A0 rolled back to d_none
	rts

; ---------------------------------------------------------------- jit_fpcr_guard
; Vector 49 (INEX2) handler during jit_fpcr_guard: FSAVE clears pending INEX2
; without disturbing FP0-FP7/FPCR/FPSR, then RTE resumes.
_fpu_guard_v49:
	move.l	a0,-(sp)
	lea	fbuf1_end,a0
	fsave	-(a0)
	move.l	(sp)+,a0
	addq.l	#1,_fpu_guard_inex_cnt
	rte

; 28-byte output at (a0): FP0 (1/3), FP1 (sqrt(2)), FPSR
GUARD_CALC_BODY macro
	fmove.l	#0,fpsr
	fmove.l	#1,fp0
	fdiv.l	#3,fp0
	fmove.l	#2,fp1
	fsqrt.x	fp1,fp1
	fmove.l	fpsr,24(a0)
	fmovem.x fp0,(a0)
	fmovem.x fp1,12(a0)
	endm

_fpu_guard_calc:
	GUARD_CALC_BODY
	rts

gcopy_0: GUARD_CALC_BODY
	rts
gcopy_1: GUARD_CALC_BODY
	rts
gcopy_2: GUARD_CALC_BODY
	rts
gcopy_3: GUARD_CALC_BODY
	rts
gcopy_4: GUARD_CALC_BODY
	rts

_fpu_guard_bra_target:
	GUARD_CALC_BODY
	rts

_fpu_guard_bra_src:
	fmove.l	d0,fpcr
_fpu_guard_bra_jump:
	bra.w	_fpu_guard_bra_target

; FPU-only DBRA self-loop: x = x / 6 + 1 (30 iters -> 6/5, distinct in X/S/SZ/D)
; 16-byte output at (a0): FP2 (12B), FPSR (4B)
_fpu_guard_loop:
	fmove.l	#0,fpsr
	fmove.l	#1,fp2
	fmove.l	#6,fp3
	fmove.l	#1,fp4
	move.w	#29,d1
.glp:	fdiv.x	fp3,fp2
	fadd.x	fp4,fp2
	dbra	d1,.glp
	fmove.l	fpsr,12(a0)
	fmovem.x fp2,(a0)
	rts

; Mid-block null FRESTORE (A1) inside a $0040-entered block: resets FPCR to 0,
; so 1/3 immediately after must be extended precision, not single.
; 20-byte output at (a0): FP0 (12B), FPCR (4B), FPSR (4B)
g_null_sub:
	frestore (a1)
	fmove.l	#0,fpsr
	fmove.l	#1,fp0
	fdiv.l	#3,fp0
	fmove.l	fpsr,16(a0)
	fmovem.x fp0,(a0)
	fmove.l	fpcr,12(a0)
	rts

; void fpu_guard_call(ULONG fpcr_val, void (*fn)(void), ULONG *out)
_fpu_guard_call:
	movem.l	a2-a3,-(sp)
	move.l	12(sp),d0
	move.l	16(sp),a3
	move.l	20(sp),a0
	fmove.l	d0,fpcr
	jsr	(a3)
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	movem.l	(sp)+,a2-a3
	rts

; void fpu_guard_call_bra(ULONG d0_fpcr, void (*fn)(void), ULONG *out)
_fpu_guard_call_bra:
	movem.l	a2-a3,-(sp)
	move.l	12(sp),d0
	move.l	16(sp),a3
	move.l	20(sp),a0
	fmove.l	#0,fpcr
	jsr	(a3)
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	movem.l	(sp)+,a2-a3
	rts

; void fpu_guard_call_null(ULONG *out)
_fpu_guard_call_null:
	movem.l	a2-a3,-(sp)
	move.l	12(sp),a0
	lea	nullframe,a1
	lea	g_null_sub(pc),a3
	fmove.l	#$0040,fpcr
	jsr	(a3)
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	movem.l	(sp)+,a2-a3
	rts

; void fpu_guard_inline(ULONG *out): 6 inline FPCR switches x 28 bytes = 168 bytes
_fpu_guard_inline:
	move.l	4(sp),a0
	fmove.l	#$0040,fpcr
	GUARD_CALC_BODY
	lea	28(a0),a0
	fmove.l	#$0050,fpcr
	GUARD_CALC_BODY
	lea	28(a0),a0
	fmove.l	#$0080,fpcr
	GUARD_CALC_BODY
	lea	28(a0),a0
	fmove.l	#$1000,fpcr
	GUARD_CALC_BODY
	lea	28(a0),a0
	fmove.l	#$0200,fpcr
	GUARD_CALC_BODY
	lea	28(a0),a0
	fmove.l	#$0000,fpcr
	GUARD_CALC_BODY
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	rts

; ---------------------------------------------------------------- fpu_ea_modes
; void fpu_ea_modes_run(ULONG out[25])
_fpu_ea_modes_run:
	movem.l	d2-d4/a2-a3,-(sp)
	move.l	24(sp),a1		; out
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr

	; 1. -(A7) / (A7)+ with .B must adjust A7 by 2, not 1
	; Save SP in a3 so even a buggy emulator that steps SP by 1 returns cleanly.
	move.l	sp,a3
	fmove.l	#42,fp0
	move.l	sp,d2
	fmove.b	fp0,-(sp)
	move.l	d2,d3
	sub.l	sp,d3
	move.l	d3,(a1)+		; out[0]: push delta (2)
	moveq	#0,d3
	move.b	(sp),d3
	move.l	d3,(a1)+		; out[1]: pushed byte (42)
	move.l	sp,d2
	fmove.b	(sp)+,fp1
	move.l	sp,d3
	sub.l	d2,d3
	move.l	a3,sp
	move.l	d3,(a1)+		; out[2]: pop delta (2)
	fmove.l	fp1,(a1)+		; out[3]: popped value (42)

	; 2. (A2)+ / -(A2) step sizes across .B .W .L .S .D .X
	; Poison ea_scratch on every call so a dropped store is caught even hot.
	move.l	#$55555555,d4
	lea	ea_scratch,a2
	move.l	d4,(a2)+
	move.l	d4,(a2)+
	move.l	d4,(a2)+
	move.l	d4,(a2)+
	; .B (+1 / -1)
	lea	ea_src_b,a2
	move.l	a2,d2
	fmove.b	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.b	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[4]: $00010001
	fmove.l	fp0,d4
	lsl.l	#8,d4
	move.b	(a2),d4
	move.l	d4,(a1)+		; out[5]: (7<<8)|7

	; .W (+2 / -2)
	lea	ea_src_w,a2
	move.l	a2,d2
	fmove.w	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.w	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[6]: $00020002
	move.w	(a2),d4
	ext.l	d4
	move.l	d4,(a1)+		; out[7]: -1234

	; .L (+4 / -4)
	lea	ea_src_l,a2
	move.l	a2,d2
	fmove.l	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.l	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[8]: $00040004
	move.l	(a2),(a1)+		; out[9]: 123456

	; .S (+4 / -4)
	lea	ea_src_s,a2
	move.l	a2,d2
	fmove.s	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.s	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[10]: $00040004
	move.l	(a2),(a1)+		; out[11]: $3fc00000 (1.5f)

	; .D (+8 / -8)
	lea	ea_src_d,a2
	move.l	a2,d2
	fmove.d	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.d	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[12]: $00080008
	move.l	(a2),(a1)+		; out[13]: $c00a0000 (-3.25)
	move.l	4(a2),(a1)+		; out[14]: $00000000

	; .X (+12 / -12)
	lea	ea_src_x,a2
	move.l	a2,d2
	fmove.x	(a2)+,fp0
	sub.l	d2,a2
	move.l	a2,d3
	swap	d3
	lea	ea_scratch+16,a2
	move.l	a2,d2
	fmove.x	fp0,-(a2)
	sub.l	a2,d2
	move.w	d2,d3
	move.l	d3,(a1)+		; out[15]: $000c000c
	move.l	(a2),d4
	and.l	#$ffff0000,d4
	move.l	d4,(a1)+		; out[16]: $3fff0000 (1.5x)
	move.l	4(a2),(a1)+		; out[17]: $c0000000
	move.l	8(a2),(a1)+		; out[18]: $00000000

	; 3. d16(An) +/-, d8(An,Xn) +/-, d16(PC), #imm.B
	lea	ea_disp_mid,a2
	fmove.l	16(a2),fp0
	fmove.l	fp0,(a1)+		; out[19]: 111
	fmove.l	-16(a2),fp0
	fmove.l	fp0,(a1)+		; out[20]: -222
	moveq	#8,d2
	fmove.l	4(a2,d2.l),fp0
	fmove.l	fp0,(a1)+		; out[21]: 333
	moveq	#-4,d2
	fmove.l	-8(a2,d2.w),fp0
	fmove.l	fp0,(a1)+		; out[22]: -444
	fmove.l	ea_pc_val(pc),fp0
	fmove.l	fp0,(a1)+		; out[23]: 555
	fmove.b	#-5,fp0
	fmove.l	fp0,(a1)+		; out[24]: -5

	fmove.l	#0,fpsr
	movem.l	(sp)+,d2-d4/a2-a3
	rts
ea_pc_val:	dc.l	555

; Illegal FMOVE.X FP0,#imm (run under amt_try): vector 11 on all FPUs
_fpu_ea_illegal_imm:
	fmove.l	#0,fpcr
	fmove.l	#1,fp0
_fpu_ea_illegal_imm_insn:
	dc.w	$f23c,$6800,$3fff,0,$8000,0,0,0
	rts

; ---------------------------------------------------------------- fnop_fpiar
_fpu_fnop_fpiar_quiet:
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	fmove.l	#$00c0ffee,fpiar
	fnop
	fmove.l	fpiar,d0
	rts

_fpu_fnop_fpiar_pend:
	fmove.l	#0,fpsr
	fmove.l	#$0400,fpcr
	fmove.l	#1,fp1
_fpu_fnop_fpiar_div:
	fdiv.l	#0,fp1
_fpu_fnop_fpiar_fnop:
	fnop
	rts

_fpu_fbcc_fpiar_quiet:
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	fmove.l	#$00c0ffee,fpiar
_fpu_fbcc_fpiar_qinsn:
	dc.w	$f281,2			; fbeq.w *+4 (not taken, Z=0)
	nop
	fmove.l	fpiar,d0
	rts

_fpu_fbcc_fpiar_pend:
	fmove.l	#0,fpsr
	fmove.l	#$0400,fpcr
	fmove.l	#1,fp1
_fpu_fbcc_fpiar_pdiv:
	fdiv.l	#0,fp1
_fpu_fbcc_fpiar_pinsn:
	dc.w	$f281,2			; fbeq.w *+4
	nop
	rts

	section	.data,data
	cnop	0,4
nullframe:	dc.l	0,0,0
zero12:		dc.l	0,0,0
_fpu_bad_frame:	dc.l	$5a5a5a5a,0,0,0
		ds.b	256
_fpu_bad_oldv14: dc.l	0
_fpu_bad_a0:	dc.l	0
_fpu_pred_fpsr:	dc.l	0
_fpu_trap_idx:	dc.l	0
_fpu_exc_idx:	dc.l	0
_fpu_const_buf:	dc.l	$40000000		; 2.0 (single)
_fpu_ea_order_icr: dc.b	0,0,0,0
_fpu_ea_order_cnt: dc.l	0
_fpu_060_oldvec: dc.l	0
_fpu_060_trap_a0: dc.l	0
_fpu_guard_inex_cnt: dc.l 0
_fpu_guard_copies:
		dc.l	gcopy_0, gcopy_1, gcopy_2, gcopy_3, gcopy_4

ea_src_b:	dc.b	7,0
ea_src_w:	dc.w	-1234
ea_src_l:	dc.l	123456
ea_src_s:	dc.l	$3fc00000		; 1.5f
ea_src_d:	dc.l	$c00a0000,$00000000	; -3.25
ea_src_x:	dc.l	$3fff0000,$c0000000,0	; 1.5x
ea_disp_base:	dc.l	-222,-444,0,0
ea_disp_mid:	dc.l	0,0,0,333,111

; data for the trap entries
_fpu_d_none:
d_none:		dc.l	$3fff0000,$80000000,0		; 1.0 extended
d_packed:	dc.l	$00000001,0,0			; packed 1.0
		ds.b	16
_fpu_d_denx:
d_denx:		dc.l	$00000000,0,1			; extended denormal
d_dens:		dc.l	$00000001			; single denormal
d_unnx:		dc.l	$3fff0000,$40000000,0		; unnormal 0.5
d_scratch:	ds.b	32

M881	equ	1
M882	equ	2
M040	equ	4
M060	equ	8
M6888X	equ	3
M4060	equ	12

_fpu_n_trap:	dc.l	(_fpu_trap_tab_end-_fpu_trap_tab)/20
_fpu_trap_tab:
	TENT	fsin,11,M4060,d_none
	TENT	fcos,11,M4060,d_none
	TENT	ftan,11,M4060,d_none
	TENT	fasin,11,M4060,d_none
	TENT	facos,11,M4060,d_none
	TENT	fatan,11,M4060,d_none
	TENT	fsinh,11,M4060,d_none
	TENT	fcosh,11,M4060,d_none
	TENT	ftanh,11,M4060,d_none
	TENT	fatanh,11,M4060,d_none
	TENT	fetox,11,M4060,d_none
	TENT	fetoxm1,11,M4060,d_none
	TENT	ftwotox,11,M4060,d_none
	TENT	ftentox,11,M4060,d_none
	TENT	flogn,11,M4060,d_none
	TENT	flognp1,11,M4060,d_none
	TENT	flog2,11,M4060,d_none
	TENT	flog10,11,M4060,d_none
	TENT	fsincos,11,M4060,d_none
	TENT	fgetexp,11,M4060,d_none
	TENT	fgetman,11,M4060,d_none
	TENT	fscale,11,M4060,d_none
	TENT	fmod,11,M4060,d_none
	TENT	frem,11,M4060,d_none
	TENT	fint,11,M040,d_none
	TENT	fintrz,11,M040,d_none
	TENT	fmovecr,11,M4060,d_none
	TENT	fsin_mem,11,M4060,d_none
	TENT	fscc,11,M060,d_none
	TENT	fdbcc,11,M060,d_none
	TENT	ftrapcc,11,M060,d_none
	TENT	fmove_imm_x,60,M060,d_none
	TENT	fmovem_l_imm,60,M060,d_none
	TENT	packed_in,55,M4060,d_packed
	TENT	packed_out,55,M4060,d_scratch
	TENT	denorm_x,55,M4060,d_denx
	TENT	denorm_s,55,M4060,d_dens
	TENT	unnorm_x,55,M4060,d_unnx
	TENT	fsadd,11,M6888X,d_none
	TENT	fdmul,11,M6888X,d_none
	TENT	fssqrt,11,M6888X,d_none
_fpu_trap_tab_end:

; exception operands: src X, dst X, then a memory operand
e_ovfl:		dc.l	$40000000,$80000000,0, $7ffe0000,$ffffffff,$ffffffff	; max * 2
e_unfl:		dc.l	$00010000,$80000000,0, $00010000,$80000000,0		; tiny * tiny
e_dz:		dc.l	$00000000,0,0, $3fff0000,$80000000,0			; 1 / 0
e_operr:	dc.l	$bfff0000,$80000000,0, $3fff0000,$80000000,0		; sqrt(-1)
e_inex2:	dc.l	$40000000,$c0000000,0, $3fff0000,$80000000,0		; 1 / 3
e_snan:		dc.l	$7fff0000,$a0000000,0, $3fff0000,$80000000,0		; SNaN + 1
e_bsun:		dc.l	$3fff0000,$80000000,0, $3fff0000,$80000000,0
e_inex1:	dc.l	$3fff0000,$80000000,0, $3fff0000,$80000000,0
		dc.l	$40010001,0,0						; packed 1E-1
e_operr_int:	dc.l	$3fff0000,$80000000,0, $7fff0000,0,0			; (long) +inf
e_operr_int_mem: dc.l	$3fff0000,$80000000,0, $7fff0000,0,0, 0			; (long) +inf -> (a0)

_fpu_n_exc:	dc.l	(_fpu_exc_tab_end-_fpu_exc_tab)/24
_fpu_exc_tab:
	XENT	ovfl,53,$1000,$1000,15,e_ovfl
	XENT	unfl,51,$0800,$0800,15,e_unfl
	XENT	dz,50,$0400,$0400,15,e_dz
	XENT	operr,52,$2000,$2000,15,e_operr
	XENT	inex2,49,$0200,$0200,15,e_inex2
	XENT	snan,54,$4000,$4000,15,e_snan
	XENT	bsun,48,$8000,$8000,15,e_bsun
	XENT	inex1,49,$0100,$0100,3,e_inex1
	XENT	operr_int,52,$2000,$2000,$8003,e_operr_int	; EXC_MID_6888X: move-out uses format 9
	XENT	operr_int_mem,52,$2000,$2000,$c003,e_operr_int_mem ; EXC_MID_6888X|EXC_MEM_EA
	XENT	ovfl_dis,53,$0000,$1000,12,e_ovfl
	XENT	unfl_dis,51,$0000,$0800,12,e_unfl
_fpu_exc_tab_end:

tn_fsin:	dc.b	"unimp_fsin",0
tn_fcos:	dc.b	"unimp_fcos",0
tn_ftan:	dc.b	"unimp_ftan",0
tn_fasin:	dc.b	"unimp_fasin",0
tn_facos:	dc.b	"unimp_facos",0
tn_fatan:	dc.b	"unimp_fatan",0
tn_fsinh:	dc.b	"unimp_fsinh",0
tn_fcosh:	dc.b	"unimp_fcosh",0
tn_ftanh:	dc.b	"unimp_ftanh",0
tn_fatanh:	dc.b	"unimp_fatanh",0
tn_fetox:	dc.b	"unimp_fetox",0
tn_fetoxm1:	dc.b	"unimp_fetoxm1",0
tn_ftwotox:	dc.b	"unimp_ftwotox",0
tn_ftentox:	dc.b	"unimp_ftentox",0
tn_flogn:	dc.b	"unimp_flogn",0
tn_flognp1:	dc.b	"unimp_flognp1",0
tn_flog2:	dc.b	"unimp_flog2",0
tn_flog10:	dc.b	"unimp_flog10",0
tn_fsincos:	dc.b	"unimp_fsincos",0
tn_fgetexp:	dc.b	"unimp_fgetexp",0
tn_fgetman:	dc.b	"unimp_fgetman",0
tn_fscale:	dc.b	"unimp_fscale",0
tn_fmod:	dc.b	"unimp_fmod",0
tn_frem:	dc.b	"unimp_frem",0
tn_fint:	dc.b	"unimp_fint",0
tn_fintrz:	dc.b	"unimp_fintrz",0
tn_fmovecr:	dc.b	"unimp_fmovecr",0
tn_fsin_mem:	dc.b	"unimp_fsin_mem",0
tn_fscc:	dc.b	"unimp_fscc_060",0
tn_fdbcc:	dc.b	"unimp_fdbcc_060",0
tn_ftrapcc:	dc.b	"unimp_ftrapcc_060",0
tn_fmovem_dyn:	dc.b	"effadd_fmovem_dynamic_060",0
tn_fmove_imm_x:	dc.b	"effadd_fmove_imm_x_060",0
tn_fmovem_l_imm: dc.b	"effadd_fmovem_l_imm_060",0
tn_packed_in:	dc.b	"unsupp_packed_in",0
tn_packed_out:	dc.b	"unsupp_packed_out",0
tn_denorm_x:	dc.b	"unsupp_denormal_x",0
tn_denorm_s:	dc.b	"unsupp_denormal_s",0
tn_unnorm_x:	dc.b	"unsupp_unnormal_x",0
tn_fsadd:	dc.b	"fline_fsadd_6888x",0
tn_fdmul:	dc.b	"fline_fdmul_6888x",0
tn_fssqrt:	dc.b	"fline_fssqrt_6888x",0
xn_ovfl:	dc.b	"exc_ovfl",0
xn_unfl:	dc.b	"exc_unfl",0
xn_dz:		dc.b	"exc_dz",0
xn_operr:	dc.b	"exc_operr",0
xn_inex2:	dc.b	"exc_inex2",0
xn_snan:	dc.b	"exc_snan",0
xn_bsun:	dc.b	"exc_bsun",0
xn_inex1:	dc.b	"exc_inex1",0
xn_operr_int:	dc.b	"exc_operr_int",0
xn_operr_int_mem: dc.b	"exc_operr_int_mem",0
xn_ovfl_dis:	dc.b	"exc_ovfl_disabled_4060",0
xn_unfl_dis:	dc.b	"exc_unfl_disabled_4060",0

	section	.bss,bss
	cnop	0,4
fbuf1:		ds.b	256
fbuf1_end:
fbuf2:		ds.b	256
ea_scratch:	ds.b	32
_fpu_dyn_buf:	ds.b	320
