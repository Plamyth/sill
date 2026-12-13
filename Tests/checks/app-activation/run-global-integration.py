from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', required=True, type=Path)
parser.add_argument('--protocol-output', type=Path)
args = parser.parse_args()
out = args.output.resolve()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host250-global-window-focus-20261211')
assert Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213') in out.parents or base in out.parents or Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212') in out.parents
out.mkdir(parents=True, exist_ok=True)
native_fixture = (root / 'Tests/checks/app-activation/NativeDisplayFixture.swift').read_text().split('__PRODUCTION_NATIVE__')[0]
native_fixture = native_fixture.replace('NativeState.effects.append("activate"); return true', 'NativeState.effects.append("activate"); IntegrationEffects.activate?(); return IntegrationEffects.activateOK')
native_fixture = native_fixture.replace('return NativeState.frontmostOK ? .success : .failure', 'IntegrationEffects.activate?(); return (NativeState.frontmostOK && IntegrationEffects.activateOK) ? .success : .failure')
native_fixture = native_fixture.replace('precondition(input); return NativeState.resolveOK', 'precondition(input); IntegrationEffects.resolve?(); return NativeState.resolveOK')
native_fixture = native_fixture.replace('NativeState.effects.append("raise"); return true', 'NativeState.effects.append("raise"); IntegrationEffects.raise?(); return IntegrationEffects.raiseOK')
start = native_fixture.index('@MainActor enum WindowCatalog {')
end = native_fixture.index('@MainActor final class WindowSizer', start)
catalog = native_fixture[start:end].replace('@MainActor enum WindowCatalog', '@MainActor final class WindowCatalog').rstrip()
assert catalog.endswith('}')
catalog = catalog[:-1] + '''
    var displayInventory = ActivationInventory()
    var nativeDisplay: ActivationDisplay? = ActivationDisplay()
    var physicalFrames: [UInt32: CGRect]?
    func display(id: UInt32) -> ActivationDisplay? { nativeDisplay }
    func activationDisplayFrames(inventoryID: UUID?) -> [UInt32: CGRect]? {
        inventoryID == displayInventory.revision ? physicalFrames : nil
    }
    func window(id: UInt32) -> SCWindow? { NativeState.windows.first { $0.windowID == id && Self.isShareableWindow($0) } }
    nonisolated static func isPrivateApplication(_ id: String) -> Bool { id == "com.openai.sky.CUAService" }
}
'''
native_fixture = native_fixture[:start] + catalog + native_fixture[end:]
coordinator_fixture = (root / 'Tests/checks/app-activation/CoordinatorFixture.swift').read_text()
admission = coordinator_fixture[coordinator_fixture.index('typealias pid_t'):coordinator_fixture.index('@MainActor final class NSRunningApplication')]
inventory = coordinator_fixture[coordinator_fixture.index('struct Bundle'):coordinator_fixture.index('@MainActor final class NativeDisplayApplicationActivation')]
coordinator = coordinator_fixture[coordinator_fixture.index('@MainActor final class Lane'):coordinator_fixture.index('@main struct CoordinatorChecks')]
production = (root / 'Sources/SillHost/StreamCoordinator.swift').read_text()
methods = production[production.index('    private enum ApplicationActivationParticipation:'):production.index('    private func sourcePeerIsLive(')]
coordinator = coordinator.replace('__PRODUCTION_ACTIVATION__', methods)
native = (root / 'Sources/SillHost/NativeDisplayApplicationActivation.swift').read_text()
native = '\n'.join(line for line in native.splitlines() if not line.startswith('import ')).replace('CGWindowListCopyWindowInfo(', 'inertCGWindowListCopyWindowInfo(')
main = (root / 'Tests/checks/app-activation/GlobalFocusIntegration.swift').read_text()
source = out / 'integration.swift'
source.write_text('\n'.join([native_fixture, admission, inventory, native, coordinator, main]))
protocol = args.protocol_output.resolve() if args.protocol_output else base / 'protocol'
command = ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(out / 'module-cache'), '-I', str(protocol), '-L', str(protocol), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(protocol),
           str(root / 'Sources/SillHost/ApplicationActivationController.swift'), str(root / 'Sources/SillHost/SourceInputFence.swift'), str(root / 'Sources/SillHost/SentryAdmission.swift'), str(root / 'Sources/SillHost/WindowDisplayScope.swift'), str(root / 'Sources/SillHost/DisplayScopedApplicationActivation.swift'), str(source), '-o', str(out / 'integration')]
env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer', PYTHONDONTWRITEBYTECODE='1')
records = []
for name, argv in [('compile', command), ('run', [str(out / 'integration')])]:
    log = out / (name + '.log')
    with log.open('w') as stream:
        result = subprocess.run(argv, cwd=root, env=env, stdout=stream, stderr=subprocess.STDOUT)
    records.append(dict(name=name, exitCode=result.returncode, logSha256=hashlib.sha256(log.read_bytes()).hexdigest()))
    print(name, result.returncode, flush=True)
    if result.returncode:
        print(log.read_text()[-5000:])
        raise SystemExit(result.returncode)
(out / 'result.json').write_text(json.dumps(dict(records=records, generatedSourceSha256=hashlib.sha256(source.read_bytes()).hexdigest(), actualOSHostAudioEffects=0), indent=2) + '\n')
