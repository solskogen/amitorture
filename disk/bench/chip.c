/* bench_chip: the chipset tier (docs/BENCH.md "Chip tier"): what the
 * custom chips cost the CPU and how fast they work, timed on the guest's
 * colour clock like the micro tier. It runs after bench_score, so none of
 * it enters the score.
 *
 *   chip_lores6   the mem_read_chip loop with 6 lowres bitplanes on
 *   chip_hires4   the same with 4 hires bitplanes on
 *   copper_load   the same with the copper writing 40 colour registers on
 *                 every line from $2C to $FF (no bitplanes)
 *   irq_flood     a level-3 interrupt (COPER set through INTREQ) per unit:
 *                 request, entry, hook, RTE, the CPU sees the count change
 *   blit_copy     A to D copy of 32 KB per blit (64 words x 256 lines)
 *   blit_fill     D-only fill of the same area
 *   blit_cpu      blit_copy with the CPU running add_l (8 units, 8192
 *                 ADD.L) while each blit runs: the time of both together
 *   blit_cookie   A+B+C to D cookie-cut (D = A ? B : C), 64 words x 128
 *                 lines (16 KB of D per blit)
 *   blit_line     line mode: 64 lines of 101 pixels per unit
 *   audio_load    the mem_read_chip loop with all four audio channels
 *                 playing (silent) at the shortest period
 *   chip_write_lores6  the mem_write_chip loop under 6 lowres bitplanes
 * Compare chip_lores6/chip_hires4/copper_load with micro mem_read_chip
 * (the same loop, display DMA off). The contention blocks point the copper
 * at their own list inside the timed run and turn their DMA off before
 * returning; the status screen comes back after the block (screen_bare). */
#include "harness.h"
#include "screen.h"

#define CH_READ  65536UL                /* bm_mem_read: 64 KB per unit */
#define CH_LINE  80                     /* one hires line; planes repeat it */
#define CH_COP   40960UL                /* the three lists, ~35 KB */
#define CH_AUD   128                    /* one sample, all four channels */
#define CH_CHIP  (CH_READ + CH_LINE + CH_COP + CH_AUD)
AMT_MODULE(bench_chip, 45, AMT_PH_BARE, AMT_MF_LONG, CH_CHIP, 0);

ULONG bm_mem_read(ULONG, void *);
ULONG bm_mem_write(ULONG, void *);
ULONG bm_add_l(ULONG, void *);

#define LOAD_FIRST 0x2c
#define LOAD_LAST  0xff
#define LOAD_MOVES 40

static UBYTE *chip;
static UWORD *cop_lores6, *cop_hires4, *cop_load;

static UWORD *cmove(UWORD *c, UWORD reg, UWORD val)
{
    *c++ = reg;
    *c++ = val;
    return c;
}

static UWORD *cop_end(UWORD *c)
{
    *c++ = 0xffff;
    *c++ = 0xfffe;
    return c;
}

/* a display of `planes` planes that all repeat one line (modulo -bytes) */
static UWORD *cop_planes(UWORD *c, int planes, int hires)
{
    int aga = amt_probe_result.chipset && amt_probe_result.chipset[0] == 'A';
    UWORD bytes = hires ? 80 : 40;
    ULONG line = (ULONG)(chip + CH_READ);
    int i;
    c = cmove(c, 0x08e, (LOAD_FIRST << 8) | 0x81);         /* DIWSTRT */
    c = cmove(c, 0x090, 0x2cc1);                            /* DIWSTOP */
    c = cmove(c, 0x092, hires ? 0x003c : 0x0038);           /* DDFSTRT */
    c = cmove(c, 0x094, hires ? 0x00d4 : 0x00d0);           /* DDFSTOP */
    c = cmove(c, 0x100, (UWORD)((hires ? 0x8000 : 0) | (planes << 12) | 0x0200));
    c = cmove(c, 0x102, 0x0000);                            /* BPLCON1 */
    if (aga) {
        c = cmove(c, 0x106, 0x0c00);                        /* BPLCON3 */
        c = cmove(c, 0x10c, 0x0011);                        /* BPLCON4 */
        c = cmove(c, 0x1fc, 0x0000);                        /* FMODE: OCS fetches */
    }
    c = cmove(c, 0x108, (UWORD)-bytes);                     /* BPL1MOD */
    c = cmove(c, 0x10a, (UWORD)-bytes);                     /* BPL2MOD */
    for (i = 0; i < planes; i++) {
        c = cmove(c, (UWORD)(0x0e0 + 4 * i), (UWORD)(line >> 16));
        c = cmove(c, (UWORD)(0x0e2 + 4 * i), (UWORD)line);
    }
    return c;
}

static void build(void)
{
    UWORD *c = (UWORD *)(chip + CH_READ + CH_LINE);
    ULONG *p = (ULONG *)chip, s = 7;
    int i, y;
    for (i = 0; i < (int)(CH_READ / 4); i++)
        p[i] = s += 0x9e3779b9UL;
    for (i = 0; i < CH_LINE / 2; i++)
        ((UWORD *)(chip + CH_READ))[i] = (UWORD)(0x0ff0 ^ (i * 0x1357));
    cop_lores6 = c;
    c = cop_end(cop_planes(c, 6, 0));
    cop_hires4 = c;
    c = cop_end(cop_planes(c, 4, 1));
    cop_load = c;
    c = cop_planes(c, 0, 0);
    for (y = LOAD_FIRST; y <= LOAD_LAST; y++) {
        *c++ = (UWORD)((y << 8) | 0x07);                    /* WAIT line y */
        *c++ = 0xfffe;
        for (i = 0; i < LOAD_MOVES; i++)
            c = cmove(c, (UWORD)(0x182 + 2 * (i % 31)), (UWORD)((y * 0x0013 + i * 0x0247) & 0x0fff));
    }
    cop_end(c);
}

static void blit_wait(void)
{
    (void)CREG(R_DMACONR);                  /* old Agnus: BBUSY one read late */
    while (CREG(R_DMACONR) & 0x4000)
        ;
}

static void cop_start(UWORD *list)
{
    CREG(0x080) = (UWORD)((ULONG)list >> 16);               /* COP1LC */
    CREG(0x082) = (UWORD)(ULONG)list;
    blit_wait();                                            /* no COPJMP1 during a blit */
    CREG(0x088) = 0;                                        /* COPJMP1 */
}

static void prep_contended(UWORD *list)
{
    cop_start(list);
    CREG(R_DMACON) = 0x8380;                                /* SET | DMAEN | BPLEN | COPEN */
}

static void post_contended(void *ctx)
{
    (void)ctx;
    CREG(R_DMACON) = 0x0180;
    screen_bare(1);
}

static void prep_lores6(void *ctx) { (void)ctx; prep_contended(cop_lores6); }
static void prep_hires4(void *ctx) { (void)ctx; prep_contended(cop_hires4); }
static void prep_copper(void *ctx) { (void)ctx; prep_contended(cop_load); }

static void prep_wlores6(void *ctx)
{
    ULONG *p = (ULONG *)chip, i;
    (void)ctx;
    for (i = 0; i < CH_READ / 4; i += 8) {
        p[i] = 0xa55a5a5aUL;
        p[i + 7] = 0xa55a5a5aUL;
    }
    prep_contended(cop_lores6);
}

static int vf_wlores6(void *ctx, ULONG *sum)
{
    const ULONG *p = (const ULONG *)chip;
    ULONG i;
    (void)ctx;
    if (*sum != 0)
        return 0;
    for (i = 0; i < CH_READ / 4; i += 8)
        if (p[i] || p[i + 7])
            return 0;
    return 1;
}

static ULONG ch_read(ULONG units, void *ctx)  { (void)ctx; return bm_mem_read(units, chip); }
static ULONG ch_write(ULONG units, void *ctx) { (void)ctx; return bm_mem_write(units, chip); }

/* audio_load: AUD0-3 on one silent sample at period 124, the shortest
 * every chipset plays; their interrupt requests are cleared after */
