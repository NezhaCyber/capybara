// libc.s -- shims for the libSystem entry points that are variadic.
//
// This is where Apple's AAPCS64 variant diverges from what looks right:
// variadic arguments always go on the stack. So
//
//     fcntl(fd, F_SETFL, O_NONBLOCK)
//
// is not `mov x2, #O_NONBLOCK; bl _fcntl`. The third argument has no register
// slot; it is written at [sp] with sp 16-byte aligned at the call. Getting this
// wrong does not produce a diagnostic -- the call reads whatever was left on the
// stack, silently does nothing, and the socket stays blocking.
//
// The frame record is not decoration. A bare `sub sp; str; bl; add sp; ret`
// faults on return in the middle of the lazy-binding path; the shape below is
// the one clang itself emits for a variadic call, with the argument area at
// [sp] and the frame record above it.

.include "sys.inc"

.text

// ---------------------------------------------------------------------------
// int cb_fcntl(int fd /w0/, int cmd /w1/, int arg /w2/)
.globl  _cb_fcntl
.p2align 2
_cb_fcntl:
    sub     sp, sp, #32
    stp     x29, x30, [sp, #16]
    add     x29, sp, #16

    mov     x8, x2
    str     x8, [sp]                    // variadic slot
    bl      _fcntl

    ldp     x29, x30, [sp, #16]
    add     sp, sp, #32
    ret

// ---------------------------------------------------------------------------
// int cb_open(const char *path /x0/, int flags /w1/, int mode /w2/)
.globl  _cb_open
.p2align 2
_cb_open:
    sub     sp, sp, #32
    stp     x29, x30, [sp, #16]
    add     x29, sp, #16

    mov     x8, x2
    str     x8, [sp]
    bl      _open

    ldp     x29, x30, [sp, #16]
    add     sp, sp, #32
    ret

// ---------------------------------------------------------------------------
// int cb_setsockopt_int(int fd /w0/, int level /w1/, int name /w2/, int value /w3/)
// setsockopt is not variadic, but it wants the option value by address, so it
// still needs a slot. The value lives above the frame record.
.globl  _cb_setsockopt_int
.p2align 2
_cb_setsockopt_int:
    sub     sp, sp, #48
    stp     x29, x30, [sp, #32]
    add     x29, sp, #32

    mov     x9, sp
    str     w3, [x9]
    mov     x3, x9
    mov     x4, #4
    bl      _setsockopt

    ldp     x29, x30, [sp, #32]
    add     sp, sp, #48
    ret
