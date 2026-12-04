// argv.s -- argument surface.
//
// The CLI is small enough that a hand-written scan beats anything general.
// argv[0] is the program, argv[1] is the verb, and everything after that is
// flags in the form --name value. No equals forms, no combined short flags;
// refusing them quietly is better than half-supporting them.

.include "sys.inc"
.include "capy.inc"

.text

// ---------------------------------------------------------------------------
// void capy_argv_set(int argc /w0/, char **argv /x1/)
.globl  _capy_argv_set
.p2align 2
_capy_argv_set:
    adrp    x9, _capy_argc@PAGE
    add     x9, x9, _capy_argc@PAGEOFF
    str     w0, [x9]
    adrp    x9, _capy_argv@PAGE
    add     x9, x9, _capy_argv@PAGEOFF
    str     x1, [x9]
    ret

// ---------------------------------------------------------------------------
// int capy_argc(void)
.globl  _capy_argc_of
.p2align 2
_capy_argc_of:
    adrp    x9, _capy_argc@PAGE
    add     x9, x9, _capy_argc@PAGEOFF
    ldr     w0, [x9]
    ret

// ---------------------------------------------------------------------------
// char *capy_arg_at(int i /w0/)
// NULL when out of range.
.globl  _capy_arg_at
.p2align 2
_capy_arg_at:
    adrp    x9, _capy_argc@PAGE
    add     x9, x9, _capy_argc@PAGEOFF
    ldr     w10, [x9]
    cmp     w0, w10
    b.hs    9f
    sxtw    x11, w0
    adrp    x9, _capy_argv@PAGE
    add     x9, x9, _capy_argv@PAGEOFF
    ldr     x9, [x9]
    ldr     x0, [x9, x11, lsl #3]
    ret
9:  mov     x0, #0
    ret

// ---------------------------------------------------------------------------
// char *capy_flag_value(const char *name /x0/)
// Scans argv[2..] for name and returns the following argument. The last
// occurrence wins, matching how people expect repeated flags to behave.
.globl  _capy_flag_value
.p2align 2
_capy_flag_value:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     x19, x0                     // wanted flag
    mov     w20, #2                     // argv index
    mov     x21, #0                     // last value seen

    adrp    x9, _capy_argc@PAGE
    add     x9, x9, _capy_argc@PAGEOFF
    ldr     w10, [x9]
    str     w10, [sp, #40]

1:  ldr     w9, [sp, #40]
    cmp     w20, w9
    b.hs    9f

    mov     w0, w20
    bl      _capy_arg_at
    cbz     x0, 9f

    mov     x0, x0
    mov     x1, x19
    bl      _cb_streq
    cbz     w0, 2f

    // value follows, if there is one
    add     w9, w20, #1
    ldr     w10, [sp, #40]
    cmp     w9, w10
    b.hs    9f
    add     w0, w20, #1
    bl      _capy_arg_at
    mov     x21, x0
    add     w20, w20, #2
    b       1b

2:  add     w20, w20, #1
    b       1b

9:  mov     x0, x21
    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// int capy_flag_present(const char *name /x0/)
.globl  _capy_flag_present
.p2align 2
_capy_flag_present:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     w20, #2

    adrp    x9, _capy_argc@PAGE
    add     x9, x9, _capy_argc@PAGEOFF
    ldr     w9, [x9]
    cmp     w20, w9
    b.hs    8f

1:  cmp     w20, w9
    b.hs    8f
    mov     w0, w20
    bl      _capy_arg_at
    cbz     x0, 8f
    mov     x1, x19
    bl      _cb_streq
    cbnz    w0, 9f
    add     w20, w20, #1
    b       1b

8:  mov     w0, #0
    b       7f
9:  mov     w0, #1
7:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
.bss
.p2align 3
_capy_argc:     .space 4
.p2align 3
_capy_argv:     .space 8
