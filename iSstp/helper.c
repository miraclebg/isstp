/*
 * helper.c - privileged launcher for sstpc.
 *
 * Installed setuid root in /Library/PrivilegedHelperTools/iSstp by
 * install.sh. Because any local user can run it, every input is treated
 * as hostile:
 *
 *   - no shell is involved: sstpc is started with execve() and a fixed,
 *     minimal environment;
 *   - the caller cannot name the program to run: it picks either the
 *     bundled sstpc or the external one an administrator configured in a
 *     root-owned file (install.sh set-external). Either must be owned by
 *     root and not writable by anyone else (file and every parent directory);
 *   - pppd runs as root and its options can load plugins and run commands,
 *     so only an allowlist of harmless pppd options is accepted;
 *   - sstpc writes the password unescaped into a pppd options file, so
 *     quotes, backslashes and control characters are rejected;
 *   - the password is read from stdin, not from this process's argv. sstpc
 *     1.0.20 only accepts it as --password; sstpc overwrites that argument
 *     right after parsing, so it is visible in its argv only briefly at
 *     startup.
 *
 * Usage:
 *   helper start <bundled|external> <cert-warn:0|1> <user> <server> [pppd-option ...]
 *        (password on stdin)
 *   helper check ...same as start...   validate and print, without root
 *   helper stop
 *   helper version
 */

#include <ctype.h>
#include <errno.h>
#include <grp.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef HELPER_DIR
#define HELPER_DIR "/Library/PrivilegedHelperTools/iSstp"
#endif

#define HELPER_VERSION "2"
#ifndef BUNDLED_SSTPC
#define BUNDLED_SSTPC HELPER_DIR "/sstpc"
#endif
/* Root-owned file holding the administrator-approved external sstpc path. */
#ifndef EXTERNAL_SSTPC_CONFIG
#define EXTERNAL_SSTPC_CONFIG HELPER_DIR "/external-sstpc"
#endif
#define CA_BUNDLE "/etc/ssl/cert.pem"

#define EXIT_USAGE 64
#define EXIT_INVALID 65
#define EXIT_PRIV 77

/*
 * sstpc 1.0.20 copies pppd options into a fixed `const char *args[20]`
 * without a bounds check (src/sstp-pppd.c). With user and password given it
 * uses 7 slots itself plus the terminating NULL, leaving 12 for us.
 */
#define MAX_PPPD_ARGS 12

/*
 * sstpc formats `password "<pw>"\n` into a 255-byte buffer and then writes
 * the untruncated length, reading past the buffer for long passwords.
 */
#define MAX_PASSWORD 200

enum arg_kind { ARG_NONE, ARG_UINT, ARG_WORD };

struct pppd_option {
    const char *name;
    enum arg_kind arg;
};

