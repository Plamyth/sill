#!/bin/bash
# WorkScreenGrace (Sources/SillHost/WorkScreenGrace.swift): when the last iPad leaves its work screen, the display and the
# arrangement stay for the grace, an iPad that comes back asking the same size takes it with no display change, and the
# grace's end puts the displays back only for the display it began with.
#   Tests/checks/work-screen-grace/run.sh             compile and run the check
#   Tests/checks/work-screen-grace/run.sh --mutants   one-line mutants of WorkScreenGrace.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O -package-name sill Sources/SillHost/WorkScreenGrace.swift "$here/main.swift" -o "$out/check"
"$out/check"
