#!/bin/bash
# CatalogGlance (Sources/SillHost/CatalogGlance.swift) on its own: whether a poll of the catalog asks ScreenCaptureKit for
# the windows, or its last look still holds.
#   Tests/checks/catalog-glance/run.sh             compile and run the check
#   Tests/checks/catalog-glance/run.sh --mutants   one-line mutants of CatalogGlance.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
rm -f "$out/check"
swiftc -O Sources/SillHost/CatalogGlance.swift "$here/main.swift" -o "$out/check"
"$out/check"
