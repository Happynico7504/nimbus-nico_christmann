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

.org 0x3d79ac
  .byte 0x08, 0x20, 0x90, 0xe5   ; ldr r2, [r0, #8]
  .byte 0x00, 0x00, 0x52, 0xe3   ; cmp r2, #0
  .byte 0x01, 0x00, 0x00, 0x0a   ; beq a_null
  .byte 0x04, 0x30, 0x92, 0xe5   ; ldr r3, [r2, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b got_a
  ; a_null:
  .byte 0x00, 0x30, 0xa0, 0xe3   ; mov r3, #0
  ; got_a:
  .byte 0x08, 0x20, 0x91, 0xe5   ; ldr r2, [r1, #8]
  .byte 0x00, 0x00, 0x52, 0xe3   ; cmp r2, #0
  .byte 0x01, 0x00, 0x00, 0x0a   ; beq b_null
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
.org 0x2f1f98
  .byte 0x90, 0x96, 0x03, 0xea   ; b 0x3d79e0

.org 0x3d79e0
  .byte 0x00, 0x00, 0x51, 0xe3   ; cmp r1, #0
  .byte 0x01, 0x00, 0x00, 0x0a   ; beq do_reject
  .byte 0x04, 0x10, 0x91, 0xe5   ; ldr r1, [r1, #4]
  .byte 0x00, 0x00, 0x00, 0xea   ; b rejoin
  ; do_reject:
  .byte 0xe8, 0x69, 0xfc, 0xea   ; b 0x2f2198
  ; rejoin:
  .byte 0x68, 0x69, 0xfc, 0xea   ; b 0x2f1f9c

.close
