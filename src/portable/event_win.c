/* event_win.c -- Windows WSAPoll + loopback wakeup socket event loop.
 *
 * Implements the same semantics as kqueue_loop.s and event_epoll.c with zero
 * heap allocations.
 */

#include "capy.h"

#ifdef CAPY_OS_WINDOWS

#define EV_SLOTS_MAX 64

struct ev_entry {
    capy_sock_t fd;
    int         used;
    short       events;
    uint64_t    r_udata;
    uint64_t    w_udata;
};

static struct ev_entry ev_slots[EV_SLOTS_MAX];
static capy_sock_t ev_wake_pair[2] = { CAPY_INVALID_SOCK, CAPY_INVALID_SOCK };

static struct ev_entry *find_slot(capy_sock_t fd, int create)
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
    ev_wake_pair[0] = CAPY_INVALID_SOCK;
    ev_wake_pair[1] = CAPY_INVALID_SOCK;
    return 1;
}

void capy_ev_destroy(int ev)
{
    (void)ev;
    if (ev_wake_pair[0] != CAPY_INVALID_SOCK) {
        capy_sock_close(ev_wake_pair[0]);
        ev_wake_pair[0] = CAPY_INVALID_SOCK;
    }
    if (ev_wake_pair[1] != CAPY_INVALID_SOCK) {
        capy_sock_close(ev_wake_pair[1]);
        ev_wake_pair[1] = CAPY_INVALID_SOCK;
    }
    cb_memset(ev_slots, 0, sizeof(ev_slots));
}

int capy_ev_arm(int ev, capy_sock_t fd, int16_t filter, uint16_t flags, uint64_t udata)
{
    (void)ev;
    (void)flags;
    if (fd == CAPY_INVALID_SOCK)
        return -1;

    struct ev_entry *e = find_slot(fd, 1);
    if (!e)
        return -1;

    if (filter == CAPY_EV_READ) {
        e->events |= POLLRDNORM;
        e->r_udata = udata;
    } else if (filter == CAPY_EV_WRITE) {
        e->events |= POLLWRNORM;
        e->w_udata = udata;
    } else {
        return -1;
    }
    return 0;
}

int capy_ev_disarm(int ev, capy_sock_t fd, int16_t filter)
{
    (void)ev;
    if (fd == CAPY_INVALID_SOCK)
        return -1;

    struct ev_entry *e = find_slot(fd, 0);
    if (!e)
        return 0;

    if (filter == CAPY_EV_READ) {
        e->events &= (short)(~POLLRDNORM);
        e->r_udata = 0;
    } else if (filter == CAPY_EV_WRITE) {
        e->events &= (short)(~POLLWRNORM);
        e->w_udata = 0;
    }

    if (e->events == 0) {
        e->used = 0;
        e->fd = CAPY_INVALID_SOCK;
    }
    return 0;
}

int capy_ev_arm_user(int ev)
{
    if (ev_wake_pair[0] != CAPY_INVALID_SOCK)
        return 0;
    if (capy_sock_pair(ev_wake_pair) != 0)
        return -1;
    capy_sock_nonblock(ev_wake_pair[0]);
    capy_sock_nonblock(ev_wake_pair[1]);
    return capy_ev_arm(ev, ev_wake_pair[0], CAPY_EV_READ, CAPY_EV_ADD,
                       ((uint64_t)KD_USER) << 32);
}

int capy_ev_wake(int ev)
{
    (void)ev;
    if (ev_wake_pair[1] == CAPY_INVALID_SOCK)
        return -1;
    char b = 1;
    send(ev_wake_pair[1], &b, 1, 0);
    return 0;
}

int capy_ev_wait(int ev, struct capy_event *evs, int max, int timeout_ms)
{
    (void)ev;
    WSAPOLLFD pfds[EV_SLOTS_MAX];
    int slot_idx[EV_SLOTS_MAX];
    ULONG count = 0;

    for (int i = 0; i < EV_SLOTS_MAX; i++) {
        if (ev_slots[i].used && ev_slots[i].events != 0) {
            pfds[count].fd = ev_slots[i].fd;
            pfds[count].events = ev_slots[i].events;
            pfds[count].revents = 0;
            slot_idx[count] = i;
            count++;
        }
    }

    if (count == 0) {
        if (timeout_ms > 0)
            Sleep((DWORD)timeout_ms);
        return 0;
    }

    int rc = WSAPoll(pfds, count, timeout_ms);
    if (rc <= 0)
        return rc;

    int out = 0;
    for (ULONG i = 0; i < count && out < max; i++) {
        short rev = pfds[i].revents;
        if (rev == 0)
            continue;
        struct ev_entry *e = &ev_slots[slot_idx[i]];
        if (!e->used)
            continue;

        if (e->fd == ev_wake_pair[0]) {
            char drain[64];
            while (recv(ev_wake_pair[0], drain, sizeof(drain), 0) > 0) {}
            evs[out].udata = ((uint64_t)KD_USER) << 32;
            evs[out].filter = CAPY_EV_USER;
            evs[out].flags = 0;
            evs[out].fflags = 0;
            evs[out].data = 1;
            out++;
            continue;
        }

        if ((rev & (POLLRDNORM | POLLHUP | POLLERR | POLLNVAL)) &&
            (e->events & POLLRDNORM) && out < max) {
            evs[out].udata = e->r_udata;
            evs[out].filter = CAPY_EV_READ;
            evs[out].flags = 0;
            evs[out].fflags = 0;
            evs[out].data = 0;
            out++;
        }
        if ((rev & (POLLWRNORM | POLLERR | POLLHUP)) &&
            (e->events & POLLWRNORM) && out < max) {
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

#endif /* CAPY_OS_WINDOWS */
