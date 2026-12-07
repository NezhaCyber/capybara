/* i18n.c -- bilingual CLI messages (English and Simplified Chinese).
 *
 * Precedence: LC_ALL -> LC_MESSAGES -> LANG -> OS locale (Windows UI language) -> English.
 * Mirrors src/sys/i18n.s and src/cli/help.s.
 */

#include "capy.h"

#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  define CB_ISATTY _isatty
#else
#  include <unistd.h>
#  define CB_ISATTY isatty
#endif

int capy_lang = LANG_EN;

static int is_zh_prefix(const char *s)
{
    if (!s || !s[0] || !s[1])
        return 0;
    char c0 = (char)(s[0] | 0x20);
    char c1 = (char)(s[1] | 0x20);
    return (c0 == 'z' && c1 == 'h');
}

void capy_lang_init(void)
{
    const char *env = getenv("LC_ALL");
    if (!env || !env[0]) env = getenv("LC_MESSAGES");
    if (!env || !env[0]) env = getenv("LANG");
    if (env && env[0]) {
        capy_lang = is_zh_prefix(env) ? LANG_ZH : LANG_EN;
        return;
    }

#ifdef CAPY_OS_WINDOWS
    LANGID lid = GetUserDefaultUILanguage();
    if (PRIMARYLANGID(lid) == LANG_CHINESE) {
        capy_lang = LANG_ZH;
        return;
    }
#endif

    capy_lang = LANG_EN;
}

static const char *const msg_en[MSG_COUNT] = {
    /* MSG_HELP */
    "\033[1;36mcapybara\033[0m \033[2m· help\033[0m\n"
    "\033[2m────────────────────────────────────────────────────────\033[0m\n"
    "\033[2mLightweight local container runtime host (macOS, Linux, Termux, Windows)\033[0m\n\n"
    "\033[1mUSAGE\033[0m\n"
    "  capybara <command> [options]\n\n"
    "\033[1mCOMMANDS\033[0m\n"
    "  \033[1mstart       \033[0mBoot the VM and start the socket proxy\n"
    "  \033[1mstop        \033[0mShut the VM down\n"
    "  \033[1mstatus      \033[0mReport VM state\n"
    "  \033[1mps          \033[0mList the VM\n"
    "  \033[1mstat        \033[0mMemory, uptime, connections, paths\n"
    "  \033[1mdoctor      \033[0mCheck host dependencies and Docker context\n"
    "  \033[1mselftest    \033[0mExercise the proxy engine without a VM\n"
    "  \033[1mbench       \033[0mPush 16 MiB through the proxy and report MiB/s\n"
    "  \033[1mmcp         \033[0mRun the MCP server on stdin/stdout\n"
    "  \033[1mversion     \033[0mPrint the version\n"
    "  \033[1mhelp        \033[0mShow this help\n\n"
    "\033[1mSTART OPTIONS\033[0m\n"
    "  \033[1m--cpus N        \033[0mvCPU count \033[2m(default 4)\033[0m\n"
    "  \033[1m--memory MB     \033[0mGuest memory in MiB, not GiB \033[2m(default 4096)\033[0m\n"
    "  \033[1m--kernel PATH   \033[0mLinux kernel image \033[2m(default <dir>/vmlinuz)\033[0m\n"
    "  \033[1m--initrd PATH   \033[0minitramfs \033[2m(default <dir>/initramfs.cpio.gz)\033[0m\n"
    "  \033[1m--backend NAME  \033[0mRuntime backend: auto, qemu, native, wsl\n"
    "  \033[1m--foreground    \033[0mDo not detach; log to stderr\n"
    "  \033[1m--no-vm         \033[0mRun the proxy without a guest\n\n"
    "\033[1mDOCKER\033[0m\n"
    "  DOCKER_HOST=unix://$HOME/.capybara/docker.sock\n\n"
    "\033[1mMCP\033[0m\n"
    "  \033[1mcapybara mcp --print-config\033[0m   print the client config snippet\n",

    /* MSG_DOWN */          "daemon is not running",
    /* MSG_UP */            "daemon is already running",
    /* MSG_SLOW */          "daemon did not come up",
    /* MSG_STARTED */       "started, pid ",
    /* MSG_STOPPED */       "stopped",
    /* MSG_STOPPING */      "stopping in the background",
    /* MSG_NOKERNEL */      "no kernel image at ",
    /* MSG_KERNEL_HINT */   "expected a Linux kernel image (arm64 Image, x86_64 bzImage, EFI-stub, ELF, or gzip); pass --kernel PATH",
    /* MSG_UNKNOWN */       "unknown command: ",
    /* MSG_TRY_HELP */      "run `capybara help` to list the commands",
    /* MSG_NO_INITRD */     "no initramfs, so the guest has nothing to exec; it will boot a kernel and panic. See docs/platforms.md",
    /* MSG_NEXT */          "next: export DOCKER_HOST=unix://",
    /* MSG_GUEST_FAILED */  "the guest did not start, so the docker socket has nothing behind it yet",
    /* MSG_CONTEXT */       "docker context: capybara",
    /* MSG_GUEST_BOOTING */ "guest booting in the background; docker commands wait for the engine (first start provisions the disk)",
    /* MSG_LOG_LINE */      "log: ",
    /* MSG_MCP_MISSING */   "capybara-mcp is not next to capybara; reinstall, or run make mcp in the source tree"
};

