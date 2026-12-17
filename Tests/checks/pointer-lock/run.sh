#!/bin/bash
# Pointer lock's rules (iOSClient/PointerLockPolicy.swift; docs/ccr-ipad-mac-parity-plan.md, P2) with the on-screen
# trackpad's cursor (PadCursor, PointerPresence.swift): when the iPad asks for the lock, a GCMouse move and scroll as
# frame fractions, the cursor's accumulation and clamp, and the buttons' downs, ups and drags.
#   Tests/checks/pointer-lock/run.sh
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O iOSClient/PointerLockPolicy.swift iOSClient/PointerPresence.swift "$here/main.swift" -o "$out/check"
"$out/check"
