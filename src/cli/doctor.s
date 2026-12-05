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

    mov     w0, #MSG_DOCTOR_HEAD
    bl      _capy_msg
    bl      _cb_out

    adrp    x19, L_checks@PAGE
    add     x19, x19, L_checks@PAGEOFF
    mov     w20, #0                     // failures

.Ldoc_loop:
    ldr     x9, [x19, #0]               // name
    cbz     x9, .Ldoc_done

    ldr     x0, [x19, #8]               // probe
    bl      _system
    cbz     w0, .Ldoc_ok

    adrp    x0, L_fail@PAGE
    add     x0, x0, L_fail@PAGEOFF
    bl      _cb_out
    ldr     x0, [x19, #0]
    bl      _cb_out
    adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _cb_out
    adrp    x0, L_fix@PAGE
    add     x0, x0, L_fix@PAGEOFF
    bl      _cb_out
    ldr     x0, [x19, #16]
    bl      _cb_out
    adrp    x0, L_nl2@PAGE
    add     x0, x0, L_nl2@PAGEOFF
    bl      _cb_out
    add     w20, w20, #1
    b       .Ldoc_next

.Ldoc_ok:
    adrp    x0, L_ok@PAGE
    add     x0, x0, L_ok@PAGEOFF
    bl      _cb_out
    ldr     x0, [x19, #0]
    bl      _cb_out
    adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _cb_out

.Ldoc_next:
    add     x19, x19, #CHK_SIZE
    b       .Ldoc_loop

.Ldoc_done:
    adrp    x0, L_nl2@PAGE
    add     x0, x0, L_nl2@PAGEOFF
    bl      _cb_out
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
.globl  _capy_context_setup
.p2align 2
_capy_context_setup:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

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

    mov     w0, #0
    b       9f
.Lctx_no:
    mov     w0, #-1
9:  ldp     x29, x30, [sp], #32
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
L_ok:       .asciz "  ok   "
L_fail:     .asciz "  FAIL "
L_fix:      .asciz "         fix: "
L_nl:       .asciz "\n"
L_nl2:      .asciz "\n"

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
