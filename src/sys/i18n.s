// i18n.s -- the language the binary answers in.
//
// Order of precedence, which is the POSIX one plus a macOS fallback:
//
//   1. LC_ALL, 2. LC_MESSAGES, 3. LANG      -- a terminal user said what they want
//   4. CFLocaleCopyCurrent                  -- the device setting, for a GUI launch
//   5. English
//
// A locale that is set and is not Chinese wins outright: someone running with
// LANG=C in a Chinese-locale system is asking for English, and overriding that
// would be the rude version of this feature.
//
// Only strings a person reads are translated. The keys in STATUS and STAT stay
// in English on purpose -- they are the machine-readable surface, and a script
// that parses `state=running` should not break because the laptop is Chinese.

.include "sys.inc"
.include "capy.inc"
.include "i18n.inc"

.text

// void capy_lang_init(void)
.globl  _capy_lang_init
.p2align 2
_capy_lang_init:
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    // environment first
    adrp    x0, L_env_lc_all@PAGE
    add     x0, x0, L_env_lc_all@PAGEOFF
    bl      _getenv
    cbnz    x0, .Lfrom_env

    adrp    x0, L_env_lc_messages@PAGE
    add     x0, x0, L_env_lc_messages@PAGEOFF
    bl      _getenv
    cbnz    x0, .Lfrom_env

    adrp    x0, L_env_lang@PAGE
    add     x0, x0, L_env_lang@PAGEOFF
    bl      _getenv
    cbnz    x0, .Lfrom_env

    b       .Lfrom_device

