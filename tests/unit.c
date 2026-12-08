/* tests/unit.c -- comprehensive, technical, QA-verbose unit test suite.
 *
 * Linked directly against the real host objects (src/sys/mem.s +
 * src/net/ringbuf.s on macOS AArch64; src/portable/mem.c +
 * src/portable/ringbuf.c on Linux, Termux, and Windows). If either the
 * assembly implementation or the portable C counterpart violates an ABI,
 * boundary, alignment, redzone, or wraparound invariant, this suite catches
 * it by exact function name, input vector, and diagnostic diff.
 *
 * Usage:
 *   ./build/unittest                 QA-verbose mode (default)
 *   ./build/unittest --quiet   (-q)  compact per-check output
 *   ./build/unittest --list          list suites and exit
 *   ./build/unittest --filter SUB    run only suites matching SUB
 *   ./build/unittest --seed N        override deterministic PRNG seed
 *   ./build/unittest --no-color      disable ANSI styling
 *   ./build/unittest --help    (-h)  print CLI help
 */

#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include <inttypes.h>
#include <limits.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <io.h>
#include <windows.h>
#else
#include <unistd.h>
#endif

/* =========================================================================
 * External symbols under test (exact ABI shared by asm & portable C)
 * ========================================================================= */

/* src/sys/mem.s  |  src/portable/mem.c */
extern void *cb_memset(void *dst, int byte, size_t n);
extern void *cb_memcpy(void *dst, const void *src, size_t n);
extern size_t cb_strlen(const char *s);
extern int cb_strcmp(const char *a, const char *b);
extern int cb_streq(const char *a, const char *b);
extern int cb_strncmp_n(const char *a, const char *b, size_t n);
extern size_t cb_strlcpy(char *dst, const char *src, size_t cap);
extern size_t cb_utoa(uint64_t v, char *buf);
extern uint64_t cb_atou(const char *s);

/* src/net/ringbuf.s  |  src/portable/ringbuf.c
 * Field layout must match RG_* offsets in src/net/ringbuf.s. */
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

/* =========================================================================
 * Compile-time ABI & geometry assertions
 * ========================================================================= */

#define CAPY_RING_BYTES_CONST 32768u
#define CAPY_RING_MASK_CONST 32767u
#define CAPY_BUF_BYTES_CONST 4096u
#define CAPY_HOME_MAX_CONST 1024u

_Static_assert(offsetof(struct ring, buf) == 0,
               "struct ring.buf must sit at offset 0");
_Static_assert(offsetof(struct ring, cap) == sizeof(unsigned char *),
               "struct ring.cap must immediately follow buf pointer");
_Static_assert(offsetof(struct ring, mask) == sizeof(unsigned char *) + 4u,
               "struct ring.mask offset mismatch");
_Static_assert(offsetof(struct ring, head) == sizeof(unsigned char *) + 8u,
               "struct ring.head offset mismatch");
_Static_assert(offsetof(struct ring, tail) == sizeof(unsigned char *) + 12u,
               "struct ring.tail offset mismatch");
_Static_assert((CAPY_RING_BYTES_CONST & (CAPY_RING_BYTES_CONST - 1u)) == 0u,
               "CAPY_RING_BYTES must be a power of two");
_Static_assert(CAPY_RING_MASK_CONST == CAPY_RING_BYTES_CONST - 1u,
               "CAPY_RING_MASK must equal CAPY_RING_BYTES - 1");

#if defined(__APPLE__) && defined(__aarch64__)
_Static_assert(offsetof(struct ring, buf) == 0u, "RG_BUF must be 0");
_Static_assert(offsetof(struct ring, cap) == 8u, "RG_CAP must be 8");
_Static_assert(offsetof(struct ring, mask) == 12u, "RG_MASK must be 12");
_Static_assert(offsetof(struct ring, head) == 16u, "RG_HEAD must be 16");
_Static_assert(offsetof(struct ring, tail) == 20u, "RG_TAIL must be 20");
_Static_assert(sizeof(struct ring) == 24u,
               "struct ring expected to be 24 bytes on AArch64");
#endif

#if defined(__GNUC__) || defined(__clang__)
#define QA_FMT(fmt_idx, arg_idx)                                               \
  __attribute__((format(printf, fmt_idx, arg_idx)))
#else
#define QA_FMT(fmt_idx, arg_idx)
#endif

#ifndef CAPY_UNIT_BACKEND
#if defined(__APPLE__) && defined(__aarch64__)
#define CAPY_UNIT_BACKEND                                                      \
  "macOS AArch64 assembly (src/sys/mem.s + src/net/ringbuf.s)"
#elif defined(_WIN32)
#define CAPY_UNIT_BACKEND                                                      \
  "Windows portable C (src/portable/mem.c + src/portable/ringbuf.c)"
#elif defined(__ANDROID__) || defined(CAPY_TERMUX)
#define CAPY_UNIT_BACKEND                                                      \
  "Termux portable C (src/portable/mem.c + src/portable/ringbuf.c)"
#else
#define CAPY_UNIT_BACKEND                                                      \
  "POSIX portable C (src/portable/mem.c + src/portable/ringbuf.c)"
#endif
#endif

/* =========================================================================
 * Platform timing & ANSI terminal helpers
 * ========================================================================= */

static uint64_t qa_now_us(void) {
#ifdef _WIN32
  static LARGE_INTEGER freq;
  static int init = 0;
  LARGE_INTEGER ctr;
  if (!init) {
    QueryPerformanceFrequency(&freq);
    init = 1;
  }
  QueryPerformanceCounter(&ctr);
  return (uint64_t)((ctr.QuadPart * 1000000LL) /
                    (freq.QuadPart ? freq.QuadPart : 1LL));
#elif defined(CLOCK_MONOTONIC)
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0)
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)ts.tv_nsec / 1000ULL;
  return (uint64_t)clock() * (1000000ULL / (uint64_t)CLOCKS_PER_SEC);
#else
  return (uint64_t)clock() * (1000000ULL / (uint64_t)CLOCKS_PER_SEC);
#endif
}

static int qa_stdout_is_tty(void) {
#ifdef _WIN32
  return _isatty(_fileno(stdout)) != 0;
#else
  return isatty(STDOUT_FILENO) != 0;
#endif
}

/* =========================================================================
 * QA-verbose test harness state & formatting
 * ========================================================================= */

#define MAX_SUITES 16

struct suite_spec {
  int id;
  const char *name;
  const char *scope;
  void (*fn)(void);
};

struct suite_record {
  int id;
  const char *name;
  int passed;
  int failed;
  uint64_t sub_checks;
  uint64_t elapsed_us;
};

static struct suite_record g_suites[MAX_SUITES];
static int g_suite_count = 0;
static int g_cur_suite = -1;
static int g_total_checks = 0;
static int g_total_passed = 0;
static int g_total_failed = 0;
static uint64_t g_total_sub_checks = 0;

static int opt_verbose = 1;
static int opt_color = 0;
static const char *opt_filter = NULL;
static uint64_t opt_seed = 0xC491BA2A1337BEEFULL;

static const char *c_rst(void) { return opt_color ? "\033[0m" : ""; }
static const char *c_bold(void) { return opt_color ? "\033[1m" : ""; }
static const char *c_dim(void) { return opt_color ? "\033[2m" : ""; }
static const char *c_red(void) { return opt_color ? "\033[1;31m" : ""; }
static const char *c_grn(void) { return opt_color ? "\033[1;32m" : ""; }
static const char *c_cya(void) { return opt_color ? "\033[1;36m" : ""; }
static const char *c_yel(void) { return opt_color ? "\033[33m" : ""; }

static void qa_sub(uint64_t n) {
  g_total_sub_checks += n;
  if (g_cur_suite >= 0 && g_cur_suite < MAX_SUITES)
    g_suites[g_cur_suite].sub_checks += n;
}

static void QA_FMT(4, 5)
    qa_check(int cond, const char *sym, const char *title,
             const char *evidence_fmt, ...) {
  g_total_checks++;
  qa_sub(1);
  int tc_id = g_total_checks;

  if (cond) {
    g_total_passed++;
    if (g_cur_suite >= 0)
      g_suites[g_cur_suite].passed++;
    printf("  %s[TC-%03d]%s %sPASS%s  %s%-18s%s :: %s\n", c_dim(), tc_id,
           c_rst(), c_grn(), c_rst(), c_bold(), sym, c_rst(), title);
    if (opt_verbose && evidence_fmt && evidence_fmt[0]) {
      va_list ap;
      printf("                 %sevidence:%s ", c_dim(), c_rst());
      va_start(ap, evidence_fmt);
      vprintf(evidence_fmt, ap);
      va_end(ap);
      printf("\n");
    }
  } else {
    g_total_failed++;
    if (g_cur_suite >= 0)
      g_suites[g_cur_suite].failed++;
    printf("  %s[TC-%03d]%s %sFAIL%s  %s%-18s%s :: %s\n", c_dim(), tc_id,
           c_rst(), c_red(), c_rst(), c_bold(), sym, c_rst(), title);
    if (evidence_fmt && evidence_fmt[0]) {
      va_list ap;
      printf("                 %sdiagnostic:%s ", c_red(), c_rst());
      va_start(ap, evidence_fmt);
      vprintf(evidence_fmt, ap);
      va_end(ap);
      printf("\n");
    }
  }
}

static void qa_run_suite(const struct suite_spec *spec, int total_suites) {
  if (opt_filter && strstr(spec->name, opt_filter) == NULL &&
      strstr(spec->scope, opt_filter) == NULL)
    return;

  int idx = g_suite_count;
  if (idx >= MAX_SUITES)
    return;
  g_suite_count++;
  g_cur_suite = idx;
  g_suites[idx].id = spec->id;
  g_suites[idx].name = spec->name;
  g_suites[idx].passed = 0;
  g_suites[idx].failed = 0;
  g_suites[idx].sub_checks = 0;
  g_suites[idx].elapsed_us = 0;

  printf("\n%s=== [SUITE %02d/%02d] %s ===%s\n", c_cya(), spec->id,
         total_suites, spec->name, c_rst());
  if (opt_verbose)
    printf("  %sscope:%s %s\n", c_dim(), c_rst(), spec->scope);

  uint64_t t0 = qa_now_us();
  spec->fn();
  uint64_t t1 = qa_now_us();
  g_suites[idx].elapsed_us = (t1 >= t0) ? (t1 - t0) : 0;

  if (opt_verbose) {
    printf("  %s--- suite %02d summary: %d/%d passed, %d failed | %" PRIu64
           " sub-assertions | %.2f ms ---%s\n",
           c_dim(), spec->id, g_suites[idx].passed,
           g_suites[idx].passed + g_suites[idx].failed, g_suites[idx].failed,
           g_suites[idx].sub_checks,
           (double)g_suites[idx].elapsed_us / 1000.0, c_rst());
  }
  g_cur_suite = -1;
}

/* =========================================================================
 * Deterministic PRNG (xorshift64*) & Redzone Guard Utilities
 * ========================================================================= */

static uint64_t rng_next(uint64_t *state) {
  uint64_t x = *state;
  x ^= x >> 12;
  x ^= x << 25;
  x ^= x >> 27;
  *state = x;
  return x * 0x2545F4914F6CDD1DULL;
}

static unsigned char pattern_byte(size_t idx, uint32_t salt) {
  return (unsigned char)(((idx * 37u + 13u + salt * 17u) ^ 0xA5u) & 0xFFu);
}

#define RZ_PAD 64u
#define RZ_HEAD_BYTE 0xDEu
#define RZ_TAIL_BYTE 0xADu

static void rz_arm(unsigned char *raw, size_t payload_cap) {
  memset(raw, RZ_HEAD_BYTE, RZ_PAD);
  memset(raw + RZ_PAD + payload_cap, RZ_TAIL_BYTE, RZ_PAD);
}

static int rz_verify(const unsigned char *raw, size_t payload_cap,
                     const char **which, size_t *bad_off,
                     unsigned char *bad_val) {
  for (size_t i = 0; i < RZ_PAD; i++) {
    if (raw[i] != RZ_HEAD_BYTE) {
      if (which)
        *which = "leading-redzone";
      if (bad_off)
        *bad_off = i;
      if (bad_val)
        *bad_val = raw[i];
      return 0;
    }
  }
  for (size_t i = 0; i < RZ_PAD; i++) {
    unsigned char v = raw[RZ_PAD + payload_cap + i];
    if (v != RZ_TAIL_BYTE) {
      if (which)
        *which = "trailing-redzone";
      if (bad_off)
        *bad_off = i;
      if (bad_val)
        *bad_val = v;
      return 0;
    }
  }
  return 1;
}

static int sgn_int(int v) { return (v > 0) - (v < 0); }

/* Static scratch storage for large (32 KiB+) tests to keep stack frames tiny
 * across macOS, Linux, Termux, and Windows. */
static unsigned char g_big_raw_a[RZ_PAD + CAPY_RING_BYTES_CONST + 64u + RZ_PAD];
static unsigned char g_big_raw_b[RZ_PAD + CAPY_RING_BYTES_CONST + 64u + RZ_PAD];
static unsigned char g_big_stream_in[CAPY_RING_BYTES_CONST * 8u];
static unsigned char g_big_stream_out[CAPY_RING_BYTES_CONST * 8u];

/* =========================================================================
 * SUITE 01: ABI, Type Geometry & Static Contracts
 * ========================================================================= */

