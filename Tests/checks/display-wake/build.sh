#!/bin/bash
# usage: build.sh WT OUT [DisplayWake.swift override]
# Link the complete wire module so the fixture follows its real dependencies.
# The check does not build or run the host application.
set -euo pipefail
SELF="$(cd "$(dirname "$0")" && pwd)"
WT="$1"; OUT="$2"
T="$(mktemp -d)"
trap 'rm -f "$T/StreamProtocol.o" "$T/StreamProtocol.swiftmodule" "$T/StreamProtocol.swiftdoc" "$T/StreamProtocol.swiftsourceinfo" "$T/StreamProtocol.abi.json"; rmdir "$T" 2>/dev/null || true' EXIT
swiftc -parse-as-library -emit-module -emit-object -whole-module-optimization -module-name StreamProtocol \
    "$WT"/Sources/StreamProtocol/*.swift \
    -emit-module-path "$T/StreamProtocol.swiftmodule" -o "$T/StreamProtocol.o"
swiftc -O -I "$T" "${3:-$WT/Sources/SillHost/DisplayWake.swift}" "$SELF/main.swift" \
    "$T/StreamProtocol.o" -o "$OUT"
