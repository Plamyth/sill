#!/bin/bash
# The host's side of the iPad's Mac parity (H6, H7): where each window is on its display and in front of what
# (WindowFrames), the title bar a finger is on (WindowFrame.titleBar), which accessibility focus is a place to type and
# when a change is told (MacStateTracker), a screenshot's name, kind 53's framing, and an older host's window list.
#   Tests/checks/mac-parity-host/run.sh             compile and run the check
#   Tests/checks/mac-parity-host/run.sh --mutants   one-line mutants of MacParityHost.swift and MacParity.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
