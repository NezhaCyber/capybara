/* mcp_main.c -- standalone capybara-mcp JSON-RPC 2.0 stdio server.
 *
 * Portable counterpart to src/mcp/main.s + src/mcp/json.s for Linux, Termux,
 * and Windows. Uses static .bss buffers and performs no heap allocations in
 * the request loop.
 */

#include "capy.h"
#include "mcp_text.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef CAPY_OS_WINDOWS
#  include <io.h>
#  include <fcntl.h>
#else
#  include <fcntl.h>
#  include <limits.h>
#  include <signal.h>
#  include <sys/wait.h>
#  include <unistd.h>
#endif

#define MCP_LINE_MAX      65536
#define MCP_OUT_MAX       131072
#define MCP_CAP_MAX       32768
#define TOK_MAX           256
#define DEFAULT_LOG_LINES 80
#define LOG_TAIL_BYTES    32768

static char mcp_self[CAPY_HOME_MAX];
static char mcp_bin[CAPY_HOME_MAX];
static char mcp_in[MCP_LINE_MAX];
static char mcp_out[MCP_OUT_MAX];
static size_t mcp_out_len = 0;
static char mcp_cap[MCP_CAP_MAX];
static char mcp_log_buf[LOG_TAIL_BYTES + 1];

static char mcp_idtok[TOK_MAX];
static size_t mcp_idlen = 0;

/* --- output buffer helpers --- */

static void out_reset(void)
{
    mcp_out_len = 0;
}

static void out_put_n(const char *s, size_t n)
{
    if (mcp_out_len + n >= MCP_OUT_MAX)
        n = (MCP_OUT_MAX - 1 > mcp_out_len) ? (MCP_OUT_MAX - 1 - mcp_out_len) : 0;
    if (n > 0) {
        cb_memcpy(mcp_out + mcp_out_len, s, n);
        mcp_out_len += n;
    }
}

static void out_put(const char *s)
{
    out_put_n(s, cb_strlen(s));
}

static void out_put_json_str(const char *s)
{
    out_put_n("\"", 1);
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        unsigned char c = *p;
        if (c == '"')       out_put_n("\\\"", 2);
        else if (c == '\\') out_put_n("\\\\", 2);
        else if (c == '\n') out_put_n("\\n", 2);
        else if (c == '\r') out_put_n("\\r", 2);
        else if (c == '\t') out_put_n("\\t", 2);
        else if (c < 0x20) {
            char esc[8];
            static const char hex[] = "0123456789abcdef";
            esc[0] = '\\'; esc[1] = 'u'; esc[2] = '0'; esc[3] = '0';
            esc[4] = hex[(c >> 4) & 0xf];
            esc[5] = hex[c & 0xf];
            out_put_n(esc, 6);
        } else {
            out_put_n((const char *)p, 1);
        }
    }
    out_put_n("\"", 1);
}

static void out_flush(void)
{
    out_put_n("\n", 1);
    cb_write_all(1, mcp_out, mcp_out_len);
}

static void reply_open(void)
{
    out_reset();
    out_put("{\"jsonrpc\":\"2.0\",\"id\":");
    out_put_n(mcp_idtok, mcp_idlen);
    out_put(",\"result\":");
}

static void reply_close(void)
{
    out_put("}");
    out_flush();
}

static void reply_error(int msg_id, int code_pos)
{
    char num[24];
    cb_utoa((uint64_t)code_pos, num);
    out_reset();
    out_put("{\"jsonrpc\":\"2.0\",\"id\":");
    out_put_n(mcp_idtok, mcp_idlen);
    out_put(",\"error\":{\"code\":-");
    out_put(num);
    out_put(",\"message\":");
    out_put_json_str(mcp_txt(msg_id));
    out_put("}}");
    out_flush();
}

/* --- minimal zero-alloc JSON field extractor --- */

