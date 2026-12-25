#!/bin/bash
# SharedLook: one look at the windows at a time, and every caller gets one begun after it asked.
set -euo pipefail
cd "$(dirname "$0")/../../.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
xcrun swiftc -swift-version 5 Sources/SillHost/SharedLook.swift Tests/checks/shared-look/main.swift -o "$T/checks"
perl -e 'alarm 30; exec @ARGV' "$T/checks"
