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

.section __DATA,__const
.p2align 3
msg_en:
    .quad   L_en_help
    .quad   L_en_down
    .quad   L_en_up
    .quad   L_en_slow
    .quad   L_en_started
    .quad   L_en_stopped
    .quad   L_en_stopping
    .quad   L_en_nokernel
    .quad   L_en_hint
    .quad   L_en_unknown
    .quad   L_en_try_help
    .quad   L_en_noinitrd
    .quad   L_en_next
    .quad   L_en_guest_failed
    .quad   L_en_context
    .quad   L_en_guest_booting
    .quad   L_en_logline
    .quad   L_en_mcp_missing

msg_zh:
    .quad   L_zh_help
    .quad   L_zh_down
    .quad   L_zh_up
    .quad   L_zh_slow
    .quad   L_zh_started
    .quad   L_zh_stopped
    .quad   L_zh_stopping
    .quad   L_zh_nokernel
    .quad   L_zh_hint
    .quad   L_zh_unknown
    .quad   L_zh_try_help
    .quad   L_zh_noinitrd
    .quad   L_zh_next
    .quad   L_zh_guest_failed
    .quad   L_zh_context
    .quad   L_zh_guest_booting
    .quad   L_zh_logline
    .quad   L_zh_mcp_missing

.section __TEXT,__const
.p2align 3
L_env_lc_all:       .asciz "LC_ALL"
L_env_lc_messages:  .asciz "LC_MESSAGES"
L_env_lang:         .asciz "LANG"

L_en_help:
    .asciz "\033[1;36mcapybara\033[0m \033[2m· help\033[0m\n\033[2m────────────────────────────────────────────────────────\033[0m\n\033[2mLinux containers on a lightweight arm64 VM\033[0m\n\n\033[1mUSAGE\033[0m\n  capybara <command> [options]\n\n\033[1mCOMMANDS\033[0m\n  \033[1mstart       \033[0mBoot the VM and start the socket proxy\n  \033[1mstop        \033[0mShut the VM down\n  \033[1mstatus      \033[0mReport VM state\n  \033[1mps          \033[0mList the VM\n  \033[1mstat        \033[0mMemory, uptime, connections, paths\n  \033[1mselftest    \033[0mExercise the proxy engine without a VM\n  \033[1mbench       \033[0mPush 16 MiB through the proxy and report MiB/s\n  \033[1mmcp         \033[0mRun the MCP server on stdin/stdout\n  \033[1mversion     \033[0mPrint the version\n  \033[1mhelp        \033[0mShow this help\n\n\033[1mSTART OPTIONS\033[0m\n  \033[1m--cpus N        \033[0mvCPU count \033[2m(default 4)\033[0m\n  \033[1m--memory MB     \033[0mGuest memory in MiB, not GiB \033[2m(default 4096)\033[0m\n  \033[1m--kernel PATH   \033[0marm64 kernel image \033[2m(default <dir>/vmlinuz)\033[0m\n  \033[1m--initrd PATH   \033[0minitramfs \033[2m(default <dir>/initramfs.cpio.gz)\033[0m\n  \033[1m--foreground    \033[0mDo not detach; log to stderr\n  \033[1m--no-vm         \033[0mRun the proxy without a guest\n\n\033[1mDOCKER\033[0m\n  DOCKER_HOST=unix://$HOME/.capybara/docker.sock\n\n\033[1mMCP\033[0m\n  \033[1mcapybara mcp --print-config\033[0m   print the client config snippet\n"

