/* main.c -- CLI entry point, argument parsing, and command dispatch.
 *
 * Mirrors src/cli/main.s and src/cli/argv.s for Linux, Termux, and Windows.
 */

#include "capy.h"

#include <stdio.h>
#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  define CB_ACCESS _access
#  define CB_R_OK   4
#  define CB_UNLINK(p) DeleteFileA(p)
#  define PATH_SEP  "\\"
#else
#  include <fcntl.h>
#  include <signal.h>
#  include <unistd.h>
#  define CB_ACCESS access
#  define CB_R_OK   R_OK
#  define CB_UNLINK(p) unlink(p)
#  define PATH_SEP  "/"
#endif

static int    g_argc = 0;
static char **g_argv = NULL;
static const char *g_verb = NULL;

static const char *flag_value(const char *name)
{
    const char *last = NULL;
    for (int i = 2; i < g_argc; i++) {
        if (cb_streq(g_argv[i], name) && i + 1 < g_argc) {
            last = g_argv[i + 1];
            i++;
        }
    }
    return last;
}

static int flag_present(const char *name)
{
    for (int i = 2; i < g_argc; i++) {
        if (cb_streq(g_argv[i], name))
            return 1;
    }
    return 0;
}

/* Accept gzip, EFI stub / x86_64 bzImage (MZ or HdrS), arm64 Image, or ELF. */
static int capy_kernel_sane(const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return 0;
    unsigned char hdr[0x210];
    size_t n = fread(hdr, 1, sizeof(hdr), f);
    fclose(f);

    if (n < 2)
        return 0;

    /* gzip */
    if (hdr[0] == 0x1f && hdr[1] == 0x8b)
        return 1;
    /* EFI stub / PE / x86 bzImage with EFI stub */
    if (hdr[0] == 'M' && hdr[1] == 'Z')
        return 1;
    /* ELF kernel (vmlinux) */
    if (n >= 4 && hdr[0] == 0x7f && hdr[1] == 'E' && hdr[2] == 'L' && hdr[3] == 'F')
        return 1;
    /* arm64 Image header: "ARM\x64" at 0x38 */
    if (n >= 64 && hdr[0x38] == 'A' && hdr[0x39] == 'R' &&
        hdr[0x3a] == 'M' && hdr[0x3b] == 0x64)
        return 1;
    /* x86 bzImage setup header: "HdrS" at 0x202 */
    if (n >= 0x206 && hdr[0x202] == 'H' && hdr[0x203] == 'd' &&
        hdr[0x204] == 'r' && hdr[0x205] == 'S')
        return 1;

    return 0;
}

static void parse_backend(const char *val)
{
    if (!val || !val[0] || cb_streq(val, "auto")) {
        capy_backend = BACKEND_AUTO;
    } else if (cb_streq(val, "qemu") || cb_streq(val, "kvm")) {
        capy_backend = BACKEND_QEMU;
    } else if (cb_streq(val, "native")) {
        capy_backend = BACKEND_NATIVE;
    } else if (cb_streq(val, "wsl") || cb_streq(val, "wsl2")) {
        capy_backend = BACKEND_WSL;
    }
}

static void config_from_argv(void)
{
    capy_cpu_count = DEFAULT_CPUS;
    capy_mem_mb    = DEFAULT_MEM_MB;
    capy_no_vm     = (uint32_t)flag_present("--no-vm");
    capy_backend   = BACKEND_AUTO;

    const char *env_be = getenv("CAPYBARA_BACKEND");
    if (env_be)
        parse_backend(env_be);
    const char *be = flag_value("--backend");
    if (be)
        parse_backend(be);

    const char *cpus = flag_value("--cpus");
    if (cpus) {
        uint64_t v = cb_atou(cpus);
        if (v >= 1 && v <= 32)
            capy_cpu_count = (uint32_t)v;
    }

    const char *mem = flag_value("--memory");
    if (mem) {
        uint64_t v = cb_atou(mem);
        if (v >= 128)
            capy_mem_mb = (uint32_t)v;
    }

    const char *kern = flag_value("--kernel");
    if (kern)
        cb_strlcpy(capy_kernel_path, kern, CAPY_HOME_MAX);
    else
        capy_join_dir(capy_kernel_path, PATH_SEP "vmlinuz");

    const char *initrd = flag_value("--initrd");
    if (initrd)
        cb_strlcpy(capy_initrd_path, initrd, CAPY_HOME_MAX);
    else
        capy_join_dir(capy_initrd_path, PATH_SEP "initramfs.cpio.gz");

    capy_join_dir(capy_disk_path, PATH_SEP "disk.img");
}

static int cmd_not_running(void)
{
    cb_title_err(g_verb ? g_verb : "status");
    cb_fail(capy_msg(MSG_DOWN));
    return 1;
}

static int cmd_query(const char *title, const char *wire_verb)
{
    if (!capy_ctl_probe())
        return cmd_not_running();
    if (capy_ctl_capture(wire_verb, capy_pretty_buf, sizeof(capy_pretty_buf)) != 0)
        return cmd_not_running();
    cb_title_out(title);
    capy_pretty(capy_pretty_buf, cb_strlen(capy_pretty_buf));
    return 0;
}

static int cmd_stop(void)
{
    if (!capy_ctl_probe())
        return cmd_not_running();

    cb_title_out("stop");
    capy_ctl_capture("STOP", capy_pretty_buf, sizeof(capy_pretty_buf));

    for (int i = 0; i < 400; i++) {
        if (!capy_pid_check()) {
            cb_ok(capy_msg(MSG_STOPPED));
            return 0;
        }
        capy_sleep_us(1000);
    }

    cb_info(capy_msg(MSG_STOPPING));
    return 0;
}

