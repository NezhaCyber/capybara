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
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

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

    // The banner remembers the verb so a shared early exit can still name the
    // command it was running.
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    str     x19, [x9]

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

    mov     x0, x19
    adrp    x1, L_v_mcp@PAGE
    add     x1, x1, L_v_mcp@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_mcp

    // internal verb, the foreground daemon
    mov     x0, x19
    adrp    x1, L_v_daemon@PAGE
    add     x1, x1, L_v_daemon@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lcmd_daemon

    mov     w0, #MSG_UNKNOWN
    bl      _capy_msg
    mov     x1, x19
    bl      _cb_fail2
    mov     w0, #MSG_TRY_HELP
    bl      _capy_msg
    bl      _cb_info_err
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

    // Ask first, print second: a daemon that leaves mid-question has to read
    // as "not running", not as an empty table under a banner.
    adrp    x0, L_verb_status@PAGE
    add     x0, x0, L_verb_status@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    cbnz    w0, .Lnot_running

    adrp    x0, L_v_status@PAGE
    add     x0, x0, L_v_status@PAGEOFF
    bl      _cb_title_out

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

    // Ask first, print second: a daemon that leaves mid-question has to read
    // as "not running", not as an empty table under a banner.
    adrp    x0, L_verb_ps@PAGE
    add     x0, x0, L_verb_ps@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    cbnz    w0, .Lnot_running

    adrp    x0, L_v_ps@PAGE
    add     x0, x0, L_v_ps@PAGEOFF
    bl      _cb_title_out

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
    // --stat is an accepted spelling of stat, but the banner says "stat".
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    adrp    x10, L_v_stat@PAGE
    add     x10, x10, L_v_stat@PAGEOFF
    str     x10, [x9]

    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running

    // Ask first, print second: a daemon that leaves mid-question has to read
    // as "not running", not as an empty table under a banner.
    adrp    x0, L_verb_stat@PAGE
    add     x0, x0, L_verb_stat@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    cbnz    w0, .Lnot_running

    adrp    x0, L_v_stat@PAGE
    add     x0, x0, L_v_stat@PAGEOFF
    bl      _cb_title_out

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
    // Nothing answered on the control socket, so the whole answer is an error:
    // banner and reason both go to stderr, and stdout stays empty.
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    ldr     x0, [x9]
    bl      _cb_title_err
    mov     w0, #MSG_DOWN
    bl      _capy_msg
    bl      _cb_fail
    mov     w0, #1
    b       .Lexit

.Lcmd_stop:
    bl      _capy_ctl_probe
    cbz     w0, .Lnot_running

    // Say what is happening before the wait: an empty terminal is what makes a
    // 150 ms VM shutdown feel slow.
    adrp    x0, L_v_stop@PAGE
    add     x0, x0, L_v_stop@PAGEOFF
    bl      _cb_title_out

    // STOP, without echoing the daemon's bare "ok" to the terminal.
    adrp    x0, L_verb_stop@PAGE
    add     x0, x0, L_verb_stop@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture

    // The daemon unlinks its pid file on the way out. Poll at millisecond
    // resolution, so a quick stop reads as instant, and give up after 400 ms
    // rather than hanging the terminal on a guest that refuses to power off.
    mov     w21, #400
1:  bl      _capy_pid_check
    cbz     w0, 2f
    mov     w0, #1000
    bl      _usleep
    subs    w21, w21, #1
    b.ne    1b

    mov     w0, #MSG_STOPPING
    bl      _capy_msg
    bl      _cb_info
    b       3f

2:  mov     w0, #MSG_STOPPED
    bl      _capy_msg
    bl      _cb_ok
3:  mov     w0, #0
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

.Lcmd_mcp:
    // never returns on success; the process becomes the MCP server
    bl      _capy_mcp_exec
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
    cbz     w0, .Lstart_fresh

    // A pid file on its own is not proof the daemon is up. `stop` returns once
    // the guest has been asked to exit, and the daemon keeps its control socket
    // until that finishes. So ask what state it is in: a daemon on its way out
    // disappears shortly, and starting over it would put two VMs on the same
    // disk image. Three seconds is the daemon's own ceiling on a guest exit.
    mov     w21, #1500                  // 1500 x 2 ms
