// paths.s -- the literals behind $HOME/.capybara, plus the runtime buffers
// that hold the expanded paths.
//
// Everything is computed once by capy_home_init() before main() looks at
// anything else. The result is three absolute paths and the directory creation
// that makes them valid. Nothing re-derives them, so a chdir later in the
// process cannot pull the rug out.
//
// The buffers sit in .bss and are exactly CAPY_HOME_MAX bytes; the only way to
// overflow them is for $HOME to be longer than a path struct field, which the
// init routine checks and refuses.

.include "sys.inc"
.include "capy.inc"

.text

// ---------------------------------------------------------------------------
// void capy_paths_init(void)
// Expands the directory from $HOME and assembles every path we use.
// Exits non-zero if $HOME is missing or too long.
.globl  _capy_paths_init
.p2align 2
_capy_paths_init:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    adrp    x0, L_env_home@PAGE
    add     x0, x0, L_env_home@PAGEOFF
    bl      _getenv
    cbz     x0, .Lno_home
    mov     x19, x0

    mov     x0, x19
    bl      _cb_strlen
    mov     x20, x0                 // home length

    // home + "/.capybara" + NUL has to fit
    adrp    x9, _capy_dir@PAGE
    add     x9, x9, _capy_dir@PAGEOFF
    cmp     x20, #(CAPY_HOME_MAX - 16)
    b.hi    .Ltoo_long

    // _capy_dir = $HOME + "/.capybara"
    mov     x0, x9
    mov     x1, x19
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy
    adrp    x0, _capy_dir@PAGE
    add     x0, x0, _capy_dir@PAGEOFF
    add     x0, x0, x20
    adrp    x1, L_slash_capybara@PAGE
    add     x1, x1, L_slash_capybara@PAGEOFF
    mov     x2, #(CAPY_HOME_MAX - 16)
    bl      _cb_strlcpy

    // each leaf: _capy_dir + suffix
    adrp    x21, _capy_dir@PAGE
    add     x21, x21, _capy_dir@PAGEOFF

    bl      _capy_join_docker
    bl      _capy_join_control
    bl      _capy_join_pid
    bl      _capy_join_log

    // create $HOME/.capybara, mode 0700. EEXIST is the normal case.
    mov     x0, x21
    mov     w1, #0700
    bl      _mkdir
    cmp     w0, #0
    b.ge    9f
    bl      _cb_errno
    cmp     w0, #EEXIST
    b.eq    9f
    mov     w19, w0
    adrp    x0, L_what_mkdir@PAGE
    add     x0, x0, L_what_mkdir@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    mov     w2, w19
    bl      _cb_log_errno
    mov     w0, #EXIT_FAILURE
    bl      _exit

9:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

.Lno_home:
    adrp    x0, L_err_no_home@PAGE
    add     x0, x0, L_err_no_home@PAGEOFF
    bl      _cb_die
    b       .Lno_home

.Ltoo_long:
    adrp    x0, L_err_long_home@PAGE
    add     x0, x0, L_err_long_home@PAGEOFF
    bl      _cb_die
    b       .Ltoo_long

// The four joins are trivial and kept separate only so the call sites above
// read as a list. Each is dir + fixed suffix into its own .bss buffer.
.p2align 2
_capy_join_docker:
    adrp    x0, _capy_docker_sock@PAGE
    add     x0, x0, _capy_docker_sock@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    b       .Ljoin_docker_tail

_capy_join_control:
    adrp    x0, _capy_control_sock@PAGE
    add     x0, x0, _capy_control_sock@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    b       .Ljoin_control_tail

_capy_join_pid:
    adrp    x0, _capy_pid_file@PAGE
    add     x0, x0, _capy_pid_file@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    b       .Ljoin_pid_tail

_capy_join_log:
    adrp    x0, _capy_log_file@PAGE
    add     x0, x0, _capy_log_file@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    b       .Ljoin_log_tail

// Actual copying. Tail position: x0 = dst buffer, x1 = dir.
.p2align 2
.Ljoin_docker_tail:
    adrp    x2, L_sfx_docker@PAGE
    add     x2, x2, L_sfx_docker@PAGEOFF
    b       .Ljoin_common
.Ljoin_control_tail:
    adrp    x2, L_sfx_control@PAGE
    add     x2, x2, L_sfx_control@PAGEOFF
    b       .Ljoin_common
.Ljoin_pid_tail:
    adrp    x2, L_sfx_pid@PAGE
    add     x2, x2, L_sfx_pid@PAGEOFF
    b       .Ljoin_common
.Ljoin_log_tail:
    adrp    x2, L_sfx_log@PAGE
    add     x2, x2, L_sfx_log@PAGEOFF
    b       .Ljoin_common

// x0 dst, x1 dir, x2 suffix -> strlcpy(dst, dir, MAX) then strlcpy(dst+len(dir), sfx)
.Ljoin_common:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     x19, x0
    mov     x21, x2

    mov     x0, x19
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy

    mov     x0, x19
    bl      _cb_strlen
    add     x0, x19, x0
    mov     x1, x21
    mov     x2, #64
    bl      _cb_strlcpy

    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// const char *capy_home_dir(void) and friends. Trivial accessors so callers do
// not each repeat the adrp/add pair.
.globl  _capy_home_dir
_capy_home_dir:
    adrp    x0, _capy_dir@PAGE
    add     x0, x0, _capy_dir@PAGEOFF
    ret

.globl  _capy_docker_path
_capy_docker_path:
    adrp    x0, _capy_docker_sock@PAGE
    add     x0, x0, _capy_docker_sock@PAGEOFF
    ret

.globl  _capy_control_path
_capy_control_path:
    adrp    x0, _capy_control_sock@PAGE
    add     x0, x0, _capy_control_sock@PAGEOFF
    ret

.globl  _capy_pid_path
_capy_pid_path:
    adrp    x0, _capy_pid_file@PAGE
    add     x0, x0, _capy_pid_file@PAGEOFF
    ret

.globl  _capy_log_path
_capy_log_path:
    adrp    x0, _capy_log_file@PAGE
    add     x0, x0, _capy_log_file@PAGEOFF
    ret

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_env_home:         .asciz "HOME"
L_slash_capybara:   .asciz "/.capybara"
L_sfx_docker:       .asciz "/docker.sock"
L_sfx_control:      .asciz "/control.sock"
L_sfx_pid:          .asciz "/capybara.pid"
L_sfx_log:          .asciz "/capybara.log"
L_what_mkdir:       .asciz "cannot create"
L_err_no_home:      .asciz "HOME is not set"
L_err_long_home:    .asciz "HOME is too long"

// ---------------------------------------------------------------------------
.bss
.p2align 4
.globl  _capy_dir
_capy_dir:          .space CAPY_HOME_MAX
.globl  _capy_docker_sock
_capy_docker_sock:  .space CAPY_HOME_MAX
.globl  _capy_control_sock
_capy_control_sock: .space CAPY_HOME_MAX
.globl  _capy_pid_file
_capy_pid_file:     .space CAPY_HOME_MAX
.globl  _capy_log_file
_capy_log_file:     .space CAPY_HOME_MAX
