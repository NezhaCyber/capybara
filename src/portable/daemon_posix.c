/* daemon_posix.c -- POSIX daemon lifecycle, signals, PID file, and AF_UNIX
 * sockets for Linux and Termux (Android).
 */

#include "capy.h"

#ifdef CAPY_OS_POSIX

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

volatile int capy_stop = 0;

void capy_net_init(void)
{
    /* nothing needed on POSIX */
}

int capy_sock_nonblock(capy_sock_t s)
{
    int fl = fcntl(s, F_GETFL, 0);
    if (fl < 0)
        fl = 0;
    return fcntl(s, F_SETFL, fl | O_NONBLOCK);
}

int capy_sock_nosigpipe(capy_sock_t s)
{
    (void)s;
    /* SIGPIPE is ignored process-wide on Linux/Termux; MSG_NOSIGNAL also used on send. */
    return 0;
}

int capy_sock_read(capy_sock_t s, void *buf, size_t len)
{
    return (int)read(s, buf, len);
}

int capy_sock_write(capy_sock_t s, const void *buf, size_t len)
{
#ifdef MSG_NOSIGNAL
    return (int)send(s, buf, len, MSG_NOSIGNAL);
#else
    return (int)write(s, buf, len);
#endif
}

void capy_sock_close(capy_sock_t s)
{
    if (s >= 0)
        close(s);
}

void capy_sock_shutdown_wr(capy_sock_t s)
{
    if (s >= 0)
        shutdown(s, SHUT_WR);
}

int capy_sock_wouldblock(void)
{
    return (errno == EAGAIN || errno == EWOULDBLOCK) ? 1 : 0;
}

int capy_sock_eintr(void)
{
    return errno == EINTR ? 1 : 0;
}

int capy_sock_pair(capy_sock_t sv[2])
{
    return socketpair(AF_UNIX, SOCK_STREAM, 0, sv);
}

int capy_pid_read(void)
{
    int fd = open(capy_pid_file, O_RDONLY);
    if (fd < 0)
        return 0;
    char buf[32];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0)
        return 0;
    buf[n] = '\0';
    return (int)cb_atou(buf);
}

int capy_pid_check(void)
{
    int pid = capy_pid_read();
    if (pid <= 0)
        return 0;
    if (kill((pid_t)pid, 0) == 0 || errno == EPERM)
        return 1;
    unlink(capy_pid_file);
    return 0;
}

int capy_pid_write(void)
{
    int fd = open(capy_pid_file, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0)
        return -1;
    char buf[32];
    size_t len = cb_utoa((uint64_t)getpid(), buf);
    buf[len++] = '\n';
    cb_write_all(fd, buf, len);
    close(fd);
    return 0;
}

void capy_pid_remove(void)
{
    unlink(capy_pid_file);
}

static void on_term_signal(int sig)
{
    (void)sig;
    capy_stop = 1;
    if (capy_ev_fd >= 0)
        capy_ev_wake(capy_ev_fd);
}

void capy_signals_install(void)
{
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_term_signal);
    signal(SIGHUP,  on_term_signal);
    signal(SIGINT,  on_term_signal);
}

static int fill_un_addr(const char *path, struct sockaddr_un *sa, socklen_t *len_out)
{
    size_t n = cb_strlen(path);
    if (n >= sizeof(sa->sun_path))
        return -1;
    cb_memset(sa, 0, sizeof(*sa));
    sa->sun_family = AF_UNIX;
    cb_memcpy(sa->sun_path, path, n + 1);
    *len_out = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + 1);
    return 0;
}

capy_sock_t capy_listen_unix(const char *path)
{
    unlink(path);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0)
        return CAPY_INVALID_SOCK;

    struct sockaddr_un sa;
    socklen_t salen = 0;
    if (fill_un_addr(path, &sa, &salen) != 0) {
        cb_note("socket path too long for sun_path");
        close(fd);
        return CAPY_INVALID_SOCK;
    }

    if (bind(fd, (struct sockaddr *)&sa, salen) < 0) {
        close(fd);
        return CAPY_INVALID_SOCK;
    }

    if (listen(fd, 16) < 0) {
        close(fd);
        return CAPY_INVALID_SOCK;
    }

    capy_sock_nonblock(fd);
    return fd;
}

capy_sock_t capy_connect_unix(const char *path)
{
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0)
        return CAPY_INVALID_SOCK;

    struct sockaddr_un sa;
    socklen_t salen = 0;
    if (fill_un_addr(path, &sa, &salen) != 0) {
        close(fd);
        return CAPY_INVALID_SOCK;
    }

    if (connect(fd, (struct sockaddr *)&sa, salen) != 0) {
        close(fd);
        return CAPY_INVALID_SOCK;
    }
    return fd;
}

int capy_spawn_daemon(void)
{
    char exe[CAPY_HOME_MAX];
    if (capy_get_exe_path(exe, sizeof(exe)) != 0)
        cb_strlcpy(exe, "capybara", sizeof(exe));

    pid_t pid = fork();
    if (pid < 0)
        cb_die("fork failed");
    if (pid > 0)
        return (int)pid;

    setsid();

    int devnull = open("/dev/null", O_RDONLY);
    if (devnull >= 0) {
        dup2(devnull, STDIN_FILENO);
        close(devnull);
    }

    int logfd = open(capy_log_file, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (logfd >= 0) {
        dup2(logfd, STDOUT_FILENO);
        dup2(logfd, STDERR_FILENO);
        close(logfd);
    }

    char *argv[16];
    int argc = 0;
    argv[argc++] = exe;
    argv[argc++] = "__daemon";
    argv[argc++] = "--kernel";
    argv[argc++] = capy_kernel_path;
    argv[argc++] = "--initrd";
    argv[argc++] = capy_initrd_path;
    argv[argc++] = "--cpus";
    argv[argc++] = capy_cpu_str;
    argv[argc++] = "--memory";
    argv[argc++] = capy_mem_str;
    if (capy_backend != BACKEND_AUTO) {
        argv[argc++] = "--backend";
        argv[argc++] = (char *)capy_vm_backend_name();
    }
    if (capy_no_vm)
        argv[argc++] = "--no-vm";
    argv[argc] = NULL;

    execv(exe, argv);
    execvp(exe, argv);
    _exit(1);
}

int capy_exec_sibling(const char *name, int argc, char **argv, int start_arg)
{
    char *child_argv[ARGS_MAX];
    int n = 1;
    for (int i = start_arg; i < argc && n < ARGS_MAX - 1; i++)
        child_argv[n++] = argv[i];
    child_argv[n] = NULL;

    char path[CAPY_HOME_MAX];
    if (capy_get_exe_path(path, sizeof(path)) == 0) {
        char *slash = strrchr(path, '/');
        if (slash) {
            size_t dirlen = (size_t)(slash - path) + 1;
            if (dirlen + cb_strlen(name) + 1 < sizeof(path)) {
                cb_strlcpy(path + dirlen, name, sizeof(path) - dirlen);
                if (access(path, X_OK) == 0) {
                    child_argv[0] = path;
                    execv(path, child_argv);
                }
            }
        }
    }

    child_argv[0] = (char *)name;
    execvp(name, child_argv);

    cb_fail(capy_msg(MSG_MCP_MISSING));
    return 127;
}

#endif /* CAPY_OS_POSIX */
