#!/bin/bash
# RateGovernor (H8, 2026-12-17): the encoder bitrate under the user's quality, per device
# link: cut when it cannot carry, climbed back step by step, never above the cap.
#   Tests/checks/rate-governor/run.sh             compile and run the check
#   Tests/checks/rate-governor/run.sh --mutants   one-line mutants of RateGovernor.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
