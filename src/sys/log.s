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

// void cb_note2(const char *a /x0/, const char *b /x1/)
// stderr line assembled from two strings, no formatting. Used for messages
// whose tail is a path.
.globl  _cb_note2
.p2align 2
_cb_note2:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x1

    mov     w0, #STDERR_FILENO
    adrp    x1, L_prefix@PAGE
    add     x1, x1, L_prefix@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    mov     x1, x20
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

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

// void cb_note(const char *msg /x0/)
// INFO line: [capybara] INFO  :: message, colored when stderr is a terminal.
.globl  _cb_note
.p2align 2
_cb_note:
    mov     x2, x0
    adrp    x0, L_lvl_info@PAGE
    add     x0, x0, L_lvl_info@PAGEOFF
    adrp    x1, L_c_info@PAGE
    add     x1, x1, L_c_info@PAGEOFF
    b       _cb_emit

// void cb_warn(const char *msg /x0/)
.globl  _cb_warn
.p2align 2
_cb_warn:
    mov     x2, x0
    adrp    x0, L_lvl_warn@PAGE
    add     x0, x0, L_lvl_warn@PAGEOFF
    adrp    x1, L_c_warn@PAGE
    add     x1, x1, L_c_warn@PAGEOFF
    b       _cb_emit

// void cb_fatal(const char *msg /x0/)
.globl  _cb_fatal
.p2align 2
_cb_fatal:
    mov     x2, x0
    adrp    x0, L_lvl_fatal@PAGE
    add     x0, x0, L_lvl_fatal@PAGEOFF
    adrp    x1, L_c_fatal@PAGE
    add     x1, x1, L_c_fatal@PAGEOFF
    b       _cb_emit

// void cb_debug(const char *msg /x0/)
// Detail a person does not need unless they are chasing the proxy.
.globl  _cb_debug
.p2align 2
_cb_debug:
    mov     x2, x0
    adrp    x0, L_lvl_debug@PAGE
    add     x0, x0, L_lvl_debug@PAGEOFF
    adrp    x1, L_c_debug@PAGE
    add     x1, x1, L_c_debug@PAGEOFF
    b       _cb_emit

// void cb_emit(level /x0/, color /x1/, msg /x2/)
// One log line on stderr: "capybara LEVEL  message", the brand dimmed and the
// level colored. Always colored, even into the log file: the daemon writes
// there instead of a tty, and `tail -f capybara.log` should still read as logs.
.p2align 2
_cb_emit:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0                     // level
    mov     x20, x1                     // level color
    mov     x21, x2                     // message

    mov     w0, #STDERR_FILENO
    adrp    x1, L_c_dim@PAGE
    add     x1, x1, L_c_dim@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_brand@PAGE
    add     x1, x1, L_brand@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_space@PAGE
    add     x1, x1, L_space@PAGEOFF
    bl      _cb_puts

    cbz     x20, 2f
    mov     w0, #STDERR_FILENO
    mov     x1, x20
    bl      _cb_puts
2:  mov     w0, #STDERR_FILENO
    mov     x1, x19
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_gutter@PAGE
    add     x1, x1, L_gutter@PAGEOFF
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    mov     x1, x21
    bl      _cb_puts
    mov     w0, #STDERR_FILENO
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
// Result lines a person reads directly: one glyph, a message, and an optional
// second string. Colored only when the destination is a terminal, so redirected
// output stays plain for scripts and test greps.

// void cb_title_out(const char *verb /x0/)
// void cb_title_err(const char *verb /x0/)
// The command banner: "capybara · verb" over a rule. stdout for results, stderr
// when the failure is the whole answer.
.globl  _cb_title_out
.p2align 2
_cb_title_out:
    mov     x1, x0
    mov     w0, #STDOUT_FILENO
    b       _cb_title

.globl  _cb_title_err
.p2align 2
_cb_title_err:
    mov     x1, x0
    mov     w0, #STDERR_FILENO
    b       _cb_title

