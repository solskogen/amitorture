/* bench_score: the summary at the end of the bench disk (docs/BENCH.md
 * "Score"). It runs nothing itself: it reads the results of the blocks
 * that ran before it (bh_result), turns them into absolute rates with the
 * guest's own clock, reports them as one `score` record and shows them on
 * the screen. No reference machine: every number is a rate (DMIPS = VAX
 * 11/780 Dhrystones, 1757 per second), a bandwidth or a time. "FPU Mops"
 * is the dependent-chain FADD/FMUL rate (not a MFLOPS mix); "read MB/s"
 * is MOVEM.L reads with the data cache off, 10^6 bytes per second. */
#include "harness.h"
#include "screen.h"

AMT_MODULE(bench_score, 44, AMT_PH_BARE, 0, 0, 0);

typedef unsigned long long U64;

/* operations per second from a result, 0 if there is none */
static U64 rate(const char *name, const char *kset, int *st)
{
    ULONG n, best, per;
    U64 ops;
    *st = bh_result(name, kset, &n, &best, &per);
    if ((*st != 1 && *st != 2) || !best)
        return 0;
    ops = (U64)per * n;
    return ops / best * amt_cck_hz() + ops % best * amt_cck_hz() / best;
}

/* harmonic mean 2*a*b / (a+b) without 64-bit overflow */
static U64 harmonic(U64 a, U64 b)
{
    int sh = 0;
    U64 d, n, q;
    if (a > b) {
        U64 t = a;
        a = b;
        b = t;
    }
    while (a > 0x7fffffffULL) {
        a >>= 1;
        b >>= 1;
        sh++;
    }
    if (b > 0xffffffffffffffffULL - a)
        return (2 * a - 1) << sh;
    d = a + b;
    n = 2 * a * a;
    q = n / d;
    if (q * d < n)
        q++;
    return (2 * a - q) << sh;
}

/* tenths of a ns per operation, 0 if there is none */
static ULONG ns10(const char *name)
{
    ULONG n, best, per, hz;
    U64 ops, t10;
    int st = bh_result(name, 0, &n, &best, &per);
    if ((st != 1 && st != 2) || !n || !per)
        return 0;
    ops = (U64)per * n;
    hz = amt_cck_hz();
    t10 = (U64)(best / hz) * 10000000000ULL + (U64)(best % hz) * 10000000000ULL / hz;
    return (ULONG)((t10 + ops / 2) / ops);
}

#define LINE_CAP 80

struct linebuf {
    char *p;
    char *end;
};

static void lb_init(struct linebuf *b, char *buf, unsigned cap)
{
    b->p = buf;
    b->end = buf + cap - 1;
    *b->p = 0;
}

static void lb_ch(struct linebuf *b, char c)
{
    if (b->p < b->end) {
        *b->p++ = c;
        *b->p = 0;
    }
}

static void lb_str(struct linebuf *b, const char *s)
{
    while (*s && b->p < b->end)
        *b->p++ = *s++;
    *b->p = 0;
}

static void lb_u(struct linebuf *b, ULONG v)
{
    char tmp[12];
    amt_utoa(tmp, v);
    lb_str(b, tmp);
}

/* v / 100 with two decimals, v / 10 with one */
static void lb_fix(struct linebuf *b, ULONG v, int dec)
{
    ULONG s = dec == 2 ? 100 : 10, f = v % s;
    lb_u(b, v / s);
    lb_ch(b, '.');
    if (dec == 2)
        lb_ch(b, (char)('0' + f / 10));
    lb_ch(b, (char)('0' + f % 10));
}

static char l0[LINE_CAP], l1[LINE_CAP], l2[LINE_CAP], l3[LINE_CAP];

