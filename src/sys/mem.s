// mem.s -- replacements for the handful of libc string routines the rest of
// the binary uses.
//
// The reason these exist at all: they are on the proxy hot path. memcpy shows
// up once per proxied chunk, memset once per ring reset, strlen on every path
// we build. libc's versions are already good, but going through the PLT stub
// for a 4 KiB copy costs more than the copy when the chunk is small, and we
// know the arguments are never aliased and never huge.
//
// NEON paths assume nothing about alignment, which is fine -- ARM64 allows
// unaligned vector loads and the ring buffers are only byte aligned anyway.

.text

// ---------------------------------------------------------------------------
// void *cb_memset(void *dst /x0/, int byte /w1/, size_t n /x2/)
// Returns dst.
.globl  _cb_memset
.p2align 2
_cb_memset:
    mov     x8, x0
    and     w1, w1, #0xff
    dup     v0.16b, w1

    cmp     x2, #64
    b.lo    2f
1:  stp     q0, q0, [x8]
    stp     q0, q0, [x8, #32]
    add     x8, x8, #64
    subs    x2, x2, #64
    cmp     x2, #64
    b.hs    1b

2:  cmp     x2, #16
    b.lo    3f
    str     q0, [x8], #16
    sub     x2, x2, #16
    b       2b

3:  cbz     x2, 4f
    strb    w1, [x8], #1
    subs    x2, x2, #1
    b.ne    3b
4:  ret

// ---------------------------------------------------------------------------
// void *cb_memcpy(void *dst /x0/, const void *src /x1/, size_t n /x2/)
// Returns dst. Overlap is not handled -- callers do not overlap.
.globl  _cb_memcpy
.p2align 2
_cb_memcpy:
    mov     x8, x0

    cmp     x2, #64
    b.lo    2f
1:  ldp     q0, q1, [x1]
    ldp     q2, q3, [x1, #32]
    stp     q0, q1, [x8]
    stp     q2, q3, [x8, #32]
    add     x1, x1, #64
    add     x8, x8, #64
    subs    x2, x2, #64
    cmp     x2, #64
    b.hs    1b

2:  cmp     x2, #16
    b.lo    3f
    ldr     q0, [x1], #16
    str     q0, [x8], #16
    sub     x2, x2, #16
    b       2b

3:  cbz     x2, 4f
    ldrb    w3, [x1], #1
    strb    w3, [x8], #1
    subs    x2, x2, #1
    b.ne    3b
4:  ret

// ---------------------------------------------------------------------------
// size_t cb_strlen(const char *s /x0/)
.globl  _cb_strlen
.p2align 2
_cb_strlen:
    mov     x8, x0
1:  ldrb    w9, [x8], #1
    cbnz    w9, 1b
    sub     x0, x8, x0
    sub     x0, x0, #1
    ret

// ---------------------------------------------------------------------------
// int cb_strcmp(const char *a /x0/, const char *b /x1/)
// Same contract as strcmp: negative, zero or positive.
.globl  _cb_strcmp
.p2align 2
_cb_strcmp:
1:  ldrb    w2, [x0], #1
    ldrb    w3, [x1], #1
    subs    w4, w2, w3
    b.ne    2f
    cbnz    w2, 1b
    mov     w0, #0
    ret
2:  mov     w0, w4
    ret

// ---------------------------------------------------------------------------
// int cb_streq(const char *a /x0/, const char *b /x1/)
// 1 when equal, 0 otherwise. Avoids the sign juggling at call sites.
.globl  _cb_streq
.p2align 2
_cb_streq:
1:  ldrb    w2, [x0], #1
    ldrb    w3, [x1], #1
    cmp     w2, w3
    b.ne    2f
    cbnz    w2, 1b
    mov     w0, #1
    ret
2:  mov     w0, #0
    ret

// ---------------------------------------------------------------------------
// int cb_strncmp_n(const char *a /x0/, const char *b /x1/, size_t n /x2/)
// Compares at most n bytes, stops at either terminator.
.globl  _cb_strncmp_n
.p2align 2
_cb_strncmp_n:
    cbz     x2, 3f
1:  ldrb    w3, [x0], #1
    ldrb    w4, [x1], #1
    subs    w5, w3, w4
    b.ne    2f
    cbz     w3, 3f
    subs    x2, x2, #1
    b.ne    1b
3:  mov     w0, #0
    ret
2:  mov     w0, w5
    ret

// ---------------------------------------------------------------------------
// size_t cb_strlcpy(char *dst /x0/, const char *src /x1/, size_t cap /x2/)
// Always NUL terminates when cap > 0. Returns the length copied.
.globl  _cb_strlcpy
.p2align 2
_cb_strlcpy:
    cbz     x2, 3f
    sub     x5, x2, #1              // last writable byte index
    mov     x4, x0                  // running dst
    mov     x6, #0                  // count
1:  cmp     x6, x5
    b.hs    2f
    ldrb    w3, [x1], #1
    cbz     w3, 2f
    strb    w3, [x4], #1
    add     x6, x6, #1
    b       1b
2:  strb    wzr, [x4]
    mov     x0, x6
    ret
3:  mov     x0, #0
    ret

// ---------------------------------------------------------------------------
// size_t cb_utoa(uint64_t v /x0/, char *buf /x1/)
// Writes the decimal form plus a NUL into buf and returns the digit count.
// buf must have room for 21 bytes.
.globl  _cb_utoa
.p2align 2
_cb_utoa:
    add     x3, x1, #20
    strb    wzr, [x3]
    mov     x9, #10
    mov     x10, #48                // '0'

    cbnz    x0, 1f
    strb    w10, [x3, #-1]!
    b       2f

1:  udiv    x11, x0, x9
    msub    x12, x11, x9, x0        // x12 = v % 10
    add     w12, w12, w10
    strb    w12, [x3, #-1]!
    mov     x0, x11
    cbnz    x0, 1b

2:  // digits now occupy [x3, x1+20); slide them down to x1
    mov     x4, x1
3:  ldrb    w5, [x3], #1
    strb    w5, [x4], #1
    cbnz    w5, 3b
    sub     x0, x4, x1
    sub     x0, x0, #1
    ret

// ---------------------------------------------------------------------------
// uint64_t cb_atou(const char *s /x0/)
// Decimal only. Stops at the first non-digit, so "2375abc" and "2375" agree.
// No sign, no overflow detection -- these strings come from argv and the pid
// file, and a wrapped pid is not an attack surface on a single-user machine.
.globl  _cb_atou
.p2align 2
_cb_atou:
    mov     x1, #0
    mov     x9, #10
1:  ldrb    w2, [x0], #1
    sub     w2, w2, #48
    cmp     w2, #9
    b.hi    2f
    madd    x1, x1, x9, x2
    b       1b
2:  mov     x0, x1
    ret