/* pppd options that cannot run code, read files or change other system state. */
static const struct pppd_option allowed_options[] = {
    { "usepeerdns", ARG_NONE },
    { "noauth", ARG_NONE },
    { "noipdefault", ARG_NONE },
    { "defaultroute", ARG_NONE },
    { "nodefaultroute", ARG_NONE },
    { "debug", ARG_NONE },
    { "nodetach", ARG_NONE },
    { "persist", ARG_NONE },
    { "nopersist", ARG_NONE },
    { "require-pap", ARG_NONE },
    { "require-chap", ARG_NONE },
    { "require-mschap", ARG_NONE },
    { "require-mschap-v2", ARG_NONE },
    { "require-eap", ARG_NONE },
    { "refuse-pap", ARG_NONE },
    { "refuse-chap", ARG_NONE },
    { "refuse-mschap", ARG_NONE },
    { "refuse-mschap-v2", ARG_NONE },
    { "refuse-eap", ARG_NONE },
    { "require-mppe", ARG_NONE },
    { "require-mppe-40", ARG_NONE },
    { "require-mppe-128", ARG_NONE },
    { "nomppe", ARG_NONE },
    { "nomppe-40", ARG_NONE },
    { "nomppe-128", ARG_NONE },
    { "mppe-stateful", ARG_NONE },
    { "nomppe-stateful", ARG_NONE },
    { "noccp", ARG_NONE },
    { "nodeflate", ARG_NONE },
    { "nobsdcomp", ARG_NONE },
    { "nopcomp", ARG_NONE },
    { "noaccomp", ARG_NONE },
    { "novj", ARG_NONE },
    { "novjccomp", ARG_NONE },
    { "+ipv6", ARG_NONE },
    { "-ipv6", ARG_NONE },
    { "ipv6cp-use-ipaddr", ARG_NONE },
    { "mtu", ARG_UINT },
    { "mru", ARG_UINT },
    { "maxfail", ARG_UINT },
    { "holdoff", ARG_UINT },
    { "idle", ARG_UINT },
    { "lcp-echo-interval", ARG_UINT },
    { "lcp-echo-failure", ARG_UINT },
    { "lcp-restart", ARG_UINT },
    { "lcp-max-configure", ARG_UINT },
    { "lcp-max-terminate", ARG_UINT },
    { "lcp-max-failure", ARG_UINT },
    { "ipcp-restart", ARG_UINT },
    { "ipcp-max-configure", ARG_UINT },
    { "ipcp-max-terminate", ARG_UINT },
    { "ipcp-max-failure", ARG_UINT },
    { "ipparam", ARG_WORD },
    { "remotename", ARG_WORD },
};

__attribute__((noreturn)) static void die(int code, const char *fmt, const char *arg)
{
    fflush(stdout);
    fprintf(stderr, "iSstp helper: ");
    fprintf(stderr, fmt, arg);
    fputc('\n', stderr);
    exit(code);
}

static int is_uint(const char *s)
{
    if (*s == '\0' || strlen(s) > 9) {
        return 0;
    }
    for (; *s; ++s) {
        if (!isdigit((unsigned char)*s)) {
            return 0;
        }
    }
    return 1;
}

static int is_word(const char *s)
{
    if (*s == '\0' || *s == '-' || strlen(s) > 64) {
        return 0;
    }
    for (; *s; ++s) {
        if (!isalnum((unsigned char)*s) && !strchr("._@-", *s)) {
            return 0;
        }
    }
    return 1;
}

/* Text that ends up inside a quoted pppd option: printable, no " or \. */
static int is_safe_text(const char *s, size_t max)
{
    size_t len = strlen(s);
    if (len == 0 || len > max) {
        return 0;
    }
    for (; *s; ++s) {
        unsigned char c = (unsigned char)*s;
        if (c < 0x20 || c == 0x7f || c == '"' || c == '\\') {
            return 0;
        }
    }
    return 1;
}

/* host, host:port, IPv4 or [IPv6]:port */
static int is_server(const char *s)
{
    if (*s == '\0' || *s == '-' || strlen(s) > 255) {
        return 0;
    }
    for (; *s; ++s) {
        if (!isalnum((unsigned char)*s) && !strchr(".-_:[]", *s)) {
            return 0;
        }
    }
    return 1;
}

static int secure_node(const char *path, int want_file)
{
    struct stat st;
    if (lstat(path, &st) != 0) {
        return 0;
    }
    if (st.st_uid != 0 || (st.st_mode & (S_IWGRP | S_IWOTH))) {
        return 0;
    }
    return want_file ? S_ISREG(st.st_mode) : S_ISDIR(st.st_mode);
}

/*
 * Resolve path and check that it, and every directory above it, is owned by
 * root and not writable by group or others. Otherwise an unprivileged user
 * could swap the binary that we run as root.
 */
