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

    adrp    x0, L_v_selftest@PAGE
    add     x0, x0, L_v_selftest@PAGEOFF
    bl      _cb_title_out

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

// int capy_bench(void)
// Push a fixed number of bytes through the real fill/flush path over two
// socketpairs and report the rate. What is measured is the proxy: syscalls into
// the rings and back out. It says nothing about how fast a guest unpacks a
// layer, and the output says so.
.globl  _capy_bench
.p2align 2
_capy_bench:
    stp     x29, x30, [sp, #-144]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    adrp    x0, L_v_bench@PAGE
    add     x0, x0, L_v_bench@PAGEOFF
    bl      _cb_title_out

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    mov     x3, x9
    bl      _socketpair
    cbnz    w0, .Lbench_fail

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    add     x3, x9, #8
    bl      _socketpair
    cbnz    w0, .Lbench_fail

    mov     w0, #0
    mov     w1, #0
    bl      _capy_ring_at
    adrp    x1, _capy_ring_pool@PAGE
    add     x1, x1, _capy_ring_pool@PAGEOFF
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    mov     w0, #0
    mov     w1, #1
    bl      _capy_ring_at
    adrp    x1, _capy_ring_pool@PAGE
    add     x1, x1, _capy_ring_pool@PAGEOFF
    mov     x9, #(CAPY_POOL_CONNS * CAPY_RING_BYTES)
    add     x1, x1, x9
    mov     w2, #CAPY_RING_BYTES
    bl      _cb_ring_init

    mov     w0, #0
    bl      _capy_conn_at
    mov     x21, x0
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w10, [x9]
    str     w10, [x21, #0]
    add     x10, x9, #8
    ldr     w11, [x10]
    str     w11, [x21, #4]
    mov     w9, #2
    str     w9, [x21, #8]
    str     wzr, [x21, #12]

    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w19, [x9, #4]               // client peer, we write here
    ldr     w22, [x9, #12]              // guest peer, we drain here

    // The pump loops on read until EAGAIN. On a blocking socket that second
    // read would park the process, so the socket it reads from -- the client
    // end at _st_fds[0], not the peer we write to -- goes non-blocking.
    adrp    x9, _st_fds@PAGE
    add     x9, x9, _st_fds@PAGEOFF
    ldr     w0, [x9]
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    mov     x11, #(BENCH_BYTES / BENCH_CHUNK)
    str     x11, [sp, #48]              // chunks left
    str     xzr, [sp, #56]              // bytes moved

    mov     w0, #6                      // CLOCK_MONOTONIC
    add     x1, sp, #64
    bl      _clock_gettime

.Lbench_loop:
    ldr     x11, [sp, #48]
    cbz     x11, .Lbench_done

    mov     w0, w19
    adrp    x1, _bench_src@PAGE
    add     x1, x1, _bench_src@PAGEOFF
    mov     x2, #BENCH_CHUNK
    bl      _cb_write_all

    mov     w0, #0
    mov     w1, #0
    bl      _capy_pump_dir

    mov     w0, w22
    adrp    x1, _bench_sink@PAGE
    add     x1, x1, _bench_sink@PAGEOFF
    mov     x2, #BENCH_CHUNK
    bl      _read
    cmp     x0, #BENCH_CHUNK
    b.ne    .Lbench_done                // short or empty: stop rather than spin

    ldr     x11, [sp, #56]
    add     x11, x11, #BENCH_CHUNK
    str     x11, [sp, #56]
    ldr     x11, [sp, #48]
    sub     x11, x11, #1
    str     x11, [sp, #48]
    b       .Lbench_loop

.Lbench_done:
    mov     w0, #6
    add     x1, sp, #80
    bl      _clock_gettime

    // elapsed microseconds: ((ds * 1e9) + dns) / 1000
    ldr     x9, [sp, #80]
    ldr     x10, [sp, #64]
    sub     x9, x9, x10
    mov     x12, #15625
    mov     x13, #64000
    mul     x12, x12, x13               // 1e9 without a huge immediate
    mul     x9, x9, x12
    ldr     x13, [sp, #88]
    ldr     x14, [sp, #72]
    sub     x13, x13, x14
    add     x9, x9, x13
    mov     x10, #1000
    udiv    x9, x9, x10

    ldr     x10, [sp, #56]
    mov     x11, #15625                 // 15625 << 6 == 1e6
    lsl     x11, x11, #6
    mul     x10, x10, x11
    udiv    x10, x10, x9                // bytes per second
    mov     x11, #1                     // 1 << 20 == 1 MiB
    lsl     x11, x11, #20
    udiv    x10, x10, x11               // MiB per second
    str     x10, [sp, #96]

    // "<bytes> bytes, <rate> MiB/s through the pump", one success row.
    adrp    x9, _capy_pretty_buf@PAGE
    add     x9, x9, _capy_pretty_buf@PAGEOFF
    ldr     x0, [sp, #56]
    mov     x1, x9
    bl      _cb_utoa

    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    adrp    x9, _capy_pretty_buf@PAGE
    add     x9, x9, _capy_pretty_buf@PAGEOFF
    add     x0, x9, x0
    adrp    x1, L_bench_bytes@PAGE
    add     x1, x1, L_bench_bytes@PAGEOFF
    mov     x2, #64
    bl      _cb_strlcpy

    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    adrp    x9, _capy_pretty_buf@PAGE
    add     x9, x9, _capy_pretty_buf@PAGEOFF
    add     x9, x9, x0
    ldr     x0, [sp, #96]
    mov     x1, x9
    bl      _cb_utoa

    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    adrp    x9, _capy_pretty_buf@PAGE
    add     x9, x9, _capy_pretty_buf@PAGEOFF
    add     x0, x9, x0
    adrp    x1, L_bench_rate@PAGE
    add     x1, x1, L_bench_rate@PAGEOFF
    mov     x2, #64
    bl      _cb_strlcpy

    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_ok

    mov     w0, #0
    b       .Lbench_exit

.Lbench_fail:
    adrp    x0, L_bench_bad@PAGE
    add     x0, x0, L_bench_bad@PAGEOFF
    bl      _cb_fail
    mov     w0, #1

.Lbench_exit:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #144
    ret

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
L_v_selftest:  .asciz "selftest"
L_v_bench:     .asciz "bench"
L_bench_bytes: .asciz " bytes, "
L_bench_rate:  .asciz " MiB/s through the pump"
L_bench_bad:   .asciz "socketpair setup failed"

.bss
.p2align 3
_st_fds:        .space 16
.p2align 12
_bench_src:     .space 8192
_bench_sink:    .space 8192
