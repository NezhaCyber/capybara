/* run.c -- daemon main event loop and startup/shutdown sequence.
 *
 * Mirrors src/daemon/run.s.
 */

#include "capy.h"

#ifdef CAPY_OS_WINDOWS
#  define CB_UNLINK(p) DeleteFileA(p)
#else
#  include <unistd.h>
#  define CB_UNLINK(p) unlink(p)
#endif

uint32_t          capy_cpu_count = DEFAULT_CPUS;
uint32_t          capy_mem_mb    = DEFAULT_MEM_MB;
volatile uint32_t capy_vm_state  = VM_STATE_IDLE;
uint32_t          capy_vm_error  = 0;
uint32_t          capy_no_vm     = 0;
uint32_t          capy_backend   = BACKEND_AUTO;

char capy_kernel_path[CAPY_HOME_MAX];
char capy_initrd_path[CAPY_HOME_MAX];
char capy_disk_path[CAPY_HOME_MAX];
char capy_cpu_str[24];
char capy_mem_str[24];
char capy_pretty_buf[CAPY_BUF_BYTES];

static struct capy_event capy_evbuf[CAPY_EV_BATCH];

int capy_daemon_run(void)
{
    capy_signals_install();
    capy_mark_started();

    capy_sock_t ctl_fd = capy_listen_unix(capy_control_sock);
    if (ctl_fd == CAPY_INVALID_SOCK) {
        cb_fatal("cannot create listening sockets");
        return 1;
    }

    capy_sock_t dkr_fd = capy_listen_unix(capy_docker_sock);
    if (dkr_fd == CAPY_INVALID_SOCK) {
        capy_sock_close(ctl_fd);
        cb_fatal("cannot create listening sockets");
        return 1;
    }

    int ev = capy_ev_create();
    if (ev < 0) {
        capy_sock_close(dkr_fd);
        capy_sock_close(ctl_fd);
        cb_fatal("cannot create event loop");
        return 1;
    }

    capy_proxy_init(ev, ctl_fd, dkr_fd);

    if (capy_no_vm) {
        cb_note("VM start skipped (--no-vm)");
    } else {
        capy_vm_start();
    }

    cb_note("daemon up");

    while (!capy_stop) {
        int n = capy_ev_wait(ev, capy_evbuf, CAPY_EV_BATCH, 200);
        if (n < 0) {
            if (capy_sock_eintr())
                continue;
            break;
        }
        for (int i = 0; i < n; i++) {
            capy_proxy_dispatch(capy_evbuf[i].udata,
                                capy_evbuf[i].filter,
                                capy_evbuf[i].fflags,
                                capy_evbuf[i].data);
        }
        capy_proxy_tick();
    }

    /* Unlink sockets first so concurrent status checks immediately see not running. */
    CB_UNLINK(capy_control_sock);
    CB_UNLINK(capy_docker_sock);
    capy_sock_close(ctl_fd);
    capy_sock_close(dkr_fd);
    capy_ev_destroy(ev);

    capy_vm_stop();
    capy_pid_remove();

    cb_note("stopped");
    return 0;
}
