"""Cross-decode fixtures using the actual Host and iPad copies of StreamProtocol.

Usage: python3 Tests/checks/cross-ccr-interop/run.py /absolute/path/to/ipad/sill
Only local Swift builds and synthetic messages; does not run either app.
"""
import concurrent.futures
import pathlib
import shutil
import subprocess
import sys
import tempfile

HOST = pathlib.Path(__file__).resolve().parents[3]
IPAD = pathlib.Path(sys.argv[1]).resolve(strict=True)
assert HOST != IPAD
DRIVER = r"""
import Foundation

let epoch = UUID(uuidString: "37B2ADEE-8173-4FAA-B957-61B74E8B1CAC")!
let pen = PenInput(phase: PenInput.move, samples: [PenSample(x: 0.2, y: 0.6, p: 0.5)])
let scopedPen = SourcePenInput(pen: pen, generation: "display-two", videoEpoch: epoch)
let hello = Hello(sourceInput: 1, presentationInput: 1, audio: ["aac-eld"], files: 1, audioTransport: "ccr")
let file = FileTransfer.File(id: 17, name: "교차검사.txt", size: 3, type: "public.plain-text")
let offer = FileTransfer.offer(transfer: 23, files: [file], asked: true)
let fileBytes = Data([0x12, 0x34, 0x56])
let kinds: [(UInt8, StreamMessageKind)] = [
    (23, .hello), (28, .gesture), (32, .clipboard), (33, .audio),
    (34, .fileChunk), (43, .upstreamAudio), (44, .keyframeRequest), (45, .pen),
    (49, .fileTransfer), (200, .remoteAudioControl), (203, .epochFrame), (211, .selectDisplay)
]
for (value, expected) in kinds {
    var bytes = Data([value])
    bytes.append(Data(count: StreamMessage.headerLength - 1))
    precondition(StreamMessage.parseHeader(bytes)?.kind == expected)
}

let mode = CommandLine.arguments[1]
let url = URL(fileURLWithPath: CommandLine.arguments[2])
if mode == "write" {
    let payload = [
        "scopedPen": SourcePenInput.payload(pen, generation: scopedPen.generation, videoEpoch: epoch),
        "unscopedPen": SourcePenInput.payload(pen, generation: nil),
        "hello": Wire.encode(hello),
        "offer": offer.payload!,
        "chunk": FileChunk.pack(id: file.id, name: file.name, total: file.size, offset: 0, bytes: fileBytes)
    ]
    try JSONEncoder().encode(payload).write(to: url)
} else {
    let peer = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: url))
    let scoped = peer["scopedPen"]!, unscoped = peer["unscopedPen"]!
    precondition(Wire.decode(SourcePenInput.self, from: scoped) == scopedPen)
    precondition(Wire.decode(PenInput.self, from: scoped) == pen)
    precondition(Wire.decode(PenInput.self, from: unscoped) == pen)
    precondition(Wire.decode(SourcePenInput.self, from: unscoped) == nil)
    precondition(Wire.decode(Hello.self, from: peer["hello"]!) == hello)
    precondition(FileTransfer.parse(peer["offer"]!) == offer)
    let chunk = FileChunk.unpack(peer["chunk"]!)!
    precondition(chunk.id == file.id && chunk.name == file.name && chunk.total == file.size
                 && chunk.offset == 0 && chunk.bytes == fileBytes)
    print("PASS: 12 wire IDs and 7 payload checks against the other checkout")
}
"""