static void suite_01_abi(void) {
  const size_t ptr_sz = sizeof(unsigned char *);
  const size_t off_buf = offsetof(struct ring, buf);
  const size_t off_cap = offsetof(struct ring, cap);
  const size_t off_mask = offsetof(struct ring, mask);
  const size_t off_head = offsetof(struct ring, head);
  const size_t off_tail = offsetof(struct ring, tail);
  const size_t ring_sz = sizeof(struct ring);

  int layout_ok = (off_buf == 0u) && (off_cap == ptr_sz) &&
                  (off_mask == ptr_sz + 4u) && (off_head == ptr_sz + 8u) &&
                  (off_tail == ptr_sz + 12u) && (ring_sz >= ptr_sz + 16u);
  qa_check(layout_ok, "struct ring",
           "ABI field offsets match assembly RG_* layout",
           "ptr=%zuB buf+%zu cap+%zu mask+%zu head+%zu tail+%zu sizeof=%zu",
           ptr_sz, off_buf, off_cap, off_mask, off_head, off_tail, ring_sz);

  int const_ok =
      ((CAPY_RING_BYTES_CONST & (CAPY_RING_BYTES_CONST - 1u)) == 0u) &&
      (CAPY_RING_MASK_CONST == CAPY_RING_BYTES_CONST - 1u);
  qa_check(const_ok, "ring geometry",
           "production CAPY_RING_BYTES=32768 is power-of-two with exact mask",
           "CAPY_RING_BYTES=%u (0x%x) CAPY_RING_MASK=%u (0x%x)",
           CAPY_RING_BYTES_CONST, CAPY_RING_BYTES_CONST, CAPY_RING_MASK_CONST,
           CAPY_RING_MASK_CONST);

  uint32_t probe = 0x01020304u;
  unsigned char first = 0;
  memcpy(&first, &probe, 1);
  qa_check(first == 0x04u || first == 0x01u, "host endian",
           "byte-order probe and integer widths verified",
           "endian=%s sizeof(size_t)=%zu sizeof(uint64_t)=%zu",
           first == 0x04u ? "little-endian" : "big-endian", sizeof(size_t),
           sizeof(uint64_t));
}

/* =========================================================================
 * SUITE 02: cb_memset — Vector Paths, Alignment, Masking & Guards
 * ========================================================================= */

static void suite_02_memset(void) {
  unsigned char raw[RZ_PAD + 384u + RZ_PAD];
  unsigned char *buf = raw + RZ_PAD;

  /* 1. Return value contract across scalar, 16B, and 64B paths */
  {
    const size_t lens[] = {0,  1,  7,  15, 16,  17,  31,
                           32, 63, 64, 65, 127, 128, 257};
    const size_t nlens = sizeof(lens) / sizeof(lens[0]);
    int ok = 1;
    size_t bad_n = 0;
    void *bad_ret = NULL;
    for (size_t i = 0; i < nlens; i++) {
      rz_arm(raw, 384u);
      void *ret = cb_memset(buf, 0xAB, lens[i]);
      qa_sub(1);
      if (ret != (void *)buf) {
        ok = 0;
        bad_n = lens[i];
        bad_ret = ret;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "returns original dst pointer across scalar/16B/64B paths",
               "verified %zu lengths (0..257), every return == dst (%p)",
               nlens, (void *)buf);
    } else {
      qa_check(0, "cb_memset",
               "returns original dst pointer across scalar/16B/64B paths",
               "at n=%zu returned %p, expected %p", bad_n, bad_ret,
               (void *)buf);
    }
  }

  /* 2. Zero-length no-op preserves payload and redzones */
  {
    rz_arm(raw, 64u);
    memset(buf, 0x3C, 64u);
    void *ret = cb_memset(buf, 0xFF, 0u);
    const char *rz_side = NULL;
    size_t rz_off = 0;
    unsigned char rz_val = 0;
    int intact = (ret == (void *)buf) &&
                 rz_verify(raw, 64u, &rz_side, &rz_off, &rz_val);
    int untouched = 1;
    for (size_t i = 0; i < 64u; i++) {
      qa_sub(1);
      if (buf[i] != 0x3Cu) {
        untouched = 0;
        break;
      }
    }
    qa_check(intact && untouched, "cb_memset",
             "zero-length call (n=0) writes zero bytes and preserves redzones",
             "n=0 fill=0xFF sentinel=0x3C untouched=%d guards=%s", untouched,
             intact ? "intact" : (rz_side ? rz_side : "ptr-mismatch"));
  }

  /* 3. Exhaustive length sweep 0..260 (every scalar/16B/64B remainder) */
  {
    int ok = 1;
    char diag[192] = {0};
    for (size_t n = 0; n <= 260u && ok; n++) {
      rz_arm(raw, 300u);
      memset(buf, 0x11, 300u);
      unsigned char fill = (unsigned char)((n * 13u + 0x55u) & 0xFFu);
      if (fill == 0x11u)
        fill = 0xEEu;
      void *ret = cb_memset(buf, fill, n);
      if (ret != (void *)buf) {
        snprintf(diag, sizeof(diag), "n=%zu: return ptr mismatch", n);
        ok = 0;
        break;
      }
      for (size_t i = 0; i < n; i++) {
        if (buf[i] != fill) {
          snprintf(diag, sizeof(diag),
                   "n=%zu: byte[%zu]=0x%02x expected 0x%02x", n, i, buf[i],
                   fill);
          ok = 0;
          break;
        }
      }
      for (size_t i = n; i < 300u && ok; i++) {
        if (buf[i] != 0x11u) {
          snprintf(diag, sizeof(diag),
                   "n=%zu: overrun at byte[%zu]=0x%02x (expected 0x11)", n, i,
                   buf[i]);
          ok = 0;
          break;
        }
      }
      const char *side = NULL;
      size_t boff = 0;
      unsigned char bval = 0;
      if (ok && !rz_verify(raw, 300u, &side, &boff, &bval)) {
        snprintf(diag, sizeof(diag), "n=%zu: %s[%zu]=0x%02x corrupted", n, side,
                 boff, bval);
        ok = 0;
      }
      qa_sub(1);
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "exhaustive length sweep n=0..260 with underflow/overrun guards",
               "261 lengths verified across 0/16/64B vector thresholds, "
               "trailing sentinel 0x11 & 64B redzones intact");
    } else {
      qa_check(0, "cb_memset",
               "exhaustive length sweep n=0..260 with underflow/overrun guards",
               "%s", diag);
    }
  }

  /* 4. Unaligned offset matrix: off=0..63 x 16 boundary lengths (1,024 cases) */
  {
    const size_t lens[] = {0,  1,  2,  7,  15, 16, 17,  31,
                           32, 47, 48, 63, 64, 65, 127, 129};
    const size_t nlens = sizeof(lens) / sizeof(lens[0]);
    int ok = 1;
    uint64_t cases = 0;
    char diag[192] = {0};

    for (size_t off = 0; off < 64u && ok; off++) {
      for (size_t li = 0; li < nlens && ok; li++) {
        size_t n = lens[li];
        rz_arm(raw, 384u);
        memset(buf, 0x22, 384u);
        unsigned char fill = (unsigned char)(0x80u ^ ((off + n) & 0x7Fu));
        if (fill == 0x22u)
          fill = 0x99u;
        void *ret = cb_memset(buf + off, fill, n);
        cases++;
        qa_sub(1);
        if (ret != (void *)(buf + off)) {
          snprintf(diag, sizeof(diag), "off=%zu n=%zu: bad return ptr", off, n);
          ok = 0;
          break;
        }
        for (size_t i = 0; i < off; i++) {
          if (buf[i] != 0x22u) {
            snprintf(diag, sizeof(diag),
                     "off=%zu n=%zu: underflow at buf[%zu]=0x%02x", off, n, i,
                     buf[i]);
            ok = 0;
            break;
          }
        }
        for (size_t i = 0; i < n && ok; i++) {
          if (buf[off + i] != fill) {
            snprintf(diag, sizeof(diag),
                     "off=%zu n=%zu: mismatch at +%zu (got 0x%02x want 0x%02x)",
                     off, n, i, buf[off + i], fill);
            ok = 0;
            break;
          }
        }
        for (size_t i = off + n; i < 384u && ok; i++) {
          if (buf[i] != 0x22u) {
            snprintf(diag, sizeof(diag),
                     "off=%zu n=%zu: overrun at buf[%zu]=0x%02x", off, n, i,
                     buf[i]);
            ok = 0;
            break;
          }
        }
        if (ok && !rz_verify(raw, 384u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag), "off=%zu n=%zu: redzone corrupted", off,
                   n);
          ok = 0;
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "unaligned destination matrix (offsets 0..63 x 16 lengths)",
               "%" PRIu64 "/%" PRIu64
               " alignment cases exact, zero pre/post-offset corruption",
               cases, cases);
    } else {
      qa_check(0, "cb_memset",
               "unaligned destination matrix (offsets 0..63 x 16 lengths)",
               "%s", diag);
    }
  }

  /* 5. Byte masking: upper bits & negative ints truncated to byte & 0xFF */
  {
    const int inputs[] = {0x00, 0x01, 0x7F,       0x80,  0xAB,
                          0xFF, 0x100, 0x123456AB, -1,    -128,
                          -255, 0x7FFFFF00};
    const size_t count = sizeof(inputs) / sizeof(inputs[0]);
    int ok = 1;
    int bad_in = 0;
    unsigned char bad_got = 0, bad_want = 0;
    for (size_t i = 0; i < count && ok; i++) {
      unsigned char want = (unsigned char)(inputs[i] & 0xFF);
      rz_arm(raw, 96u);
      memset(buf, 0x55, 96u);
      cb_memset(buf, inputs[i], 96u);
      qa_sub(1);
      for (size_t j = 0; j < 96u; j++) {
        if (buf[j] != want) {
          ok = 0;
          bad_in = inputs[i];
          bad_got = buf[j];
          bad_want = want;
          break;
        }
      }
      if (ok && !rz_verify(raw, 96u, NULL, NULL, NULL)) {
        ok = 0;
        bad_in = inputs[i];
      }
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "masks int byte argument to low 8 bits (incl. negative & >0xFF)",
               "%zu values tested (0x00..0xFF, -1, -128, -255, 0x123456AB, "
               "0x100); all lanes matched byte&0xFF",
               count);
    } else {
      qa_check(0, "cb_memset",
               "masks int byte argument to low 8 bits (incl. negative & >0xFF)",
               "input=%d (0x%x): got 0x%02x expected 0x%02x", bad_in,
               (unsigned)bad_in, (unsigned)bad_got, (unsigned)bad_want);
    }
  }

  /* 6. Dirty-buffer zeroing (0xFF -> 0x00) across exact vector boundaries */
  {
    const size_t lens[] = {1, 15, 16, 17, 63, 64, 65, 128, 193};
    const size_t nlens = sizeof(lens) / sizeof(lens[0]);
    int ok = 1;
    size_t fail_n = 0;
    for (size_t li = 0; li < nlens && ok; li++) {
      size_t n = lens[li];
      rz_arm(raw, 256u);
      memset(buf, 0xFF, 256u);
      cb_memset(buf, 0x00, n);
      qa_sub(1);
      for (size_t i = 0; i < n; i++) {
        if (buf[i] != 0x00u) {
          ok = 0;
          fail_n = n;
          break;
        }
      }
      for (size_t i = n; i < 256u && ok; i++) {
        if (buf[i] != 0xFFu) {
          ok = 0;
          fail_n = n;
          break;
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "dirty-to-zero scrub (0xFF -> 0x00) across vector thresholds",
               "%zu thresholds {1,15,16,17,63,64,65,128,193} zeroed cleanly; "
               "trailing 0xFF intact",
               nlens);
    } else {
      qa_check(0, "cb_memset",
               "dirty-to-zero scrub (0xFF -> 0x00) across vector thresholds",
               "failed at n=%zu", fail_n);
    }
  }

  /* 7. Large 32 KiB ring-sized fill + unaligned tail */
  {
    const size_t sizes[] = {CAPY_RING_BYTES_CONST, CAPY_RING_BYTES_CONST + 13u};
    int ok = 1;
    size_t fail_sz = 0, fail_idx = 0;
    for (size_t si = 0; si < 2u && ok; si++) {
      size_t sz = sizes[si];
      unsigned char fill = (si == 0) ? 0x5Au : 0xC3u;
      rz_arm(g_big_raw_a, sz);
      unsigned char *dst = g_big_raw_a + RZ_PAD;
      void *ret = cb_memset(dst, fill, sz);
      qa_sub(1);
      if (ret != (void *)dst) {
        ok = 0;
        fail_sz = sz;
        break;
      }
      for (size_t i = 0; i < sz; i++) {
        if (dst[i] != fill) {
          ok = 0;
          fail_sz = sz;
          fail_idx = i;
          break;
        }
      }
      if (ok && !rz_verify(g_big_raw_a, sz, NULL, NULL, NULL)) {
        ok = 0;
        fail_sz = sz;
      }
    }
    if (ok) {
      qa_check(1, "cb_memset",
               "large 32 KiB (CAPY_RING_BYTES) & 32 KiB+13 fills stay bounded",
               "verified 32768B (512x64B blocks) & 32781B (512x64B + 13B "
               "tail), redzones intact");
    } else {
      qa_check(0, "cb_memset",
               "large 32 KiB (CAPY_RING_BYTES) & 32 KiB+13 fills stay bounded",
               "failed at size=%zu index=%zu", fail_sz, fail_idx);
    }
  }
}

/* =========================================================================
 * SUITE 03: cb_memcpy — Vector Paths, Dual Misalignment & Source Integrity
 * ========================================================================= */

