# Changelog

Each `## [x.y.z]` section becomes the description of the matching GitHub release
(tag `vx.y.z`). Add a section here before tagging a release.

## [2.0.0] - 2026-11-29

- Builds again with current Xcode; requires macOS 12 or later.
- sstp-client 1.0.20 with OpenSSL 3.5 (was 1.0.15 with OpenSSL 1.1), built reproducibly from
  pinned sources as a universal binary (Apple Silicon and Intel).
- Security: the setuid helper accepted arbitrary shell commands (any local user could get root)
  and overflowed a fixed buffer. It now validates all input, never uses a shell, only runs the
  bundled or an administrator-approved `sstpc`, and only allows safe pppd options. It is
  installed outside the app bundle, in `/Library/PrivilegedHelperTools/iSstp`.
- Only administrators can connect (the helper is `root:admin` 4750).
- Passwords move from user defaults (plain text) to the Keychain on first launch.
- Server certificates are verified against the macOS root store; new connections verify by default.
- Creates `/etc/ppp/options` when missing, so pppd starts on a clean system.
- Better status: detects any `ppp*` interface and shows helper and sstpc errors.
- Ships as a DMG (drag iSSTP into Applications), with a SHA-256 checksum.

## [1.4.0] - 2021-08-27

- Apple Silicon (M1) support.

## [1.3.0] - 2016-10-04

- macOS Sierra support.

## [1.1.0] - 2015-08-15

- Custom sstpc options.

## [1.0.0] - 2015-08-12

- Fixed: add refuse-eap support.
