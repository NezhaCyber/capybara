/* proxy.c -- zero-allocation byte-stream proxy data plane.
 *
 * Mirrors src/net/proxy.s: 16 fixed slots, two 32 KiB static .bss rings per
 * connection (1 MiB total), generation-tagged events, backpressure via read
 * disarming, write events only armed after EAGAIN/WSAEWOULDBLOCK, half-close
 * propagation, and engine-ready retry while the guest boots.
 */

#include "capy.h"

#include <stdio.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  define CB_ACCESS _access
#  define CB_R_OK 4
#else
#  include <unistd.h>
#  define CB_ACCESS access
#  define CB_R_OK R_OK
#endif

int         capy_ev_fd      = -1;
capy_sock_t capy_fd_control = CAPY_INVALID_SOCK;
capy_sock_t capy_fd_docker  = CAPY_INVALID_SOCK;

static struct capy_conn capy_conn[CAPY_POOL_CONNS];
static struct ring      capy_ring_a[CAPY_POOL_CONNS];
static struct ring      capy_ring_b[CAPY_POOL_CONNS];
static unsigned char    capy_ring_pool[2 * CAPY_POOL_CONNS * CAPY_RING_BYTES];

static uint64_t total_tx = 0; /* client -> guest */
static uint64_t total_rx = 0; /* guest  -> client */

static uint64_t make_tag(uint32_t kind, uint32_t gen, int slot)
{
    return (((uint64_t)kind) << 32) |
           (((uint64_t)(gen & 0xffffu)) << 16) |
           ((uint64_t)(slot & 0xffff));
}

struct capy_conn *capy_conn_at(int idx)
{
    return &capy_conn[idx];
}

struct ring *capy_ring_at(int idx, int dir)
{
    return dir == 0 ? &capy_ring_a[idx] : &capy_ring_b[idx];
}

void capy_ring_setup_slot0(void)
{
    cb_ring_init(&capy_ring_a[0], capy_ring_pool, CAPY_RING_BYTES);
    cb_ring_init(&capy_ring_b[0],
                 capy_ring_pool + (size_t)CAPY_POOL_CONNS * CAPY_RING_BYTES,
                 CAPY_RING_BYTES);
    capy_conn[0].client_fd = CAPY_INVALID_SOCK;
    capy_conn[0].vsock_fd  = CAPY_INVALID_SOCK;
    capy_conn[0].state     = CS_FREE;
    capy_conn[0].flags     = 0;
    capy_conn[0].bytes_a   = 0;
    capy_conn[0].bytes_b   = 0;
    capy_conn[0].gen       = 0;
    capy_conn[0].retries   = 0;
    capy_conn[0].next_retry_ms = 0;
    total_tx = 0;
    total_rx = 0;
}

void capy_proxy_init(int ev, capy_sock_t control_fd, capy_sock_t docker_fd)
{
    capy_ev_fd = ev;
    capy_fd_control = control_fd;
    capy_fd_docker = docker_fd;
    total_tx = 0;
    total_rx = 0;

    for (int i = 0; i < CAPY_POOL_CONNS; i++) {
        cb_ring_init(&capy_ring_a[i],
                     capy_ring_pool + (size_t)i * CAPY_RING_BYTES,
                     CAPY_RING_BYTES);
        cb_ring_init(&capy_ring_b[i],
                     capy_ring_pool + (size_t)(CAPY_POOL_CONNS + i) * CAPY_RING_BYTES,
                     CAPY_RING_BYTES);
        capy_conn[i].client_fd = CAPY_INVALID_SOCK;
        capy_conn[i].vsock_fd  = CAPY_INVALID_SOCK;
        capy_conn[i].state     = CS_FREE;
        capy_conn[i].flags     = 0;
        capy_conn[i].bytes_a   = 0;
        capy_conn[i].bytes_b   = 0;
        capy_conn[i].gen       = 0;
        capy_conn[i].retries   = 0;
        capy_conn[i].next_retry_ms = 0;
    }

    capy_ev_arm_user(ev);
    capy_ev_arm(ev, control_fd, CAPY_EV_READ, CAPY_EV_ADD, ((uint64_t)KD_CONTROL) << 32);
    capy_ev_arm(ev, docker_fd,  CAPY_EV_READ, CAPY_EV_ADD, ((uint64_t)KD_DOCKER)  << 32);
}

