#!/bin/bash
# Compiles iSstp/Account.swift with tests/account/main.swift and runs the tests.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
swiftc -o "$TMP/account-test" "$ROOT/iSstp/Account.swift" "$ROOT/tests/account/main.swift"
"$TMP/account-test"
