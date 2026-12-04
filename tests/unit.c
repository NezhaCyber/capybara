/* tests/unit.c -- unit tests for the pure functions.
 *
 * The shell suite in tests/run.sh drives the CLI and the daemon; this drives
 * the routines underneath them directly, so a broken strlen or a ring that
 * loses its last byte is caught by a test that names the function instead of a
 * daemon that mysteriously stops answering.
 *
 * Linked against the real objects, not a C reimplementation: if the assembly is
 * wrong, this fails.
 */

#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* src/sys/mem.s */
extern void *cb_memset(void *dst, int byte, size_t n);
extern void *cb_memcpy(void *dst, const void *src, size_t n);
extern size_t cb_strlen(const char *s);
extern int cb_strcmp(const char *a, const char *b);
extern int cb_streq(const char *a, const char *b);
extern int cb_strncmp_n(const char *a, const char *b, size_t n);
extern size_t cb_strlcpy(char *dst, const char *src, size_t cap);
extern size_t cb_utoa(uint64_t v, char *buf);
extern uint64_t cb_atou(const char *s);

/* src/net/ringbuf.s -- layout must match RG_* in the assembly */
struct ring {
    unsigned char *buf;
    uint32_t cap;
    uint32_t mask;
    uint32_t head;
    uint32_t tail;
};

extern void cb_ring_init(struct ring *r, void *buf, uint32_t cap);
extern uint32_t cb_ring_readable(struct ring *r);
extern uint32_t cb_ring_writable(struct ring *r);
extern void *cb_ring_tail_span(struct ring *r, uint32_t *len);
extern void *cb_ring_head_span(struct ring *r, uint32_t *len);
extern void cb_ring_advance_tail(struct ring *r, uint32_t n);
extern void cb_ring_advance_head(struct ring *r, uint32_t n);
extern uint32_t cb_ring_put(struct ring *r, const void *src, uint32_t n);
extern uint32_t cb_ring_get(struct ring *r, void *dst, uint32_t n);
extern void cb_ring_reset(struct ring *r);

static int checks;
static int failures;

static void check(int cond, const char *what, const char *detail)
{
    checks++;
    if (cond) {
        printf("ok   %s\n", what);
        return;
    }
    failures++;
    printf("FAIL %s", what);
    if (detail)
        printf("  (%s)", detail);
    printf("\n");
}

/* ------------------------------------------------------------------------- */

static void test_mem(void)
{
    unsigned char a[128], b[128];
    char buf[32];
    int i;

    cb_memset(a, 0xAB, sizeof a);
    for (i = 0, checks++; i < (int)sizeof a; i++)
        if (a[i] != 0xAB)
            break;
    check(i == (int)sizeof a, "memset fills every byte",
          i == (int)sizeof a ? NULL : "mismatch");

    /* every length across the 16/64 byte boundaries the vector paths use */
    for (int n = 0; n <= 100; n++) {
        cb_memset(a, 0, sizeof a);
        cb_memset(b, 0x5A, sizeof b);
        cb_memcpy(a, b, (size_t)n);
        if (memcmp(a, b, (size_t)n) != 0) {
            check(0, "memcpy is exact at every length 0..100", "length mismatch");
            return;
        }
        if (n < 100 && a[n] != 0) {
            check(0, "memcpy does not overrun its destination", "wrote past n");
            return;
        }
    }
    check(1, "memcpy is exact at every length 0..100", NULL);

    check(cb_strlen("") == 0, "strlen of empty", NULL);
    check(cb_strlen("capybara") == 8, "strlen of capybara", NULL);

    check(cb_strcmp("abc", "abc") == 0, "strcmp equal", NULL);
    check(cb_strcmp("abc", "abd") < 0, "strcmp less", NULL);
    check(cb_strcmp("abd", "abc") > 0, "strcmp greater", NULL);
    check(cb_strcmp("ab", "abc") < 0, "strcmp prefix is less", NULL);

    check(cb_streq("capybara", "capybara") == 1, "streq equal", NULL);
    check(cb_streq("capybara", "capybar") == 0, "streq prefix is not equal", NULL);
    check(cb_streq("", "") == 1, "streq empty", NULL);

    check(cb_strncmp_n("abcdef", "abcxyz", 3) == 0, "strncmp_n stops at n", NULL);
    check(cb_strncmp_n("abcdef", "abcxyz", 6) != 0, "strncmp_n compares past n", NULL);

    /* strlcpy always terminates, even when it truncates */
    memset(buf, '#', sizeof buf);
    cb_strlcpy(buf, "capybara", 5);
    check(strcmp(buf, "capy") == 0, "strlcpy truncates", buf);

    memset(buf, '#', sizeof buf);
    cb_strlcpy(buf, "capybara", 1);
    check(buf[0] == '\0', "strlcpy with room for only a terminator", NULL);
}

