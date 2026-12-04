// ringbuf.s -- fixed-size byte rings used by the proxy.
//
// A ring is four fields and a pointer. Indices are monotonic 32-bit counters
// that wrap; the mask folds them into the buffer. Monotonic counters instead of
// a length field means the empty/full test is `tail - head`, which wraps
// correctly as long as capacity is a power of two and never exceeds 2^31.
//
//   struct ring {
//       uint8_t *buf;    // +0
//       uint32_t cap;    // +8
//       uint32_t mask;   // +12
//       uint32_t head;   // +16  bytes already consumed, mod 2^32
//       uint32_t tail;   // +20  bytes already produced, mod 2^32
//   };                   // 32 bytes
//
// The proxy does not use put/get on the hot path. It asks for the contiguous
// span at the tail, read(2)s straight into the ring, then advances the tail.
// That keeps a chunk of guest traffic to one syscall and zero memcpy.

.include "sys.inc"

.equ RG_BUF,        0
.equ RG_CAP,        8
.equ RG_MASK,       12
.equ RG_HEAD,       16
.equ RG_TAIL,       20
.equ RG_SIZE,       32

.text

// ---------------------------------------------------------------------------
// void cb_ring_init(struct ring *r /x0/, void *buf /x1/, uint32_t cap /w2/)
// cap must be a power of two. The caller owns the buffer.
.globl  _cb_ring_init
.p2align 2
_cb_ring_init:
    str     x1, [x0, #RG_BUF]
    str     w2, [x0, #RG_CAP]
    sub     w3, w2, #1
    str     w3, [x0, #RG_MASK]
    stp     wzr, wzr, [x0, #RG_HEAD]
    ret

// ---------------------------------------------------------------------------
// uint32_t cb_ring_readable(struct ring *r /x0/)
// Bytes sitting in the ring waiting to be drained.
.globl  _cb_ring_readable
.p2align 2
_cb_ring_readable:
    ldp     w2, w3, [x0, #RG_HEAD]
    sub     w0, w3, w2
    ret

// ---------------------------------------------------------------------------
// uint32_t cb_ring_writable(struct ring *r /x0/)
// Free space, i.e. capacity minus the bytes in flight.
.globl  _cb_ring_writable
.p2align 2
_cb_ring_writable:
    ldp     w2, w3, [x0, #RG_HEAD]
    sub     w3, w3, w2
    ldr     w0, [x0, #RG_CAP]
    sub     w0, w0, w3
    ret

// ---------------------------------------------------------------------------
// void *cb_ring_tail_span(struct ring *r /x0/, uint32_t *len /x1/)
// Address of the next free byte and how many bytes are contiguous there.
// Returns NULL when the ring is full.
.globl  _cb_ring_tail_span
.p2align 2
_cb_ring_tail_span:
    ldp     w2, w3, [x0, #RG_HEAD]      // head, tail
    ldr     w4, [x0, #RG_CAP]
    sub     w5, w3, w2                  // readable
    sub     w5, w4, w5                  // writable
    cbz     w5, 1f

    ldr     w6, [x0, #RG_MASK]
    and     w6, w3, w6                  // offset of tail in the buffer
    sub     w7, w4, w6                  // bytes from offset to end of buffer
    cmp     w5, w7
    csel    w5, w5, w7, lo              // min(writable, contig)

    ldr     x8, [x0, #RG_BUF]
    add     x8, x8, x6
    str     w5, [x1]
    mov     x0, x8
    ret
1:  str     wzr, [x1]
    mov     x0, #0
    ret

// ---------------------------------------------------------------------------
// void *cb_ring_head_span(struct ring *r /x0/, uint32_t *len /x1/)
// Address of the oldest queued byte and how many bytes are contiguous there.
// Returns NULL when the ring is empty.
.globl  _cb_ring_head_span
.p2align 2
_cb_ring_head_span:
    ldp     w2, w3, [x0, #RG_HEAD]
    sub     w4, w3, w2                  // readable
    cbz     w4, 1f

    ldr     w5, [x0, #RG_MASK]
    and     w5, w2, w5
    ldr     w6, [x0, #RG_CAP]
    sub     w6, w6, w5                  // contiguous bytes to buffer end
    cmp     w4, w6
    csel    w4, w4, w6, lo

    ldr     x7, [x0, #RG_BUF]
    add     x7, x7, x5
    str     w4, [x1]
    mov     x0, x7
    ret
1:  str     wzr, [x1]
    mov     x0, #0
    ret

// ---------------------------------------------------------------------------
// void cb_ring_advance_tail(struct ring *r /x0/, uint32_t n /w1/)
.globl  _cb_ring_advance_tail
.p2align 2
_cb_ring_advance_tail:
    ldr     w2, [x0, #RG_TAIL]
    add     w2, w2, w1
    str     w2, [x0, #RG_TAIL]
    ret

// ---------------------------------------------------------------------------
// void cb_ring_advance_head(struct ring *r /x0/, uint32_t n /w1/)
.globl  _cb_ring_advance_head
.p2align 2
_cb_ring_advance_head:
    ldr     w2, [x0, #RG_HEAD]
    add     w2, w2, w1
    str     w2, [x0, #RG_HEAD]
    ret

// ---------------------------------------------------------------------------
// uint32_t cb_ring_put(struct ring *r /x0/, const void *src /x1/, uint32_t n /w2/)
// Copy as much as fits, possibly wrapping once. Returns the byte count.
.globl  _cb_ring_put
.p2align 2
_cb_ring_put:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #48]

    mov     x19, x0
    mov     x20, x1
    mov     w21, w2
    mov     x22, #0                     // total copied

1:  cbz     w21, 9f
    add     x1, sp, #56                 // scratch len
    mov     x0, x19
    bl      _cb_ring_tail_span
    cbz     x0, 9f
    ldr     w23, [sp, #56]
    cmp     w21, w23
    csel    w23, w21, w23, lo           // chunk = min(n, span)

    mov     x8, x0
    mov     x0, x8
    mov     x1, x20
    mov     w2, w23
    bl      _cb_memcpy

    mov     x0, x19
    mov     w1, w23
    bl      _cb_ring_advance_tail

    add     x20, x20, x23
    sub     w21, w21, w23
    add     x22, x22, x23
    b       1b

9:  mov     x0, x22
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldr     x23, [sp, #48]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
// uint32_t cb_ring_get(struct ring *r /x0/, void *dst /x1/, uint32_t n /w2/)
// Mirror of put. Returns the byte count actually moved.
.globl  _cb_ring_get
.p2align 2
_cb_ring_get:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #48]

    mov     x19, x0
    mov     x20, x1
    mov     w21, w2
    mov     x22, #0

1:  cbz     w21, 9f
    add     x1, sp, #56
    mov     x0, x19
    bl      _cb_ring_head_span
    cbz     x0, 9f
    ldr     w23, [sp, #56]
    cmp     w21, w23
    csel    w23, w21, w23, lo

    mov     x1, x0                      // src
    mov     x0, x20                     // dst
    mov     w2, w23
    bl      _cb_memcpy

    mov     x0, x19
    mov     w1, w23
    bl      _cb_ring_advance_head

    add     x20, x20, x23
    sub     w21, w21, w23
    add     x22, x22, x23
    b       1b

9:  mov     x0, x22
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldr     x23, [sp, #48]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
// void cb_ring_reset(struct ring *r /x0/)
.globl  _cb_ring_reset
.p2align 2
_cb_ring_reset:
    stp     wzr, wzr, [x0, #RG_HEAD]
    ret
