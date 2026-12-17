#!/bin/bash
# The shortcuts iPadOS keeps for itself, asked for for the Mac (iOSClient/SystemShortcuts.swift, build 112): which
# chords, each a key down and up at once (nothing left held), and one press heard by UIKit and GameController going once.
#   Tests/checks/system-shortcuts/run.sh
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O iOSClient/SystemShortcuts.swift "$here/main.swift" -o "$out/check"
"$out/check"
