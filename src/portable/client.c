/* client.c -- CLI control-socket client and aligned key/value pretty printer.
 *
 * Mirrors src/cli/client.s.
 */

#include "capy.h"

#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  define CB_ISATTY _isatty
#  define CB_STDOUT 1
#else
#  include <unistd.h>
#  define CB_ISATTY isatty
#  define CB_STDOUT STDOUT_FILENO
#endif

static char ctl_iobuf[CAPY_BUF_BYTES];

int cb_sock_write_all(capy_sock_t s, const void *buf, size_t len)
{
    const unsigned char *p = (const unsigned char *)buf;
    size_t rem = len;
    while (rem > 0) {
        int n = capy_sock_write(s, p, rem);
        if (n < 0) {
            if (capy_sock_eintr())
                continue;
            if (capy_sock_wouldblock()) {
                capy_sleep_us(500);
                continue;
            }
            return -1;
        }
        if (n == 0)
            return -1;
        p += (size_t)n;
        rem -= (size_t)n;
    }
    return 0;
}

int capy_ctl_probe(void)
{
    capy_sock_t fd = capy_connect_unix(capy_control_sock);
    if (fd == CAPY_INVALID_SOCK)
        return 0;
    capy_sock_close(fd);
    return 1;
}

int capy_ctl(const char *verb)
{
    capy_sock_t fd = capy_connect_unix(capy_control_sock);
    if (fd == CAPY_INVALID_SOCK)
        return 0;

    cb_sock_write_all(fd, verb, cb_strlen(verb));
    cb_sock_write_all(fd, "\n", 1);

    for (;;) {
        int n = capy_sock_read(fd, ctl_iobuf, sizeof(ctl_iobuf));
        if (n <= 0)
            break;
        cb_out_n(ctl_iobuf, (size_t)n);
    }

    capy_sock_close(fd);
    return 1;
}

int capy_ctl_capture(const char *verb, char *buf, size_t cap)
{
    if (cap == 0)
        return -1;
    capy_sock_t fd = capy_connect_unix(capy_control_sock);
    if (fd == CAPY_INVALID_SOCK)
        return -1;

    cb_sock_write_all(fd, verb, cb_strlen(verb));
    cb_sock_write_all(fd, "\n", 1);

    size_t got = 0;
    while (got + 1 < cap) {
        int n = capy_sock_read(fd, buf + got, cap - 1 - got);
        if (n <= 0)
            break;
        got += (size_t)n;
    }

    capy_sock_close(fd);
    if (got == 0)
        return -1;
    buf[got] = '\0';
    return 0;
}

int capy_wait_ready(int tries)
{
    for (int i = 0; i < tries; i++) {
        if (capy_ctl_probe())
            return 1;
        capy_sleep_us(1000);
    }
    return 0;
}

void capy_pretty(const char *buf, size_t len)
{
    int tty = CB_ISATTY(CB_STDOUT) && getenv("NO_COLOR") == NULL;
    const char *p = buf;
    const char *end = buf + len;

    while (p < end) {
        const char *nl = p;
        while (nl < end && *nl != '\n')
            nl++;

        const char *eq = p;
        while (eq < nl && *eq != '=')
            eq++;

        if (eq >= nl) {
            cb_out_n(p, (size_t)(nl - p));
        } else {
            size_t klen = (size_t)(eq - p);
            if (tty) cb_out("\033[2;36m");
            cb_out_n(p, klen);
            if (tty) cb_out("\033[0m");
            for (size_t s = klen; s < 14; s++)
                cb_out_n(" ", 1);
            cb_out_n(": ", 2);
            cb_out_n(eq + 1, (size_t)(nl - (eq + 1)));
        }
        cb_out_n("\n", 1);
        p = nl + 1;
    }
}
