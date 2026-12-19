#!/bin/bash
# Pointer lock's rules (iOSClient/PointerLockPolicy.swift; docs/ccr-ipad-mac-parity-plan.md, P2) with the on-screen
# trackpad's cursor (PadCursor, PointerPresence.swift): when the iPad asks for the lock, a GCMouse move and scroll as
# frame fractions, the cursor's accumulation and clamp, and the buttons' downs, ups and drags.
# The locked pointer's acceleration (build 114): the gain curve, the slider's factor, a move's speed.
#   Tests/checks/pointer-lock/run.sh             compile and run the check
#   Tests/checks/pointer-lock/run.sh --mutants   one-line mutants of PointerLockPolicy.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/PointerLockPolicy.swift iOSClient/PointerPresence.swift "$here/main.swift" -o "$out/check"
"$out/check"
