; dmacontention: cache maintenance (supervisor; called only on the family named)
;   void dc_cacr_or(ULONG bits)   68020/030: CACR |= bits (CI = $8, CD = $800)
;   void dc_cpusha(ULONG is060)   68040/060: push and invalidate both caches
;   ULONG dc_caches_off_040(ULONG is060)
;                                 68040/060: atomically push, invalidate and disable caches; returns old CACR
;   void dc_caches_restore_040(ULONG cacr0, ULONG is060)
;                                 68040/060: atomically invalidate and restore CACR
;   ULONG dc_cacr_get(void), void dc_cacr_set(ULONG)   MOVEC CACR (020/030)
	machine	68040
	opt	o-
	xdef	_dc_cacr_or
	xdef	_dc_cpusha
	xdef	_dc_caches_off_040
	xdef	_dc_caches_restore_040
	xdef	_dc_cacr_get
	xdef	_dc_cacr_set
	section	.text,code
_dc_cacr_or:
	move.l	4(sp),d0
	movec	cacr,d1
	or.l	d0,d1
	movec	d1,cacr
	rts
_dc_cpusha:
	move.l	4(sp),d0		; is060
	tst.l	d0
	beq.s	.cp040
	move.w	sr,d1
	move.w	#$2700,sr		; no ISR may dirty D-cache between cpusha and cinva
	nop
	cpusha	bc
	nop
	cinva	bc			; drop clean lines even when 68060 CACR.DPI=1
	nop
	movec	cacr,d0
	or.l	#$00400000,d0		; CABC (bit 22): clear 68060 branch cache
	movec	d0,cacr
	nop
	move.w	d1,sr
	rts
.cp040:
	nop
	cpusha	bc
	nop
	rts
_dc_caches_off_040:
	move.l	d2,-(sp)
	move.l	8(sp),a0		; is060 (offset 8 past saved d2 and return PC)
	move.w	sr,d2
	move.w	#$2700,sr		; no ISR may dirty D-cache between cpusha and movec
	movec	cacr,d0			; original CACR -> return value
	move.l	d0,d1
	and.l	#$7fff7fff,d1		; clear DE (bit 31) and IE (bit 15)
	cmpa.w	#0,a0			; 68060?
	beq.s	.off040
	and.l	#$ff7fffff,d1		; clear EBC (bit 23)
	or.l	#$00400000,d1		; CABC (bit 22): clear branch cache
	nop
	cpusha	bc			; flush all dirty lines (incl. saved d2 & return PC)
	nop
	cinva	bc			; drop clean lines even when CACR.DPI=1
	nop
	movec	d1,cacr			; disable caches with zero memory writes after push
	nop
	bra.s	.offdone
.off040:
	nop
	cpusha	bc			; flush and invalidate both caches
	nop
	movec	d1,cacr			; disable caches with zero memory writes after push
	nop
.offdone:
	move.w	d2,sr
	move.l	(sp)+,d2
	rts
_dc_caches_restore_040:
	move.l	4(sp),d0		; cacr0 (read before touching CACR)
	move.l	8(sp),d1		; is060
	tst.l	d1
	beq.s	.res040
	btst	#23,d0			; EBC set in cacr0?
	beq.s	.res040
	or.l	#$00400000,d0		; CABC (bit 22): clear stale branch cache entries
.res040:
	move.w	sr,d1
	move.w	#$2700,sr		; no ISR between cinva and movec
	nop
	cinva	bc			; drop stale lines before re-enabling caches
	nop
	movec	d0,cacr
	nop
	move.w	d1,sr
	rts
_dc_cacr_get:
	movec	cacr,d0
	rts
_dc_cacr_set:
	move.l	4(sp),d0
	movec	d0,cacr
	rts
