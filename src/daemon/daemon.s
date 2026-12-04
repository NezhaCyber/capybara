// daemon.s -- everything between "the user typed start" and "there is a
// process with a pid file".
//
// The daemon does not re-exec itself. It forks once, the parent leaves, and the
// child carries on inside the same address space. That works because the fork
// happens before anything Objective-C has started a thread: no dispatch queues
// exist yet, no Virtualization objects have been built, so the child is free to
// create them from scratch.
//
// stdout and stderr go to $HOME/.capybara/capybara.log, because a VM that
// refuses to boot after the terminal has closed is otherwise a silent failure.

.include "sys.inc"
.include "capy.inc"

.text

// ---------------------------------------------------------------------------
// int capy_pid_read(void)
// Pid from the pid file, or 0 when there is no file or it is unreadable.
.globl  _capy_pid_read
.p2align 2
_capy_pid_read:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x9, _capy_pid_file@PAGE
    add     x9, x9, _capy_pid_file@PAGEOFF
    mov     x0, x9
    mov     w1, #O_RDONLY
    mov     x2, #0
    bl      _open
    cmp     w0, #0
    b.lt    9f

    mov     w19, w0
    mov     w0, w19
    add     x1, sp, #32
    mov     x2, #31
    bl      _read
    mov     w20, w0
    mov     w0, w19
    bl      _close

    cmp     w20, #0
    b.le    9f

    add     x9, sp, #32
    mov     w10, #0
    strb    w10, [x9, w20, uxtw]        // buf reads are short, but be sure

    mov     x0, x9
    bl      _cb_atou
    b       8f

9:  mov     w0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret

// ---------------------------------------------------------------------------
// int capy_pid_check(void)
// 1 when the recorded process exists, 0 otherwise. A pid file left behind by a
// crash is removed here instead of confusing the next start.
.globl  _capy_pid_check
.p2align 2
_capy_pid_check:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    bl      _capy_pid_read
    cbz     w0, .Lcheck_no
    mov     w19, w0

    mov     w0, w19
    mov     w1, #0                      // signal 0 probes for existence
    bl      _kill
    cbz     w0, .Lcheck_yes

    adrp    x9, _capy_pid_file@PAGE
    add     x9, x9, _capy_pid_file@PAGEOFF
    mov     x0, x9
    bl      _unlink
    b       .Lcheck_no

.Lcheck_yes:
    mov     w19, #1
    b       9f
.Lcheck_no:
    mov     w19, #0
9:  mov     w0, w19
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// int capy_pid_write(void)
.globl  _capy_pid_write
.p2align 2
_capy_pid_write:
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x9, _capy_pid_file@PAGE
    add     x9, x9, _capy_pid_file@PAGEOFF
    mov     x0, x9
    mov     w1, #(O_WRONLY | O_CREAT | O_TRUNC)
    mov     w2, #0644
    bl      _cb_open
    cmp     w0, #0
    b.lt    9f
    mov     w19, w0

    bl      _getpid
    sxtw    x0, w0
    add     x1, sp, #48
    bl      _cb_utoa
    mov     x20, x0                     // digit count

    mov     w0, w19
    add     x1, sp, #48
    mov     x2, x20
    bl      _cb_write_all

    add     x9, sp, #48
    mov     w10, #10                    // '\n'
    strb    w10, [x9, x20]
    mov     w0, w19
    add     x1, x9, x20                 // the newline sits at buf[len], not buf[0]
    mov     x2, #1
    bl      _cb_write_all

    mov     w0, w19
    bl      _close
    mov     w0, #0
    b       8f
9:  mov     w0, #-1
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #112
    ret

// ---------------------------------------------------------------------------
// void capy_pid_remove(void)
.globl  _capy_pid_remove
.p2align 2
_capy_pid_remove:
    adrp    x9, _capy_pid_file@PAGE
    add     x9, x9, _capy_pid_file@PAGEOFF
    mov     x0, x9
    b       _unlink

// ---------------------------------------------------------------------------
// void capy_on_sigterm(int sig /w0/)
// The only thing the handler is allowed to do: raise the flag the loop polls
// and let kevent come back with EINTR.
.globl  _capy_on_sigterm
.p2align 2
_capy_on_sigterm:
    adrp    x9, _capy_stop@PAGE
    add     x9, x9, _capy_stop@PAGEOFF
    mov     w10, #1
    str     w10, [x9]
    ret

