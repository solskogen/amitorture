# fpu (module 9): case ids

The module runs in the BARE phase with AMT_MF_NEEDS_FPU. With no FPU (68LC040, 68EC040, 68LC060, or an 020/030 without a 6888x) the runtime reports a single `module` skip. On a 68060 whose PCR.DFP bit is set, the module clears the bit for the run and restores it afterwards.

## Sources

- **6888x:** MC68881/MC68882 User's Manual (2nd ed.). Chapters 2-4 cover data formats, rounding and the FPSR/FPCR. Chapter 6 covers exceptions and FSAVE/FRESTORE.
- **68040:** MC68040 User's Manual, section 9 (FPU, unimplemented instructions and data types, FSAVE frames).
- **68060:** MC68060 User's Manual, section 6 (FPU, unimplemented instructions and effective addresses, FSAVE frames).
- **Encodings:** M68000 Family Programmer's Reference Manual (FMOVEM masks, the conditional predicates).

## Where the expected values come from

Expected values are computed on the host by `tools/gen_fpu.py`, using exact integer and Fraction arithmetic (decimal for transcendentals) and never the host's double. The generator writes `disk/modules/fpu_gen.s`.

`arith_fsglmul` truncates both input mantissas to 24 bits before multiplication, then rounds the product to single precision with the extended exponent range (M68000 Family PRM, FSGLMUL). The input truncation is independent of FPCR rounding mode and precision. Vectors with `1 + 2^-24` in either or both operands, including a negative operand, distinguish truncation from multiplying the full mantissas in all rounding modes and FPCR precisions. FSGLDIV retains its separate division rule.

## How a table case runs

Each `conv_*`, `arith_*`, `trans_*`, `fcmp_*` and `ftst_*` case is a table of vectors. Each vector runs these steps:

1. Load FP1 (src) and FP0 (dst) raw with FMOVEM, and set FP2 to +0.
2. Set the FPCR (mode and precision) and clear the FPSR.
3. Execute one instruction.
4. Compare FP0 (or the memory written), FP2, and the FPSR (CC, quotient, EXC, AEXC) with the generated values. Each vector has a mask for bits the manuals leave open.

After that, `amt_hot_checked()` executes the whole table for iterations 0 through `amt_hot_reps()`. Every supported vector is checked with the same independent expectations, FPSR/result masks and ULP tolerance used by the cold pass. Architecturally allowed NaN-sign/FPSR or tolerance variants need not be bit-identical between passes; consistently wrong hot results cannot become a baseline. Failures retain the actual failing vector and output.

## Reading a failure

A failing record gives:

- in `in`/`expect`/`got`: the first bad vector (operation, FPCR, src, dst, expected and actual result and FPSR);
- in `ctx`: the number of bad vectors, and up to 5 more in `ctx.more`.

Extended values are printed as `sign+exp|pad . mant_hi . mant_lo`.

## What the masks leave unchecked

The masks deliberately leave these unchecked:

