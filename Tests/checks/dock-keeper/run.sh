#!/bin/bash
# DockKeeper (Sources/SillHost/DockKeeper.swift, H1): the Mac's Dock stays shown while a device is connected and
# comes back as the user had it; the original is recorded before the change and cleared after the restore, so a
# crash or a restart restores; every call converges and a repeat changes nothing.
#   Tests/checks/dock-keeper/run.sh             compile and run the check
#   Tests/checks/dock-keeper/run.sh --mutants   one-line mutants of DockKeeper.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O -package-name sill Sources/SillHost/DockKeeper.swift "$here/main.swift" -o "$out/check"
"$out/check"
