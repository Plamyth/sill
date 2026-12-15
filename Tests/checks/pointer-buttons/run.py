#!/usr/bin/env python3
"""Compile the real injector and the coordinator's input queue without starting a host."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent
OUT = Path(os.environ.get("SILL_CHECK_OUTPUT", str(ROOT / ".build/checks/pointer-buttons")))
BASE = "d669a813454603f76074491724ecb4339ad2185c"
baseline = sys.argv[1:] == ["--baseline"]
if sys.argv[1:] and not baseline:
    raise SystemExit("usage: run.py [--baseline]")
if OUT.resolve() == HERE or (OUT / "PointerChecks.swift").is_symlink():
    raise SystemExit("use a separate output directory for generated checks")
OUT.mkdir(parents=True, exist_ok=True)


def source(name):
    path = f"Sources/SillHost/{name}.swift"
    if baseline and name in ("InputInjector", "StreamCoordinator"):
        text = subprocess.check_output(["git", "show", f"{BASE}:{path}"], cwd=ROOT, text=True)
        saved = OUT / f"baseline/{name}.swift"
        saved.parent.mkdir(exist_ok=True)
        saved.write_text(text)
        return saved, text
    return ROOT / path, (ROOT / path).read_text()


injector, _ = source("InputInjector")
_, coordinator = source("StreamCoordinator")
release = "releaseKeys" if baseline else "releaseInput"
query = "isUpOfSomethingDown(event)" if baseline else "isUpOfSomethingDown(event, from: device)"
disconnect = coordinator.split("server.onClientDisconnected =", 1)[1].split("server.onClientCountChanged =", 1)[0]
assert f"self.{release}(of: id)" in disconnect, "disconnect must use the tested cleanup"
expected_release_paths = 2 if baseline else 4
assert coordinator.count(f"injector.{query}") == expected_release_paths, "every no-source or epoch rejection must check releases"
queue = coordinator.split("    private enum Held {", 1)[1].split("    private func raiseIfInteracting", 1)[0]
queue = "    private enum Held {" + queue
drop = coordinator.split("        let dropped = heldInput", 1)[1].split("        encoder = nil", 1)[0]
drop = "        let dropped = heldInput" + drop
support = ""
if not baseline:
    assert "injector.isUpOfSomethingDown(scoped.event, from: id)" in coordinator
    # Keep the queue, dispatch, release and drop methods intact. The fixture has
    # live synthetic peers on a desktop, no window selection, gestures or epoch.
    queue = (queue.split("    private func protectedPointerScope", 1)[0]
             + "    private func releaseHeldInput()" + queue.split("    private func releaseHeldInput()", 1)[1])
    release_end = queue.index("\n    }", queue.index("    private func releaseInput(of"))
    queue = queue[:release_end] + "\n    }"
    support = """
    typealias PendingGesture = Never
    struct Peers {
        subscript(_ id: KeyStrokes.Device) -> KeyStrokes.Device? { id }
        func connectionIsCurrent(_ id: KeyStrokes.Device) -> Bool { true }
        var sentryAdmission: Self { self }
        func allowsActions(_ id: KeyStrokes.Device) -> Bool { true }
    }
    let server = Peers(), connections = Peers()
    func inputTargetReady(_ event: InputEvent) -> Bool { true }
    func applyAdmittedChord(_ pending: PendingGesture) {}
    func protectedPointerScope(device: KeyStrokes.Device, epoch: VideoEpoch?) -> InputInjector.ProtectedPointerScope? {
        precondition(epoch == nil)
        return nil
    }
    """
    if "case pen(" in queue:
        support += "    func deliver(pen: PenInput, in rect: CGRect, from device: KeyStrokes.Device) { preconditionFailure() }"
buffer = f"""import Foundation
import StreamProtocol