static void suite_03_memcpy(void) {
  unsigned char raw_dst[RZ_PAD + 384u + RZ_PAD];
  unsigned char raw_src[RZ_PAD + 384u + RZ_PAD];
  unsigned char src_snap[384u];
  unsigned char *dst = raw_dst + RZ_PAD;
  unsigned char *src = raw_src + RZ_PAD;

  /* 1. Return value contract */
  {
    const size_t lens[] = {0, 1, 15, 16, 17, 63, 64, 65, 129, 256};
    const size_t nlens = sizeof(lens) / sizeof(lens[0]);
    int ok = 1;
    for (size_t i = 0; i < 384u; i++)
      src[i] = pattern_byte(i, 1u);
    for (size_t i = 0; i < nlens; i++) {
      rz_arm(raw_dst, 384u);
      void *ret = cb_memcpy(dst, src, lens[i]);
      qa_sub(1);
      if (ret != (void *)dst) {
        ok = 0;
        break;
      }
    }
    qa_check(ok, "cb_memcpy",
             "returns original dst pointer across scalar/16B/64B paths",
             "verified %zu boundary lengths (0..256), return == dst (%p)",
             nlens, (void *)dst);
  }

  /* 2. Zero-length no-op */
  {
    rz_arm(raw_dst, 64u);
    memset(dst, 0x44, 64u);
    memset(src, 0x99, 64u);
    void *ret = cb_memcpy(dst, src, 0u);
    int ok = (ret == (void *)dst) && rz_verify(raw_dst, 64u, NULL, NULL, NULL);
    for (size_t i = 0; i < 64u && ok; i++) {
      qa_sub(1);
      if (dst[i] != 0x44u)
        ok = 0;
    }
    qa_check(ok, "cb_memcpy",
             "zero-length call (n=0) writes zero bytes and preserves redzones",
             "n=0 dst_sentinel=0x44 src=0x99 guards=%s",
             ok ? "intact" : "corrupted");
  }

  /* 3. Binary-safety: verbatim copy of all 256 byte values 0x00..0xFF */
  {
    rz_arm(raw_dst, 256u);
    rz_arm(raw_src, 256u);
    memset(dst, 0x55, 256u);
    for (size_t i = 0; i < 256u; i++)
      src[i] = (unsigned char)i;
    void *ret = cb_memcpy(dst, src, 256u);
    int ok = (ret == (void *)dst) && (memcmp(dst, src, 256u) == 0) &&
             rz_verify(raw_dst, 256u, NULL, NULL, NULL);
    qa_sub(256);
    qa_check(ok, "cb_memcpy",
             "binary-safe verbatim copy of full byte alphabet 0x00..0xFF",
             "256 distinct bytes (incl. embedded 0x00 & 0xFF) copied exact, "
             "guards=intact");
  }

  /* 4. Exhaustive length sweep n=0..260 with non-repeating pattern */
  {
    int ok = 1;
    char diag[192] = {0};
    for (size_t n = 0; n <= 260u && ok; n++) {
      rz_arm(raw_dst, 300u);
      rz_arm(raw_src, 300u);
      memset(dst, 0x77, 300u);
      for (size_t i = 0; i < 300u; i++) {
        src[i] = pattern_byte(i, (uint32_t)n);
        src_snap[i] = src[i];
      }
      void *ret = cb_memcpy(dst, src, n);
      qa_sub(1);
      if (ret != (void *)dst) {
        snprintf(diag, sizeof(diag), "n=%zu: return ptr mismatch", n);
        ok = 0;
        break;
      }
      if (n > 0 && memcmp(dst, src_snap, n) != 0) {
        size_t pos = 0;
        while (pos < n && dst[pos] == src_snap[pos])
          pos++;
        snprintf(diag, sizeof(diag),
                 "n=%zu: payload diff at [%zu] got=0x%02x want=0x%02x", n, pos,
                 dst[pos], src_snap[pos]);
        ok = 0;
        break;
      }
      for (size_t i = n; i < 300u && ok; i++) {
        if (dst[i] != 0x77u) {
          snprintf(diag, sizeof(diag), "n=%zu: dst overrun at [%zu]=0x%02x", n,
                   i, dst[i]);
          ok = 0;
          break;
        }
      }
      if (ok && memcmp(src, src_snap, 300u) != 0) {
        snprintf(diag, sizeof(diag), "n=%zu: source buffer was mutated", n);
        ok = 0;
      }
      if (ok && (!rz_verify(raw_dst, 300u, NULL, NULL, NULL) ||
                 !rz_verify(raw_src, 300u, NULL, NULL, NULL))) {
        snprintf(diag, sizeof(diag), "n=%zu: redzone corrupted", n);
        ok = 0;
      }
    }
    if (ok) {
      qa_check(1, "cb_memcpy",
               "exhaustive length sweep n=0..260 with unique per-byte pattern",
               "261 lengths verified (catches NEON lane swaps/aliasing); "
               "source immutable, sentinels & redzones intact");
    } else {
      qa_check(0, "cb_memcpy",
               "exhaustive length sweep n=0..260 with unique per-byte pattern",
               "%s", diag);
    }
  }

  /* 5. Dual misalignment matrix: dst_off 0..15 x src_off 0..15 x 13 lengths */
  {
    const size_t lens[] = {1,  7,  15, 16, 17,  31, 32,
                           63, 64, 65, 127, 128, 131};
    const size_t nlens = sizeof(lens) / sizeof(lens[0]);
    int ok = 1;
    uint64_t cases = 0;
    char diag[192] = {0};

    for (size_t i = 0; i < 384u; i++) {
      src[i] = pattern_byte(i, 77u);
      src_snap[i] = src[i];
    }
    rz_arm(raw_src, 384u);

    for (size_t doff = 0; doff < 16u && ok; doff++) {
      for (size_t soff = 0; soff < 16u && ok; soff++) {
        for (size_t li = 0; li < nlens && ok; li++) {
          size_t n = lens[li];
          rz_arm(raw_dst, 384u);
          memset(dst, 0x5E, 384u);
          void *ret = cb_memcpy(dst + doff, src + soff, n);
          cases++;
          qa_sub(1);
          if (ret != (void *)(dst + doff)) {
            snprintf(diag, sizeof(diag), "doff=%zu soff=%zu n=%zu: bad ret",
                     doff, soff, n);
            ok = 0;
            break;
          }
          if (memcmp(dst + doff, src_snap + soff, n) != 0) {
            snprintf(diag, sizeof(diag),
                     "doff=%zu soff=%zu n=%zu: payload mismatch", doff, soff,
                     n);
            ok = 0;
            break;
          }
          for (size_t i = 0; i < doff; i++) {
            if (dst[i] != 0x5Eu) {
              snprintf(diag, sizeof(diag),
                       "doff=%zu soff=%zu n=%zu: underflow at [%zu]", doff,
                       soff, n, i);
              ok = 0;
              break;
            }
          }
          for (size_t i = doff + n; i < 384u && ok; i++) {
            if (dst[i] != 0x5Eu) {
              snprintf(diag, sizeof(diag),
                       "doff=%zu soff=%zu n=%zu: overrun at [%zu]", doff, soff,
                       n, i);
              ok = 0;
              break;
            }
          }
          if (ok && !rz_verify(raw_dst, 384u, NULL, NULL, NULL)) {
            snprintf(diag, sizeof(diag), "doff=%zu soff=%zu n=%zu: bad redzone",
                     doff, soff, n);
            ok = 0;
          }
        }
      }
    }
    if (ok && memcmp(src, src_snap, 384u) != 0) {
      snprintf(diag, sizeof(diag), "source buffer mutated during matrix");
      ok = 0;
    }
    if (ok) {
      qa_check(1, "cb_memcpy",
               "dual-misalignment cross-product (16 dst x 16 src x 13 lengths)",
               "%" PRIu64 "/%" PRIu64
               " unaligned vector/scalar pairs exact, zero overrun/mutation",
               cases, cases);
    } else {
      qa_check(0, "cb_memcpy",
               "dual-misalignment cross-product (16 dst x 16 src x 13 lengths)",
               "%s", diag);
    }
  }

  /* 6. Large proxy-chunk (4 KiB) & full-ring (32 KiB) transfers */
  {
    const size_t sizes[] = {CAPY_BUF_BYTES_CONST, CAPY_BUF_BYTES_CONST + 3u,
                            CAPY_RING_BYTES_CONST,
                            CAPY_RING_BYTES_CONST + 3u};
    int ok = 1;
    size_t fail_sz = 0;
    for (size_t si = 0; si < 4u && ok; si++) {
      size_t sz = sizes[si];
      rz_arm(g_big_raw_a, sz);
      rz_arm(g_big_raw_b, sz);
      unsigned char *d = g_big_raw_a + RZ_PAD;
      unsigned char *s = g_big_raw_b + RZ_PAD;
      memset(d, 0x00, sz);
      for (size_t i = 0; i < sz; i++)
        s[i] = pattern_byte(i, (uint32_t)(si + 10u));
      void *ret = cb_memcpy(d, s, sz);
      qa_sub(1);
      if (ret != (void *)d || memcmp(d, s, sz) != 0 ||
          !rz_verify(g_big_raw_a, sz, NULL, NULL, NULL) ||
          !rz_verify(g_big_raw_b, sz, NULL, NULL, NULL)) {
        ok = 0;
        fail_sz = sz;
      }
    }
    if (ok) {
      qa_check(1, "cb_memcpy",
               "large proxy transfers (4096, 4099, 32768, 32771 bytes)",
               "4 large transfers exact byte-for-byte with 64B redzones "
               "intact");
    } else {
      qa_check(0, "cb_memcpy",
               "large proxy transfers (4096, 4099, 32768, 32771 bytes)",
               "mismatch or redzone violation at size=%zu", fail_sz);
    }
  }
}

/* =========================================================================
 * SUITE 04: cb_strlen, cb_strcmp, cb_streq, cb_strncmp_n
 * ========================================================================= */

