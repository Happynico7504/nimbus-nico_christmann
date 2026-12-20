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
// Earlier attempt (now superseded) called 0x21a030, a generic "launch
// applet by case index" dispatcher, whose case 2 launches APPID_PNOTE_AP
// (0x404). That got far enough to create the PNOTE_AP process, but its
// overlay never appeared and input froze - because that dispatcher chain
// only does PreloadLibraryApplet (APT cmd 0x16, which loads/creates the
// applet process) plus a wait-for-registered poll (GetAppletInfo, APT cmd
// 0x06). It never calls StartLibraryApplet (APT cmd 0x1E, confirmed at
// 0x16afb4 by its own literal IPC header 0x001e0084) - the call that
// actually hands the applet its parameters and transfers control/GPU
// rights to it. Without that, the freshly-loaded process just sits there.
//
// 0x16b6dc is OLV's own existing, generic retry-wrapped StartLibraryApplet
// call specifically for APPID_PNOTE_AP (0x404): confirmed via its own
// literal pool and by tracing its only caller (0x13ec78, inside some other
// never-reached UI flow) through to a genuine StartLibraryApplet(0x404,
// paramPtr, 0x920, handle) call at 0x16b718. It takes one argument: a
// pointer to an 0x920 (2336) byte parameter buffer, which it passes
// straight through.
//
// The previous attempt zero-filled that buffer and hoped defaults were
// acceptable - no crash, but the applet never completed. Found the real
// fix by reverse-engineering the System Browser ("spider"), which launches
// this exact same applet successfully end to end: it calls a constructor,
// 0x1ade2c in spider's own code, on the buffer before launching - and
// that EXACT function (byte-for-byte identical) also exists, unused, in
// OLV's own binary at 0x17bdac (first found weeks earlier while looking
// for case 2's handler chain, at the time assumed unrelated/for some other
// feature - it's not, it really is this buffer's own constructor). Calling
// it on the zeroed buffer before launching should give PNOTE_AP the setup
// it's actually expecting instead of all-zero fields.
pnote_param_buffer_init equ 0x17BDAC
//
// The zero+call code needs more room (stack buffer setup, a zero loop,
// the call) than fits in viewer_resetOnCloseCallback's own 36-byte slot,
// so it needs a cave. The first attempt at this used 0x3f8000 - all-zero
// in the pristine file, but NOT executable at runtime: the very next
// hardware test crashed with a prefetch abort (IFSR 0xF, ARM permission
// fault) with PC pointing exactly at that address, confirming it's
// mapped non-executable (presumably .rodata/.data, not .text) despite
// being zero-filled bytes in the file - code.bin isn't one uniform RWX
// blob end to end. Moved instead into the leftover tail of the cave at
// mount_hooks_address (see mounting.s) that's already proven executable
// in production (mount/unmount hooks + the AddRootCA call live there),
// right after certs.s's der_cert DER blob, which only uses 779 of that
// cave's 1024 zero-filled bytes - comfortably enough room left (0x44
// bytes) for this ~52-byte helper (13 instructions).  The hijacked slot
// itself just becomes a thin trampoline into that cave.
//
// Hijacking viewer_resetOnCloseCallback's native implementation (0x20fac4)
// for this test instead of memo_open - this bridge function is callable
// directly as cave.viewer_resetOnCloseCallback() from any page's JS (it
// doesn't need a real UI button), and isn't part of any feature we need
// to keep working during this test, unlike memo_open/painting.
viewer_reset_on_close_callback_native_impl equ 0x20FAC4
start_pnote_applet_with_params equ 0x16B6DC
pnote_param_buffer_size equ 0x920
// PrepareToStartLibraryApplet (used inside start_pnote_applet_with_params,
// confirmed via its own IPC header -> APT cmd 0x18) never stopped
// retrying on hardware - a known 3DS quirk: some applets need
// PreloadLibraryApplet done first, or Prepare just keeps returning busy
// forever. 0x16a784 is case 2's own "ensure preloaded" poll from the
// generic dispatcher (0x21a030) used in the very first attempt at this -
// repeats PreloadLibraryApplet (APT cmd 0x16) until it's done. Call it
// first, THEN init+launch as before.
pnote_ensure_preloaded equ 0x16A784
// Still not enough: preloading made it get stuck even earlier (never even
// creating the process), because start_pnote_applet_with_params (and the
// real dispatcher's case 2, 0x21a030) were never designed to be called
// right after a raw Preload - the ORIGINAL (first attempt) case 2 chain
// is actually two separate waits: 0x15b33c (preload+wait, matches
// pnote_ensure_preloaded above) THEN UNCONDITIONALLY 0x16a0f4 - a SECOND,
// different wait that polls GetAppletInfo (APT cmd 0x06, via 0x15aa4c)
// until specific status bits are set, i.e. "wait until actually
// registered/ready", not just "wait until loaded". Every version since
// the first attempt skipped this second wait entirely and jumped straight
// from Preload to Prepare/Start, which real APT semantics (confirmed via
// Azahar's HLE AppletManager::PrepareToStartLibraryApplet source: it
// returns a PERMANENT AlreadyExists-style error, not a transient one,
// while the slot is still marked "registered" from Preload) suggests is
// exactly backwards - Prepare needs to run AFTER the applet reports
// ready, not immediately after Preload returns.
pnote_wait_registered equ 0x16A0FC
// Mount hooks (see mounting.s) only use the first 0x2C bytes of their own
// 0x80-byte cave (0x38DC30-0x38DCB0) - confirmed-executable leftover
// space right after them, with more headroom than der_cert's own tail.
// Now uses all 84 of those bytes (21 instructions) with this second wait
// added.
pnote_launch_cave equ 0x38DC5C

.org pnote_launch_cave
pnote_launch_helper:
	push {r4, lr}
	mov r0, #0x400
	add r0, r0, #4
	bl pnote_ensure_preloaded
	mov r0, #0x400
	add r0, r0, #4
	bl pnote_wait_registered
	sub sp, sp, #pnote_param_buffer_size
	mov r4, sp
	mov r0, r4
	mov r1, #0
	mov r2, #pnote_param_buffer_size
zero_param_buffer_loop:
	str r1, [r0], #4
	subs r2, r2, #4
	bne zero_param_buffer_loop
	mov r0, r4
	bl pnote_param_buffer_init
	mov r0, r4
	bl start_pnote_applet_with_params
	add sp, sp, #pnote_param_buffer_size
	pop {r4, pc}

// Our cave hook runs on a freshly-spawned worker thread created just to
// service this JS-bridge call (confirmed live via GDB: TID far outside the
// range of any of OLV's own pre-existing threads), at priority 31 - the
// LOWEST priority of every thread in the whole process (OLV's own threads
// range 24-30). Spider's equivalent launch runs inline on its own main/UI
// thread at normal priority, never on a disposable low-priority worker.
// Confirmed live (SetThreadPriority, SVC 0x0C, is allowed for OLV - r0
// returned 0) that boosting our own thread's priority before doing
// anything else is possible; this brings it in line with OLV's own
// worker-thread priorities (most sit at 26-27, same tier as PNOTE_AP's
// own ExHeader priority of 27) instead of sitting dead last.
cur_thread_handle equ 0xFFFF8000

.org viewer_reset_on_close_callback_native_impl
	push {r4, lr}
	mov r0, #0x8000
	sub r0, r0, #0x10000
	mov r1, #27
	swi 0x0c
	bl pnote_launch_helper
	pop {r4, pc}
	nop
	nop
