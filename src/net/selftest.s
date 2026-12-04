// selftest.s -- proves the data plane works without a VM.
//
// `capybara selftest` wires two socketpairs together through the same
// fill/flush code the proxy uses against a real guest, pushes bytes both ways
// and compares what comes out. It is the only way to exercise the ring
// accounting and the pump on a machine where the Virtualization entitlement or
// a kernel image is missing.
//
// No kqueue here: with 8-byte transfers nothing backpressures, so the event
// bookkeeping paths never run and slot 0 can be driven directly.

.include "sys.inc"
.include "capy.inc"

.text

.globl  _capy_selftest
.p2align 2
_capy_selftest:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    // two streams: one stands in for the client, one for the guest
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    mov     x3, x9
    bl      _socketpair
    cmp     w0, #0
    b.ne    .Lst_setup_fail

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    add     x3, x9, #8
    bl      _socketpair
    cmp     w0, #0
    b.ne    .Lst_setup_fail

    // Non-blocking on the far ends so a broken pump fails the test instead of
    // parking the process in read(2).
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    mov     w0, #0
    mov     w1, #1
    bl      _st_nonblock
    mov     w0, #0
    mov     w1, #3
    bl      _st_nonblock

    // rings for slot 0, straight out of the static pool
    mov     w0, #0
    mov     w1, #0
    bl      _capy_ring_at
    mov     x19, x0
    adrp    x1, _capy_ring_pool@PAGE
    add     x1, x1, _capy_ring_pool@PAGEOFF
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    mov     w0, #0
    mov     w1, #1
    bl      _capy_ring_at
    mov     x19, x0
    adrp    x1, _capy_ring_pool@PAGE
    add     x1, x1, _capy_ring_pool@PAGEOFF
    mov     x9, #(CAPY_POOL_CONNS * CAPY_RING_BYTES)
    add     x1, x1, x9
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    // slot 0: client end in C_CLIENT, guest end in C_VSOCK
    mov     w0, #0
    bl      _capy_proxy_alloc
    cmp     w0, #0
    b.lt    .Lst_setup_fail
    bl      _capy_conn_at
    mov     x19, x0

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w10, [x9]
    str     w10, [x19, #0]
    add     x10, x9, #8
    ldr     w11, [x10]
    str     w11, [x19, #4]
    mov     w9, #2                      // CS_ACTIVE
    str     w9, [x19, #8]
    str     wzr, [x19, #12]

    // client -> guest
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w0, [x9, #4]                // far end of the client pair
    adrp    x1, L_st_a@PAGE
    add     x1, x1, L_st_a@PAGEOFF
    mov     x2, #6
    bl      _cb_write_all

    mov     w0, #0
    mov     w1, #0
    bl      _capy_pump_dir

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w0, [x9, #12]               // far end of the guest pair
    add     x1, sp, #32
    mov     x2, #16
    bl      _read
    cmp     x0, #6
    b.ne    .Lst_forward_fail

    add     x9, sp, #32
    mov     w10, #0
    mov     x11, x0
    strb    w10, [x9, x11]
    mov     x0, x9
    adrp    x1, L_st_a@PAGE
    add     x1, x1, L_st_a@PAGEOFF
    bl      _cb_streq
    cbz     w0, .Lst_forward_fail

    adrp    x0, L_st_ok_fwd@PAGE
    add     x0, x0, L_st_ok_fwd@PAGEOFF
    bl      _cb_out

    // guest -> client
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w0, [x9, #12]
    adrp    x1, L_st_b@PAGE
    add     x1, x1, L_st_b@PAGEOFF
    mov     x2, #6
    bl      _cb_write_all

    mov     w0, #0
    mov     w1, #1
    bl      _capy_pump_dir

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w0, [x9, #4]
    add     x1, sp, #32
    mov     x2, #16
    bl      _read
    cmp     x0, #6
    b.ne    .Lst_reverse_fail

    add     x9, sp, #32
    mov     w10, #0
    mov     x11, x0
    strb    w10, [x9, x11]
    mov     x0, x9
    adrp    x1, L_st_b@PAGE
    add     x1, x1, L_st_b@PAGEOFF
    bl      _cb_streq
    cbz     w0, .Lst_reverse_fail

    adrp    x0, L_st_ok_rev@PAGE
    add     x0, x0, L_st_ok_rev@PAGEOFF
    bl      _cb_out

    // counters should show exactly what crossed
    mov     w0, #0
    bl      _capy_proxy_totals
    cmp     x0, #6
    b.ne    .Lst_count_fail

    adrp    x0, L_st_ok_cnt@PAGE
    add     x0, x0, L_st_ok_cnt@PAGEOFF
    bl      _cb_out

    // release the slot so a later run in the same process starts clean
    mov     x9, #-1
    str     w9, [x19, #0]
    str     w9, [x19, #4]
    str     wzr, [x19, #8]

    mov     w0, #0
    b       .Lst_exit

.Lst_forward_fail:
    adrp    x0, L_st_bad_fwd@PAGE
    add     x0, x0, L_st_bad_fwd@PAGEOFF
    b       .Lst_report
.Lst_reverse_fail:
    adrp    x0, L_st_bad_rev@PAGE
    add     x0, x0, L_st_bad_rev@PAGEOFF
    b       .Lst_report
.Lst_count_fail:
    adrp    x0, L_st_bad_cnt@PAGE
    add     x0, x0, L_st_bad_cnt@PAGEOFF
    b       .Lst_report
.Lst_setup_fail:
    adrp    x0, L_st_bad_setup@PAGE
    add     x0, x0, L_st_bad_setup@PAGEOFF
.Lst_report:
    bl      _cb_out
    mov     w0, #1

.Lst_exit:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #112
    ret

// ---------------------------------------------------------------------------
// void st_nonblock(void)
// Sets O_NONBLOCK on _st_fds[which]. w1 carries the index.
.p2align 2
_st_nonblock:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    lsl     w10, w1, #2
    add     x9, x9, w10, uxtw
    ldr     w19, [x9]

    mov     w0, w19
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret


// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_st_a:         .asciz "ping!\n"
L_st_b:         .asciz "pong!\n"
L_st_ok_fwd:    .asciz "ok   client to guest\n"
L_st_ok_rev:    .asciz "ok   guest to client\n"
L_st_ok_cnt:    .asciz "ok   byte accounting\n"
L_st_bad_fwd:   .asciz "FAIL client to guest\n"
L_st_bad_rev:   .asciz "FAIL guest to client\n"
L_st_bad_cnt:   .asciz "FAIL byte accounting\n"
L_st_bad_setup: .asciz "FAIL socketpair setup\n"

.bss
.p2align 3
_st_fds:        .space 16
