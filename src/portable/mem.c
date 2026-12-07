/* mem.c -- portable string and memory primitives matching src/sys/mem.s.
 *
 * Linked directly by tests/unit.c as well as both capybara and capybara-mcp.
 */

#include <stddef.h>
#include <stdint.h>

void *cb_memset(void *dst, int byte, size_t n)
{
    unsigned char *p = (unsigned char *)dst;
    unsigned char v = (unsigned char)(byte & 0xff);
    for (size_t i = 0; i < n; i++)
        p[i] = v;
    return dst;
}

void *cb_memcpy(void *dst, const void *src, size_t n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    for (size_t i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

size_t cb_strlen(const char *s)
{
    const char *p = s;
    while (*p != '\0')
        p++;
    return (size_t)(p - s);
}

int cb_strcmp(const char *a, const char *b)
{
    const unsigned char *pa = (const unsigned char *)a;
    const unsigned char *pb = (const unsigned char *)b;
    while (*pa && *pa == *pb) {
        pa++;
        pb++;
    }
    return (int)*pa - (int)*pb;
}

int cb_streq(const char *a, const char *b)
{
    return cb_strcmp(a, b) == 0 ? 1 : 0;
}

int cb_strncmp_n(const char *a, const char *b, size_t n)
{
    const unsigned char *pa = (const unsigned char *)a;
    const unsigned char *pb = (const unsigned char *)b;
    while (n > 0) {
        int diff = (int)*pa - (int)*pb;
        if (diff != 0 || *pa == '\0')
            return diff;
        pa++;
        pb++;
        n--;
    }
    return 0;
}

size_t cb_strlcpy(char *dst, const char *src, size_t cap)
{
    if (cap == 0)
        return 0;
    size_t max = cap - 1;
    size_t i = 0;
    while (i < max && src[i] != '\0') {
        dst[i] = src[i];
        i++;
    }
    dst[i] = '\0';
    return i;
}

size_t cb_utoa(uint64_t v, char *buf)
{
    char tmp[21];
    size_t pos = 20;
    tmp[pos] = '\0';
    if (v == 0) {
        tmp[--pos] = '0';
    } else {
        while (v > 0) {
            tmp[--pos] = (char)('0' + (v % 10));
            v /= 10;
        }
    }
    size_t len = 20 - pos;
    for (size_t i = 0; i <= len; i++)
        buf[i] = tmp[pos + i];
    return len;
}

uint64_t cb_atou(const char *s)
{
    uint64_t acc = 0;
    while (*s >= '0' && *s <= '9') {
        acc = acc * 10u + (uint64_t)(*s - '0');
        s++;
    }
    return acc;
}