void amt_run_bench_score(void)
{
    U64 dh, fa, fm, r;
    ULONG dmips = 0, fmops = 0, mbs[3], off, hit, walk, flt, pfa, pt;
    long hit_pct = 0;
    int st, sa, sm, i, have_hit;
    const char *kset = "k020";
    static const char *const memn[3] = { "mem_read_chip", "mem_read_fast", "mem_read_rom" };
    static const char *const memk[3] = { "chip_mbs_x100", "fast_mbs_x100", "rom_mbs_x100" };
    static const char *const meml[3] = { " chip ", " fast ", " rom " };
    struct linebuf lb;

    dh = rate("dhrystone", kset, &st);
    if (!dh) {
        kset = "k000";
        dh = rate("dhrystone", kset, &st);
    }
    if (dh)
        dmips = (ULONG)(dh * 100 / 1757);
    fa = rate("fadd", 0, &sa);
    fm = rate("fmul", 0, &sm);
    if (fa && fm)
        fmops = (ULONG)(harmonic(fa, fm) / 10000);
    for (i = 0; i < 3; i++) {
        r = rate(memn[i], 0, &st);
        mbs[i] = (ULONG)(r / 10000);
    }
    off = ns10("mmu_off");
    hit = ns10("mmu_hit");
    walk = ns10("mmu_walk");
    flt = ns10("mmu_fault");
    pfa = ns10("mmu_pflusha");
    pt = ns10("mmu_ptest");
    if (!pt)
        pt = ns10("mmu_plpa");
    have_hit = off && hit;
    if (have_hit)
        hit_pct = (long)(((long long)hit - (long long)off) * 1000 / (long long)off);

    json_begin("bench");
    json_str("ev", "score");
    if (dmips) {
        json_int("dmips_x100", (long)dmips);
        json_str("dhry_kset", kset);
    }
    if (fmops)
        json_int("fpu_mops_x100", (long)fmops);
    for (i = 0; i < 3; i++)
        if (mbs[i])
            json_int(memk[i], (long)mbs[i]);
    if (have_hit)
        json_int("mmu_hit_pct_x10", hit_pct);
    if (walk && hit)
        json_int("mmu_miss_ns_x10", (long)walk - (long)hit);
    if (flt)
        json_int("mmu_fault_ns", (long)(flt / 10));
    if (pfa)
        json_int("mmu_pflusha_ns_x10", (long)pfa);
    if (pt)
        json_int("mmu_ptest_ns_x10", (long)pt);
    json_end();

    lb_init(&lb, l0, sizeof l0);
    lb_str(&lb, "DMIPS ");
    if (dmips)
        lb_fix(&lb, dmips, 2);
    else
        lb_str(&lb, "?");
    lb_str(&lb, "  FPU Mops ");
    if (fmops)
        lb_fix(&lb, fmops, 2);
    else
        lb_str(&lb, AMT_FPU() == AMT_FPU_NONE ? "none" : "?");

    lb_init(&lb, l1, sizeof l1);
    lb_str(&lb, "read MB/s");
    for (i = 0; i < 3; i++) {
        lb_str(&lb, meml[i]);
        if (mbs[i])
            lb_fix(&lb, mbs[i] / 10, 1);
        else
            lb_str(&lb, i == 1 && amt_any_pool_on_chip_bus() ? "-" : "?");
    }

    if (!off) {
        lb_init(&lb, l2, sizeof l2);
        lb_str(&lb, "MMU none or skipped");
        l3[0] = 0;
    } else {
        lb_init(&lb, l2, sizeof l2);
        lb_str(&lb, "MMU hit ");
        if (have_hit) {
            ULONG ah;
            if (hit_pct < 0) {
                lb_ch(&lb, '-');
                ah = (ULONG)(-(hit_pct + 1)) + 1;
            } else {
                lb_ch(&lb, '+');
                ah = (ULONG)hit_pct;
            }
            lb_fix(&lb, ah, 1);
            lb_str(&lb, "%");
        } else
            lb_str(&lb, "?");
        lb_str(&lb, " miss ");
        if (walk > hit && hit)
            lb_u(&lb, (walk - hit + 5) / 10);
        else
            lb_str(&lb, "?");
        lb_str(&lb, "ns fault ");
        if (flt)
            lb_fix(&lb, (flt + 500) / 1000, 1);
        else
            lb_str(&lb, "?");
        lb_str(&lb, "us");

        lb_init(&lb, l3, sizeof l3);
        lb_str(&lb, "    pflusha ");
        if (pfa)
            lb_u(&lb, (pfa + 5) / 10);
        else
            lb_str(&lb, "?");
        lb_str(&lb, "ns ptest ");
        if (pt)
            lb_u(&lb, (pt + 5) / 10);
        else
            lb_str(&lb, "?");
        lb_str(&lb, "ns");
    }
    screen_bench(0, l0, 0, 0);
    screen_bench(1, l1, 0, 0);
    screen_bench(2, l2, 0, 0);
    if (l3[0])
        screen_bench(3, l3, 0, 0);
}
