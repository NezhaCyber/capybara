// proxy.s -- the data plane.
//
// A Docker client connects to ~/.capybara/docker.sock, gets accepted here, and
// is paired with a vsock channel into the guest. Bytes move through two fixed
// rings per connection; nothing is allocated after startup.
//
// Directions are named from the client's point of view:
//   dir 0 : client -> guest    ring a, write event on the guest fd
//   dir 1 : guest  -> client   ring b, write event on the client fd
//
// Read events are level triggered. When a ring fills, the read side is
// disarmed instead of being left to fire again -- that is what keeps a slow
// guest from turning the loop into a spin. Write events are edge triggered and
// are only armed after a write actually returned EAGAIN.
//
// Slots are recycled, so every kevent carries a generation number. A queued
// event that refers to a slot the connection has since vacated is dropped
// rather than applied to whoever moved in.

.include "sys.inc"
.include "capy.inc"

.equ C_CLIENT,      0               // int32   host socket
.equ C_VSOCK,       4               // int32   guest channel
.equ C_STATE,       8               // uint32
.equ C_FLAGS,       12              // uint32
.equ C_BYTES_A,     16              // uint64  client -> guest
.equ C_BYTES_B,     24              // uint64  guest -> client
.equ C_GEN,         32              // uint32  slot generation
.equ C_RETRIES,     40              // uint32  vsock retries while booting
.equ C_SIZE,        48

.equ CS_FREE,       0
.equ CS_CONNECTING, 1
.equ CS_ACTIVE,     2
.equ CS_DEAD,       3

.equ F_C_EOF,       0x0001
.equ F_V_EOF,       0x0002
.equ F_C_RD_OFF,    0x0004
.equ F_V_RD_OFF,    0x0008
.equ F_C_WR_ON,     0x0010
.equ F_V_WR_ON,     0x0020

.equ NR_SHUTDOWN,  210
.equ SHUT_WR,      1

.equ KD_CONTROL,    1
.equ KD_DOCKER,     2
.equ KD_USER,       3
.equ KD_C_RX,       4
.equ KD_V_RX,       5
.equ KD_C_TX,       6
.equ KD_V_TX,       7

.text

// int capy_proxy_init(int kq /w0/, int control_fd /w1/, int docker_fd /w2/)
.globl  _capy_proxy_init
.p2align 2
_capy_proxy_init:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #48]

    mov     w19, w0
    mov     w20, w1
    mov     w21, w2

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    str     w19, [x9]
    adrp    x9, _capy_fd_control@PAGE
    add     x9, x9, _capy_fd_control@PAGEOFF
    str     w20, [x9]
    adrp    x9, _capy_fd_docker@PAGE
    add     x9, x9, _capy_fd_docker@PAGEOFF
    str     w21, [x9]

    mov     x22, #0
