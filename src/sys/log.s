// log.s -- stderr formatting and process termination helpers.
//
// Everything goes to fd 2 through one write loop. The daemon replaces fd 1/2
// with the log file after fork, so these helpers do not need to know whether
// they are talking to a terminal or a file.
//
// No buffering: each log line is a single write(2) where possible, which keeps
// interleaving sane if anything else ever writes to the same fd.

.include "sys.inc"

.text

// ---------------------------------------------------------------------------
// int cb_write_all(int fd /w0/, const void *buf /x1/, size_t len /x2/)
// Returns 0 on success, or the errno from the failing write.
// Handles short writes and EINTR; a zero-length write is a no-op success.
.globl  _cb_write_all
.p2align 2
_cb_write_all:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     w19, w0                 // fd
    mov     x20, x1                 // cursor
    mov     x21, x2                 // remaining

1:  cbz     x21, 9f
    mov     w0, w19
    mov     x1, x20
    mov     x2, x21
    bl      _write
    cmp     x0, #0
    b.lt    2f
    add     x20, x20, x0
    sub     x21, x21, x0
    b       1b

2:  bl      _cb_errno
    cmp     w0, #EINTR
    b.eq    1b
    mov     w22, w0
    mov     w0, w22
    b       8f

9:  mov     w0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// int cb_puts(int fd /w0/, const char *s /x1/)
// strlen + write_all in one call.
.globl  _cb_puts
.p2align 2
_cb_puts:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    mov     x20, x1
    mov     x0, x20
    bl      _cb_strlen
    mov     x2, x0
    mov     w0, w19
    mov     x1, x20
    bl      _cb_write_all

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// int cb_errno(void)
// ___error returns a pointer into the thread-local errno slot, not the value,
// so this is a load, not a tail branch.
.globl  _cb_errno
.p2align 2
_cb_errno:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    bl      ___error
    ldr     w0, [x0]
    ldp     x29, x30, [sp], #16
    ret

// ---------------------------------------------------------------------------
// void cb_log_errno(const char *what /x0/, const char *path /x1/)
// Prints "capybara: <what> <path>: <errno number>\n" to stderr.
// Numeric errno only -- strerror costs a locale lookup and the codes we emit
// are the ones a user can look up in errno.h.
.globl  _cb_log_errno
.p2align 2
_cb_log_errno:
    stp     x29, x30, [sp, #-144]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0
    mov     x20, x1
    mov     w21, w2                 // saved errno from the caller

    adrp    x1, L_prefix@PAGE
    add     x1, x1, L_prefix@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts

    cbz     x20, 1f
    adrp    x1, L_space@PAGE
    add     x1, x1, L_space@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    mov     w0, #STDERR_FILENO
    mov     x1, x20
    bl      _cb_puts
1:
    adrp    x1, L_colon@PAGE
    add     x1, x1, L_colon@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    sxtw    x0, w21
    add     x1, sp, #48
    bl      _cb_utoa
    add     x1, sp, #48
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #144
    ret

// ---------------------------------------------------------------------------
// void cb_die(const char *msg /x0/)
// Last words before exit(1). No cleanup, no atexit handlers.
.globl  _cb_die
.p2align 2
_cb_die:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    adrp    x1, L_prefix@PAGE
    add     x1, x1, L_prefix@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts

    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    mov     w0, #EXIT_FAILURE
    bl      _exit
    brk     #0

// ---------------------------------------------------------------------------
// void cb_note(const char *msg /x0/)
// Informal progress line, stderr without the failure framing.
.globl  _cb_note
.p2align 2
_cb_note:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    adrp    x1, L_prefix@PAGE
    add     x1, x1, L_prefix@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    mov     w0, #STDERR_FILENO
    bl      _cb_puts

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// void cb_out(const char *s /x0/)
// stdout, for CLI results the user actually asks for.
.globl  _cb_out
.p2align 2
_cb_out:
    mov     x1, x0
    mov     w0, #STDOUT_FILENO
    b       _cb_puts

// ---------------------------------------------------------------------------
// void cb_out_n(const char *s /x0/, size_t len /x1/)
.globl  _cb_out_n
.p2align 2
_cb_out_n:
    mov     x2, x1
    mov     x1, x0
    mov     w0, #STDOUT_FILENO
    b       _cb_write_all

.section __TEXT,__const
.p2align 3
L_prefix:
    .asciz "capybara: "
L_space:
    .asciz " "
L_colon:
    .asciz ": "
L_nl:
    .asciz "\n"

// ---------------------------------------------------------------------------
// void cb_puts_err(const char *s /x0/)
// Raw stderr write, no prefix and no newline. Used for usage text, which
// already carries its own line breaks.
.globl  _cb_puts_err
.p2align 2
_cb_puts_err:
    mov     x1, x0
    mov     w0, #STDERR_FILENO
    b       _cb_puts

// ---------------------------------------------------------------------------
// void cb_line(const char *s /x0/)
// s plus a newline on stderr. For continuation lines of an error.
.globl  _cb_line
.p2align 2
_cb_line:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret
