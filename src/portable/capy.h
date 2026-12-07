/* capy.h -- portable host interface for Linux, Termux (Android), and Windows.
 *
 * Mirrors the exact constants, static buffer geometry, connection state machine,
 * control protocol, and bilingual CLI surface of the macOS AArch64 assembly host.
 */

#ifndef CAPY_PORTABLE_H
#define CAPY_PORTABLE_H

#include <stddef.h>
#include <stdint.h>

#ifndef CAPY_VERSION
#define CAPY_VERSION "0.2.3"
#endif

/* Platform classification */
#define PLAT_MACOS    1
#define PLAT_LINUX    2
#define PLAT_WINDOWS  3
#define PLAT_TERMUX   4

#if defined(_WIN32) || defined(_WIN64)
#  define CAPY_OS_WINDOWS 1
#  define CAPY_PLATFORM   PLAT_WINDOWS
#elif defined(__ANDROID__) || defined(CAPY_TERMUX)
#  define CAPY_OS_POSIX   1
#  define CAPY_OS_TERMUX  1
#  define CAPY_PLATFORM   PLAT_TERMUX
#else
#  define CAPY_OS_POSIX   1
#  define CAPY_OS_LINUX   1
#  define CAPY_PLATFORM   PLAT_LINUX
#endif

#ifdef CAPY_OS_WINDOWS
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <winsock2.h>
#  include <ws2tcpip.h>
#  if defined(__has_include)
#    if __has_include(<afunix.h>)
#      include <afunix.h>
#    endif
#  endif
#  ifndef UNIX_PATH_MAX
#    define UNIX_PATH_MAX 108
     typedef struct sockaddr_un {
         ADDRESS_FAMILY sun_family;
         char sun_path[UNIX_PATH_MAX];
     } SOCKADDR_UN, *PSOCKADDR_UN;
#  endif
#  include <windows.h>
   typedef SOCKET capy_sock_t;
#  define CAPY_INVALID_SOCK INVALID_SOCKET
#else
#  include <sys/types.h>
#  include <sys/socket.h>
#  include <unistd.h>
#  include <errno.h>
   typedef int capy_sock_t;
#  define CAPY_INVALID_SOCK (-1)
#endif

/* Constants matching src/common/capy.inc */
#define CAPY_HOME_MAX       1024
#define CAPY_VSOCK_PORT     2375
#define CAPY_VSOCK_PORT_ALT 1024
#define CAPY_RING_BYTES     32768u
#define CAPY_RING_MASK      32767u
#define CAPY_POOL_CONNS     16
#define CAPY_BUF_BYTES      4096
#define CAPY_CMD_MAX        64
#define DEFAULT_CPUS        4
#define DEFAULT_MEM_MB      4096
#define ARGS_MAX            32
#define BENCH_BYTES         16777216u
#define BENCH_CHUNK         1024u

/* VM lifecycle states (match VM_STATE_* in capy.inc) */
#define VM_STATE_IDLE       0
#define VM_STATE_STARTING   1
#define VM_STATE_RUNNING    2
#define VM_STATE_STOPPING   3
#define VM_STATE_STOPPED    4
#define VM_STATE_FAILED     5

/* Backend selection */
#define BACKEND_AUTO        0
#define BACKEND_QEMU        1
#define BACKEND_NATIVE      2
#define BACKEND_WSL         3

/* i18n message IDs (match src/common/i18n.inc) */
enum {
    MSG_HELP = 0,
    MSG_DOWN,
    MSG_UP,
    MSG_SLOW,
    MSG_STARTED,
    MSG_STOPPED,
    MSG_STOPPING,
    MSG_NOKERNEL,
    MSG_KERNEL_HINT,
    MSG_UNKNOWN,
    MSG_TRY_HELP,
    MSG_NO_INITRD,
    MSG_NEXT,
    MSG_GUEST_FAILED,
    MSG_CONTEXT,
    MSG_GUEST_BOOTING,
    MSG_LOG_LINE,
    MSG_MCP_MISSING,
    MSG_COUNT
};

#define LANG_EN 0
#define LANG_ZH 1

/* Event loop filter & flag abstractions (mirror kqueue semantics) */
#define CAPY_EV_READ        (-1)
#define CAPY_EV_WRITE       (-2)
#define CAPY_EV_USER        (-10)

#define CAPY_EV_ADD         0x0001u
#define CAPY_EV_CLEAR       0x0020u

#define CAPY_EV_BATCH       64

struct capy_event {
    uint64_t udata;
    int16_t  filter;
    uint16_t flags;
    uint32_t fflags;
    int64_t  data;
};

