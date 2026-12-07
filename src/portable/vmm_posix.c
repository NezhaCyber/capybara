/* vmm_posix.c -- Linux & Termux (Android) VMM and container runtime backend.
 *
 * Supports two modes:
 *   1. QEMU / KVM VM backend (default, or --backend qemu):
 *      - Automatically uses KVM (-enable-kvm -cpu host) when /dev/kvm is R/W
 *      - Cleanly falls back to TCG (-accel tcg -cpu max) on non-KVM hosts
 *        (including unrooted Android / Termux and nested containers)
 *      - Provisions a 32 GiB sparse engine disk at ~/.capybara/disk.img
 *      - Shares ~/.capybara (capyfs) and $HOME (home) via virtio-9p (no root needed)
 *      - Connects host proxy -> guest dockerd via AF_VSOCK (when /dev/vhost-vsock
 *        is accessible) or user-mode TCP hostfwd (127.0.0.1:<port> -> guest:2375)
 *      - Streams guest serial console directly into ~/.capybara/capybara.log
 *   2. Native Docker socket passthrough (--backend native):
 *      - Connects the static ring-buffer proxy directly to a local or rootless
 *        dockerd socket ($CAPYBARA_NATIVE_SOCKET, $XDG_RUNTIME_DIR/docker.sock,
 *        or /var/run/docker.sock) without launching a nested VM.
 */

#include "capy.h"

#ifdef CAPY_OS_POSIX

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#ifdef __linux__
#  if defined(__has_include)
#    if __has_include(<linux/vm_sockets.h>)
#      include <linux/vm_sockets.h>
#      define CAPY_HAS_VSOCK 1
#    endif
#  endif
#endif

#define ENGINE_DISK_BYTES (32ULL * 1024ULL * 1024ULL * 1024ULL)
#define GUEST_VSOCK_CID   3u
#define MAX_RETRY_COUNT   300u

static pid_t    vm_child_pid   = -1;
static int      vm_use_vsock   = 0;
static uint16_t vm_fwd_port    = 0;
static int      vm_active_mode = BACKEND_QEMU;
static char     native_sock_path[CAPY_HOME_MAX];

static int find_in_path(const char *prog, char *out, size_t cap)
{
    if (prog[0] == '/' && access(prog, X_OK) == 0) {
        cb_strlcpy(out, prog, cap);
        return 0;
    }
    const char *path = getenv("PATH");
    if (!path || !path[0])
        path = capy_is_termux()
             ? "/data/data/com.termux/files/usr/bin:/system/bin"
             : "/usr/local/bin:/usr/bin:/bin";

    const char *p = path;
    while (*p) {
        const char *colon = strchr(p, ':');
        size_t dlen = colon ? (size_t)(colon - p) : cb_strlen(p);
        if (dlen > 0 && dlen + 1 + cb_strlen(prog) + 1 < cap) {
            cb_memcpy(out, p, dlen);
            out[dlen] = '/';
            cb_strlcpy(out + dlen + 1, prog, cap - dlen - 1);
            if (access(out, X_OK) == 0)
                return 0;
        }
        if (!colon)
            break;
        p = colon + 1;
    }
    return -1;
}

static uint16_t pick_ephemeral_port(void)
{
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0)
        return 23750;
    struct sockaddr_in sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    uint16_t port = 23750;
    if (bind(s, (struct sockaddr *)&sa, sizeof(sa)) == 0) {
        socklen_t len = sizeof(sa);
        if (getsockname(s, (struct sockaddr *)&sa, &len) == 0)
            port = ntohs(sa.sin_port);
    }
    close(s);
    return port;
}

static int ensure_sparse_disk(const char *path)
{
    struct stat st;
    if (stat(path, &st) == 0 && st.st_size > 0)
        return 0;
    int fd = open(path, O_WRONLY | O_CREAT, 0644);
    if (fd < 0)
        return -1;
    int rc = ftruncate(fd, (off_t)ENGINE_DISK_BYTES);
    close(fd);
    return rc;
}

