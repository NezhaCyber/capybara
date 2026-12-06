// mcp.s -- `capybara mcp`: hand the terminal to the MCP server.
//
// The server is a separate binary because it must not link
// Virtualization.framework. This verb is how people find it: the help text
// lists one command set, and this execs the sibling binary, so nobody has to
// remember two program names.
//
// exec, not fork. The CLI has nothing left to do, and the server has to
// inherit stdin and stdout exactly as the caller left them -- an MCP client
// pipes JSON in and reads JSON out.

.include "sys.inc"
.include "capy.inc"
.include "i18n.inc"

.equ MCP_PATH_MAX, 1024
.equ MCP_ARGV_MAX, 32

// access(2); sys.inc carries F_OK, R_OK and W_OK only
.equ X_OK, 1

.text

// int capy_mcp_exec(void)
// Replaces the process with capybara-mcp. Only returns when that fails, with
// the exit code to use.
.globl  _capy_mcp_exec
.p2align 2
_capy_mcp_exec:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    sub     sp, sp, #1408
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    // sp+64   path[1024]
    // sp+1088 argv[32]

    // argv for the child: [binary, everything after `capybara mcp`, NULL]
    add     x22, sp, #1088
    mov     x20, #1
    mov     w21, #2
1:  mov     w0, w21
    bl      _capy_arg_at
    cbz     x0, 2f
    str     x0, [x22, x20, lsl #3]
    add     x20, x20, #1
    add     w21, w21, #1
    cmp     x20, #(MCP_ARGV_MAX - 1)
    b.lo    1b
2:  str     xzr, [x22, x20, lsl #3]

    // Where is this executable? argv[0] may be a bare name from PATH.
    add     x0, sp, #64
    mov     w9, #(MCP_PATH_MAX - 8)
    str     w9, [sp, #48]
    add     x1, sp, #48
    bl      __NSGetExecutablePath
    cbnz    w0, .Lmcp_bare

    add     x19, sp, #64
    mov     x20, #0
3:  ldrb    w9, [x19, x20]
    cbz     w9, 4f
    add     x20, x20, #1
    b       3b
4:  mov     x21, x20
5:  cbz     x21, .Lmcp_bare            // no slash: nothing to sit next to
    sub     x21, x21, #1
    ldrb    w9, [x19, x21]
    cmp     w9, #47                    // '/'
    b.ne    5b

    add     x9, x19, x21
    add     x9, x9, #1
    mov     x0, x9
    adrp    x1, L_mcp_name@PAGE
    add     x1, x1, L_mcp_name@PAGEOFF
    mov     x2, #16
    bl      _cb_strlcpy

    mov     x0, x19
    mov     w1, #X_OK
    bl      _access
    cbnz    w0, .Lmcp_bare

    str     x19, [x22]
    mov     x0, x19
    mov     x1, x22
    bl      _execv

    // installed somewhere else: let PATH decide, and say so if that fails too
.Lmcp_bare:
    adrp    x9, L_mcp_name@PAGE
    add     x9, x9, L_mcp_name@PAGEOFF
    str     x9, [x22]
    mov     x0, x9
    mov     x1, x22
    bl      _execvp

    mov     w0, #MSG_MCP_MISSING
    bl      _capy_msg
    bl      _cb_fail
    mov     w0, #127

    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    add     sp, sp, #1408
    ldp     x29, x30, [sp], #16
    ret

.section __TEXT,__const
L_mcp_name:     .asciz "capybara-mcp"
