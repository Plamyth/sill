#!/bin/bash
# EarlyCapture: a capture started before it is needed is used once, by a stream of its shape, or stopped.
set -euo pipefail
cd "$(dirname "$0")/../../.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
xcrun swiftc -swift-version 5 Sources/SillHost/EarlyCapture.swift Tests/checks/early-capture/main.swift -o "$T/checks"
perl -e 'alarm 30; exec @ARGV' "$T/checks"
