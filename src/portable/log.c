/* log.c -- terminal output, styled rows, and structured daemon logs.
 *
 * Matches src/sys/log.s output byte-for-byte.
 */

#include "capy.h"

#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  include <process.h>
#  ifndef ENABLE_VIRTUAL_TERMINAL_PROCESSING
#    define ENABLE_VIRTUAL_TERMINAL_PROCESSING 0x0004
#  endif
#  define CB_WRITE _write
#  define CB_ISATTY _isatty
#  define CB_STDOUT 1
#  define CB_STDERR 2
#else
#  include <unistd.h>
#  include <errno.h>
#  define CB_WRITE write
#  define CB_ISATTY isatty
#  define CB_STDOUT STDOUT_FILENO
#  define CB_STDERR STDERR_FILENO
#endif

static const char *const C_INFO  = "\033[36m";
static const char *const C_WARN  = "\033[33m";
static const char *const C_FATAL = "\033[31m";
static const char *const C_DEBUG = "\033[90m";
static const char *const C_RESET = "\033[0m";
static const char *const C_DIM   = "\033[2m";
static const char *const C_BOLD  = "\033[1m";
static const char *const C_TITLE = "\033[1;36m";
static const char *const C_OK    = "\033[32m";
static const char *const C_FAIL  = "\033[31m";

static const char *const G_OK   = "\xe2\x9c\x94"; /* ✔ */
static const char *const G_INFO = "\xc2\xb7";     /* · */
static const char *const G_FAIL = "\xe2\x9c\x96"; /* ✖ */
static const char *const RULE   = "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80"
                                  "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80"
                                  "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80"
                                  "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80"
                                  "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80"
                                  "\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80";

