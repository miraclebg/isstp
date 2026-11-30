#!/bin/bash
#
# Prints the CHANGELOG.md section for one version (without its heading).
# Fails if the section is missing or empty, so a release can't go out
# without notes.
#
# Usage: scripts/changelog.sh <x.y.z> [CHANGELOG.md]

set -euo pipefail

version=${1:?usage: $0 <x.y.z> [CHANGELOG.md]}
file=${2:-$(dirname "$0")/../CHANGELOG.md}

notes=$(awk -v v="$version" '
    /^## \[/ {
        if (found) exit
        found = index($0, "## [" v "]") == 1
        next
    }
    found { print }
' "$file" | sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}')

if [ -z "$notes" ]; then
    echo "error: no '## [$version]' section with content in $file" >&2
    exit 1
fi
printf '%s\n' "$notes"
