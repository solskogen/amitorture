/* Temporary probe: fills struct amt_probe from exec only (AttnFlags, MemList).
 * The Makefile builds this file only when disk/probe/probe.c does not exist. */
#include <proto/exec.h>
#include <exec/memory.h>
#include "rt.h"
#include "../probe/probe.h"

void amt_probe(struct amt_probe *p)
{
    UWORD a = SysBase->AttnFlags;
    struct MemHeader *mh;
    ULONG id, i;
    UBYTE *z = (UBYTE *)p;

    for (i = 0; i < sizeof(*p); i++)
        z[i] = 0;

    if (a & AFF_68060) {
        p->cpu = "68060"; p->cpu_id = AMT_CPU_68060; p->cpu_family = 60;
    } else if (a & AFF_68040) {
        p->cpu = "68040"; p->cpu_id = AMT_CPU_68040; p->cpu_family = 40;
    } else if (a & AFF_68030) {
        p->cpu = "68030"; p->cpu_id = AMT_CPU_68030; p->cpu_family = 30;
    } else if (a & AFF_68020) {
        p->cpu = "68020"; p->cpu_id = AMT_CPU_68020; p->cpu_family = 20;
    } else if (a & AFF_68010) {
        p->cpu = "68010"; p->cpu_id = AMT_CPU_68010; p->cpu_family = 10;
    } else {
        p->cpu = "68000"; p->cpu_id = AMT_CPU_68000; p->cpu_family = 0;
    }
    p->cpu_rev = -1;
    if ((a & AFF_68060) && (a & AFF_FPU40)) {
        p->fpu = "68060"; p->fpu_id = AMT_FPU_68060;
    } else if ((a & AFF_68040) && (a & AFF_FPU40)) {
        p->fpu = "68040"; p->fpu_id = AMT_FPU_68040;
    } else if (a & AFF_68882) {
        p->fpu = "68882"; p->fpu_id = AMT_FPU_68882;
    } else if (a & AFF_68881) {
        p->fpu = "68881"; p->fpu_id = AMT_FPU_68881;
    } else {
        p->fpu = "none"; p->fpu_id = AMT_FPU_NONE;
    }
    p->fpu_frame = 0;
    p->mmu = 0;
    p->addr24 = (a & AFF_68020) ? 0 : 1;
    p->addr24_known = 0;
    p->vbr = 0;
    p->cacr = 0;
    p->exec_attn = a;
    p->kick_ver = SysBase->LibNode.lib_Version;
    p->kick_rev = SysBase->SoftVer;
    p->rom_base = (ULONG)SysBase->LibNode.lib_IdString >= 0xfc0000UL && p->kick_ver < 36
                  ? 0xfc0000UL : ((ULONG)SysBase->LibNode.lib_IdString & 0xfff80000UL);

    id = (CREG(R_VPOSR) >> 8) & 0x7f;
    p->agnus_id = id;
    p->ecs_agnus = (id & 0x20) ? 1 : 0;
    p->denise_id = 0xffff;   /* not probed by the stub */
    p->ecs_denise = 0;
    p->chipset = (id & 0x22) == 0x22 ? "AGA" : p->ecs_agnus ? "ECS" : "OCS";
    p->pal = SysBase->VBlankFrequency != 60;

    p->n_how = 0;
    p->how[p->n_how++] = "stub:attnflags";
    p->how[p->n_how++] = "stub:vposr";

    p->n_mem = 0;
    Forbid();
    for (mh = (struct MemHeader *)SysBase->MemList.lh_Head;
         mh->mh_Node.ln_Succ && p->n_mem < AMT_PROBE_MEM_MAX;
         mh = (struct MemHeader *)mh->mh_Node.ln_Succ) {
        struct amt_probe_mem *m = &p->mem[p->n_mem++];
        m->name = mh->mh_Node.ln_Name;
        m->lower = (ULONG)mh->mh_Lower;
        m->upper = (ULONG)mh->mh_Upper;
        m->attr = mh->mh_Attributes;
        m->free = mh->mh_Free;
    }
    Permit();
    p->n_boards = 0;
}

void amt_probe_with_claims(struct amt_probe *p, int retain_boards)
{
    (void)retain_boards;
    amt_probe(p);
}

void amt_probe_release_boards(struct amt_probe *p)
{
    if (!p)
        return;
    p->board_library = 0;
    p->board_list = 0;
}

int amt_probe_json(const struct amt_probe *p, char *buf, int len)
{
    (void)p;
    if (len < 3) {
        if (len > 0)
            buf[0] = 0;
        return -1;
    }
    buf[0] = '{';
    buf[1] = '}';
    buf[2] = 0;
    return 2;
}
