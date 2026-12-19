// browser::wkc::ChromeClientImpl's vtable - the real NetFront/WKC engine does
// support an SD card file picker on <input type="file"> (the system browser
// uses it), but OLV's own ChromeClient implementation hardcodes both halves
// of the "is file select allowed" check (see 0x1d4e14) to refuse:
//   slot 6  ("is disabled")  - bx lr alone, returns the this-pointer
//                              unchanged, i.e. always a nonzero/true value
//   slot 12 ("is enabled")   - mov r0, #0; bx lr - always false
// Repointing these two vtable slots at existing, already-complete stub
// functions elsewhere in this same binary (0x163828 = "mov r0, #0; bx lr",
// 0x1637bc = "mov r0, #1; bx lr") flips the overall check to always allow,
// without writing any new code.
chrome_client_impl_vtable_slot6 equ 0x3D01F4
chrome_client_impl_vtable_slot12 equ 0x3D020C

always_false_stub equ 0x163828
always_true_stub equ 0x1637BC

.org chrome_client_impl_vtable_slot6
	.word always_false_stub

.org chrome_client_impl_vtable_slot12
	.word always_true_stub

// The ChromeClientImpl patch above wasn't enough on real hardware - there's a
// second, earlier gate. 0x138bb8 is the handler dispatched specifically for
// <input type="file"> elements (confirmed via its caller at 0x126da8, a
// per-element-type switch inside the HTML parser/DOM attach path); it only
// finishes wiring up file-select support (eventually setting the this+83
// "enabled" flag some other function checks) if this+80 is already true -
// otherwise it bails out immediately at this very first check. Removing the
// early exit forces it to always continue past this gate; this+80's real
// meaning away isn't confirmed, so this is a hypothesis to test, not a
// verified fix like the ChromeClient one above.
file_input_setup_disabled_check equ 0x138BD0

.org file_input_setup_disabled_check
	nop

// Still nothing on real hardware with the above two patches alone - the same
// 0x138bb8 function has three more early-exit checks before it ever reaches
// the code that actually sets the this+83 "enabled" flag:
//   0x138c8c - guards on 0x143b0c's result, which reads a byte at [event+8]
//              (looks like an "is this a trusted/real user gesture" flag)
//              and, if that's unset, falls back to a real-time-clock-based
//              rate check - plausible that this only ever passes during an
//              actual click, not at the page-parse time this whole function
//              runs at, which would make it an unconditional bail here.
//   0x138ca0 - bails if a count/length read from this+152 exceeds 8192.
//   0x138cb0 - bails if a value 0x249e70 computes is under 4.
// None of these are understood anywhere near as precisely as the ChromeClient
// check - removing them is a shot in the dark to narrow down which one (if
// any) is the real remaining blocker, not a confirmed fix.
file_input_setup_trusted_check equ 0x138C8C
file_input_setup_size_check equ 0x138CA0
file_input_setup_count_check equ 0x138CB0

.org file_input_setup_trusted_check
	nop

.org file_input_setup_size_check
	nop

.org file_input_setup_count_check
	nop

// EXPERIMENTAL / TEMPORARY TEST - not a real fix, to be reverted once the
// real file-input flow is wired up.
//
// 0x21a030 is a generic "launch applet by case index" dispatcher that
// already exists in OLV's own code: it reads a one-byte selector from
// [ctx+8] and launches a specific library applet. Case 1 (selector=1)
// launches APPID_SOFTWARE_KEYBOARD (0x401) - OLV's existing, working swkbd
// feature goes through exactly this path. Case 2 (selector=2) launches
// APPID_PNOTE_AP (0x404), the SD card photo-selector applet the System
// Browser uses for <input type="file">- this case is fully wired already,
// just never called from anywhere in OLV's own UI.
//
// Case 2's own handler chain (0x15b33c -> 0x16a0f4) hardcodes its own
// parameters internally and never touches the context pointer beyond the
// selector byte the dispatcher itself reads, so the context here only
// needs that one byte set; everything else is unused scratch space.
//
// Hijacking viewer_resetOnCloseCallback's native implementation (0x20fac4)
// for this test instead of memo_open - this bridge function is callable
// directly as cave.viewer_resetOnCloseCallback() from any page's JS (it
// doesn't need a real UI button), and isn't part of any feature we need
// to keep working during this test, unlike memo_open/painting.
viewer_reset_on_close_callback_native_impl equ 0x20FAC4
applet_launch_dispatch equ 0x21A030

.org viewer_reset_on_close_callback_native_impl
	push {r4, lr}
	sub sp, sp, #16
	mov r0, #2
	strb r0, [sp, #8]
	mov r0, sp
	bl applet_launch_dispatch
	add sp, sp, #16
	pop {r4, pc}
	nop