static int detect_native_socket(char *out, size_t cap)
{
    const char *env = getenv("CAPYBARA_NATIVE_SOCKET");
    if (env && env[0] && access(env, R_OK | W_OK) == 0) {
        cb_strlcpy(out, env, cap);
        return 0;
    }
    const char *xdg = getenv("XDG_RUNTIME_DIR");
    if (xdg && xdg[0]) {
        snprintf(out, cap, "%s/docker.sock", xdg);
        if (access(out, R_OK | W_OK) == 0)
            return 0;
    }
    if (access("/var/run/docker.sock", R_OK | W_OK) == 0) {
        cb_strlcpy(out, "/var/run/docker.sock", cap);
        return 0;
    }
    if (access("/run/docker.sock", R_OK | W_OK) == 0) {
        cb_strlcpy(out, "/run/docker.sock", cap);
        return 0;
    }
    return -1;
}

static int kernel_is_x86(const char *path)
{
    int fd = open(path, O_RDONLY);
    if (fd < 0)
        return 0;
    unsigned char hdr[0x210];
    ssize_t n = read(fd, hdr, sizeof(hdr));
    close(fd);
    if (n >= 0x206 && hdr[0x202] == 'H' && hdr[0x203] == 'd' &&
        hdr[0x204] == 'r' && hdr[0x205] == 'S')
        return 1;
    if (n >= 20 && hdr[0] == 0x7f && hdr[1] == 'E' && hdr[2] == 'L' && hdr[3] == 'F') {
        uint16_t em = (uint16_t)hdr[18] | ((uint16_t)hdr[19] << 8);
        if (em == 62) /* EM_X86_64 */
            return 1;
    }
    return 0;
}

int capy_vm_needs_kernel(void)
{
    if (capy_backend == BACKEND_NATIVE)
        return 0;
    return 1;
}

const char *capy_vm_backend_name(void)
{
    if (capy_no_vm)
        return "none";
    if (capy_backend == BACKEND_NATIVE || vm_active_mode == BACKEND_NATIVE)
        return "native";
    return "qemu";
}

