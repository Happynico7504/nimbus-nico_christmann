.3ds

.open "code.bin", "build/patched_code.bin", 0x100000

; CENTER (Badge Arcade) crash fix: FUN_002e9a44, a comparator used when
; PrizeCollectionMgr sorts the this+0x64 prize/collection-book list on
; startup, unconditionally dereferences each item's sub-record pointer
; (item+8) without checking it for NULL. When that pointer is unset for
; either item being compared, the console crashes with a data abort
; (FAR=0x4, Access type: Read) - confirmed against three independent real
; crash dumps/screens (two players, Discord reports 2026-11/12), all with
; PC inside this exact function and the dereferenced register holding 0.
; See memory project_center_crash_null_comparator for the full root-cause
; trace (Ghidra-confirmed decompile, caller/list tracing, etc).
;
; Fix: redirect the function's entry to a small cave in .text's own
; already-reserved tail padding (real .text content ends at 0x2d79ac;
; the exheader declares a max-pages region through 0x2d8000, leaving
; 1620 bytes of genuine, execute-permitted, currently-zero slack - no
; exheader changes needed). The cave re-derives both items' sort keys,
; treating a missing sub-record's key as 0 instead of dereferencing it,
; then rejoins the original function unchanged at 0x2e9a54 ("cmp r2, r3").
; Every other byte of the comparator (and the rest of the binary) is
; untouched - only 40 bytes differ from stock in the whole 3.5MB file.
;
; Derived and verified against a real dump of title 0004000E00153600
; (the Badge Arcade *update* NCCH, v5.1.0 - the system always shows the
; base title ID 0004000000153600 in crash screens, but runs the update's
; code once installed, which is what all three crashes matched byte-for-
; byte). Per the mint patch's own note, Nintendo does not recompile .code
; per region - only RomFS differs - so this offset is expected to apply
; identically to every region's installed update.

.org 0x2e9a44
  .byte 0xd8, 0xb7, 0x03, 0xea   ; b 0x3d79ac

