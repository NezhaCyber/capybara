/* doctor.c -- platform-aware dependency checks and Docker context management.
 *
 * Provides tailored diagnostics and fix commands for Linux, Termux (Android),
 * and Windows, matching src/cli/doctor.s on macOS.
 */

#include "capy.h"

#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#else
#  include <fcntl.h>
#  include <unistd.h>
#endif

struct doctor_check {
    const char *name;
    const char *probe;
    const char *fix;
};

#ifdef CAPY_OS_WINDOWS

static const struct doctor_check win_checks[] = {
    {
        "docker CLI",
        "where docker >NUL 2>&1",
        "winget install Docker.DockerCLI"
    },
    {
        "docker compose plugin",
        "docker compose version >NUL 2>&1",
        "install docker-compose plugin into %USERPROFILE%\\.docker\\cli-plugins"
    },
    {
        "VM runtime (QEMU or WSL2)",
        "where qemu-system-x86_64 >NUL 2>&1 || where qemu-system-aarch64 >NUL 2>&1 || where wsl >NUL 2>&1",
        "winget install SoftwareFreedomConservancy.QEMU   (or: wsl --install)"
    },
    {
        "guest image",
        "if exist \"%USERPROFILE%\\.capybara\\vmlinuz\" (if exist \"%USERPROFILE%\\.capybara\\initramfs.cpio.gz\" (exit 0) else (exit 1)) else (exit 1)",
        "capybara start   (downloads it once, or use --backend wsl)"
    },
    {
        "daemon",
        "if exist \"%USERPROFILE%\\.capybara\\control.sock\" (exit 0) else (exit 1)",
        "capybara start"
    },
    {
        "docker endpoint (docker version over the capybara socket)",
        "docker --host unix://%USERPROFILE%\\.capybara\\docker.sock version >NUL 2>&1",
        "capybara start   (check %USERPROFILE%\\.capybara\\capybara.log)"
    },
    {
        "docker context 'capybara'",
        "docker context inspect capybara >NUL 2>&1",
        "capybara start   (creates and selects it)"
    },
    { NULL, NULL, NULL }
};

#else

static const struct doctor_check linux_checks[] = {
    {
        "docker CLI",
        "command -v docker >/dev/null 2>&1",
        "sudo apt install docker.io   (or: pacman -S docker / dnf install docker-cli)"
    },
    {
        "docker compose plugin",
        "docker compose version >/dev/null 2>&1",
        "sudo apt install docker-compose-v2   (or install docker-compose plugin)"
    },
    {
        "VM runtime (QEMU / KVM)",
        "command -v qemu-system-x86_64 >/dev/null 2>&1 || command -v qemu-system-aarch64 >/dev/null 2>&1",
        "sudo apt install qemu-system-x86 qemu-system-arm   (or use --backend native)"
    },
    {
        "guest image",
        "test -r \"$HOME/.capybara/vmlinuz\" && test -r \"$HOME/.capybara/initramfs.cpio.gz\"",
        "capybara start   (downloads it once, or pass --kernel / --initrd)"
    },
    {
        "daemon",
        "test -S \"$HOME/.capybara/control.sock\"",
        "capybara start"
    },
    {
        "docker endpoint (docker version over the capybara socket)",
        "DOCKER_HOST=unix://$HOME/.capybara/docker.sock docker version >/dev/null 2>&1",
        "capybara start   (check ~/.capybara/capybara.log)"
    },
    {
        "docker context 'capybara'",
        "docker context inspect capybara >/dev/null 2>&1",
        "capybara start   (creates and selects it)"
    },
    { NULL, NULL, NULL }
};

