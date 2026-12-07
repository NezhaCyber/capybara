/* event_epoll.c -- Linux and Termux (Android) epoll + eventfd event loop.
 *
 * Implements the same semantics as src/net/kqueue_loop.s with zero heap
 * allocations: read and write filters on the same fd maintain independent
 * udata tags in a small static table.
 */

#include "capy.h"

#ifdef CAPY_OS_POSIX

#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <unistd.h>
#include <errno.h>

#define EV_SLOTS_MAX 64

struct ev_entry {
    int      fd;
    int      used;
    uint32_t events;
    uint64_t r_udata;
    uint64_t w_udata;
};

static struct ev_entry ev_slots[EV_SLOTS_MAX];
static int ev_wake_fd = -1;

static struct ev_entry *find_slot(int fd, int create)
{
    struct ev_entry *free_slot = NULL;
    for (int i = 0; i < EV_SLOTS_MAX; i++) {
        if (ev_slots[i].used) {
            if (ev_slots[i].fd == fd)
                return &ev_slots[i];
        } else if (!free_slot) {
            free_slot = &ev_slots[i];
        }
    }
    if (create && free_slot) {
        free_slot->fd = fd;
        free_slot->used = 1;
        free_slot->events = 0;
        free_slot->r_udata = 0;
        free_slot->w_udata = 0;
        return free_slot;
    }
    return NULL;
}

int capy_ev_create(void)
{
    cb_memset(ev_slots, 0, sizeof(ev_slots));
    ev_wake_fd = -1;
    return epoll_create1(EPOLL_CLOEXEC);
}

void capy_ev_destroy(int ev)
{
    if (ev_wake_fd >= 0) {
        close(ev_wake_fd);
        ev_wake_fd = -1;
    }
    if (ev >= 0)
        close(ev);
    cb_memset(ev_slots, 0, sizeof(ev_slots));
}

int capy_ev_arm(int ev, capy_sock_t fd, int16_t filter, uint16_t flags, uint64_t udata)
{
    (void)flags;
    if (ev < 0 || fd < 0)
        return -1;

    struct ev_entry *e = find_slot(fd, 1);
    if (!e)
        return -1;

    uint32_t prev = e->events;
    if (filter == CAPY_EV_READ) {
        e->events |= EPOLLIN;
        e->r_udata = udata;
    } else if (filter == CAPY_EV_WRITE) {
        e->events |= EPOLLOUT;
        e->w_udata = udata;
    } else {
        return -1;
    }

    struct epoll_event ee;
    cb_memset(&ee, 0, sizeof(ee));
    ee.events = e->events;
    ee.data.fd = fd;

    int op = (prev == 0) ? EPOLL_CTL_ADD : EPOLL_CTL_MOD;
    if (epoll_ctl(ev, op, fd, &ee) < 0) {
        if (op == EPOLL_CTL_ADD && errno == EEXIST) {
            if (epoll_ctl(ev, EPOLL_CTL_MOD, fd, &ee) == 0)
                return 0;
        } else if (op == EPOLL_CTL_MOD && errno == ENOENT) {
            if (epoll_ctl(ev, EPOLL_CTL_ADD, fd, &ee) == 0)
                return 0;
        }
        return -1;
    }
    return 0;
}

int capy_ev_disarm(int ev, capy_sock_t fd, int16_t filter)
{
    if (ev < 0 || fd < 0)
        return -1;

    struct ev_entry *e = find_slot(fd, 0);
    if (!e)
        return 0;

    if (filter == CAPY_EV_READ) {
        e->events &= ~((uint32_t)EPOLLIN);
        e->r_udata = 0;
    } else if (filter == CAPY_EV_WRITE) {
        e->events &= ~((uint32_t)EPOLLOUT);
        e->w_udata = 0;
    }

    if (e->events == 0) {
        epoll_ctl(ev, EPOLL_CTL_DEL, fd, NULL);
        e->used = 0;
        e->fd = -1;
        return 0;
    }

    struct epoll_event ee;
    cb_memset(&ee, 0, sizeof(ee));
    ee.events = e->events;
    ee.data.fd = fd;
    return epoll_ctl(ev, EPOLL_CTL_MOD, fd, &ee);
}

int capy_ev_arm_user(int ev)
{
    if (ev_wake_fd >= 0)
        return 0;
    ev_wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if (ev_wake_fd < 0)
        return -1;
    return capy_ev_arm(ev, ev_wake_fd, CAPY_EV_READ, CAPY_EV_ADD,
                       ((uint64_t)KD_USER) << 32);
}

int capy_ev_wake(int ev)
{
    (void)ev;
    if (ev_wake_fd < 0)
        return -1;
    uint64_t one = 1;
    ssize_t n = write(ev_wake_fd, &one, sizeof(one));
    return (n == (ssize_t)sizeof(one) || errno == EAGAIN) ? 0 : -1;
}

int capy_ev_wait(int ev, struct capy_event *evs, int max, int timeout_ms)
{
    struct epoll_event raw[CAPY_EV_BATCH];
    int cap = max < CAPY_EV_BATCH ? max : CAPY_EV_BATCH;
    if (cap <= 0)
        return 0;

    int n = epoll_wait(ev, raw, cap, timeout_ms);
    if (n <= 0)
        return n;

    int out = 0;
    for (int i = 0; i < n && out < max; i++) {
        int fd = raw[i].data.fd;
        uint32_t mask = raw[i].events;

        if (fd == ev_wake_fd) {
            uint64_t val = 0;
            while (read(ev_wake_fd, &val, sizeof(val)) > 0) {}
            evs[out].udata = ((uint64_t)KD_USER) << 32;
            evs[out].filter = CAPY_EV_USER;
            evs[out].flags = 0;
            evs[out].fflags = 0;
            evs[out].data = 1;
            out++;
            continue;
        }

        struct ev_entry *e = find_slot(fd, 0);
        if (!e)
            continue;

        if ((mask & (EPOLLIN | EPOLLHUP | EPOLLERR | EPOLLRDHUP)) &&
            (e->events & EPOLLIN) && out < max) {
            evs[out].udata = e->r_udata;
            evs[out].filter = CAPY_EV_READ;
            evs[out].flags = 0;
            evs[out].fflags = 0;
            evs[out].data = 0;
            out++;
        }
        if ((mask & (EPOLLOUT | EPOLLERR | EPOLLHUP)) &&
            (e->events & EPOLLOUT) && out < max) {
            evs[out].udata = e->w_udata;
            evs[out].filter = CAPY_EV_WRITE;
            evs[out].flags = 0;
            evs[out].fflags = 0;
            evs[out].data = 0;
            out++;
        }
    }
    return out;
}

#endif /* CAPY_OS_POSIX */