/* Event routing kinds (match KD_* in src/net/proxy.s) */
#define KD_CONTROL  1u
#define KD_DOCKER   2u
#define KD_USER     3u
#define KD_C_RX     4u
#define KD_V_RX     5u
#define KD_C_TX     6u
#define KD_V_TX     7u

/* Connection state machine (match src/net/proxy.s) */
#define CS_FREE       0u
#define CS_CONNECTING 1u
#define CS_ACTIVE     2u
#define CS_DEAD       3u

#define F_C_EOF       0x0001u
#define F_V_EOF       0x0002u
#define F_C_RD_OFF    0x0004u
#define F_V_RD_OFF    0x0008u
#define F_C_WR_ON     0x0010u
#define F_V_WR_ON     0x0020u
#define F_C_SHUT      0x0040u
#define F_V_SHUT      0x0080u

struct capy_conn {
    capy_sock_t client_fd;
    capy_sock_t vsock_fd;
    uint32_t    state;
    uint32_t    flags;
    uint64_t    bytes_a;
    uint64_t    bytes_b;
    uint32_t    gen;
    uint32_t    retries;
    uint64_t    next_retry_ms;
};

/* Ring buffer layout MUST match tests/unit.c and src/net/ringbuf.s */
struct ring {
    unsigned char *buf;
    uint32_t cap;
    uint32_t mask;
    uint32_t head;
    uint32_t tail;
};

/* --- mem.c (exact symbols tested by tests/unit.c) --- */
void    *cb_memset(void *dst, int byte, size_t n);
void    *cb_memcpy(void *dst, const void *src, size_t n);
size_t   cb_strlen(const char *s);
int      cb_strcmp(const char *a, const char *b);
int      cb_streq(const char *a, const char *b);
int      cb_strncmp_n(const char *a, const char *b, size_t n);
size_t   cb_strlcpy(char *dst, const char *src, size_t cap);
size_t   cb_utoa(uint64_t v, char *buf);
uint64_t cb_atou(const char *s);

/* --- ringbuf.c (exact symbols tested by tests/unit.c) --- */
void     cb_ring_init(struct ring *r, void *buf, uint32_t cap);
uint32_t cb_ring_readable(struct ring *r);
uint32_t cb_ring_writable(struct ring *r);
void    *cb_ring_tail_span(struct ring *r, uint32_t *len);
void    *cb_ring_head_span(struct ring *r, uint32_t *len);
void     cb_ring_advance_tail(struct ring *r, uint32_t n);
void     cb_ring_advance_head(struct ring *r, uint32_t n);
uint32_t cb_ring_put(struct ring *r, const void *src, uint32_t n);
uint32_t cb_ring_get(struct ring *r, void *dst, uint32_t n);
void     cb_ring_reset(struct ring *r);

/* --- log.c --- */
void cb_console_init(void);
int  cb_write_all(int fd, const void *buf, size_t len);
int  cb_sock_write_all(capy_sock_t s, const void *buf, size_t len);
int  cb_puts(int fd, const char *s);
void cb_out(const char *s);
void cb_out_n(const char *s, size_t len);
void cb_puts_err(const char *s);
void cb_line(const char *s);
void cb_log_errno(const char *what, const char *path, int err);
void cb_note(const char *msg);
void cb_note2(const char *a, const char *b);
void cb_warn(const char *msg);
void cb_fatal(const char *msg);
void cb_debug(const char *msg);
void cb_die(const char *msg);
void cb_title_out(const char *verb);
void cb_title_err(const char *verb);
void cb_ok(const char *msg);
void cb_ok2(const char *msg, const char *tail);
void cb_info(const char *msg);
void cb_info2(const char *msg, const char *tail);
void cb_info_err(const char *msg);
void cb_info2_err(const char *msg, const char *tail);
void cb_fail(const char *msg);
void cb_fail2(const char *msg, const char *tail);
void cb_fail_out(const char *msg);

/* --- i18n.c --- */
extern int capy_lang;
void        capy_lang_init(void);
const char *capy_msg(int id);
void        capy_help(int fd);

/* --- paths.c --- */
extern char capy_dir[CAPY_HOME_MAX];
extern char capy_user_home[CAPY_HOME_MAX];
extern char capy_docker_sock[CAPY_HOME_MAX];
extern char capy_control_sock[CAPY_HOME_MAX];
extern char capy_pid_file[CAPY_HOME_MAX];
extern char capy_log_file[CAPY_HOME_MAX];
extern char capy_tmp_dir[CAPY_HOME_MAX];

void        capy_paths_init(void);
void        capy_join_dir(char *dst, const char *suffix);
int         capy_is_termux(void);
const char *capy_platform_name(void);

