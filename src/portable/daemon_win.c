/* daemon_win.c -- Windows daemon lifecycle, PID management, console handler,
 * and native AF_UNIX sockets (Windows 10 1803+ / Windows 11).
 */

#include "capy.h"

#ifdef CAPY_OS_WINDOWS

#include <io.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

volatile int capy_stop = 0;
static int wsa_ready = 0;

void capy_net_init(void)
{
    if (!wsa_ready) {
        WSADATA wsa;
        if (WSAStartup(MAKEWORD(2, 2), &wsa) == 0)
            wsa_ready = 1;
    }
}

int capy_sock_nonblock(capy_sock_t s)
{
    u_long mode = 1;
    return ioctlsocket(s, FIONBIO, &mode) == 0 ? 0 : -1;
}

int capy_sock_nosigpipe(capy_sock_t s)
{
    (void)s;
    return 0;
}

int capy_sock_read(capy_sock_t s, void *buf, size_t len)
{
    int n = (int)(len > 0x40000000u ? 0x40000000u : len);
    return recv(s, (char *)buf, n, 0);
}

int capy_sock_write(capy_sock_t s, const void *buf, size_t len)
{
    int n = (int)(len > 0x40000000u ? 0x40000000u : len);
    return send(s, (const char *)buf, n, 0);
}

void capy_sock_close(capy_sock_t s)
{
    if (s != CAPY_INVALID_SOCK)
        closesocket(s);
}

void capy_sock_shutdown_wr(capy_sock_t s)
{
    if (s != CAPY_INVALID_SOCK)
        shutdown(s, SD_SEND);
}

int capy_sock_wouldblock(void)
{
    int e = WSAGetLastError();
    return (e == WSAEWOULDBLOCK || e == WSAEINPROGRESS) ? 1 : 0;
}

int capy_sock_eintr(void)
{
    return WSAGetLastError() == WSAEINTR ? 1 : 0;
}

int capy_sock_pair(capy_sock_t sv[2])
{
    capy_net_init();
    sv[0] = CAPY_INVALID_SOCK;
    sv[1] = CAPY_INVALID_SOCK;

    SOCKET lst = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (lst == INVALID_SOCKET)
        return -1;

    struct sockaddr_in addr;
    cb_memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;

    if (bind(lst, (struct sockaddr *)&addr, sizeof(addr)) != 0 ||
        listen(lst, 1) != 0) {
        closesocket(lst);
        return -1;
    }

    int alen = (int)sizeof(addr);
    if (getsockname(lst, (struct sockaddr *)&addr, &alen) != 0) {
        closesocket(lst);
        return -1;
    }

    SOCKET c = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (c == INVALID_SOCKET) {
        closesocket(lst);
        return -1;
    }

    if (connect(c, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        closesocket(c);
        closesocket(lst);
        return -1;
    }

    SOCKET s = accept(lst, NULL, NULL);
    closesocket(lst);
    if (s == INVALID_SOCKET) {
        closesocket(c);
        return -1;
    }

    int one = 1;
    setsockopt(c, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));

    sv[0] = c;
    sv[1] = s;
    return 0;
}

int capy_pid_read(void)
{
    FILE *f = fopen(capy_pid_file, "rb");
    if (!f)
        return 0;
    char buf[32];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    if (n == 0)
        return 0;
    buf[n] = '\0';
    return (int)cb_atou(buf);
}

int capy_pid_check(void)
{
    int pid = capy_pid_read();
    if (pid <= 0)
        return 0;
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
    if (!h) {
        DeleteFileA(capy_pid_file);
        return 0;
    }
    DWORD code = 0;
    int alive = GetExitCodeProcess(h, &code) && (code == STILL_ACTIVE);
    CloseHandle(h);
    if (!alive)
        DeleteFileA(capy_pid_file);
    return alive;
}

int capy_pid_write(void)
{
    FILE *f = fopen(capy_pid_file, "wb");
    if (!f)
        return -1;
    char buf[32];
    size_t len = cb_utoa((uint64_t)GetCurrentProcessId(), buf);
    buf[len++] = '\n';
    fwrite(buf, 1, len, f);
    fclose(f);
    return 0;
}

