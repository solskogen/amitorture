/* uaesnd (the UAE sound board, manufacturer 6502, product 2): register
 * offsets and the sample-set writer, shared by expsound (the board's own
 * tests) and paula (a Paula channel mixed with a uaesnd stream). The
 * interface is specified in the comment block of Amiberry's sndboard.cpp.
 * Board access goes through the exact-width accessors of expsound_hw.h. */
#ifndef UAESND_HW_H
#define UAESND_HW_H

#include "expsound_hw.h"

#define UAESND_MAN        6502
#define UAESND_PROD       2

#define UAESND_RAM_OFFSET 0x0090   /* .L board RAM offset */
#define UAESND_RAM_SIZE   0x0094   /* .L board RAM size */
#define UAESND_CAPS       0x0098   /* .L capability bit mask */
#define UAESND_ALLOC      0x00e0   /* .L allocated streams mask: a stream plays only once allocated */
#define UAESND_ENABLE     0x00f0   /* .L stream enable mask */
#define UAESND_INTENA     0x00f4   /* .L stream master interrupt enable mask */
#define UAESND_INTREQ     0x00f8   /* .L stream master interrupt request mask */
#define UAESND_STREAM0    0x0100   /* stream 1 register block */
#define UAESND_STREAM1    0x0200   /* stream 2 register block */
#define UAESND_S_SETPTR   0x0080   /* .L sample set pointer: non-zero starts, 0 stops */
#define UAESND_S_STATUS   0x0093   /* .B bit 0: playing */

/* Capability bits ($0098.L) */
#define UAESND_CAP_24_32BIT      (1UL << 0)
#define UAESND_CAP_MONO_HPAN     (1UL << 1)
#define UAESND_CAP_DIAGNOSTICS   (1UL << 2)
#define UAESND_CAP_CAPTURE       (1UL << 3)
#define UAESND_CAP_CAPTURE_BLOCK (1UL << 4)

/* Diagnostics info offsets ($009C..$00C0, valid when UAESND_CAP_DIAGNOSTICS set) */
#define UAESND_DIAG_VERSION        0x009c   /* .L diagnostics block version (1) */
#define UAESND_DIAG_INVALID_SET    0x00a0   /* .L invalid sample set count */
#define UAESND_DIAG_ALLOC_FAIL     0x00a4   /* .L host stream allocation failure count */
#define UAESND_DIAG_START_COUNT    0x00a8   /* .L stream start count */
#define UAESND_DIAG_STOP_COUNT     0x00ac   /* .L stream stop count */
#define UAESND_DIAG_STREAM_IRQS    0x00b0   /* .L stream IRQ count */
#define UAESND_DIAG_TIMER_IRQS     0x00b4   /* .L timer IRQ count */
#define UAESND_DIAG_LAST_ERROR     0x00b8   /* .L last error code */
#define UAESND_DIAG_CAPTURE_FRAMES 0x00bc   /* .L captured frame count (info+60) */
/* Note: info+64 (capture_dropped_bytes) sits at $00C0, which is shadowed by
 * UAESND_CAPTURE_DATA on boards implementing the capture FIFO registers. */
#define UAESND_DIAG_CAPTURE_DROPS  0x00c0

/* Last error codes ($00B8.L) */
#define UAESND_ERR_NONE                  0UL
#define UAESND_ERR_INVALID_SET           1UL
#define UAESND_ERR_STREAM_ALLOC          2UL
#define UAESND_ERR_CAPTURE_BLOCK_ADDRESS 3UL

/* Capture FIFO registers ($00C0..$00DC, UAESND_CAP_CAPTURE) */
#define UAESND_CAPTURE_DATA      0x00c0   /* .B/.W/.L capture FIFO data (S16BE stereo) */
#define UAESND_CAPTURE_OVERRUNS  0x00c4   /* .L capture overrun count */
#define UAESND_CAPTURE_INTREQ    0x00c8   /* .L capture interrupt request (write 0 to ack) */
#define UAESND_CAPTURE_THRESHOLD 0x00cc   /* .L capture interrupt threshold in bytes */
#define UAESND_CAPTURE_CONTROL   0x00d0   /* .L bit 0: enable, bit 1: IRQ enable */
#define UAESND_CAPTURE_STATUS    0x00d4   /* .L bit 0: unavailable, bit 1: active, bit 2: overrun */
#define UAESND_CAPTURE_FREQUENCY 0x00d8   /* .L capture frequency in Hz */
#define UAESND_CAPTURE_AVAILABLE 0x00dc   /* .L capture bytes available in FIFO */