static void suite_04_strings(void) {
  /* 1. cb_strlen canonical, embedded NUL, all 255 non-NUL bytes, 4 KiB */
  {
    const char emb[] = {'a', 'b', 'c', '\0', 'd', 'e', 'f', '\0'};
    char all255[256];
    for (size_t i = 0; i < 255u; i++)
      all255[i] = (char)(i + 1u);
    all255[255] = '\0';

    char *long4k = (char *)g_big_stream_in;
    memset(long4k, 'Q', CAPY_BUF_BYTES_CONST);
    long4k[CAPY_BUF_BYTES_CONST] = '\0';

    size_t l0 = cb_strlen("");
    size_t l1 = cb_strlen("a");
    size_t l8 = cb_strlen("capybara");
    size_t le = cb_strlen(emb);
    size_t la = cb_strlen(all255);
    size_t l4 = cb_strlen(long4k);
    qa_sub(6);
    qa_check(l0 == 0 && l1 == 1 && l8 == 8 && le == 3 && la == 255 &&
                 l4 == CAPY_BUF_BYTES_CONST,
             "cb_strlen",
             "empty, canonical, embedded-NUL, full 0x01..0xFF, and 4 KiB",
             "\"\"=%zu \"a\"=%zu \"capybara\"=%zu emb=%zu all(0x01..0xFF)=%zu "
             "4KiB=%zu",
             l0, l1, l8, le, la, l4);
  }

  /* 2. cb_strlen exhaustive lengths 0..512 across unaligned offsets 0..15 */
  {
    char sbuf[544];
    int ok = 1;
    uint64_t count = 0;
    size_t fail_off = 0, fail_len = 0, fail_got = 0;
    for (size_t off = 0; off < 16u && ok; off++) {
      for (size_t len = 0; len <= 512u && ok; len++) {
        memset(sbuf + off, 'x', len);
        sbuf[off + len] = '\0';
        size_t got = cb_strlen(sbuf + off);
        count++;
        qa_sub(1);
        if (got != len) {
          ok = 0;
          fail_off = off;
          fail_len = len;
          fail_got = got;
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_strlen",
               "exhaustive lengths 0..512 across unaligned offsets 0..15",
               "%" PRIu64 " offset/length pairs exact", count);
    } else {
      qa_check(0, "cb_strlen",
               "exhaustive lengths 0..512 across unaligned offsets 0..15",
               "off=%zu len=%zu got=%zu", fail_off, fail_len, fail_got);
    }
  }

  /* 3. cb_strcmp equality, ordering, 512B common prefix, aliasing & antisym */
  {
    struct {
      const char *a;
      const char *b;
      int want_sgn;
    } cases[] = {
        {"", "", 0},
        {"abc", "abc", 0},
        {"capybara", "capybara", 0},
        {"abc", "abd", -1},
        {"abd", "abc", 1},
        {"ab", "abc", -1},
        {"abc", "ab", 1},
        {"", "a", -1},
        {"a", "", 1},
        {"a", "b", -1},
        {"capybara-0", "capybara-1", -1},
        {"capybara-9", "capybara-1", 1},
    };
    const size_t nc = sizeof(cases) / sizeof(cases[0]);
    int ok = 1;
    size_t bad_i = 0;
    int got_ab = 0, got_ba = 0;
    for (size_t i = 0; i < nc; i++) {
      int r1 = cb_strcmp(cases[i].a, cases[i].b);
      int r2 = cb_strcmp(cases[i].b, cases[i].a);
      int ref = strcmp(cases[i].a, cases[i].b);
      qa_sub(3);
      if (sgn_int(r1) != cases[i].want_sgn || sgn_int(r1) != sgn_int(ref) ||
          r1 != -r2) {
        ok = 0;
        bad_i = i;
        got_ab = r1;
        got_ba = r2;
        break;
      }
    }

    char lp_a[520], lp_b[520];
    memset(lp_a, 'M', 512);
    memset(lp_b, 'M', 512);
    lp_a[512] = 'a';
    lp_b[512] = 'z';
    lp_a[513] = '\0';
    lp_b[513] = '\0';
    int lp_r = cb_strcmp(lp_a, lp_b);
    int self_r = cb_strcmp(lp_a, lp_a);
    qa_sub(2);
    if (lp_r != ('a' - 'z') || self_r != 0)
      ok = 0;

    if (ok) {
      qa_check(1, "cb_strcmp",
               "equality, ordering, 512B common prefix, aliasing & antisymmetry",
               "%zu pairs + 512B-prefix diff (%d) + self-alias (%d) matched "
               "strcmp & exact antisymmetry",
               nc, lp_r, self_r);
    } else {
      qa_check(0, "cb_strcmp",
               "equality, ordering, 512B common prefix, aliasing & antisymmetry",
               "case[%zu]: cmp(a,b)=%d cmp(b,a)=%d lp=%d self=%d", bad_i,
               got_ab, got_ba, lp_r, self_r);
    }
  }

  /* 4. cb_strcmp full unsigned byte comparison matrix (0..255 vs key anchors) */
  {
    const unsigned char anchors[] = {0x00u, 0x01u, 0x7Fu, 0x80u, 0xFEu, 0xFFu};
    const size_t na = sizeof(anchors) / sizeof(anchors[0]);
    int ok = 1;
    uint64_t checked = 0;
    unsigned bad_a = 0, bad_b = 0;
    int bad_got = 0, bad_want = 0;

    for (size_t ai = 0; ai < na && ok; ai++) {
      char sa[2] = {(char)anchors[ai], '\0'};
      for (unsigned b = 0; b < 256u && ok; b++) {
        char sb[2] = {(char)b, '\0'};
        int got = cb_strcmp(sa, sb);
        int want = (int)anchors[ai] - (int)b;
        checked++;
        qa_sub(1);
        if (got != want) {
          ok = 0;
          bad_a = anchors[ai];
          bad_b = b;
          bad_got = got;
          bad_want = want;
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_strcmp",
               "unsigned byte ordering matrix (6 anchors x all 256 bytes)",
               "%" PRIu64 "/1536 exact unsigned diffs matched (int)a-(int)b "
               "(0x7F<0x80, 0x01<0xFF)",
               checked);
    } else {
      qa_check(0, "cb_strcmp",
               "unsigned byte ordering matrix (6 anchors x all 256 bytes)",
               "0x%02x vs 0x%02x: got %d expected %d", bad_a, bad_b, bad_got,
               bad_want);
    }
  }

  /* 5. cb_streq strict boolean return {0, 1} */
  {
    const char hi_a[] = {(char)0x80, (char)0xFE, '\0'};
    const char hi_b[] = {(char)0x80, (char)0xFF, '\0'};
    int r_eq1 = cb_streq("capybara", "capybara");
    int r_eq2 = cb_streq("", "");
    int r_eq3 = cb_streq(hi_a, hi_a);
    int r_ne1 = cb_streq("capybara", "capybar");
    int r_ne2 = cb_streq("capybar", "capybara");
    int r_ne3 = cb_streq("Xapybara", "capybara");
    int r_ne4 = cb_streq("capybarX", "capybara");
    int r_ne5 = cb_streq("", "a");
    int r_ne6 = cb_streq(hi_a, hi_b);
    qa_sub(9);
    int ok = (r_eq1 == 1) && (r_eq2 == 1) && (r_eq3 == 1) && (r_ne1 == 0) &&
             (r_ne2 == 0) && (r_ne3 == 0) && (r_ne4 == 0) && (r_ne5 == 0) &&
             (r_ne6 == 0);
    qa_check(ok, "cb_streq",
             "returns strictly 1 on equality and strictly 0 on any mismatch",
             "eq={%d,%d,%d} ne={%d,%d,%d,%d,%d,%d} (first/last/prefix/"
             "high-bit diff)",
             r_eq1, r_eq2, r_eq3, r_ne1, r_ne2, r_ne3, r_ne4, r_ne5, r_ne6);
  }

  /* 6. cb_strncmp_n boundaries: n=0, n-1, n, prefix, non-NUL, SIZE_MAX */
  {
    const char non_nul_a[4] = {'p', 'i', 'n', 'g'};
    const char non_nul_b[4] = {'p', 'i', 'n', 'g'};
    int r_zero = cb_strncmp_n("abcdef", "xyz123", 0);
    int r_eq3 = cb_strncmp_n("abcdef", "abcxyz", 3);
    int r_ne4 = cb_strncmp_n("abcdef", "abcxyz", 4);
    int r_ne6 = cb_strncmp_n("abcdef", "abcxyz", 6);
    int r_pre2 = cb_strncmp_n("ab", "abc", 2);
    int r_pre3 = cb_strncmp_n("ab", "abc", 3);
    int r_nonul = cb_strncmp_n(non_nul_a, non_nul_b, 4);
    int r_max_eq = cb_strncmp_n("docker.sock", "docker.sock", SIZE_MAX);
    int r_max_ne = cb_strncmp_n("docker.sock", "docker.socK", SIZE_MAX);
    qa_sub(9);
    int ok = (r_zero == 0) && (r_eq3 == 0) && (r_ne4 == ('d' - 'x')) &&
             (r_ne6 == ('d' - 'x')) && (r_pre2 == 0) && (r_pre3 == -'c') &&
             (r_nonul == 0) && (r_max_eq == 0) && (r_max_ne == ('k' - 'K'));
    qa_check(ok, "cb_strncmp_n",
             "clamping at n=0, exact n, non-NUL n-byte buffer, prefix, "
             "SIZE_MAX",
             "n=0:%d n=3:%d n=4:%d pre(2/3):%d/%d non-NUL(4):%d "
             "SIZE_MAX:%d/%d",
             r_zero, r_eq3, r_ne4, r_pre2, r_pre3, r_nonul, r_max_eq,
             r_max_ne);
  }

  /* 7. cb_strncmp_n stops at NUL before n & unsigned ordering */
  {
    const char a[] = {'a', 'b', '\0', 'X', 'X', 'X'};
    const char b[] = {'a', 'b', '\0', 'Y', 'Y', 'Y'};
    const char u7f[] = {(char)0x7F, 'a', '\0'};
    const char u80[] = {(char)0x80, 'a', '\0'};
    int r_nul = cb_strncmp_n(a, b, 6);
    int r_uns = cb_strncmp_n(u7f, u80, 1);
    int r_uns0 = cb_strncmp_n(u7f, u80, 0);
    qa_sub(3);
    int ok = (r_nul == 0) && (r_uns == -1) && (r_uns0 == 0);
    qa_check(ok, "cb_strncmp_n",
             "terminates at NUL before n and compares bytes unsigned",
             "\"ab\\0XXX\" vs \"ab\\0YYY\" (n=6)=%d | 0x7f vs 0x80 "
             "(n=1)=%d | (n=0)=%d",
             r_nul, r_uns, r_uns0);
  }
}

/* =========================================================================
 * SUITE 05: cb_strlcpy — Bounded Copy, Truncation & Guard Safety
 * ========================================================================= */

static void suite_05_strlcpy(void) {
  unsigned char raw[RZ_PAD + 128u + RZ_PAD];
  char *buf = (char *)(raw + RZ_PAD);

  /* 1. cap == 0 writes zero bytes */
  {
    rz_arm(raw, 32u);
    memset(buf, '#', 32u);
    size_t n = cb_strlcpy(buf, "capybara", 0u);
    int untouched = (buf[0] == '#' && buf[1] == '#');
    int rz_ok = rz_verify(raw, 32u, NULL, NULL, NULL);
    qa_sub(3);
    qa_check(n == 0u && untouched && rz_ok, "cb_strlcpy",
             "cap=0 returns 0 and writes zero bytes",
             "ret=%zu dst[0]=0x%02x (expected '#'=0x23) guards=%s", n,
             (unsigned char)buf[0], rz_ok ? "intact" : "corrupted");
  }

  /* 2. cap == 1 writes only NUL terminator */
  {
    rz_arm(raw, 32u);
    memset(buf, '#', 32u);
    size_t n = cb_strlcpy(buf, "capybara", 1u);
    int ok = (n == 0u) && (buf[0] == '\0') && (buf[1] == '#') &&
             rz_verify(raw, 32u, NULL, NULL, NULL);
    qa_sub(4);
    qa_check(ok, "cb_strlcpy",
             "cap=1 returns 0, writes NUL at dst[0], leaves dst[1..] intact",
             "ret=%zu dst[0]=0x%02x dst[1]=0x%02x ('#')", n,
             (unsigned char)buf[0], (unsigned char)buf[1]);
  }

  /* 3. Exhaustive cap=1..20 sweep over "capybara" (len 8) */
  {
    const char *src = "capybara";
    const size_t slen = 8u;
    int ok = 1;
    char diag[192] = {0};

    for (size_t cap = 1u; cap <= 20u && ok; cap++) {
      rz_arm(raw, 32u);
      memset(buf, '#', 32u);
      size_t got = cb_strlcpy(buf, src, cap);
      size_t want_len = (slen < cap - 1u) ? slen : (cap - 1u);
      qa_sub(1);
      if (got != want_len) {
        snprintf(diag, sizeof(diag), "cap=%zu: ret=%zu expected %zu", cap, got,
                 want_len);
        ok = 0;
        break;
      }
      if (buf[want_len] != '\0') {
        snprintf(diag, sizeof(diag), "cap=%zu: missing NUL at buf[%zu]", cap,
                 want_len);
        ok = 0;
        break;
      }
      if (want_len > 0 && memcmp(buf, src, want_len) != 0) {
        snprintf(diag, sizeof(diag), "cap=%zu: prefix mismatch", cap);
        ok = 0;
        break;
      }
      for (size_t i = want_len + 1u; i < 32u; i++) {
        if (buf[i] != '#') {
          snprintf(diag, sizeof(diag),
                   "cap=%zu: wrote past NUL at buf[%zu]=0x%02x", cap, i,
                   (unsigned char)buf[i]);
          ok = 0;
          break;
        }
      }
      if (ok && !rz_verify(raw, 32u, NULL, NULL, NULL)) {
        snprintf(diag, sizeof(diag), "cap=%zu: redzone corrupted", cap);
        ok = 0;
      }
    }
    if (ok) {
      qa_check(1, "cb_strlcpy",
               "exhaustive cap=1..20 truncation, exact-fit (cap=9) & copied "
               "length",
               "20 capacities verified (cap 1..8 truncated to cap-1; cap 9 "
               "exact fit; cap 10..20 bounded); zero writes past NUL");
    } else {
      qa_check(0, "cb_strlcpy",
               "exhaustive cap=1..20 truncation, exact-fit (cap=9) & copied "
               "length",
               "%s", diag);
    }
  }

  /* 4. Empty source, embedded NUL, and UTF-8 multibyte bytes */
  {
    const char emb[] = {'k', 'v', '\0', 'Z', 'Z', '\0'};
    const char *zh = "\xe5\xae\x88\xe6\x8a\xa4"; /* UTF-8 6 bytes */
    int ok = 1;

    rz_arm(raw, 32u);
    memset(buf, '#', 32u);
    size_t r0 = cb_strlcpy(buf, "", 0u);
    if (r0 != 0u || buf[0] != '#')
      ok = 0;
    size_t r1 = cb_strlcpy(buf, "", 1u);
    if (r1 != 0u || buf[0] != '\0' || buf[1] != '#')
      ok = 0;
    memset(buf, '#', 32u);
    size_t re = cb_strlcpy(buf, emb, 16u);
    if (re != 2u || strcmp(buf, "kv") != 0 || buf[3] != '#')
      ok = 0;
    memset(buf, '#', 32u);
    size_t rz = cb_strlcpy(buf, zh, 16u);
    if (rz != 6u || memcmp(buf, zh, 7u) != 0 || buf[7] != '#')
      ok = 0;
    if (!rz_verify(raw, 32u, NULL, NULL, NULL))
      ok = 0;
    qa_sub(5);
    qa_check(ok, "cb_strlcpy",
             "empty source, embedded-NUL termination, and high-bit UTF-8 bytes",
             "empty(0/1)=%zu/%zu emb_nul=%zu utf8=%zu/6B guards=intact", r0,
             r1, re, rz);
  }

  /* 5. CAPY_HOME_MAX (1024B) path exact-fit and overflow truncation */
  {
    unsigned char raw_path[RZ_PAD + CAPY_HOME_MAX_CONST + RZ_PAD];
    char long_src[CAPY_HOME_MAX_CONST + 200u];
    char *pdst = (char *)(raw_path + RZ_PAD);

    for (size_t i = 0; i < sizeof(long_src) - 1u; i++)
      long_src[i] = (char)('a' + (i % 26u));
    long_src[sizeof(long_src) - 1u] = '\0';

    rz_arm(raw_path, CAPY_HOME_MAX_CONST);
    size_t n_over = cb_strlcpy(pdst, long_src, CAPY_HOME_MAX_CONST);
    int over_ok = (n_over == CAPY_HOME_MAX_CONST - 1u) &&
                  (pdst[CAPY_HOME_MAX_CONST - 1u] == '\0') &&
                  (memcmp(pdst, long_src, CAPY_HOME_MAX_CONST - 1u) == 0) &&
                  rz_verify(raw_path, CAPY_HOME_MAX_CONST, NULL, NULL, NULL);

    long_src[CAPY_HOME_MAX_CONST - 1u] = '\0';
    rz_arm(raw_path, CAPY_HOME_MAX_CONST);
    size_t n_exact = cb_strlcpy(pdst, long_src, CAPY_HOME_MAX_CONST);
    int exact_ok = (n_exact == CAPY_HOME_MAX_CONST - 1u) &&
                   (pdst[CAPY_HOME_MAX_CONST - 1u] == '\0') &&
                   (memcmp(pdst, long_src, CAPY_HOME_MAX_CONST - 1u) == 0) &&
                   rz_verify(raw_path, CAPY_HOME_MAX_CONST, NULL, NULL, NULL);
    qa_sub(2);
    qa_check(over_ok && exact_ok, "cb_strlcpy",
             "CAPY_HOME_MAX (1024B) path exact-fit and overflow truncation",
             "overflow_ret=%zu exact_ret=%zu cap=%u redzones=intact", n_over,
             n_exact, CAPY_HOME_MAX_CONST);
  }
}

/* =========================================================================
 * SUITE 06: cb_utoa & cb_atou — Decimal Formatting, Parsing & Bijection
 * ========================================================================= */

static void suite_06_numbers(void) {
  unsigned char raw[RZ_PAD + 32u + RZ_PAD];
  char *buf = (char *)(raw + RZ_PAD);

  /* 1. cb_utoa zero, small transitions, and unaligned destination offsets */
  {
    const uint64_t vals[] = {0,   1,   2,   9,    10,   11,  99,
                             100, 101, 999, 1000, 2375, 4096};
    const size_t nv = sizeof(vals) / sizeof(vals[0]);
    int ok = 1;
    char diag[160] = {0};
    for (size_t off = 0; off < 8u && ok; off++) {
      for (size_t i = 0; i < nv && ok; i++) {
        char expect[32];
        snprintf(expect, sizeof(expect), "%" PRIu64, vals[i]);
        rz_arm(raw, 32u);
        size_t n = cb_utoa(vals[i], buf + off);
        qa_sub(1);
        if (n != strlen(expect) || strcmp(buf + off, expect) != 0 ||
            !rz_verify(raw, 32u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag),
                   "off=%zu v=%" PRIu64 ": got \"%s\" (len %zu), want \"%s\"",
                   off, vals[i], buf + off, n, expect);
          ok = 0;
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_utoa",
               "zero, small decimal carries & unaligned dst offsets 0..7",
               "%zu values x 8 alignments (%zu checks) matched snprintf", nv,
               nv * 8u);
    } else {
      qa_check(0, "cb_utoa",
               "zero, small decimal carries & unaligned dst offsets 0..7",
               "%s", diag);
    }
  }

  /* 2. cb_utoa every power of 10 (10^0..10^19) and 10^k +/- 1 */
  {
    int ok = 1;
    uint64_t p10 = 1ULL;
    uint64_t tested = 0;
    char diag[160] = {0};
    for (int exp = 0; exp <= 19 && ok; exp++) {
      uint64_t tri[3];
      size_t cnt = 0;
      if (p10 > 0)
        tri[cnt++] = p10 - 1ULL;
      tri[cnt++] = p10;
      if (p10 < UINT64_MAX)
        tri[cnt++] = p10 + 1ULL;
      for (size_t k = 0; k < cnt; k++) {
        char expect[32];
        snprintf(expect, sizeof(expect), "%" PRIu64, tri[k]);
        rz_arm(raw, 21u);
        size_t n = cb_utoa(tri[k], buf);
        tested++;
        qa_sub(1);
        if (n != strlen(expect) || strcmp(buf, expect) != 0 ||
            !rz_verify(raw, 21u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag),
                   "10^%d neighbor %" PRIu64 ": got \"%s\" (%zu) want \"%s\"",
                   exp, tri[k], buf, n, expect);
          ok = 0;
          break;
        }
      }
      if (exp < 19)
        p10 *= 10ULL;
    }
    if (ok) {
      qa_check(1, "cb_utoa",
               "all powers of 10 (10^0..10^19) and 10^k +/- 1 neighbors",
               "%" PRIu64
               " decade-boundary values exact (1..20 digits) in 21B buffer",
               tested);
    } else {
      qa_check(0, "cb_utoa",
               "all powers of 10 (10^0..10^19) and 10^k +/- 1 neighbors",
               "%s", diag);
    }
  }

  /* 3. cb_utoa power-of-2 limits & UINT64_MAX strict 21-byte contract */
  {
    const uint64_t vals[] = {
        255ULL,
        256ULL,
        65535ULL,
        65536ULL,
        2147483647ULL,
        2147483648ULL,
        4294967295ULL,
        4294967296ULL,
        9223372036854775807ULL,
        9223372036854775808ULL,
        UINT64_MAX - 1ULL,
        UINT64_MAX,
    };
    const size_t nv = sizeof(vals) / sizeof(vals[0]);
    int ok = 1;
    char diag[160] = {0};
    for (size_t i = 0; i < nv; i++) {
      char expect[32];
      snprintf(expect, sizeof(expect), "%" PRIu64, vals[i]);
      rz_arm(raw, 21u);
      size_t n = cb_utoa(vals[i], buf);
      qa_sub(1);
      if (n != strlen(expect) || strcmp(buf, expect) != 0 ||
          buf[n] != '\0' || !rz_verify(raw, 21u, NULL, NULL, NULL)) {
        snprintf(diag, sizeof(diag),
                 "v=%" PRIu64 ": got \"%s\" (%zu) want \"%s\" (or redzone hit)",
                 vals[i], buf, n, expect);
        ok = 0;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_utoa",
               "integer bit-width limits & UINT64_MAX within strict 21B buffer",
               "%zu limits (2^8..2^64-1=\"18446744073709551615\", len=20+NUL); "
               "buf[-1] & buf[21] untouched",
               nv);
    } else {
      qa_check(0, "cb_utoa",
               "integer bit-width limits & UINT64_MAX within strict 21B buffer",
               "%s", diag);
    }
  }

  /* 4. cb_atou canonical values, long leading zeros, UINT64_MAX & mod-2^64 */
  {
    char zeros100[112];
    memset(zeros100, '0', 100);
    memcpy(zeros100 + 100, "2375", 5);

    struct {
      const char *in;
      uint64_t want;
    } cases[] = {
        {"0", 0ULL},
        {"00000", 0ULL},
        {"000042", 42ULL},
        {zeros100, 2375ULL},
        {"1", 1ULL},
        {"2375", 2375ULL},
        {"4096", 4096ULL},
        {"65535", 65535ULL},
        {"4294967295", 4294967295ULL},
        {"9223372036854775807", 9223372036854775807ULL},
        {"18446744073709551615", UINT64_MAX},
        {"18446744073709551616", 0ULL}, /* documented wrap mod 2^64 */
        {"18446744073709551617", 1ULL},
    };
    const size_t nc = sizeof(cases) / sizeof(cases[0]);
    int ok = 1;
    size_t bad = 0;
    uint64_t bad_got = 0;
    for (size_t i = 0; i < nc; i++) {
      uint64_t got = cb_atou(cases[i].in);
      qa_sub(1);
      if (got != cases[i].want) {
        ok = 0;
        bad = i;
        bad_got = got;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_atou",
               "canonical decimals, 100-leading-zeros, UINT64_MAX & mod-2^64",
               "%zu inputs exact (0, 100x'0'+2375->2375, UINT64_MAX, "
               "2^64->0, 2^64+1->1)",
               nc);
    } else {
      qa_check(0, "cb_atou",
               "canonical decimals, 100-leading-zeros, UINT64_MAX & mod-2^64",
               "input[%zu] \"%s\" -> %" PRIu64 ", expected %" PRIu64, bad,
               cases[bad].in, bad_got, cases[bad].want);
    }
  }

  /* 5. cb_atou delimiter stopping & ASCII '/' (0x2F) / ':' (0x3A) fences */
  {
    struct {
      const char *in;
      uint64_t want;
    } cases[] = {
        {"2375\n", 2375ULL},
        {"2375\r\n", 2375ULL},
        {"2375 ", 2375ULL},
        {"2375abc", 2375ULL},
        {"42/99", 42ULL}, /* '/' = '0' - 1 = 0x2F */
        {"42:99", 42ULL}, /* ':' = '9' + 1 = 0x3A */
        {"/123", 0ULL},
        {":123", 0ULL},
        {"999\t1", 999ULL},
    };
    const size_t nc = sizeof(cases) / sizeof(cases[0]);
    int ok = 1;
    size_t bad = 0;
    uint64_t bad_got = 0;
    for (size_t i = 0; i < nc; i++) {
      uint64_t got = cb_atou(cases[i].in);
      qa_sub(1);
      if (got != cases[i].want) {
        ok = 0;
        bad = i;
        bad_got = got;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_atou",
               "stops at first non-digit incl. ASCII fences '/' (0x2F) & ':' "
               "(0x3A)",
               "%zu delimiter/fence cases exact (\\n, \\r\\n, alpha, '/', "
               "':', '\\t')",
               nc);
    } else {
      qa_check(0, "cb_atou",
               "stops at first non-digit incl. ASCII fences '/' (0x2F) & ':' "
               "(0x3A)",
               "case[%zu] got %" PRIu64 " want %" PRIu64, bad, bad_got,
               cases[bad].want);
    }
  }

  /* 6. cb_atou non-digit prefixes return 0 */
  {
    const char hi80[] = {(char)0x80, '5', '\0'};
    const char hiff[] = {(char)0xFF, '9', '\0'};
    const char *inputs[] = {"", " ", " 42", "-1", "+42", "abc", hi80, hiff};
    const size_t nc = sizeof(inputs) / sizeof(inputs[0]);
    int ok = 1;
    size_t bad = 0;
    uint64_t bad_got = 0;
    for (size_t i = 0; i < nc; i++) {
      uint64_t got = cb_atou(inputs[i]);
      qa_sub(1);
      if (got != 0ULL) {
        ok = 0;
        bad = i;
        bad_got = got;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_atou",
               "non-digit prefixes (empty, space, sign, alpha, high-bit) "
               "return 0",
               "%zu non-digit prefixes all yielded 0", nc);
    } else {
      qa_check(0, "cb_atou",
               "non-digit prefixes (empty, space, sign, alpha, high-bit) "
               "return 0",
               "case[%zu] yielded %" PRIu64 ", expected 0", bad, bad_got);
    }
  }

  /* 7. Bijection: cb_atou(cb_utoa(v)) == v over 10,000 PRNG values */
  {
    uint64_t st = opt_seed ^ 0x9E3779B97F4A7C15ULL;
    const int iters = 10000;
    int ok = 1;
    uint64_t bad_v = 0, bad_rt = 0;
    for (int i = 0; i < iters; i++) {
      unsigned shift = (unsigned)(rng_next(&st) % 64ULL);
      uint64_t v = rng_next(&st) >> shift;
      rz_arm(raw, 21u);
      size_t n = cb_utoa(v, buf);
      uint64_t rt = cb_atou(buf);
      qa_sub(1);
      if (rt != v || n == 0u || n > 20u || buf[n] != '\0' ||
          !rz_verify(raw, 21u, NULL, NULL, NULL)) {
        ok = 0;
        bad_v = v;
        bad_rt = rt;
        break;
      }
    }
    if (ok) {
      qa_check(1, "cb_utoa/cb_atou",
               "10,000-sample deterministic round-trip bijection across 0..64b",
               "10000/10000 values satisfied cb_atou(cb_utoa(v)) == v, 21B "
               "bounds intact");
    } else {
      qa_check(0, "cb_utoa/cb_atou",
               "10,000-sample deterministic round-trip bijection across 0..64b",
               "v=%" PRIu64 " round-tripped to %" PRIu64, bad_v, bad_rt);
    }
  }
}

/* =========================================================================
 * SUITE 07: cb_ring_* — Core FIFO, Multi-Capacity & Buffer Integrity
 * ========================================================================= */

static void suite_07_ring_core(void) {
  unsigned char raw_store[RZ_PAD + 64u + RZ_PAD];
  unsigned char *storage = raw_store + RZ_PAD;
  unsigned char out[128];
  struct ring r;

  /* 1. cb_ring_init initializes all fields and clears dirty state */
  {
    r.buf = NULL;
    r.cap = 0xDEADBEEFu;
    r.mask = 0xCAFEBABEu;
    r.head = 12345u;
    r.tail = 67890u;
    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);
    int ok = (r.buf == storage) && (r.cap == 64u) && (r.mask == 63u) &&
             (r.head == 0u) && (r.tail == 0u) &&
             (cb_ring_readable(&r) == 0u) && (cb_ring_writable(&r) == 64u);
    qa_sub(7);
    qa_check(ok, "cb_ring_init",
             "initializes buf/cap/mask/head/tail and clears dirty fields",
             "buf=%p cap=%u mask=0x%x head=%u tail=%u readable=%u writable=%u",
             (void *)r.buf, r.cap, r.mask, r.head, r.tail,
             cb_ring_readable(&r), cb_ring_writable(&r));
  }

  /* 2. Basic FIFO round-trip & conservation law (readable + writable == cap) */
  {
    cb_ring_init(&r, storage, 64u);
    uint32_t w = cb_ring_put(&r, "hello", 5u);
    uint32_t rd1 = cb_ring_readable(&r);
    uint32_t wr1 = cb_ring_writable(&r);
    memset(out, 0xCC, sizeof(out));
    uint32_t g = cb_ring_get(&r, out, sizeof(out));
    uint32_t rd2 = cb_ring_readable(&r);
    uint32_t wr2 = cb_ring_writable(&r);
    int ok = (w == 5u) && (rd1 == 5u) && (wr1 == 59u) && (g == 5u) &&
             (memcmp(out, "hello", 5u) == 0) && (out[5] == 0xCCu) &&
             (rd2 == 0u) && (wr2 == 64u) &&
             rz_verify(raw_store, 64u, NULL, NULL, NULL);
    qa_sub(9);
    qa_check(ok, "cb_ring_put/get",
             "basic FIFO round-trip, dst bounding & readable+writable==cap",
             "put=%u (rd=%u wr=%u) -> get=%u (rd=%u wr=%u) dst[5]=0x%02x", w,
             rd1, wr1, g, rd2, wr2, out[5]);
  }

  /* 3. Zero-length put/get/advance are strict no-ops */
  {
    cb_ring_init(&r, storage, 64u);
    cb_ring_put(&r, "abc", 3u);
    uint32_t h0 = r.head, t0 = r.tail;
    uint32_t p0 = cb_ring_put(&r, "xyz", 0u);
    uint32_t g0 = cb_ring_get(&r, out, 0u);
    cb_ring_advance_tail(&r, 0u);
    cb_ring_advance_head(&r, 0u);
    int ok = (p0 == 0u) && (g0 == 0u) && (r.head == h0) && (r.tail == t0) &&
             (cb_ring_readable(&r) == 3u);
    qa_sub(5);
    qa_check(ok, "cb_ring_*",
             "zero-length put/get/advance_tail/advance_head are pure no-ops",
             "put(0)=%u get(0)=%u head=%u->%u tail=%u->%u", p0, g0, h0, r.head,
             t0, r.tail);
  }

  /* 4. Full-ring saturation & partial over-capacity put (real 80B src, no UB) */
  {
    unsigned char src80[80];
    for (size_t i = 0; i < sizeof(src80); i++)
      src80[i] = pattern_byte(i, 42u);

    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);
    uint32_t w1 = cb_ring_put(&r, src80, 80u);
    uint32_t wr = cb_ring_writable(&r);
    uint32_t w2 = cb_ring_put(&r, "X", 1u);
    memset(out, 0, sizeof(out));
    uint32_t g1 = cb_ring_get(&r, out, 80u);
    uint32_t g2 = cb_ring_get(&r, out, 1u);
    int ok = (w1 == 64u) && (wr == 0u) && (w2 == 0u) && (g1 == 64u) &&
             (g2 == 0u) && (memcmp(out, src80, 64u) == 0) &&
             rz_verify(raw_store, 64u, NULL, NULL, NULL);
    qa_sub(7);
    qa_check(ok, "cb_ring_put/get",
             "full-ring saturation clamps over-put, refuses writes, drains "
             "exact payload",
             "put(80)=%u writable=%u put(full)=%u get(80)=%u get(empty)=%u "
             "redzones=intact",
             w1, wr, w2, g1, g2);
  }

  /* 5. Multi-wrap FIFO ordering across 10 consecutive wrap cycles */
  {
    unsigned char chunk[48];
    unsigned char got[48];
    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);
    int ok = 1;
    int bad_cyc = -1;
    uint32_t seq_in = 0, seq_out = 0;

    for (size_t i = 0; i < 20u; i++)
      chunk[i] = (unsigned char)((seq_in++ * 29u + 7u) & 0xFFu);
    cb_ring_put(&r, chunk, 20u);

    for (int cyc = 0; cyc < 10 && ok; cyc++) {
      for (size_t i = 0; i < 40u; i++)
        chunk[i] = (unsigned char)((seq_in++ * 29u + 7u) & 0xFFu);
      if (cb_ring_put(&r, chunk, 40u) != 40u) {
        ok = 0;
        bad_cyc = cyc;
        break;
      }
      if (cb_ring_get(&r, got, 40u) != 40u) {
        ok = 0;
        bad_cyc = cyc;
        break;
      }
      for (size_t i = 0; i < 40u; i++) {
        unsigned char want = (unsigned char)((seq_out++ * 29u + 7u) & 0xFFu);
        if (got[i] != want) {
          ok = 0;
          bad_cyc = cyc;
          break;
        }
      }
      qa_sub(1);
    }
    if (ok) {
      if (cb_ring_get(&r, got, 20u) != 20u)
        ok = 0;
      for (size_t i = 0; i < 20u && ok; i++) {
        unsigned char want = (unsigned char)((seq_out++ * 29u + 7u) & 0xFFu);
        if (got[i] != want)
          ok = 0;
      }
    }
    if (ok && !rz_verify(raw_store, 64u, NULL, NULL, NULL))
      ok = 0;
    if (ok) {
      qa_check(1, "cb_ring_put/get",
               "FIFO byte order preserved across 10 consecutive wraparound "
               "cycles",
               "420 bytes streamed across 64B ring (head=%u tail=%u), exact "
               "sequence & redzones intact",
               r.head, r.tail);
    } else {
      qa_check(0, "cb_ring_put/get",
               "FIFO byte order preserved across 10 consecutive wraparound "
               "cycles",
               "mismatch at wrap cycle %d (head=%u tail=%u)", bad_cyc, r.head,
               r.tail);
    }
  }

  /* 6. Exhaustive power-of-two capacity sweep: 1..32768 */
  {
    const uint32_t caps[] = {1u,  2u,   4u,    8u,    16u,
                             32u, 64u,  256u,  4096u, CAPY_RING_BYTES_CONST};
    const size_t ncaps = sizeof(caps) / sizeof(caps[0]);
    int ok = 1;
    uint32_t fail_cap = 0;

    for (size_t ci = 0; ci < ncaps && ok; ci++) {
      uint32_t cap = caps[ci];
      rz_arm(g_big_raw_a, cap);
      unsigned char *sbuf = g_big_raw_a + RZ_PAD;
      unsigned char *inb = g_big_stream_in;
      unsigned char *outb = g_big_stream_out;

      for (uint32_t i = 0; i < cap; i++)
        inb[i] = pattern_byte(i, cap);

      cb_ring_init(&r, sbuf, cap);
      if (cb_ring_put(&r, inb, cap) != cap || cb_ring_writable(&r) != 0u ||
          cb_ring_put(&r, inb, 1u) != 0u) {
        ok = 0;
        fail_cap = cap;
        break;
      }
      uint32_t half = (cap > 1u) ? (cap / 2u) : 1u;
      if (cb_ring_get(&r, outb, half) != half ||
          memcmp(outb, inb, half) != 0) {
        ok = 0;
        fail_cap = cap;
        break;
      }
      for (uint32_t i = 0; i < half; i++)
        inb[cap + i] = pattern_byte(cap + i, cap);
      if (cb_ring_put(&r, inb + cap, half) != half ||
          cb_ring_readable(&r) != cap) {
        ok = 0;
        fail_cap = cap;
        break;
      }
      if (cb_ring_get(&r, outb, cap) != cap ||
          memcmp(outb, inb + half, cap) != 0 || cb_ring_readable(&r) != 0u ||
          !rz_verify(g_big_raw_a, cap, NULL, NULL, NULL)) {
        ok = 0;
        fail_cap = cap;
        break;
      }
      qa_sub(1);
    }
    if (ok) {
      qa_check(1, "cb_ring_*",
               "power-of-two capacity sweep from cap=1 (mask=0) to cap=32768",
               "%zu capacities {1,2,4,8,16,32,64,256,4096,32768} passed "
               "fill/wrap/drain with redzones intact",
               ncaps);
    } else {
      qa_check(0, "cb_ring_*",
               "power-of-two capacity sweep from cap=1 (mask=0) to cap=32768",
               "failed at cap=%u", fail_cap);
    }
  }

  /* 7. Bidirectional dual-ring isolation (proxy slot: ring_a + ring_b) */
  {
    struct ring ra, rb;
    rz_arm(g_big_raw_a, CAPY_RING_BYTES_CONST);
    rz_arm(g_big_raw_b, CAPY_RING_BYTES_CONST);
    cb_ring_init(&ra, g_big_raw_a + RZ_PAD, CAPY_RING_BYTES_CONST);
    cb_ring_init(&rb, g_big_raw_b + RZ_PAD, CAPY_RING_BYTES_CONST);

    unsigned char tx_a[2048], tx_b[2048], rx_a[2048], rx_b[2048];
    int ok = 1;
    for (uint32_t round = 0; round < 32u && ok; round++) {
      for (size_t i = 0; i < sizeof(tx_a); i++) {
        tx_a[i] = pattern_byte(i, round * 2u + 1u);
        tx_b[i] = pattern_byte(i, round * 2u + 2u);
      }
      if (cb_ring_put(&ra, tx_a, sizeof(tx_a)) != sizeof(tx_a) ||
          cb_ring_put(&rb, tx_b, sizeof(tx_b)) != sizeof(tx_b) ||
          cb_ring_get(&ra, rx_a, sizeof(rx_a)) != sizeof(rx_a) ||
          cb_ring_get(&rb, rx_b, sizeof(rx_b)) != sizeof(rx_b) ||
          memcmp(tx_a, rx_a, sizeof(tx_a)) != 0 ||
          memcmp(tx_b, rx_b, sizeof(tx_b)) != 0) {
        ok = 0;
      }
      qa_sub(1);
    }
    if (ok && (!rz_verify(g_big_raw_a, CAPY_RING_BYTES_CONST, NULL, NULL,
                          NULL) ||
               !rz_verify(g_big_raw_b, CAPY_RING_BYTES_CONST, NULL, NULL,
                          NULL))) {
      ok = 0;
    }
    qa_check(ok, "cb_ring_*",
             "bidirectional dual 32 KiB ring isolation (client<->guest model)",
             "32 rounds x 2 KiB each direction (64 KiB/dir = 2x wrap), zero "
             "cross-ring aliasing & redzones intact");
  }

  /* 8. cb_ring_reset zeros head/tail while preserving buf/cap/mask */
  {
    cb_ring_init(&r, storage, 64u);
    cb_ring_put(&r, "0123456789abcdef", 16u);
    cb_ring_advance_head(&r, 7u);
    cb_ring_reset(&r);
    int state_ok = (r.buf == storage) && (r.cap == 64u) && (r.mask == 63u) &&
                   (r.head == 0u) && (r.tail == 0u) &&
                   (cb_ring_readable(&r) == 0u) &&
                   (cb_ring_writable(&r) == 64u);
    uint32_t w = cb_ring_put(&r, "after-reset", 11u);
    uint32_t g = cb_ring_get(&r, out, sizeof(out));
    int reuse_ok = (w == 11u) && (g == 11u) &&
                   (memcmp(out, "after-reset", 11u) == 0);
    qa_sub(9);
    qa_check(state_ok && reuse_ok, "cb_ring_reset",
             "zeros head/tail, preserves buf/cap/mask, and supports reuse",
             "buf=%p cap=%u mask=%u head=%u tail=%u reuse_rt=%u/11B",
             (void *)r.buf, r.cap, r.mask, r.head, r.tail, g);
  }
}

