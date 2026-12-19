#!/bin/bash
# PictureFit's filling picture (iOSClient/PictureFit.swift), the iPad's main scene on a real monitor (Noah, 2026-12-17):
# the picture fills the pane and its overflow is cropped; the pan follows the Mac's pointer so the far edges stay
# reachable. The rect for several shapes, a touch's round trip through it, both ends of the Mac's screen reaching the
# pane's edges, the pan resting inside the band and when the shapes match, and 20,000 random pointer walks.
#   Tests/checks/picture-fill/run.sh
#   Tests/checks/picture-fill/run.sh --mutants   EdgeFit's mutants (build 115); each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = --mutants ]; then run_mutants python3 "$here/mutants.py"; exit; fi
swiftc -O iOSClient/PictureFit.swift iOSClient/DockScrub.swift "$here/main.swift" -o "$out/check"
"$out/check"
