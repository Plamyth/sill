#!/bin/bash
# ThumbnailPace (Sources/SillHost/ThumbnailPace.swift) on its own: which window one catalog pass
# screenshots for its thumbnail (every capture has macOS check Sill's Screen Recording, and some are refused with an
# alert), at the rule's edges and over an hour of passes.
#   Tests/checks/thumbnail-pace/run.sh             compile and run the check
#   Tests/checks/thumbnail-pace/run.sh --mutants   one-line mutants of ThumbnailPace.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
rm -f "$out/check"
swiftc -O Sources/SillHost/ThumbnailPace.swift "$here/main.swift" -o "$out/check"
"$out/check"