void capy_pid_remove(void)
{
    DeleteFileA(capy_pid_file);
}

static BOOL WINAPI on_ctrl_event(DWORD type)
{
    (void)type;
    capy_stop = 1;
    if (capy_ev_fd >= 0)
        capy_ev_wake(capy_ev_fd);
    return TRUE;
}

void capy_signals_install(void)
{
    SetConsoleCtrlHandler(on_ctrl_event, TRUE);
}

static int fill_un_addr(const char *path, struct sockaddr_un *sa, int *len_out)
{
    size_t n = cb_strlen(path);
    if (n >= sizeof(sa->sun_path))
        return -1;
    cb_memset(sa, 0, sizeof(*sa));
    sa->sun_family = AF_UNIX;
    cb_memcpy(sa->sun_path, path, n + 1);
    *len_out = (int)sizeof(*sa);
    return 0;
}

capy_sock_t capy_listen_unix(const char *path)
{
    capy_net_init();
    DeleteFileA(path);

    SOCKET fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd == INVALID_SOCKET)
        return CAPY_INVALID_SOCK;

    struct sockaddr_un sa;
    int salen = 0;
    if (fill_un_addr(path, &sa, &salen) != 0) {
        cb_note("socket path too long for sun_path");
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }

    if (bind(fd, (struct sockaddr *)&sa, salen) != 0) {
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }

    if (listen(fd, 16) != 0) {
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }

    capy_sock_nonblock(fd);
    return fd;
}

capy_sock_t capy_connect_unix(const char *path)
{
    capy_net_init();
    SOCKET fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd == INVALID_SOCKET)
        return CAPY_INVALID_SOCK;

    struct sockaddr_un sa;
    int salen = 0;
    if (fill_un_addr(path, &sa, &salen) != 0) {
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }

    if (connect(fd, (struct sockaddr *)&sa, salen) != 0) {
        closesocket(fd);
        return CAPY_INVALID_SOCK;
    }
    return fd;
}

static void append_quoted(char *dst, size_t cap, const char *arg)
{
    size_t len = cb_strlen(dst);
    if (len > 0 && len + 1 < cap)
        dst[len++] = ' ';
    if (len + 1 < cap)
        dst[len++] = '"';
    for (const char *p = arg; *p && len + 3 < cap; p++) {
        if (*p == '"') {
            dst[len++] = '\\';
        }
        dst[len++] = *p;
    }
    if (len + 1 < cap)
        dst[len++] = '"';
    dst[len] = '\0';
}

