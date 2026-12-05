// main.s -- entry point and verb dispatch.
//
// Every command is a string compare against argv[1] and a tail branch. The
// process resolves $HOME once, creates its directory, and then does exactly one
// thing: either talk to the control socket, or become the daemon.

.include "sys.inc"
.include "capy.inc"
.include "i18n.inc"

.text

.globl  _main
.p2align 2
_main:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0                     // argc
    mov     x20, x1                     // argv

    mov     w0, w19
    mov     x1, x20
    bl      _capy_argv_set

    // A control-socket peer that disappears mid-reply should turn into EPIPE,
    // not into a killed CLI.
    mov     w0, #SIGPIPE
    mov     w1, #SIG_IGN
    bl      _signal

    bl      _capy_lang_init
    bl      _capy_paths_init

    cmp     w19, #2
    b.lt    .Lno_verb

    ldr     x0, [x20, #8]
    mov     x19, x0                     // verb

    adrp    x1, L_v_help@PAGE
    add     x1, x1, L_v_help@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_help

    mov     x0, x19
    adrp    x1, L_v_start@PAGE
    add     x1, x1, L_v_start@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_start

    mov     x0, x19
    adrp    x1, L_v_stop@PAGE
    add     x1, x1, L_v_stop@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_stop

    mov     x0, x19
    adrp    x1, L_v_status@PAGE
    add     x1, x1, L_v_status@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_status

    mov     x0, x19
    adrp    x1, L_v_ps@PAGE
    add     x1, x1, L_v_ps@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_ps

    mov     x0, x19
    adrp    x1, L_v_stat@PAGE
    add     x1, x1, L_v_stat@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_stat

    // also accept the flag spelling, because that is what people type first
    mov     x0, x19
    adrp    x1, L_v_stat_flag@PAGE
    add     x1, x1, L_v_stat_flag@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_stat

    mov     x0, x19
    adrp    x1, L_v_version@PAGE
    add     x1, x1, L_v_version@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_version

    mov     x0, x19
    adrp    x1, L_v_selftest@PAGE
    add     x1, x1, L_v_selftest@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_selftest

    mov     x0, x19
    adrp    x1, L_v_doctor@PAGE
    add     x1, x1, L_v_doctor@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_doctor

    mov     x0, x19
    adrp    x1, L_v_bench@PAGE
    add     x1, x1, L_v_bench@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_bench

    // internal verb, the foreground daemon
    mov     x0, x19
    adrp    x1, L_v_daemon@PAGE
    add     x1, x1, L_v_daemon@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_daemon

    mov     w0, #MSG_UNKNOWN
    bl      _capy_msg
    bl      _cb_puts_err
    mov     x0, x19
    bl      _cb_line
    mov     w0, #2
    b       .Lexit

.Lno_verb:
    mov     w0, #MSG_HELP
    bl      _capy_msg
    bl      _cb_puts_err
    mov     w0, #2
    b       .Lexit

.Lcmd_help:
    mov     w0, #MSG_HELP
    bl      _capy_msg
    bl      _cb_out
    mov     w0, #0
    b       .Lexit

.Lcmd_version:
    adrp    x0, L_version@PAGE
    add     x0, x0, L_version@PAGEOFF
    bl      _cb_out
    mov     w0, #0
    b       .Lexit

.Lcmd_status:
    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running
    adrp    x0, L_verb_status@PAGE
    add     x0, x0, L_verb_status@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    mov     x1, x0
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _capy_pretty
    mov     w0, #0
    b       .Lexit

.Lcmd_ps:
    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running
    adrp    x0, L_verb_ps@PAGE
    add     x0, x0, L_verb_ps@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    mov     x1, x0
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _capy_pretty
    mov     w0, #0
    b       .Lexit

.Lcmd_stat:
    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running
    adrp    x0, L_verb_stat@PAGE
    add     x0, x0, L_verb_stat@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _cb_strlen
    mov     x1, x0
    adrp    x0, _capy_pretty_buf@PAGE
    add     x0, x0, _capy_pretty_buf@PAGEOFF
    bl      _capy_pretty
    mov     w0, #0
    b       .Lexit

.Lnot_running:
    mov     w0, #MSG_DOWN
    bl      _capy_msg
    bl      _cb_puts_err
    mov     w0, #1
    b       .Lexit

.Lcmd_stop:
    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running

    adrp    x0, L_verb_stop@PAGE
    add     x0, x0, L_verb_stop@PAGEOFF
    bl      _capy_ctl

    // the daemon unlinks its pid file on the way out; give it a moment
    mov     w21, #40
1:  bl      _capy_pid_check
    cbz     w0, 2f
    mov     w0, #50000
    bl      _usleep
    sub     w21, w21, #1
    cbnz    w21, 1b
2:
    // The context stays on capybara after stop. Handing it back to "default"
    // points docker at /var/run/docker.sock, which does not exist on macOS, so
    // every docker command then fails with a confusing missing-socket error.
    // Colima behaves the same way; `docker context use default` undoes it.
    mov     w0, #MSG_STOPPED
    bl      _capy_msg
    bl      _cb_note
    mov     w0, #0
    b       .Lexit

.Lcmd_selftest:
    bl      _capy_selftest
    b       .Lexit

.Lcmd_bench:
    bl      _capy_bench
    b       .Lexit

.Lcmd_doctor:
    bl      _capy_doctor
    b       .Lexit

.Lcmd_daemon:
    bl      _capy_config_from_argv
    bl      _capy_signals_install
    bl      _capy_pid_write
    bl      _capy_daemon_run
    mov     w0, #0
    b       .Lexit

.Lcmd_start:
    bl      _capy_pid_check
    cbnz    w0, .Lstart_running

    bl      _capy_config_from_argv

    // No kernel and no --kernel flag means a first run: fetch the guest image
    // instead of telling the user to go find one. This is the difference
    // between `capybara start` and a build system.
    adrp    x9, _capy_kernel_path@PAGE
    add     x9, x9, _capy_kernel_path@PAGEOFF
    mov     x0, x9
    mov     w1, #R_OK
    bl      _access
    cbz     w0, .Lstart_have_kernel

    adrp    x0, L_flag_kernel@PAGE
    add     x0, x0, L_flag_kernel@PAGEOFF
    bl      _capy_flag_value
    cbnz    x0, .Lstart_have_kernel  // they pointed at their own image

    adrp    x0, L_msg_fetching@PAGE
    add     x0, x0, L_msg_fetching@PAGEOFF
    bl      _cb_note
    bl      _capy_fetch_guest

.Lstart_have_kernel:
    // The kernel has to be there and look like one before we fork and lose
    // the terminal: Virtualization.framework throws rather than returning an
    // error when it is handed a file that is not a kernel image.
    adrp    x9, _capy_kernel_path@PAGE
    add     x9, x9, _capy_kernel_path@PAGEOFF
    mov     x0, x9
    bl      _capy_kernel_sane
    cbnz    w0, 1f
    b       .Lstart_no_kernel
1:

    // Without an initramfs the kernel boots into a panic. That is a fact about
    // this build, not about the user's project, so say it before forking.
    adrp    x9, _capy_initrd_path@PAGE
    add     x9, x9, _capy_initrd_path@PAGEOFF
    mov     x0, x9
    mov     w1, #R_OK
    bl      _access
    cbz     w0, 1f
    mov     w0, #MSG_NO_INITRD
    bl      _capy_msg
    bl      _cb_note
1:
    adrp    x0, L_flag_fg@PAGE
    add     x0, x0, L_flag_fg@PAGEOFF
    bl      _capy_flag_present
    cbnz    w0, .Lstart_foreground

    // decimal copies so the exec'd daemon re-parses the same configuration
    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    ldr     w0, [x9]
    adrp    x1, _capy_cpu_str@PAGE
    add     x1, x1, _capy_cpu_str@PAGEOFF
    bl      _cb_utoa

    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    ldr     w0, [x9]
    adrp    x1, _capy_mem_str@PAGE
    add     x1, x1, _capy_mem_str@PAGEOFF
    bl      _cb_utoa

    bl      _capy_spawn_daemon
    cmp     w0, #0
    b.gt    .Lstart_parent

    // child: the pid file names this process and the loop takes over
    bl      _capy_pid_write
    bl      _capy_daemon_run
    mov     w0, #0
    b       .Lexit

.Lstart_foreground:
    bl      _capy_pid_write
    bl      _capy_daemon_run
    mov     w0, #0
    b       .Lexit

.Lstart_parent:
    mov     w21, w0                     // daemon pid

    // A marker left by the previous boot would make the engine wait return
    // immediately, so remove it before waiting for the new guest.
    adrp    x0, _capy_ready_path@PAGE
    add     x0, x0, _capy_ready_path@PAGEOFF
    adrp    x1, L_sfx_ready@PAGE
    add     x1, x1, L_sfx_ready@PAGEOFF
    bl      _capy_join_dir
    adrp    x0, _capy_ready_path@PAGE
    add     x0, x0, _capy_ready_path@PAGEOFF
    bl      _unlink

    mov     w0, #40
    bl      _capy_wait_ready
    cbz     w0, .Lstart_slow

    // Ask whether the guest actually came up. Reporting "started" while the VM
    // failed is the least useful thing a start command can do.
    mov     w19, #60                    // 60 x 250ms
.Lstart_poll:
    adrp    x0, L_verb_ready@PAGE
    add     x0, x0, L_verb_ready@PAGEOFF
    add     x1, sp, #32
    mov     x2, #16
    bl      _capy_ctl_capture
    cbz     w0, 1f
    b       .Lstart_report              // cannot ask; do not claim more than we know
1:  add     x9, sp, #32
    ldrb    w10, [x9]
    cmp     w10, #'o'
    b.eq    .Lstart_report
    cmp     w10, #'f'
    b.eq    .Lstart_guest_failed
    movz    w0, #0xd090
    movk    w0, #0x3, lsl #16           // 250000 us
    bl      _usleep
    subs    w19, w19, #1
    b.ne    .Lstart_poll
    b       .Lstart_report

.Lstart_guest_failed:
    mov     w0, #MSG_GUEST_FAILED
    bl      _capy_msg
    bl      _cb_note
    adrp    x0, _capy_log_file@PAGE
    add     x0, x0, _capy_log_file@PAGEOFF
    bl      _cb_line
    mov     w0, #1
    b       .Lexit

.Lstart_report:

    mov     w0, w21
    sxtw    x0, w0
    add     x1, sp, #32
    bl      _cb_utoa
    mov     x19, x0                     // digit count

    mov     w0, #MSG_STARTED
    bl      _capy_msg
    bl      _cb_out
    add     x0, sp, #32
    mov     x1, x19
    bl      _cb_out_n
    adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _cb_out

    // --no-vm has no guest to wait for.
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    ldr     w9, [x9]
    cbnz    w9, 6f

    // Say what is happening: first start provisions the disk and installs the
    // engine, which is visibly slower than a warm boot.
    mov     w0, #MSG_WAITING
    bl      _capy_msg
    bl      _cb_note

    // Probe at once; the probe is a file test, so it cannot block. No spinner:
    // a fast boot says nothing extra, and a slow one prints genuine stages
    // instead of dots that make a short wait look like a build.
    mov     w19, #400                   // 400 x 250 ms, up to 100 s
.Lstart_engine_poll:
    adrp    x0, L_probe_engine@PAGE
    add     x0, x0, L_probe_engine@PAGEOFF
    bl      _system
    cbz     w0, 5f
    movz    w0, #0xd090
    movk    w0, #0x3, lsl #16           // 250000 us
    bl      _usleep

    // 5 s in: still not up, so the guest is booting.
    cmp     w19, #380
    b.ne    2f
    mov     w0, #MSG_BOOTING
    bl      _capy_msg
    bl      _cb_note
    b       3f
    // 15 s in: kernel is up, the engine is what is taking time.
2:  cmp     w19, #340
    b.ne    3f
    mov     w0, #MSG_STARTING_ENGINE
    bl      _capy_msg
    bl      _cb_note
3:  subs    w19, w19, #1
    b.ne    .Lstart_engine_poll

    adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _cb_out

    mov     w0, #MSG_NO_ENGINE
    bl      _capy_msg
    bl      _cb_note
    mov     w0, #MSG_LEFT_DEFAULT
    bl      _capy_msg
    bl      _cb_note
    b       6f

5:  adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _cb_out
    bl      _capy_context_setup
    cbnz    w0, 1f
    mov     w0, #MSG_CONTEXT
    bl      _capy_msg
    bl      _cb_note
    b       6f
1:
    mov     w0, #MSG_NEXT
    bl      _capy_msg
    adrp    x1, _capy_docker_sock@PAGE
    add     x1, x1, _capy_docker_sock@PAGEOFF
    bl      _cb_note2
6:
    mov     w0, #0
    b       .Lexit

.Lstart_slow:
    mov     w0, #MSG_SLOW
    bl      _capy_msg
    bl      _cb_puts_err
    mov     w0, #1
    b       .Lexit

.Lstart_running:
    mov     w0, #MSG_UP
    bl      _capy_msg
    bl      _cb_puts_err
    mov     w0, #0
    b       .Lexit

.Lstart_no_kernel:
    mov     w0, #MSG_NOKERNEL
    bl      _capy_msg
    bl      _cb_puts_err
    adrp    x0, _capy_kernel_path@PAGE
    add     x0, x0, _capy_kernel_path@PAGEOFF
    bl      _cb_line
    mov     w0, #MSG_KERNEL_HINT
    bl      _capy_msg
    bl      _cb_note
    mov     w0, #1
    b       .Lexit

.Lexit:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// int capy_kernel_sane(const char *path /x0/)
// 1 when the file starts like something a Linux boot loader can use:
// gzip compressed, an EFI stub, or an arm64 Image (magic "ARM\x64" at 0x38).
// This exists because VZLinuxBootLoader raises an ObjC exception for a file it
// cannot parse, and an exception across the plugin boundary kills the daemon.
.globl  _capy_kernel_sane
.p2align 2
_capy_kernel_sane:
    stp     x29, x30, [sp, #-128]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w1, #O_RDONLY
    mov     x2, #0
    bl      _cb_open
    cmp     w0, #0
    b.lt    .Lks_no
    mov     w19, w0

    mov     w0, w19
    add     x1, sp, #32
    mov     x2, #64
    bl      _read
    mov     w20, w0

    mov     w0, w19
    bl      _close

    cmp     w20, #2
    b.lt    .Lks_no

    add     x9, sp, #32
    ldrb    w10, [x9]
    ldrb    w11, [x9, #1]

    // gzip
    cmp     w10, #0x1f
    b.ne    1f
    cmp     w11, #0x8b
    b.eq    .Lks_yes
1:
    // EFI stub
    cmp     w10, #0x4d                 // 'M'
    b.ne    2f
    cmp     w11, #0x5a                 // 'Z'
    b.eq    .Lks_yes
2:
    // arm64 Image header: u32 0x644d5241 at offset 0x38
    cmp     w20, #64
    b.lt    .Lks_no
    ldr     w10, [x9, #0x38]
    mov     w11, #0x5241
    movk    w11, #0x644d, lsl #16
    cmp     w10, w11
    b.ne    .Lks_no
    b       .Lks_yes

.Lks_no:
    mov     w0, #0
    b       9f
.Lks_yes:
    mov     w0, #1
9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #128
    ret

// void capy_config_from_argv(void)
// Pulls --cpus, --memory, --kernel and --initrd out of argv and stores them in
// the globals the VMM module reads. Missing values keep the compiled defaults
// and the default paths under $HOME/.capybara.
.globl  _capy_config_from_argv
.p2align 2
_capy_config_from_argv:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    mov     w10, #DEFAULT_CPUS
    str     w10, [x9]

    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    mov     w10, #DEFAULT_MEM_MB
    str     w10, [x9]

    adrp    x0, L_flag_novm@PAGE
    add     x0, x0, L_flag_novm@PAGEOFF
    bl      _capy_flag_present
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    str     w0, [x9]

    // --cpus N
    adrp    x0, L_flag_cpus@PAGE
    add     x0, x0, L_flag_cpus@PAGEOFF
    bl      _capy_flag_value
    cbz     x0, 1f
    bl      _cb_atou
    cmp     x0, #1
    b.lo    1f
    cmp     x0, #32
    b.hi    1f
    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    str     w0, [x9]
1:
    // --memory MB
    adrp    x0, L_flag_mem@PAGE
    add     x0, x0, L_flag_mem@PAGEOFF
    bl      _capy_flag_value
    cbz     x0, 2f
    bl      _cb_atou
    cmp     x0, #128
    b.lo    2f
    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    str     w0, [x9]
2:
    // --kernel PATH, else <dir>/vmlinuz
    adrp    x0, L_flag_kernel@PAGE
    add     x0, x0, L_flag_kernel@PAGEOFF
    bl      _capy_flag_value
    cbz     x0, 3f
    mov     x19, x0
    adrp    x0, _capy_kernel_path@PAGE
    add     x0, x0, _capy_kernel_path@PAGEOFF
    mov     x1, x19
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy
    b       4f
3:  adrp    x0, _capy_kernel_path@PAGE
    add     x0, x0, _capy_kernel_path@PAGEOFF
    adrp    x1, L_sfx_kernel@PAGE
    add     x1, x1, L_sfx_kernel@PAGEOFF
    bl      _capy_join_dir
4:
    // --initrd PATH, else <dir>/initramfs.cpio.gz
    adrp    x0, L_flag_initrd@PAGE
    add     x0, x0, L_flag_initrd@PAGEOFF
    bl      _capy_flag_value
    cbz     x0, 5f
    mov     x19, x0
    adrp    x0, _capy_initrd_path@PAGE
    add     x0, x0, _capy_initrd_path@PAGEOFF
    mov     x1, x19
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy
    b       6f
5:  adrp    x0, _capy_initrd_path@PAGE
    add     x0, x0, _capy_initrd_path@PAGEOFF
    adrp    x1, L_sfx_initrd@PAGE
    add     x1, x1, L_sfx_initrd@PAGEOFF
    bl      _capy_join_dir
6:
    adrp    x0, _capy_disk_path@PAGE
    add     x0, x0, _capy_disk_path@PAGEOFF
    adrp    x1, L_sfx_disk@PAGE
    add     x1, x1, L_sfx_disk@PAGEOFF
    bl      _capy_join_dir

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void capy_join_dir(char *dst /x0/, const char *suffix /x1/)
// dst = $HOME/.capybara + suffix, clamped to CAPY_HOME_MAX.
.globl  _capy_join_dir
.p2align 2
_capy_join_dir:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x1

    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    mov     x0, x19
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy

    mov     x0, x19
    bl      _cb_strlen
    mov     x9, x0
    add     x0, x19, x9
    mov     x1, x20
    mov     x2, #CAPY_HOME_MAX
    sub     x2, x2, x9
    bl      _cb_strlcpy

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.section __TEXT,__const
.p2align 3
L_v_help:       .asciz "help"
L_v_start:      .asciz "start"
L_v_stop:       .asciz "stop"
L_v_status:     .asciz "status"
L_v_ps:         .asciz "ps"
L_v_stat:       .asciz "stat"
L_v_stat_flag:  .asciz "--stat"
L_v_version:    .asciz "version"
L_v_selftest:   .asciz "selftest"
L_v_bench:      .asciz "bench"
L_v_doctor:     .asciz "doctor"
L_v_daemon:     .asciz "__daemon"

L_flag_cpus:    .asciz "--cpus"
L_flag_mem:     .asciz "--memory"
L_flag_kernel:  .asciz "--kernel"
L_flag_initrd:  .asciz "--initrd"
L_flag_fg:      .asciz "--foreground"
L_flag_novm:    .asciz "--no-vm"

L_sfx_kernel:   .asciz "/vmlinuz"
L_sfx_ready:    .asciz "/engine-ready"
L_sfx_disk:      .asciz "/disk.img"
L_sfx_initrd:   .asciz "/initramfs.cpio.gz"

L_verb_status:  .asciz "STATUS"
L_verb_ps:      .asciz "PS"
L_verb_stat:    .asciz "STAT"
L_verb_ready:   .asciz "READY"
L_verb_stop:    .asciz "STOP"

L_version:      .asciz "capybara 0.1.6\n"
L_msg_unknown:  .asciz "capybara: unknown command: "
L_nl:           .asciz "\n"
L_dot:          .asciz "."

L_msg_down:     .asciz "capybara: daemon is not running\n"
L_msg_up:       .asciz "capybara: daemon is already running\n"
L_msg_slow:     .asciz "capybara: daemon did not come up; see ~/.capybara/capybara.log\n"
L_msg_started:  .asciz "capybara: started, pid "
L_msg_stopped:  .asciz "stopped"
L_msg_nokernel: .asciz "capybara: no kernel image at "
L_msg_kernel_hint: .asciz "expected an arm64 Image, an EFI-stub kernel or a gzip archive; pass --kernel PATH"
L_probe_engine: .asciz "test -f \"$HOME/.capybara/engine-ready\""
L_msg_fetching: .asciz "no guest image yet, downloading it from the release (about 36 MiB, once)"

L_usage:
    .asciz "capybara -- Linux containers on a lightweight arm64 VM\n\nusage: capybara <command> [options]\n\ncommands:\n  start        boot the VM and start the socket proxy\n  stop         shut the VM down\n  status       report VM state\n  ps           list the VM\n  stat         memory, uptime, connections, paths\n  selftest     exercise the proxy engine without a VM\n  bench        push 16 MiB through the proxy and report MiB/s\n  doctor       check the docker CLI, compose plugin, image and context\n  version      print the version\n  help         this text\n\nstart options:\n  --kernel PATH   arm64 Linux kernel image (default <dir>/vmlinuz)\n  --initrd PATH   initramfs (default <dir>/initramfs.cpio.gz)\n  --cpus N        vcpu count (default 4)\n  --memory MB     guest memory in MiB (default 4096)\n  --foreground    do not detach; log to stderr\n  --no-vm         run the proxy without a guest (testing)\n\nThe Docker CLI talks to $HOME/.capybara/docker.sock\n"

.section __DATA,__bss
.p2align 4
_capy_ready_path: .space 1024
