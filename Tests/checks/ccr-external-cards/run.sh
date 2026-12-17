#!/bin/bash
# Claude and Cursor cards on the iPad's Control Room grid (CCR PR #377; iOSClient/CanvasBridge/ControlRoomProjection.swift):
# a read-only external card decodes, shows its reason instead of "stale", opens, keeps its provider, and is never filtered
# out of a project, no-project or sub-agent workspace; a projection from before the fields decodes as before.
#   Tests/checks/ccr-external-cards/run.sh             compile and run the check
#   Tests/checks/ccr-external-cards/run.sh --mutants   one-line mutants of ControlRoomProjection.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py"; exit; fi
# VoiceSession lives in CanvasModel.swift with the whole canvas; only that struct is taken.
python3 - "$out/VoiceSession.swift" <<'PY'
import sys
t = open("iOSClient/CanvasBridge/CanvasModel.swift").read()
open(sys.argv[1], "w").write("import Foundation\n" + t[t.index("struct VoiceSession:"):t.index("\nstruct VoiceProjection:")])
PY
swiftc -O "$out/VoiceSession.swift" iOSClient/CanvasBridge/ControlRoomProjection.swift "$here/main.swift" -o "$out/check"
"$out/check"