static void test_numbers(void)
{
    char buf[32];
    uint64_t values[] = {0, 1, 9, 10, 99, 100, 4096, 65535, 1000000,
                         4294967295ULL, 18446744073709551615ULL};

    for (unsigned i = 0; i < sizeof values / sizeof values[0]; i++) {
        size_t n = cb_utoa(values[i], buf);
        char expect[32];
        snprintf(expect, sizeof expect, "%llu", (unsigned long long)values[i]);
        if (strcmp(buf, expect) != 0 || n != strlen(expect)) {
            printf("FAIL utoa(%llu) = \"%s\" len %zu, wanted \"%s\"\n",
                   (unsigned long long)values[i], buf, n, expect);
            failures++;
            checks++;
            return;
        }
    }
    check(1, "utoa matches snprintf for 11 values", NULL);

    check(cb_atou("0") == 0, "atou 0", NULL);
    check(cb_atou("2375") == 2375, "atou 2375", NULL);
    check(cb_atou("2375\n") == 2375, "atou stops at a newline", NULL);
    check(cb_atou("") == 0, "atou empty", NULL);
}

static void test_ring(void)
{
    unsigned char storage[64];
    unsigned char out[128];
    struct ring r;
    uint32_t len;
    void *p;

    cb_ring_init(&r, storage, sizeof storage);
    check(cb_ring_readable(&r) == 0 && cb_ring_writable(&r) == 64,
          "ring starts empty with full capacity", NULL);

    check(cb_ring_put(&r, "hello", 5) == 5, "ring put 5", NULL);
    check(cb_ring_readable(&r) == 5, "ring reports 5 readable", NULL);
    check(cb_ring_get(&r, out, sizeof out) == 5, "ring get drains what is there", NULL);
    check(memcmp(out, "hello", 5) == 0, "ring round trip", NULL);
    check(cb_ring_readable(&r) == 0, "ring empty again", NULL);

    /* force a wrap: fill 60, drain 40, add 40, everything must stay in order */
    {
        unsigned char big[64];
        unsigned char expect[64];
        for (int i = 0; i < 60; i++)
            big[i] = (unsigned char)('A' + i % 26);

        cb_ring_init(&r, storage, sizeof storage);
        cb_ring_put(&r, big, 60);
        cb_ring_get(&r, out, 40);

        memcpy(expect, big + 40, 20);
        memcpy(expect + 20, big, 40);

        cb_ring_put(&r, big, 40);
        check(cb_ring_get(&r, out, sizeof out) == 60, "ring keeps 60 across a wrap", NULL);
        check(memcmp(out, expect, 60) == 0, "ring order survives the wrap", NULL);
    }

    /* spans must never cross the end of the buffer */
    cb_ring_init(&r, storage, sizeof storage);
    p = cb_ring_tail_span(&r, &len);
    check(p == storage && len == 64, "tail span is the whole empty buffer", NULL);

    /* put 60, consume all 60, then add 10: the tail wraps to offset 6 while
       the head sits at 60, so the readable span is the last 4 bytes of the
       buffer and nothing more */
    {
        unsigned char sixty[60] = {0};
        cb_ring_put(&r, sixty, 60);              /* tail=60 */
        cb_ring_advance_head(&r, 60);            /* head=60, empty */
        cb_ring_put(&r, "0123456789", 10);       /* tail 60 -> 70, wraps */
    }
    p = cb_ring_head_span(&r, &len);
    check(len == 4, "head span stops at the buffer end", NULL);
    check(p == storage + 60, "head span points at the tail of the buffer", NULL);

    /* full ring refuses to overwrite */
    cb_ring_init(&r, storage, sizeof storage);
    check(cb_ring_put(&r, "0123456789", 64) == 64, "ring accepts exactly its capacity", NULL);
    check(cb_ring_writable(&r) == 0, "full ring has no space", NULL);
    check(cb_ring_put(&r, "x", 1) == 0, "full ring refuses more", NULL);

    cb_ring_reset(&r);
    check(cb_ring_readable(&r) == 0, "reset empties the ring", NULL);
}

int main(void)
{
    test_mem();
    test_numbers();
    test_ring();

    printf("\n%d checks, %d failed\n", checks, failures);
    return failures ? 1 : 0;
}
