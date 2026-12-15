#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch="${1:?Pass a build directory}"
swift build --target StreamProtocol --scratch-path "$scratch"
xcrun swiftc -I "$scratch/debug" "$scratch/debug/StreamProtocol.o" iOSClient/{RecordingPolicy,RecordingClock,RecordedSound,KeyframeRecovery,SillDocuments,TextComposition}.swift iOSClient/KeyChords.swift visionOSClient/VisionInputDebt.swift Tests/checks/ipad-070-compat/main.swift -o "$scratch/contract"
"$scratch/contract" "$scratch"
python3 Tests/checks/ipad-070-compat/check-relay.py
