#!/bin/bash
# WorkScreenGrace (Sources/SillHost/WorkScreenGrace.swift): the work screen stands before any iPad connects and rests
# after the last one leaves (the Mac's own screen is back), an iPad that asks the same size takes the same display, another size or no work
# screen gets the displays back and a new display, and a standing one the system took away is made again a few times.
#   Tests/checks/work-screen-grace/run.sh             compile and run the check
#   Tests/checks/work-screen-grace/run.sh --mutants   one-line mutants of WorkScreenGrace.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O -package-name sill Sources/SillHost/WorkScreenGrace.swift "$here/main.swift" -o "$out/check"
"$out/check"
