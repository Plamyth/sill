#!/bin/bash
# ReturnLivenessPolicy (iOSClient/PictureInPicturePolicy.swift) on its own: how long a connection may stay
# silent right after Sill comes back, so a session iOS suspended is called lost within about 2 s of the
# return instead of 6 s, and the reconnect dials at once.
#   Tests/checks/pip-return/run.sh             compile and run the check
#   Tests/checks/pip-return/run.sh --mutants   one-line mutants of PictureInPicturePolicy.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/PictureInPicturePolicy.swift "$here/main.swift" -o "$out/check"
"$out/check"
