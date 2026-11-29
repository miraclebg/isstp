#!/bin/sh
#
# install.sh - installs the iSstp privileged helper. Run as root by the app
# (via an administrator password prompt).
#
#   install.sh            install helper + bundled sstpc from this directory
#   install.sh uninstall  remove them again
#
# The helper is installed outside the app bundle, in a directory only root
# can write to, so that a user-writable copy of iSstp.app cannot be used to
# swap the binaries that run as root.

set -eu

DEST=/Library/PrivilegedHelperTools/iSstp
SRC=$(cd "$(dirname "$0")" && pwd)

if [ "$(id -u)" -ne 0 ]; then
    echo "install.sh must be run as root" >&2
    exit 1
fi

case "${1:-install}" in
    uninstall)
        rm -rf "$DEST"
        echo "Removed $DEST"
        exit 0
        ;;
    set-external)
        # Records the external sstpc an administrator approved. The helper
        # still checks at connect time that the binary is root-owned.
        path=${2:-}
        if [ -z "$path" ]; then
            rm -f "$DEST/external-sstpc"
            exit 0
        fi
        case "$path" in
            *[[:cntrl:]]*) echo "external sstpc path must not contain control characters" >&2; exit 1 ;;
            /*) ;;
            *) echo "external sstpc path must be absolute" >&2; exit 1 ;;
        esac
        install -d -o root -g wheel -m 0755 "$DEST"
        tmp=$(mktemp "$DEST/.external-sstpc.XXXXXX")
        printf '%s\n' "$path" > "$tmp"
        chown root:wheel "$tmp"
        chmod 0644 "$tmp"
        mv -f "$tmp" "$DEST/external-sstpc"
        exit 0
        ;;
    install) ;;
    *) echo "usage: install.sh [install|uninstall|set-external <path>]" >&2; exit 2 ;;
esac

install -d -o root -g wheel -m 0755 "$DEST"
install -o root -g wheel -m 0755 "$SRC/sstpc" "$DEST/sstpc"
# Only members of the admin group may run the helper: starting a VPN
# changes routing and DNS, which macOS also reserves for administrators.
install -o root -g admin -m 4750 "$SRC/helper" "$DEST/helper"

# pppd refuses to start when its global options file is missing.
if [ ! -e /etc/ppp/options ]; then
    install -d -o root -g wheel -m 0755 /etc/ppp
    install -o root -g wheel -m 0644 /dev/null /etc/ppp/options
fi

echo "Installed iSstp helper in $DEST"
