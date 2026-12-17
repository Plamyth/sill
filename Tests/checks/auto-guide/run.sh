#!/bin/bash
# AutoGuide (iOSClient/AutoGuide.swift, build 115): an iPad shows no explanation by itself, through each policy that
# decides one (the tour, full screen's hint, the link line's advice); an iPhone's as they were.
#   Tests/checks/auto-guide/run.sh
#   Tests/checks/auto-guide/run.sh --mutants   one-line mutants; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = --mutants ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/AutoGuide.swift iOSClient/TourPolicy.swift iOSClient/PhonePortraitLayout.swift iOSClient/DuoPosture.swift \
    iOSClient/FullScreenPolicy.swift iOSClient/AppIconChoice.swift iOSClient/AwayCopy.swift Sources/StreamProtocol/HostSettings.swift \
    "$here/main.swift" -o "$out/check"
"$out/check"
