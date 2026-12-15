# misc_hw_os (module 24, AMT_PH_OS): Zorro autoconfig consistency

OS-phase partner of `misc_hw` (module 19; see [misc_hw.md](misc_hw.md)). Walks
`expansion.library`'s `ConfigDev` list (`FindConfigDev`, read only) and exec's `MemList`, and
checks every board against the AutoConfig rules (`libraries/configregs.h`, `libraries/configvars.h`,
Zorro III technical specification). Shut-up boards (`CDF_SHUTUP`) have no configured address and
are only type/flag/size-checked.

One case per rule over all boards. A failing case lists the offending boards (`man`, `prod`,
`type`, `flags`, `cd_flags`, `addr`, `size`, `phys`).

| case | intent | rule (reference) | a failure usually means |
|---|---|---|---|
| `zorro_boards` | diagnostic list of boards and memory headers (`ctx`); `skip` when `expansion.library` V33+ is unavailable or no autoconfig boards are present | `FindConfigDev` / exec `MemList` | - |
| `zorro_type` | `er_Type` bits 7-6 = 11 (Zorro II) or 10 (Zorro III) | `configregs.h` `ERT_TYPEMASK` | bad autoconfig ROM data; on UAE-family emulators the boot ROM's synthetic `ConfigDev` (2011/4, `er_Type` `$01`, `filesys.asm` `AddConfigDev`) |
| `zorro_flags` | Zorro II: `er_Flags` bits 5-0 = 0; Zorro III: bit 4 (`ERFF_ZORRO_III`) = 1 | `configregs.h` `ERFF_EXTENDED`/`ERFF_ZORRO_III`/sub-size | emulated board ROM flags inconsistent with its bus type |
| `zorro_reserved03` | `er_Reserved03` = 0 (`$FF` as read from the inverted board ROM) | `configregs.h` | reserved `ExpansionRom` byte 3 is non-zero |
| `zorro_manufacturer` | `er_Manufacturer` is an assigned id (not 0 and not `$FFFF`) | AutoConfig | board ROM reads as all-0 or all-1 (bus or decode problem) |
| `zorro_size` | `cd_BoardSize` matches the size code (`er_Type` bits 2-0, Zorro III `EXTENDED` table if set), or the Zorro III sub-size; a Zorro III board below 16 MB (Zorro II size table) may also be recorded as 16 MB (`expansion.library`'s minimum Zorro III slot, KS 40.68: Piccolo/Spectrum/Retina Z3) | `configregs.h`, Zorro III spec | configured board size does not match the `ExpansionRom` size code |
| `zorro_address_range` | Zorro II in `$200000-$9FFFFF` or `$E90000-$EFFFFF`; Zorro III in `$10000000-$7FFFFFFF` (or a Zorro II space) | `E_MEMORYBASE`, `E_EXPANSIONBASE`, `EZ3_CONFIGAREA` | configured board lies outside the address space of its bus type |
| `zorro_alignment` | board address is a multiple of its physical size, counted from `$200000` in the Zorro II 8 MB space (`expansion.library` places a 4 MB board at `$200000`) | AutoConfig decoding | board placed at an address its size code cannot decode |
| `zorro_no_overlap` | no two configured boards overlap | AutoConfig | two configured boards share addresses |
| `zorro_mem_overlap` | every `MemHeader` region `[mh_Lower, mh_Upper)` lies inside one `ERTF_MEMLIST` board or outside all boards (AROS keeps `MEMF_KICK` headers for the ROM) | exec `MemList` / `ERTF_MEMLIST` | memory list node overlaps an I/O board or another board that does not own it |
| `zorro_memlist` | every configured `ERTF_MEMLIST` board (without `CDF_BADMEMORY`) has a `MemHeader` inside it (`skip` if none, or on AROS where Z3 RAM is not linked into `MemList` when the bootblock runs) | `ERTF_MEMLIST` | `expansion.library` did not link the board's RAM (failed memory test or wrong size) |
| `zorro_diag_vector` | `ERTF_DIAGVALID`: `er_InitDiagVec < cd_BoardSize` | `configregs.h` `DiagArea` | `DiagArea` offset points outside the board |
