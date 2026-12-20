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

// Boosting our cave hook's own thread priority (previous attempt) didn't
// meaningfully fix the dies-after-5s symptom, so starvation wasn't the
// whole story. Bigger structural difference found by RE'ing OLV's own
// real file-chooser code paths (ChromeClient's real "is enabled" check
// at 0x1d4e14, its one real caller chain 0x1c1240->0x1c11e8->0x1c113c,
// and the "capture" variant 0x15ce10->0x1d4d44->0x1f524c): every one of
// them bottoms out in pure debug-logging scaffolding, never a real
// platform launch call. Nintendo appears to have never finished file-
// chooser support for OLV specifically (Spider, the full system browser,
// got the real implementation) - there's no dormant "real" flow here to
// restore, only logging stubs around where it would have plugged in.
//
// Given that, the next best thing to Spider's own architecture (SetRequest
// deferred to a per-frame tick, running on ITS OWN real main thread) is to
// defer OUR launch the same way: set a flag from the JS-bridge trigger,
// and have OLV's own real, persistent APT-servicing thread (0x17b4a0,
// confirmed via its own internal loop-back branch at 0x17b7bc->0x17b4cc)
// check it once per iteration and do the real launch itself. That gets
// us Spider's actual threading/priority properties (a genuine, always-
// running OLV thread, not a disposable JS-bridge worker) without having
// to reverse-engineer a whole dormant object layout that doesn't exist.
//
// 0x17b7a0 is a nop immediately before that loop's tail check
// (0x17b7b4: ldrb r0,[r4]; cmp r0,#0; beq 0x17b4cc) - replacing it with a
// plain `bl` doesn't change control flow at all (r0 gets overwritten
// immediately after regardless; r4/r5/r6 are the only other
// callee-relevant registers live here, and our checker saves/restores
// r4 itself and never touches r5/r6).
pnote_main_loop_hook_point equ 0x17B7A0
//
// First cut of this (v3.7.0) ran the ENTIRE launch sequence - including
// pnote_ensure_preloaded/pnote_wait_registered's retry loops - directly
// on OLV's real APT-servicing thread when the flag was set. Got an ARM11
// prefetch abort back (PC/LR/SP all garbage - SP pointed into our own
// code, not a valid stack) consistent with blocking that thread long
// enough for APT or the kernel to treat it as unresponsive and act
// against it. Fix: the main-loop hook only ever does a quick flag check;
// the actual (slow, retrying) launch work now runs on a brand new,
// dedicated worker thread, keeping the APT thread's own per-iteration
// cost negligible either way.
//
// 69 confirmed-zero bytes free right after der_cert's 779 bytes, same
// page as the mount-hooks cave (so same RWX permissions) - room for a
// flag byte plus the small checker function.
pnote_extra_cave equ 0x38DFBC
//
// 1400 confirmed-zero bytes free just before the mount-hooks cave, same
// page cluster - room for the bigger stack-alloc + thread-spawn code.
// Reuses OLV's own existing svcControlMemory and svcCreateThread thunks
// (0x21ab3c / 0x1125bc - both confirmed single-instance, same shape:
// push{r0,r4}; load 2 stack args into r0/r4; svc; store returned r1 via
// the saved r0) instead of hand-rolling either SVC's calling convention.
pnote_thread_spawn_cave equ 0x38DA88
pnote_control_memory_wrapper equ 0x21AB3C
pnote_create_thread_wrapper equ 0x1125BC
pnote_worker_stack_size equ 0x2000

.org pnote_thread_spawn_cave
pnote_spawn_launch_thread:
	push {r4, r5, lr}
	sub sp, sp, #16
	// svcControlMemory(&sp[0], addr0=0, addr1=0, size=0x2000, op=ALLOC(3), perm=RW(3))
	mov r0, #3
	str r0, [sp, #12]
	mov r0, #3
	str r0, [sp, #8]
	mov r3, #pnote_worker_stack_size
	mov r2, #0
	mov r1, #0
	mov r0, sp
	bl pnote_control_memory_wrapper
	ldr r5, [sp, #0]
	add r5, r5, #pnote_worker_stack_size
	// svcCreateThread(&sp[4], entry=pnote_launch_helper, arg=0, stacktop=r5, priority=24, processor=-2)
	mvn r0, #1
	str r0, [sp, #12]
	mov r0, #24
	str r0, [sp, #8]
	mov r3, r5
	mov r2, #0
	mov r1, #0x380000
	orr r1, r1, #0xDC00
	orr r1, r1, #0x5C
	add r0, sp, #4
	bl pnote_create_thread_wrapper
	add sp, sp, #16
	pop {r4, r5, pc}

.org pnote_extra_cave
pnote_launch_pending_flag:
	.byte 0, 0, 0, 0

pnote_check_and_launch:
	push {r0, r4, lr}
	mov r4, #0x380000
	orr r4, r4, #0xDF00
	orr r4, r4, #0xBC
	ldrb r0, [r4]
	cmp r0, #0
	beq pnote_check_and_launch_done
	mov r0, #0
	strb r0, [r4]
	bl pnote_spawn_launch_thread
pnote_check_and_launch_done:
	pop {r0, r4, pc}

.org pnote_main_loop_hook_point
	bl pnote_check_and_launch

.org viewer_reset_on_close_callback_native_impl
	push {r4, lr}
	mov r4, #0x380000
	orr r4, r4, #0xDF00
	orr r4, r4, #0xBC
	mov r0, #1
	strb r0, [r4]
	pop {r4, pc}
	nop
	nop
