#!/bin/bash
#
# Tests for iSstp/helper.c input validation. Runs without root: the "check"
# command performs every validation step and prints the sstpc command line
# instead of executing it.
#
# Usage: tests/helper_test.sh

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# build_helper <output> <bundled-sstpc> <external-config>
build_helper() {
    clang -Wall -Wextra -Werror -o "$1" \
        -DBUNDLED_SSTPC="\"$2\"" -DEXTERNAL_SSTPC_CONFIG="\"$3\"" \
        "$ROOT/iSstp/helper.c" || exit 1
}

# /usr/bin/true is root-owned in root-owned directories: a trusted "sstpc".
SSTPC=/usr/bin/true
build_helper "$TMP/helper" "$SSTPC" "$TMP/no-such-config"
pass=0
fail=0

# expect <exit-code> <password> <description> -- <args...>
expect() {
    local want=$1 password=$2 desc=$3
    shift 4
    local out code
    out=$(printf '%s\n' "$password" | "$TMP/helper" "$@" 2>&1)
    code=$?
    if [ "$code" -eq "$want" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL: $desc (exit $code, want $want)"
        echo "      $out"
    fi
}

# expect_output <expected-stdout> <password> <description> -- <args...>
expect_output() {
    local want=$1 password=$2 desc=$3
    shift 4
    local out
    out=$(printf '%s\n' "$password" | "$TMP/helper" "$@" 2>/dev/null)
    if [ "$out" = "$want" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL: $desc"
        echo "      got:  $out"
        echo "      want: $want"
    fi
}

DEFAULT_OPTS=(usepeerdns require-mschap-v2 refuse-eap noauth noipdefault defaultroute)

expect 0 secret "default options are accepted" -- check bundled 0 alice vpn.example.com "${DEFAULT_OPTS[@]}"
expect 0 secret "options with numeric values" -- check bundled 1 alice vpn.example.com:443 mtu 1400 lcp-echo-interval 30
expect 0 secret "IPv6 literal server" -- check bundled 0 alice '[2001:db8::1]:443'
expect 0 'p@ss w0rd!$`;|&' "shell metacharacters in password are fine (no shell)" -- check bundled 0 alice vpn.example.com
expect 0 secret "version" -- version

expect_output "$SSTPC --ca-cert /etc/ssl/cert.pem --user alice --password ******** vpn.example.com usepeerdns mtu 1400" \
    secret "builds the sstpc command line and masks the password" -- check bundled 0 alice vpn.example.com usepeerdns mtu 1400
expect_output "$SSTPC --ca-cert /etc/ssl/cert.pem --cert-warn --user alice --password ******** vpn.example.com" \
    secret "cert-warn flag" -- check bundled 1 alice vpn.example.com

# pppd options that execute code or touch files
for opt in plugin connect disconnect init welcome pty ip-up-script ip-down-script \
           auth-up-script file call record logfile sync lock; do
    expect 65 secret "pppd option '$opt' is rejected" -- check bundled 0 alice vpn.example.com $opt /tmp/x
done
expect 65 secret "unknown option is rejected" -- check bundled 0 alice vpn.example.com 'usepeerdns;id'
expect 65 secret "numeric option with a non-numeric value" -- check bundled 0 alice vpn.example.com mtu 'plugin'
expect 65 secret "numeric option missing its value" -- check bundled 0 alice vpn.example.com mtu
expect 65 secret "word option with path value" -- check bundled 0 alice vpn.example.com ipparam /etc/passwd

# the caller can't name the program; only bundled/external
expect 64 secret "an explicit path is refused" -- check /usr/bin/true 0 alice vpn.example.com
expect 64 secret "an explicit shell is refused" -- check /bin/sh 0 alice vpn.example.com

# untrusted bundled binaries (a broken install)
cp /usr/bin/true "$TMP/fake-sstpc"
ln -s /usr/bin/true "$TMP/link-to-true"
for target in "$TMP/fake-sstpc" usr/bin/true /nonexistent/sstpc /etc/hosts; do
    build_helper "$TMP/helper-bad" "$target" "$TMP/no-such-config"
    out=$(printf 'secret\n' | "$TMP/helper-bad" check bundled 0 alice vpn.example.com 2>&1); code=$?
    if [ $code -eq 65 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: untrusted sstpc $target accepted ($code)"; fi
done
build_helper "$TMP/helper-link" "$TMP/link-to-true" "$TMP/no-such-config"
out=$(printf 'secret\n' | "$TMP/helper-link" check bundled 0 alice vpn.example.com 2>&1); code=$?
if [ $code -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: symlink to trusted sstpc refused ($code): $out"; fi

# external sstpc must come from a root-owned config file
expect 65 secret "external without a config is refused" -- check external 0 alice vpn.example.com
echo /usr/bin/true > "$TMP/user-config"
build_helper "$TMP/helper-userconf" "$SSTPC" "$TMP/user-config"
out=$(printf 'secret\n' | "$TMP/helper-userconf" check external 0 alice vpn.example.com 2>&1); code=$?
if [ $code -eq 65 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: user-owned external config accepted ($code)"; fi

# injection into the pppd options file written by sstpc
expect 65 'abc"
plugin /tmp/evil.so' "password with quote and newline is rejected" -- check bundled 0 alice vpn.example.com
expect 65 'abc"def' "password with a quote is rejected" -- check bundled 0 alice vpn.example.com
expect 65 'abc\def' "password with a backslash is rejected" -- check bundled 0 alice vpn.example.com
expect 65 '' "empty password is rejected" -- check bundled 0 alice vpn.example.com
expect 65 secret "user with a quote is rejected" -- check bundled 0 'al"ice' vpn.example.com
expect 65 secret "server starting with a dash is rejected" -- check bundled 0 alice --proxy=evil
expect 65 secret "server with a space is rejected" -- check bundled 0 alice 'vpn.example.com plugin'
expect 64 secret "cert-warn must be 0 or 1" -- check bundled yes alice vpn.example.com
expect 64 secret "missing arguments" -- check bundled 0 alice
expect 64 secret "unknown command" -- frobnicate

# limits that protect fixed-size buffers inside sstpc 1.0.20
expect 0 secret "12 pppd words are accepted" -- check bundled 0 alice vpn.example.com \
    usepeerdns require-mschap-v2 refuse-eap noauth noipdefault defaultroute mtu 1400 mru 1400 debug novj
expect 65 secret "13 pppd words are rejected (sstpc args[20] overflow)" -- check bundled 0 alice vpn.example.com \
    usepeerdns require-mschap-v2 refuse-eap noauth noipdefault defaultroute mtu 1400 mru 1400 debug novj noccp
expect 0 "$(printf 'a%.0s' {1..200})" "200-character password is accepted" -- check bundled 0 alice vpn.example.com
expect 65 "$(printf 'a%.0s' {1..201})" "201-character password is rejected (sstpc buff[255])" -- check bundled 0 alice vpn.example.com
expect 65 "$(printf 'a%.0s' {1..2000})" "very long password is rejected" -- check bundled 0 alice vpn.example.com

# no password on stdin at all
out=$("$TMP/helper" check bundled 0 alice vpn.example.com < /dev/null 2>&1); code=$?
if [ $code -eq 65 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: missing password (exit $code)"; fi

# start/stop refuse to run when the helper is not setuid root
expect 77 secret "start without setuid root" -- start bundled 0 alice vpn.example.com
expect 77 secret "stop without setuid root" -- stop

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