; Gap closed 2026-12-23: broadened both null checks below the same way as the
; site #2/#5 gaps (see those comments) - reject any pointer below 0x1000, not
; just exactly 0, since the sub-record pointer has now been confirmed twice
; to sometimes be a small garbage value instead of a clean NULL.
.org 0x3d79ac
  .byte 0x08, 0x20, 0x90, 0xe5   ; ldr r2, [r0, #8]
  .byte 0x10, 0x0c, 0x52, 0xe3   ; cmp r2, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo a_null
  .byte 0x04, 0x30, 0x92, 0xe5   ; ldr r3, [r2, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b got_a
  ; a_null:
  .byte 0x00, 0x30, 0xa0, 0xe3   ; mov r3, #0
  ; got_a:
  .byte 0x08, 0x20, 0x91, 0xe5   ; ldr r2, [r1, #8]
  .byte 0x10, 0x0c, 0x52, 0xe3   ; cmp r2, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo b_null
  .byte 0x04, 0x20, 0x92, 0xe5   ; ldr r2, [r2, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b got_b
  ; b_null:
  .byte 0x00, 0x20, 0xa0, 0xe3   ; mov r2, #0
  ; got_b:
  .byte 0x1c, 0x48, 0xfc, 0xea   ; b 0x2e9a54

; Second instance of the same underlying defect, hit during the "updating data"
; step (not the sort above): FUN_002f1c88's item-filter loop enumerates the
; same this+0x64 list and unconditionally dereferences item->+8->+4 to compute
; a filter key, with no null check - confirmed against a real crash dump after
; the comparator fix above actually started working (FAR=0x4, PC=0x2f1f98,
; R1=0, LR=0x2f1d34 - previously this reportedly manifested as an infinite
; hang instead of a crash, apparently because some Luma versions turn certain
; hangs into this same crash). The loop already treats a filter-function
; return of nonzero as "reject this item, try the next index" (b 0x2f2198) -
; when the sub-record pointer is null, take that same reject path instead of
; dereferencing it or calling the filter function at all.
;
; Gap found 2026-12-20: a real crash dump (FAR=0x1fd, PC=0x3d79e8, R1=0x1f9,
; three identical crash-looped dumps in ~20 minutes on one console) showed
; the sub-record pointer isn't always a clean NULL here - it can also be a
; small nonsense value (0x1f9) that isn't a valid pointer either, but that
; "cmp r1, #0 / beq" doesn't catch, so it fell through to the dereference and
; faulted on the unmapped low address anyway. Broadened the guard to reject
; any pointer below 0x1000 (no genuine 3DS heap/static pointer is ever that
; low) instead of exactly 0, same reject path either way.
.org 0x2f1f98
  .byte 0x90, 0x96, 0x03, 0xea   ; b 0x3d79e0

.org 0x3d79e0
  .byte 0x10, 0x0c, 0x51, 0xe3   ; cmp r1, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo do_reject
  .byte 0x04, 0x10, 0x91, 0xe5   ; ldr r1, [r1, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b rejoin
  ; do_reject:
  .byte 0xe8, 0x69, 0xfc, 0xea   ; b 0x2f2198
  ; rejoin:
  .byte 0x68, 0x69, 0xfc, 0xea   ; b 0x2f1f9c

; Third instance of the same underlying defect, hit entering the Crane Hall
; (not the sort or the "updating data" filter loop above): FUN_002c92d8, a
; visitor that dispatches to several optional sub-object fields on an item
; (this+0x3c/+0x48/+0x54/+0x60, each already null-checked before its virtual
; call), finally calls a virtual method through *(item+8) with NO null check
; - unlike the other four fields. Confirmed against a real crash dump
; (FAR=0x0, PC=0x2c9364, R0=0, LR=0x2c9354) - the dereferenced pointer here is
; the sub-record pointer itself (not +4 of it), so it crashes on offset 0.
; Treat a null sub-record the same way the other four optional fields are
; already treated: skip the virtual call entirely and fall through.
.org 0x2c9364
  .byte 0xa5, 0x39, 0x04, 0xea   ; b 0x3d7a00

; Gap closed 2026-12-23: broadened the same way as site #2/#5 (see those
; comments) - note the branch offset to do_skip is unchanged (+2 instructions
; ahead still lands on do_skip), only the comparison and condition changed.
.org 0x3d7a00
  .byte 0x10, 0x0c, 0x50, 0xe3   ; cmp r0, #0x1000
  .byte 0x02, 0x00, 0x00, 0x3a   ; blo do_skip
  .byte 0x00, 0x10, 0x90, 0xe5   ; ldr r1, [r0]
  .byte 0x00, 0x20, 0x91, 0xe5   ; ldr r2, [r1]
  .byte 0x00, 0x00, 0x00, 0xea   ; b rejoin
  ; do_skip:
  .byte 0x56, 0xc6, 0xfb, 0xea   ; b 0x2c9374
  ; rejoin:
  .byte 0x52, 0xc6, 0xfb, 0xea   ; b 0x2c9368

; Fourth instance of the same underlying defect, hit "after completing a run"
; (crane game result, likely a prize-ownership/sort check): a binary search
; over the same this+0x64 list computes its comparison key the exact same way
; as the original startup-sort comparator (*(int*)(*(int*)(item+8)+4)), with
; no null check. Confirmed against a real crash dump: FAR=0x4, PC=0x258c28,
; LR=0x2e2754 - the LR lands inside a *different* caller than any of the
; previous three fixes, confirming this is genuinely a separate consumer, not
; a duplicate report of one already fixed. Same treatment as the original
; comparator fix: a missing sub-record's key is treated as 0 instead of being
; dereferenced.
.org 0x258c28
  .byte 0x7c, 0xfb, 0x05, 0xea   ; b 0x3d7a20

; Gap closed 2026-12-23: broadened the same way as site #2/#5 (see those
; comments).
.org 0x3d7a20
  .byte 0x10, 0x0c, 0x58, 0xe3   ; cmp r8, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo null_case
  .byte 0x04, 0x80, 0x98, 0xe5   ; ldr r8, [r8, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b rejoin
  ; null_case:
  .byte 0x00, 0x80, 0xa0, 0xe3   ; mov r8, #0
  ; rejoin:
  .byte 0x7c, 0x04, 0xfa, 0xea   ; b 0x258c2c

; Fifth instance found 2026-12-23, confirmed via a real crash dump on the
; patches-v3.9.1 build (so the first four fixes above are not the cause -
; genuinely separate consumer, different LR than any of the first four):
; a shared helper around 0x2f2488 that, after validating an item via a call
; to FUN_002457a4, still unconditionally dereferences the SAME item+8
; sub-record pointer at +4 (*(item+8)+4) to build an argument struct for a
; follow-up call, with no null check. Confirmed: FAR=0x4, PC=0x2f2488, R0=0.
; Same treatment as the original comparator/binary-search fixes: a missing
; sub-record's key is treated as 0 instead of being dereferenced.
.org 0x2f2488
  .byte 0x70, 0x95, 0x03, 0xea   ; b 0x3d7a50

; Gap found and closed 2026-12-23: a real crash dump (FAR=0x5, PC=0x3d7a58 -
; inside this exact cave, R0=0x1) proved the item+8 pointer reaching this
; site can also be a small garbage value, same gap class as site #2's -
; broadened the same way (see that comment above).
.org 0x3d7a50
  .byte 0x10, 0x0c, 0x50, 0xe3   ; cmp r0, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo null_case
  .byte 0x04, 0x30, 0x90, 0xe5   ; ldr r3, [r0, #4]
  .byte 0x8a, 0x6a, 0xfc, 0xea   ; b rejoin
  ; null_case:
  .byte 0x00, 0x30, 0xa0, 0xe3   ; mov r3, #0
  ; rejoin:
  .byte 0x88, 0x6a, 0xfc, 0xea   ; b 0x2f248c

; Sixth instance found 2026-12-23, a DIFFERENT defect exposed only once the
; patches-v3.9.1 broadened guard (site #2) started correctly rejecting a bad
; item instead of crashing on it immediately: the filter loop's "accepted
; item" processing path (FUN_002f1c88, past the reject branch) calls a
; shared helper at 0x263888 (7 call sites total in the binary) as
; FUN_00263888(item->+0x1c, 1); that helper unconditionally dereferences its
; first argument at +0xc as its very first instruction, with no null check -
; a different sub-field (item+0x1c) than any of the first five fixes, not
; item+8. Confirmed: FAR=0xc, PC=0x263888, R0=0 (the dereferenced arg0).
; Patched at the shared helper's single entry point (covers all 7 call
; sites at once, safer than patching each one) rather than at a call site:
; null-check r0 before the dereference, substitute 0 on null, same as the
; other fixes' philosophy of treating a missing sub-record as absent.
.org 0x263888
  .byte 0x6a, 0xd0, 0x05, 0xea   ; b 0x3d7a38

; Broadened preemptively 2026-12-23, same gap class confirmed twice now at
; sites #2 and #5 (see their comments) - not yet crash-confirmed at THIS
; site specifically, but no reason to assume it's immune.
.org 0x3d7a38
  .byte 0x10, 0x0c, 0x50, 0xe3   ; cmp r0, #0x1000
  .byte 0x01, 0x00, 0x00, 0x3a   ; blo null_case
  .byte 0x0c, 0x00, 0x90, 0xe5   ; ldr r0, [r0, #0xc]
  .byte 0x90, 0x2f, 0xfa, 0xea   ; b rejoin
  ; null_case:
  .byte 0x00, 0x00, 0xa0, 0xe3   ; mov r0, #0
  ; rejoin:
  .byte 0x8e, 0x2f, 0xfa, 0xea   ; b 0x26388c

.close
