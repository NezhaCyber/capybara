/* fetch.c -- first-run guest kernel and initramfs download.
 *
 * Uses `curl` on PATH so it works identically on Linux, Termux ($PREFIX/bin/curl),
 * and Windows 10/11 (system32\curl.exe). CAPYBARA_GUEST_URL overrides the base URL.
 */

#include "capy.h"

#include <stdio.h>
#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  define CB_ACCESS _access
#  define CB_R_OK 4
#else
#  include <unistd.h>
#  define CB_ACCESS access
#  define CB_R_OK R_OK
#endif

static const char *const DEFAULT_BASE =
    "https://github.com/NezhaCyber/capybara/releases/latest/download/";

static int fetch_one(const char *asset, const char *dst)
{
    const char *base = getenv("CAPYBARA_GUEST_URL");
    if (!base || !base[0])
        base = DEFAULT_BASE;

    char cmd[2048];
    snprintf(cmd, sizeof(cmd), "curl -fsSL -o \"%s\" \"%s%s\"", dst, base, asset);
    if (system(cmd) != 0)
        return -1;
    if (CB_ACCESS(dst, CB_R_OK) != 0)
        return -1;
    return 0;
}

int capy_fetch_guest(void)
{
    if (fetch_one("vmlinuz", capy_kernel_path) != 0)
        return -1;
    if (fetch_one("initramfs.cpio.gz", capy_initrd_path) != 0)
        return -1;
    return 0;
}
