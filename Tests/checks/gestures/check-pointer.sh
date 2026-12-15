#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="${1:?StreamProtocol build path}"
sed -n '/^struct PointerStroke {$/,/^}$/p' iOSClient/TrackpadView.swift | { printf 'import Foundation\nimport StreamProtocol\n'; cat; } > "$out/PointerStroke.swift"
xcrun swiftc -parse-as-library -I "$out/debug" "$out/debug/StreamProtocol.o" "$out/PointerStroke.swift" Tests/checks/gestures/PointerStrokeCheck.swift -o "$out/pointer"
"$out/pointer"
