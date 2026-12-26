"""Exercise the shipping relay load path using the existing Security stand-ins only."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[3]
standins = (root / "Tests/checks/ipad-test-context/Standins.swift").read_text()
relay = (root / "iOSClient/CanvasBridge/CanvasRelay.swift").read_text()
snippet = relay[relay.index("    let address: String\n"):relay.index("    private func request(")]
assert "documentDirectory" not in snippet and "SecItemDelete" not in snippet and "SecItemAdd" not in snippet
source = "import Foundation\nimport CoreFoundation\n" + standins.split("final class UserDefaults")[0]
source += "\nstruct CanvasRelay {\n" + snippet + "}\n" + """
let address = "http://127.0.0.1"
let sample = String(repeating: "x", count: 32)
precondition(CanvasRelay.loadConnection() == nil && keychainCalls == 1)
keychainData = try JSONSerialization.data(withJSONObject: ["address": address, "token": sample])
let saved = CanvasRelay.loadConnection()
precondition(saved?.address == address && saved?.token == sample && keychainCalls == 2)
precondition(CanvasRelay.reachable("http://192.168.45.4:8791") == "http://100.112.191.3:8791")
precondition(CanvasRelay.reachable("http://192.168.45.4:8793") == "http://192.168.45.4:8793" && CanvasRelay.reachable(address) == address)
print("PASS Files cannot replace a paired Canvas relay. Existing Keychain item readable.")
"""
with tempfile.TemporaryDirectory() as temp:
    test = pathlib.Path(temp) / "main.swift"
    test.write_text(source)
    subprocess.run(["xcrun", "swift", str(test)], check=True)