int capy_vm_start(void)
{
    capy_vm_state = VM_STATE_STARTING;

    if (capy_backend == BACKEND_NATIVE) {
        if (detect_native_socket(native_sock_path, sizeof(native_sock_path)) != 0) {
            cb_fatal("native backend requested, but no readable docker.sock found");
            capy_vm_state = VM_STATE_FAILED;
            return -1;
        }
        vm_active_mode = BACKEND_NATIVE;
        capy_vm_state = VM_STATE_RUNNING;
        cb_note2("native backend forwarding to ", native_sock_path);
        return 0;
    }

    vm_active_mode = BACKEND_QEMU;

    /* Pick qemu binary matching kernel/host architecture */
    int want_x86 = 0;
#if defined(__x86_64__) || defined(_M_X64)
    want_x86 = 1;
#endif
    if (capy_kernel_path[0] && kernel_is_x86(capy_kernel_path))
        want_x86 = 1;

    const char *qemu_primary   = want_x86 ? "qemu-system-x86_64" : "qemu-system-aarch64";
    const char *qemu_secondary = want_x86 ? "qemu-system-aarch64" : "qemu-system-x86_64";
    char qemu_bin[CAPY_HOME_MAX];
    int use_x86 = want_x86;

    if (find_in_path(qemu_primary, qemu_bin, sizeof(qemu_bin)) != 0) {
        if (find_in_path(qemu_secondary, qemu_bin, sizeof(qemu_bin)) == 0) {
            use_x86 = !want_x86;
        } else {
            cb_fatal(capy_is_termux()
                ? "qemu-system-aarch64 not found (install: pkg install qemu-system-aarch64-headless)"
                : "qemu-system not found on PATH (install qemu-system-x86 / qemu-system-arm, or use --backend native)");
            capy_vm_state = VM_STATE_FAILED;
            return -1;
        }
    }

    if (ensure_sparse_disk(capy_disk_path) != 0)
        cb_warn("could not create sparse engine disk; guest will use tmpfs");

    int has_kvm = (access("/dev/kvm", R_OK | W_OK) == 0);
#if defined(__aarch64__)
    if (use_x86) has_kvm = 0;
#elif defined(__x86_64__)
    if (!use_x86) has_kvm = 0;
#else
    has_kvm = 0;
#endif

    vm_use_vsock = 0;
#ifdef CAPY_HAS_VSOCK
    if (has_kvm && access("/dev/vhost-vsock", R_OK | W_OK) == 0)
        vm_use_vsock = 1;
#endif
    vm_fwd_port = pick_ephemeral_port();

    char cpus_s[16], mem_s[16], net_s[128], drive_s[CAPY_HOME_MAX + 64];
    char fs_capy[CAPY_HOME_MAX + 96], fs_home[CAPY_HOME_MAX + 96];
    char cmdline[CAPY_HOME_MAX + 256];
    char vsock_s[64];

    cb_utoa(capy_cpu_count, cpus_s);
    cb_utoa(capy_mem_mb, mem_s);
    snprintf(net_s, sizeof(net_s),
             "user,id=net0,hostfwd=tcp:127.0.0.1:%u-:2375", (unsigned)vm_fwd_port);
    snprintf(drive_s, sizeof(drive_s),
             "file=%s,format=raw,if=virtio,cache=writeback", capy_disk_path);
    snprintf(fs_capy, sizeof(fs_capy),
             "local,id=fs0,path=%s,security_model=none", capy_dir);
    snprintf(fs_home, sizeof(fs_home),
             "local,id=fs1,path=%s,security_model=none", capy_user_home);
    snprintf(vsock_s, sizeof(vsock_s),
             "vhost-vsock-pci,guest-cid=%u", (unsigned)GUEST_VSOCK_CID);
    snprintf(cmdline, sizeof(cmdline),
             "console=%s rw init=/init quiet capyhome=%s capytcp=1",
             use_x86 ? "ttyS0" : "ttyAMA0",
             capy_user_home);

    pid_t pid = fork();
    if (pid < 0) {
        cb_fatal("fork failed starting QEMU");
        capy_vm_state = VM_STATE_FAILED;
        return -1;
    }

    if (pid == 0) {
        int devnull = open("/dev/null", O_RDONLY);
        if (devnull >= 0) {
            dup2(devnull, STDIN_FILENO);
            close(devnull);
        }

        const char *argv[48];
        int a = 0;
        argv[a++] = qemu_bin;
        argv[a++] = "-nodefaults";
        argv[a++] = "-nographic";
        argv[a++] = "-serial";
        argv[a++] = "stdio";
        argv[a++] = "-machine";
        argv[a++] = use_x86 ? "q35" : "virt";
        if (has_kvm) {
            argv[a++] = "-enable-kvm";
            argv[a++] = "-cpu";
            argv[a++] = "host";
        } else {
            argv[a++] = "-accel";
            argv[a++] = "tcg";
            argv[a++] = "-cpu";
            argv[a++] = "max";
        }
        argv[a++] = "-smp";
        argv[a++] = cpus_s;
        argv[a++] = "-m";
        argv[a++] = mem_s;
        argv[a++] = "-kernel";
        argv[a++] = capy_kernel_path;
        if (capy_initrd_path[0] && access(capy_initrd_path, R_OK) == 0) {
            argv[a++] = "-initrd";
            argv[a++] = capy_initrd_path;
        }
        argv[a++] = "-append";
        argv[a++] = cmdline;
        if (access(capy_disk_path, R_OK | W_OK) == 0) {
            argv[a++] = "-drive";
            argv[a++] = drive_s;
        }
        argv[a++] = "-netdev";
        argv[a++] = net_s;
        argv[a++] = "-device";
        argv[a++] = "virtio-net-pci,netdev=net0";
        argv[a++] = "-fsdev";
        argv[a++] = fs_capy;
        argv[a++] = "-device";
        argv[a++] = "virtio-9p-pci,fsdev=fs0,mount_tag=capyfs";
        argv[a++] = "-fsdev";
        argv[a++] = fs_home;
        argv[a++] = "-device";
        argv[a++] = "virtio-9p-pci,fsdev=fs1,mount_tag=home";
        if (vm_use_vsock) {
            argv[a++] = "-device";
            argv[a++] = vsock_s;
        }
        argv[a] = NULL;

        execv(qemu_bin, (char *const *)argv);
        _exit(127);
    }

    vm_child_pid = pid;
    capy_vm_state = VM_STATE_RUNNING;
    cb_note(has_kvm ? "QEMU VM started (KVM)" : "QEMU VM started (TCG)");
    return 0;
}