1:  bl      _capy_ctl_probe
    cbz     w0, .Lstart_wait
    adrp    x0, L_verb_status@PAGE
    add     x0, x0, L_verb_status@PAGEOFF
    adrp    x1, _capy_pretty_buf@PAGE
    add     x1, x1, _capy_pretty_buf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _capy_ctl_capture
    cbnz    w0, .Lstart_wait            // died mid-query: it is going away
    adrp    x9, _capy_pretty_buf@PAGE
    add     x9, x9, _capy_pretty_buf@PAGEOFF
    ldrb    w10, [x9, #6]               // "state=<value>"
    ldrb    w11, [x9, #7]
    ldrb    w12, [x9, #8]
    cmp     w10, #'s'
    b.ne    .Lstart_running
    cmp     w11, #'t'
    b.ne    .Lstart_running
    cmp     w12, #'o'                   // stopping or stopped
    b.ne    .Lstart_running

.Lstart_wait:
    mov     w0, #2000
    bl      _usleep
    bl      _capy_pid_check
    cbz     w0, .Lstart_fresh
    subs    w21, w21, #1
    b.ne    1b
    b       .Lstart_running

.Lstart_fresh:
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
    // The guest touches this marker when its engine answers, and the proxy
    // holds a docker client until that happens. Remove the previous boot's
    // marker before the daemon exists, so no client can see a stale one.
    adrp    x0, _capy_ready_path@PAGE
    add     x0, x0, _capy_ready_path@PAGEOFF
    adrp    x1, L_sfx_ready@PAGE
    add     x1, x1, L_sfx_ready@PAGEOFF
    bl      _capy_join_dir
    adrp    x0, _capy_ready_path@PAGE
    add     x0, x0, _capy_ready_path@PAGEOFF
    bl      _unlink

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

    // The daemon binds the control socket before it touches the VM, so this is
    // a few milliseconds; 1 ms steps keep `start` from paying a 50 ms sleep for
    // the daemon's fork+exec.
    mov     w0, #1000
    bl      _capy_wait_ready
    cbz     w0, .Lstart_slow

    // Give the VM a short moment to refuse outright (bad kernel, no
    // entitlement -- those come back in tens of milliseconds). Anything slower
    // than that is booting, and the daemon keeps going after this process is
    // gone.
    mov     w19, #4                     // 4 x 10 ms
.Lstart_poll:
    adrp    x0, L_verb_ready@PAGE
    add     x0, x0, L_verb_ready@PAGEOFF
    add     x1, sp, #48
    mov     x2, #16
    bl      _capy_ctl_capture
    cbz     w0, 1f
    b       .Lstart_report              // cannot ask; do not claim more than we know
1:  add     x9, sp, #48
    ldrb    w10, [x9]
    cmp     w10, #'o'
    b.eq    .Lstart_report
    cmp     w10, #'f'
    b.eq    .Lstart_guest_failed
    mov     w0, #10000                  // 10 ms
    bl      _usleep
    subs    w19, w19, #1
    b.ne    .Lstart_poll
    b       .Lstart_report

.Lstart_guest_failed:
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    ldr     x0, [x9]
    bl      _cb_title_err
    mov     w0, #MSG_GUEST_FAILED
    bl      _capy_msg
    bl      _cb_fail
    mov     w0, #MSG_LOG_LINE
    bl      _capy_msg
    adrp    x1, _capy_log_file@PAGE
    add     x1, x1, _capy_log_file@PAGEOFF
    bl      _cb_info2_err
    mov     w0, #1
    b       .Lexit

.Lstart_report:
    // The daemon is up. Everything after this is the guest booting in the
    // background, so there is nothing left to wait for.
    adrp    x0, L_v_start@PAGE
    add     x0, x0, L_v_start@PAGEOFF
    bl      _cb_title_out

    mov     w0, w21
    sxtw    x0, w0
    add     x1, sp, #48
    bl      _cb_utoa                    // digits plus a terminating NUL
    mov     w0, #MSG_STARTED
    bl      _capy_msg
    add     x1, sp, #48
    bl      _cb_ok2

    // --no-vm has no guest to wait for.
    adrp    x9, _capy_no_vm@PAGE
    add     x9, x9, _capy_no_vm@PAGEOFF
    ldr     w9, [x9]
    cbnz    w9, 6f

    // Boot continues in the daemon, and the first docker command waits for the
    // engine: the proxy retries its vsock connection while the guest is
    // booting, so nothing fails with EOF.
    bl      _capy_context_setup
    cbnz    w0, 1f
    mov     w0, #MSG_CONTEXT
    bl      _capy_msg
    bl      _cb_ok
    b       2f
1:  mov     w0, #MSG_NEXT
    bl      _capy_msg
    adrp    x1, _capy_docker_sock@PAGE
    add     x1, x1, _capy_docker_sock@PAGEOFF
    bl      _cb_info2
2:  mov     w0, #MSG_GUEST_BOOTING
    bl      _capy_msg
    bl      _cb_info
    mov     w0, #MSG_LOG_LINE
    bl      _capy_msg
    adrp    x1, _capy_log_file@PAGE
    add     x1, x1, _capy_log_file@PAGEOFF
    bl      _cb_info2
6:
    mov     w0, #0
    b       .Lexit

.Lstart_slow:
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    ldr     x0, [x9]
    bl      _cb_title_err
    mov     w0, #MSG_SLOW
    bl      _capy_msg
    bl      _cb_fail
    mov     w0, #MSG_LOG_LINE
    bl      _capy_msg
    adrp    x1, _capy_log_file@PAGE
    add     x1, x1, _capy_log_file@PAGEOFF
    bl      _cb_info2_err
    mov     w0, #1
    b       .Lexit

.Lstart_running:
    adrp    x0, L_v_start@PAGE
    add     x0, x0, L_v_start@PAGEOFF
    bl      _cb_title_out
    mov     w0, #MSG_UP
    bl      _capy_msg
    bl      _cb_info
    mov     w0, #0
    b       .Lexit

.Lstart_no_kernel:
    adrp    x9, _capy_verb@PAGE
    add     x9, x9, _capy_verb@PAGEOFF
    ldr     x0, [x9]
    bl      _cb_title_err
    mov     w0, #MSG_NOKERNEL
    bl      _capy_msg
    adrp    x1, _capy_kernel_path@PAGE
    add     x1, x1, _capy_kernel_path@PAGEOFF
    bl      _cb_fail2
    mov     w0, #MSG_KERNEL_HINT
    bl      _capy_msg
    bl      _cb_info_err
    mov     w0, #1
    b       .Lexit

.Lexit:
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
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
L_v_mcp:        .asciz "mcp"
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

L_version:      .asciz "capybara 0.2.2\n"
L_msg_fetching: .asciz "no guest image yet, downloading the kernel and initramfs (about 110 MiB, once)"

.section __DATA,__bss
.p2align 4
_capy_ready_path: .space 1024
.globl  _capy_verb
_capy_verb:       .space 8
