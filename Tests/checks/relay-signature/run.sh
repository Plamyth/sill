#!/bin/bash
# PinnedSignature (Sources/SillHost/PinnedSignature.swift): the audio relay accepts a CCR Sill that
# Scripts/make-ccr-host.sh signs with the pinned identity, and refuses one signed ad hoc or under another
# identifier. Build 473 (2026-12-18) was refused although its signature was right: the relay stopped, the
# iPad's first audio observe got no reply, and the host closed the iPad's connection 1-3 s after each connect.
#   Tests/checks/relay-signature/run.sh [APP...]   also checks each APP (read only; e.g. an installed build)
# Signs a throwaway bundle in .build/checks with CCR_SILL_SIGN_IDENTITY (default: the pinned identity),
# so it needs that identity in the login keychain. Launches nothing and installs nothing.
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
identity="${CCR_SILL_SIGN_IDENTITY:-Apple Development: TAEWAN KANG (X6V8DN2VJ3)}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -O -package-name sill Sources/SillHost/PinnedSignature.swift "$here/main.swift" -o "$out/check"
printf 'print("")\n' > "$out/empty.swift"
swiftc -O "$out/empty.swift" -o "$out/empty"
bundle() {   # bundle NAME IDENTIFIER SIGNATURE: a minimal app, signed as make-ccr-host.sh signs CCR Sill
    local app="$out/$1.app"
    rm -rf "$app"; mkdir -p "$app/Contents/MacOS"
    cp "$out/empty" "$app/Contents/MacOS/Sill"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>Sill</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
    codesign --force --options runtime --timestamp=none --sign "$3" "$app" 2>/dev/null
    echo "$app"
}
cases=(accept "$(bundle pinned com.ambrion.sillcanvas.mac "$identity")"
       refuse "$(bundle adhoc com.ambrion.sillcanvas.mac -)"
       refuse "$(bundle other com.example.other "$identity")")
for app in "$@"; do cases+=(accept "$app"); done
"$out/check" "${cases[@]}"