void capy_vm_poll(void)
{
    if (vm_child_pid <= 0)
        return;
    int status = 0;
    pid_t r = waitpid(vm_child_pid, &status, WNOHANG);
    if (r == vm_child_pid) {
        vm_child_pid = -1;
        if (capy_vm_state == VM_STATE_RUNNING || capy_vm_state == VM_STATE_STARTING) {
            capy_vm_state = VM_STATE_FAILED;
            cb_warn("QEMU guest process exited unexpectedly");
        }
    }
}

void capy_vm_stop(void)
{
    if (vm_active_mode == BACKEND_NATIVE) {
        capy_vm_state = VM_STATE_STOPPED;
        return;
    }
    if (vm_child_pid <= 0) {
        if (capy_vm_state != VM_STATE_IDLE && capy_vm_state != VM_STATE_FAILED)
            capy_vm_state = VM_STATE_STOPPED;
        return;
    }

    capy_vm_state = VM_STATE_STOPPING;
    kill(vm_child_pid, SIGTERM);

    for (int i = 0; i < 400; i++) {
        int status = 0;
        if (waitpid(vm_child_pid, &status, WNOHANG) == vm_child_pid) {
            vm_child_pid = -1;
            capy_vm_state = VM_STATE_STOPPED;
            return;
        }
        capy_sleep_ms(5);
    }

    kill(vm_child_pid, SIGKILL);
    int status = 0;
    waitpid(vm_child_pid, &status, 0);
    vm_child_pid = -1;
    capy_vm_state = VM_STATE_STOPPED;
}

static int engine_ready_exists(void)
{
    char path[CAPY_HOME_MAX];
    capy_join_dir(path, "/engine-ready");
    return access(path, F_OK) == 0;
}

static int dial_guest_channel(void)
{
    if (vm_active_mode == BACKEND_NATIVE)
        return capy_connect_unix(native_sock_path);

#ifdef CAPY_HAS_VSOCK
    if (vm_use_vsock) {
        int fd = socket(AF_VSOCK, SOCK_STREAM, 0);
        if (fd >= 0) {
            struct sockaddr_vm svm;
            cb_memset(&svm, 0, sizeof(svm));
            svm.svm_family = AF_VSOCK;
            svm.svm_cid = GUEST_VSOCK_CID;
            svm.svm_port = CAPY_VSOCK_PORT;
            if (connect(fd, (struct sockaddr *)&svm, sizeof(svm)) == 0)
                return fd;
            close(fd);
        }
    }
#endif

    if (vm_fwd_port == 0)
        return -1;

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return -1;
    struct sockaddr_in sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = htons(vm_fwd_port);
    if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
        close(fd);
        return -1;
    }
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    return fd;
}

void capy_vm_connect_guest(int slot)
{
    struct capy_conn *c = capy_conn_at(slot);
    if (c->state != CS_CONNECTING)
        return;

    if (capy_no_vm || capy_vm_state == VM_STATE_FAILED) {
        capy_proxy_close(c);
        return;
    }

    if (vm_active_mode != BACKEND_NATIVE && !engine_ready_exists()) {
        if (c->retries < MAX_RETRY_COUNT) {
            c->retries++;
            c->next_retry_ms = capy_monotonic_ms() + 300u;
            return;
        }
        capy_proxy_close(c);
        return;
    }

    int fd = dial_guest_channel();
    if (fd < 0) {
        if (vm_active_mode != BACKEND_NATIVE && !engine_ready_exists() &&
            c->retries < MAX_RETRY_COUNT) {
            c->retries++;
            c->next_retry_ms = capy_monotonic_ms() + 300u;
            return;
        }
        capy_proxy_close(c);
        return;
    }

    capy_sock_nonblock(fd);
    c->vsock_fd = fd;
    capy_proxy_activate(slot);
}

#endif /* CAPY_OS_POSIX */
