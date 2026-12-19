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