- whether tininess is detected before or after rounding (exact tiny results don't check UNFL);
- INEX2 together with OVFL;
- N on a compare of two zeros;
- the sign of FABS/FNEG of a NaN;
- the integer stored on an integer-conversion overflow (OPERR is checked);
- the j bit of a NaN converted from S/D;
- the quotient sign when the quotient is 0 because of a ±0 dividend or an infinite divisor;
- INEX2 on log(1)=+0 and acos(1)=+0;
- INEX2 for transcendentals within the ulp tolerance.

FSUB of opposite infinities (dst - src = dst, an infinity of dst's sign) is checked strictly on every FPU, the 6888x included: the manual result is fully defined. (It used to be relaxed on the 6888x because Amiberry's softfloat models a quirk, `faddsub_swap_inf`, that returns the source infinity; that was a mask based on emulator behaviour, against CONTRACT section 10 rule 1. If hardware evidence for the quirk turns up, cite it here before relaxing again.)

## 040/060 restrictions

The parameter-block flag `AMT_F_FPUCOMPAT` explicitly declares that the host
emulates hardware-unimplemented FPU operations (`fpu_no_unimplemented=false`).
Only `unimp_*`, `unsupp_*`, `effadd_*`, the 6888x `fline_*` trap cases and
040/060 **disabled** overflow/underflow trap expectations are untestable under
that policy, with an explicit reason. They are not passes; strict FPU-policy
lanes must execute those expectations, including a strict 6888x lane for the
040-only opmodes. All enabled arithmetic exceptions and numeric/status checks
remain active. On a compatibility-mode 060 the predicate families and dynamic
FMOVEM computed results are checked, rather than expecting unimplemented traps.
Standalone media with flags zero retain real-hardware expectations. Policy is
never inferred from whether an instruction happens to trap.

With no FPSP, the 68040/68060 trap on these, so the tables give such vectors to the 6888x only and separate trap cases test the 040/060:

- denormal, unnormal and packed operands;
- results that overflow or underflow, since OVFL/UNFL are nonmaskable without the FPSP;
- out-of-range integer conversions.

| case | intent / rule (manual reference) | a failure usually means |
|---|---|---|
| frestore_null_nan | FRESTORE of a null frame resets the FPU: FPCR=FPSR=FPIAR=0, FP0-FP7=NaN $7FFF FFFFFFFF FFFFFFFF (6888x UM 6.4 FRESTORE; 040 UM 9; 060 UM 6) | the reset loads the wrong NaN. In Amiberry native mode this is the known Inf/NaN conversion bug (no PR #2594) |
| fsave_null_frame | FSAVE after a null FRESTORE: 6888x/040 one long with version $00; 060 12 bytes with format byte (byte 2) $00 | wrong FSAVE frame model |
| fsave_idle_frame | idle frame (an FNOP before the FSAVE makes sure a 68882 is not still executing, which would save a busy frame): 68881 size $18 (28 bytes), 68882 $38 (60 bytes), version nonzero; 040 $41000000 (or $40) in 4 bytes; 060 12 bytes with byte 2 = $60 | wrong frame size or version for the emulated FPU |
| fsave_frestore_roundtrip | FSAVE idle / FRESTORE / FSAVE gives the same header and keeps FPCR, FPSR, FPIAR and FP3 (FP3 = FDIV 1/3 in RM: $3FFD AAAAAAAA AAAAAAAA) | FRESTORE of an idle frame corrupts state, or FDIV is not extended precision |
| frestore_bad_frame | FRESTORE (A0)+ of an invalid frame takes a format error, vector 14, format $0 frame, and leaves A0 unchanged (not postincremented): tests both an invalid version/format ($5A5A5A5A) and a valid version with invalid size ($vv010000 on 6888x/040; $00000100 on 060) (020 UM coprocessor interface; 040 UM 9; 060 UM 6) | wrong vector or frame format, invalid size accepted, A0 postincremented on trap, or next fetch corrupted |
| ctl_reg_bits | after writing all ones: FPCR $0000FFF0 ($0000FFFF also accepted on the 040), FPSR $0FFFFFF8, FPIAR $FFFFFFFF | wrong register widths or masks |
| conv_in_b / _w / _l | FMOVE.B/W/L to FP0: exact sign extension; .L rounded to S/D precision in all 4 modes, with INEX2 | integer conversion or FPCR precision ignored |
| conv_in_s / _d | FMOVE.S/D in: normals, max, min normal, ±0, ±inf, QNaN, SNaN (SNAN set, quieted, j don't care); denormals exact (6888x); 0.1 double rounded to S | special values or rounding of S/D input wrong |
| conv_in_x | FMOVE.X in: ±0, ±inf (both j=0 and j=1), NaNs, max, SNaN (quieted, SNAN); rounding to S/D precision; unnormal normalized, pseudo-denormal ($0000 80000000 0) kept as 2^-16383, pseudo-zero ($4000 0 0) normalized to +0, and denormal kept (6888x) | X input treated as a host double, or Inf/NaN/unnormal/pseudo-denormal/pseudo-zero conversion broken |
| conv_in_p | FMOVE.P in (6888x): 1, -12.5, 0.25, 1E10, ±0, +inf; 1E-1 sets INEX1 (within 1 ulp) | packed decoder wrong |
| conv_out_b / _w / _l | FMOVE to integer in RN/RZ/RM/RP (ties to even), INEX2; extremes; rounding-boundary overflow inputs (127.5, -128.5, 32767.5, -32768.5, 2147483647.5, -2147483648.5: hi+0.5 overflows in RN/RP and stays in range in RZ/RM; lo-0.5 stays in range in RN/RZ/RP and overflows in RM); OPERR on overflow, inf or NaN (6888x); CC unchanged | integer rounding mode ignored, rounding-boundary overflow mishandled, or exception bits wrong |
| conv_out_s / _d | FMOVE.S/D out: rounding ties in all modes, single-vs-double rounding (1+2^-24+2^-60 -> $3F800001 in RN), subnormal just above a tie ($3F6B/$3BCE A0000000 00000001 -> 3 in RN), overflow-by-rounding and subnormal-to-min-normal boundaries, overflow to inf/max per mode (OVFL), underflow to denormal or 0 (UNFL, 6888x), specials, SNaN out (SNAN, quiet NaN stored); CC unchanged | destination rounding, double rounding, sticky bit, or range handling wrong |
| conv_out_x | FMOVE.X out is never rounded to the FPCR precision; specials bit-exact; SNaN out quieted with SNAN | extended stored through a double, or Inf/NaN broken |
| conv_out_p | FMOVE.P out with static k=1/3/5/17 (6888x), all modes for inexact values | packed encoder or k-factor wrong |
| inf_roundtrip | FMOVE.X in of ±inf, ±QNaN and default NaNs, then FMOVE.X out: every bit preserved; CC from the load, EXC cleared by the store | the native-mode Inf/NaN bug (needs PR #2594) |
| special_x_inout | the same with ±0, ±max, small normals, SNaN (quieted), denormals and an unnormal (6888x) | special-value conversion |
| fcmp_classes | FCMP over {±0, ±1, 2, ±inf, NaN}²: Z for equal (including equal infinities), N for dst<src and -inf=-inf, NAN unordered, SNAN on an SNaN; the register is unchanged | broken compare of infinities or NaNs |
| ftst_classes | FTST CC for every class (N Z I NAN) | CC computation |
| arith_fadd / fsub / fmul / fdiv | special operand matrix (±0, ±inf, QNaN, SNaN, 1, -3); NaN propagation (dst first); OPERR default NaN; DZ; exact X/S/D ties; single-vs-double rounding FADD (1+(2^-24+2^-70) in FPCR=$0040 -> 1+2^-23); distant sticky-bit ties (1+(2^-64+2^-127) and 1-(2^-65+2^-128)); near-Emin cancellation to exact extended subnormal (6888x); overflow in all modes; deep underflow (6888x); 1/3, 2/3, 1/10 in 4 modes × 3 precisions | rounding, double rounding, sticky bit, precision control or special-value handling wrong (a host double gives 53-bit results) |
| arith_fsqrt | specials, sqrt(-1) OPERR, -0 → -0, correctly rounded sqrt(2), sqrt(3), sqrt(0.5) in all mode/precision combinations, plus 64-bit exact squares t^2 and neighbours t^2 ± 1 at even and odd exponents | sqrt rounding or exact-square INEX2 flag |
| arith_fmove | FMOVE.X FPm,FP0 rounds to the FPCR precision in every mode | precision control ignored |
| arith_fabs / arith_fneg | specials; rounding to the FPCR precision | sign handling, or no rounding |
| arith_fint / arith_fintrz | FINT in 4 modes (ties to even), FINTRZ toward zero, exact 64-bit boundary values around 2^62..2^63 (2^62+0.5, 2^62+1.5, ±(2^63-0.5), 2^62+1, 2^63-1, 2^63+1, 2^63+2, 2^70), specials (6888x and 060; unimplemented on 040) | integer rounding or large-exponent boundary wrong |
| arith_fgetexp / arith_fgetman | exponent/mantissa extraction, ±0 kept, inf OPERR (6888x) | |
| arith_fscale | dst×2^trunc(src), truncation of a fractional scale, overflow per mode, inf scale OPERR (6888x) | |
| arith_fmod / arith_frem | FMOD (quotient truncated, sign of dst) vs FREM (IEEE, round to nearest even); exact 64-bit non-power-of-two dividend (2^63+7)*128; quotient byte = sign + 7 LSBs (FPSR 23-16); x mod inf = x; inf mod y and x mod 0 OPERR (6888x) | quotient byte or remainder rounding wrong; spurious UNFL |
| arith_fsglmul / arith_fsgldiv | result rounded to a single-precision mantissa with the extended exponent range, whatever the FPCR precision; DZ | |
| arith_fsd_variants | 040/060 FSxxx/FDxxx (ADD SUB MUL DIV MOVE SQRT ABS NEG) round to S/D whatever the FPCR precision | |
| trans_fsin … trans_ftanh, trans_fasin, trans_facos, trans_fatanh, trans_fetoxm1, trans_flognp1, trans_fsincos | 6888x transcendentals within 2 ulp of the exact value, for well-conditioned arguments only (relative condition number |x f'(x)/f(x)| <= 3, asserted by the generator; badly conditioned ones such as ftan(-1.5) were replaced). The MC68881/882 UM gives no ulp bound, so 2 ulp is an assumption, not a manual figure: an accurate implementation's argument-reduction error is scaled by the condition number, which is why only small ones are used. Round to nearest at extended precision for every argument; the first argument of each function also in RZ, RM and RP (extended) and at single and double precision (round to nearest): there the result must be rounded to the FPCR precision and the tolerance counts in its ulps (`ulp_dist` -2: not rounded to it). The modes differ by at most 1 ulp, so within the tolerance these vectors do not prove that the mode is honoured; the manuals do not specify directed rounding of transcendentals either. Among the arguments of fasin, facos, fatanh and flognp1 are well-conditioned ones where softfloat's FPSP algorithms (Amiberry/WinUAE softfloat mode) are 3-6 ulp off. A failure reports `ulp_dist`; exact special operands (sin ±0, cos 0 = 1, etox(-inf) = +0, log 0 = -inf with DZ, log(-1) OPERR, sin(inf) OPERR, atan(±inf) = ±pi/2, asin ±0 = ±0, asin(±1) = ±pi/2, acos(1) = +0, acos(-1) = pi, acos 0 = pi/2, asin/acos/atanh outside [-1, 1] OPERR, atanh(±1) = ±inf with DZ, etoxm1(-inf) = -1, lognp1(-1) = -inf with DZ, lognp1(< -1) OPERR) | inaccurate transcendentals (host double: about 2^11 ulp; the FPSP's lognp1/atanh: up to 12 ulp) or wrong special cases; FPCR precision ignored |
| trans_fmovecr | FMOVECR ROM constants (6888x): exact powers of ten (no INEX2), other constants within 1 ulp; pi correctly rounded in all 4 modes and S/D; $3F (10^4096) exact extended rounding in RZ/RM | ROM constant table or rounding wrong |
| pred_fbcc / pred_fscc / pred_fdbcc / pred_ftrapcc | all 32 predicates × all 16 explicit FPSR CC nibbles (`0..15`, with nonzero lower-24 FPSR bits `$00AB1270` preserved): outcome per the model's predicate truth table (6888x gives Z priority over NAN for ordered predicates when Z=1,NAN=1; 040/060 do not); FScc writes exactly $FF or $00 to the low byte of D0 and keeps upper bytes; BSUN+IOP ORed in exactly for predicates $10-$1F with NAN set (BSUN disabled); FTRAPcc traps through vector 7. On the 060 only FBcc runs (the others are unimp_*_060). | predicate table wrong (especially 6888x vs 040/060 Z+NAN), lower FPSR clobbered, BSUN not set, or wrong state after a taken FTRAPcc |
| pred_ccr | FScc D2 and FBcc.W keep the integer CCR (PRM: condition codes not affected): all 32 predicates × all 16 explicit FPSR CC nibbles (with lower-24 bits `$00AB1270`), each run with CCR $15 and with $0A before it and the CCR read by MOVE CCR,Dn right after it (FBcc: on the taken and on the untaken path); once directly, then in the hot loop (every iteration checked). On the 060 FBcc only. | a JIT that keeps the 68k CCR in the host flags and loads the FPU condition codes into them for FScc/FBcc (the block end of an FBcc stored them as the CCR) |
| pred_live_arith | hot-loop test where FBcc/FScc directly follows FADD, FCMP, and FTST in the same compiled block (no FMOVE.L Dn,FPSR in between) across negative, ±0, positive, ±inf, and NaN results, plus FADD immediately followed by signaling FBGT.W; checks predicate outcomes, BSUN/IOP on NaN, FPSR, and integer CCR preservation (FScc skipped on strict 060) | JIT live-FP_RESULT predicate path wrong, BSUN missing on signaling predicates, or CCR clobbered |
| pred_fbcc_long | hot-loop test of 32-bit displacement FBcc.L (both positive forward and negative backward branches) across 11 predicates × all 16 explicit FPSR CC nibbles (with `$00AB1270` preserved and CCR `$15`/`$0A` checked), plus a live backward FBOGT.L countdown loop (10 → 0) | 32-bit FBcc.L displacement sign-extension/target calculation, predicate, BSUN, or CCR broken in interpreter or JIT |
| fmovem_static | FMOVEM.X (An),FP0-7 / FP0-7,(An) keeps +0, -inf, QNaN, SNaN, denormal, unnormal, max, -1.5 bit-exact (cold and hot) | registers stored as host doubles or JIT FMOVEM broken |
| fmovem_predec | FMOVEM.X FP0-7,-(An): FP0 at the lowest address, An -= 96 (cold and hot) | predecrement mask order |
| fmovem_dynamic | dynamic list D0=$A5 store (FP0 FP2 FP5 FP7) and (An)+ load with $5A (cold and hot); on strict 060: vector 60, format 0 | dynamic mask decoding or missing vector-60 trap |
| fpu_ea_modes | hot-loop check of FPU effective addresses: `-(A7)` and `(A7)+` with `.B` adjusting A7 by 2 (not 1), `(An)+`/`-(An)` step sizes across `.B/.W/.L/.S/.D/.X`, `d16(An)` (+/-), `d8(An,Xn)` (+/-), `d16(PC)`, `#imm.B` sign extension, plus illegal `FMOVE.X FP0,#imm` taking vector 11 (format 0, PC = instruction) | JIT or interpreter EA decoding, stack-pointer byte step, or illegal immediate destination wrong |
| const_regs | Dn/An set from constants (MOVEQ, MOVE.L #imm, LEA) right before FPU instructions that use them, in one straight-line block run in the hot loop: FMOVE.L D0,FPCR and D2,FPIAR read back, FMOVE.L FP0,D1 over D1 = 5, FMOVE.S (A1)+ advances A1, FSEQ D3 clears only the low byte | a JIT that keeps constant registers in its own state and calls a helper (or the interpreter handler) that uses the registers in memory: the helper reads the old value, or the constant is stored over the value it wrote (Amiberry's ARM64 JIT with the exact FPU core) |
| jit_fpcr_guard | hot/compiled FPCR mode-switch guards across `$0000`, `$0040`, `$0050`, `$0080`, `$1000` (OVFL enabled), and `$0200` (INEX2 enabled, with vector-49 FSAVE handler): warmed per-FPCR copies below recompilation threshold, direct `BRA` after `FMOVE.L D0,FPCR`, register-called `JSR (A3)` subroutine and FPU-only `DBRA` self-loop (`x = x/6 + 1`) alternating FPCR past recompilation limits, mid-block null `FRESTORE (A1)` inside a `$0040`-entered block resetting to extended precision, and inline `FMOVE.L #fpcr,FPCR` followed by arithmetic | JIT fails to check FPCR on block entry, misses a mode change across direct BRA or null FRESTORE, or stays in fast mode when exceptions are enabled |
| fnop_fpiar | FNOP preserves FPIAR (`$00C0FFEE`) when quiet and preserves FPIAR pointing to the excepting `FDIV.L #0` when a deferred exception fires (all FPUs, cold and hot); on 68060, non-FNOP `FBcc` updates FPIAR to the `FBcc` address when quiet and preserves the excepting `FDIV`'s FPIAR when a deferred exception is pending (M68000PM FNOP; MC68060 UM 6.2.3) | FNOP clobbers FPIAR, or 68060 FBcc updates FPIAR before checking pending exceptions |
| exc_ea_read_order | CIA-B ICR (`$BFDD00`, clear-on-read) operand read ordering with CIA-B cleanly saved/restored: (A, all FPUs) warm `FMOVE.B (A0),FP0` with `FPCR=$2000` (OPERR enabled, none raised) on RAM, trigger Timer A underflow, call once with `A0=$BFDD00` and verify bit 0 = 1 (catches double-read before interpreter fallback); (B, 6888x) warm `FMOVE.B (A0),FP0` after `FDIV.L #0,FP1` (`FPCR=$0400`, DZ pending) with a vector-50 handler that reads `$BFDD00` before `FSAVE`+`RTE`, trigger Timer A underflow, run with `A0=$BFDD00` and verify the handler saw ICR bit 0 = 1 (catches operand prefetch before pending exception check) | JIT reads a memory operand twice before falling back to the interpreter, or prefetches it before checking a pending FPU exception |
| trap060_an_commit_rollback | strict 68060 only (`AMT_F_FPUCOMPAT` untestable): mid-instruction vector 55 (`FADD.X (A0)+,FP0` on denormal) keeps A0 incremented (+12); unimplemented instruction vector 11 (`FSIN.X (A0)+,FP0`) rolls A0 back (+0); pre-instruction pending exception before `FMOVE.X (A0)+,FP0` rolls A0 back (+0) (MC68060 UM section 6) | 68060 An postincrement commit/rollback wrong on mid-instruction vs unimplemented/pre-instruction traps |
| unimp_* (040/060) | FSIN FCOS FTAN FASIN FACOS FATAN FSINH FCOSH FTANH FATANH FETOX FETOXM1 FTWOTOX FTENTOX FLOGN FLOGNP1 FLOG2 FLOG10 FSINCOS FGETEXP FGETMAN FSCALE FMOD FREM FMOVECR (and FINT/FINTRZ on the 040) take vector 11. The frame is format $2 on the 040 ($0 or $2 on the 060); stacked PC is coupled to frame format (`fmt == 0 -> insn`, `fmt == 3 -> next`). On the 040 FSAVE then gives the unimp frame (version $41/$40, size $30). | the emulator executes the instruction (Amiberry: needs fpu_no_unimplemented=true) or builds the wrong frame |
| unimp_fsin_mem | the same with a memory source operand | |
| unimp_fscc_060 / unimp_fdbcc_060 / unimp_ftrapcc_060 | 060: FScc/FDBcc/FTRAPcc are unimplemented, vector 11 | |
| effadd_fmovem_dynamic_060 / effadd_fmove_imm_x_060 / effadd_fmovem_l_imm_060 | 060: FMOVEM with a dynamic register list (see fmovem_dynamic), an #imm .X source and FMOVEM.L #imm of 2 control registers take vector 60 (unimplemented effective address), strictly format $0 with stacked PC = instruction (MC68060 UM section 6) | the emulator executes them instead of trapping, or builds the wrong frame/PC |
| unsupp_packed_in / unsupp_packed_out / unsupp_denormal_x / unsupp_denormal_s / unsupp_unnormal_x | 040/060: packed operands and denormal/unnormal operands take vector 55 (`fmt == 0 -> insn`, `fmt == 3 -> next`). FSAVE gives a non-idle frame on the 040 ($30/$60) and format byte $E0 or $60 on the 060. | the emulator converts the operand instead of trapping |
| fline_fsadd_6888x / fline_fdmul_6888x / fline_fssqrt_6888x | 6888x: the 040-only opmodes are illegal coprocessor commands, so F-line (vector 11, format 0, PC = instruction) | the emulator accepts 040 opmodes on a 6888x (Amiberry: fpu_no_unimplemented=false) |
| exc_ovfl / exc_unfl / exc_dz / exc_operr / exc_inex2 / exc_snan / exc_bsun / exc_inex1 / exc_operr_int / exc_operr_int_mem | with the FPCR enable set, the exception traps through vectors 48-54 (BSUN 48, INEX 49, DZ 50, UNFL 51, OPERR 52, OVFL 53, SNAN 54). Checked: format $0 (6888x deferred/pre-instruction), $9 (6888x move-out `exc_operr_int` register dest and `exc_operr_int_mem` `FMOVE.L FP0,(A0)` memory dest), or $0/$3 (040/060, BSUN also $2); stacked PC is strictly coupled to frame format (`fmt 3/9 -> FNOP`; `fmt 0 -> FBcc` for BSUN, `FNOP` for deferred arithmetic); the FPSR EXC bit is set; FPIAR is the op (not checked for BSUN). On the 6888x the FPSR accrued byte must also be the one the EXC byte implies (IOP = BSUN|SNAN|OPERR, OVFL, UNFL = UNFL&INEX2, DZ, INEX = INEX1|INEX2|OVFL; M68000PM 1.6.3): the trap does not skip the accrued update (`expect.aexc`). The 040/060 are not checked, since there the FPSP updates the accrued byte for some exceptions. The format-$9 frame must contain the following FNOP as ScanPC, the operation address at +$08, the faulting F-line opword at +$0E (`frame[7]`), and for `exc_operr_int_mem` the destination effective address at +$10 (`frame[8..9]`) (MC68881/MC68882 UM 1st ed. §6.1.3, §7.4.2.6, Fig. 7-16). `EXC_MID_6888X`/`EXC_MEM_EA` are explicit exception-table metadata, independent of the configured compatibility policy. `exc_inex1`, `exc_operr_int`, and `exc_operr_int_mem` run on the 6888x only. After the first check each case runs again 200 times (40 with quick) and re-checks every invariant (vector, frame format, stacked PC, format-9 fields, FPSR status/accrued bits, and FPIAR) on every repetition so compiled JIT exception paths are checked strictly. | exception not raised, wrong vector/frame/PC/FPIAR, format-9 opword or EA wrong, or state corrupted after the trap |
| exc_ovfl_disabled_4060 / exc_unfl_disabled_4060 | 040/060 with no FPSP: overflow/underflow trap through 53/51 even when disabled (the FPSP builds the default result) | emulator returns the IEEE default without the trap |
| exc_enabled_quiet | every FPU exception but BSUN enabled in the FPCR, operations that raise none (FADD FSUB FMUL FDIV FCMP FSQRT FMOVE FABS FNEG FTST with exact operands, FMOVE in from .L .W .B .S .D .X and out to .L .S .D): the plain results and FPSR, no trap. Like all vectors they run in the hot loop, so compiled code takes the path an emulator uses when exceptions are enabled (a JIT may hand such instructions to the interpreter handler). | that path broken: wrong results, a spurious trap, or a crash (Amiberry's ARM64 JIT passed the helper its own address as the PC pointer, and the handler decoded host code) |
| grid_fmove / grid_fsmove / grid_fdmove / grid_fabs / grid_fsabs / grid_fdabs / grid_fneg / grid_fsneg / grid_fdneg / grid_ftst | monadic dense grid (below): every operand of the grid from FP1, (A0).X, .S, .D and .L in all 16 FPCR mode × precision settings. Golden subset: an exact operand (±0, ±inf, a normal number representable in the rounding precision, FPCR or the S/D of the opmode, precision 3 skipped) gives the operand, sign cleared (FABS) or flipped (FNEG); FTST leaves FP0. CC from the result: N = sign (also of zeros and infinities), Z, I. The quotient and accrued bytes are unchanged, the exception byte is cleared and there is no trap (M68000PM FMOVE, FABS, FNEG, FTST, FSxxx/FDxxx; MC68881/882 UM §4.5.2; MC68040 UM §9.4; MC68060 UM §6). The j bit of an infinity result is not checked. On a 6888x the FSxxx/FDxxx forms are F-line (vector 11) and have no golden subset. | `golden`: the exact result is wrong (fast path rounding an exact value, sign or CC). Hash only: parity (below) |
| grid_fadd / grid_fsadd / grid_fdadd / grid_fsub / grid_fssub / grid_fdsub / grid_fmul / grid_fsmul / grid_fdmul / grid_fdiv / grid_fsdiv / grid_fddiv / grid_fcmp | dyadic dense grid: every source of the grid against every extended destination of the grid, in all 16 FPCR settings (`ctx.dst_step` 1; 4 with --mode quick, below). Hash only. | parity: one FPU core or engine computes a different result, FPSR or exception for the same operation |
| grid_fsqrt / grid_fssqrt / grid_fdsqrt / grid_fint / grid_fintrz | monadic dense grid, hash only. On the 040, FINT/FINTRZ are unimplemented (vector 11) under the strict policy. | parity, as above |

## The dense grid (grid_*)

The `grid_*` cases test the 28 opmodes of Amiberry's exact-FPU fast path (`fp_exact_fast_arith()`; `FP_FAST_ARITH_OPS` in its `src/include/fpp.h`) over a dense grid of special and boundary operands: FMOVE, FADD, FSUB, FMUL, FDIV, FSQRT, FABS, FNEG, each with its 040/060 FSxxx/FDxxx forms, plus FCMP, FTST, FINT and FINTRZ. The operand tables are in `disk/modules/fpu_grid.s`:

- **Extended (54):** ±0, ±inf with the j bit set and clear, QNaN and SNaN with payloads and with the j bit clear, max/min normal, denormals, pseudo-denormals, unnormals, values whose rounding to S, D and X is a tie or just off one, and integer boundaries for FINT.
- **Single (19), double (20):** the same classes. Long (9): 0, ±1, the extremes, and values not exact in single.

Each instruction is a static stub (`Fop <ea>,FP0` then RTS), one per opmode and source mode, so a JIT compiles it like any other code. The sources are FP1 (loaded raw) and (A0) as .X, .S, .D or .L. The FPCR is set to each of the 16 mode × precision settings with every exception enable clear. The FPSR starts at $00000000, $0FFF0000 or $000000F8, by test index. Monadic ops run on FP0 = pi.

For dyadic ops, source i meets the destinations j ≡ i + FPCR index (mod `dst_step`). With `dst_step` 1 (the default) this is every destination in every FPCR setting: 13 × 16 × 156 × 54 ≈ 1.75 M dyadic and 37 k monadic tests. That takes under a second of emulated time on a fast 68040 entry and adds about 2 KB of code and data to disk 3. With --mode quick (`dst_step` 4), each pair runs in 4 of the 16 settings: still every opmode × operand class × FPCR setting, but not every combination.

Each test records FP0 (sign/exponent, both mantissa longs), the FPSR, and the exception vector taken (0 = none). An exception goes through a raw handler that resumes the grid and resets the FPU with FRESTORE of a null frame. Under the default policy no vector is expected with the enables clear, but a strict 040/060 traps on unimplemented instructions (11) and unsupported data types (55), and a 6888x on the FSxxx/FDxxx opmodes (11). These records are folded into an FNV-1a style hash per (source mode, FPCR) block. The case record carries:

- `hash`: the whole case;
- `by_mode`: per source mode {reg, x, s, d, l};
- `by_fpcr`: 16 hashes, per FPCR value (index = FPCR >> 4);
- `tests` and `traps` counts, and `golden` (golden-subset tests checked; `bad` on failure, with the first bad test in `in`/`expect`/`got`).

There is no reference for every corner on every FPU. The hashes mainly guard **parity**: for the same CPU and FPU model, Amiberry's FPU cores and engines must compute identical records. The runner compares them (docs/RUNNER.md, parity):

- **JIT vs interpreter** (`-jit-sf` vs `-sf`, `-jit-nocompfpu` vs the base entry): the JIT with compfpu=false hands FPU instructions to the interpreter's handler, so the records must be identical (enforced, `engine_mismatch`). Twins with compfpu=true (`-jit`) use the host-double FPU core, so their grid hashes differ by design. That is compared like every case, so `-jit` twins report it.
- **Fast vs compatible CPU core** (`cpu_compatible`, interpreter): compat peers (twin kind `compat`), enforced on `fpu.grid_*` only.
- **Exact vs default FPU core** (`-sf`, fpu_softfloat=true): reported as `fpu_mode_difference` (informational). On an Amiberry whose default core is already the exact one, the hashes are equal.

When hashes differ, `by_mode` and `by_fpcr` locate the source mode and FPCR setting. The failing operation can then be found by running the grid of that op in fpu_grid.s through the reference implementation.

Hashes are model-specific, which is why parity only pairs entries with the same CPU and FPU. With the Amiberry builds tested, only `grid_fcmp` differs between models: on the 68040, FCMP against a negative NaN sets N (softfloat `cmp_signed_nan`), but not on the 6888x and 060. The golden subset does not check N for a NaN compare (the result is unordered, and the condition-code tables of the MC68881/882 UM and M68000 PRM do not fix N for that case), so the difference stays a model note, not a failure.