1:  cmp     x22, #CAPY_POOL_CONNS
    b.hs    2f

    lsl     x23, x22, #5

    adrp    x9, _capy_ring_a@PAGE
    add     x9, x9, _capy_ring_a@PAGEOFF
    add     x0, x9, x23
    lsl     x10, x22, #15
    adrp    x9, _capy_ring_pool@PAGE
    add     x9, x9, _capy_ring_pool@PAGEOFF
    add     x1, x9, x10
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    adrp    x9, _capy_ring_b@PAGE
    add     x9, x9, _capy_ring_b@PAGEOFF
    add     x0, x9, x23
    lsl     x10, x22, #15
    adrp    x9, _capy_ring_pool@PAGE
    add     x9, x9, _capy_ring_pool@PAGEOFF
    mov     x11, #0
    add     x11, x10, x11
    add     x1, x9, x11
    mov     x12, #(CAPY_POOL_CONNS * CAPY_RING_BYTES)
    add     x1, x1, x12
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    adrp    x9, _capy_conn@PAGE
    add     x9, x9, _capy_conn@PAGEOFF
    lsl     x10, x22, #4                // slot * 48 for the conn slice
    add     x10, x10, x10, lsl #1
    add     x10, x9, x10
    mov     w11, #-1
    str     w11, [x10, #C_CLIENT]
    str     w11, [x10, #C_VSOCK]
    stp     wzr, wzr, [x10, #C_STATE]
    stp     xzr, xzr, [x10, #C_BYTES_A]
    str     wzr, [x10, #C_GEN]

    add     x22, x22, #1
    b       1b

2:  adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    bl      _capy_kq_arm_user

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    adrp    x9, _capy_fd_control@PAGE
    add     x9, x9, _capy_fd_control@PAGEOFF
    ldr     w1, [x9]
    mov     w2, #EVFILT_READ
    mov     w3, #EV_ADD
    mov     x4, #KD_CONTROL
    lsl     x4, x4, #32
    bl      _capy_kq_arm

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    adrp    x9, _capy_fd_docker@PAGE
    add     x9, x9, _capy_fd_docker@PAGEOFF
    ldr     w1, [x9]
    mov     w2, #EVFILT_READ
    mov     w3, #EV_ADD
    mov     x4, #KD_DOCKER
    lsl     x4, x4, #32
    bl      _capy_kq_arm

    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldr     x23, [sp, #48]
    ldp     x29, x30, [sp], #80
    ret

// struct conn *capy_conn_at(int idx /w0/)
.globl  _capy_conn_at
.p2align 2
_capy_conn_at:
    lsl     x9, x0, #4
    add     x9, x9, x9, lsl #1          // idx * 48 == idx*16 + idx*32
    adrp    x10, _capy_conn@PAGE
    add     x10, x10, _capy_conn@PAGEOFF
    add     x0, x10, x9
    ret

// struct ring *capy_ring_at(int idx /w0/, int dir /w1/)
.globl  _capy_ring_at
.p2align 2
_capy_ring_at:
    lsl     x9, x0, #5
    cbz     w1, 1f
    adrp    x10, _capy_ring_b@PAGE
    add     x10, x10, _capy_ring_b@PAGEOFF
    b       2f
1:  adrp    x10, _capy_ring_a@PAGE
    add     x10, x10, _capy_ring_a@PAGEOFF
2:  add     x0, x10, x9
    ret

// int capy_conn_fd(int idx /w0/, int side /w1/)
// side 0 = client socket, 1 = guest channel.
.globl  _capy_conn_fd
.p2align 2
_capy_conn_fd:
    lsl     x9, x0, #4
    add     x9, x9, x9, lsl #1
    adrp    x10, _capy_conn@PAGE
    add     x10, x10, _capy_conn@PAGEOFF
    add     x10, x10, x9
    lsl     w11, w1, #2
    ldr     w0, [x10, x11]
    ret

// int capy_proxy_alloc(void)
// First unused slot, or -1. Bumps the generation so stale events die.
.globl  _capy_proxy_alloc
.p2align 2
_capy_proxy_alloc:
    mov     x9, #0
1:  cmp     x9, #CAPY_POOL_CONNS
    b.hs    3f
    lsl     x10, x9, #4
    add     x10, x10, x10, lsl #1
    adrp    x11, _capy_conn@PAGE
    add     x11, x11, _capy_conn@PAGEOFF
    add     x11, x11, x10
    ldr     w12, [x11, #C_STATE]
    cbnz    w12, 2f
    ldr     w13, [x11, #C_GEN]
    add     w13, w13, #1
    str     w13, [x11, #C_GEN]
    mov     w0, w9
    ret
2:  add     x9, x9, #1
    b       1b
3:  mov     w0, #-1
    ret

// void capy_proxy_accept_docker(void)
.globl  _capy_proxy_accept_docker
.p2align 2
_capy_proxy_accept_docker:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

1:  adrp    x9, _capy_fd_docker@PAGE
    add     x9, x9, _capy_fd_docker@PAGEOFF
    ldr     w0, [x9]
    mov     x1, #0
    mov     x2, #0
    bl      _accept
    cmp     w0, #0
    b.lt    2f
    mov     w19, w0

    bl      _capy_proxy_alloc
    cmp     w0, #0
    b.lt    .Laccept_full
    mov     w20, w0

    mov     w0, w19
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    mov     w0, w19
    mov     w1, #SOL_SOCKET
    mov     w2, #SO_NOSIGPIPE
    mov     w3, #1
    bl      _cb_setsockopt_int

    mov     w0, w20
    bl      _capy_conn_at
    mov     x21, x0
    str     w19, [x0, #C_CLIENT]
    mov     w9, #-1
    str     w9, [x0, #C_VSOCK]
    mov     w9, #CS_CONNECTING
    str     w9, [x0, #C_STATE]
    str     wzr, [x0, #C_FLAGS]
    str     wzr, [x0, #C_RETRIES]
    stp     xzr, xzr, [x0, #C_BYTES_A]

    // client reads start now; early bytes queue in ring a and move as soon as
    // the guest channel shows up
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w19
    mov     w2, #EVFILT_READ
    mov     w3, #EV_ADD
    ldr     w9, [x21, #C_GEN]
    and     x9, x9, #0xffff
    lsl     x9, x9, #16
    mov     x10, #KD_C_RX
    lsl     x10, x10, #32
    orr     x4, x10, x9
    orr     x4, x4, x20
    bl      _capy_kq_arm

    mov     w0, w20
    bl      _capy_vz_connect_vsock
    b       1b

2:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #80
    ret

.Laccept_full:
    mov     w0, w19
    bl      _close
    b       1b

// void capy_proxy_activate(int idx /w0/)
// Called once the guest channel exists. Arms the guest read and pushes
// anything the client queued while we waited.
.globl  _capy_proxy_activate
.p2align 2
_capy_proxy_activate:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    bl      _capy_conn_at
    mov     x20, x0

    mov     w9, #CS_ACTIVE
    str     w9, [x20, #C_STATE]

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    ldr     w1, [x20, #C_VSOCK]
    mov     w2, #EVFILT_READ
    mov     w3, #EV_ADD
    ldr     w9, [x20, #C_GEN]
    and     x9, x9, #0xffff
    lsl     x9, x9, #16
    mov     x10, #KD_V_RX
    lsl     x10, x10, #32
    orr     x4, x10, x9
    orr     x4, x4, x19
    bl      _capy_kq_arm

    mov     w0, w19
    mov     w1, #0
    bl      _capy_pump_dir
    mov     w0, w19
    mov     w1, #1
    bl      _capy_pump_dir

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// int capy_fill(int idx /w0/, int dir /w1/)
// Read from the source fd into the ring until short, EAGAIN or ring full.
// Runs in CS_CONNECTING too -- that is how the first request gets buffered.
.p2align 2
_capy_fill:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x21, x0
    mov     w0, w19
    mov     w1, w20
    bl      _capy_ring_at
    mov     x22, x0

    mov     w0, w19
    mov     w1, w20
    bl      _capy_conn_fd
    mov     w23, w0
    cmn     w23, #1
    b.eq    .Lfill_stop

    mov     x9, #4
    str     x9, [sp, #64]

.Lfill_loop:
    ldr     x9, [sp, #64]
    cbz     x9, .Lfill_stop

    add     x1, sp, #72
    mov     x0, x22
    bl      _cb_ring_tail_span
    ldr     w2, [sp, #72]
    cbz     w2, .Lfill_ring_full

    mov     x1, x0
    mov     w0, w23
    bl      _read
    cmp     x0, #0
    b.gt    .Lfill_got
    b.eq    .Lfill_eof

    bl      _cb_errno
    cmp     w0, #EAGAIN
    b.eq    .Lfill_stop
    cmp     w0, #EINTR
    b.eq    .Lfill_loop
    b       .Lfill_error

.Lfill_got:
    mov     w24, w0
    mov     x0, x22
    mov     w1, w24
    bl      _cb_ring_advance_tail

    ldr     w9, [sp, #72]
    cmp     w24, w9
    b.lo    .Lfill_stop                 // short read, source is drained for now

    ldr     x9, [sp, #64]
    sub     x9, x9, #1
    str     x9, [sp, #64]
    b       .Lfill_loop

.Lfill_ring_full:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_read_off
    b       .Lfill_stop

.Lfill_eof:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_read_eof

    // A source that has reached EOF stays readable forever, and this event is
    // level triggered: leaving it armed re-enters this path on every kevent and
    // starves the rest of the loop. Disarm it here. No parked flag is set, so
    // read_on will not arm it again after the ring drains.
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w23
    mov     w2, #EVFILT_READ
    bl      _capy_kq_disarm

    // Half-close the other direction. A client that waits for end-of-stream
    // (docker attach, docker compose up) blocks forever otherwise, because the
    // slot is only released after both sides have closed.
    mov     w0, w19
    eor     w1, w20, #1
    bl      _capy_conn_fd
    cmn     w0, #1
    b.eq    .Lfill_stop
    mov     x1, #SHUT_WR
    mov     x8, #NR_SHUTDOWN
    svc     #0
    b       .Lfill_stop

.Lfill_error:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_read_off
    mov     x0, x21
    bl      _capy_proxy_close

.Lfill_stop:
    mov     w0, #0
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #112
    ret

// int capy_flush(int idx /w0/, int dir /w1/)
// Drain the ring into the destination fd. EAGAIN arms the write event and
// returns; that edge brings us back when the socket is writable again.
.p2align 2
_capy_flush:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x21, x0
    mov     w0, w19
    mov     w1, w20
    bl      _capy_ring_at
    mov     x22, x0

    mov     w0, w19
    eor     w1, w20, #1                 // dir 0 writes the guest, dir 1 the client
    bl      _capy_conn_fd
    mov     w23, w0
    cmn     w23, #1
    b.eq    .Lflush_stop

.Lflush_loop:
    add     x1, sp, #64
    mov     x0, x22
    bl      _cb_ring_head_span
    ldr     w2, [sp, #64]
    cbz     w2, .Lflush_drained

    mov     x1, x0
    mov     w0, w23
    bl      _write
    cmp     x0, #0
    b.gt    .Lflush_sent

    bl      _cb_errno
    cmp     w0, #EAGAIN
    b.eq    .Lflush_blocked
    cmp     w0, #EINTR
    b.eq    .Lflush_loop
    b       .Lflush_error

.Lflush_sent:
    mov     w24, w0
    mov     x0, x22
    mov     w1, w24
    bl      _cb_ring_advance_head

    // delivered-byte counter, offset C_BYTES_A + dir*8
    lsl     w9, w20, #3
    add     w9, w9, #C_BYTES_A
    ldr     x10, [x21, w9, uxtw]
    add     x10, x10, x24
    str     x10, [x21, w9, uxtw]
    b       .Lflush_loop

.Lflush_drained:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_write_off
    mov     w0, w19
    mov     w1, w20
    bl      _capy_read_on
    b       .Lflush_stop

.Lflush_blocked:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_write_on
    b       .Lflush_stop

.Lflush_error:
    mov     x0, x21
    bl      _capy_proxy_close

.Lflush_stop:
    mov     w0, #0
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #112
    ret

// void capy_pump_dir(int idx /w0/, int dir /w1/)
.globl  _capy_pump_dir
.p2align 2
_capy_pump_dir:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x21, x0
    ldr     w9, [x21, #C_STATE]

    // a dead or free slot must not leave a level-triggered event armed
    cmp     w9, #CS_ACTIVE
    b.eq    .Lpump_active
    cmp     w9, #CS_CONNECTING
    b.eq    .Lpump_fill
    mov     w0, w19
    mov     w1, w20
    bl      _capy_read_off
    b       .Lpump_done

.Lpump_fill:
    // still waiting on the guest: buffer into the ring, but do not flush
    mov     w0, w19
    mov     w1, #0
    bl      _capy_fill
    b       .Lpump_done

.Lpump_active:
    mov     w0, w19
    mov     w1, w20
    bl      _capy_fill
    mov     w0, w19
    mov     w1, w20
    bl      _capy_flush
    mov     w0, w19
    bl      _capy_reap

.Lpump_done:
    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// void capy_reap(int idx /w0/)
// Both directions closed and both rings empty: nothing left to carry.
.globl  _capy_reap
.p2align 2
_capy_reap:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    bl      _capy_conn_at
    mov     x20, x0
    ldr     w9, [x20, #C_STATE]
    cmp     w9, #CS_ACTIVE
    b.ne    9f

    ldr     w9, [x20, #C_FLAGS]

    // The client closed: nothing can consume a reply any more, so the slot is
    // finished as soon as its request ring has drained. Waiting for the guest
    // too is what exhausted the pool, because vsock does not carry a half-close.
    tst     w9, #F_C_EOF
    b.eq    6f
    mov     w0, w19
    mov     w1, #0
    bl      _capy_ring_at
    bl      _cb_ring_readable
    cbz     w0, .Lreap_close

6:  ldr     w9, [x20, #C_FLAGS]
    tst     w9, #F_V_EOF
    b.eq    7f
    mov     w0, w19
    mov     w1, #1
    bl      _capy_ring_at
    bl      _cb_ring_readable
    cbz     w0, .Lreap_close

7:  mov     w10, #(F_C_EOF | F_V_EOF)
    and     w9, w9, w10
    cmp     w9, w10
    b.ne    9f

    mov     w0, w19
    mov     w1, #0
    bl      _capy_ring_at
    bl      _cb_ring_readable
    cbnz    w0, 9f

    mov     w0, w19
    mov     w1, #1
    bl      _capy_ring_at
    bl      _cb_ring_readable
    cbnz    w0, 9f

    b       .Lreap_close

.Lreap_close:
    mov     x0, x20
    bl      _capy_proxy_close

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void capy_proxy_close(struct conn *c /x0/)
// Idempotent: closes whatever is open, drops every event, frees the slot.
.globl  _capy_proxy_close
.p2align 2
_capy_proxy_close:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    ldr     w9, [x19, #C_STATE]
    cmp     w9, #CS_DEAD
    b.eq    9f
    cmp     w9, #CS_FREE
    b.eq    9f

    mov     w9, #CS_DEAD
    str     w9, [x19, #C_STATE]

    ldr     w20, [x19, #C_CLIENT]
    cmn     w20, #1
    b.eq    1f
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w20
    mov     w2, #EVFILT_READ
    bl      _capy_kq_disarm
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w20
    mov     w2, #EVFILT_WRITE
    bl      _capy_kq_disarm
    mov     w0, w20
    bl      _close

1:  ldr     w20, [x19, #C_VSOCK]
    cmn     w20, #1
    b.eq    2f
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w20
    mov     w2, #EVFILT_READ
    bl      _capy_kq_disarm
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w1, w20
    mov     w2, #EVFILT_WRITE
    bl      _capy_kq_disarm
    mov     w0, w20
    bl      _close

2:  mov     w9, #-1
    str     w9, [x19, #C_CLIENT]
    str     w9, [x19, #C_VSOCK]
    stp     wzr, wzr, [x19, #C_STATE]
    str     wzr, [x19, #C_RETRIES]
    stp     xzr, xzr, [x19, #C_BYTES_A]

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// Event bookkeeping. w0 = idx, w1 = dir, w9 = flag bit on entry.
.p2align 2
_capy_read_off:
    mov     w9, #F_C_RD_OFF
    cbz     w1, 1f
    mov     w9, #F_V_RD_OFF
1:  b       _capy_park_read

.p2align 2
_capy_read_eof:
    mov     w9, #F_C_EOF
    cbz     w1, 1f
    mov     w9, #F_V_EOF
1:  b       _capy_set_flag

.p2align 2
_capy_write_on:
    mov     w9, #F_C_WR_ON
    cbz     w1, 1f
    mov     w9, #F_V_WR_ON
1:  b       _capy_arm_write

// Source side found space again: clear the parked bit and re-add the event.
.p2align 2
_capy_read_on:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x21, x0
    ldr     w9, [x21, #C_STATE]
    cmp     w9, #CS_ACTIVE
    b.ne    9f

    mov     w10, #F_C_RD_OFF
    cbz     w20, 1f
    mov     w10, #F_V_RD_OFF
1:  ldr     w9, [x21, #C_FLAGS]
    tst     w9, w10
    b.eq    9f                          // never parked
    bic     w9, w9, w10
    str     w9, [x21, #C_FLAGS]

    ldr     w1, [x21]                   // dir 0 fd sits at offset 0
    cbz     w20, 2f
    ldr     w1, [x21, #C_VSOCK]
2:  cmn     w1, #1
    b.eq    9f

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w2, #EVFILT_READ
    mov     w3, #EV_ADD
    ldr     w9, [x21, #C_GEN]
    and     x9, x9, #0xffff
    lsl     x9, x9, #16
    mov     x10, #KD_C_RX
    cbz     w20, 3f
    mov     x10, #KD_V_RX
3:  lsl     x10, x10, #32
    orr     x4, x10, x9
    orr     x4, x4, x19
    bl      _capy_kq_arm

9:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

.p2align 2
_capy_arm_write:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     w19, w0
    mov     w20, w1
    mov     w21, w9

    bl      _capy_conn_at
    mov     x22, x0
    ldr     w9, [x22, #C_STATE]
    cmp     w9, #CS_ACTIVE
    b.ne    9f

    ldr     w9, [x22, #C_FLAGS]
    tst     w9, w21
    b.ne    9f                          // already waiting
    orr     w9, w9, w21
    str     w9, [x22, #C_FLAGS]

    ldr     w1, [x22, #C_VSOCK]         // dir 0 writes the guest fd
    mov     x10, #KD_V_TX
    cbz     w20, 1f
    ldr     w1, [x22, #C_CLIENT]
    mov     x10, #KD_C_TX
1:  cmn     w1, #1
    b.eq    9f

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w2, #EVFILT_WRITE
    mov     w3, #(EV_ADD | EV_CLEAR)
    ldr     w9, [x22, #C_GEN]
    and     x9, x9, #0xffff
    lsl     x9, x9, #16
    lsl     x10, x10, #32
    orr     x4, x10, x9
    orr     x4, x4, x19
    bl      _capy_kq_arm

9:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

.p2align 2
_capy_write_off:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x21, x0
    ldr     w9, [x21, #C_STATE]
    cmp     w9, #CS_ACTIVE
    b.ne    9f

    mov     w10, #F_C_WR_ON
    cbz     w20, 1f
    mov     w10, #F_V_WR_ON
1:  ldr     w9, [x21, #C_FLAGS]
    tst     w9, w10
    b.eq    9f
    bic     w9, w9, w10
    str     w9, [x21, #C_FLAGS]

    ldr     w1, [x21, #C_VSOCK]
    cbz     w20, 2f
    ldr     w1, [x21, #C_CLIENT]
2:  cmn     w1, #1
    b.eq    9f

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w2, #EVFILT_WRITE
    bl      _capy_kq_disarm

9:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// Set a flag bit and disarm the matching read event (ring full / hard error).
.p2align 2
_capy_park_read:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    mov     w21, w9

    mov     w19, w0
    mov     w20, w1

    bl      _capy_conn_at
    mov     x22, x0
    ldr     w9, [x22, #C_FLAGS]
    orr     w9, w9, w21
    str     w9, [x22, #C_FLAGS]

    ldr     w1, [x22]
    cbz     w20, 1f
    ldr     w1, [x22, #C_VSOCK]
1:  cmn     w1, #1
    b.eq    9f

    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    mov     w2, #EVFILT_READ
    bl      _capy_kq_disarm

9:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

.p2align 2
_capy_set_flag:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x9
    bl      _capy_conn_at
    ldr     w10, [x0, #C_FLAGS]
    orr     w10, w10, w19
    str     w10, [x0, #C_FLAGS]

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// int capy_proxy_dispatch(uint64 udata /x0/, int16 filter /w1/,
//                         uint32 fflags /w2/, int64 data /x3/)
.globl  _capy_proxy_dispatch
.p2align 2
_capy_proxy_dispatch:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    lsr     x19, x0, #32                // kind
    ubfx    x20, x0, #16, #16           // generation
    and     x21, x0, #0xffff            // slot

    cmp     x19, #KD_CONTROL
    b.eq    .Ld_control
    cmp     x19, #KD_DOCKER
    b.eq    .Ld_docker
    cmp     x19, #KD_USER
    b.eq    .Ld_user

    // connection events: drop anything from a slot that has moved on
    mov     w0, w21
    bl      _capy_conn_at
    ldr     w9, [x0, #C_GEN]
    and     x9, x9, #0xffff
    cmp     x9, x20
    b.ne    .Ld_done

    cmp     x19, #KD_C_RX
    b.eq    .Ld_c_rx
    cmp     x19, #KD_V_RX
    b.eq    .Ld_v_rx
    cmp     x19, #KD_C_TX
    b.eq    .Ld_c_tx
    cmp     x19, #KD_V_TX
    b.eq    .Ld_v_tx
    b       .Ld_done

.Ld_control:
    bl      _capy_ipc_on_accept
    b       .Ld_done

.Ld_docker:
    bl      _capy_proxy_accept_docker
    b       .Ld_done

.Ld_user:
    bl      _capy_proxy_on_wake
    b       .Ld_done

.Ld_c_rx:
    mov     w0, w21
    mov     w1, #0
    bl      _capy_pump_dir
    b       .Ld_done

.Ld_v_rx:
    mov     w0, w21
    mov     w1, #1
    bl      _capy_pump_dir
    b       .Ld_done

.Ld_c_tx:
    mov     w0, w21
    mov     w1, #1
    bl      _capy_flush
    mov     w0, w21
    bl      _capy_reap
    b       .Ld_done

.Ld_v_tx:
    mov     w0, w21
    mov     w1, #0
    bl      _capy_flush
    mov     w0, w21
    bl      _capy_reap

.Ld_done:
    mov     w0, #0
    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// void capy_proxy_on_wake(void)
// Runs on the kqueue thread. The VZ completion block has already stored the
// guest fd; this is the single place that promotes a slot to CS_ACTIVE, which
// keeps every table mutation on one thread.
.globl  _capy_proxy_on_wake
.p2align 2
_capy_proxy_on_wake:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, #0
1:  cmp     w19, #CAPY_POOL_CONNS
    b.hs    2f

    mov     w0, w19
    bl      _capy_conn_at
    mov     x20, x0

    ldr     w9, [x20, #C_STATE]
    cmp     w9, #CS_CONNECTING
    b.ne    3f
    ldr     w9, [x20, #C_VSOCK]
    cmn     w9, #1
    b.eq    3f

    mov     w0, w19
    bl      _capy_proxy_activate

3:  add     w19, w19, #1
    b       1b

2:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// uint64 capy_proxy_totals(int which /w0/)
// which 0 = client to guest, 1 = guest to client.
.globl  _capy_proxy_totals
.p2align 2
_capy_proxy_totals:
    adrp    x9, _capy_conn@PAGE
    add     x9, x9, _capy_conn@PAGEOFF
    lsl     w12, w0, #3
    add     w12, w12, #C_BYTES_A
    mov     x10, #0
    mov     x11, #0
1:  cmp     x10, #CAPY_POOL_CONNS
    b.hs    2f
    lsl     x13, x10, #4
    add     x13, x13, x13, lsl #1
    add     x13, x13, x9
    ldr     x14, [x13, x12]
    add     x11, x11, x14
    add     x10, x10, #1
    b       1b
2:  mov     x0, x11
    ret

// int capy_proxy_active(void)
.globl  _capy_proxy_active
.p2align 2
_capy_proxy_active:
    adrp    x9, _capy_conn@PAGE
    add     x9, x9, _capy_conn@PAGEOFF
    mov     x10, #0
    mov     w11, #0
1:  cmp     x10, #CAPY_POOL_CONNS
    b.hs    2f
    lsl     x12, x10, #4
    add     x12, x12, x12, lsl #1
    add     x12, x12, x9
    ldr     w13, [x12, #C_STATE]
    cmp     w13, #CS_ACTIVE
    cinc    w11, w11, eq
    add     x10, x10, #1
    b       1b
2:  mov     w0, w11
    ret

.bss
.p2align 3
.globl  _capy_kq
_capy_kq:           .space 4
.globl  _capy_fd_control
_capy_fd_control:   .space 4
.globl  _capy_fd_docker
_capy_fd_docker:    .space 4

.p2align 4
.globl  _capy_conn
_capy_conn:         .space (CAPY_POOL_CONNS * C_SIZE)
.globl  _capy_ring_a
_capy_ring_a:       .space (CAPY_POOL_CONNS * 32)
.globl  _capy_ring_b
_capy_ring_b:       .space (CAPY_POOL_CONNS * 32)

// 2 * 16 * 32 KiB of ring storage, never malloc'd and never freed
.p2align 12
.globl  _capy_ring_pool
_capy_ring_pool:    .space (2 * CAPY_POOL_CONNS * CAPY_RING_BYTES)