int capy_spawn_daemon(void)
{
    char exe[CAPY_HOME_MAX];
    if (capy_get_exe_path(exe, sizeof(exe)) != 0)
        cb_strlcpy(exe, "capybara.exe", sizeof(exe));

    char cmd[4096];
    cmd[0] = '\0';
    append_quoted(cmd, sizeof(cmd), exe);
    append_quoted(cmd, sizeof(cmd), "__daemon");
    append_quoted(cmd, sizeof(cmd), "--kernel");
    append_quoted(cmd, sizeof(cmd), capy_kernel_path);
    append_quoted(cmd, sizeof(cmd), "--initrd");
    append_quoted(cmd, sizeof(cmd), capy_initrd_path);
    append_quoted(cmd, sizeof(cmd), "--cpus");
    append_quoted(cmd, sizeof(cmd), capy_cpu_str);
    append_quoted(cmd, sizeof(cmd), "--memory");
    append_quoted(cmd, sizeof(cmd), capy_mem_str);
    if (capy_backend != BACKEND_AUTO) {
        append_quoted(cmd, sizeof(cmd), "--backend");
        append_quoted(cmd, sizeof(cmd), capy_vm_backend_name());
    }
    if (capy_no_vm)
        append_quoted(cmd, sizeof(cmd), "--no-vm");

    SECURITY_ATTRIBUTES sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE hNull = CreateFileA("NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                               &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    HANDLE hLog = CreateFileA(capy_log_file, FILE_APPEND_DATA,
                              FILE_SHARE_READ | FILE_SHARE_WRITE,
                              &sa, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    cb_memset(&si, 0, sizeof(si));
    cb_memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput  = hNull != INVALID_HANDLE_VALUE ? hNull : GetStdHandle(STD_INPUT_HANDLE);
    si.hStdOutput = hLog  != INVALID_HANDLE_VALUE ? hLog  : GetStdHandle(STD_OUTPUT_HANDLE);
    si.hStdError  = hLog  != INVALID_HANDLE_VALUE ? hLog  : GetStdHandle(STD_ERROR_HANDLE);

    /* bInheritHandles=TRUE gives the daemon every inheritable handle we hold,
     * including a caller's captured stdout/stderr pipes. A caller that reads
     * `capybara start` to EOF (the Windows test suite, a shell pipeline) would
     * wait for the daemon's lifetime. The daemon is given NUL and the log
     * above, so hide the caller's std handles for the spawn. */
    HANDLE parent_std[3] = {
        GetStdHandle(STD_INPUT_HANDLE),
        GetStdHandle(STD_OUTPUT_HANDLE),
        GetStdHandle(STD_ERROR_HANDLE),
    };
    DWORD parent_flags[3] = { 0, 0, 0 };
    BOOL parent_inherited[3] = { FALSE, FALSE, FALSE };
    for (int i = 0; i < 3; i++) {
        HANDLE h = parent_std[i];
        if (h == NULL || h == INVALID_HANDLE_VALUE)
            continue;
        if (h == si.hStdInput || h == si.hStdOutput || h == si.hStdError)
            continue; /* the fallback path still needs it inheritable */
        BOOL seen = FALSE;
        for (int j = 0; j < i; j++) {
            if (parent_std[j] == h)
                seen = TRUE;
        }
        if (seen)
            continue; /* stdout and stderr are often the same handle */
        if (!GetHandleInformation(h, &parent_flags[i]))
            continue;
        parent_inherited[i] = TRUE;
        SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
    }

    BOOL ok = CreateProcessA(exe, cmd, NULL, NULL, TRUE,
                             DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                             NULL, NULL, &si, &pi);

    for (int i = 0; i < 3; i++) {
        if (parent_inherited[i])
            SetHandleInformation(parent_std[i], HANDLE_FLAG_INHERIT,
                                 parent_flags[i] & HANDLE_FLAG_INHERIT);
    }

    if (hNull != INVALID_HANDLE_VALUE) CloseHandle(hNull);
    if (hLog  != INVALID_HANDLE_VALUE) CloseHandle(hLog);

    if (!ok)
        cb_die("CreateProcess failed");

    int pid = (int)pi.dwProcessId;
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return pid;
}

int capy_exec_sibling(const char *name, int argc, char **argv, int start_arg)
{
    char target[CAPY_HOME_MAX];
    char exe[CAPY_HOME_MAX];
    int found = 0;

    if (capy_get_exe_path(exe, sizeof(exe)) == 0) {
        char *slash = strrchr(exe, '\\');
        char *fslash = strrchr(exe, '/');
        if (fslash && (!slash || fslash > slash))
            slash = fslash;
        if (slash) {
            size_t dlen = (size_t)(slash - exe) + 1;
            cb_strlcpy(target, exe, dlen + 1);
            cb_strlcpy(target + dlen, name, sizeof(target) - dlen);
            if (_access(target, 0) == 0) {
                found = 1;
            } else if (dlen + cb_strlen(name) + 5 < sizeof(target)) {
                size_t n = cb_strlen(target);
                cb_strlcpy(target + n, ".exe", sizeof(target) - n);
                if (_access(target, 0) == 0)
                    found = 1;
            }
        }
    }

    if (!found) {
        snprintf(target, sizeof(target), "%s.exe", name);
    }

    char cmd[4096];
    cmd[0] = '\0';
    append_quoted(cmd, sizeof(cmd), target);
    for (int i = start_arg; i < argc; i++)
        append_quoted(cmd, sizeof(cmd), argv[i]);

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    cb_memset(&si, 0, sizeof(si));
    cb_memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);

    if (!CreateProcessA(found ? target : NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)) {
        cb_fail(capy_msg(MSG_MCP_MISSING));
        return 127;
    }

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exit_code = 0;
    GetExitCodeProcess(pi.hProcess, &exit_code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)exit_code;
}

#endif /* CAPY_OS_WINDOWS */