static ULONG ch_audio(ULONG units, void *ctx)
{
    ULONG smp = (ULONG)chip + CH_READ + CH_LINE + CH_COP, r;
    int i;
    (void)ctx;
    for (i = 0; i < 4; i++) {
        UWORD o = (UWORD)(0x0a0 + 0x10 * i);
        CREG(o) = (UWORD)(smp >> 16);                       /* AUDxLCH */
        CREG(o + 2) = (UWORD)smp;                           /* AUDxLCL */
        CREG(o + 4) = CH_AUD / 2;                           /* AUDxLEN, words */
        CREG(o + 6) = 124;                                  /* AUDxPER */
        CREG(o + 8) = 0;                                    /* AUDxVOL: silent */
    }
    CREG(R_DMACON) = 0x820f;                                /* SET | DMAEN | AUD0-3 */
    r = bm_mem_read(units, chip);
    CREG(R_DMACON) = 0x000f;
    CREG(R_INTREQ) = 0x0780;
    return r;
}

/* irq_flood: the level-3 hook takes COPER, acknowledges it, counts */
static volatile ULONG irq_count;
static ULONG irq_last_units, irq_last_lost;

static void irq_hook(ULONG pending)
{
    if (pending & 0x0010) {
        CREG(R_INTREQ) = 0x0010;
        CREG(R_INTREQ) = 0x0010;        /* twice: the first can be too early on a fast CPU */
        irq_count++;
    }
}

static ULONG ch_irq(ULONG units, void *ctx)
{
    ULONG n0 = irq_count, c, spin, lost = 0;
    (void)ctx;
    irq_last_units = units;
    while (units--) {
        c = irq_count;
        CREG(R_INTREQ) = 0x8010;        /* SET | COPER */
        for (spin = 0; irq_count == c; )
            if (++spin == 1000000UL) {
                lost++;
                break;
            }
    }
    irq_last_lost = lost;
    return irq_count - n0 + (lost << 16);
}

static int vf_irq(void *ctx, ULONG *sum)
{
    (void)ctx;
    return irq_last_lost == 0 && *sum == irq_last_units;
}

/* blitter: one 64 x 256 word blit (32 KB) per unit inside the read buffer */
#define BLIT_W 64
#define BLIT_H 256

static void blit_go(UWORD con0, ULONG src, ULONG dst)
{
    CREG(0x040) = con0;                                     /* BLTCON0 */
    CREG(0x042) = 0;                                        /* BLTCON1 */
    CREG(0x044) = 0xffff;                                   /* BLTAFWM */
    CREG(0x046) = 0xffff;                                   /* BLTALWM */
    CREG(0x064) = 0;                                        /* BLTAMOD */
    CREG(0x066) = 0;                                        /* BLTDMOD */
    CREG(0x050) = (UWORD)(src >> 16);                       /* BLTAPT */
    CREG(0x052) = (UWORD)src;
    CREG(0x054) = (UWORD)(dst >> 16);                       /* BLTDPT */
    CREG(0x056) = (UWORD)dst;
    CREG(0x058) = (BLIT_H << 6) | BLIT_W;                   /* BLTSIZE: go */
}

static void blit(UWORD con0, ULONG src, ULONG dst)
{
    blit_go(con0, src, dst);
    blit_wait();
}

static ULONG blit_sum(ULONG dst)
{
    ULONG *d = (ULONG *)dst;
    return d[0] + d[BLIT_W * BLIT_H / 2 - 1] + d[1234];
}

/* blit_cpu: the CPU's work while each blit runs; from fast RAM it should
 * hide inside the blit, from chip RAM the two share the bus */
#define CPU_UNITS 8

static ULONG ch_blit_cpu(ULONG units, void *ctx)
{
    ULONG src = (ULONG)chip, dst = src + 2 * BLIT_W * BLIT_H, s = 0;
    (void)ctx;
    CREG(R_DMACON) = 0x8240;
    blit_wait();
    while (units--) {
        blit_go(0x09f0, src, dst);
        s += bm_add_l(CPU_UNITS, 0);
        blit_wait();
    }
    return s + blit_sum(dst);
}

/* blit_cookie: A = mask, B = image, C = background, D = C (64 x 128) */
#define COOKIE_H 128
#define COOKIE_BYTES (2UL * BLIT_W * COOKIE_H)

