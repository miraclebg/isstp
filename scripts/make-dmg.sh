#!/bin/bash
#
# Packages iSstp.app into a compressed, drag-to-install DMG.
#
# Usage: scripts/make-dmg.sh <path/to/iSstp.app> <output.dmg>
#
# Writes <output.dmg> and <output.dmg>.sha256 (shasum format, basename only).

set -euo pipefail

if [ $# -ne 2 ]; then
    echo "usage: $0 <path/to/iSstp.app> <output.dmg>" >&2
    exit 2
fi

app=$1
out=$2

[ -d "$app/Contents/MacOS" ] || { echo "error: $app is not an app bundle" >&2; exit 1; }

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
volname="iSstp $version"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

# ditto keeps permissions, symlinks and the code signature intact.
ditto "$app" "$stage/iSstp.app"
ln -s /Applications "$stage/Applications"

mkdir -p "$(dirname "$out")"
rm -f "$out" "$out.sha256"
hdiutil create -quiet -volname "$volname" -srcfolder "$stage" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$out"
hdiutil verify -quiet "$out"

(cd "$(dirname "$out")" && shasum -a 256 "$(basename "$out")" > "$(basename "$out").sha256")

echo "Wrote $out ($(du -h "$out" | cut -f1), $volname)"
cat "$out.sha256"
