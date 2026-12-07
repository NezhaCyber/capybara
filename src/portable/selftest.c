/* selftest.c -- data-plane self-test and 16 MiB proxy throughput benchmark.
 *
 * Drives the real capy_pump_dir + static ring buffers over two socketpairs
 * (AF_UNIX on POSIX, loopback TCP pair on Windows) without needing a VM.
 */

#include "capy.h"

#include <stdio.h>

static unsigned char bench_src[8192];
static unsigned char bench_sink[8192];

int capy_selftest(void)
{
    cb_title_out("selftest");

    capy_sock_t p_client[2] = { CAPY_INVALID_SOCK, CAPY_INVALID_SOCK };
    capy_sock_t p_guest[2]  = { CAPY_INVALID_SOCK, CAPY_INVALID_SOCK };

    if (capy_sock_pair(p_client) != 0 || capy_sock_pair(p_guest) != 0) {
        cb_out("FAIL socketpair setup\n");
        if (p_client[0] != CAPY_INVALID_SOCK) capy_sock_close(p_client[0]);
        if (p_client[1] != CAPY_INVALID_SOCK) capy_sock_close(p_client[1]);
        return 1;
    }

    capy_sock_nonblock(p_client[0]);
    capy_sock_nonblock(p_guest[0]);
    capy_sock_nonblock(p_client[1]);
    capy_sock_nonblock(p_guest[1]);

    capy_ring_setup_slot0();
    int slot = capy_proxy_alloc();
    if (slot != 0) {
        cb_out("FAIL socketpair setup\n");
        goto fail;
    }

    struct capy_conn *c = capy_conn_at(0);
    c->client_fd = p_client[0];
    c->vsock_fd  = p_guest[0];
    c->state     = CS_ACTIVE;
    c->flags     = 0;

    /* client -> guest */
    cb_sock_write_all(p_client[1], "ping!\n", 6);
    capy_pump_dir(0, 0);

    char rbuf[32];
    int n = capy_sock_read(p_guest[1], rbuf, sizeof(rbuf) - 1);
    if (n != 6 || cb_strncmp_n(rbuf, "ping!\n", 6) != 0) {
        cb_out("FAIL client to guest\n");
        goto fail;
    }
    cb_out("ok   client to guest\n");

    /* guest -> client */
    cb_sock_write_all(p_guest[1], "pong!\n", 6);
    capy_pump_dir(0, 1);

    n = capy_sock_read(p_client[1], rbuf, sizeof(rbuf) - 1);
    if (n != 6 || cb_strncmp_n(rbuf, "pong!\n", 6) != 0) {
        cb_out("FAIL guest to client\n");
        goto fail;
    }
    cb_out("ok   guest to client\n");

    /* byte accounting */
    if (capy_proxy_totals(0) != 6 || capy_proxy_totals(1) != 6) {
        cb_out("FAIL byte accounting\n");
        goto fail;
    }
    cb_out("ok   byte accounting\n");

    c->client_fd = CAPY_INVALID_SOCK;
    c->vsock_fd  = CAPY_INVALID_SOCK;
    c->state     = CS_FREE;
    capy_sock_close(p_client[0]);
    capy_sock_close(p_client[1]);
    capy_sock_close(p_guest[0]);
    capy_sock_close(p_guest[1]);
    return 0;

fail:
    capy_sock_close(p_client[0]);
    capy_sock_close(p_client[1]);
    capy_sock_close(p_guest[0]);
    capy_sock_close(p_guest[1]);
    return 1;
}

int capy_bench(void)
{
    cb_title_out("bench");

    capy_sock_t p_client[2] = { CAPY_INVALID_SOCK, CAPY_INVALID_SOCK };
    capy_sock_t p_guest[2]  = { CAPY_INVALID_SOCK, CAPY_INVALID_SOCK };

    if (capy_sock_pair(p_client) != 0 || capy_sock_pair(p_guest) != 0) {
        cb_fail("socketpair setup failed");
        if (p_client[0] != CAPY_INVALID_SOCK) capy_sock_close(p_client[0]);
        if (p_client[1] != CAPY_INVALID_SOCK) capy_sock_close(p_client[1]);
        return 1;
    }

    capy_ring_setup_slot0();
    struct capy_conn *c = capy_conn_at(0);
    c->client_fd = p_client[0];
    c->vsock_fd  = p_guest[0];
    c->state     = CS_ACTIVE;
    c->flags     = 0;

    capy_sock_nonblock(p_client[0]);

    uint64_t t0 = capy_monotonic_us();
    uint64_t moved = 0;
    uint32_t chunks = BENCH_BYTES / BENCH_CHUNK;

    for (uint32_t i = 0; i < chunks; i++) {
        if (cb_sock_write_all(p_client[1], bench_src, BENCH_CHUNK) != 0)
            break;
        capy_pump_dir(0, 0);
        size_t got = 0;
        while (got < BENCH_CHUNK) {
            int n = capy_sock_read(p_guest[1], bench_sink + got, BENCH_CHUNK - got);
            if (n <= 0) {
                if (n < 0 && capy_sock_eintr())
                    continue;
                break;
            }
            got += (size_t)n;
        }
        if (got != BENCH_CHUNK)
            break;
        moved += BENCH_CHUNK;
    }

    uint64_t t1 = capy_monotonic_us();
    uint64_t elapsed_us = (t1 > t0) ? (t1 - t0) : 1;
    uint64_t bps = (moved * 1000000ULL) / elapsed_us;
    uint64_t mibs = bps >> 20;

    snprintf(capy_pretty_buf, sizeof(capy_pretty_buf),
             "%llu bytes, %llu MiB/s through the pump",
             (unsigned long long)moved,
             (unsigned long long)mibs);
    cb_ok(capy_pretty_buf);

    c->client_fd = CAPY_INVALID_SOCK;
    c->vsock_fd  = CAPY_INVALID_SOCK;
    c->state     = CS_FREE;
    capy_sock_close(p_client[0]);
    capy_sock_close(p_client[1]);
    capy_sock_close(p_guest[0]);
    capy_sock_close(p_guest[1]);
    return 0;
}