static const char *skip_ws(const char *p)
{
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
        p++;
    return p;
}

static const char *skip_string(const char *p)
{
    if (*p != '"')
        return p;
    p++;
    while (*p) {
        if (*p == '\\' && p[1]) {
            p += 2;
            continue;
        }
        if (*p == '"')
            return p + 1;
        p++;
    }
    return p;
}

static const char *skip_value(const char *p)
{
    p = skip_ws(p);
    if (*p == '"')
        return skip_string(p);
    if (*p == '{' || *p == '[') {
        char open = *p, close = (open == '{') ? '}' : ']';
        int depth = 1;
        p++;
        while (*p && depth > 0) {
            if (*p == '"') {
                p = skip_string(p);
                continue;
            }
            if (*p == open) depth++;
            else if (*p == close) depth--;
            p++;
        }
        return p;
    }
    while (*p && *p != ',' && *p != '}' && *p != ']' &&
           *p != ' ' && *p != '\t' && *p != '\r' && *p != '\n')
        p++;
    return p;
}

/* Find value pointer for a key inside JSON object `obj`. */
static const char *json_find_in(const char *obj, const char *key)
{
    const char *p = skip_ws(obj);
    if (*p != '{')
        return NULL;
    p++;
    size_t klen = cb_strlen(key);
    while (*p) {
        p = skip_ws(p);
        if (*p == '}' || !*p)
            return NULL;
        if (*p == ',') {
            p++;
            continue;
        }
        if (*p != '"')
            return NULL;
        const char *ks = p + 1;
        const char *ke = skip_string(p);
        if (ke <= ks)
            return NULL;
        size_t len = (size_t)((ke - 1) - ks);
        p = skip_ws(ke);
        if (*p != ':')
            return NULL;
        p = skip_ws(p + 1);
        if (len == klen && cb_strncmp_n(ks, key, klen) == 0)
            return p;
        p = skip_value(p);
    }
    return NULL;
}

/* Extract raw JSON token (number, string with quotes, null, bool). */
static size_t json_copy_raw(const char *val, char *out, size_t cap)
{
    if (!val || cap == 0)
        return 0;
    const char *s = skip_ws(val);
    const char *e = skip_value(s);
    size_t n = (size_t)(e - s);
    if (n >= cap)
        n = cap - 1;
    cb_memcpy(out, s, n);
    out[n] = '\0';
    return n;
}

/* Extract unescaped JSON string content. Returns 1 on success, 0 if not a string. */
static int json_copy_str(const char *val, char *out, size_t cap)
{
    if (!val || cap == 0)
        return 0;
    const char *p = skip_ws(val);
    if (*p != '"')
        return 0;
    p++;
    size_t i = 0;
    while (*p && *p != '"') {
        char c = *p++;
        if (c == '\\' && *p) {
            char e = *p++;
            if (e == 'n') c = '\n';
            else if (e == 'r') c = '\r';
            else if (e == 't') c = '\t';
            else c = e;
        }
        if (i + 1 < cap)
            out[i++] = c;
    }
    out[i] = '\0';
    return 1;
}

static int json_read_uint(const char *val, uint64_t *out)
{
    if (!val)
        return 0;
    const char *p = skip_ws(val);
    if (*p < '0' || *p > '9')
        return 0;
    *out = cb_atou(p);
    return 1;
}

/* --- binary discovery --- */

