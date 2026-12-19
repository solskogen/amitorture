# display (module 12, AMT_PH_BARE, disk group "core")

Audit validity: DENISEID stability compares only bits 7-0. Floating-bus
coincidences cannot establish Denise identity; an uncorroborated ID assertion
is untestable rather than a chip-mismatch failure. ECS Denise detection needs
graphics.library V36+ `GFXF_HR_DENISE` corroboration, while Alice corroborates
Lisa. The probe exports only defined ID bits. On older OS versions ECS Denise
upgrades may remain unidentified. Beam waits and masked DMA-slot acquisition
have finite CPU-poll budgets; exhaustion restores interrupt servicing before
aborting instead of waiting for a watchdog that cannot execute.

Denise/Lisa: bitplane modes, fetch and window edges, scrolling, modulos, sprites, collisions,
IDs, AGA FMODE/palette/sprite extensions. References: Amiga Hardware Reference
Manual (HRM) chapters 3 (playfields), 4 (sprites), 6 (DMA time slots), 7 (collisions, beam
counters), appendix C (ECS: DIWHIGH, DENISEID, BPLCON3); AGA register documentation (FMODE,
BPLCON1 fine scroll, BPLCON2 RDRAM, BPLCON3 LOCT/BANK/SPRES, BPLCON4, CLXCON2, LISAID).