int capy_proxy_alloc(void)
{
    for (int i = 0; i < CAPY_POOL_CONNS; i++) {
        if (capy_conn[i].state == CS_FREE) {
            capy_conn[i].gen++;
            cb_ring_reset(&capy_ring_a[i]);
            cb_ring_reset(&capy_ring_b[i]);
            return i;
        }
    }
    return -1;
}

static capy_sock_t conn_fd(struct capy_conn *c, int side)
{
    return side == 0 ? c->client_fd : c->vsock_fd;
}

static void park_read(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    uint32_t bit = (dir == 0) ? F_C_RD_OFF : F_V_RD_OFF;
    c->flags |= bit;
    capy_sock_t fd = conn_fd(c, dir);
    if (fd != CAPY_INVALID_SOCK && capy_ev_fd >= 0)
        capy_ev_disarm(capy_ev_fd, fd, CAPY_EV_READ);
}

static void read_on(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    if (c->state != CS_ACTIVE)
        return;
    uint32_t bit = (dir == 0) ? F_C_RD_OFF : F_V_RD_OFF;
    if ((c->flags & bit) == 0)
        return;
    c->flags &= ~bit;
    capy_sock_t fd = conn_fd(c, dir);
    if (fd == CAPY_INVALID_SOCK || capy_ev_fd < 0)
        return;
    uint32_t kind = (dir == 0) ? KD_C_RX : KD_V_RX;
    capy_ev_arm(capy_ev_fd, fd, CAPY_EV_READ, CAPY_EV_ADD, make_tag(kind, c->gen, idx));
}

static void write_on(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    if (c->state != CS_ACTIVE)
        return;
    uint32_t bit = (dir == 0) ? F_C_WR_ON : F_V_WR_ON;
    if ((c->flags & bit) != 0)
        return;
    c->flags |= bit;
    capy_sock_t fd = conn_fd(c, dir ^ 1);
    if (fd == CAPY_INVALID_SOCK || capy_ev_fd < 0)
        return;
    uint32_t kind = (dir == 0) ? KD_V_TX : KD_C_TX;
    capy_ev_arm(capy_ev_fd, fd, CAPY_EV_WRITE, CAPY_EV_ADD | CAPY_EV_CLEAR,
                make_tag(kind, c->gen, idx));
}

static void write_off(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    if (c->state != CS_ACTIVE)
        return;
    uint32_t bit = (dir == 0) ? F_C_WR_ON : F_V_WR_ON;
    if ((c->flags & bit) == 0)
        return;
    c->flags &= ~bit;
    capy_sock_t fd = conn_fd(c, dir ^ 1);
    if (fd == CAPY_INVALID_SOCK || capy_ev_fd < 0)
        return;
    capy_ev_disarm(capy_ev_fd, fd, CAPY_EV_WRITE);
}

void capy_proxy_close(struct capy_conn *c)
{
    if (c->state == CS_DEAD || c->state == CS_FREE)
        return;
    c->state = CS_DEAD;

    if (c->client_fd != CAPY_INVALID_SOCK) {
        if (capy_ev_fd >= 0) {
            capy_ev_disarm(capy_ev_fd, c->client_fd, CAPY_EV_READ);
            capy_ev_disarm(capy_ev_fd, c->client_fd, CAPY_EV_WRITE);
        }
        capy_sock_close(c->client_fd);
    }
    if (c->vsock_fd != CAPY_INVALID_SOCK) {
        if (capy_ev_fd >= 0) {
            capy_ev_disarm(capy_ev_fd, c->vsock_fd, CAPY_EV_READ);
            capy_ev_disarm(capy_ev_fd, c->vsock_fd, CAPY_EV_WRITE);
        }
        capy_sock_close(c->vsock_fd);
    }

    c->client_fd = CAPY_INVALID_SOCK;
    c->vsock_fd  = CAPY_INVALID_SOCK;
    c->state     = CS_FREE;
    c->flags     = 0;
    c->retries   = 0;
    c->next_retry_ms = 0;
    c->bytes_a   = 0;
    c->bytes_b   = 0;
}