// void cb_row(int fd /w0/, const char *glyph /x1/, const char *color /x2/,
//             const char *msg /x3/, const char *tail /x4/)
.p2align 2
_cb_row:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     w19, w0
    mov     x20, x1
    mov     x21, x2
    mov     x22, x3
    mov     x23, x4

    mov     w0, w19
    bl      _isatty
    mov     w24, w0

    cbz     w24, 1f
    mov     w0, w19
    mov     x1, x21
    bl      _cb_puts
1:  mov     w0, w19
    mov     x1, x20
    bl      _cb_puts
    cbz     w24, 2f
    mov     w0, w19
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
2:  mov     w0, w19
    adrp    x1, L_space@PAGE
    add     x1, x1, L_space@PAGEOFF
    bl      _cb_puts
    mov     w0, w19
    mov     x1, x22
    bl      _cb_puts
    cbz     x23, 3f
    mov     w0, w19
    mov     x1, x23
    bl      _cb_puts
3:  mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// The banner core: w0 = fd, x1 = verb.
.p2align 2
_cb_title:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     w19, w0
    mov     x20, x1

    mov     w0, w19
    bl      _isatty
    mov     w21, w0

    cbz     w21, 1f
    mov     w0, w19
    adrp    x1, L_c_title@PAGE
    add     x1, x1, L_c_title@PAGEOFF
    bl      _cb_puts
1:  mov     w0, w19
    adrp    x1, L_brand@PAGE
    add     x1, x1, L_brand@PAGEOFF
    bl      _cb_puts
    cbz     w21, 2f
    mov     w0, w19
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
2:  mov     w0, w19
    adrp    x1, L_title_sep@PAGE
    add     x1, x1, L_title_sep@PAGEOFF
    bl      _cb_puts
    cbz     w21, 3f
    mov     w0, w19
    adrp    x1, L_c_bold@PAGE
    add     x1, x1, L_c_bold@PAGEOFF
    bl      _cb_puts
3:  mov     w0, w19
    mov     x1, x20
    bl      _cb_puts
    cbz     w21, 4f
    mov     w0, w19
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
4:  mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    cbz     w21, 5f
    mov     w0, w19
    adrp    x1, L_c_dim@PAGE
    add     x1, x1, L_c_dim@PAGEOFF
    bl      _cb_puts
5:  mov     w0, w19
    adrp    x1, L_rule@PAGE
    add     x1, x1, L_rule@PAGEOFF
    bl      _cb_puts
    cbz     w21, 6f
    mov     w0, w19
    adrp    x1, L_c_reset@PAGE
    add     x1, x1, L_c_reset@PAGEOFF
    bl      _cb_puts
6:  mov     w0, w19
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    bl      _cb_puts

    ldr     x21, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// Success, note and failure rows. The success/failure glyphs each get their
// own color; a note is a dim dot, for something that is true but quiet.
.globl  _cb_ok
.p2align 2
_cb_ok:
    mov     x3, x0
    mov     x4, #0
    mov     w0, #STDOUT_FILENO
    adrp    x1, L_g_ok@PAGE
    add     x1, x1, L_g_ok@PAGEOFF
    adrp    x2, L_c_ok@PAGE
    add     x2, x2, L_c_ok@PAGEOFF
    b       _cb_row

.globl  _cb_info
.p2align 2
_cb_info:
    mov     x3, x0
    mov     x4, #0
    mov     w0, #STDOUT_FILENO
    adrp    x1, L_g_info@PAGE
    add     x1, x1, L_g_info@PAGEOFF
    adrp    x2, L_c_dim@PAGE
    add     x2, x2, L_c_dim@PAGEOFF
    b       _cb_row

// Failure: the row carries the reason, so it is a stderr line.
.globl  _cb_fail
.p2align 2
_cb_fail:
    mov     x3, x0
    mov     x4, #0
    mov     w0, #STDERR_FILENO
    adrp    x1, L_g_fail@PAGE
    add     x1, x1, L_g_fail@PAGEOFF
    adrp    x2, L_c_fail@PAGE
    add     x2, x2, L_c_fail@PAGEOFF
    b       _cb_row