with tempfile.TemporaryDirectory(prefix="ccr-cross-wire-") as tmp:
    out = pathlib.Path(tmp)

    def compile_side(side):
        name, root = side
        build = out / name
        build.mkdir()
        driver = build / "main.swift"
        driver.write_text(DRIVER)
        files = sorted((root / "Sources/StreamProtocol").glob("*.swift"))
        assert files, root
        binary = build / "check"
        subprocess.run(["xcrun", "swiftc", *map(str, files), str(driver), "-o", str(binary)], check=True)
        return binary

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        host, ipad = pool.map(compile_side, (("host", HOST), ("ipad", IPAD)))
    host_payload, ipad_payload = out / "host.json", out / "ipad.json"
    subprocess.run([host, "write", host_payload], check=True)
    subprocess.run([ipad, "write", ipad_payload], check=True)
    for local, remote in ((host, ipad_payload), (ipad, host_payload)):
        subprocess.run([local, "read", remote], check=True)


    # The Host checkout deliberately retains its older iOS sources. Exercise the Host's real
    # pairing policies with the current iPad discovery/record rules instead of copying those
    # rules into the Host tree or weakening the original assertions.
    pairing_root = out / "home-pairing"
    host_files = [path.relative_to(HOST) for path in (HOST / "Sources/StreamProtocol").glob("*.swift")]
    host_files += [pathlib.Path("Sources/SillHost") / name for name in
                   ("PairingWindow.swift", "OriginPolicy.swift", "DoorPolicy.swift")]
    ipad_files = [pathlib.Path("iOSClient") / name for name in
                  ("DiscoveryPolicy.swift", "SavedMacs.swift", "GoodbyePolicy.swift")]
    for source, files in ((HOST, host_files), (IPAD, ipad_files)):
        for path in files:
            target = pairing_root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / path, target)
    # Localized UI strings belong to the iPad fixture. Host door policy still comes from
    # the Host checkout through pairing_root, so admission/reconnect assertions stay intact.
    print("Cross-check: home-model", flush=True)
    check_root = pairing_root / "Tests/checks"
    (check_root / "home-model").mkdir(parents=True)
    for name in ("module.py", "home-model/module.txt", "home-model/main.swift"):
        shutil.copyfile(HOST / "Tests/checks" / name, check_root / name)
    subprocess.run([sys.executable, check_root / "module.py", "home-model",
                    pairing_root, out / "home-model"], check=True)

    # The Host does not ship the current iPad discovery code. Take the matching Korean
    # home and sleep fixtures from the iPad checkout and keep the Host's shared model fixtures.
    print("Cross-check: discovery policy and localized reconnect", flush=True)
    policy = out / "home-policy"
    host_checks = HOST / "Tests/checks/policy"
    ipad_checks = IPAD / "Tests/checks/policy"
    subprocess.run(["xcrun", "swiftc", "-O", IPAD / "iOSClient/DiscoveryPolicy.swift",
                    host_checks / "main.swift", host_checks / "home.swift",
                    ipad_checks / "sleep.swift", host_checks / "records.swift", "-o", policy], check=True)
    subprocess.run([policy], check=True)

    # English copy fixtures belong to upstream; validate the Korean product's actual copy and
    # control states separately without changing the upstream expectations.
    device_dir = out / "device-copy"
    device_dir.mkdir()
    device_main = device_dir / "main.swift"
    shutil.copyfile(pathlib.Path(__file__).with_name("DeviceCopy.swift"), device_main)
    device_copy = device_dir / "FilesCopy+Device.swift"
    text = (IPAD / "iOSClient/FilesCopy+Device.swift").read_text()
    device_copy.write_text("\n".join(line for line in text.splitlines() if line != "import StreamProtocol") + "\n")
    binary = device_dir / "check"
    subprocess.run(["xcrun", "swiftc", *sorted((HOST / "Sources/StreamProtocol").glob("*.swift")),
                    device_copy, device_main, "-o", binary], check=True)
    subprocess.run([binary], check=True)

    # Exercise the actual current iPad settings ledger against the Host protocol and current wire
    # fixtures. The older ledger retained in the Host checkout does not have the new fields.
    ledger = out / "settings-ledger"
    subprocess.run(["xcrun", "swiftc", "-O", HOST / "Sources/StreamProtocol/HostSettings.swift",
                    IPAD / "iOSClient/HostSettingsLedger.swift",
                    HOST / "Tests/checks/ledger/main.swift", "-o", ledger], check=True)
    subprocess.run([ledger, "5000"], check=True)
