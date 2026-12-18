#!/bin/bash
# WorkScreen (Sources/SillHost/WorkScreen.swift): the iPad's own-size virtual display becomes the Mac's main display with
# the built-in panel mirroring it and the user's other monitors kept around it; the arrangement is recorded before any display
# moves and cleared after it is put back, so a crash or a restart restores; every call converges and a repeat changes nothing.
#   Tests/checks/work-screen/run.sh             compile and run the check
#   Tests/checks/work-screen/run.sh --mutants   one-line mutants of WorkScreen.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O -package-name sill Sources/SillHost/WorkScreen.swift "$here/main.swift" -o "$out/check"
"$out/check"
