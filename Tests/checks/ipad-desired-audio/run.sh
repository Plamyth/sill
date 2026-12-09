#!/bin/sh
set -eu
here="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
root="$(CDPATH= cd -- "$here/../../.." && pwd)"
# run.sh [OUT [ROOT]]: 기존 명시 OUT과 무인자 run-all을 함께 지원한다.
root="${2:-$root}"
root="$(CDPATH= cd -- "$root" && pwd)"
out="${1:-$root/.build/checks/ipad-desired-audio}"
mkdir -p "$out"
out="$(CDPATH= cd -- "$out" && pwd)"
mkdir -p "$out/tmp" "$out/module-cache"
export TMPDIR="$out/tmp" CLANG_MODULE_CACHE_PATH="$out/module-cache" SWIFT_MODULECACHE_PATH="$out/module-cache"
cd "$root"
swiftc -emit-library -emit-module -module-name StreamProtocol \
    Sources/StreamProtocol/*.swift \
    -o "$out/libStreamProtocol.dylib" -emit-module-path "$out/StreamProtocol.swiftmodule"
swiftc -I "$out" -L "$out" -lStreamProtocol -Xlinker -rpath -Xlinker "$out" \
    iOSClient/IPadDesiredAudio.swift iOSClient/IPadAudioForwarding.swift iOSClient/IPadMicrophonePolicy.swift \
    iOSClient/IPadRemoteAudioController.swift "$here/main.swift" -o "$out/desired-audio-check"
"$out/desired-audio-check"
