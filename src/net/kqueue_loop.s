// kqueue_loop.s -- the event pump.
//
// One kqueue, one thread, everything non-blocking. Registrations are cheap
// enough that we add and delete events as sockets come and go rather than
// keeping a fixed set alive.
//
// Timeout is capped at one second. Not because events need polling -- the
// EVFILT_USER wakeup handles cross-thread signalling -- but because the VM
// state word is written by the dispatch queue thread and the loop wants a
// backstop in case a wakeup is ever dropped.

.include "sys.inc"
.include "capy.inc"

.equ EV_MAX,            64
.equ KQ_TIMEOUT_MS,     1000

.text

// int capy_kq_create(void)
// Returns the kqueue fd, or -1 with errno set.
.globl  _capy_kq_create
.p2align 2
_capy_kq_create:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    bl      _kqueue
    ldp     x29, x30, [sp], #16
    ret

// int capy_kq_arm(int kq /w0/, int fd /w1/, int16_t filter /w2/,
//                 uint16_t flags /w3/, void *udata /x4/)
//
// Registers one event. Returns 0 on success, -1 on failure. EV_ERROR is
// deliberately not used here: a synchronous add with no eventlist reports
// through the return value, which is cheaper than building a receipt.
.globl  _capy_kq_arm
.p2align 2
_capy_kq_arm:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    str     x19, [sp, #16]
    stp     x20, x21, [sp, #32]

    mov     w19, w0
    mov     x20, x4

    // kevent at sp+48, 64 bytes
    add     x8, sp, #48
    stp     xzr, xzr, [x8]
    stp     xzr, xzr, [x8, #16]
    stp     xzr, xzr, [x8, #32]
    stp     xzr, xzr, [x8, #48]

    sxtw    x9, w1
    str     x9, [x8, #KE_IDENT]
    strh    w2, [x8, #KE_FILTER]
    strh    w3, [x8, #KE_FLAGS]
    str     x20, [x8, #KE_UDATA]

    mov     w0, w19
    mov     x1, x8
    mov     w2, #1
    mov     x3, #0
    mov     w4, #0
    mov     x5, #0
    bl      _kevent

    ldr     x19, [sp, #16]
    ldp     x20, x21, [sp, #32]
    ldp     x29, x30, [sp], #112
    ret

// int capy_kq_disarm(int kq /w0/, int fd /w1/, int16_t filter /w2/)
// Removes one event. ENOENT from a double delete is normal during teardown and
// is squashed by the caller, not here.
.globl  _capy_kq_disarm
.p2align 2
_capy_kq_disarm:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp

    add     x8, sp, #32
    stp     xzr, xzr, [x8]
    stp     xzr, xzr, [x8, #16]
    stp     xzr, xzr, [x8, #32]
    stp     xzr, xzr, [x8, #48]

    sxtw    x9, w1
    str     x9, [x8, #KE_IDENT]
    strh    w2, [x8, #KE_FILTER]
    mov     w9, #EV_DELETE
    strh    w9, [x8, #KE_FLAGS]

    mov     x1, x8
    mov     w2, #1
    mov     x3, #0
    mov     w4, #0
    mov     x5, #0
    bl      _kevent

    ldp     x29, x30, [sp], #112
    ret

// int capy_kq_wake(int kq /w0/)
// Triggers the EVFILT_USER ident 1 event. Safe from any thread; this is the
// only way the VZ dispatch queue tells the loop that something changed.
.globl  _capy_kq_wake
.p2align 2
_capy_kq_wake:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp

    add     x8, sp, #32
    stp     xzr, xzr, [x8]
    stp     xzr, xzr, [x8, #16]
    stp     xzr, xzr, [x8, #32]
    stp     xzr, xzr, [x8, #48]

    mov     w9, #1
    str     x9, [x8, #KE_IDENT]
    mov     w9, #EVFILT_USER
    strh    w9, [x8, #KE_FILTER]
    mov     w9, #NOTE_TRIGGER
    str     w9, [x8, #KE_FFLAGS]

    // the event the loop receives carries the udata from the trigger, not from
    // the registration, so tag it here as well or dispatch sees kind 0
    mov     x9, #3
    lsl     x9, x9, #32
    str     x9, [x8, #KE_UDATA]

    mov     x1, x8
    mov     w2, #1
    mov     x3, #0
    mov     w4, #0
    mov     x5, #0
    bl      _kevent

    ldp     x29, x30, [sp], #112
    ret

// int capy_kq_arm_user(int kq /w0/)
// Installs the wakeup channel. Call once after create.
.globl  _capy_kq_arm_user
.p2align 2
_capy_kq_arm_user:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    mov     w1, #1
    mov     w2, #EVFILT_USER
    mov     w3, #(EV_ADD | EV_CLEAR)
    // dispatch routes on udata >> 32, so the wake has to carry its kind or the
    // event is treated as a connection event for slot 0 and the slot the VMM
    // just filled never gets activated. Must match KD_USER in proxy.s.
    mov     x4, #3
    lsl     x4, x4, #32
    bl      _capy_kq_arm
    ldp     x29, x30, [sp], #16
    ret

// int capy_kq_wait(int kq /w0/, struct kevent *evs /x1/, int max /w2/,
//                  int timeout_ms /w3/)
// Thin kevent wrapper. Returns the event count, 0 on timeout, -1 on error.
// A negative timeout blocks forever and passes NULL rather than a huge
// timespec, which is what kqueue expects for "no deadline".
.globl  _capy_kq_wait
.p2align 2
_capy_kq_wait:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    mov     x8, x1                      // eventlist
    mov     w9, w2                      // nevents

    cmp     w3, #0
    b.lt    .Lwait_no_ts

    // timespec at sp+16: sec = ms/1000, nsec = (ms%1000)*1e6
    sxtw    x10, w3
    mov     x11, #1000
    udiv    x12, x10, x11
    msub    x13, x12, x11, x10
    str     x12, [sp, #16]
    mov     x14, #15625                 // 15625 << 6 == 1e6, keeps the imm 16-bit
    mul     x13, x13, x14
    lsl     x13, x13, #6
    str     x13, [sp, #24]
    add     x5, sp, #16
    b       .Lwait_call

.Lwait_no_ts:
    mov     x5, #0

.Lwait_call:
    mov     x3, x8
    mov     w4, w9
    mov     x1, #0
    mov     w2, #0
    bl      _kevent

    ldp     x29, x30, [sp], #32
    ret