static int trusted_executable(const char *path, char resolved[PATH_MAX])
{
    char dir[PATH_MAX];
    char *slash;

    if (path[0] != '/' || realpath(path, resolved) == NULL) {
        return 0;
    }
    if (!secure_node(resolved, 1) || access(resolved, X_OK) != 0) {
        return 0;
    }
    strlcpy(dir, resolved, sizeof(dir));
    while ((slash = strrchr(dir, '/')) != NULL) {
        if (slash == dir) {
            return secure_node("/", 0);
        }
        *slash = '\0';
        if (!secure_node(dir, 0)) {
            return 0;
        }
    }
    return 0;
}

/* Reads the external sstpc path from the root-owned config file. */
static const char *external_sstpc(void)
{
    static char path[PATH_MAX];
    FILE *f;
    size_t len;

    if (!secure_node(EXTERNAL_SSTPC_CONFIG, 1)) {
        die(EXIT_INVALID, "%s",
            "no external sstpc has been approved by an administrator (" EXTERNAL_SSTPC_CONFIG ")");
    }
    f = fopen(EXTERNAL_SSTPC_CONFIG, "r");
    if (f == NULL || fgets(path, sizeof(path), f) == NULL) {
        die(EXIT_INVALID, "%s", "cannot read " EXTERNAL_SSTPC_CONFIG);
    }
    len = strlen(path);
    if (len > 0 && path[len - 1] == '\n') {
        path[--len] = '\0';
    } else if (fgetc(f) != EOF) {
        die(EXIT_INVALID, "%s", "path in " EXTERNAL_SSTPC_CONFIG " is too long");
    }
    /* exactly one line: what the administrator approved is what we run */
    if (fgetc(f) != EOF) {
        die(EXIT_INVALID, "%s", EXTERNAL_SSTPC_CONFIG " must contain exactly one line");
    }
    fclose(f);
    for (size_t i = 0; i < len; ++i) {
        if ((unsigned char)path[i] < 0x20 || path[i] == 0x7f) {
            die(EXIT_INVALID, "%s", "path in " EXTERNAL_SSTPC_CONFIG " contains control characters");
        }
    }
    return path;
}

static const struct pppd_option *find_option(const char *name)
{
    size_t i;
    for (i = 0; i < sizeof(allowed_options) / sizeof(allowed_options[0]); ++i) {
        if (strcmp(allowed_options[i].name, name) == 0) {
            return &allowed_options[i];
        }
    }
    return NULL;
}

static void read_password(char *buf, size_t size)
{
    size_t len;

    if (fgets(buf, (int)size, stdin) == NULL) {
        die(EXIT_INVALID, "%s", "no password given on stdin");
    }
    len = strlen(buf);
    if (len > 0 && buf[len - 1] == '\n') {
        buf[--len] = '\0';
    }
    if (len > MAX_PASSWORD) {
        die(EXIT_INVALID, "password is too long (at most %s characters)", "200");
    }
    if (!is_safe_text(buf, MAX_PASSWORD)) {
        die(EXIT_INVALID, "%s",
            "password must not be empty or contain quotes (\"), backslashes or control characters");
    }
    if (freopen("/dev/null", "r", stdin) == NULL) {
        die(EXIT_PRIV, "%s", "cannot reopen stdin");
    }
}

static void become_root(void)
{
    gid_t root_group = 0;

    if (geteuid() != 0) {
        die(EXIT_PRIV, "%s", "not running as root; reinstall the helper from the iSstp app");
    }
    if (setgid(0) != 0 || setgroups(1, &root_group) != 0 || setuid(0) != 0) {
        die(EXIT_PRIV, "cannot switch to root: %s", strerror(errno));
    }
    umask(022);
}

static char *const clean_env[] = {
    "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
    NULL
};