/* =========================================================================
 * SUITE 08: Zero-Copy Span Algebra & 32-bit Counter Wraparound
 * ========================================================================= */

static void suite_08_ring_spans_wrap(void) {
  unsigned char raw_store[RZ_PAD + 64u + RZ_PAD];
  unsigned char *storage = raw_store + RZ_PAD;
  struct ring r;

  /* 1. Empty & full span NULL/zero-length sentinel checks */
  {
    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);

    uint32_t hlen = 0xDEADBEEFu;
    void *hp = cb_ring_head_span(&r, &hlen);
    uint32_t tlen = 0xDEADBEEFu;
    void *tp = cb_ring_tail_span(&r, &tlen);
    int empty_ok =
        (hp == NULL) && (hlen == 0u) && (tp == storage) && (tlen == 64u);

    unsigned char full_in[64];
    memset(full_in, 0x55, sizeof(full_in));
    cb_ring_put(&r, full_in, 64u);
    uint32_t tlen_full = 0xCAFEBABEu;
    void *tp_full = cb_ring_tail_span(&r, &tlen_full);
    uint32_t hlen_full = 0xCAFEBABEu;
    void *hp_full = cb_ring_head_span(&r, &hlen_full);
    int full_ok = (tp_full == NULL) && (tlen_full == 0u) &&
                  (hp_full == storage) && (hlen_full == 64u);
    qa_sub(8);
    qa_check(empty_ok && full_ok, "cb_ring_*_span",
             "empty head_span & full tail_span return NULL and write *len=0",
             "empty:(head=%p len=%u, tail=%p len=%u) full:(tail=%p len=%u, "
             "head=%p len=%u)",
             hp, hlen, tp, tlen, tp_full, tlen_full, hp_full, hlen_full);
  }

  /* 2. Exhaustive (head_off, fill) state-space sweep: 64 x 65 = 4,160 states */
  {
    int ok = 1;
    uint64_t states = 0;
    char diag[200] = {0};

    cb_ring_init(&r, storage, 64u);
    for (uint32_t hoff = 0; hoff < 64u && ok; hoff++) {
      for (uint32_t fill = 0; fill <= 64u && ok; fill++) {
        r.head = hoff;
        r.tail = hoff + fill;
        states++;
        qa_sub(1);

        uint32_t rd = cb_ring_readable(&r);
        uint32_t wr = cb_ring_writable(&r);
        if (rd != fill || wr != 64u - fill) {
          snprintf(diag, sizeof(diag),
                   "hoff=%u fill=%u: rd=%u wr=%u mismatch", hoff, fill, rd,
                   wr);
          ok = 0;
          break;
        }

        uint32_t hlen = 0xBAADF00Du;
        void *hp = cb_ring_head_span(&r, &hlen);
        if (fill == 0u) {
          if (hp != NULL || hlen != 0u) {
            snprintf(diag, sizeof(diag),
                     "hoff=%u fill=0: head_span=(%p,%u) expected (NULL,0)",
                     hoff, hp, hlen);
            ok = 0;
            break;
          }
        } else {
          uint32_t want_h = (fill < 64u - hoff) ? fill : (64u - hoff);
          if (hp != (void *)(storage + hoff) || hlen != want_h ||
              hoff + hlen > 64u) {
            snprintf(diag, sizeof(diag),
                     "hoff=%u fill=%u: head_span=(+%td,%u) expected (+%u,%u)",
                     hoff, fill, (unsigned char *)hp - storage, hlen, hoff,
                     want_h);
            ok = 0;
            break;
          }
        }

        uint32_t tlen = 0xBAADF00Du;
        void *tp = cb_ring_tail_span(&r, &tlen);
        if (fill == 64u) {
          if (tp != NULL || tlen != 0u) {
            snprintf(diag, sizeof(diag),
                     "hoff=%u fill=64: tail_span=(%p,%u) expected (NULL,0)",
                     hoff, tp, tlen);
            ok = 0;
            break;
          }
        } else {
          uint32_t toff = (hoff + fill) & 63u;
          uint32_t want_t = (64u - fill < 64u - toff) ? (64u - fill)
                                                      : (64u - toff);
          if (tp != (void *)(storage + toff) || tlen != want_t ||
              toff + tlen > 64u) {
            snprintf(diag, sizeof(diag),
                     "hoff=%u fill=%u: tail_span=(+%td,%u) expected (+%u,%u)",
                     hoff, fill, (unsigned char *)tp - storage, tlen, toff,
                     want_t);
            ok = 0;
            break;
          }
        }
      }
    }
    if (ok) {
      qa_check(1, "cb_ring_*_span",
               "exhaustive 64x65 (4,160 states) span pointer & end-of-buffer "
               "clamping",
               "%" PRIu64 "/4160 reachable states exact; neither span ever "
               "crosses storage+cap",
               states);
    } else {
      qa_check(0, "cb_ring_*_span",
               "exhaustive 64x65 (4,160 states) span pointer & end-of-buffer "
               "clamping",
               "%s", diag);
    }
  }

  /* 3. Two-step split-span wrap write & read across physical buffer end */
  {
    unsigned char sixty[60] = {0};
    unsigned char out[10] = {0};
    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);
    cb_ring_put(&r, sixty, 60u);
    cb_ring_advance_head(&r, 60u); /* head=60, tail=60 (empty at offset 60) */

    /* Write "0123456789" in two zero-copy tail spans: [60..64) then [0..6) */
    uint32_t t1 = 0, t2 = 0, h1 = 0, h2 = 0;
    void *tp1 = cb_ring_tail_span(&r, &t1);
    memcpy(tp1, "0123", 4u);
    cb_ring_advance_tail(&r, 4u);
    void *tp2 = cb_ring_tail_span(&r, &t2);
    memcpy(tp2, "456789", 6u);
    cb_ring_advance_tail(&r, 6u);

    /* Read back in two zero-copy head spans: [60..64) then [0..6) */
    void *hp1 = cb_ring_head_span(&r, &h1);
    memcpy(out, hp1, h1);
    cb_ring_advance_head(&r, h1);
    void *hp2 = cb_ring_head_span(&r, &h2);
    memcpy(out + h1, hp2, h2);
    cb_ring_advance_head(&r, h2);

    int ok = (tp1 == storage + 60u) && (t1 == 4u) && (tp2 == storage) &&
             (t2 == 60u) && (hp1 == storage + 60u) && (h1 == 4u) &&
             (hp2 == storage) && (h2 == 6u) &&
             (memcmp(out, "0123456789", 10u) == 0) &&
             (cb_ring_readable(&r) == 0u) &&
             rz_verify(raw_store, 64u, NULL, NULL, NULL);
    qa_sub(11);
    qa_check(ok, "cb_ring_*_span",
             "two-step split-span zero-copy write & read across wrap boundary",
             "tail_spans=(+60:%uB, +0:%uB) head_spans=(+60:%uB, +0:%uB) "
             "payload=\"%.10s\"",
             t1, t2, h1, h2, (const char *)out);
  }

  /* 4. Zero-copy streaming pipeline: 256 KiB through 32 KiB ring */
  {
    const size_t total = sizeof(g_big_stream_in); /* 256 KiB */
    const uint32_t w_bursts[] = {137u, 997u, 4093u, 8191u};
    const uint32_t r_bursts[] = {251u, 1511u, 3571u, 6133u};
    for (size_t i = 0; i < total; i++)
      g_big_stream_in[i] = pattern_byte(i, 31337u);
    memset(g_big_stream_out, 0, total);

    rz_arm(g_big_raw_a, CAPY_RING_BYTES_CONST);
    cb_ring_init(&r, g_big_raw_a + RZ_PAD, CAPY_RING_BYTES_CONST);

    size_t sent = 0, recvd = 0;
    size_t step = 0;
    uint64_t span_ops = 0;
    int ok = 1;

    while (recvd < total && ok) {
      if (sent < total) {
        uint32_t want = w_bursts[step & 3u];
        if (want > (uint32_t)(total - sent))
          want = (uint32_t)(total - sent);
        uint32_t span = 0;
        void *dst = cb_ring_tail_span(&r, &span);
        if (dst && span > 0u) {
          uint32_t n = (want < span) ? want : span;
          memcpy(dst, g_big_stream_in + sent, n);
          cb_ring_advance_tail(&r, n);
          sent += n;
          span_ops++;
        }
      }
      {
        uint32_t want = r_bursts[(step + 1u) & 3u];
        uint32_t span = 0;
        void *src = cb_ring_head_span(&r, &span);
        if (src && span > 0u) {
          uint32_t n = (want < span) ? want : span;
          memcpy(g_big_stream_out + recvd, src, n);
          cb_ring_advance_head(&r, n);
          recvd += n;
          span_ops++;
        }
      }
      if (cb_ring_readable(&r) + cb_ring_writable(&r) !=
          CAPY_RING_BYTES_CONST) {
        ok = 0;
        break;
      }
      step++;
      qa_sub(1);
    }
    if (ok && (memcmp(g_big_stream_in, g_big_stream_out, total) != 0 ||
               cb_ring_readable(&r) != 0u ||
               !rz_verify(g_big_raw_a, CAPY_RING_BYTES_CONST, NULL, NULL,
                          NULL))) {
      ok = 0;
    }
    qa_check(ok, "cb_ring_span",
             "zero-copy 256 KiB stream through 32 KiB ring with prime bursts",
             "streamed %zu/%zu bytes in %" PRIu64
             " span+advance ops, head=%u tail=%u redzones=intact",
             recvd, total, span_ops, r.head, r.tail);
  }

  /* 5. 32-bit monotonic counter wraparound (UINT32_MAX -> 0) on cap=64 */
  {
    unsigned char payload[64], drained[64];
    for (size_t i = 0; i < 64u; i++)
      payload[i] = pattern_byte(i, 999u);

    rz_arm(raw_store, 64u);
    cb_ring_init(&r, storage, 64u);
    r.head = 0xFFFFFFE0u;
    r.tail = 0xFFFFFFE0u;

    uint32_t p1 = cb_ring_put(&r, payload, 48u);
    uint32_t rd1 = cb_ring_readable(&r);
    uint32_t wr1 = cb_ring_writable(&r);
    uint32_t hlen1 = 0, tlen1 = 0;
    void *hp1 = cb_ring_head_span(&r, &hlen1);
    void *tp1 = cb_ring_tail_span(&r, &tlen1);

    uint32_t p2 = cb_ring_put(&r, payload + 48, 16u);
    uint32_t tlen_full = 99u;
    void *tp_full = cb_ring_tail_span(&r, &tlen_full);
    uint32_t g1 = cb_ring_get(&r, drained, 64u);
    uint32_t hlen_empty = 99u;
    void *hp_empty = cb_ring_head_span(&r, &hlen_empty);

    int ok = (p1 == 48u) && (r.tail == 0x00000020u) &&
             (r.head == 0x00000020u) && (rd1 == 48u) && (wr1 == 16u) &&
             (hp1 == storage + 32u) && (hlen1 == 32u) &&
             (tp1 == storage + 16u) && (tlen1 == 16u) && (p2 == 16u) &&
             (tp_full == NULL) && (tlen_full == 0u) && (g1 == 64u) &&
             (memcmp(drained, payload, 64u) == 0) && (hp_empty == NULL) &&
             (hlen_empty == 0u) && (cb_ring_readable(&r) == 0u) &&
             (cb_ring_writable(&r) == 64u) &&
             rz_verify(raw_store, 64u, NULL, NULL, NULL);
    qa_sub(19);
    qa_check(ok, "cb_ring_*",
             "32-bit monotonic counter wraparound (0xFFFFFFE0 -> 0x00000020)",
             "after wrap: head=0x%08x tail=0x%08x mid_rd=%u mid_wr=%u "
             "hspan=%u tspan=%u drained=%u/64",
             r.head, r.tail, rd1, wr1, hlen1, tlen1, g1);
  }

  /* 6. Exact 0xFFFFFFFF boundary & 32 KiB production-ring 2^32 wrap */
  {
    unsigned char one_in[8] = "WRAP32!";
    unsigned char one_out[8] = {0};
    cb_ring_init(&r, storage, 64u);
    r.head = 0xFFFFFFFFu;
    r.tail = 0xFFFFFFFFu;
    uint32_t w = cb_ring_put(&r, one_in, 7u);
    uint32_t hlen = 0;
    void *hp = cb_ring_head_span(&r, &hlen);
    uint32_t g = cb_ring_get(&r, one_out, 7u);
    int edge1_ok = (w == 7u) && (hp == storage + 63u) && (hlen == 1u) &&
                   (g == 7u) && (r.head == 0x00000006u) &&
                   (r.tail == 0x00000006u) &&
                   (memcmp(one_out, one_in, 7u) == 0);

    rz_arm(g_big_raw_a, CAPY_RING_BYTES_CONST);
    cb_ring_init(&r, g_big_raw_a + RZ_PAD, CAPY_RING_BYTES_CONST);
    r.head = 0xFFFFC000u;
    r.tail = 0xFFFFC000u;
    for (size_t i = 0; i < CAPY_RING_BYTES_CONST; i++)
      g_big_stream_in[i] = pattern_byte(i, 65537u);
    uint32_t w32 = cb_ring_put(&r, g_big_stream_in, CAPY_RING_BYTES_CONST);
    uint32_t g32 = cb_ring_get(&r, g_big_stream_out, CAPY_RING_BYTES_CONST);
    int edge32_ok = (w32 == CAPY_RING_BYTES_CONST) &&
                    (g32 == CAPY_RING_BYTES_CONST) &&
                    (r.head == 0x00004000u) && (r.tail == 0x00004000u) &&
                    (memcmp(g_big_stream_in, g_big_stream_out,
                            CAPY_RING_BYTES_CONST) == 0) &&
                    rz_verify(g_big_raw_a, CAPY_RING_BYTES_CONST, NULL, NULL,
                              NULL);
    qa_sub(14);
    qa_check(edge1_ok && edge32_ok, "cb_ring_*",
             "exact 0xFFFFFFFF boundary & 32 KiB production-ring 2^32 wrap",
             "0xFFFFFFFF->0x%08x (hspan_before_wrap=%uB) | 32KiB "
             "0xFFFFC000->0x%08x (%uB exact)",
             0x00000006u, hlen, r.tail, g32);
  }
}

