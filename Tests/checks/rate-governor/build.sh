#!/bin/bash
# usage: build.sh ROOT OUT [RateGovernor.swift override]
# Compiles Sources/SillHost/RateGovernor.swift (Foundation only) with this check's main.swift.
ROOT=$1; OUT=$2; T=$(mktemp -d)
cp "${3:-$ROOT/Sources/SillHost/RateGovernor.swift}" "$T/RateGovernor.swift"
cp "$(dirname "$0")/main.swift" "$T/main.swift"
swiftc -O "$T"/*.swift -o "$OUT" 2>&1 | grep -E "error" ; rm -rf "$T"