static const char *const msg_zh[MSG_COUNT] = {
    /* MSG_HELP */
    "\033[1;36mcapybara\033[0m \033[2m· 帮助\033[0m\n"
    "\033[2m────────────────────────────────────────────────────\033[0m\n"
    "\033[2m跨平台轻量本地容器运行时宿主（macOS / Linux / Termux / Windows）\033[0m\n\n"
    "\033[1m用法\033[0m\n"
    "  capybara <命令> [选项]\n\n"
    "\033[1m命令\033[0m\n"
    "  \033[1mstart       \033[0m启动虚拟机并开启套接字代理\n"
    "  \033[1mstop        \033[0m关闭虚拟机\n"
    "  \033[1mstatus      \033[0m查看虚拟机状态\n"
    "  \033[1mps          \033[0m列出虚拟机\n"
    "  \033[1mstat        \033[0m内存、运行时长、连接数、路径\n"
    "  \033[1mdoctor      \033[0m检查宿主机依赖和 Docker context\n"
    "  \033[1mselftest    \033[0m不启动虚拟机，直接跑代理自检\n"
    "  \033[1mbench       \033[0m推 16 MiB 过代理，报告 MiB/s\n"
    "  \033[1mmcp         \033[0m在 stdin/stdout 上跑 MCP 服务器\n"
    "  \033[1mversion     \033[0m打印版本\n"
    "  \033[1mhelp        \033[0m显示这段帮助\n\n"
    "\033[1mstart 选项\033[0m\n"
    "  \033[1m--cpus N        \033[0mvCPU 数 \033[2m（默认 4）\033[0m\n"
    "  \033[1m--memory MB     \033[0m访客机内存，单位 MiB 不是 GiB \033[2m（默认 4096）\033[0m\n"
    "  \033[1m--kernel PATH   \033[0mLinux 内核镜像 \033[2m（默认 <目录>/vmlinuz）\033[0m\n"
    "  \033[1m--initrd PATH   \033[0minitramfs \033[2m（默认 <目录>/initramfs.cpio.gz）\033[0m\n"
    "  \033[1m--backend NAME  \033[0m运行时后端：auto、qemu、native、wsl\n"
    "  \033[1m--foreground    \033[0m不转入后台，日志输出到 stderr\n"
    "  \033[1m--no-vm         \033[0m只跑代理，不启动访客机\n\n"
    "\033[1mDocker\033[0m\n"
    "  DOCKER_HOST=unix://$HOME/.capybara/docker.sock\n\n"
    "\033[1mMCP\033[0m\n"
    "  \033[1mcapybara mcp --print-config\033[0m   打印客户端要粘贴的那段配置\n",

    /* MSG_DOWN */          "守护进程没有运行",
    /* MSG_UP */            "守护进程已经在运行",
    /* MSG_SLOW */          "守护进程没能启动",
    /* MSG_STARTED */       "已启动，pid ",
    /* MSG_STOPPED */       "已停止",
    /* MSG_STOPPING */      "正在后台停止",
    /* MSG_NOKERNEL */      "找不到内核镜像：",
    /* MSG_KERNEL_HINT */   "需要一个 Linux 内核镜像（arm64 Image、x86_64 bzImage、EFI-stub、ELF 或 gzip）；用 --kernel PATH 指定",
    /* MSG_UNKNOWN */       "未知命令：",
    /* MSG_TRY_HELP */      "运行 `capybara help` 查看所有命令",
    /* MSG_NO_INITRD */     "没有 initramfs，访客机里没有可执行的东西，内核会起来然后 panic。见 docs/platforms.md",
    /* MSG_NEXT */          "下一步：export DOCKER_HOST=unix://",
    /* MSG_GUEST_FAILED */  "访客机没有起来，docker 套接字后面现在什么都没有",
    /* MSG_CONTEXT */       "docker 上下文：capybara",
    /* MSG_GUEST_BOOTING */ "访客机正在后台启动，docker 命令会等引擎就绪（首次启动会准备磁盘）",
    /* MSG_LOG_LINE */      "日志：",
    /* MSG_MCP_MISSING */   "capybara 旁边没有 capybara-mcp；请重新安装，或在源码目录里跑 make mcp"
};

const char *capy_msg(int id)
{
    if (id < 0 || id >= MSG_COUNT)
        return "";
    return capy_lang == LANG_ZH ? msg_zh[id] : msg_en[id];
}

static char help_plain_buf[4096];

void capy_help(int fd)
{
    const char *text = capy_msg(MSG_HELP);
    int use_color = (CB_ISATTY(fd) == 1) && (getenv("NO_COLOR") == NULL);
    if (use_color) {
        cb_write_all(fd, text, cb_strlen(text));
        return;
    }

    size_t out = 0;
    const unsigned char *p = (const unsigned char *)text;
    while (*p) {
        if (*p == 27 && p[1] == '[') {
            p += 2;
            while (*p && (*p < 0x40 || *p > 0x7e))
                p++;
            if (*p)
                p++;
            continue;
        }
        if (out + 1 < sizeof(help_plain_buf))
            help_plain_buf[out++] = (char)*p;
        p++;
    }
    help_plain_buf[out] = '\0';
    cb_write_all(fd, help_plain_buf, out);
}