static ULONG ch_blit_cookie(ULONG units, void *ctx)
{
    ULONG a = (ULONG)chip, b = a + COOKIE_BYTES, c = b + COOKIE_BYTES;
    ULONG *d = (ULONG *)c;
    (void)ctx;
    CREG(R_DMACON) = 0x8240;
    blit_wait();
    while (units--) {
        CREG(0x040) = 0x0fca;                               /* USEA-D, D = AB + A'C */
        CREG(0x042) = 0;
        CREG(0x044) = 0xffff;
        CREG(0x046) = 0xffff;
        CREG(0x060) = 0;                                    /* BLTCMOD */
        CREG(0x062) = 0;                                    /* BLTBMOD */
        CREG(0x064) = 0;
        CREG(0x066) = 0;
        CREG(0x048) = (UWORD)(c >> 16);                     /* BLTCPT */
        CREG(0x04a) = (UWORD)c;
        CREG(0x04c) = (UWORD)(b >> 16);                     /* BLTBPT */
        CREG(0x04e) = (UWORD)b;
        CREG(0x050) = (UWORD)(a >> 16);
        CREG(0x052) = (UWORD)a;
        CREG(0x054) = (UWORD)(c >> 16);
        CREG(0x056) = (UWORD)c;
        CREG(0x058) = (COOKIE_H << 6) | BLIT_W;
        blit_wait();
    }
    return d[0] + d[COOKIE_BYTES / 4 - 1] + d[1234];
}

/* blit_line: LINE_N lines from the middle of a 320 x 256 plane, LINE_DX
 * pixels right and 0..LINE_N-1 down (octant: x major, right and down).
 * Every pixel is at most LINE_DX from the start, so even a blitter that
 * steps the wrong way stays inside the plane. */
#define LINE_N  64
#define LINE_DX 100
#define LINE_ROW 40
#define LINE_X0 160
#define LINE_Y0 128

static void prep_blit_line(void *ctx)
{
    ULONG *p = (ULONG *)(chip + 2 * BLIT_W * BLIT_H);
    ULONG i;
    (void)ctx;
    blit_wait();
    for (i = 0; i < LINE_ROW * 256 / 4; i++)
        p[i] = 0;
}

static int vf_blit_line(void *ctx, ULONG *sum)
{
    const ULONG *p = (const ULONG *)(chip + 2 * BLIT_W * BLIT_H);
    ULONG s = 0, i;
    (void)ctx;
    for (i = 0; i < LINE_ROW * 256 / 4; i++)
        s += p[i] * (i + 1);
    *sum = s;
    return s != 0;
}

static ULONG ch_blit_line(ULONG units, void *ctx)
{
    ULONG plane = (ULONG)chip + 2 * BLIT_W * BLIT_H;        /* 10 KB in the D half */
    int dy;
    (void)ctx;
    CREG(R_DMACON) = 0x8240;
    blit_wait();
    while (units--)
        for (dy = 0; dy < LINE_N; dy++) {
            ULONG start = plane + LINE_Y0 * LINE_ROW + (LINE_X0 >> 4) * 2;
            WORD apt = (WORD)(4 * dy - 2 * LINE_DX);
            CREG(0x040) = (UWORD)(((LINE_X0 & 15) << 12) | 0x0bca);  /* USEA|C|D, line minterm */
            CREG(0x042) = (UWORD)(0x0011 | (apt < 0 ? 0x0040 : 0));  /* SUD | LINE (| SIGN) */
            CREG(0x044) = 0xffff;
            CREG(0x046) = 0xffff;
            CREG(0x074) = 0x8000;                           /* BLTADAT: the pen */
            CREG(0x072) = 0xffff;                           /* BLTBDAT: solid texture */
            CREG(0x064) = (UWORD)(4 * (dy - LINE_DX));      /* BLTAMOD */
            CREG(0x062) = (UWORD)(4 * dy);                  /* BLTBMOD */
            CREG(0x060) = LINE_ROW;                         /* BLTCMOD */
            CREG(0x066) = LINE_ROW;                         /* BLTDMOD */
            CREG(0x050) = 0;                                /* BLTAPTH */
            CREG(0x052) = (UWORD)apt;                       /* BLTAPTL: the error term */
            CREG(0x048) = (UWORD)(start >> 16);
            CREG(0x04a) = (UWORD)start;
            CREG(0x054) = (UWORD)(start >> 16);
            CREG(0x056) = (UWORD)start;
            CREG(0x058) = (UWORD)(((LINE_DX + 1) << 6) | 2);
            blit_wait();
        }
    return 0;
}

