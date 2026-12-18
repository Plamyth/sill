#!/bin/bash
# ThumbnailPace (Sources/SillHost/ThumbnailPace.swift) on its own: which windows one catalog pass
# screenshots for thumbnails, at most ThumbnailPace.perPass (2026-12-18: a burst of about 30 captures made
# tccd refuse Sill and macOS show its Screen Recording alert), at the rule's edges and in 20,000 random passes.
#   Tests/checks/thumbnail-pace/run.sh             compile and run the check
#   Tests/checks/thumbnail-pace/run.sh --mutants   one-line mutants of ThumbnailPace.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
rm -f "$out/check"
swiftc -O Sources/SillHost/ThumbnailPace.swift "$here/main.swift" -o "$out/check"
"$out/check"
