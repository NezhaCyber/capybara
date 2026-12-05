// run.s -- the daemon's main loop and the configuration it was started with.
//
// Order matters here. The sockets are listening before the VM exists, because
// the proxy has to be able to accept a client and buffer its first request
// while the guest is still booting. A Docker client that connects during boot
// waits instead of being refused.

.include "sys.inc"
.include "capy.inc"
.include "platform.inc"

.equ EV_BATCH, 64

.text

// int capy_daemon_run(void)
// Brings up both listeners, the kqueue, the proxy and the VM, then pumps events
// until _capy_stop is raised or the loop breaks. Cleans up on the way out.
.globl  _capy_daemon_run
.p2align 2
_capy_daemon_run:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]
    str     x22, [sp, #40]

    bl      _capy_signals_install
    bl      _capy_mark_started

    // control plane first
    adrp    x9, _capy_control_sock@PAGE
    add     x9, x9, _capy_control_sock@PAGEOFF
    mov     x0, x9
    bl      _capy_listen_unix
    cmp     w0, #0
    b.lt    .Lrun_fail
    mov     w19, w0

    adrp    x9, _capy_docker_sock@PAGE
    add     x9, x9, _capy_docker_sock@PAGEOFF
    mov     x0, x9
    bl      _capy_listen_unix
    cmp     w0, #0
    b.lt    .Lrun_fail_control
    mov     w20, w0

    bl      _capy_kq_create
    cmp     w0, #0
    b.lt    .Lrun_fail_both
    mov     w21, w0

    mov     w0, w21
    mov     w1, w19
    mov     w2, w20
    bl      _capy_proxy_init

    // The VM may refuse to start: no entitlement, no kernel, no hardware. The
    // daemon stays up anyway so `status` can explain why.
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    ldr     w9, [x9]
    cbnz    w9, .Lrun_skip_vm
    bl      _capy_vz_start
    b       .Lrun_after_vm

.Lrun_skip_vm:
    adrp    x0, L_run_novm@PAGE
    add     x0, x0, L_run_novm@PAGEOFF
    bl      _cb_note

.Lrun_after_vm:

    adrp    x9, L_run_ready@PAGE
    add     x9, x9, L_run_ready@PAGEOFF
    mov     x0, x9
    bl      _cb_note

.Lrun_loop:
    mov     w0, w21
    adrp    x1, _capy_evbuf@PAGE
    add     x1, x1, _capy_evbuf@PAGEOFF
    mov     w2, #EV_BATCH
    mov     w3, #1000
    bl      _capy_kq_wait

    cmp     w0, #0
    b.lt    .Lrun_wait_err
    b.eq    .Lrun_check_stop
    mov     w22, w0

    mov     x19, #0
.Lrun_drain:
    cmp     x19, x22
    b.hs    .Lrun_check_stop

    lsl     x9, x19, #6                 // kevent is 64 bytes
    adrp    x10, _capy_evbuf@PAGE
    add     x10, x10, _capy_evbuf@PAGEOFF
    add     x10, x10, x9

    ldrh    w11, [x10, #KE_FLAGS]
    tst     w11, #EV_ERROR
    b.eq    1f

    // A changelist error surfaces as EV_ERROR with data = errno. Not fatal:
    // a double delete during teardown lands here and is expected.
    b       2f
1:
    ldr     x0, [x10, #KE_UDATA]
    ldrsh   w1, [x10, #KE_FILTER]
    ldr     w2, [x10, #KE_FFLAGS]
    ldr     x3, [x10, #KE_DATA]
    bl      _capy_proxy_dispatch
2:
    add     x19, x19, #1
    b       .Lrun_drain

.Lrun_check_stop:
    adrp    x9, _capy_stop@PAGE
    add     x9, x9, _capy_stop@PAGEOFF
    ldr     w9, [x9]
    cbnz    w9, .Lrun_shutdown
    b       .Lrun_loop

.Lrun_wait_err:
    bl      _cb_errno
    cmp     w0, #EINTR
    b.eq    .Lrun_check_stop
    b       .Lrun_shutdown

.Lrun_shutdown:
    mov     w22, w21

    // Stop answering before the guest-exit wait, not after it. The wait can
    // take two seconds, and a status that connects meanwhile would sit on a
    // socket nobody is serving until the process is gone.
    adrp    x9, _capy_control_sock@PAGE
    add     x9, x9, _capy_control_sock@PAGEOFF
    mov     x0, x9
    bl      _unlink
    adrp    x9, _capy_docker_sock@PAGE
    add     x9, x9, _capy_docker_sock@PAGEOFF
    mov     x0, x9
    bl      _unlink

    bl      _capy_vz_stop

    // the pid file is what tells a following start that this process is gone
    bl      _capy_pid_remove

    adrp    x9, L_run_stopped@PAGE
    add     x9, x9, L_run_stopped@PAGEOFF
    mov     x0, x9
    bl      _cb_note

    mov     w0, #EXIT_SUCCESS
    b       8f

.Lrun_fail_both:
    mov     w0, w20
    bl      _close
.Lrun_fail_control:
    mov     w0, w19
    bl      _close
.Lrun_fail:
    adrp    x9, L_run_fail@PAGE
    add     x9, x9, L_run_fail@PAGEOFF
    mov     x0, x9
    bl      _cb_fatal
    mov     w0, #EXIT_FAILURE

8:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldr     x22, [sp, #40]
    ldp     x29, x30, [sp], #80
    ret

.section __TEXT,__const
.p2align 3
L_run_ready:    .asciz "daemon up"
L_run_stopped:  .asciz "stopped"
L_run_fail:     .asciz "cannot create listening sockets"
L_run_novm:     .asciz "VM start skipped (--no-vm)"

.bss
.p2align 4
.globl  _capy_evbuf
_capy_evbuf:    .space (EV_BATCH * 64)

// Startup configuration. The CLI fills these in before forking, the VMM module
// reads them. Defaults are whatever capybara.inc says; a missing kernel is not
// detected here, vz_start reports it.
.p2align 3
.globl  _capy_cpu_count
_capy_cpu_count:    .space 4
.globl  _capy_mem_mb
_capy_mem_mb:       .space 4
.globl  _capy_vm_state
_capy_vm_state:     .space 4
.globl  _capy_vm_error
_capy_vm_error:     .space 4
.globl  _capy_no_vm
_capy_no_vm:        .space 4

.globl  _capy_kernel_path
_capy_kernel_path:  .space CAPY_HOME_MAX
.globl  _capy_initrd_path
_capy_initrd_path:  .space CAPY_HOME_MAX
.globl  _capy_disk_path
_capy_disk_path:    .space CAPY_HOME_MAX
.globl  _capy_console_out
_capy_console_out:  .space CAPY_HOME_MAX
