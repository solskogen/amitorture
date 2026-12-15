; cetiming: instruction cache flush after the loops are copied to chip RAM
; (supervisor; each is called only on the family named)
;   void cet_cacr_or(ULONG bits)   68020/030: CACR |= bits (CI = $8)
;   void cet_cpusha(ULONG is060)   68040/060: push and invalidate both caches
;                                  (68060: also CINVA BC for DPI=1 and CACR.CABC)
	machine	68040
	opt	o-
	xdef	_cet_cacr_or
	xdef	_cet_cpusha
	section	.text,code
_cet_cacr_or:
	move.l	4(sp),d0
	movec	cacr,d1
	or.l	d0,d1
	movec	d1,cacr
	rts
_cet_cpusha:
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
