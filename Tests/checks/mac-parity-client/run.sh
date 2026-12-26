#!/bin/bash
# What the iPad does with the Mac's parity parts (iOSClient/MacParityClient.swift, StreamProtocol/MacParity.swift;
# docs/ccr-ipad-mac-parity-plan.md H6, H7): a finger on a title bar by the host's window frames, the keyboard following the
# Mac's text focus by its edges, the screenshot requests and their answers, and the wire's own words (frames, kind 51 to 53),
# each with the old host (no `macParity`) falling back.
#   Tests/checks/mac-parity-client/run.sh             compile and run the check
#   Tests/checks/mac-parity-client/run.sh --mutants   one-line mutants of the two files; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O Sources/StreamProtocol/*.swift iOSClient/MacParityClient.swift "$here/main.swift" -o "$out/check"
"$out/check"