// ---------------------------------------------------------------------------
// int capy_daemonize(void)
// Forks. In the parent this returns the child's pid straight away, so the CLI
// can report it and then wait for the control socket. In the child it returns
// 0 after detaching: own session, /dev/null on stdin, log file on stdout and
// stderr.
.globl  _capy_daemonize
.p2align 2
_capy_daemonize:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    bl      _fork
    cmp     w0, #0
    b.lt    .Ldz_fail
    b.gt    9f                          // parent keeps the child pid

    bl      _setsid
    cmp     w0, #0
    b.lt    .Ldz_fail

    adrp    x0, L_dev_null@PAGE
    add     x0, x0, L_dev_null@PAGEOFF
    mov     w1, #O_RDONLY
    mov     x2, #0
    bl      _open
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
    b.lt    9f
    mov     w19, w0
    mov     w0, w19
    mov     w1, #STDOUT_FILENO
    bl      _dup2
    mov     w0, w19
    mov     w1, #STDERR_FILENO
    bl      _dup2
    mov     w0, w19
    bl      _close

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.Ldz_fail:
    adrp    x0, L_fork_failed@PAGE
    add     x0, x0, L_fork_failed@PAGEOFF
    bl      _cb_die
    b       .Ldz_fail

// ---------------------------------------------------------------------------
// void capy_signals_install(void)
// SIGPIPE ignored: write(2) reports EPIPE and the proxy closes the connection
// on its own terms. SIGTERM and SIGHUP share one handler.
.globl  _capy_signals_install
.p2align 2
_capy_signals_install:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    mov     w0, #SIGPIPE
    mov     w1, #SIG_IGN
    bl      _signal

    mov     w0, #SIGTERM
    adrp    x1, _capy_on_sigterm@PAGE
    add     x1, x1, _capy_on_sigterm@PAGEOFF
    bl      _signal

    mov     w0, #SIGHUP
    adrp    x1, _capy_on_sigterm@PAGE
    add     x1, x1, _capy_on_sigterm@PAGEOFF
    bl      _signal

    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// int capy_listen_unix(const char *path /x0/)
// Non-blocking AF_UNIX listener at path, replacing a stale socket file.
.globl  _capy_listen_unix
.p2align 2
_capy_listen_unix:
    stp     x29, x30, [sp, #-176]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0

    mov     x0, x19
    bl      _unlink                     // a leftover socket is not an error

    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    bl      _socket
    cmp     w0, #0
    b.lt    .Llisten_fail
    mov     w20, w0

    mov     w0, w20
    mov     w1, #SOL_SOCKET
    mov     w2, #SO_NOSIGPIPE
    mov     w3, #1
    bl      _cb_setsockopt_int

    // sockaddr_un at sp+32, zeroed by hand
    add     x8, sp, #32
    mov     x9, #0
    str     x9, [x8]
    str     x9, [x8, #8]
    str     x9, [x8, #16]
    str     x9, [x8, #24]
    str     x9, [x8, #32]
    str     x9, [x8, #40]
    str     x9, [x8, #48]
    str     x9, [x8, #56]
    str     x9, [x8, #64]
    str     x9, [x8, #72]
    str     x9, [x8, #80]
    str     x9, [x8, #88]
    str     x9, [x8, #96]
    str     x9, [x8, #104]

    mov     w10, #AF_UNIX
    strb    w10, [x8, #SU_FAMILY]

    mov     x0, x19
    bl      _cb_strlen
    cmp     x0, #(SU_PATH_MAX - 1)
    b.hi    .Llisten_too_long

    add     x0, x8, #SU_PATH
    mov     x1, x19
    mov     x2, #(SU_PATH_MAX - 1)
    bl      _cb_strlcpy

    mov     x0, x19
    bl      _cb_strlen
    add     x2, x0, #(SU_PATH + 1)      // sun_len: family + path + NUL
    strb    w2, [x8, #SU_LEN]

    mov     w0, w20
    mov     x1, x8
    bl      _bind
    cmp     w0, #0
    b.lt    .Llisten_fail_close

    mov     w0, w20
    mov     w1, #16
    bl      _listen
    cmp     w0, #0
    b.lt    .Llisten_fail_close

    mov     w0, w20
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    mov     w0, w20
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #176
    ret

.Llisten_too_long:
    adrp    x0, L_path_long@PAGE
    add     x0, x0, L_path_long@PAGEOFF
    bl      _cb_note
.Llisten_fail_close:
    mov     w0, w20
    bl      _close
.Llisten_fail:
    mov     w0, #-1
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #176
    ret

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_dev_null:     .asciz "/dev/null"
L_fork_failed:  .asciz "fork failed"
L_path_long:    .asciz "socket path too long for sun_path"

.bss
.p2align 3
.globl  _capy_stop
_capy_stop:     .space 4