static void locate_self_and_bin(const char *argv0)
{
    cb_strlcpy(mcp_self, argv0 ? argv0 : "capybara-mcp", sizeof(mcp_self));

#ifdef CAPY_OS_WINDOWS
    char exe[CAPY_HOME_MAX];
    if (capy_get_exe_path(exe, sizeof(exe)) == 0)
        cb_strlcpy(mcp_self, exe, sizeof(mcp_self));
#else
    if (argv0 && argv0[0] != '/') {
        char resolved[PATH_MAX];
        if (realpath(argv0, resolved) != NULL)
            cb_strlcpy(mcp_self, resolved, sizeof(mcp_self));
        else {
            char exe[CAPY_HOME_MAX];
            if (capy_get_exe_path(exe, sizeof(exe)) == 0)
                cb_strlcpy(mcp_self, exe, sizeof(mcp_self));
        }
    }
#endif

    const char *env_bin = getenv("CAPYBARA_BIN");
    if (env_bin && env_bin[0]) {
#ifdef CAPY_OS_WINDOWS
        if (_access(env_bin, 0) == 0) {
            cb_strlcpy(mcp_bin, env_bin, sizeof(mcp_bin));
            return;
        }
#else
        if (access(env_bin, X_OK) == 0) {
            cb_strlcpy(mcp_bin, env_bin, sizeof(mcp_bin));
            return;
        }
#endif
    }

    const char *slash = strrchr(mcp_self, '/');
#ifdef CAPY_OS_WINDOWS
    const char *bslash = strrchr(mcp_self, '\\');
    if (bslash && (!slash || bslash > slash))
        slash = bslash;
    const char *sibling = "capybara.exe";
#else
    const char *sibling = "capybara";
#endif
    if (slash) {
        size_t dlen = (size_t)(slash - mcp_self) + 1;
        if (dlen + cb_strlen(sibling) + 1 < sizeof(mcp_bin)) {
            cb_memcpy(mcp_bin, mcp_self, dlen);
            cb_strlcpy(mcp_bin + dlen, sibling, sizeof(mcp_bin) - dlen);
#ifdef CAPY_OS_WINDOWS
            if (_access(mcp_bin, 0) == 0)
                return;
#else
            if (access(mcp_bin, X_OK) == 0)
                return;
#endif
        }
    }

    cb_strlcpy(mcp_bin, sibling, sizeof(mcp_bin));
}

/* --- run capybara CLI capturing stdout+stderr --- */

static int run_cli(char *const argv[], char *buf, size_t cap, int *exit_code)
{
    *exit_code = 1;
    if (cap == 0)
        return -1;
    buf[0] = '\0';

#ifdef CAPY_OS_WINDOWS
    SECURITY_ATTRIBUTES sa;
    cb_memset(&sa, 0, sizeof(sa));
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE rpipe = NULL, wpipe = NULL;
    if (!CreatePipe(&rpipe, &wpipe, &sa, 0))
        return -1;
    SetHandleInformation(rpipe, HANDLE_FLAG_INHERIT, 0);

    char cmd[2048];
    cmd[0] = '\0';
    for (int i = 0; argv[i]; i++) {
        size_t len = cb_strlen(cmd);
        if (i > 0 && len + 1 < sizeof(cmd))
            cmd[len++] = ' ';
        if (len + 1 < sizeof(cmd))
            cmd[len++] = '"';
        for (const char *p = argv[i]; *p && len + 3 < sizeof(cmd); p++) {
            if (*p == '"') cmd[len++] = '\\';
            cmd[len++] = *p;
        }
        if (len + 1 < sizeof(cmd))
            cmd[len++] = '"';
        cmd[len] = '\0';
    }

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    cb_memset(&si, 0, sizeof(si));
    cb_memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput  = GetStdHandle(STD_INPUT_HANDLE);
    si.hStdOutput = wpipe;
    si.hStdError  = wpipe;

    BOOL ok = CreateProcessA(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                             NULL, NULL, &si, &pi);
    CloseHandle(wpipe);
    if (!ok) {
        CloseHandle(rpipe);
        return -1;
    }

    size_t got = 0;
    DWORD rd = 0;
    while (got + 1 < cap && ReadFile(rpipe, buf + got, (DWORD)(cap - 1 - got), &rd, NULL) && rd > 0) {
        got += (size_t)rd;
    }
    buf[got] = '\0';
    CloseHandle(rpipe);

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 1;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    *exit_code = (int)code;
    return 0;
#else
    int pfd[2];
    if (pipe(pfd) != 0)
        return -1;

    pid_t pid = fork();
    if (pid < 0) {
        close(pfd[0]);
        close(pfd[1]);
        return -1;
    }
    if (pid == 0) {
        close(pfd[0]);
        int devnull = open("/dev/null", O_RDONLY);
        if (devnull >= 0) {
            dup2(devnull, STDIN_FILENO);
            close(devnull);
        }
        dup2(pfd[1], STDOUT_FILENO);
        dup2(pfd[1], STDERR_FILENO);
        close(pfd[1]);
        execvp(argv[0], argv);
        _exit(127);
    }

    close(pfd[1]);
    size_t got = 0;
    while (got + 1 < cap) {
        ssize_t n = read(pfd[0], buf + got, cap - 1 - got);
        if (n <= 0) {
            if (n < 0 && errno == EINTR)
                continue;
            break;
        }
        got += (size_t)n;
    }
    buf[got] = '\0';
    close(pfd[0]);

    int st = 0;
    waitpid(pid, &st, 0);
    if (WIFEXITED(st)) {
        *exit_code = WEXITSTATUS(st);
        if (*exit_code == 127 && got == 0)
            return -1;
    } else {
        *exit_code = 1;
    }
    return 0;
#endif
}