static void capy_reap(int idx)
{
    struct capy_conn *c = &capy_conn[idx];
    if (c->state != CS_ACTIVE)
        return;

    if ((c->flags & (F_C_EOF | F_V_EOF)) == (F_C_EOF | F_V_EOF) &&
        cb_ring_readable(&capy_ring_a[idx]) == 0 &&
        cb_ring_readable(&capy_ring_b[idx]) == 0) {
        capy_proxy_close(c);
    }
}

static void capy_fill(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    struct ring *r = capy_ring_at(idx, dir);
    capy_sock_t src = conn_fd(c, dir);
    if (src == CAPY_INVALID_SOCK)
        return;

    for (int rounds = 0; rounds < 4; rounds++) {
        uint32_t span = 0;
        void *dst = cb_ring_tail_span(r, &span);
        if (!dst || span == 0) {
            park_read(idx, dir);
            return;
        }
        int n = capy_sock_read(src, dst, span);
        if (n > 0) {
            cb_ring_advance_tail(r, (uint32_t)n);
            if ((uint32_t)n < span)
                return;
            continue;
        }
        if (n == 0) {
            c->flags |= (dir == 0) ? F_C_EOF : F_V_EOF;
            if (capy_ev_fd >= 0)
                capy_ev_disarm(capy_ev_fd, src, CAPY_EV_READ);
            return;
        }
        if (capy_sock_wouldblock())
            return;
        if (capy_sock_eintr()) {
            rounds--;
            continue;
        }
        park_read(idx, dir);
        capy_proxy_close(c);
        return;
    }
}

static void capy_flush(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    struct ring *r = capy_ring_at(idx, dir);
    capy_sock_t dst = conn_fd(c, dir ^ 1);
    if (dst == CAPY_INVALID_SOCK)
        return;

    for (;;) {
        uint32_t span = 0;
        void *src = cb_ring_head_span(r, &span);
        if (!src || span == 0) {
            write_off(idx, dir);
            read_on(idx, dir);
            uint32_t eof_bit  = (dir == 0) ? F_C_EOF  : F_V_EOF;
            uint32_t shut_bit = (dir == 0) ? F_C_SHUT : F_V_SHUT;
            if ((c->flags & eof_bit) && !(c->flags & shut_bit)) {
                c->flags |= shut_bit;
                capy_sock_shutdown_wr(dst);
            }
            return;
        }
        int n = capy_sock_write(dst, src, span);
        if (n > 0) {
            cb_ring_advance_head(r, (uint32_t)n);
            if (dir == 0) {
                c->bytes_a += (uint64_t)n;
                total_tx   += (uint64_t)n;
            } else {
                c->bytes_b += (uint64_t)n;
                total_rx   += (uint64_t)n;
            }
            continue;
        }
        if (capy_sock_wouldblock()) {
            write_on(idx, dir);
            return;
        }
        if (capy_sock_eintr())
            continue;
        capy_proxy_close(c);
        return;
    }
}

void capy_pump_dir(int idx, int dir)
{
    struct capy_conn *c = &capy_conn[idx];
    if (c->state == CS_ACTIVE) {
        capy_fill(idx, dir);
        capy_flush(idx, dir);
        capy_reap(idx);
    } else if (c->state == CS_CONNECTING) {
        capy_fill(idx, 0);
    } else {
        park_read(idx, dir);
    }
}