/* =========================================================================
 * SUITE 09: Deterministic Differential Fuzzing (Property-Based Stress)
 * ========================================================================= */

static void suite_09_differential_fuzz(void) {
  /* 1. Ring buffer differential fuzz against a simple reference FIFO oracle */
  {
    const uint32_t caps[] = {16u, 64u, 512u, 4096u};
    const int ops_per_cap = 12500; /* 50,000 total randomized ops */
    uint64_t st = opt_seed;
    static unsigned char ref_q[4096u];
    static unsigned char tmp_in[4096u + 32u];
    static unsigned char tmp_out[4096u + 32u];

    int ok = 1;
    uint64_t total_ops = 0;
    uint64_t total_bytes = 0;
    uint64_t wrap_injects = 0;
    char diag[220] = {0};

    for (size_t ci = 0; ci < 4u && ok; ci++) {
      uint32_t cap = caps[ci];
      struct ring r;
      rz_arm(g_big_raw_a, cap);
      cb_ring_init(&r, g_big_raw_a + RZ_PAD, cap);

      uint32_t ref_len = 0;

      for (int op_i = 0; op_i < ops_per_cap && ok; op_i++) {
        uint64_t rv = rng_next(&st);
        unsigned action = (unsigned)(rv % 100ULL);
        total_ops++;
        qa_sub(1);

        if (action < 30u) {
          uint32_t req = (uint32_t)(rng_next(&st) % (cap + 17u));
          for (uint32_t k = 0; k < req; k++)
            tmp_in[k] = (unsigned char)(rng_next(&st) & 0xFFu);
          uint32_t want = (cap - ref_len < req) ? (cap - ref_len) : req;
          uint32_t got = cb_ring_put(&r, tmp_in, req);
          if (got != want) {
            snprintf(diag, sizeof(diag),
                     "cap=%u op=%d put(%u): got=%u want=%u", cap, op_i, req,
                     got, want);
            ok = 0;
            break;
          }
          if (want > 0u) {
            memcpy(ref_q + ref_len, tmp_in, want);
            ref_len += want;
            total_bytes += want;
          }
        } else if (action < 60u) {
          uint32_t req = (uint32_t)(rng_next(&st) % (cap + 17u));
          uint32_t want = (ref_len < req) ? ref_len : req;
          uint32_t got = cb_ring_get(&r, tmp_out, req);
          if (got != want ||
              (want > 0u && memcmp(tmp_out, ref_q, want) != 0)) {
            snprintf(diag, sizeof(diag),
                     "cap=%u op=%d get(%u): got=%u want=%u (or data diff)", cap,
                     op_i, req, got, want);
            ok = 0;
            break;
          }
          if (want > 0u) {
            memmove(ref_q, ref_q + want, ref_len - want);
            ref_len -= want;
          }
        } else if (action < 78u) {
          uint32_t span = 0xDEADBEEFu;
          void *p = cb_ring_tail_span(&r, &span);
          if (ref_len == cap) {
            if (p != NULL || span != 0u) {
              snprintf(diag, sizeof(diag),
                       "cap=%u op=%d full tail_span non-NULL", cap, op_i);
              ok = 0;
              break;
            }
          } else {
            if (p == NULL || span == 0u || span > cap - ref_len) {
              snprintf(diag, sizeof(diag),
                       "cap=%u op=%d invalid tail_span=%u (free=%u)", cap, op_i,
                       span, cap - ref_len);
              ok = 0;
              break;
            }
            uint32_t n = (uint32_t)(rng_next(&st) % (span + 1u));
            for (uint32_t k = 0; k < n; k++)
              ((unsigned char *)p)[k] = (unsigned char)(rng_next(&st) & 0xFFu);
            memcpy(ref_q + ref_len, p, n);
            cb_ring_advance_tail(&r, n);
            ref_len += n;
            total_bytes += n;
          }
        } else if (action < 96u) {
          uint32_t span = 0xDEADBEEFu;
          void *p = cb_ring_head_span(&r, &span);
          if (ref_len == 0u) {
            if (p != NULL || span != 0u) {
              snprintf(diag, sizeof(diag),
                       "cap=%u op=%d empty head_span non-NULL", cap, op_i);
              ok = 0;
              break;
            }
          } else {
            if (p == NULL || span == 0u || span > ref_len) {
              snprintf(diag, sizeof(diag),
                       "cap=%u op=%d invalid head_span=%u (used=%u)", cap, op_i,
                       span, ref_len);
              ok = 0;
              break;
            }
            uint32_t n = (uint32_t)(rng_next(&st) % (span + 1u));
            if (n > 0u && memcmp(p, ref_q, n) != 0) {
              snprintf(diag, sizeof(diag),
                       "cap=%u op=%d head_span payload mismatch (n=%u)", cap,
                       op_i, n);
              ok = 0;
              break;
            }
            cb_ring_advance_head(&r, n);
            if (n > 0u) {
              memmove(ref_q, ref_q + n, ref_len - n);
              ref_len -= n;
            }
          }
        } else if (action < 98u) {
          cb_ring_reset(&r);
          ref_len = 0;
        } else {
          if (ref_len == 0u) {
            uint32_t near_max = 0xFFFFFFFFu - (uint32_t)(rng_next(&st) % cap);
            r.head = near_max;
            r.tail = near_max;
            wrap_injects++;
          }
        }

        if (cb_ring_readable(&r) != ref_len ||
            cb_ring_writable(&r) != cap - ref_len) {
          snprintf(diag, sizeof(diag),
                   "cap=%u op=%d invariant broken: rd=%u wr=%u ref=%u", cap,
                   op_i, cb_ring_readable(&r), cb_ring_writable(&r), ref_len);
          ok = 0;
          break;
        }
      }
      if (ok && !rz_verify(g_big_raw_a, cap, NULL, NULL, NULL)) {
        snprintf(diag, sizeof(diag), "cap=%u: backing redzone corrupted", cap);
        ok = 0;
      }
    }
    if (ok) {
      qa_check(1, "fuzz:ring",
               "50,000-op differential fuzzing vs reference FIFO oracle",
               "%" PRIu64 " ops across caps={16,64,512,4096} | %" PRIu64
               " bytes verified | %" PRIu64
               " uint32-wrap injections | seed=0x%" PRIx64,
               total_ops, total_bytes, wrap_injects, opt_seed);
    } else {
      qa_check(0, "fuzz:ring",
               "50,000-op differential fuzzing vs reference FIFO oracle", "%s",
               diag);
    }
  }

  /* 2. Memory & string primitives differential fuzzing vs libc oracle */
  {
    uint64_t st = opt_seed ^ 0xA0761D6478BD642FULL;
    unsigned char raw_a[RZ_PAD + 320u + RZ_PAD];
    unsigned char raw_b[RZ_PAD + 320u + RZ_PAD];
    unsigned char ref_a[320u];
    unsigned char *ba = raw_a + RZ_PAD;
    unsigned char *bb = raw_b + RZ_PAD;

    const int iters = 10000;
    int ok = 1;
    char diag[220] = {0};

    for (int i = 0; i < iters && ok; i++) {
      unsigned kind = (unsigned)(rng_next(&st) % 5ULL);
      qa_sub(1);

      if (kind == 0u) {
        size_t off = (size_t)(rng_next(&st) % 32u);
        size_t len = (size_t)(rng_next(&st) % 256u);
        int val = (int)(rng_next(&st) & 0xFFFFu) - 512;
        rz_arm(raw_a, 320u);
        memset(ba, 0x33, 320u);
        memcpy(ref_a, ba, 320u);
        void *ret = cb_memset(ba + off, val, len);
        memset(ref_a + off, val, len);
        if (ret != (void *)(ba + off) || memcmp(ba, ref_a, 320u) != 0 ||
            !rz_verify(raw_a, 320u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag),
                   "iter=%d memset(off=%zu,val=%d,len=%zu) diverged", i, off,
                   val, len);
          ok = 0;
        }
      } else if (kind == 1u) {
        size_t doff = (size_t)(rng_next(&st) % 32u);
        size_t soff = (size_t)(rng_next(&st) % 32u);
        size_t len = (size_t)(rng_next(&st) % 256u);
        rz_arm(raw_a, 320u);
        rz_arm(raw_b, 320u);
        for (size_t k = 0; k < 320u; k++) {
          ba[k] = 0x66u;
          bb[k] = (unsigned char)(rng_next(&st) & 0xFFu);
        }
        memcpy(ref_a, ba, 320u);
        void *ret = cb_memcpy(ba + doff, bb + soff, len);
        memcpy(ref_a + doff, bb + soff, len);
        if (ret != (void *)(ba + doff) || memcmp(ba, ref_a, 320u) != 0 ||
            !rz_verify(raw_a, 320u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag),
                   "iter=%d memcpy(doff=%zu,soff=%zu,len=%zu) diverged", i,
                   doff, soff, len);
          ok = 0;
        }
      } else if (kind == 2u) {
        size_t la = (size_t)(rng_next(&st) % 64u);
        size_t lb = (size_t)(rng_next(&st) % 64u);
        for (size_t k = 0; k < la; k++) {
          unsigned char c = (unsigned char)(rng_next(&st) & 0xFFu);
          ba[k] = c ? c : 1u;
        }
        ba[la] = '\0';
        if ((rng_next(&st) & 3u) == 0u) {
          memcpy(bb, ba, la + 1u);
          lb = la;
        } else {
          for (size_t k = 0; k < lb; k++) {
            unsigned char c = (unsigned char)(rng_next(&st) & 0xFFu);
            bb[k] = c ? c : 1u;
          }
          bb[lb] = '\0';
        }
        size_t sl = cb_strlen((const char *)ba);
        int cmp = cb_strcmp((const char *)ba, (const char *)bb);
        int eq = cb_streq((const char *)ba, (const char *)bb);
        int ref = strcmp((const char *)ba, (const char *)bb);
        if (sl != la || sgn_int(cmp) != sgn_int(ref) ||
            eq != (ref == 0 ? 1 : 0)) {
          snprintf(diag, sizeof(diag),
                   "iter=%d str ops diverged (sl=%zu/%zu cmp=%d ref=%d eq=%d)",
                   i, sl, la, cmp, ref, eq);
          ok = 0;
        }
      } else if (kind == 3u) {
        size_t la = (size_t)(rng_next(&st) % 48u);
        size_t n = (size_t)(rng_next(&st) % 64u);
        for (size_t k = 0; k < la; k++) {
          unsigned char c = (unsigned char)(rng_next(&st) & 0xFFu);
          ba[k] = c ? c : 1u;
          bb[k] = ba[k];
        }
        ba[la] = '\0';
        bb[la] = '\0';
        if (la > 0 && (rng_next(&st) & 1u)) {
          size_t mut = (size_t)(rng_next(&st) % la);
          bb[mut] ^= 0x01u;
          if (bb[mut] == 0u)
            bb[mut] = 0x80u;
        }
        int got = cb_strncmp_n((const char *)ba, (const char *)bb, n);
        int ref = strncmp((const char *)ba, (const char *)bb, n);
        if (sgn_int(got) != sgn_int(ref)) {
          snprintf(diag, sizeof(diag),
                   "iter=%d strncmp_n(la=%zu,n=%zu) got=%d ref=%d", i, la, n,
                   got, ref);
          ok = 0;
        }
      } else {
        size_t slen = (size_t)(rng_next(&st) % 80u);
        size_t cap = (size_t)(rng_next(&st) % 96u);
        for (size_t k = 0; k < slen; k++) {
          unsigned char c = (unsigned char)(rng_next(&st) & 0xFFu);
          bb[k] = c ? c : 1u;
        }
        bb[slen] = '\0';
        rz_arm(raw_a, 128u);
        memset(ba, 0xEE, 128u);
        size_t got = cb_strlcpy((char *)ba, (const char *)bb, cap);
        size_t want = (cap == 0u) ? 0u : (slen < cap - 1u ? slen : cap - 1u);
        if (got != want || (cap == 0u && ba[0] != 0xEEu) ||
            (cap > 0u && (ba[want] != '\0' || memcmp(ba, bb, want) != 0 ||
                          ba[want + 1u] != 0xEEu)) ||
            !rz_verify(raw_a, 128u, NULL, NULL, NULL)) {
          snprintf(diag, sizeof(diag),
                   "iter=%d strlcpy(slen=%zu,cap=%zu) got=%zu want=%zu", i,
                   slen, cap, got, want);
          ok = 0;
        }
      }
    }
    if (ok) {
      qa_check(1, "fuzz:mem",
               "10,000-op differential fuzzing of mem/string primitives vs libc",
               "10000/10000 random ops (memset, memcpy, strlen, strcmp, streq, "
               "strncmp_n, strlcpy) matched libc & guards");
    } else {
      qa_check(0, "fuzz:mem",
               "10,000-op differential fuzzing of mem/string primitives vs libc",
               "%s", diag);
    }
  }
}

