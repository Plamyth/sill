"""Exercise selected shipping branches with no screen capture, OS input or app launch."""
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
HOST = ROOT / "Sources/SillHost"

def block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    for end in range(opening + 1, len(source)):
        depth += (source[end] == "{") - (source[end] == "}")
        if depth == 0:
            return source[start:end + 1]
    raise ValueError(marker)

def once(text, before, after):
    assert text.count(before) == 1, before
    return text.replace(before, after)

platform = (HOST / "HostSentryPlatform.swift").read_text()
pointer = block(platform, "private func postProtectedPointer(").replace("private func ", "func ", 1)
pointer = once(pointer, "event.postToPid(target.pid)", "posted.append(target.pid)")
pointer = once(pointer, "Int64(getpid())", "eventProcess")
pointer = once(pointer, "CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]", "rows")
assert pointer.count("CFMachPortIsValid(tap)") == 2
pointer = pointer.replace("CFMachPortIsValid(tap)", "tap")
assert not any(word in pointer for word in ["postToPid", "event.post(", "CGWindowListCopyWindowInfo", "getpid(", "CFMachPort"])

catalog = (HOST / "WindowCatalog.swift").read_text()
enumerate_windows = block(catalog, "nonisolated static func shareableContent(")
driver = (HOST / "PeerCaptureDriver.swift").read_text()
native_resolve = block(driver[driver.index("final class NativePeerCaptureDriver"):], "func resolve(source:")
assert "WindowCatalog.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 3)" in native_resolve
pixels_start = native_resolve.index("let knob = ")
pixels_end = native_resolve.index("let description =", pixels_start)
pixels = native_resolve[pixels_start:pixels_end]

fixture = (HERE / "main.swift").read_text()
fixture = once(fixture, "// @POINTER@", pointer)
fixture = once(fixture, "// @ENUMERATE@", enumerate_windows)
fixture = once(fixture, "// @PIXELS@", pixels)
with tempfile.TemporaryDirectory(prefix="ccr-peer-inert-") as temporary:
    path = Path(temporary)
    main = path / "main.swift"
    main.write_text(fixture)
    binary = path / "check"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(main),
                    str(HOST / "CaptureScale.swift"), "-o", str(binary)], check=True)
    subprocess.run([binary], check=True, timeout=10)