## How it observes the display
The collision hardware is the oracle. A *probe* is a one-line DMA sprite (sprites 0/2/4/6; the odd
sprites point to an empty list unless a case needs them) over the playfield. CLXCON enables one
bitplane with match value 1, so CLXDAT bit 1+n (odd plane) or 5+n (even plane) says whether any
playfield pixel under sprite 2n has that plane bit set. All reads are timing-independent: scenes
are static from frame to frame; the CPU changes CLXCON (and sprite lists) at a vertical blank,
throws away CLXDAT at the next one (a core may deliver a frame's collisions late; 3 gave the same results in an A/B, 30 % slower) and reads it
two frames later, so the value is the OR of two complete, fully set-up frames. A late CPU only adds collisions of an identical frame. Each frame
measures one group of up to 4 probes for one bitplane; enabling one plane at a time makes the
read-out independent of how the odd/even groups combine (see `clx_spf_odd_independent`).
ECS superhires uses two sequential pairs of probes on sprites 0/2 instead:
on ECS Denise in superhires, sprites 0-3 shift at hires pixel width while
sprites 4-7 shift at lores width (and do not output colour, though they still
feed `CLXDAT` collisions, verified separately by `clx_ecs_shres_spr47`). All
original spatial samples remain checked; this is not a skip or a relaxed
collision expectation. Scenes
are set up by a copper list (registers, BPLxPT, SPRxPT, palette) that the copper reloads every
frame. Frame length, LOF and the H counter range are checked by timing (`lines_per_frame_*`,
`cck_per_line`), not here.

On a mode failure, `got.clxdat_first_bad_group` records the raw CLXDAT value for each
selected plane (plane 1 first) in the group containing `first_bad_cell`. Group slot
`first_bad_cell % 4` uses sprite `2*slot`; odd-plane collision bits are `1+slot`,
even-plane bits `5+slot`. In ECS superhires each half-group uses slots 0/1
and the diagnostic is the OR of the two reads. These are the original
reads, not a retry.

The variable `mode_lores_7bpl` failure in the 2026-11-04 JIT reports added
`$20` to cells 4, 5 and 7 (one probe group); the repeated run passed.
Native regressions execute the actual row-fill, sprite-list, selector and
decode helpers on those input cells, including poisoned destination memory.
They establish that all eight plane rows are initialized and that selecting
plane 6 should set only group slot 2 (`CLXDAT=$0080`), not all four slots.
They do not reproduce the DMA/renderer timing failure. No collision tolerance
or retry is added; a repeat still fails and now retains the original raw reads.
Run: `cd runner && python3 -m unittest tests.test_guest_display_timing -v`.

Playfield patterns: *cells* are 16 lores pixels wide (1/2/4 words in lores/hires/shres), one row
repeated with modulo -rowbytes. *Address-encoded* (AE) planes have plane p word w = $FFFF if bit p
of w is set: the index under a probe tells which memory word is displayed there, which turns fetch
widths and modulos into exact numbers. Edges are measured with 1-pixel probes and compared
relative to a reference scan, so the sprite/playfield alignment (reported as `ctx.origin`) is not
assumed.

BPAGEM-only mode (`FMODE=2`, BPL32 clear) is not equivalent to mode 1:
an aligned fetch repeats its even 16-bit word in both halves. The oracle
and origin calibration account for that distinction, as in the
[hardware-oriented WinUAE fetch correction](https://github.com/tonioni/WinUAE/commit/e5a8d54fe1df74888c9a9376c3db28fab957c9ea).
A missing calibration edge is a failure, not a successful fallback origin.

`timing` objects (frame counts, CPU read counts, sampled H maximum) differ between runs and emulators;
pass/fail uses only CPU-observable state. Screenshots (CONTRACT section 13) are requested for some
mode patterns; `shot` = acked / not_acked / no_host is informational (only the `shot_*` cases depend
on it: pass when acked, `untestable` otherwise). After the first unacknowledged request no more are
sent.

| case | intent | rule (reference) | a failure usually means |
|---|---|---|---|
| align_lores / align_hires / align_shres | 1-pixel probe scan over a 0->1 edge at playfield x=160, standard DDF/DIW; records the sprite H of playfield x=0 (`ctx.origin`) | collisions follow displayed pixels; one monotonic step (HRM 7, 3) | no/broken edge: collisions or fetch broken; origins differ between modes: DDF/scroll pipeline offset per resolution |
| mode_lores_1bpl .. mode_lores_8bpl | 20 cells with random colours read back through collisions; 7/8 planes AGA only (5 and 6=EHB and 8 also screenshotted) | BPLxPT n feeds plane n; standard DDF fetches 20 words (HRM 3) | wrong plane order/count, plane data dropped, BPU3 (AGA) ignored |
| mode_hires_1bpl .. mode_hires_4bpl | same, hires (40 words, 2 words per cell) | HRM 3 hires fetch | hires fetch/serialisation wrong |
| mode_shres_1bpl / mode_shres_2bpl | same, superhires (80 words); needs ECS Agnus and ECS Denise | HRM appendix C SHRES | shres fetch or shres collisions wrong |
| mode_ham6_raw / mode_dpf_raw / mode_ham8_raw | raw plane data seen by collisions in HAM6, dual playfield, HAM8 (screenshots carry the colours) | HAM/DPF change colour lookup only (HRM 3) | mode bit changes fetched data |
| clx_spf_odd_independent | single playfield, CLXCON planes 1+2 match 1,1, sprite over colour 1 (odd matches, even not) and colour 2; same in DPF | DPF strict (HRM 7). Single playfield: the HRM does not say whether the odd bit needs the even match; both accepted, observed variant in `ctx.undef_coupling` (check on real hardware) | DPF: odd/even groups mixed up; SPF: even bit missing |
| clx_pf1_pf2 | bit 0 over a frame for 32 random CLXCON/CLXCON2 values (8 in quick) | bit 0 = some pixel matches on enabled odd AND enabled even planes; group with no enabled plane matches (HRM 7) | PF-PF collision wrong, CLXCON2 (AGA) ignored |
| clx_spr_pf_dpf / clx_spr_pf_spf | per clean frame a random CLXCON/CLXCON2 and 4 sprites on random cells, 48 combinations (12 quick); DPF and single playfield | bits 1-8 per HRM 7 match rule; bits 9-14 where probes share a cell; _spf accepts the independent or the coupled odd-bit model if one fits every combination (`ctx.undef_coupling`) | sprite-playfield match rule wrong |
| clx_spr_spr | 8 sprite layouts (3 quick) x 16 ENSP combinations, whole-frame CLXDAT | bits 9-14 = overlaps of sprite groups, odd sprite joins with ENSP (HRM 7) | ENSP ignored, wrong bit mapping |
| clx_read_clears | read CLXDAT twice back to back in the vertical blank after a collision frame; verify bit 15 == 1 (`$8000` when cleared) | read clears bits 14-0; unused bit 15 always reads 1 (HRM 7/A) | latch not cleared on read, or bit 15 reads 0 |
| clx_aga_clxcon2_reset | CLXCON2 written, then CLXCON | a CLXCON write resets CLXCON2 (AGA docs) | CLXCON2 not cleared |
| clx_attached_ensp | attached odd sprite with/without ENSP1 | ATTACH does not change collision rules (HRM 4/7) | attach mode alters collisions |
| clx_ecs_shres_spr47 | ECS Denise only (`ecsd && !aga`), superhires 2bpl alternating colour 1/2 cells: even sprites 0/2/4/6 and odd sprites 1/3/5/7 (with ENSP) at cell4+6 (`$7FFE`) | ECS Denise superhires: sprites 4-7 do not output colour but still shift at lores width and trigger `CLXDAT` collisions (crossing into cell 5), while sprites 0-3 shift at hires width (staying in cell 4) | sprites 4-7 omitted from ECS shres collisions or shifted at wrong width |
| clx_aga_subpixel | AGA only: 1-shres-pixel-wide sprites (`BPLCON3 SPRES=3`, `$8000`) and single-subpixel PF1/PF2 overlap on subpixel slot 3 via `BPLCON1` bits 9-8/13-12 and `SPRxCTL` SH1/SH0 across lores (8bpl + `CLXCON2` planes 7-8), hires (4bpl), and shres (2bpl) | AGA collisions are evaluated at 35 ns (shres) hardware resolution; subpixel overlaps are never lost to output decimation | output decimation drops subpixel slot-3 sprite/playfield collisions or `CLXCON2` planes 7-8 |
| spr_manual_mode | sprite DMA off; SPRxDATA write arms, SPRxCTL write disarms | HRM 4 manual mode | arming logic wrong, manual sprites not displayed (Amiberry loses them unless cycle_exact=true: an emulator bug, finding V5, the only case expected to differ between its cores) |
| spr_vstart_vstop | tall sprites against the vertical window | shown on VSTART..VSTOP-1 (HRM 4) | VSTOP inclusive / off by one |
| diw_hstart / diw_hstop | window start/stop moved by 1/4/16/64 pixels; first/last visible pixel must move one for one | HRM 3 display window (HSTOP bit 8 implied 1) | window edge resolution/offset wrong |
| diwhigh_hstop_h8 | ECS: DIWHIGH with HSTOP H8=0, stop $F1 | HRM appendix C DIWHIGH | DIWHIGH ignored |
| diw_vstart_vstop | first/last lines inside/outside the window; VSTOP $5B means line $15B | V8 of VSTOP = NOT V7 (HRM 3) | vertical window off by one, V8 rule missing |
| ddf_lores_* / ddf_hires_* | AE planes, rows 0,1,3,4..: words per line from (DDFSTOP-DDFSTRT) | lores (STOP-STRT)/8+1, hires 2*((STOP-STRT)/8+1) words (HRM 3) | fetch count/start wrong |
| modulo_lores_odd_even / modulo_lores_negative / modulo_hires_odd_even | AE planes with BPL1MOD != BPL2MOD, negative | odd planes add BPL1MOD, even BPL2MOD (HRM 3) | modulo applied to the wrong planes/sign |
| scroll_pf1_lores / scroll_pf2_lores / scroll_pf1_hires / scroll_pf2_hires | edge position for delays 0-15 (hires 0-7), other playfield given the opposite delay | delay in lores pixels per playfield (HRM 3) | scroll applied to wrong planes, wrong unit |
| scroll_aga_fine | AGA BPLCON1 PF1H1-0 + PF1H5-2 (values in shres steps), probes placed with SH1/SH0 | AGA docs: 35 ns scroll steps | fine scroll bits ignored or truncated |
| scroll_aga_fine_modes | AGA BPLCON1 PF2H1-0 (bits 13-12) in lores, PF1/PF2 fine scroll in hires and shres, and `FMODE=1/3` extended scroll bits (`PF1H7-6` bits 11-10, `PF2H7-6` bits 15-14; bit 11 masked in `FMODE=1`) | AGA docs: BPLCON1 fine/extended scroll across resolutions and FMODE widths | PF2 fine scroll, hires/shres fine scroll, or FMODE extended scroll bits ignored/mis-masked |
| spr_aga_shres_position | shres-step and lores-step edge scans agree | AGA SPRxCTL SH1/SH0 | sprite fine position ignored |
| fmode_1_lores / fmode_2_lores / fmode_3_lores | AGA 8-plane AE playfield; calibrated pixel origin (word 1 for modes 1/3, word 2 for mode 2); modes 1/3 preserve word order, mode 2 repeats the aligned even word; row stride W a whole fetch unit | AGA FMODE, BPAGEM/BPL32 | fetch width, page-mode word selection, or stride wrong |
| fmode_aga_shifter_boundary | AGA non-uniform word patterns + split non-zero `BPLCON1` (`$2195`): verifies bit 31 crosses cleanly into bit 32 in `FMODE=3`, does not leak from bit 31 into bit 32 when switching `FMODE 3->1` mid-line, and shifts cleanly in steady `FMODE=1` | AGA 32-bit vs 64-bit bitplane shift registers | bit 31 leaks into bit 32 in 32-bit mode, or breaks across 31->32 in 64-bit mode |
| spr_aga_width_16/32/32_spagem/64 | sprite over 5 cells of distinct planes | FMODE SPR32/SPAGEM width 16/32/64 (AGA docs) | wide sprite format/width wrong |
| spr_aga_spres_0..3 | sprite pixel width from BPLCON3 SPRES | AGA docs BPLCON3 | sprite resolution ignored |
| spr_aga_manual_fmode | AGA sprite DMA off: manual CPU 16-bit `SPR0DATA=$0FF0` write under `FMODE=$0004` (`SPR32`, 32-bit: hits cells 0-1) and `FMODE=$000C` (`SPR32|SPAGEM`, 64-bit: hits cells 1-3, word 0 bus-latch masked), then `SPR0CTL=0` disarms | AGA manual CPU wide sprite data replication and arm/disarm | manual CPU `SPRxDATA` write not replicated or ignored under wide `FMODE` |
| pal_aga_rdram_24bit | 256 colours written high/low nibble per bank, read back with RDRAM | AGA docs BPLCON2 RDRAM, BPLCON3 LOCT/BANK | palette banks/LOCT wrong |
| pal_aga_loct_copy | LOCT=0 write copies nibbles into the low half | AGA docs | 12-bit compatibility write wrong |
| deniseid | 16 reads, checked against the Agnus ID read from VPOSR (not the probe): Alice => $F8 and stable; no Alice => not $F8; $FC must be stable; bits 15-8 ignored | HRM appendix C, AGA docs | wrong/unstable ID, Lisa without Alice or vice versa |
| dma_cpu_off | CPU word reads of chip RAM in lines $60-$9F with no bitplanes; the reference for the others, always passes | HRM 6 DMA slots | (reference) |
| dma_cpu_lores_Nbpl / dma_cpu_hires_Nbpl / dma_cpu_shres_2bpl / dma_cpu_aga_lores_8bpl_f0 | the same loop with more bitplane DMA, judged against a mode measured moments before in the same run (lores and shres against dma_cpu_off, hires N against lores N, aga f0 against off): fail if reads > ref + 10 % + 16; untestable if either count exceeds 7296 (64 lines × 114 bus slots), meaning the CPU is not tied to the chip bus (JIT, fast cores) | HRM 6 "DMA time slots": bitplane fetches outrank the CPU, so more DMA can never give the CPU more slots | CPU gets more chip bus with display DMA on (DMA not stealing slots) |
| dma_cpu_aga_lores_8bpl_f3 | 8 planes FMODE=3 against FMODE=0: fail if reads < f0 − 10 % | AGA docs FMODE: 64-bit fetches need a quarter of the slots | wide fetch costs more CPU slots than 16-bit fetch |
| vposw_lof | VPOSW = $0000 then $8000 (LACE off): VPOSR bit 15 reads back the written LOF, and the last line of 3 frames each is $137 / $138 (PAL) or $105 / $106 (NTSC); LOF restored | HRM appendix A VPOSR/VPOSW (LOF), ch.3 interlace (long frame one line longer) | LOF not writable, or frame length ignores LOF |
| beamcon0_pal | ECS Agnus/Alice: BEAMCON0 = $0020 gives last lines 311/312, $0000 gives 261/262; boot value restored; SKIP on OCS Agnus | HRM appendix A BEAMCON0 bit 5 PAL | PAL bit ignored, wrong frame length |
| shot_dpf_priorities / shot_ecs_border / shot_aga_bplcon4 | screenshot-only patterns: BPLCON2 priorities with sprites; BRDRBLNK/BRDSPRT; BPLCON4 XOR and sprite banks | pass = host acked | untestable without a host |
| shot_ehb / shot_aga_killehb | screenshot-only: 6 planes lores, cells 10-19 have plane 6 set (EHB half brightness); AGA: the same with BPLCON2 KILLEHB (bit 9), plane 6 selects entries 32-63 instead | HRM ch.3 "Extra half brite"; AGA docs BPLCON2 KILLEHB | pass = host acked; colours are judged only by screenshot comparison |
| shot_ham_sprite | screenshot-only: HAM6 (OCS/ECS) / HAM8 (AGA) hold-and-modify ramp with opaque sprites 0+2 over cells 4-5 on lines `$60-$CF` | HRM ch.3 HAM: opaque sprites cover pixels without interrupting HAM hold/modify state to their right | pass = host acked; cells 6-19 beside sprites must match unsprited rows |
| shot_aga_dpf_pf2of_bplam | screenshot-only (AGA): 8-plane DPF with `BPLCON4 BPLAM=$A5` XOR, top half PF1-prio `PF2OF=5` (+32), bottom half PF2-prio `PF2OF=7` (+128) | AGA docs: BPLCON3 PF2OF + BPLCON4 BPLAM applied after DPF index lookup | pass = host acked; colours judged by screenshot comparison |
| shot_brdrblnk_nobpl | screenshot-only (ECS/AGA): `BRDRBLNK` with `BPU=0`, `BPLEN=0` (no `BPL1DAT`) and bright `COLOR00=$0F2A` | ECS/AGA border blanking must keep the border black with no `COLOR00` preview when `BPL1DAT` is never written | pass = host acked; border must stay pure black |

Not covered: BPLCON2 ZDBPSEL/ZDBPEN (and BPLCON3 BRDNTRAN) only drive the
external ZD pin used by a genlock. Neither collisions nor the picture show
them, so no case can observe them. Colour-only features (EHB, KILLEHB,
BPLCON4 XOR) have no pixel readback and are screenshot cases.
