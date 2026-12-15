; memory: 68040/68060 helpers (called only on those CPUs).
;   void mem_move16(ULONG src, ULONG dst, ULONG lines)
;        MOVE16 (a0)+,(a1)+ lines times; the final a0/a1 go to mem_m16_a0/a1
;   void mem_cpusha_dc(ULONG is060)  push and invalidate the data cache
;                                    (68060: also CINVA DC for CACR.DPI=1)
;   void mem_cinvl_dc(ULONG a)    invalidate (no push) the data cache line of a
	machine	68040
	opt	o-
	xdef	_mem_move16
	xdef	_mem_cpusha_dc
	xdef	_mem_cinvl_dc
	xdef	_mem_m16_a0
	xdef	_mem_m16_a1
	section	.text,code
_mem_move16:
	move.l	4(sp),a0
	move.l	8(sp),a1
	move.l	12(sp),d0
	subq.l	#1,d0
.l:	move16	(a0)+,(a1)+
	dbf	d0,.l
	move.l	a0,_mem_m16_a0
	move.l	a1,_mem_m16_a1
	rts
_mem_cpusha_dc:
	move.l	4(sp),d0		; is060
	tst.l	d0
	beq.s	.cp040
	move.w	sr,d1
	move.w	#$2700,sr		; no ISR may dirty D-cache between cpusha and cinva
	nop
	cpusha	dc
	nop
	cinva	dc			; drop clean lines even when 68060 CACR.DPI=1
	nop
	move.w	d1,sr
	rts
.cp040:
	nop
	cpusha	dc
	nop
	rts
_mem_cinvl_dc:
	move.l	4(sp),a0
	nop
	cinvl	dc,(a0)
	nop
	rts
	section	.bss,bss
_mem_m16_a0:	ds.l	1
_mem_m16_a1:	ds.l	1