static void send_tool_result(const char *text, int is_error)
{
    reply_open();
    out_put("{\"content\":[{\"type\":\"text\",\"text\":");
    out_put_json_str(text && text[0] ? text : mcp_txt(TXT_MSG_NONE));
    out_put("}],\"isError\":");
    out_put(is_error ? "true" : "false");
    out_put("}");
    reply_close();
}

static void handle_logs_tool(uint64_t want_lines)
{
    if (want_lines == 0) want_lines = DEFAULT_LOG_LINES;
    if (want_lines > 2000) want_lines = 2000;

    const char *home = getenv("HOME");
#ifdef CAPY_OS_WINDOWS
    if (!home || !home[0]) home = getenv("USERPROFILE");
#endif
    if (!home || !home[0]) {
        send_tool_result(mcp_txt(TXT_MSG_NOLOG), 1);
        return;
    }

    char log_path[CAPY_HOME_MAX];
#ifdef CAPY_OS_WINDOWS
    snprintf(log_path, sizeof(log_path), "%s\\.capybara\\capybara.log", home);
#else
    snprintf(log_path, sizeof(log_path), "%s/.capybara/capybara.log", home);
#endif

    FILE *f = fopen(log_path, "rb");
    if (!f) {
        send_tool_result(mcp_txt(TXT_MSG_NOLOG), 1);
        return;
    }

    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    if (sz < 0) sz = 0;
    long start = sz > LOG_TAIL_BYTES ? (sz - LOG_TAIL_BYTES) : 0;
    fseek(f, start, SEEK_SET);
    size_t n = fread(mcp_log_buf, 1, LOG_TAIL_BYTES, f);
    fclose(f);
    mcp_log_buf[n] = '\0';

    /* Walk backwards from end to find last `want_lines` newlines */
    size_t pos = n;
    uint64_t seen = 0;
    if (pos > 0 && mcp_log_buf[pos - 1] == '\n')
        pos--;
    while (pos > 0) {
        if (mcp_log_buf[pos - 1] == '\n') {
            seen++;
            if (seen >= want_lines)
                break;
        }
        pos--;
    }

    send_tool_result(mcp_log_buf + pos, 0);
}