void capy_proxy_activate(int idx)
{
    struct capy_conn *c = &capy_conn[idx];
    c->state = CS_ACTIVE;
    if (capy_ev_fd >= 0 && c->vsock_fd != CAPY_INVALID_SOCK) {
        capy_ev_arm(capy_ev_fd, c->vsock_fd, CAPY_EV_READ, CAPY_EV_ADD,
                    make_tag(KD_V_RX, c->gen, idx));
    }
    capy_pump_dir(idx, 0);
    capy_pump_dir(idx, 1);
}

static void capy_proxy_accept_docker(void)
{
    for (;;) {
        capy_sock_t fd = accept(capy_fd_docker, NULL, NULL);
        if (fd == CAPY_INVALID_SOCK)
            return;

        int slot = capy_proxy_alloc();
        if (slot < 0) {
            capy_sock_close(fd);
            continue;
        }

        capy_sock_nonblock(fd);
        capy_sock_nosigpipe(fd);

        struct capy_conn *c = &capy_conn[slot];
        c->client_fd = fd;
        c->vsock_fd  = CAPY_INVALID_SOCK;
        c->state     = CS_CONNECTING;
        c->flags     = 0;
        c->retries   = 0;
        c->next_retry_ms = 0;
        c->bytes_a   = 0;
        c->bytes_b   = 0;

        capy_ev_arm(capy_ev_fd, fd, CAPY_EV_READ, CAPY_EV_ADD,
                    make_tag(KD_C_RX, c->gen, slot));

        capy_vm_connect_guest(slot);
    }
}

void capy_proxy_on_wake(void)
{
    for (int i = 0; i < CAPY_POOL_CONNS; i++) {
        struct capy_conn *c = &capy_conn[i];
        if (c->state == CS_CONNECTING && c->vsock_fd != CAPY_INVALID_SOCK) {
            capy_proxy_activate(i);
        }
    }
}

void capy_proxy_tick(void)
{
    uint64_t now = capy_monotonic_ms();
    for (int i = 0; i < CAPY_POOL_CONNS; i++) {
        struct capy_conn *c = &capy_conn[i];
        if (c->state == CS_CONNECTING && c->vsock_fd == CAPY_INVALID_SOCK &&
            c->next_retry_ms != 0 && now >= c->next_retry_ms) {
            c->next_retry_ms = 0;
            capy_vm_connect_guest(i);
        }
    }
    capy_vm_poll();
}

int capy_proxy_dispatch(uint64_t udata, int16_t filter, uint32_t fflags, int64_t data)
{
    (void)filter;
    (void)fflags;
    (void)data;

    uint32_t kind = (uint32_t)(udata >> 32);
    uint32_t gen  = (uint32_t)((udata >> 16) & 0xffffu);
    int      slot = (int)(udata & 0xffffu);

    if (kind == KD_CONTROL) {
        capy_ipc_on_accept();
        return 0;
    }
    if (kind == KD_DOCKER) {
        capy_proxy_accept_docker();
        return 0;
    }
    if (kind == KD_USER) {
        capy_proxy_on_wake();
        return 0;
    }

    if (slot < 0 || slot >= CAPY_POOL_CONNS)
        return 0;
    struct capy_conn *c = &capy_conn[slot];
    if ((c->gen & 0xffffu) != gen)
        return 0;

    switch (kind) {
    case KD_C_RX:
        capy_pump_dir(slot, 0);
        break;
    case KD_V_RX:
        capy_pump_dir(slot, 1);
        break;
    case KD_C_TX:
        capy_flush(slot, 1);
        capy_reap(slot);
        break;
    case KD_V_TX:
        capy_flush(slot, 0);
        capy_reap(slot);
        break;
    default:
        break;
    }
    return 0;
}

uint64_t capy_proxy_totals(int which)
{
    return which == 0 ? total_tx : total_rx;
}

int capy_proxy_active(void)
{
    int n = 0;
    for (int i = 0; i < CAPY_POOL_CONNS; i++) {
        if (capy_conn[i].state == CS_ACTIVE)
            n++;
    }
    return n;
}
