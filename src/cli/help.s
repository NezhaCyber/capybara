// help.s -- the help screen, and the one place it is printed.
//
// The text itself lives in src/sys/i18n.s, wrapped in the same ANSI codes the
// rest of the CLI uses: the product name, section headers, command names and
// default-value notes. Keeping the codes in the text means there is one copy
// per language instead of a styled copy and a plain copy to keep in sync.
//
// Colour is a terminal affordance, not a property of the text. When the
// destination is not a tty, or NO_COLOR is set, the escapes are stripped on
// the way out, so `capybara help > file` and every grep in the test suite see
// the same words a person sees.

.include "sys.inc"
.include "capy.inc"
.include "i18n.inc"

.equ HELP_BUF_MAX, 4096
.equ ESC,          27
.equ BRACKET,      91
.equ CSI_FIRST,    0x40
.equ CSI_LAST,     0x7e

.text

// void capy_help(int fd /w0/)
.globl  _capy_help
.p2align 2
_capy_help:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     w19, w0                      // destination

    mov     w0, #MSG_HELP
    bl      _capy_msg
    mov     x20, x0

    mov     w0, w19
    bl      _isatty
    cmp     w0, #1
    b.ne    .Lhelp_plain

    // https://no-color.org: set at all, whatever the value, means no colour
    adrp    x0, L_env_no_color@PAGE
    add     x0, x0, L_env_no_color@PAGEOFF
    bl      _getenv
    cbnz    x0, .Lhelp_plain

    mov     x0, x20
    bl      _cb_strlen
    mov     x2, x0
    mov     x1, x20
    mov     w0, w19
    bl      _cb_write_all
    b       .Lhelp_out

    // Not a terminal: copy what is left after removing every CSI sequence,
    // then write once. Truncation is impossible in practice (the text is well
    // under a kilobyte and a half) but the cap is checked rather than assumed.
.Lhelp_plain:
    adrp    x21, _capy_help_buf@PAGE
    add     x21, x21, _capy_help_buf@PAGEOFF
    mov     x9, x20                      // source
    mov     x22, #0                      // written

1:  ldrb    w10, [x9], #1
    cbz     w10, 5f
    cmp     w10, #ESC
    b.ne    3f
    ldrb    w11, [x9]
    cmp     w11, #BRACKET
    b.ne    3f

    add     x9, x9, #1                   // consume '['
2:  ldrb    w11, [x9], #1
    cbz     w11, 5f
    cmp     w11, #CSI_FIRST
    b.lo    2b
    cmp     w11, #CSI_LAST
    b.hi    2b
    b       1b

3:  mov     x12, #HELP_BUF_MAX
    sub     x12, x12, #1
    cmp     x22, x12
    b.hs    1b
    strb    w10, [x21, x22]
    add     x22, x22, #1
    b       1b

5:  strb    wzr, [x21, x22]
    mov     w0, w19
    mov     x1, x21
    mov     x2, x22
    bl      _cb_write_all

.Lhelp_out:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

.section __TEXT,__const
L_env_no_color: .asciz "NO_COLOR"

.section __DATA,__bss
.p2align 4
_capy_help_buf: .space HELP_BUF_MAX
