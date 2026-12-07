/* vmm_win.c -- Windows VMM and container runtime backend.
 *
 * Supports two backends on Windows 10/11 (x64 & arm64):
 *   1. QEMU + WHPX backend (default when qemu-system is installed, or --backend qemu):
 *      - Automatically enables Windows Hypervisor Platform (-accel whpx,kernel-irqchip=off)
 *        when available, with TCG fallback
 *      - Provisions a 32 GiB sparse engine disk at %USERPROFILE%\.capybara\disk.img
 *      - Connects host proxy -> guest dockerd over loopback TCP hostfwd
 *      - Streams guest serial console into capybara.log
 *   2. WSL2 backend (--backend wsl, or auto-selected when QEMU is not installed):
 *      - Uses Windows Subsystem for Linux 2 (`wsl.exe`) to host a lightweight
 *        Linux dockerd and forwards ~/.capybara/docker.sock over loopback TCP
 */

#include "capy.h"

#ifdef CAPY_OS_WINDOWS

#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <winioctl.h>

#define ENGINE_DISK_BYTES (32ULL * 1024ULL * 1024ULL * 1024ULL)
#define MAX_RETRY_COUNT   300u

static HANDLE   vm_proc        = NULL;
static uint16_t vm_fwd_port    = 0;
static int      vm_active_mode = BACKEND_QEMU;

static int find_win_prog(const char *prog, char *out, size_t cap)
{
    DWORD n = SearchPathA(NULL, prog, ".exe", (DWORD)cap, out, NULL);
    return (n > 0 && n < cap) ? 0 : -1;
}

static uint16_t pick_ephemeral_port(void)
{
    capy_net_init();
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET)
        return 23750;
    struct sockaddr_in sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    uint16_t port = 23750;
    if (bind(s, (struct sockaddr *)&sa, sizeof(sa)) == 0) {
        int len = (int)sizeof(sa);
        if (getsockname(s, (struct sockaddr *)&sa, &len) == 0)
            port = ntohs(sa.sin_port);
    }
    closesocket(s);
    return port;
}

static int ensure_sparse_disk(const char *path)
{
    DWORD attr = GetFileAttributesA(path);
    if (attr != INVALID_FILE_ATTRIBUTES)
        return 0;

    HANDLE h = CreateFileA(path, GENERIC_WRITE, 0, NULL, CREATE_NEW,
                           FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE)
        return -1;

    DWORD tmp = 0;
    DeviceIoControl(h, FSCTL_SET_SPARSE, NULL, 0, NULL, 0, &tmp, NULL);

    LARGE_INTEGER sz;
    sz.QuadPart = (LONGLONG)ENGINE_DISK_BYTES;
    int ok = SetFilePointerEx(h, sz, NULL, FILE_BEGIN) && SetEndOfFile(h);
    CloseHandle(h);
    return ok ? 0 : -1;
}

static int whpx_available(void)
{
    HMODULE mod = LoadLibraryA("WinHvPlatform.dll");
    if (!mod)
        return 0;
    FreeLibrary(mod);
    return 1;
}

int capy_vm_needs_kernel(void)
{
    if (capy_backend == BACKEND_WSL || capy_backend == BACKEND_NATIVE)
        return 0;
    if (capy_backend == BACKEND_AUTO) {
        char tmp[CAPY_HOME_MAX];
        if (find_win_prog("qemu-system-x86_64", tmp, sizeof(tmp)) != 0 &&
            find_win_prog("qemu-system-aarch64", tmp, sizeof(tmp)) != 0 &&
            find_win_prog("wsl", tmp, sizeof(tmp)) == 0) {
            return 0;
        }
    }
    return 1;
}

const char *capy_vm_backend_name(void)
{
    if (capy_no_vm)
        return "none";
    if (capy_backend == BACKEND_WSL || vm_active_mode == BACKEND_WSL)
        return "wsl";
    return "qemu";
}

static int start_wsl_backend(void)
{
    char wsl_bin[CAPY_HOME_MAX];
    if (find_win_prog("wsl", wsl_bin, sizeof(wsl_bin)) != 0) {
        cb_fatal("wsl.exe not found (install WSL2 with: wsl --install)");
        capy_vm_state = VM_STATE_FAILED;
        return -1;
    }

    vm_fwd_port = pick_ephemeral_port();
    char cmd[1024];
    snprintf(cmd, sizeof(cmd),
             "\"%s\" -e sh -c \"dockerd --host=tcp://127.0.0.1:%u --host=unix:///var/run/docker.sock\"",
             wsl_bin, (unsigned)vm_fwd_port);

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    cb_memset(&si, 0, sizeof(si));
    cb_memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput  = GetStdHandle(STD_INPUT_HANDLE);
    si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
    si.hStdError  = GetStdHandle(STD_ERROR_HANDLE);

    if (!CreateProcessA(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                        NULL, NULL, &si, &pi)) {
        cb_fatal("failed to launch WSL2 dockerd bridge");
        capy_vm_state = VM_STATE_FAILED;
        return -1;
    }

    CloseHandle(pi.hThread);
    vm_proc = pi.hProcess;
    vm_active_mode = BACKEND_WSL;
    capy_vm_state = VM_STATE_RUNNING;
    cb_note("WSL2 backend started");
    return 0;
}