.Lfrom_env:
    mov     x19, x0
    ldrb    w9, [x19]
    orr     w9, w9, #0x20               // ASCII case fold
    cmp     w9, #'z'
    b.ne    .Lstore_en
    ldrb    w9, [x19, #1]
    orr     w9, w9, #0x20
    cmp     w9, #'h'
    b.ne    .Lstore_en
    b       .Lstore_zh

.Lfrom_device:
    bl      _CFLocaleCopyCurrent
    cbz     x0, .Lstore_en
    mov     x19, x0

    mov     x0, x19
    bl      _CFLocaleGetIdentifier
    cbz     x0, .Lstore_en

    add     x1, sp, #32                 // 64-byte identifier buffer
    mov     w2, #64
    movz    w3, #0x0100                 // kCFStringEncodingUTF8
    movk    w3, #0x0800, lsl #16
    bl      _CFStringGetCString
    cbz     w0, .Lstore_en

    add     x9, sp, #32
    ldrb    w10, [x9]
    orr     w10, w10, #0x20
    cmp     w10, #'z'
    b.ne    .Lstore_en
    ldrb    w10, [x9, #1]
    orr     w10, w10, #0x20
    cmp     w10, #'h'
    b.ne    .Lstore_en

.Lstore_zh:
    mov     w9, #LANG_ZH
    b       .Lstore
.Lstore_en:
    mov     w9, #LANG_EN
.Lstore:
    adrp    x10, _capy_lang@PAGE
    add     x10, x10, _capy_lang@PAGEOFF
    str     w9, [x10]

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

// const char *capy_msg(int id /w0/)
// One table lookup. The tables hold pointers, so a mistyped id shows up as a
// null call rather than the wrong sentence.
.globl  _capy_msg
.p2align 2
_capy_msg:
    adrp    x9, _capy_lang@PAGE
    add     x9, x9, _capy_lang@PAGEOFF
    ldr     w10, [x9]

    adrp    x9, msg_zh@PAGE
    add     x9, x9, msg_zh@PAGEOFF
    cbnz    w10, 1f
    adrp    x9, msg_en@PAGE
    add     x9, x9, msg_en@PAGEOFF
1:  ldr     x0, [x9, w0, uxtw #3]
    ret

// ---------------------------------------------------------------------------
.section __DATA,__const
.p2align 3
msg_en:
    .quad   L_en_help
    .quad   L_en_down
    .quad   L_en_up
    .quad   L_en_slow
    .quad   L_en_started
    .quad   L_en_stopped
    .quad   L_en_nokernel
    .quad   L_en_hint
    .quad   L_en_unknown
    .quad   L_en_noinitrd
    .quad   L_en_next
    .quad   L_en_guest_failed
    .quad   L_en_doctor
    .quad   L_en_context
    .quad   L_en_noengine
    .quad   L_en_ctxback
    .quad   L_en_leftdefault
    .quad   L_en_waiting
    .quad   L_en_booting
    .quad   L_en_starting_engine
    .quad   L_en_noinitrd
    .quad   L_en_next
    .quad   L_en_guest_failed
    .quad   L_en_doctor
    .quad   L_en_context
    .quad   L_en_noengine
    .quad   L_en_ctxback
    .quad   L_en_leftdefault

msg_zh:
    .quad   L_zh_help
    .quad   L_zh_down
    .quad   L_zh_up
    .quad   L_zh_slow
    .quad   L_zh_started
    .quad   L_zh_stopped
    .quad   L_zh_nokernel
    .quad   L_zh_hint
    .quad   L_zh_unknown
    .quad   L_zh_noinitrd
    .quad   L_zh_next
    .quad   L_zh_guest_failed
    .quad   L_zh_doctor
    .quad   L_zh_context
    .quad   L_zh_noengine
    .quad   L_zh_ctxback
    .quad   L_zh_leftdefault
    .quad   L_zh_waiting
    .quad   L_zh_booting
    .quad   L_zh_starting_engine
    .quad   L_zh_noinitrd
    .quad   L_zh_next
    .quad   L_zh_guest_failed
    .quad   L_zh_doctor
    .quad   L_zh_context
    .quad   L_zh_noengine
    .quad   L_zh_ctxback
    .quad   L_zh_leftdefault

.section __TEXT,__const
.p2align 3
L_env_lc_all:       .asciz "LC_ALL"
L_env_lc_messages:  .asciz "LC_MESSAGES"
L_env_lang:         .asciz "LANG"

L_en_help:
    .asciz "capybara -- Linux containers on a lightweight arm64 VM\n\nusage: capybara <command> [options]\n\ncommands:\n  start        boot the VM and start the socket proxy\n  stop         shut the VM down\n  status       report VM state\n  ps           list the VM\n  stat         memory, uptime, connections, paths\n  selftest     exercise the proxy engine without a VM\n  bench        push 16 MiB through the proxy and report MiB/s\n  version      print the version\n  help         this text\n\nstart options:\n  --kernel PATH   arm64 Linux kernel image (default <dir>/vmlinuz)\n  --initrd PATH   initramfs (default <dir>/initramfs.cpio.gz)\n  --cpus N        vcpu count (default 4)\n  --memory MB     guest memory in MiB (default 4096)\n  --foreground    do not detach; log to stderr\n  --no-vm         run the proxy without a guest (testing)\n\nThe Docker CLI talks to $HOME/.capybara/docker.sock\n"

L_zh_help:
    .asciz "capybara -- 跑在轻量 arm64 虚拟机上的 Linux 容器\n\n用法: capybara <命令> [选项]\n\n命令:\n  start        启动虚拟机并开启套接字代理\n  stop         关闭虚拟机\n  status       查看虚拟机状态\n  ps           列出虚拟机\n  stat         内存、运行时长、连接数、路径\n  selftest     不启动虚拟机，直接跑代理自检\n  bench        推 16 MiB 过代理，报告 MiB/s\n  version      打印版本\n  help         显示这段帮助\n\nstart 选项:\n  --kernel PATH   arm64 Linux 内核镜像（默认 <目录>/vmlinuz）\n  --initrd PATH   initramfs（默认 <目录>/initramfs.cpio.gz）\n  --cpus N        vcpu 数量（默认 4）\n  --memory MB     访客机内存 MiB（默认 4096）\n  --foreground    不转入后台，日志输出到 stderr\n  --no-vm         只跑代理，不启动访客机（测试用）\n\nDocker CLI 连接 $HOME/.capybara/docker.sock\n"

L_en_down:      .asciz "capybara: daemon is not running\n"
L_zh_down:      .asciz "capybara: 守护进程没有运行\n"
L_en_up:        .asciz "capybara: daemon is already running\n"
L_zh_up:        .asciz "capybara: 守护进程已经在运行\n"
L_en_slow:      .asciz "capybara: daemon did not come up; see ~/.capybara/capybara.log\n"
L_zh_slow:      .asciz "capybara: 守护进程没能起来，见 ~/.capybara/capybara.log\n"
L_en_started:   .asciz "capybara: started, pid "
L_zh_started:   .asciz "capybara: 已启动，pid "
L_en_stopped:   .asciz "stopped"
L_zh_stopped:   .asciz "已停止"
L_en_nokernel:  .asciz "capybara: no kernel image at "
L_zh_nokernel:  .asciz "capybara: 找不到内核镜像："
L_en_hint:      .asciz "expected an arm64 Image, an EFI-stub kernel or a gzip archive; pass --kernel PATH"
L_zh_hint:      .asciz "需要一个 arm64 Image、EFI-stub 内核或 gzip 压缩包；用 --kernel PATH 指定"
L_en_unknown:   .asciz "capybara: unknown command: "
L_en_next:      .asciz "next: export DOCKER_HOST=unix://"
L_zh_next:      .asciz "下一步：export DOCKER_HOST=unix://"
L_en_guest_failed: .asciz "the guest did not start, so the docker socket has nothing behind it yet. Log:"
L_zh_guest_failed: .asciz "访客机没有起来，docker 套接字后面现在什么都没有。日志："
L_en_leftdefault: .asciz "docker context left on the one you had; nothing was switched"
L_en_waiting: .asciz "waiting for the guest engine (first start provisions the disk)"
L_en_booting: .asciz "guest booting"
L_en_starting_engine: .asciz "starting the container engine"
L_zh_leftdefault: .asciz "docker 上下文没有切换，还是你原来那个"
L_zh_waiting: .asciz "正在等待访客机引擎（首次启动需要准备磁盘）"
L_zh_booting: .asciz "访客机正在启动"
L_zh_starting_engine: .asciz "正在启动容器引擎"
L_en_ctxback:   .asciz "docker context: default (handed back so other docker work keeps working)"
L_zh_ctxback:   .asciz "docker 上下文：default（已交还，免得影响你别的 docker 工作）"
L_en_noengine:  .asciz "the docker socket is up but nothing answers behind it: the guest has no container engine yet, so docker compose will fail. See docs/compose.md"
L_zh_noengine:  .asciz "docker 套接字起来了，但后面没有东西应答：访客机里还没有容器引擎，所以 docker compose 会失败。见 docs/compose.md"
L_en_context:   .asciz "docker context: capybara"
L_zh_context:   .asciz "docker 上下文：capybara"
L_en_doctor:    .asciz "capybara doctor\n"
L_zh_doctor:    .asciz "capybara doctor\n"
L_en_noinitrd:  .asciz "no initramfs, so the guest has nothing to exec; it will boot a kernel and panic. There is no guest userspace yet -- see docs/comparison.md"
L_zh_unknown:   .asciz "capybara: 未知命令："
L_zh_noinitrd:  .asciz "没有 initramfs，访客机里没有可执行的东西，内核会起来然后 panic。访客机用户态还不存在 —— 见 docs/comparison.md"

// ---------------------------------------------------------------------------
.bss
.p2align 3
.globl  _capy_lang
_capy_lang:     .space 4