static ULONG ch_blit_copy(ULONG units, void *ctx)
{
    ULONG src = (ULONG)chip, dst = src + 2 * BLIT_W * BLIT_H;
    (void)ctx;
    CREG(R_DMACON) = 0x8240;                                /* SET | DMAEN | BLTEN */
    blit_wait();
    while (units--)
        blit(0x09f0, src, dst);                             /* USEA | USED, D = A */
    return blit_sum(dst);
}

static ULONG ch_blit_fill(ULONG units, void *ctx)
{
    ULONG dst = (ULONG)chip + 2 * BLIT_W * BLIT_H;
    (void)ctx;
    CREG(R_DMACON) = 0x8240;
    blit_wait();
    while (units--)
        blit(0x01ff, 0, dst);                               /* USED, D = 1 */
    return blit_sum(dst);
}

struct ch_def {
    const char *name;
    UWORD id;
    UWORD flags;
    bh_fn fn;
    void (*prep)(void *);
    void (*post)(void *);
    int (*verify)(void *, ULONG *);
    ULONG per;
    const char *unit;
};

/* Plan ids share the 200-255 range with bench_system and bench_mmu: never
 * reuse or renumber one. */
static const struct ch_def defs[] = {
    { "chip_lores6",       203, BH_KEEPDMA, ch_read,        prep_lores6,    post_contended, 0,            CH_READ,                       "byte"  },
    { "chip_hires4",       204, BH_KEEPDMA, ch_read,        prep_hires4,    post_contended, 0,            CH_READ,                       "byte"  },
    { "copper_load",       205, BH_KEEPDMA, ch_read,        prep_copper,    post_contended, 0,            CH_READ,                       "byte"  },
    { "irq_flood",         206, 0,          ch_irq,         0,              0,              vf_irq,       1,                             "irq"   },
    { "blit_copy",         207, 0,          ch_blit_copy,   0,              0,              0,            2UL * BLIT_W * BLIT_H,         "byte"  },
    { "blit_fill",         208, 0,          ch_blit_fill,   0,              0,              0,            2UL * BLIT_W * BLIT_H,         "byte"  },
    { "blit_cpu",          209, 0,          ch_blit_cpu,    0,              0,              0,            2UL * BLIT_W * BLIT_H,         "byte"  },
    { "blit_cookie",       213, 0,          ch_blit_cookie, 0,              0,              0,            COOKIE_BYTES,                  "byte"  },
    { "blit_line",         214, 0,          ch_blit_line,   prep_blit_line, 0,              vf_blit_line, (ULONG)LINE_N * (LINE_DX + 1), "pixel" },
    { "audio_load",        215, 0,          ch_audio,       0,              0,              0,            CH_READ,                       "byte"  },
    /* last: it overwrites the read buffer with zeroes */
    { "chip_write_lores6", 216, BH_KEEPDMA, ch_write,       prep_wlores6,   post_contended, vf_wlores6,   CH_READ,                       "byte"  },
};

void amt_run_bench_chip(void)
{
    struct bh_blk b;
    UWORD blten = (UWORD)(CREG(R_DMACONR) & 0x0040);
    unsigned i;

    chip = amt_chip_pool();
    bh_begin();
    build();
    for (i = 0; i < sizeof defs / sizeof defs[0]; i++) {
        const struct ch_def *d = &defs[i];
        b.name = d->name;
        b.tier = "chip";
        b.id = d->id;
        b.flags = d->flags;
        b.run = d->fn;
        b.ctx = 0;
        b.prep = d->prep;
        b.post = d->post;
        b.verify = d->verify;
        b.per = d->per;
        b.unit = d->unit;
        b.mem = "chip";
        b.kset = 0;
        if (d->fn == ch_irq) {
            b.mem = 0;
            CREG(R_INTENA) = 0x0010;
            CREG(R_INTREQ) = 0x0010;
            amt_irq_hook[3] = irq_hook;
            CREG(R_INTENA) = 0x8010;                        /* SET | COPER */
        }
        bh_run(&b);
        if (d->fn == ch_irq) {
            CREG(R_INTENA) = 0x0010;
            CREG(R_INTREQ) = 0x0010;
            amt_irq_hook[3] = 0;
        }
        screen_bare(1);
    }
    blit_wait();
    if (!blten)
        CREG(R_DMACON) = 0x0040;
    bh_end();
}
