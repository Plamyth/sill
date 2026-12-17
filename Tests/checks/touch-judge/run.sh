#!/bin/bash
# The iPad's macOS 27 touch rules (iOSClient/TouchHold.swift, build 113, docs/macos27-touch-reference.md): TN3212's
# tap, scroll and hold by travel and time; the held finger's right click at the lift and its drag, with the drop's last
# move; the coast's decay; two taps snapped into a double click; the smart zoom's toggle; an iPad's pinch, always the Mac's (app
# zoom, or Accessibility Zoom with Sill's magnifier on); the edge swipes in; and the reference table itself, every possible and approximate row named by what does it.
#   Tests/checks/touch-judge/run.sh             compile and run the check
#   Tests/checks/touch-judge/run.sh --mutants   one-line mutants of TouchHold.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/TouchHold.swift iOSClient/TrackpadGestures.swift iOSClient/PinchRouting.swift iOSClient/SystemShortcuts.swift iOSClient/DockScrub.swift "$here/main.swift" -o "$out/check"
"$out/check"
python3 "$here/reference.py" "$root"
