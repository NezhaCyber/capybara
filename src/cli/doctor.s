// doctor.s -- what this machine is missing, and the command that fixes it.
//
// Colima's documented flow starts with a manual symlink:
//
//   mkdir -p ~/.docker/cli-plugins
//   ln -sfn "$(brew --prefix)/opt/docker-compose/bin/docker-compose" \
//           ~/.docker/cli-plugins/docker-compose
//
// and then a manual context switch. Both are the kind of step that works the
// second time and wastes an evening the first. `capybara doctor` asks the
// system these questions directly and prints the fix next to the failure.
//
// Every probe is a shell one-liner run through system(3); the exit status is
// the answer. Nothing is parsed, so a Docker release that changes its output
// cannot break this.

.include "sys.inc"
.include "capy.inc"
.include "i18n.inc"

// struct check { name, probe, fix }  -- 24 bytes, terminated by a null name
.equ CHK_SIZE, 24

.text

.globl  _capy_doctor
.p2align 2
_capy_doctor:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    adrp    x0, L_v_doctor@PAGE
    add     x0, x0, L_v_doctor@PAGEOFF
    bl      _cb_title_out

    adrp    x19, L_checks@PAGE
    add     x19, x19, L_checks@PAGEOFF
    mov     w20, #0                     // failures

