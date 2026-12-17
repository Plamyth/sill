#!/bin/bash
# The finger along the Mac's Dock on an iPad (iOSClient/DockScrub.swift, build 112): which landing is the Dock's, the
# hover at once, the moves while it slides, one click at the lift, none after it left the band far up.
#   Tests/checks/dock-scrub/run.sh
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/DockScrub.swift "$here/main.swift" -o "$out/check"
"$out/check"
