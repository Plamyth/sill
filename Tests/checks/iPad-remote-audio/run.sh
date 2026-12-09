#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# run.sh [ROOT [OUT]] [--mutants]: parent 소스는 읽기 전용으로 컴파일한다.
mutants=false
if [[ "${1:-}" == "--mutants" ]]; then mutants=true; shift; fi
root="${1:-$(cd "$here/../../.." && pwd)}"
root="$(cd "$root" && pwd)"
out="${2:-$root/.build/checks/iPad-remote-audio}"
if [[ "${3:-}" == "--mutants" ]]; then mutants=true; fi
mkdir -p "$out"
out="$(cd "$out" && pwd)"
mkdir -p "$out/tmp" "$out/module-cache"
export TMPDIR="$out/tmp" CLANG_MODULE_CACHE_PATH="$out/module-cache" SWIFT_MODULECACHE_PATH="$out/module-cache" PYTHONDONTWRITEBYTECODE=1
cd "$root"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
python3 "$here/fixture.py" "$root" "$out"
python3 "$here/player-fixture.py" "$root" "$out"
xcrun swiftc -emit-library -emit-module -module-name StreamProtocol \
  Sources/StreamProtocol/*.swift -o "$out/libStreamProtocol.dylib" \
  -emit-module-path "$out/StreamProtocol.swiftmodule"
xcrun swiftc -parse-as-library -I "$out" -L "$out" -lStreamProtocol \
  -Xlinker -rpath -Xlinker "$out" \
  iOSClient/IPadMicrophoneCapture.swift iOSClient/IPadMicrophonePCM.swift \
  iOSClient/IPadAudioAdmission.swift iOSClient/IPadRemoteAudioController.swift "$out/ClientFixture.swift" "$out/PlaybackFixture.swift" "$here/main.swift" -o "$out/check"
"$out/check"
if "$mutants"; then python3 "$here/mutants.py" "$root" "$out"; fi
