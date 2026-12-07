/* proc.c -- process memory stats, monotonic clocks, sleep, and executable path.
 *
 * Linux / Termux: /proc/self/statm + getrusage(RUSAGE_SELF), clock_gettime(CLOCK_MONOTONIC), /proc/self/exe.
 * Windows: GetProcessMemoryInfo, QueryPerformanceCounter, GetModuleFileNameA.
 */

#include "capy.h"

#include <stdio.h>
#include <stdlib.h>

#ifdef CAPY_OS_WINDOWS
#  include <psapi.h>
#  include <process.h>
#else
#  include <fcntl.h>
#  include <sys/resource.h>
#  include <time.h>
#  include <unistd.h>
#endif

uint64_t capy_rss = 0;
uint64_t capy_rss_peak = 0;
static uint64_t capy_started_sec = 0;

int capy_mem_stats(void)
{
#ifdef CAPY_OS_WINDOWS
    PROCESS_MEMORY_COUNTERS pmc;
    cb_memset(&pmc, 0, sizeof(pmc));
    pmc.cb = sizeof(pmc);
    if (!GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc))) {
        capy_rss = 0;
        capy_rss_peak = 0;
        return -1;
    }
    capy_rss = (uint64_t)pmc.WorkingSetSize;
    capy_rss_peak = (uint64_t)pmc.PeakWorkingSetSize;
    return 0;
#else
    capy_rss = 0;
    capy_rss_peak = 0;

    /* Current RSS from /proc/self/statm: "<size> <resident> ..." in pages */
    int fd = open("/proc/self/statm", O_RDONLY);
    if (fd >= 0) {
        char buf[128];
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n > 0) {
            buf[n] = '\0';
            char *p = buf;
            while (*p && *p != ' ') p++;
            while (*p == ' ') p++;
            uint64_t pages = cb_atou(p);
            long ps = sysconf(_SC_PAGESIZE);
            if (ps <= 0) ps = 4096;
            capy_rss = pages * (uint64_t)ps;
        }
    }

    /* Peak RSS from getrusage: ru_maxrss is in KiB on Linux & Android */
    struct rusage ru;
    cb_memset(&ru, 0, sizeof(ru));
    if (getrusage(RUSAGE_SELF, &ru) == 0) {
        capy_rss_peak = (uint64_t)ru.ru_maxrss * 1024u;
        if (capy_rss == 0)
            capy_rss = capy_rss_peak;
    }
    return 0;
#endif
}

uint64_t capy_monotonic_us(void)
{
#ifdef CAPY_OS_WINDOWS
    static LARGE_INTEGER freq = {0};
    LARGE_INTEGER now;
    if (freq.QuadPart == 0)
        QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&now);
    if (freq.QuadPart == 0)
        return (uint64_t)GetTickCount64() * 1000u;
    return (uint64_t)((now.QuadPart * 1000000ULL) / (uint64_t)freq.QuadPart);
#else
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
        return 0;
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000L);
#endif
}

uint64_t capy_monotonic_ms(void)
{
    return capy_monotonic_us() / 1000u;
}

void capy_mark_started(void)
{
    capy_started_sec = capy_monotonic_us() / 1000000u;
}

uint64_t capy_uptime(void)
{
    uint64_t now = capy_monotonic_us() / 1000000u;
    return now >= capy_started_sec ? (now - capy_started_sec) : 0;
}

void capy_sleep_ms(uint32_t ms)
{
#ifdef CAPY_OS_WINDOWS
    Sleep(ms);
#else
    struct timespec ts;
    ts.tv_sec = (time_t)(ms / 1000u);
    ts.tv_nsec = (long)((ms % 1000u) * 1000000u);
    nanosleep(&ts, NULL);
#endif
}

void capy_sleep_us(uint32_t us)
{
#ifdef CAPY_OS_WINDOWS
    DWORD ms = (us + 999u) / 1000u;
    Sleep(ms > 0 ? ms : 1);
#else
    struct timespec ts;
    ts.tv_sec = (time_t)(us / 1000000u);
    ts.tv_nsec = (long)((us % 1000000u) * 1000u);
    nanosleep(&ts, NULL);
#endif
}

int capy_getpid(void)
{
#ifdef CAPY_OS_WINDOWS
    return (int)GetCurrentProcessId();
#else
    return (int)getpid();
#endif
}

int capy_get_exe_path(char *buf, size_t cap)
{
    if (cap == 0)
        return -1;
#ifdef CAPY_OS_WINDOWS
    DWORD n = GetModuleFileNameA(NULL, buf, (DWORD)cap);
    if (n == 0 || n >= cap)
        return -1;
    buf[n] = '\0';
    return 0;
#else
    ssize_t n = readlink("/proc/self/exe", buf, cap - 1);
    if (n <= 0)
        return -1;
    buf[n] = '\0';
    return 0;
#endif
}
