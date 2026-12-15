# memory_os (module 25, AMT_PH_OS): per-region memory block allocation

OS-phase partner of `memory` (module 21; see [memory.md](memory.md)). While exec is alive,
`memory_os` walks `ExecBase->MemList` and, for every RAM region, allocates 2 KB test blocks
centred on a 64 KB boundary (Amiberry's `mem_banks` granularity), on an odd 32 KB boundary,
and — when the region spans one — on a 16 MB boundary. It uses `AllocAbs()` at addresses found
free in the region's own free-chunk list, falling back to one plain `Allocate()` block when no
free 64 KB boundary exists. On CLI return the runtime frees all blocks (`FreeMem` for `AllocAbs`,
`Deallocate` with the original base, size and owning `MemHeader` for the fallback); default halt
retains them with the live mailbox.

Region kinds (from the address map and expansion board list): `chip` (`MEMF_CHIP` below `$200000`),
`slow` (`$C00000-$DBFFFF`), `z2` (Zorro II / `$200000-$9FFFFF`), `z3` (autoconfig board at or above
`$01000000`), `mbram` (`$07000000-$07FFFFFF`, A3000/A4000 motherboard RAM), `hifast` (non-autoconfig
RAM at or above `$08000000`), `other`. Repeated kinds receive a numeric suffix (`z32`, ...).
`rom` denotes a `MemHeader` that is neither `MEMF_CHIP` nor `MEMF_FAST` (e.g. AROS ROM entries in
the MemList).

| case | intent | rule (manual) | a failure usually means |
|---|---|---|---|
| `chip_alloc`, `slow_alloc`, `z2_alloc`, `z3_alloc`, `mbram_alloc`, `hifast_alloc`, `other_alloc`, `<kind>_alloc` | allocates a 2 KB test block in the region for the `memory` module; `ctx` lists `lower`, `upper`, `attr`, and `undef_*` boundary-block flags (excluded from fingerprints) | exec `MemList` / `AllocAbs` / `Allocate` | `untestable`: region is full or too fragmented for a 2 KB block |
| `rom_alloc` | skips non-RAM `MemHeader` entries (neither `MEMF_CHIP` nor `MEMF_FAST`, e.g. AROS ROMs) | exec `MemList` | always `skip` |
| `module` | registers the OS-return cleanup callback (`amt_on_return`) before allocating blocks | runtime cleanup registration | `untestable`: no slot available for OS-return memory cleanup |