static void handle_tools_call(const char *params)
{
    if (!params) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }
    char name[TOK_MAX];
    const char *name_v = json_find_in(params, "name");
    if (!json_copy_str(name_v, name, sizeof(name))) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }

    const char *args = json_find_in(params, "arguments");

    if (cb_streq(name, "capybara_logs")) {
        uint64_t lines = DEFAULT_LOG_LINES;
        if (args)
            json_read_uint(json_find_in(args, "lines"), &lines);
        handle_logs_tool(lines);
        return;
    }

    const char *verb = NULL;
    if      (cb_streq(name, "capybara_start"))    verb = "start";
    else if (cb_streq(name, "capybara_stop"))     verb = "stop";
    else if (cb_streq(name, "capybara_status"))   verb = "status";
    else if (cb_streq(name, "capybara_ps"))       verb = "ps";
    else if (cb_streq(name, "capybara_stat"))     verb = "stat";
    else if (cb_streq(name, "capybara_doctor"))   verb = "doctor";
    else if (cb_streq(name, "capybara_selftest")) verb = "selftest";
    else if (cb_streq(name, "capybara_bench"))    verb = "bench";
    else if (cb_streq(name, "capybara_version"))  verb = "version";
    else if (cb_streq(name, "capybara_help"))     verb = "help";
    else {
        reply_error(TXT_MSG_NOTOOL, 32602);
        return;
    }

    char *argv[12];
    char cpus_s[24], mem_s[24];
    int a = 0;
    argv[a++] = mcp_bin;
    argv[a++] = (char *)verb;

    if (cb_streq(verb, "start") && args) {
        uint64_t v = 0;
        if (json_read_uint(json_find_in(args, "cpus"), &v) && v >= 1 && v <= 32) {
            cb_utoa(v, cpus_s);
            argv[a++] = "--cpus";
            argv[a++] = cpus_s;
        }
        if (json_read_uint(json_find_in(args, "memory"), &v) && v >= 128) {
            cb_utoa(v, mem_s);
            argv[a++] = "--memory";
            argv[a++] = mem_s;
        }
    }
    argv[a] = NULL;

    int rc = 1;
    if (run_cli(argv, mcp_cap, sizeof(mcp_cap), &rc) != 0) {
        send_tool_result(mcp_txt(TXT_MSG_NOBIN), 1);
        return;
    }
    send_tool_result(mcp_cap, rc != 0);
}

static void handle_prompts_get(const char *params)
{
    if (!params) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }
    char name[TOK_MAX];
    if (!json_copy_str(json_find_in(params, "name"), name, sizeof(name))) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }

    int desc_id = -1, body_id = -1;
    if (cb_streq(name, "setup")) {
        desc_id = TXT_DESC_SETUP;
        body_id = TXT_PROMPT_SETUP;
    } else if (cb_streq(name, "troubleshoot")) {
        desc_id = TXT_DESC_TROUBLE;
        body_id = TXT_PROMPT_TROUBLE;
    } else if (cb_streq(name, "size-the-guest")) {
        desc_id = TXT_DESC_SIZE;
        body_id = TXT_PROMPT_SIZE;
    } else {
        reply_error(TXT_MSG_NOPROMPT, 32602);
        return;
    }

    reply_open();
    out_put("{\"description\":");
    out_put_json_str(mcp_txt(desc_id));
    out_put(",\"messages\":[{\"role\":\"user\",\"content\":{\"type\":\"text\",\"text\":");
    out_put_json_str(mcp_txt(body_id));
    out_put("}}]}");
    reply_close();
}

static void handle_resources_read(const char *params)
{
    if (!params) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }
    char uri[TOK_MAX];
    if (!json_copy_str(json_find_in(params, "uri"), uri, sizeof(uri))) {
        reply_error(TXT_MSG_BADPARAMS, 32602);
        return;
    }

    int body_id = -1;
    if      (cb_streq(uri, "capybara://reference/commands"))        body_id = TXT_RES_COMMANDS;
    else if (cb_streq(uri, "capybara://reference/config"))          body_id = TXT_RES_CONFIG;
    else if (cb_streq(uri, "capybara://reference/troubleshooting")) body_id = TXT_RES_TROUBLE;
    else if (cb_streq(uri, "capybara://reference/mcp"))             body_id = TXT_RES_MCP;
    else {
        reply_error(TXT_MSG_NORES, 32602);
        return;
    }

    reply_open();
    out_put("{\"contents\":[{\"uri\":");
    out_put_json_str(uri);
    out_put(",\"mimeType\":\"text/markdown\",\"text\":");
    out_put_json_str(mcp_txt(body_id));
    out_put("}]}");
    reply_close();
}