@MainActor
final class BufferedInput {{
    let injector: InputInjector
{support}
    var switching = false
    func presentationInputRect(_ input: SourceInput?) -> CGRect? {{ nil }}
    init(_ injector: InputInjector) {{ precondition(injector.dryRun); self.injector = injector }}
    func hold() {{ holdUntil = CFAbsoluteTimeGetCurrent() + 60 }}
    func send(_ event: InputEvent, in rect: CGRect, from device: KeyStrokes.Device) {{
        deliver(event, in: rect, from: device)
    }}
    func disconnect(_ device: KeyStrokes.Device) {{ {release}(of: device) }}
    func flush() {{ releaseHeldInput() }}
    func beginSwitch() {{ switching = true }}
    func endSwitch() {{ switching = false }}
    func drop() {{
{drop}
    }}
    private func logClick(_ event: InputEvent, in rect: CGRect) {{}}
{queue}
}}
"""
if not baseline:
    buffer = "@testable import SillHostCore\n" + buffer
(OUT / "BufferedInput.swift").write_text(buffer)
host = [source(name)[0] for name in ("KeyStrokes", "GestureChords", "Stats", "PointerControl", "PointerWatch")]
inputs = [injector, *host, HERE / "main.swift", *sorted((ROOT / "Sources/StreamProtocol").glob("*.swift"))]
if not baseline:
    inputs.append(HERE / "DragOwnership.swift")
before = {p: hashlib.sha256(p.read_bytes()).hexdigest() for p in inputs}
before[ROOT / "Sources/SillHost/StreamCoordinator.swift"] = hashlib.sha256(
    (ROOT / "Sources/SillHost/StreamCoordinator.swift").read_bytes()).hexdigest()


def run(args):
    subprocess.run([str(x) for x in args], cwd=ROOT, check=True, timeout=120)


if not baseline:
    scratch = Path(os.environ.get("SILL_POINTER_SCRATCH", OUT / "build")).resolve()
    run(["swift", "build", "--target", "SillHostCore", "--scratch-path", scratch])
    debug = scratch / "debug"
    flags = ["swiftc", "-parse-as-library", "-package-name", "sill", "-I", debug, "-I", debug / "Modules"]
    module_map = scratch / "out/Intermediates.noindex/GeneratedModuleMaps/AudioSilence.modulemap"
    if not module_map.exists():
        module_map = debug / "AudioSilence.build/module.modulemap"
    flags += ["-Xcc", f"-fmodule-map-file={module_map}"]
    objects = []
    for target in ("AudioSilence", "SillHostCore", "StreamProtocol", "SillAudio"):
        obj = debug / f"{target}.o"
        objects.extend([obj] if obj.exists() else sorted((debug / f"{target}.build").glob("*.o")))
    main = OUT / "PointerChecks.swift"
    main.write_text("@testable import SillHostCore\n" + (HERE / "main.swift").read_text())
    run([*flags, *objects, OUT / "BufferedInput.swift", main, "-o", OUT / "check"])
    run([*flags, *objects, HERE / "DragOwnership.swift", "-o", OUT / "drag"])
    run([OUT / "drag"])
else:
    run(["swiftc", "-emit-module", "-emit-library", "-module-name", "StreamProtocol", "-package-name", "sill",
         *sorted((ROOT / "Sources/StreamProtocol").glob("*.swift")), "-o", OUT / "libStreamProtocol.dylib",
         "-emit-module-path", OUT / "StreamProtocol.swiftmodule"])
    run(["swiftc", "-parse-as-library", "-package-name", "sill", "-I", OUT, "-L", OUT, "-lStreamProtocol",
         "-Xlinker", "-rpath", "-Xlinker", OUT, *(["-D", "SILL_BASELINE"] if baseline else []),
         injector, *host, OUT / "BufferedInput.swift", HERE / "main.swift", "-o", OUT / "check"])
result = subprocess.run([str(OUT / "check")], cwd=ROOT, timeout=30)
for path, digest in before.items():
    assert hashlib.sha256(path.read_bytes()).hexdigest() == digest, f"source changed during check: {path}"
print("Exact input source hashes unchanged; no host process started.", flush=True)
raise SystemExit(result.returncode)
