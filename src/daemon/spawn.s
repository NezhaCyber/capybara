// spawn.s -- starting the daemon as a new process.
//
// fork() alone is not enough for the VM path. The child inherits a mach task
// and a Foundation runtime that Virtualization framework will not start in; it
// fails with a bare VZErrorDomain Code=1 and no explanation. That is what the
// daemon was doing before this file existed, and every test missed it because
// they all ran with --no-vm.
//
// exec'ing ourselves as `__daemon` gives the VM a process that never forked:
//
//   parent: fork -> return the child pid, wait for the control socket, exit
//   child:  setsid, stdio to the log, execv(self, "__daemon" + the same flags)
//
// The configuration travels as argv so the exec'd process re-parses it with the
// same code path the user's invocation used.

.include "sys.inc"
.include "capy.inc"

.text

// int capy_spawn_daemon(void)
// Parent returns the child pid; the child never returns.
.globl  _capy_spawn_daemon
.p2align 2
_capy_spawn_daemon:
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w9, #1024
    str     w9, [sp, #32]
    adrp    x9, _capy_exe_path@PAGE
    add     x9, x9, _capy_exe_path@PAGEOFF
    mov     x0, x9
    add     x1, sp, #32
    bl      __NSGetExecutablePath

    bl      _fork
    cmp     w0, #0
    b.lt    .Lspawn_fail
    b.gt    .Lspawn_done

    bl      _setsid

    adrp    x0, L_dev_null@PAGE
    add     x0, x0, L_dev_null@PAGEOFF
    mov     w1, #O_RDONLY
    mov     x2, #0
    bl      _cb_open
    cmp     w0, #0
    b.lt    1f
    mov     w19, w0
    mov     w0, w19
    mov     w1, #STDIN_FILENO
    bl      _dup2
    mov     w0, w19
    bl      _close

1:  adrp    x9, _capy_log_file@PAGE
    add     x9, x9, _capy_log_file@PAGEOFF
    mov     x0, x9
    mov     w1, #(O_WRONLY | O_CREAT | O_APPEND)
    mov     w2, #0644
    bl      _cb_open
    cmp     w0, #0
    b.lt    2f
    mov     w19, w0
    mov     w0, w19
    mov     w1, #STDOUT_FILENO
    bl      _dup2
    mov     w0, w19
    mov     w1, #STDERR_FILENO
    bl      _dup2
    mov     w0, w19
    bl      _close

2:  adrp    x19, _capy_daemon_argv@PAGE
    add     x19, x19, _capy_daemon_argv@PAGEOFF

    adrp    x9, _capy_exe_path@PAGE
    add     x9, x9, _capy_exe_path@PAGEOFF
    str     x9, [x19, #0]

    adrp    x9, L_v_daemon@PAGE
    add     x9, x9, L_v_daemon@PAGEOFF
    str     x9, [x19, #8]

    adrp    x9, L_flag_kernel@PAGE
    add     x9, x9, L_flag_kernel@PAGEOFF
    str     x9, [x19, #16]
    adrp    x9, _capy_kernel_path@PAGE
    add     x9, x9, _capy_kernel_path@PAGEOFF
    str     x9, [x19, #24]

    adrp    x9, L_flag_initrd@PAGE
    add     x9, x9, L_flag_initrd@PAGEOFF
    str     x9, [x19, #32]
    adrp    x9, _capy_initrd_path@PAGE
    add     x9, x9, _capy_initrd_path@PAGEOFF
    str     x9, [x19, #40]

    adrp    x9, L_flag_cpus@PAGE
    add     x9, x9, L_flag_cpus@PAGEOFF
    str     x9, [x19, #48]
    adrp    x9, _capy_cpu_str@PAGE
    add     x9, x9, _capy_cpu_str@PAGEOFF
    str     x9, [x19, #56]

    adrp    x9, L_flag_mem@PAGE
    add     x9, x9, L_flag_mem@PAGEOFF
    str     x9, [x19, #64]
    adrp    x9, _capy_mem_str@PAGE
    add     x9, x9, _capy_mem_str@PAGEOFF
    str     x9, [x19, #72]

    mov     x20, #10
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    ldr     w9, [x9]
    cbz     w9, 3f
    adrp    x9, L_flag_novm@PAGE
    add     x9, x9, L_flag_novm@PAGEOFF
    str     x9, [x19, x20, lsl #3]
    add     x20, x20, #1

3:  str     xzr, [x19, x20, lsl #3]

    adrp    x0, _capy_exe_path@PAGE
    add     x0, x0, _capy_exe_path@PAGEOFF
    mov     x1, x19
    bl      _execv

    // exec failed: there is nothing useful left to do in this process
    mov     w0, #EXIT_FAILURE
    bl      _exit
    brk     #0

.Lspawn_done:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

.Lspawn_fail:
    adrp    x0, L_fork_failed@PAGE
    add     x0, x0, L_fork_failed@PAGEOFF
    bl      _cb_die
    b       .Lspawn_fail

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_dev_null:     .asciz "/dev/null"
L_fork_failed:  .asciz "fork failed"
L_v_daemon:     .asciz "__daemon"
L_flag_kernel:  .asciz "--kernel"
L_flag_initrd:  .asciz "--initrd"
L_flag_cpus:    .asciz "--cpus"
L_flag_mem:     .asciz "--memory"
L_flag_novm:    .asciz "--no-vm"

// ---------------------------------------------------------------------------
.bss
.p2align 3
_capy_daemon_argv:  .space 128
_capy_exe_path:     .space 1024
.globl  _capy_cpu_str
_capy_cpu_str:      .space 24
.globl  _capy_mem_str
_capy_mem_str:      .space 24
