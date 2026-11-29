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

if [ "${1:-install}" = "uninstall" ]; then
    rm -rf "$DEST"
    echo "Removed $DEST"
    exit 0
fi

install -d -o root -g wheel -m 0755 "$DEST"
install -o root -g wheel -m 0755 "$SRC/sstpc" "$DEST/sstpc"
install -o root -g wheel -m 4755 "$SRC/helper" "$DEST/helper"

# pppd refuses to start when its global options file is missing.
if [ ! -e /etc/ppp/options ]; then
    install -d -o root -g wheel -m 0755 /etc/ppp
    install -o root -g wheel -m 0644 /dev/null /etc/ppp/options
fi

echo "Installed iSstp helper in $DEST"
