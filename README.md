# iSSTP

[![build](https://github.com/miraclebg/isstp/actions/workflows/build.yml/badge.svg)](https://github.com/miraclebg/isstp/actions/workflows/build.yml)

----

A menu bar GUI for [sstp-client](https://gitlab.com/sstp-project/sstp-client) on macOS: connect to
Microsoft SSTP VPN servers without installing anything else.

<img src="img/ui.png" width="771">

----

## Features

1. Super easy to use, lives in the menu bar.
2. Standalone: ships its own `sstpc` (sstp-client 1.0.20, OpenSSL 3.5 and libevent linked statically).
3. Flexible pppd options per connection.
4. Can use an external `sstpc` instead of the bundled one.
5. Universal binary: Apple Silicon and Intel, macOS 12 or later.
6. Passwords are stored in the macOS Keychain.

## Install and use

1. Build the app (see below) or download `iSstp.zip` from the latest CI run, then move
   `iSstp.app` to `/Applications`. The app is not notarized, so the first time
   right-click it and choose **Open**.
2. On first launch iSSTP asks for an administrator password to install its helper and `sstpc`
   into `/Library/PrivilegedHelperTools/iSstp`. It also creates `/etc/ppp/options` if it is missing
   (pppd won't start without it). The app asks again after an update that changes either binary.
3. Click the menu bar icon → **Open**, add a connection (display name, server, user, password),
   click **Save**, then **Connect**.

### Certificates

The server certificate is checked against the macOS root certificates (`/etc/ssl/cert.pem`).
For servers with self-signed or private-CA certificates (common with Windows RRAS and MikroTik),
open the connection's advanced options and enable **Skipping certificate checks**. Connections
created with iSSTP 1.x keep the setting they had, which was "skip" by default.

### pppd options

Advanced options take pppd options separated by spaces. The default is
`usepeerdns require-mschap-v2 refuse-eap noauth noipdefault defaultroute`.
pppd runs as root, so the helper only accepts options that can't run programs or read files:
authentication (`require-*`, `refuse-*`), compression and MPPE, `mtu`/`mru`, LCP/IPCP timers,
`defaultroute`, `usepeerdns`, `persist`, `debug` and similar. Anything else is rejected with an
error in the status line. The full list is in [`iSstp/helper.c`](iSstp/helper.c).

### External sstpc

The **Use external sstpc** option in the main window runs a different `sstpc` instead of the bundled
one. The helper runs it as root, so two safeguards apply:

- The path has to be approved by an administrator. On the first connect with a new path, iSSTP asks
  for an admin password and records the path in the root-owned
  `/Library/PrivilegedHelperTools/iSstp/external-sstpc`. The helper reads the path only from there,
  never from the app. Otherwise any user could make it run any program.
- The binary and every directory above it must be owned by root and not writable by anyone else.
  That rules out Homebrew's `/opt/homebrew/sbin/sstpc`.

Don't work around this by copying Homebrew's binary to a root-owned directory. It loads OpenSSL
and libevent from `/opt/homebrew`, which your user account can modify, and they would then run
as root. Use an external `sstpc` only if it's statically linked or all its libraries are
root-owned. The bundled build already is.

### Uninstall

```sh
sudo rm -rf /Library/PrivilegedHelperTools/iSstp
```

Then delete the app. Saved passwords are in Keychain Access under "iSstp:".

## Build

Requirements: Xcode 15 or later and `pkg-config` (`brew install pkgconf`).

```sh
# universal Release build
xcodebuild -project iSstp.xcodeproj -scheme iSstp -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build build
open build/Build/Products/Release
```

Or open `iSstp.xcodeproj` in Xcode and run the `iSstp` scheme.

The `sstp-client` target runs [`iSstp/sstp-client/build.sh`](iSstp/sstp-client/build.sh). It
downloads checksum-pinned sources of sstp-client, OpenSSL and libevent, cross-compiles them for
arm64 and x86_64, and writes a universal `iSstp/sstpc`. The first build takes about two minutes;
later builds reuse the result. `build.sh clean` removes it.

### Tests

```sh
tests/helper_test.sh    # input validation of the setuid helper
tests/account_test.sh   # account archiving and migration from 1.x
```

## How it works

- `iSstp.app` is a menu bar app (Swift/AppKit). Account settings are stored in user defaults and
  passwords in the Keychain.
- `helper` (C) is installed setuid root. The app runs `helper start` with the account's settings
  and sends the password on stdin. The helper checks every argument and then `execve`s `sstpc`
  with a clean environment. No shell is involved.
- Only members of the `admin` group can run the helper (`root:admin`, mode 4750). Starting a VPN
  changes routing and DNS, which macOS also reserves for administrators. Standard accounts can't
  connect. In 1.x any account could.
- sstpc 1.0.20 only accepts the password as a `--password` argument. sstpc overwrites it right
  after startup, but other local users can see it in the process list during that brief window.
- `sstpc` sets up the SSTP tunnel and starts the system `/usr/sbin/pppd`.

## Maintainers

- **Martin Kovachev** <miracle@nimasystems.com>: primary maintainer since v2.0
  ([miraclebg/isstp](https://github.com/miraclebg/isstp))
- Zheng Shao ([axot](https://github.com/axot)): original author, v1.0–v1.4. The upstream
  repository is archived; development continues here.

Report issues and send pull requests to [miraclebg/isstp](https://github.com/miraclebg/isstp).

## CHANGELOG

----

## v2.0 2026.11.29
- Builds again with current Xcode; requires macOS 12 or later.
- sstp-client 1.0.20 with OpenSSL 3.5 (was 1.0.15 with OpenSSL 1.1), built reproducibly from
  pinned sources as a universal binary.
- Security: the setuid helper accepted arbitrary shell commands (any local user could get root)
  and overflowed a fixed buffer. It now validates all input, never uses a shell, only runs a
  trusted `sstpc` and only allows safe pppd options. It is installed outside the app bundle.
- Passwords move from user defaults (plain text) to the Keychain on first launch.
- Server certificates are verified against the macOS root store; new connections verify by default.
- Only administrators can connect (the helper is `root:admin` 4750).
- Creates `/etc/ppp/options` when missing, so pppd starts on a clean system.
- Better status: detects any `ppp*` interface and shows helper and sstpc errors.
- GitHub Actions build with tests and a downloadable universal app.

## v1.4 2021.08.27
new: Add M1 silicon support.

## v1.3 2016.10.04
new: Add Sierra support

## v1.1 2015.08.15
new feature: custom sstpc option support

## v1.0 2015.08.12
fixed: add refuse-eap support
