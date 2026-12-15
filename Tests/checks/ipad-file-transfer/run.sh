#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch="$1"
mkdir -p "$scratch"
build="$(mktemp -d "$scratch/transfer.XXXXXXXX")"
xcrun swiftc -swift-version 5 -package-name sill -emit-library -emit-module -module-name StreamProtocol \
    -emit-module-path "$build/StreamProtocol.swiftmodule" Sources/StreamProtocol/*.swift -o "$build/libStreamProtocol.dylib"
cat Tests/checks/ipad-file-transfer/main.swift > "$build/main.swift"
{
    echo 'extension StreamClient {'
    sed -n '/^    func saveToPhotos(serial:/,/^    \/\/ MARK: Sending/p' iOSClient/StreamClient+Files.swift
    sed -n '/^    private var macWord:/,/^    \/\/\/ Each window list/{ /^    \/\/\/ Each window list/!p; }' iOSClient/StreamClient+Files.swift
    sed -n '/^    \/\/ MARK: Sending/,/^    \/\/\/ While a transfer runs/{ /^    \/\/\/ While a transfer runs/!p; }' iOSClient/StreamClient+Files.swift
    sed -n '/^    func filesSessionEnded()/,/^    }/p' iOSClient/StreamClient+Files.swift
    echo '}'
    echo 'extension FilePickers {'
    sed -n '/^    static func send(_ results:/,/^    }/p' iOSClient/FilePickers.swift
    echo '}'
} >> "$build/main.swift"
xcrun swiftc -swift-version 5 -package-name sill -I "$build" -L "$build" -lStreamProtocol \
    -Xlinker -rpath -Xlinker "$build" iOSClient/{DeviceFiles,FilesCopy+Device,SillDocuments,SessionLink}.swift \
    "$build/main.swift" -o "$build/check"
"$build/check" "$build"