int capy_vm_start(void)
{
    capy_vm_state = VM_STATE_STARTING;

    if (capy_backend == BACKEND_WSL)
        return start_wsl_backend();

    char qemu_bin[CAPY_HOME_MAX];
    int use_x86 = 1;
#if defined(_M_ARM64) || defined(__aarch64__)
    use_x86 = 0;
#endif
    const char *primary   = use_x86 ? "qemu-system-x86_64" : "qemu-system-aarch64";
    const char *secondary = use_x86 ? "qemu-system-aarch64" : "qemu-system-x86_64";

    if (find_win_prog(primary, qemu_bin, sizeof(qemu_bin)) != 0) {
        if (find_win_prog(secondary, qemu_bin, sizeof(qemu_bin)) == 0) {
            use_x86 = !use_x86;
        } else if (capy_backend == BACKEND_AUTO) {
            return start_wsl_backend();
        } else {
            cb_fatal("qemu-system not found (install: winget install SoftwareFreedomConservancy.QEMU, or use --backend wsl)");
            capy_vm_state = VM_STATE_FAILED;
            return -1;
        }
    }

    ensure_sparse_disk(capy_disk_path);
    vm_fwd_port = pick_ephemeral_port();
    int has_whpx = use_x86 && whpx_available();

    char cmd[4096];
    int initrd_ok = (capy_initrd_path[0] && _access(capy_initrd_path, 4) == 0);
    snprintf(cmd, sizeof(cmd),
             "\"%s\" -nodefaults -nographic -serial stdio "
             "-machine %s %s -cpu max -smp %u -m %u "
             "-kernel \"%s\" %s%s%s "
             "-append \"console=%s rw init=/init quiet capytcp=1\" "
             "-drive \"file=%s,format=raw,if=virtio,cache=writeback\" "
             "-netdev \"user,id=net0,hostfwd=tcp:127.0.0.1:%u-:2375\" "
             "-device virtio-net-pci,netdev=net0",
             qemu_bin,
             use_x86 ? "q35" : "virt",
             has_whpx ? "-accel whpx,kernel-irqchip=off" : "-accel tcg",
             (unsigned)capy_cpu_count,
             (unsigned)capy_mem_mb,
             capy_kernel_path,
             initrd_ok ? "-initrd \"" : "",
             initrd_ok ? capy_initrd_path : "",
             initrd_ok ? "\"" : "",
             use_x86 ? "ttyS0" : "ttyAMA0",
             capy_disk_path,
             (unsigned)vm_fwd_port);

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    cb_memset(&si, 0, sizeof(si));
    cb_memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput  = GetStdHandle(STD_INPUT_HANDLE);
    si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
    si.hStdError  = GetStdHandle(STD_ERROR_HANDLE);

    if (!CreateProcessA(qemu_bin, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                        NULL, NULL, &si, &pi)) {
        cb_fatal("CreateProcess failed starting QEMU");
        capy_vm_state = VM_STATE_FAILED;
        return -1;
    }

    CloseHandle(pi.hThread);
    vm_proc = pi.hProcess;
    vm_active_mode = BACKEND_QEMU;
    capy_vm_state = VM_STATE_RUNNING;
    cb_note(has_whpx ? "QEMU VM started (WHPX)" : "QEMU VM started (TCG)");
    return 0;
}

void capy_vm_poll(void)
{
    if (!vm_proc)
        return;
    DWORD rc = WaitForSingleObject(vm_proc, 0);
    if (rc == WAIT_OBJECT_0) {
        CloseHandle(vm_proc);
        vm_proc = NULL;
        if (capy_vm_state == VM_STATE_RUNNING || capy_vm_state == VM_STATE_STARTING) {
            capy_vm_state = VM_STATE_FAILED;
            cb_warn("guest VM process exited unexpectedly");
        }
    }
}

void capy_vm_stop(void)
{
    if (!vm_proc) {
        if (capy_vm_state != VM_STATE_IDLE && capy_vm_state != VM_STATE_FAILED)
            capy_vm_state = VM_STATE_STOPPED;
        return;
    }
    capy_vm_state = VM_STATE_STOPPING;
    TerminateProcess(vm_proc, 0);
    WaitForSingleObject(vm_proc, 2000);
    CloseHandle(vm_proc);
    vm_proc = NULL;
    capy_vm_state = VM_STATE_STOPPED;
}

static capy_sock_t dial_loopback(uint16_t port)
{
    if (port == 0)
        return CAPY_INVALID_SOCK;
    SOCKET fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fd == INVALID_SOCKET)
        return CAPY_INVALID_SOCK;
    struct sockaddr_in sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = htons(port);
    if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));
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

    capy_sock_t fd = dial_loopback(vm_fwd_port);
    if (fd == CAPY_INVALID_SOCK) {
        if (c->retries < MAX_RETRY_COUNT) {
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

#endif /* CAPY_OS_WINDOWS */