static void handle_line(const char *line)
{
    const char *p = skip_ws(line);
    if (!*p)
        return;

    const char *id_v = json_find_in(p, "id");
    if (id_v) {
        mcp_idlen = json_copy_raw(id_v, mcp_idtok, sizeof(mcp_idtok));
    } else {
        cb_strlcpy(mcp_idtok, "null", sizeof(mcp_idtok));
        mcp_idlen = 4;
    }

    char method[TOK_MAX];
    if (!json_copy_str(json_find_in(p, "method"), method, sizeof(method))) {
        reply_error(TXT_MSG_BADREQ, 32600);
        return;
    }

    if (cb_strncmp_n(method, "notifications/", 14) == 0)
        return;

    const char *params = json_find_in(p, "params");

    if (cb_streq(method, "ping")) {
        reply_open();
        out_put("{}");
        reply_close();
    } else if (cb_streq(method, "initialize")) {
        reply_open();
        out_put("{\"protocolVersion\":\"2024-11-05\","
                "\"capabilities\":{\"tools\":{},\"prompts\":{},\"resources\":{}},"
                "\"serverInfo\":{\"name\":\"capybara\",\"version\":\"" CAPY_VERSION "\"},"
                "\"instructions\":");
        out_put_json_str(mcp_txt(TXT_INSTRUCTIONS));
        out_put("}");
        reply_close();
    } else if (cb_streq(method, "tools/list")) {
        reply_open();
        out_put(mcp_txt(TXT_TOOLS));
        reply_close();
    } else if (cb_streq(method, "tools/call")) {
        handle_tools_call(params);
    } else if (cb_streq(method, "prompts/list")) {
        reply_open();
        out_put(mcp_txt(TXT_PROMPTS));
        reply_close();
    } else if (cb_streq(method, "prompts/get")) {
        handle_prompts_get(params);
    } else if (cb_streq(method, "resources/list")) {
        reply_open();
        out_put(mcp_txt(TXT_RESOURCES));
        reply_close();
    } else if (cb_streq(method, "resources/read")) {
        handle_resources_read(params);
    } else {
        reply_error(TXT_MSG_NOMETHOD, 32601);
    }
}

int main(int argc, char **argv)
{
    cb_console_init();
#ifdef CAPY_OS_WINDOWS
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#else
    signal(SIGPIPE, SIG_IGN);
#endif

    capy_lang_init();
    locate_self_and_bin(argc > 0 ? argv[0] : NULL);

    if (argc >= 2) {
        if (cb_streq(argv[1], "--help") || cb_streq(argv[1], "-h")) {
            cb_out(mcp_txt(TXT_HELP));
            return 0;
        }
        if (cb_streq(argv[1], "--version")) {
            cb_out("capybara-mcp " CAPY_VERSION "\n");
            return 0;
        }
        if (cb_streq(argv[1], "--print-config")) {
            out_reset();
            out_put("{\n  \"mcpServers\": {\n    \"capybara\": {\n      \"command\": ");
            out_put_json_str(mcp_self);
            out_put("\n    }\n  }\n}\n");
            cb_write_all(1, mcp_out, mcp_out_len);
            return 0;
        }
        cb_puts_err("capybara-mcp: unknown option (try --help)\n");
        return 2;
    }

    while (fgets(mcp_in, sizeof(mcp_in), stdin) != NULL) {
        handle_line(mcp_in);
    }
    return 0;
}
