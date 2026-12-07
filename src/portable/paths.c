/* paths.c -- resolve $HOME/.capybara (or %USERPROFILE%\.capybara) once at startup.
 *
 * Handles Linux, Termux (Android $PREFIX/$TMPDIR), and Windows.
 */

#include "capy.h"

#include <stdlib.h>
#include <string.h>

#ifdef CAPY_OS_WINDOWS
#  include <direct.h>
#  include <errno.h>
#  include <process.h>
#else
#  include <sys/stat.h>
#  include <errno.h>
#endif

char capy_dir[CAPY_HOME_MAX];
char capy_user_home[CAPY_HOME_MAX];
char capy_docker_sock[CAPY_HOME_MAX];
char capy_control_sock[CAPY_HOME_MAX];
char capy_pid_file[CAPY_HOME_MAX];
char capy_log_file[CAPY_HOME_MAX];
char capy_tmp_dir[CAPY_HOME_MAX];

int capy_is_termux(void)
{
#ifdef CAPY_OS_TERMUX
    return 1;
#elif defined(CAPY_OS_WINDOWS)
    return 0;
#else
    if (getenv("TERMUX_VERSION") != NULL)
        return 1;
    const char *pfx = getenv("PREFIX");
    if (pfx && strstr(pfx, "com.termux") != NULL)
        return 1;
    return 0;
#endif
}

const char *capy_platform_name(void)
{
#ifdef CAPY_OS_WINDOWS
    return "windows";
#else
    if (capy_is_termux())
        return "termux";
    return "linux";
#endif
}

void capy_join_dir(char *dst, const char *suffix)
{
    size_t n = cb_strlcpy(dst, capy_dir, CAPY_HOME_MAX);
    if (n < CAPY_HOME_MAX)
        cb_strlcpy(dst + n, suffix, CAPY_HOME_MAX - n);
}

void capy_paths_init(void)
{
    const char *home = getenv("HOME");
#ifdef CAPY_OS_WINDOWS
    char win_home[CAPY_HOME_MAX];
    if (!home || !home[0])
        home = getenv("USERPROFILE");
    if (!home || !home[0]) {
        const char *drv = getenv("HOMEDRIVE");
        const char *pth = getenv("HOMEPATH");
        if (drv && pth) {
            size_t n = cb_strlcpy(win_home, drv, sizeof(win_home));
            cb_strlcpy(win_home + n, pth, sizeof(win_home) - n);
            home = win_home;
        }
    }
#endif
    if (!home || !home[0])
        cb_die("HOME is not set");

    size_t hlen = cb_strlen(home);
    /* strip trailing slash unless root */
    cb_strlcpy(capy_user_home, home, CAPY_HOME_MAX);
    while (hlen > 1 && (capy_user_home[hlen - 1] == '/' || capy_user_home[hlen - 1] == '\\')) {
        capy_user_home[--hlen] = '\0';
    }

    if (hlen > CAPY_HOME_MAX - 32)
        cb_die("HOME is too long");

#ifdef CAPY_OS_WINDOWS
    const char *sep = "\\";
    const char *sfx_capy = "\\.capybara";
    const char *sfx_docker = "\\docker.sock";
    const char *sfx_control = "\\control.sock";
    const char *sfx_pid = "\\capybara.pid";
    const char *sfx_log = "\\capybara.log";
#else
    const char *sep = "/";
    const char *sfx_capy = "/.capybara";
    const char *sfx_docker = "/docker.sock";
    const char *sfx_control = "/control.sock";
    const char *sfx_pid = "/capybara.pid";
    const char *sfx_log = "/capybara.log";
#endif
    (void)sep;

    size_t n = cb_strlcpy(capy_dir, capy_user_home, CAPY_HOME_MAX);
    cb_strlcpy(capy_dir + n, sfx_capy, CAPY_HOME_MAX - n);

    capy_join_dir(capy_docker_sock, sfx_docker);
    capy_join_dir(capy_control_sock, sfx_control);
    capy_join_dir(capy_pid_file, sfx_pid);
    capy_join_dir(capy_log_file, sfx_log);

    /* temp directory: respects Termux $TMPDIR / $PREFIX/tmp and Windows %TEMP% */
    const char *tmp = getenv("TMPDIR");
#ifdef CAPY_OS_WINDOWS
    if (!tmp || !tmp[0]) tmp = getenv("TEMP");
    if (!tmp || !tmp[0]) tmp = getenv("TMP");
    if (!tmp || !tmp[0]) tmp = capy_dir;
    cb_strlcpy(capy_tmp_dir, tmp, CAPY_HOME_MAX);
#else
    if (tmp && tmp[0]) {
        cb_strlcpy(capy_tmp_dir, tmp, CAPY_HOME_MAX);
    } else if (capy_is_termux()) {
        const char *pfx = getenv("PREFIX");
        if (pfx && pfx[0]) {
            size_t pn = cb_strlcpy(capy_tmp_dir, pfx, CAPY_HOME_MAX);
            cb_strlcpy(capy_tmp_dir + pn, "/tmp", CAPY_HOME_MAX - pn);
        } else {
            cb_strlcpy(capy_tmp_dir, "/data/data/com.termux/files/usr/tmp", CAPY_HOME_MAX);
        }
    } else {
        cb_strlcpy(capy_tmp_dir, "/tmp", CAPY_HOME_MAX);
    }
#endif

#ifdef CAPY_OS_WINDOWS
    if (_mkdir(capy_dir) != 0 && errno != EEXIST) {
        cb_log_errno("cannot create", capy_dir, errno);
        _exit(1);
    }
#else
    if (mkdir(capy_dir, 0700) != 0 && errno != EEXIST) {
        cb_log_errno("cannot create", capy_dir, errno);
        _exit(1);
    }
#endif
}
