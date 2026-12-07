/* ipc.c -- control socket protocol matching src/daemon/ipc.s.
 *
 * Line-oriented uppercase verbs: PING, STATUS, PS, STAT, READY, STOP.
 * Replies are always English key=value lines.
 */

#include "capy.h"

static const char *const state_names[6] = {
    "idle", "starting", "running", "stopping", "stopped", "failed"
};

static void ipc_send(capy_sock_t fd, const char *s)
{
    cb_sock_write_all(fd, s, cb_strlen(s));
}

static void ipc_kv(capy_sock_t fd, const char *key, uint64_t v)
{
    char num[32];
    cb_utoa(v, num);
    ipc_send(fd, key);
    ipc_send(fd, "=");
    ipc_send(fd, num);
    ipc_send(fd, "\n");
}

static void ipc_kvs(capy_sock_t fd, const char *key, const char *val)
{
    ipc_send(fd, key);
    ipc_send(fd, "=");
    ipc_send(fd, val);
    ipc_send(fd, "\n");
}

static void ipc_state(capy_sock_t fd)
{
    uint32_t st = capy_vm_state;
    if (st > VM_STATE_FAILED)
        st = VM_STATE_FAILED;
    ipc_kvs(fd, "state", state_names[st]);
}

void capy_ipc_dispatch(capy_sock_t fd, const char *cmd)
{
    if (cb_streq(cmd, "PING")) {
        ipc_send(fd, "pong\n");
        return;
    }

    if (cb_streq(cmd, "STOP")) {
        capy_stop = 1;
        ipc_send(fd, "ok\n");
        return;
    }

    if (cb_streq(cmd, "READY")) {
        uint32_t st = capy_vm_state;
        if (st == VM_STATE_FAILED) {
            ipc_send(fd, "failed\n");
        } else if (st == VM_STATE_RUNNING || (st == VM_STATE_IDLE && capy_no_vm)) {
            ipc_send(fd, "ok\n");
        } else {
            ipc_send(fd, "starting\n");
        }
        return;
    }

    if (cb_streq(cmd, "STATUS")) {
        ipc_state(fd);
        ipc_kv(fd, "pid", (uint64_t)capy_getpid());
        ipc_kv(fd, "cpus", capy_cpu_count);
        ipc_kv(fd, "mem", capy_mem_mb);
        ipc_kv(fd, "active", (uint64_t)capy_proxy_active());
        ipc_kv(fd, "rx", capy_proxy_totals(0));
        ipc_kv(fd, "tx", capy_proxy_totals(1));
        return;
    }

    if (cb_streq(cmd, "PS")) {
        ipc_send(fd, "name=capybara\n");
        ipc_state(fd);
        ipc_kv(fd, "cpus", capy_cpu_count);
        ipc_kv(fd, "mem", capy_mem_mb);
        return;
    }

    if (cb_streq(cmd, "STAT")) {
        capy_mem_stats();
        uint64_t up = capy_uptime();
        ipc_state(fd);
        ipc_kv(fd, "pid", (uint64_t)capy_getpid());
        ipc_kv(fd, "uptime_s", up);
        ipc_kv(fd, "cpus", capy_cpu_count);
        ipc_kv(fd, "mem", capy_mem_mb);
        ipc_kv(fd, "rss_kb", capy_rss >> 10);
        ipc_kv(fd, "rss_peak_kb", capy_rss_peak >> 10);
        ipc_kv(fd, "slots", CAPY_POOL_CONNS);
        ipc_kv(fd, "active", (uint64_t)capy_proxy_active());
        ipc_kv(fd, "rx", capy_proxy_totals(0));
        ipc_kv(fd, "tx", capy_proxy_totals(1));
        ipc_kvs(fd, "platform", capy_platform_name());
        ipc_kvs(fd, "backend", capy_vm_backend_name());
        ipc_kvs(fd, "kernel", capy_kernel_path);
        ipc_kvs(fd, "initrd", capy_initrd_path);
        return;
    }

    ipc_send(fd, "error unknown command\n");
}

void capy_ipc_on_accept(void)
{
    for (;;) {
        capy_sock_t fd = accept(capy_fd_control, NULL, NULL);
        if (fd == CAPY_INVALID_SOCK)
            return;

        capy_sock_nonblock(fd);

        char buf[CAPY_CMD_MAX];
        int n = -1;
        for (int tries = 0; tries < 50; tries++) {
            n = capy_sock_read(fd, buf, CAPY_CMD_MAX - 1);
            if (n > 0)
                break;
            if (n == 0)
                break;
            if (!capy_sock_wouldblock())
                break;
            capy_sleep_us(1000);
        }

        if (n > 0) {
            buf[n] = '\0';
            for (int i = 0; i < n; i++) {
                if (buf[i] == '\n' || buf[i] == '\r') {
                    buf[i] = '\0';
                    break;
                }
            }
            capy_ipc_dispatch(fd, buf);
        }

        capy_sock_close(fd);
    }
}