/* =========================================================================
 * Suite Registry, CLI & Entry Point
 * ========================================================================= */

static const struct suite_spec g_suite_specs[] = {
    {1, "ABI & Static Contracts",
     "struct ring offsets, power-of-two constants, host endianness",
     suite_01_abi},
    {2, "cb_memset (NEON, Align & Guards)",
     "return ptr, n=0, n=0..260, 64x16 misalignment, masking, zero-scrub, 32 "
     "KiB",
     suite_02_memset},
    {3, "cb_memcpy (NEON, Dual-Align)",
     "return ptr, n=0, 0x00..0xFF, n=0..260, 16x16x13 dual align, 4 KiB/32 "
     "KiB",
     suite_03_memcpy},
    {4, "C-String & Unsigned Semantics",
     "cb_strlen, cb_strcmp, cb_streq, cb_strncmp_n (high-bit, NUL, SIZE_MAX)",
     suite_04_strings},
    {5, "cb_strlcpy (Bounded Copy)",
     "cap=0, cap=1, cap=1..20 sweep, empty/NUL/UTF-8, CAPY_HOME_MAX=1024",
     suite_05_strlcpy},
    {6, "cb_utoa & cb_atou (Decimal)",
     "powers of 10/2, UINT64_MAX 21B bound, '/' & ':' fences, mod-2^64, 10k "
     "RT",
     suite_06_numbers},
    {7, "cb_ring_* (FIFO & Multi-Cap)",
     "init, conservation, zero-len, saturation, 10x wrap, cap=1..32768, "
     "dual-ring, reset",
     suite_07_ring_core},
    {8, "cb_ring_* (Spans & 32-bit Wrap)",
     "NULL/*len=0, 4160-state sweep, split-span, 256 KiB stream, 2^32 wrap",
     suite_08_ring_spans_wrap},
    {9, "Deterministic Differential Fuzzing",
     "50k ring FIFO oracle ops + 10k mem/string libc oracle ops",
     suite_09_differential_fuzz},
};

