#!/usr/bin/env python3
"""Check the real coordinator uses the tested lifecycle at each capture boundary.

Mutating one call site at a time must fail this check. The Swift harness in this
folder then runs the lifecycle itself with controlled capture continuations.
"""

import pathlib
import sys


def section(source: str, start: str, end: str) -> str:
    return source.split(start, 1)[1].split(end, 1)[0]


def wired(source: str) -> bool:
    try:
        stop = section(source, "private func stopRemoteAudioIfIdle()", "private func revokeRemoteAudio")
        revoke = section(source, "private func revokeRemoteAudio", "private func canEnableRemoteAudio")
        control = section(source, "private func controlRemoteAudio", "private func sendCatalog")
        off = section(control, "if !request.enabled {", "guard canEnableRemoteAudio")
    except IndexError:
        return False
    return all((
        "remoteAudioLifecycle.scheduleStop" in stop,
        "!remoteAudioLifecycle.isStopping" in stop,
        "await self.remoteAudioCapture.stop()" in stop,
        "remoteAudioLifecycle.waitUntilIdle()" in revoke,
        "remoteAudioLifecycle.waitToStart" in control,
        "remoteAudioLifecycle.acquireStart" in control,
        "remoteAudioLifecycle.settleStart(start)" in control,
        control.count("remoteAudioLifecycle.isStopping") == 2,
        "remoteAudioSubscribers.remove(id)" in off,
        "server.setRemoteAudio(false, for: connection)" in off,
        "stopRemoteAudioIfIdle()" in off,
        "remoteAudioStart = nil" not in control,
    ))


source = pathlib.Path(sys.argv[1]).read_text()
assert wired(source), "coordinator bypasses the tested capture lifecycle"
# wired()가 읽는 구간 안의 호출만 변형한다. 앞선 부가 함수의 동명 호출은 보존한다.
mutants = [
    ("private func stopRemoteAudioIfIdle()", "private func revokeRemoteAudio", "remoteAudioLifecycle.scheduleStop"),
    ("private func stopRemoteAudioIfIdle()", "private func revokeRemoteAudio", "await self.remoteAudioCapture.stop()"),
    ("private func revokeRemoteAudio", "private func canEnableRemoteAudio", "remoteAudioLifecycle.waitUntilIdle()"),
    ("private func controlRemoteAudio", "private func sendCatalog", "remoteAudioLifecycle.waitToStart"),
    ("private func controlRemoteAudio", "private func sendCatalog", "remoteAudioLifecycle.acquireStart"),
    ("private func controlRemoteAudio", "private func sendCatalog", "remoteAudioLifecycle.settleStart(start)"),
    ("private func controlRemoteAudio", "private func sendCatalog", "remoteAudioLifecycle.isStopping"),
]
for start, end, marker in mutants:
    begin = source.index(start)
    finish = source.index(end, begin)
    target = source[begin:finish]
    assert marker in target, marker
    mutated = source[:begin] + target.replace(marker, "bypassedLifecycle", 1) + source[finish:]
    assert not wired(mutated), marker
control_begin = source.index("private func controlRemoteAudio")
off_begin = source.index("if !request.enabled {", control_begin)
off_end = source.index("guard canEnableRemoteAudio", off_begin)
off = source[off_begin:off_end]
assert off.count("stopRemoteAudioIfIdle()") == 1, "OFF stop call missing or ambiguous"
mutated = source[:off_begin] + off.replace("stopRemoteAudioIfIdle()", "/* deleted OFF stop */", 1) + source[off_end:]
assert not wired(mutated), "OFF stop deletion survived"
print(f"remote audio coordinator wiring: {len(mutants) + 1} of {len(mutants) + 1} mutants caught")