.Ldoc_loop:
    ldr     x9, [x19, #0]               // name
    cbz     x9, .Ldoc_done

    ldr     x0, [x19, #8]               // probe
    bl      _system
    cbz     w0, .Ldoc_ok

    ldr     x0, [x19, #0]
    bl      _cb_fail_out
    adrp    x0, L_fix_prefix@PAGE
    add     x0, x0, L_fix_prefix@PAGEOFF
    ldr     x1, [x19, #16]
    bl      _cb_info2
    add     w20, w20, #1
    b       .Ldoc_next

.Ldoc_ok:
    ldr     x0, [x19, #0]
    bl      _cb_ok

.Ldoc_next:
    add     x19, x19, #CHK_SIZE
    b       .Ldoc_loop

.Ldoc_done:
    cbnz    w20, 1f
    mov     w0, #0
    b       9f
1:  mov     w0, #1

9:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// int capy_context_setup(void)
// Creates and selects the docker context, which Colima users have to do by
// hand. $HOME is expanded by the shell, so the socket path needs no building.
// Returns 0 when the context is selected afterwards.
//
// Two docker CLI starts are ~1 s cold and ~40 ms warm, which is most of what
// `start` still costs. So the selection is remembered: after it succeeds,
// <dir>/context-ok is recreated, and a later start skips the docker calls
// unless ~/.docker/config.json has changed since (which is what every
// `docker context use` does).
.globl  _capy_context_setup
.p2align 2
_capy_context_setup:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    bl      _capy_context_fresh
    cbnz    w0, .Lctx_ok

    adrp    x0, L_p_docker@PAGE
    add     x0, x0, L_p_docker@PAGEOFF
    bl      _system
    cbnz    w0, .Lctx_no

    adrp    x0, L_cmd_create@PAGE
    add     x0, x0, L_cmd_create@PAGEOFF
    bl      _system

    adrp    x0, L_cmd_use@PAGE
    add     x0, x0, L_cmd_use@PAGEOFF
    bl      _system
    cbnz    w0, .Lctx_no

    bl      _capy_context_mark

.Lctx_ok:
    mov     w0, #0
    b       9f
.Lctx_no:
    mov     w0, #-1
9:  ldp     x29, x30, [sp], #32
    ret

// void capy_context_mark(void)
// Records "the context was selected just now". Recreated rather than opened in
// place: writing to an existing empty file does not move its mtime.
.p2align 2
_capy_context_mark:
    sub     sp, sp, #1088
    stp     x29, x30, [sp]
    mov     x29, sp

    add     x0, sp, #16
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    mov     x2, #1024
    bl      _cb_strlcpy
    add     x0, sp, #16
    bl      _cb_strlen
    add     x9, sp, #16
    add     x0, x9, x0
    adrp    x1, L_sfx_ctx_marker@PAGE
    add     x1, x1, L_sfx_ctx_marker@PAGEOFF
    mov     x2, #64
    bl      _cb_strlcpy

    add     x0, sp, #16
    bl      _unlink
    add     x0, sp, #16
    mov     w1, #(O_WRONLY | O_CREAT)
    mov     w2, #0644
    bl      _open
    cmp     w0, #0
    b.lt    9f
    bl      _close
9:  ldp     x29, x30, [sp]
    add     sp, sp, #1088
    ret

// int capy_context_fresh(void)
// 1 when context-ok is at least as new as ~/.docker/config.json: the context is
// still the one we selected, so the docker CLI does not have to be started to
// say so again.
.p2align 2
_capy_context_fresh:
    sub     sp, sp, #1408
    stp     x29, x30, [sp]
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    // $HOME/.docker/config.json in the buffer at sp+64
    add     x0, sp, #64
    adrp    x1, _capy_user_home@PAGE
    add     x1, x1, _capy_user_home@PAGEOFF
    mov     x2, #1088
    bl      _cb_strlcpy
    add     x0, sp, #64
    bl      _cb_strlen
    add     x9, sp, #64
    add     x0, x9, x0
    adrp    x1, L_sfx_docker_cfg@PAGE
    add     x1, x1, L_sfx_docker_cfg@PAGEOFF
    mov     x2, #64
    bl      _cb_strlcpy

    add     x0, sp, #64
    add     x1, sp, #1200               // struct stat, 144 bytes
    bl      _stat
    cbnz    w0, .Lfresh_no
    ldr     x20, [sp, #(1200 + 48)]     // config.json mtime.tv_sec
    ldr     x21, [sp, #(1200 + 56)]     // mtime.tv_nsec

    // <dir>/context-ok
    add     x0, sp, #64
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    mov     x2, #1088
    bl      _cb_strlcpy
    add     x0, sp, #64
    bl      _cb_strlen
    add     x9, sp, #64
    add     x0, x9, x0
    adrp    x1, L_sfx_ctx_marker@PAGE
    add     x1, x1, L_sfx_ctx_marker@PAGEOFF
    mov     x2, #64
    bl      _cb_strlcpy

    add     x0, sp, #64
    add     x1, sp, #1200
    bl      _stat
    cbnz    w0, .Lfresh_no
    ldr     x22, [sp, #(1200 + 48)]     // marker mtime.tv_sec
    ldr     x23, [sp, #(1200 + 56)]

    cmp     x22, x20
    b.lo    .Lfresh_no
    b.hi    .Lfresh_yes
    cmp     x23, x21
    b.hs    .Lfresh_yes
.Lfresh_no:
    mov     w0, #0
    b       9f
.Lfresh_yes:
    mov     w0, #1

9:  ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp]
    add     sp, sp, #1408
    ret

// int capy_context_release(void)
// Selects the "default" docker context. Not called by stop: on macOS default
// points at /var/run/docker.sock, which does not exist, so handing the context
// back turns every docker command into a confusing missing-socket error. The
// context stays on capybara after stop, like Colima; switching back is one
// `docker context use default` away.
// Leaving it pointed at a socket that no
// longer has a daemon behind it breaks `docker compose` for everything else on
// the machine, which is a worse outcome than not having tried capybara.
.globl  _capy_context_release
.p2align 2
_capy_context_release:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    adrp    x0, L_p_docker@PAGE
    add     x0, x0, L_p_docker@PAGEOFF
    bl      _system
    cbnz    w0, .Lrel_no

    adrp    x0, L_cmd_release@PAGE
    add     x0, x0, L_cmd_release@PAGEOFF
    bl      _system
    cbnz    w0, .Lrel_no

    mov     w0, #0
    b       9f
.Lrel_no:
    mov     w0, #-1
9:  ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// The probes. $HOME is expanded by the shell that runs them, so the paths do
// not have to be built here.
.section __DATA,__const
.p2align 3
L_checks:
    .quad   L_n_docker
    .quad   L_p_docker
    .quad   L_f_docker
    .quad   L_n_compose
    .quad   L_p_compose
    .quad   L_f_compose
    .quad   L_n_image
    .quad   L_p_image
    .quad   L_f_image
    .quad   L_n_daemon
    .quad   L_p_daemon
    .quad   L_f_daemon
    .quad   L_n_engine
    .quad   L_p_engine
    .quad   L_f_engine
    .quad   L_n_ctx
    .quad   L_p_ctx
    .quad   L_f_ctx
    .quad   0
    .quad   0
    .quad   0

.section __TEXT,__const
.p2align 3
L_v_doctor: .asciz "doctor"
L_fix_prefix: .asciz "fix: "

L_n_docker:  .asciz "docker CLI"
L_p_docker:  .asciz "command -v docker >/dev/null 2>&1"
L_f_docker:  .asciz "brew install docker"

L_n_compose: .asciz "docker compose plugin"
L_p_compose: .asciz "docker compose version >/dev/null 2>&1"
L_f_compose: .asciz "brew install docker-compose && mkdir -p ~/.docker/cli-plugins && ln -sfn \"$(brew --prefix)/opt/docker-compose/bin/docker-compose\" ~/.docker/cli-plugins/docker-compose"

L_n_image:   .asciz "guest image"
L_p_image:   .asciz "test -r \"$HOME/.capybara/vmlinuz\" && test -r \"$HOME/.capybara/initramfs.cpio.gz\""
L_f_image:   .asciz "capybara start   (downloads it once, about 36 MiB)"

L_n_daemon:  .asciz "daemon"
L_p_daemon:  .asciz "test -S \"$HOME/.capybara/control.sock\""
L_f_daemon:  .asciz "capybara start"

L_sfx_ctx_marker: .asciz "/context-ok"
L_sfx_docker_cfg: .asciz "/.docker/config.json"
L_cmd_create: .asciz "docker context create capybara --docker \"host=unix://$HOME/.capybara/docker.sock\" >/dev/null 2>&1"
L_cmd_release: .asciz "docker context use default >/dev/null 2>&1"
L_cmd_use:   .asciz "docker context use capybara >/dev/null 2>&1"

// The only check that matters to a user with a compose file: does the docker
// socket actually answer. A running daemon with nothing behind the socket
// passes every other check and still fails `docker compose up`.
L_n_engine:  .asciz "docker endpoint (docker version over the capybara socket)"
L_p_engine:  .asciz "DOCKER_HOST=unix://$HOME/.capybara/docker.sock docker version >/dev/null 2>&1"
L_f_engine:  .asciz "the guest has no container engine yet - see docs/compose.md"

L_n_ctx:     .asciz "docker context 'capybara'"
L_p_ctx:     .asciz "docker context inspect capybara >/dev/null 2>&1"
L_f_ctx:     .asciz "capybara start   (creates and selects it)"
