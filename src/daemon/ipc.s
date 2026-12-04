// ipc.s -- the control plane.
//
// One command per connection, one line of reply. The command socket is on the
// same kqueue as the data plane, so accepting here never blocks the proxy.
//
// Requests are uppercase verbs terminated by a newline. Anything longer than
// CAPY_CMD_MAX is truncated and treated as unknown, which is the safe direction:
// no command is recognised by a prefix.

.include "sys.inc"
.include "capy.inc"

.text

// void capy_ipc_on_accept(void)
// Drains the accept queue and services each command. Runs on the kqueue thread.
.globl  _capy_ipc_on_accept
.p2align 2
_capy_ipc_on_accept:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

1:  adrp    x9, _capy_fd_control@PAGE
    add     x9, x9, _capy_fd_control@PAGEOFF
    ldr     w0, [x9]
    mov     x1, #0
    mov     x2, #0
    bl      _accept
    cmp     w0, #0
    b.lt    2f
    mov     w19, w0

    // A control client that connects and then says nothing must not be able to
    // stall the event loop: the accepted socket goes non-blocking and the
    // command is gathered with a bounded retry budget. Fifty one-millisecond
    // rounds is far longer than a local client needs and far shorter than a
    // human notices.
    mov     w0, w19
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    mov     w10, #50
    str     x10, [sp, #96]              // retry budget, below the harness framing
.Licp_gather:
    mov     w0, w19
    add     x1, sp, #32
    mov     x2, #(CAPY_CMD_MAX - 1)
    bl      _read
    cmp     x0, #0
    b.gt    .Licp_got
    b.eq    .Licp_close                 // peer closed without a command
    bl      _cb_errno
    cmp     w0, #EAGAIN
    b.ne    .Licp_close
    ldr     x10, [sp, #96]
    cbz     x10, .Licp_close
    sub     x10, x10, #1
    str     x10, [sp, #96]
    mov     w0, #1000
    bl      _usleep
    b       .Licp_gather

.Licp_got:
    mov     w20, w0
    add     x9, sp, #32
    mov     w10, #0
    strb    w10, [x9, w20, uxtw]

    // strip the newline and anything after it
    mov     x10, #0
3:  cmp     x10, x20
    b.hs    4f
    ldrb    w11, [x9, x10]
    cmp     w11, #10
    b.ne    5f
    mov     w11, #0
    strb    w11, [x9, x10]
    b       4f
5:  add     x10, x10, #1
    b       3b

4:  mov     w0, w19
    add     x1, sp, #32
    bl      _capy_ipc_dispatch

.Licp_close:
    mov     w0, w19
    bl      _close

    // level triggered listener: keep pulling until the queue is empty
    b       1b

2:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #112
    ret

// void capy_ipc_dispatch(int fd /w0/, const char *cmd /x1/)
.globl  _capy_ipc_dispatch
.p2align 2
_capy_ipc_dispatch:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x1

    mov     x0, x20
    adrp    x1, L_ping@PAGE
    add     x1, x1, L_ping@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_ping

    mov     x0, x20
    adrp    x1, L_status@PAGE
    add     x1, x1, L_status@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_status

    mov     x0, x20
    adrp    x1, L_ready@PAGE
    add     x1, x1, L_ready@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_ready

    mov     x0, x20
    adrp    x1, L_stat@PAGE
    add     x1, x1, L_stat@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_stat

    mov     x0, x20
    adrp    x1, L_ps@PAGE
    add     x1, x1, L_ps@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_ps

    mov     x0, x20
    adrp    x1, L_stop@PAGE
    add     x1, x1, L_stop@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_stop

    mov     w0, w19
    adrp    x1, L_unknown@PAGE
    add     x1, x1, L_unknown@PAGEOFF
    bl      _ipc_send
    b       9f

.Lcmd_ping:
    mov     w0, w19
    adrp    x1, L_pong@PAGE
    add     x1, x1, L_pong@PAGEOFF
    bl      _ipc_send
    b       9f

.Lcmd_stop:
    adrp    x9, _capy_stop@PAGE
    add     x9, x9, _capy_stop@PAGEOFF
    mov     w10, #1
    str     w10, [x9]
    mov     w0, w19
    adrp    x1, L_ok@PAGE
    add     x1, x1, L_ok@PAGEOFF
    bl      _ipc_send
    b       9f

.Lcmd_status:
    mov     w0, w19
    adrp    x1, L_k_state@PAGE
    add     x1, x1, L_k_state@PAGEOFF
    bl      _ipc_state
    mov     w0, w19
    bl      _ipc_pid
    mov     w0, w19
    adrp    x1, L_k_cpus@PAGE
    add     x1, x1, L_k_cpus@PAGEOFF
    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv
    mov     w0, w19
    adrp    x1, L_k_mem@PAGE
    add     x1, x1, L_k_mem@PAGEOFF
    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv
    mov     w0, w19
    adrp    x1, L_k_active@PAGE
    add     x1, x1, L_k_active@PAGEOFF
    bl      _capy_proxy_active
    mov     w2, w0
    mov     w0, w19
    bl      _ipc_kv
    mov     w0, w19
    adrp    x1, L_k_rx@PAGE
    add     x1, x1, L_k_rx@PAGEOFF
    mov     w0, #0
    bl      _capy_proxy_totals
    mov     x2, x0
    mov     w0, w19
    bl      _ipc_kv
    mov     w0, w19
    adrp    x1, L_k_tx@PAGE
    add     x1, x1, L_k_tx@PAGEOFF
    mov     w0, #1
    bl      _capy_proxy_totals
    mov     x2, x0
    mov     w0, w19
    bl      _ipc_kv
    b       9f

.Lcmd_ready:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w9, [x9]

    mov     w0, w19
    cmp     w9, #VM_STATE_FAILED
    b.eq    1f
    cmp     w9, #VM_STATE_RUNNING
    b.eq    2f
    // idle is the answer when there is no VM to wait for
    cmp     w9, #VM_STATE_IDLE
    b.ne    3f
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    ldr     w9, [x9]
    cbnz    w9, 2f
3:  adrp    x1, L_ready_starting@PAGE
    add     x1, x1, L_ready_starting@PAGEOFF
    bl      _ipc_send
    b       9f
1:  adrp    x1, L_ready_failed@PAGE
    add     x1, x1, L_ready_failed@PAGEOFF
    bl      _ipc_send
    b       9f
2:  adrp    x1, L_ready_ok@PAGE
    add     x1, x1, L_ready_ok@PAGEOFF
    bl      _ipc_send
    b       9f

.Lcmd_stat:
    mov     w0, w19
    bl      _ipc_stat
    b       9f

.Lcmd_ps:
    mov     w0, w19
    adrp    x1, L_ps_head@PAGE
    add     x1, x1, L_ps_head@PAGEOFF
    bl      _ipc_send
    mov     w0, w19
    adrp    x1, L_k_state@PAGE
    add     x1, x1, L_k_state@PAGEOFF
    bl      _ipc_state
    mov     w0, w19
    adrp    x1, L_k_cpus@PAGE
    add     x1, x1, L_k_cpus@PAGEOFF
    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv
    mov     w0, w19
    adrp    x1, L_k_mem@PAGE
    add     x1, x1, L_k_mem@PAGEOFF
    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void ipc_send(int fd /w0/, const char *s /x1/)
.p2align 2
_ipc_send:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x1                     // strlen clobbers x1
    mov     x0, x20
    bl      _cb_strlen
    mov     x2, x0
    mov     w0, w19
    mov     x1, x20
    bl      _cb_write_all

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// void ipc_stat(int fd /w0/)
// Everything the daemon knows about itself, one key per line, so a script can
// read it as easily as a person can. Values that need a guest say so instead of
// showing a zero that looks like a measurement.
.p2align 2
_ipc_stat:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0

    bl      _capy_mem_stats
    bl      _capy_uptime
    mov     x20, x0

    mov     w0, w19
    adrp    x1, L_k_state@PAGE
    add     x1, x1, L_k_state@PAGEOFF
    bl      _ipc_state

    mov     w0, w19
    bl      _ipc_pid

    mov     w0, w19
    adrp    x1, L_k_uptime@PAGE
    add     x1, x1, L_k_uptime@PAGEOFF
    mov     x2, x20
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_cpus@PAGE
    add     x1, x1, L_k_cpus@PAGEOFF
    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_mem@PAGE
    add     x1, x1, L_k_mem@PAGEOFF
    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    ldr     w2, [x9]
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_rss@PAGE
    add     x1, x1, L_k_rss@PAGEOFF
    adrp    x9, _capy_rss@PAGE
    add     x9, x9, _capy_rss@PAGEOFF
    ldr     x2, [x9]
    lsr     x2, x2, #10                 // bytes -> KiB
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_rss_peak@PAGE
    add     x1, x1, L_k_rss_peak@PAGEOFF
    adrp    x9, _capy_rss_peak@PAGE
    add     x9, x9, _capy_rss_peak@PAGEOFF
    ldr     x2, [x9]
    lsr     x2, x2, #10
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_slots@PAGE
    add     x1, x1, L_k_slots@PAGEOFF
    mov     x2, #CAPY_POOL_CONNS
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_active@PAGE
    add     x1, x1, L_k_active@PAGEOFF
    bl      _capy_proxy_active
    mov     w2, w0
    mov     w0, w19
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_rx@PAGE
    add     x1, x1, L_k_rx@PAGEOFF
    mov     w0, #0
    bl      _capy_proxy_totals
    mov     x2, x0
    mov     w0, w19
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_tx@PAGE
    add     x1, x1, L_k_tx@PAGEOFF
    mov     w0, #1
    bl      _capy_proxy_totals
    mov     x2, x0
    mov     w0, w19
    bl      _ipc_kv

    mov     w0, w19
    adrp    x1, L_k_kernel@PAGE
    add     x1, x1, L_k_kernel@PAGEOFF
    adrp    x2, _capy_kernel_path@PAGE
    add     x2, x2, _capy_kernel_path@PAGEOFF
    bl      _ipc_kvs

    mov     w0, w19
    adrp    x1, L_k_initrd@PAGE
    add     x1, x1, L_k_initrd@PAGEOFF
    adrp    x2, _capy_initrd_path@PAGE
    add     x2, x2, _capy_initrd_path@PAGEOFF
    bl      _ipc_kvs

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret

// void ipc_kvs(int fd /w0/, const char *key /x1/, const char *value /x2/)
// Same as ipc_kv but for a string value, which is what paths are.
.p2align 2
_ipc_kvs:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x2

    mov     w0, w19
    bl      _ipc_send

    mov     w0, w19
    adrp    x1, L_eq@PAGE
    add     x1, x1, L_eq@PAGEOFF
    bl      _ipc_send

    mov     w0, w19
    mov     x1, x20
    bl      _ipc_send

    mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _ipc_send

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// void ipc_kv(int fd /w0/, const char *key /x1/, uint64_t v /x2/)
// "key=value\n", written straight to the socket.
.p2align 2
_ipc_kv:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x2

    mov     w0, w19
    bl      _ipc_send

    mov     w0, w19
    adrp    x1, L_eq@PAGE
    add     x1, x1, L_eq@PAGEOFF
    bl      _ipc_send

    mov     x0, x20
    add     x1, sp, #32
    bl      _cb_utoa
    mov     x2, x0
    mov     w0, w19
    add     x1, sp, #32
    bl      _cb_write_all

    mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _ipc_send

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// void ipc_pid(int fd /w0/)
// "pid=<n>\n" for the daemon that is answering.
.p2align 2
_ipc_pid:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     w19, w0
    bl      _getpid
    sxtw    x2, w0
    mov     w0, w19
    adrp    x1, L_k_pid@PAGE
    add     x1, x1, L_k_pid@PAGEOFF
    bl      _ipc_kv

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// void ipc_state(int fd /w0/, const char *key /x1/)
// Maps the lifecycle word to a word the user can read.
.p2align 2
_ipc_state:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x1

    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]

    adrp    x11, L_state_tab@PAGE
    add     x11, x11, L_state_tab@PAGEOFF
    lsl     x12, x10, #3
    ldr     x12, [x11, x12]             // string pointer per state

    mov     w0, w19
    mov     x1, x20
    bl      _ipc_send
    mov     w0, w19
    adrp    x1, L_eq@PAGE
    add     x1, x1, L_eq@PAGEOFF
    bl      _ipc_send

    // reload: the send calls clobbered the table pointer
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]
    adrp    x11, L_state_tab@PAGE
    add     x11, x11, L_state_tab@PAGEOFF
    lsl     x12, x10, #3
    ldr     x1, [x11, x12]

    mov     w0, w19
    bl      _ipc_send
    mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _ipc_send

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.section __TEXT,__const
.p2align 3
L_ping:     .asciz "PING"
L_stat:     .asciz "STAT"
L_ready:    .asciz "READY"
L_status:   .asciz "STATUS"
L_ps:       .asciz "PS"
L_stop:     .asciz "STOP"
L_pong:     .asciz "pong\n"
L_ok:       .asciz "ok\n"
L_eq:       .asciz "="
L_nl:       .asciz "\n"
L_ready_ok: .asciz "ok\n"
L_ready_failed: .asciz "failed\n"
L_ready_starting: .asciz "starting\n"
L_unknown:  .asciz "error unknown command\n"

L_k_state:  .asciz "state"
L_k_pid:    .asciz "pid"
L_k_cpus:   .asciz "cpus"
L_k_mem:    .asciz "mem"
L_k_active: .asciz "active"
L_k_rx:     .asciz "rx"
L_k_tx:     .asciz "tx"
L_k_uptime: .asciz "uptime_s"
L_k_rss:    .asciz "rss_kb"
L_k_rss_peak: .asciz "rss_peak_kb"
L_k_slots:  .asciz "slots"
L_k_kernel: .asciz "kernel"
L_k_initrd: .asciz "initrd"

L_s_idle:      .asciz "idle"
L_s_starting:  .asciz "starting"
L_s_running:   .asciz "running"
L_s_stopping:  .asciz "stopping"
L_s_stopped:   .asciz "stopped"
L_s_failed:    .asciz "failed"

L_ps_head:  .asciz "name=capybara\n"

// Absolute pointers to the state names. These have to live in a writable-at-
// load section, not __TEXT: a .quad pointing at text is a rebase the dyld
// cannot apply to read-only pages, and ld rejects it outright.
.section __DATA,__const
.p2align 3
L_state_tab:
    .quad L_s_idle
    .quad L_s_starting
    .quad L_s_running
    .quad L_s_stopping
    .quad L_s_stopped
    .quad L_s_failed

