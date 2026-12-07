/* ringbuf.c -- fixed-size byte ring matching src/net/ringbuf.s.
 *
 * Monotonic 32-bit head/tail indices with power-of-two mask.
 * Linked directly by tests/unit.c and the proxy data plane.
 */

#include "capy.h"

void cb_ring_init(struct ring *r, void *buf, uint32_t cap)
{
    r->buf  = (unsigned char *)buf;
    r->cap  = cap;
    r->mask = cap - 1u;
    r->head = 0;
    r->tail = 0;
}

uint32_t cb_ring_readable(struct ring *r)
{
    return r->tail - r->head;
}

uint32_t cb_ring_writable(struct ring *r)
{
    return r->cap - (r->tail - r->head);
}

void *cb_ring_tail_span(struct ring *r, uint32_t *len)
{
    uint32_t writable = r->cap - (r->tail - r->head);
    if (writable == 0) {
        *len = 0;
        return NULL;
    }
    uint32_t off = r->tail & r->mask;
    uint32_t contig = r->cap - off;
    *len = writable < contig ? writable : contig;
    return r->buf + off;
}

void *cb_ring_head_span(struct ring *r, uint32_t *len)
{
    uint32_t readable = r->tail - r->head;
    if (readable == 0) {
        *len = 0;
        return NULL;
    }
    uint32_t off = r->head & r->mask;
    uint32_t contig = r->cap - off;
    *len = readable < contig ? readable : contig;
    return r->buf + off;
}

void cb_ring_advance_tail(struct ring *r, uint32_t n)
{
    r->tail += n;
}

void cb_ring_advance_head(struct ring *r, uint32_t n)
{
    r->head += n;
}

uint32_t cb_ring_put(struct ring *r, const void *src, uint32_t n)
{
    const unsigned char *p = (const unsigned char *)src;
    uint32_t total = 0;
    while (n > 0) {
        uint32_t span = 0;
        void *dst = cb_ring_tail_span(r, &span);
        if (!dst || span == 0)
            break;
        uint32_t chunk = n < span ? n : span;
        cb_memcpy(dst, p, chunk);
        cb_ring_advance_tail(r, chunk);
        p += chunk;
        n -= chunk;
        total += chunk;
    }
    return total;
}

uint32_t cb_ring_get(struct ring *r, void *dst, uint32_t n)
{
    unsigned char *p = (unsigned char *)dst;
    uint32_t total = 0;
    while (n > 0) {
        uint32_t span = 0;
        void *src = cb_ring_head_span(r, &span);
        if (!src || span == 0)
            break;
        uint32_t chunk = n < span ? n : span;
        cb_memcpy(p, src, chunk);
        cb_ring_advance_head(r, chunk);
        p += chunk;
        n -= chunk;
        total += chunk;
    }
    return total;
}

void cb_ring_reset(struct ring *r)
{
    r->head = 0;
    r->tail = 0;
}