/* --- proc.c --- */
extern uint64_t capy_rss;
extern uint64_t capy_rss_peak;
int      capy_mem_stats(void);
void     capy_mark_started(void);
uint64_t capy_uptime(void);
uint64_t capy_monotonic_us(void);
uint64_t capy_monotonic_ms(void);
void     capy_sleep_ms(uint32_t ms);
void     capy_sleep_us(uint32_t us);
int      capy_getpid(void);
int      capy_get_exe_path(char *buf, size_t cap);

/* --- socket helpers --- */
void capy_net_init(void);
int  capy_sock_nonblock(capy_sock_t s);
int  capy_sock_nosigpipe(capy_sock_t s);
int  capy_sock_read(capy_sock_t s, void *buf, size_t len);
int  capy_sock_write(capy_sock_t s, const void *buf, size_t len);
void capy_sock_close(capy_sock_t s);
void capy_sock_shutdown_wr(capy_sock_t s);
int  capy_sock_wouldblock(void);
int  capy_sock_eintr(void);
int  capy_sock_pair(capy_sock_t sv[2]);

/* --- event loop (event_epoll.c / event_win.c) --- */
int  capy_ev_create(void);
void capy_ev_destroy(int ev);
int  capy_ev_arm(int ev, capy_sock_t fd, int16_t filter, uint16_t flags, uint64_t udata);
int  capy_ev_disarm(int ev, capy_sock_t fd, int16_t filter);
int  capy_ev_arm_user(int ev);
int  capy_ev_wake(int ev);
int  capy_ev_wait(int ev, struct capy_event *evs, int max, int timeout_ms);

/* --- daemon (daemon_posix.c / daemon_win.c) --- */
extern volatile int capy_stop;
int         capy_pid_read(void);
int         capy_pid_check(void);
int         capy_pid_write(void);
void        capy_pid_remove(void);
void        capy_signals_install(void);
capy_sock_t capy_listen_unix(const char *path);
capy_sock_t capy_connect_unix(const char *path);
int         capy_spawn_daemon(void);
int         capy_exec_sibling(const char *name, int argc, char **argv, int start_arg);

/* --- daemon config & run (run.c) --- */
extern uint32_t capy_cpu_count;
extern uint32_t capy_mem_mb;
extern volatile uint32_t capy_vm_state;
extern uint32_t capy_vm_error;
extern uint32_t capy_no_vm;
extern uint32_t capy_backend;
extern char     capy_kernel_path[CAPY_HOME_MAX];
extern char     capy_initrd_path[CAPY_HOME_MAX];
extern char     capy_disk_path[CAPY_HOME_MAX];
extern char     capy_cpu_str[24];
extern char     capy_mem_str[24];
extern char     capy_pretty_buf[CAPY_BUF_BYTES];

int capy_daemon_run(void);

/* --- proxy.c --- */
extern int         capy_ev_fd;
extern capy_sock_t capy_fd_control;
extern capy_sock_t capy_fd_docker;

void              capy_proxy_init(int ev, capy_sock_t control_fd, capy_sock_t docker_fd);
struct capy_conn *capy_conn_at(int idx);
struct ring      *capy_ring_at(int idx, int dir);
void              capy_ring_setup_slot0(void);
int               capy_proxy_alloc(void);
void              capy_proxy_activate(int idx);
void              capy_proxy_close(struct capy_conn *c);
void              capy_pump_dir(int idx, int dir);
int               capy_proxy_dispatch(uint64_t udata, int16_t filter, uint32_t fflags, int64_t data);
void              capy_proxy_on_wake(void);
void              capy_proxy_tick(void);
uint64_t          capy_proxy_totals(int which);
int               capy_proxy_active(void);

/* --- ipc.c --- */
void capy_ipc_on_accept(void);
void capy_ipc_dispatch(capy_sock_t fd, const char *cmd);

/* --- vmm (vmm_posix.c / vmm_win.c) --- */
int         capy_vm_start(void);
void        capy_vm_stop(void);
void        capy_vm_connect_guest(int slot);
void        capy_vm_poll(void);
int         capy_vm_needs_kernel(void);
const char *capy_vm_backend_name(void);

/* --- client.c --- */
int  capy_ctl_probe(void);
int  capy_ctl(const char *verb);
int  capy_ctl_capture(const char *verb, char *buf, size_t cap);
int  capy_wait_ready(int tries);
void capy_pretty(const char *buf, size_t len);

/* --- selftest.c --- */
int capy_selftest(void);
int capy_bench(void);

/* --- doctor.c --- */
int capy_doctor(void);
int capy_context_setup(void);

/* --- fetch.c --- */
int capy_fetch_guest(void);

#endif /* CAPY_PORTABLE_H */