static void print_usage(const char *prog) {
  printf("Usage: %s [options]\n"
         "  -v, --verbose        QA-verbose output with per-check technical "
         "evidence (default)\n"
         "  -q, --quiet          compact pass/fail output (diagnostics still "
         "shown on failure)\n"
         "  --list               list all registered suites and exit\n"
         "  --filter <substr>    run only suites whose name/scope contains "
         "<substr>\n"
         "  --seed <u64>         override PRNG seed for deterministic fuzz "
         "suites\n"
         "  --no-color           disable ANSI colors\n"
         "  -h, --help           show this help\n",
         prog);
}

static uint64_t parse_seed(const char *s) {
  if (!s || !s[0])
    return opt_seed;
  return (uint64_t)strtoull(s, NULL, 0);
}

int main(int argc, char **argv) {
  const int total_suites =
      (int)(sizeof(g_suite_specs) / sizeof(g_suite_specs[0]));
  int force_no_color = 0;
  int list_only = 0;

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "-q") == 0 || strcmp(argv[i], "--quiet") == 0) {
      opt_verbose = 0;
    } else if (strcmp(argv[i], "-v") == 0 ||
               strcmp(argv[i], "--verbose") == 0) {
      opt_verbose = 1;
    } else if (strcmp(argv[i], "--list") == 0) {
      list_only = 1;
    } else if (strcmp(argv[i], "--no-color") == 0) {
      force_no_color = 1;
    } else if (strcmp(argv[i], "--filter") == 0 && i + 1 < argc) {
      opt_filter = argv[++i];
    } else if (strcmp(argv[i], "--seed") == 0 && i + 1 < argc) {
      opt_seed = parse_seed(argv[++i]);
    } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
      print_usage(argv[0]);
      return 0;
    } else {
      fprintf(stderr, "unittest: unknown option '%s' (try --help)\n", argv[i]);
      return 2;
    }
  }

  if (list_only) {
    for (int i = 0; i < total_suites; i++) {
      printf("%02d. %-36s  %s\n", g_suite_specs[i].id, g_suite_specs[i].name,
             g_suite_specs[i].scope);
    }
    return 0;
  }

  opt_color = !force_no_color && qa_stdout_is_tty() &&
              (getenv("NO_COLOR") == NULL);

  const uint64_t t_start = qa_now_us();

  printf("%s==================================================================="
         "===========%s\n",
         c_cya(), c_rst());
  printf("%scapybara unit test suite · QA technical verification%s\n", c_bold(),
         c_rst());
  printf("%s-------------------------------------------------------------------"
         "-----------%s\n",
         c_dim(), c_rst());
  printf("  %-14s %s\n", "backend", CAPY_UNIT_BACKEND);
  printf("  %-14s %zu-bit pointers | sizeof(struct ring)=%zu | "
         "CAPY_RING_BYTES=%u\n",
         "abi", sizeof(void *) * 8u, sizeof(struct ring),
         CAPY_RING_BYTES_CONST);
  printf("  %-14s %s | seed=0x%016" PRIx64 "%s%s\n", "mode",
         opt_verbose ? "QA-VERBOSE" : "QUIET", opt_seed,
         opt_filter ? " | filter=" : "", opt_filter ? opt_filter : "");
  printf("%s==================================================================="
         "===========%s\n",
         c_cya(), c_rst());

  for (int i = 0; i < total_suites; i++)
    qa_run_suite(&g_suite_specs[i], total_suites);

  if (g_suite_count == 0) {
    fprintf(stderr, "unittest: no suites matched filter '%s'\n",
            opt_filter ? opt_filter : "");
    return 2;
  }

  const uint64_t t_end = qa_now_us();
  const uint64_t total_us = (t_end >= t_start) ? (t_end - t_start) : 0;

  printf("\n%s================================================================="
         "=============%s\n",
         c_cya(), c_rst());
  printf("%sQA SUMMARY REPORT%s\n", c_bold(), c_rst());
  printf("%s-------------------------------------------------------------------"
         "-----------%s\n",
         c_dim(), c_rst());
  printf("  %-42s %6s %6s %10s %9s\n", "Suite", "Pass", "Fail", "SubChecks",
         "Time(ms)");
  printf("%s-------------------------------------------------------------------"
         "-----------%s\n",
         c_dim(), c_rst());
  for (int i = 0; i < g_suite_count; i++) {
    const char *row_col = g_suites[i].failed ? c_red() : c_grn();
    printf("  %02d. %-38s %s%6d%s %s%6d%s %10" PRIu64 " %9.2f\n",
           g_suites[i].id, g_suites[i].name, row_col, g_suites[i].passed,
           c_rst(), g_suites[i].failed ? c_red() : c_dim(), g_suites[i].failed,
           c_rst(), g_suites[i].sub_checks,
           (double)g_suites[i].elapsed_us / 1000.0);
  }
  printf("%s-------------------------------------------------------------------"
         "-----------%s\n",
         c_dim(), c_rst());
  printf("  %s%-42s%s %s%6d%s %s%6d%s %10" PRIu64 " %9.2f\n", c_bold(), "TOTAL",
         c_rst(), g_total_failed ? c_yel() : c_grn(), g_total_passed, c_rst(),
         g_total_failed ? c_red() : c_grn(), g_total_failed, c_rst(),
         g_total_sub_checks, (double)total_us / 1000.0);
  printf("%s==================================================================="
         "===========%s\n",
         c_cya(), c_rst());

  /* Final line intentionally plain & parseable (consumed by tools/qa.sh tail -1) */
  printf("%d checks, %d failed (%d suites, %" PRIu64 " sub-assertions, %.2f ms)\n",
         g_total_checks, g_total_failed, g_suite_count, g_total_sub_checks,
         (double)total_us / 1000.0);

  return g_total_failed ? 1 : 0;
}