static int cmd_start(int argc, char *argv[], int check_only)
{
    static char sstpc[PATH_MAX];
    static char password[1024];
    char *args[16 + MAX_PPPD_ARGS + 1];
    int n = 0;
    int i;

    if (argc < 6) {
        die(EXIT_USAGE, "%s", "usage: helper start <bundled|external> <0|1> <user> <server> [pppd-option ...]");
    }

    const char *which = argv[2];
    const char *sstpc_arg;
    const char *cert_warn = argv[3];
    const char *user = argv[4];
    const char *server = argv[5];

    if (strcmp(which, "bundled") == 0) {
        sstpc_arg = BUNDLED_SSTPC;
    } else if (strcmp(which, "external") == 0) {
        sstpc_arg = external_sstpc();
    } else {
        die(EXIT_USAGE, "%s", "sstpc must be 'bundled' or 'external'");
    }
    if (!trusted_executable(sstpc_arg, sstpc)) {
        die(EXIT_INVALID,
            "refusing to run %s: it must be an executable owned by root in directories only root can write to",
            sstpc_arg);
    }
    if (strcmp(cert_warn, "0") != 0 && strcmp(cert_warn, "1") != 0) {
        die(EXIT_USAGE, "%s", "cert-warn must be 0 or 1");
    }
    if (!is_safe_text(user, 255)) {
        die(EXIT_INVALID, "%s",
            "user name must not be empty or contain quotes (\"), backslashes or control characters");
    }
    if (!is_server(server)) {
        die(EXIT_INVALID, "invalid server name: %s", server);
    }

    args[n++] = sstpc;
    args[n++] = "--ca-cert";
    args[n++] = CA_BUNDLE;
    if (strcmp(cert_warn, "1") == 0) {
        args[n++] = "--cert-warn";
    }
    args[n++] = "--user";
    args[n++] = (char *)user;
    args[n++] = "--password";
    int password_index = n;
    args[n++] = password;
    args[n++] = (char *)server;

    if (argc - 6 > MAX_PPPD_ARGS) {
        die(EXIT_INVALID, "too many pppd options (at most %s words)", "12");
    }
    for (i = 6; i < argc; ++i) {
        const struct pppd_option *opt = find_option(argv[i]);
        if (opt == NULL) {
            die(EXIT_INVALID, "pppd option not allowed: %s", argv[i]);
        }
        args[n++] = argv[i];
        if (opt->arg != ARG_NONE) {
            if (++i >= argc) {
                die(EXIT_INVALID, "pppd option needs a value: %s", opt->name);
            }
            if ((opt->arg == ARG_UINT && !is_uint(argv[i])) ||
                (opt->arg == ARG_WORD && !is_word(argv[i]))) {
                die(EXIT_INVALID, "invalid value for pppd option: %s", argv[i]);
            }
            args[n++] = argv[i];
        }
    }
    args[n] = NULL;

    read_password(password, sizeof(password));

    if (check_only) {
        for (i = 0; i < n; ++i) {
            printf("%s%s", i ? " " : "", i == password_index ? "********" : args[i]);
        }
        putchar('\n');
        return 0;
    }

    become_root();
    fflush(stdout);
    execve(sstpc, args, clean_env);
    die(EXIT_PRIV, "cannot execute sstpc: %s", strerror(errno));
    return EXIT_PRIV;
}

static int cmd_stop(void)
{
    char *args[] = { "killall", "-TERM", "sstpc", NULL };

    become_root();
    execve("/usr/bin/killall", args, clean_env);
    die(EXIT_PRIV, "cannot execute killall: %s", strerror(errno));
    return EXIT_PRIV;
}

int main(int argc, char *argv[])
{
    if (argc < 2) {
        die(EXIT_USAGE, "%s", "usage: helper start|check|stop|version ...");
    }
    if (strcmp(argv[1], "start") == 0) {
        return cmd_start(argc, argv, 0);
    }
    if (strcmp(argv[1], "check") == 0) {
        return cmd_start(argc, argv, 1);
    }
    if (strcmp(argv[1], "stop") == 0) {
        return cmd_stop();
    }
    if (strcmp(argv[1], "version") == 0) {
        printf("%s\n", HELPER_VERSION);
        return 0;
    }
    die(EXIT_USAGE, "unknown command: %s", argv[1]);
    return EXIT_USAGE;
}