void cb_console_init(void)
{
#ifdef CAPY_OS_WINDOWS
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
    DWORD mode = 0;
    HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hOut != INVALID_HANDLE_VALUE && GetConsoleMode(hOut, &mode))
        SetConsoleMode(hOut, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
    HANDLE hErr = GetStdHandle(STD_ERROR_HANDLE);
    if (hErr != INVALID_HANDLE_VALUE && GetConsoleMode(hErr, &mode))
        SetConsoleMode(hErr, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
#endif
}

int cb_write_all(int fd, const void *buf, size_t len)
{
    const unsigned char *p = (const unsigned char *)buf;
    size_t rem = len;
    while (rem > 0) {
#ifdef CAPY_OS_WINDOWS
        int n = CB_WRITE(fd, p, (unsigned int)(rem > 0x40000000u ? 0x40000000u : rem));
#else
        ssize_t n = CB_WRITE(fd, p, rem);
#endif
        if (n < 0) {
#ifndef CAPY_OS_WINDOWS
            if (errno == EINTR)
                continue;
            return errno;
#else
            return (int)GetLastError();
#endif
        }
        if (n == 0)
            break;
        p += (size_t)n;
        rem -= (size_t)n;
    }
    return 0;
}

int cb_puts(int fd, const char *s)
{
    return cb_write_all(fd, s, cb_strlen(s));
}

void cb_out(const char *s)
{
    cb_puts(CB_STDOUT, s);
}

void cb_out_n(const char *s, size_t len)
{
    cb_write_all(CB_STDOUT, s, len);
}

void cb_puts_err(const char *s)
{
    cb_puts(CB_STDERR, s);
}

void cb_line(const char *s)
{
    cb_puts(CB_STDERR, s);
    cb_puts(CB_STDERR, "\n");
}

void cb_log_errno(const char *what, const char *path, int err)
{
    char num[32];
    cb_utoa((uint64_t)(err < 0 ? -err : err), num);
    cb_puts(CB_STDERR, "capybara: ");
    cb_puts(CB_STDERR, what);
    if (path) {
        cb_puts(CB_STDERR, " ");
        cb_puts(CB_STDERR, path);
    }
    cb_puts(CB_STDERR, ": ");
    cb_puts(CB_STDERR, num);
    cb_puts(CB_STDERR, "\n");
}

static void cb_emit(const char *level, const char *color, const char *msg)
{
    cb_puts(CB_STDERR, C_DIM);
    cb_puts(CB_STDERR, "capybara");
    cb_puts(CB_STDERR, C_RESET);
    cb_puts(CB_STDERR, " ");
    if (color)
        cb_puts(CB_STDERR, color);
    cb_puts(CB_STDERR, level);
    cb_puts(CB_STDERR, C_RESET);
    cb_puts(CB_STDERR, "  ");
    cb_puts(CB_STDERR, msg);
    cb_puts(CB_STDERR, "\n");
}

void cb_note(const char *msg)  { cb_emit("INFO",  C_INFO,  msg); }
void cb_warn(const char *msg)  { cb_emit("WARN",  C_WARN,  msg); }
void cb_fatal(const char *msg) { cb_emit("FATAL", C_FATAL, msg); }
void cb_debug(const char *msg) { cb_emit("DEBUG", C_DEBUG, msg); }

void cb_note2(const char *a, const char *b)
{
    cb_puts(CB_STDERR, "capybara: ");
    cb_puts(CB_STDERR, a);
    cb_puts(CB_STDERR, b);
    cb_puts(CB_STDERR, "\n");
}

void cb_die(const char *msg)
{
    cb_puts(CB_STDERR, "capybara: ");
    cb_puts(CB_STDERR, msg);
    cb_puts(CB_STDERR, "\n");
    _exit(1);
}

static void cb_title(int fd, const char *verb)
{
    int tty = CB_ISATTY(fd) && getenv("NO_COLOR") == NULL;
    if (tty) cb_puts(fd, C_TITLE);
    cb_puts(fd, "capybara");
    if (tty) cb_puts(fd, C_RESET);
    cb_puts(fd, " \xc2\xb7 ");
    if (tty) cb_puts(fd, C_BOLD);
    cb_puts(fd, verb);
    if (tty) cb_puts(fd, C_RESET);
    cb_puts(fd, "\n");
    if (tty) cb_puts(fd, C_DIM);
    cb_puts(fd, RULE);
    if (tty) cb_puts(fd, C_RESET);
    cb_puts(fd, "\n");
}

void cb_title_out(const char *verb) { cb_title(CB_STDOUT, verb); }
void cb_title_err(const char *verb) { cb_title(CB_STDERR, verb); }

static void cb_row(int fd, const char *glyph, const char *color,
                   const char *msg, const char *tail)
{
    int tty = CB_ISATTY(fd) && getenv("NO_COLOR") == NULL;
    if (tty) cb_puts(fd, color);
    cb_puts(fd, glyph);
    if (tty) cb_puts(fd, C_RESET);
    cb_puts(fd, " ");
    cb_puts(fd, msg);
    if (tail)
        cb_puts(fd, tail);
    cb_puts(fd, "\n");
}

void cb_ok(const char *msg)                        { cb_row(CB_STDOUT, G_OK,   C_OK,   msg, NULL); }
void cb_ok2(const char *msg, const char *tail)     { cb_row(CB_STDOUT, G_OK,   C_OK,   msg, tail); }
void cb_info(const char *msg)                      { cb_row(CB_STDOUT, G_INFO, C_DIM,  msg, NULL); }
void cb_info2(const char *msg, const char *tail)   { cb_row(CB_STDOUT, G_INFO, C_DIM,  msg, tail); }
void cb_info_err(const char *msg)                  { cb_row(CB_STDERR, G_INFO, C_DIM,  msg, NULL); }
void cb_info2_err(const char *msg, const char *t)  { cb_row(CB_STDERR, G_INFO, C_DIM,  msg, t); }
void cb_fail(const char *msg)                      { cb_row(CB_STDERR, G_FAIL, C_FAIL, msg, NULL); }
void cb_fail2(const char *msg, const char *tail)   { cb_row(CB_STDERR, G_FAIL, C_FAIL, msg, tail); }
void cb_fail_out(const char *msg)                  { cb_row(CB_STDOUT, G_FAIL, C_FAIL, msg, NULL); }