// A failing row that is part of a report (doctor), so it stays on stdout.
.globl  _cb_fail_out
.p2align 2
_cb_fail_out:
    mov     x3, x0
    mov     x4, #0
    mov     w0, #STDOUT_FILENO
    adrp    x1, L_g_fail@PAGE
    add     x1, x1, L_g_fail@PAGEOFF
    adrp    x2, L_c_fail@PAGE
    add     x2, x2, L_c_fail@PAGEOFF
    b       _cb_row

// Two-part rows: a message that ends in a path or a value.
.globl  _cb_ok2
.p2align 2
_cb_ok2:
    mov     x3, x0
    mov     x4, x1
    mov     w0, #STDOUT_FILENO
    adrp    x1, L_g_ok@PAGE
    add     x1, x1, L_g_ok@PAGEOFF
    adrp    x2, L_c_ok@PAGE
    add     x2, x2, L_c_ok@PAGEOFF
    b       _cb_row

.globl  _cb_info2
.p2align 2
_cb_info2:
    mov     x3, x0
    mov     x4, x1
    mov     w0, #STDOUT_FILENO
    adrp    x1, L_g_info@PAGE
    add     x1, x1, L_g_info@PAGEOFF
    adrp    x2, L_c_dim@PAGE
    add     x2, x2, L_c_dim@PAGEOFF
    b       _cb_row

// A dim note on stderr, for the second line of an error (a log path, a hint).
.globl  _cb_info_err
.p2align 2
_cb_info_err:
    mov     x3, x0
    mov     x4, #0
    mov     w0, #STDERR_FILENO
    adrp    x1, L_g_info@PAGE
    add     x1, x1, L_g_info@PAGEOFF
    adrp    x2, L_c_dim@PAGE
    add     x2, x2, L_c_dim@PAGEOFF
    b       _cb_row

.globl  _cb_info2_err
.p2align 2
_cb_info2_err:
    mov     x3, x0
    mov     x4, x1
    mov     w0, #STDERR_FILENO
    adrp    x1, L_g_info@PAGE
    add     x1, x1, L_g_info@PAGEOFF
    adrp    x2, L_c_dim@PAGE
    add     x2, x2, L_c_dim@PAGEOFF
    b       _cb_row

.globl  _cb_fail2
.p2align 2
_cb_fail2:
    mov     x3, x0
    mov     x4, x1
    mov     w0, #STDERR_FILENO
    adrp    x1, L_g_fail@PAGE
    add     x1, x1, L_g_fail@PAGEOFF
    adrp    x2, L_c_fail@PAGE
    add     x2, x2, L_c_fail@PAGEOFF
    b       _cb_row

// void cb_out(const char *s /x0/)
// stdout, for CLI results the user actually asks for.
.globl  _cb_out
.p2align 2
_cb_out:
    mov     x1, x0
    mov     w0, #STDOUT_FILENO
    b       _cb_puts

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
L_brand:     .asciz "capybara"
L_lvl_info:  .asciz "INFO"
L_lvl_warn:  .asciz "WARN"
L_lvl_fatal: .asciz "FATAL"
L_lvl_debug: .asciz "DEBUG"
L_c_info:    .asciz "\033[36m"
L_c_warn:    .asciz "\033[33m"
L_c_fatal:   .asciz "\033[31m"
L_c_debug:   .asciz "\033[90m"
L_c_reset:   .asciz "\033[0m"
L_c_dim:     .asciz "\033[2m"
L_c_bold:    .asciz "\033[1m"
L_c_title:   .asciz "\033[1;36m"
L_c_ok:      .asciz "\033[32m"
L_c_fail:    .asciz "\033[31m"
L_g_ok:      .asciz "✔"
L_g_info:    .asciz "·"
L_g_fail:    .asciz "✖"
L_title_sep: .asciz " · "
L_gutter:    .asciz "  "
L_rule:      .asciz "──────────────────────────────"
L_space:
    .asciz " "
L_colon:
    .asciz ": "
L_nl:
    .asciz "\n"

// void cb_puts_err(const char *s /x0/)
// Raw stderr write, no prefix and no newline. Used for usage text, which
// already carries its own line breaks.
.globl  _cb_puts_err
.p2align 2
_cb_puts_err:
    mov     x1, x0
    mov     w0, #STDERR_FILENO
    b       _cb_puts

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