static int cmd_start(void)
{
    if (capy_pid_check()) {
        for (int i = 0; i < 1500; i++) {
            if (capy_ctl_probe() &&
                capy_ctl_capture("STATUS", capy_pretty_buf, sizeof(capy_pretty_buf)) == 0) {
                if (cb_strlen(capy_pretty_buf) >= 9 &&
                    capy_pretty_buf[6] == 's' &&
                    capy_pretty_buf[7] == 't' &&
                    capy_pretty_buf[8] == 'o') {
                    /* stopping or stopped: wait for it to disappear */
                } else {
                    cb_title_out("start");
                    cb_info(capy_msg(MSG_UP));
                    return 0;
                }
            }
            capy_sleep_us(2000);
            if (!capy_pid_check())
                break;
        }
        if (capy_pid_check()) {
            cb_title_out("start");
            cb_info(capy_msg(MSG_UP));
            return 0;
        }
    }

    config_from_argv();

    if (capy_vm_needs_kernel()) {
        if (CB_ACCESS(capy_kernel_path, CB_R_OK) != 0 && flag_value("--kernel") == NULL) {
            cb_note("no guest image yet, downloading the kernel and initramfs (about 110 MiB, once)");
            capy_fetch_guest();
        }

        if (!capy_kernel_sane(capy_kernel_path)) {
            cb_title_err("start");
            cb_fail2(capy_msg(MSG_NOKERNEL), capy_kernel_path);
            cb_info_err(capy_msg(MSG_KERNEL_HINT));
            return 1;
        }

        if (CB_ACCESS(capy_initrd_path, CB_R_OK) != 0) {
            cb_note(capy_msg(MSG_NO_INITRD));
        }
    }

    char ready_path[CAPY_HOME_MAX];
    capy_join_dir(ready_path, PATH_SEP "engine-ready");
    CB_UNLINK(ready_path);

    if (flag_present("--foreground")) {
        capy_pid_write();
        capy_daemon_run();
        return 0;
    }

    cb_utoa(capy_cpu_count, capy_cpu_str);
    cb_utoa(capy_mem_mb, capy_mem_str);

    int pid = capy_spawn_daemon();
    if (pid <= 0) {
        capy_pid_write();
        capy_daemon_run();
        return 0;
    }

    if (!capy_wait_ready(1000)) {
        cb_title_err("start");
        cb_fail(capy_msg(MSG_SLOW));
        cb_info2_err(capy_msg(MSG_LOG_LINE), capy_log_file);
        return 1;
    }

    for (int i = 0; i < 4; i++) {
        char rbuf[32];
        if (capy_ctl_capture("READY", rbuf, sizeof(rbuf)) != 0)
            break;
        if (rbuf[0] == 'o')
            break;
        if (rbuf[0] == 'f') {
            cb_title_err("start");
            cb_fail(capy_msg(MSG_GUEST_FAILED));
            cb_info2_err(capy_msg(MSG_LOG_LINE), capy_log_file);
            return 1;
        }
        capy_sleep_ms(10);
    }

    cb_title_out("start");
    char pid_s[32];
    cb_utoa((uint64_t)pid, pid_s);
    cb_ok2(capy_msg(MSG_STARTED), pid_s);

    if (!capy_no_vm) {
        if (capy_context_setup() == 0) {
            cb_ok(capy_msg(MSG_CONTEXT));
        } else {
            cb_info2(capy_msg(MSG_NEXT), capy_docker_sock);
        }
        cb_info(capy_msg(MSG_GUEST_BOOTING));
        cb_info2(capy_msg(MSG_LOG_LINE), capy_log_file);
    }
    return 0;
}

int main(int argc, char **argv)
{
    g_argc = argc;
    g_argv = argv;

    cb_console_init();
    capy_net_init();

#ifdef CAPY_OS_POSIX
    signal(SIGPIPE, SIG_IGN);
#endif

    capy_lang_init();
    capy_paths_init();

    if (argc < 2) {
        capy_help(2);
        return 2;
    }

    const char *verb = argv[1];
    g_verb = verb;

    if (cb_streq(verb, "help") || cb_streq(verb, "--help") || cb_streq(verb, "-h")) {
        capy_help(1);
        return 0;
    }
    if (cb_streq(verb, "version") || cb_streq(verb, "--version")) {
        cb_out("capybara " CAPY_VERSION "\n");
        return 0;
    }
    if (cb_streq(verb, "start"))    return cmd_start();
    if (cb_streq(verb, "stop"))     return cmd_stop();
    if (cb_streq(verb, "status"))   return cmd_query("status", "STATUS");
    if (cb_streq(verb, "ps"))       return cmd_query("ps", "PS");
    if (cb_streq(verb, "stat") || cb_streq(verb, "--stat")) {
        g_verb = "stat";
        return cmd_query("stat", "STAT");
    }
    if (cb_streq(verb, "selftest")) return capy_selftest();
    if (cb_streq(verb, "bench"))    return capy_bench();
    if (cb_streq(verb, "doctor"))   return capy_doctor();
    if (cb_streq(verb, "mcp"))      return capy_exec_sibling("capybara-mcp", argc, argv, 2);
    if (cb_streq(verb, "__daemon")) {
        config_from_argv();
        capy_signals_install();
        capy_pid_write();
        capy_daemon_run();
        return 0;
    }

    cb_fail2(capy_msg(MSG_UNKNOWN), verb);
    cb_info_err(capy_msg(MSG_TRY_HELP));
    return 2;
}
