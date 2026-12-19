#!/bin/bash
# Window presets (Sources/StreamProtocol/WindowPresets.swift, kind 54, MacParity.windowPresets): each preset's cells on a
# display's visible frame, the windows a preset takes and in what order, and the message's number, limits and name.
#   Tests/checks/window-presets/run.sh             compile and run the check
#   Tests/checks/window-presets/run.sh --mutants   one-line mutants of WindowPresets.swift, MacParity.swift and StreamMessage.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
swiftc -O -package-name sill Sources/StreamProtocol/*.swift "$here/main.swift" -o "$out/check"
"$out/check"