L_zh_help:
    .asciz "\033[1;36mcapybara\033[0m \033[2m· 帮助\033[0m\n\033[2m────────────────────────────────────────────────────\033[0m\n\033[2m跑在轻量 arm64 虚拟机上的 Linux 容器\033[0m\n\n\033[1m用法\033[0m\n  capybara <命令> [选项]\n\n\033[1m命令\033[0m\n  \033[1mstart       \033[0m启动虚拟机并开启套接字代理\n  \033[1mstop        \033[0m关闭虚拟机\n  \033[1mstatus      \033[0m查看虚拟机状态\n  \033[1mps          \033[0m列出虚拟机\n  \033[1mstat        \033[0m内存、运行时长、连接数、路径\n  \033[1mselftest    \033[0m不启动虚拟机，直接跑代理自检\n  \033[1mbench       \033[0m推 16 MiB 过代理，报告 MiB/s\n  \033[1mmcp         \033[0m在 stdin/stdout 上跑 MCP 服务器\n  \033[1mversion     \033[0m打印版本\n  \033[1mhelp        \033[0m显示这段帮助\n\n\033[1mstart 选项\033[0m\n  \033[1m--cpus N        \033[0mvCPU 数 \033[2m（默认 4）\033[0m\n  \033[1m--memory MB     \033[0m访客机内存，单位 MiB 不是 GiB \033[2m（默认 4096）\033[0m\n  \033[1m--kernel PATH   \033[0marm64 内核镜像 \033[2m（默认 <目录>/vmlinuz）\033[0m\n  \033[1m--initrd PATH   \033[0minitramfs \033[2m（默认 <目录>/initramfs.cpio.gz）\033[0m\n  \033[1m--foreground    \033[0m不转入后台，日志输出到 stderr\n  \033[1m--no-vm         \033[0m只跑代理，不启动访客机\n\n\033[1mDocker\033[0m\n  DOCKER_HOST=unix://$HOME/.capybara/docker.sock\n\n\033[1mMCP\033[0m\n  \033[1mcapybara mcp --print-config\033[0m   打印客户端要粘贴的那段配置\n"

L_en_down:       .asciz "daemon is not running"
L_zh_down:       .asciz "守护进程没有运行"
L_en_up:         .asciz "daemon is already running"
L_zh_up:         .asciz "守护进程已经在运行"
L_en_slow:       .asciz "daemon did not come up"
L_zh_slow:       .asciz "守护进程没能启动"
L_en_started:    .asciz "started, pid "
L_zh_started:    .asciz "已启动，pid "
L_en_stopped:    .asciz "stopped"
L_zh_stopped:    .asciz "已停止"
L_en_stopping:   .asciz "stopping in the background"
L_zh_stopping:   .asciz "正在后台停止"
L_en_nokernel:   .asciz "no kernel image at "
L_zh_nokernel:   .asciz "找不到内核镜像："
L_en_hint:       .asciz "expected an arm64 Image, an EFI-stub kernel or a gzip archive; pass --kernel PATH"
L_zh_hint:       .asciz "需要一个 arm64 Image、EFI-stub 内核或 gzip 压缩包；用 --kernel PATH 指定"
L_en_unknown:    .asciz "unknown command: "
L_zh_unknown:    .asciz "未知命令："
L_en_try_help:   .asciz "run `capybara help` to list the commands"
L_zh_try_help:   .asciz "运行 `capybara help` 查看所有命令"
L_en_noinitrd:   .asciz "no initramfs, so the guest has nothing to exec; it will boot a kernel and panic. There is no guest userspace yet -- see docs/comparison.md"
L_zh_noinitrd:   .asciz "没有 initramfs，访客机里没有可执行的东西，内核会起来然后 panic。访客机用户态还不存在 —— 见 docs/comparison.md"
L_en_next:       .asciz "next: export DOCKER_HOST=unix://"
L_zh_next:       .asciz "下一步：export DOCKER_HOST=unix://"
L_en_guest_failed: .asciz "the guest did not start, so the docker socket has nothing behind it yet"
L_zh_guest_failed: .asciz "访客机没有起来，docker 套接字后面现在什么都没有"
L_en_context:    .asciz "docker context: capybara"
L_zh_context:    .asciz "docker 上下文：capybara"
L_en_guest_booting: .asciz "guest booting in the background; docker commands wait for the engine (first start provisions the disk)"
L_zh_guest_booting: .asciz "访客机正在后台启动，docker 命令会等引擎就绪（首次启动会准备磁盘）"
L_en_logline:    .asciz "log: "
L_en_mcp_missing: .asciz "capybara-mcp is not next to capybara; reinstall, or run make mcp in the source tree"
L_zh_logline:    .asciz "日志："
L_zh_mcp_missing: .asciz "capybara 旁边没有 capybara-mcp；请重新安装，或在源码目录里跑 make mcp"

.bss
.p2align 3
.globl  _capy_lang
_capy_lang:     .space 4