static const struct doctor_check termux_checks[] = {
    {
        "docker CLI",
        "command -v docker >/dev/null 2>&1",
        "pkg install docker   (or install static docker CLI into $PREFIX/bin)"
    },
    {
        "QEMU (qemu-system-aarch64)",
        "command -v qemu-system-aarch64 >/dev/null 2>&1 || command -v qemu-system-x86_64 >/dev/null 2>&1",
        "pkg install qemu-system-aarch64-headless"
    },
    {
        "curl",
        "command -v curl >/dev/null 2>&1",
        "pkg install curl"
    },
    {
        "guest image",
        "test -r \"$HOME/.capybara/vmlinuz\" && test -r \"$HOME/.capybara/initramfs.cpio.gz\"",
        "capybara start   (downloads it once, about 110 MiB)"
    },
    {
        "daemon",
        "test -S \"$HOME/.capybara/control.sock\"",
        "capybara start"
    },
    {
        "docker endpoint (docker version over the capybara socket)",
        "DOCKER_HOST=unix://$HOME/.capybara/docker.sock docker version >/dev/null 2>&1",
        "capybara start   (check ~/.capybara/capybara.log)"
    },
    {
        "docker context 'capybara'",
        "docker context inspect capybara >/dev/null 2>&1",
        "capybara start   (creates and selects it)"
    },
    { NULL, NULL, NULL }
};

#endif

int capy_doctor(void)
{
    cb_title_out("doctor");

    const struct doctor_check *list;
#ifdef CAPY_OS_WINDOWS
    list = win_checks;
#else
    list = capy_is_termux() ? termux_checks : linux_checks;
#endif

    int failures = 0;
    for (int i = 0; list[i].name != NULL; i++) {
        if (system(list[i].probe) == 0) {
            cb_ok(list[i].name);
        } else {
            cb_fail_out(list[i].name);
            cb_info2("fix: ", list[i].fix);
            failures++;
        }
    }
    return failures ? 1 : 0;
}

static int context_fresh(void)
{
    char cfg[CAPY_HOME_MAX + 32];
    char mark[CAPY_HOME_MAX];
#ifdef CAPY_OS_WINDOWS
    snprintf(cfg, sizeof(cfg), "%s\\.docker\\config.json", capy_user_home);
    capy_join_dir(mark, "\\context-ok");
#else
    snprintf(cfg, sizeof(cfg), "%s/.docker/config.json", capy_user_home);
    capy_join_dir(mark, "/context-ok");
#endif
    struct stat st_cfg, st_mark;
    if (stat(cfg, &st_cfg) != 0 || stat(mark, &st_mark) != 0)
        return 0;
    return st_mark.st_mtime >= st_cfg.st_mtime ? 1 : 0;
}

static void context_mark(void)
{
    char mark[CAPY_HOME_MAX];
#ifdef CAPY_OS_WINDOWS
    capy_join_dir(mark, "\\context-ok");
    DeleteFileA(mark);
    FILE *f = fopen(mark, "wb");
    if (f) fclose(f);
#else
    capy_join_dir(mark, "/context-ok");
    unlink(mark);
    int fd = open(mark, O_WRONLY | O_CREAT, 0644);
    if (fd >= 0) close(fd);
#endif
}

int capy_context_setup(void)
{
    if (context_fresh())
        return 0;

    char cmd[CAPY_HOME_MAX + 256];
#ifdef CAPY_OS_WINDOWS
    if (system("where docker >NUL 2>&1") != 0)
        return -1;
    snprintf(cmd, sizeof(cmd),
             "docker context create capybara --docker \"host=unix://%s\" >NUL 2>&1",
             capy_docker_sock);
    (void)system(cmd);
    if (system("docker context use capybara >NUL 2>&1") != 0)
        return -1;
#else
    if (system("command -v docker >/dev/null 2>&1") != 0)
        return -1;
    snprintf(cmd, sizeof(cmd),
             "docker context create capybara --docker \"host=unix://%s\" >/dev/null 2>&1",
             capy_docker_sock);
    (void)system(cmd);
    if (system("docker context use capybara >/dev/null 2>&1") != 0)
        return -1;
#endif
    context_mark();
    return 0;
}