#define UAESND_CAPTURE_CTL_ENABLE     1UL
#define UAESND_CAPTURE_CTL_IRQ_ENABLE 2UL

#define UAESND_CAPTURE_ST_UNAVAILABLE 1UL
#define UAESND_CAPTURE_ST_ACTIVE      2UL
#define UAESND_CAPTURE_ST_OVERRUN     4UL

/* Capture block-copy registers ($0900..$090C, UAESND_CAP_CAPTURE_BLOCK) */
#define UAESND_CAPTURE_BLK_ADDRESS  0x0900   /* .L destination address */
#define UAESND_CAPTURE_BLK_FRAMES   0x0904   /* .L requested stereo frames */
#define UAESND_CAPTURE_BLK_DONE     0x0908   /* .L completed stereo frames */
#define UAESND_CAPTURE_BLK_COMMAND  0x090c   /* .L command (write 1 to copy) */
#define UAESND_CAPTURE_BLK_CMD_COPY 1UL

/* The RAM offset and size the specification gives: 32 KB at $8000 on the
 * Z2 board, 8 MB at $800000 on the Z3 board. */
static inline ULONG uaesnd_ram_expected(ULONG board_size)
{
    return board_size > 0x10000 ? 0x800000UL : 0x8000UL;
}

/* Writes a 48-byte sample set with explicit channel/format/panning fields at
 * ram + so and returns its address. */
static inline ULONG uaesnd_set_write_ex(ULONG ram, ULONG so, ULONG data, LONG len, ULONG freq, ULONG rep,
                                        LONG replen, UWORD repcnt, UWORD flags, UBYTE ch, UBYTE bitmode,
                                        UBYTE intr, UBYTE chmode, WORD panx, WORD pany)
{
    volatile UBYTE *p = (volatile UBYTE *)(ram + so);
    int i;
    for (i = 0; i < 48; i += 4)
        es_wl((volatile ULONG *)(p + i), 0);
    es_ww((volatile UWORD *)(p + 0), flags);
    es_ww((volatile UWORD *)(p + 2), 0);
    es_wl((volatile ULONG *)(p + 4), data);
    es_wl((volatile ULONG *)(p + 8), (ULONG)len);
    es_wl((volatile ULONG *)(p + 12), freq);
    es_wl((volatile ULONG *)(p + 16), rep);
    es_wl((volatile ULONG *)(p + 20), (ULONG)replen);
    es_ww((volatile UWORD *)(p + 24), repcnt);
    es_ww((volatile UWORD *)(p + 26), 0x2000);   /* volume 8192/32768 */
    es_wl((volatile ULONG *)(p + 28), 0);         /* next: none */
    es_wb(p + 32, ch);
    es_wb(p + 33, bitmode);
    es_wb(p + 34, intr);
    es_wb(p + 35, chmode);
    es_ww((volatile UWORD *)(p + 36), (UWORD)panx);
    es_ww((volatile UWORD *)(p + 38), (UWORD)pany);
    return ram + so;
}

/* Writes a 48-byte sample set (8-bit signed mono, volume 8192/32768, no
 * next set) at ram + so and returns its address. */
static inline ULONG uaesnd_set_write(ULONG ram, ULONG so, ULONG data, LONG len, ULONG freq, ULONG rep,
                                     LONG replen, UWORD repcnt, UWORD flags, UBYTE intr)
{
    return uaesnd_set_write_ex(ram, so, data, len, freq, rep, replen, repcnt, flags, 1, 0x40, intr, 0, 0, 0);
}

#endif
