#!/bin/bash
# The iPad's bar card of the first-run tour (iOSClient/TourPolicy.swift): no strip of windows, so no target and no
# words for it, and the way to Sill's menu (⌃⌥⌘S, the left edge) in its place; the iPhone's card as it was.
# (The older `tour` check no longer compiles against the 0.7 tour's TourPolicy; this one covers what the iPad changed.)
#   Tests/checks/tour-ipad/run.sh
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O iOSClient/AutoGuide.swift iOSClient/TourPolicy.swift iOSClient/PhonePortraitLayout.swift iOSClient/DuoPosture.swift iOSClient/FullScreenPolicy.swift iOSClient/AppIconChoice.swift "$here/main.swift" -o "$out/check"
"$out/check"
