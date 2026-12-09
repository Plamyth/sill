"""실제 소비 메서드와 SessionLink를 Mini의 해시 검증 RAM에서 검사한다."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent
if len(sys.argv) not in [2, 3] or len(sys.argv) == 3 and sys.argv[2] != '--preflight':
    raise SystemExit('usage: run.py ABSOLUTE_FRESH_ROUTED_OUTPUT [--preflight]')
OUT = Path(sys.argv[1])
PREFLIGHT = len(sys.argv) == 3


def instrument_main_owned(client):
    import re
    fields = ['pendingExtendedDesktop', 'connected', 'supportsDisplaySelection', 'displayInventoryID',
              'displayCatalogPeer', 'session', 'sessionHost', 'savedMacs', 'extendedDesktopControl',
              'explicitSourceIntent', 'displays']
    for field in fields:
        client, count = re.subn(r'(?m)^([ \t]*)(var ' + field + r'(?=[: =]))', r'\1@MainOwned \2', client)
        assert count == 1, (field, count)
    return client + """
final class MainOwnedReads: @unchecked Sendable {
    static let shared = MainOwnedReads()
    private let lock = NSLock()
    private var reads = 0
    func record() {
        guard !Thread.isMainThread else { return }
        lock.lock(); reads += 1; lock.unlock()
    }
    func take() -> Int {
        lock.lock(); defer { lock.unlock() }
        let value = reads; reads = 0; return value
    }
}
@propertyWrapper struct MainOwned<Value> {
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    var wrappedValue: Value {
        get { MainOwnedReads.shared.record(); return value }
        set { value = newValue }
    }
}
"""


def augment(inputs, block, root, here):
    screen = (root/'iOSClient/StreamScreen.swift').read_text()
    portrait = (root/'iOSClient/PortraitStreamScreen.swift').read_text()
    chooser = block(screen, 'struct MacDisplayChooser: View')
    choices = block(chooser, '@ViewBuilder private var displayChoices:')
    assert '.disabled(!client.canSelectIPadExtendedDesktop)' in choices
    assert 'if isPad, client.extendedDesktopControl == 1 || extendedCandidate != nil' in choices
    assert 'Button(action: selectExtendedDisplay)' in choices
    assert '.accessibilityIdentifier("iPadExtendedDisplayChoice")' in choices
    choice = block(choices, 'if isPad, client.extendedDesktopControl == 1 || extendedCandidate != nil')
    state = block(choices, 'if isPad {')
    assert 'ProgressView("확장 화면 요청 중")' in state and 'Text(problem)' in state
    assert 'extendedDesktopProblem' not in choice
    assert 'isPad && client.extendedDesktopProblem != nil' in block(chooser, 'private var hasChoices:')
    assert '$0.role != "ipadExtendedDesktop"' in choices
    landscape = block(screen, 'private struct TopBar: View')
    vertical = block(portrait, 'private func windowBar(')
    assert 'IPadExtendedDisplayButton' not in screen + portrait
    assert 'MacDisplayChooser(client: client,' in landscape and 'desktopButton(width: layout.buttonWidth)' in vertical
    members = block(chooser, 'private func selectExtendedDisplay()').replace('private ', '')
    inputs['Button.swift'] = 'import Foundation\n@MainActor struct ButtonFixture { let client: Client\n' + members + '\n}'
    inputs['main.swift'] = (HERE/'main.swift').read_text()
    inputs['Client.swift'] = instrument_main_owned(inputs['Client.swift'])

    inputs.pop('AutomaticDisplay.swift', None)
    subprocess.run([sys.executable, '-B', str(root/'Tests/checks/ipad-test-destinations/layout.py'),
                    str(OUT/'Layout.swift')], check=True)
    inputs['Layout.swift'] = (OUT/'Layout.swift').read_text()
    stream = (root/'iOSClient/StreamClient.swift').read_text()
    delivery = block(stream, 'private func deliver(').replace('private ', '')
    loss = block(stream, 'if let released = link.release(c)')
    inputs['NetworkDelivery.swift'] = """import Foundation
final class NetworkDelivery: @unchecked Sendable {
    let link: SessionLink
    var connection: NWConnection? { link.connection }
    init(_ link: SessionLink) { self.link = link }
    func handle(_ header: StreamHeader, _ data: Data, from peer: NWConnection) { preconditionFailure("잘못된 fixture 경로") }
    func fenceEnded(_ peer: NWConnection, _ released: SessionLink.Released, why: String) {}
""" + delivery + """
    func flush(_ mode: String, old: NWConnection, target: NWConnection) {
        precondition(!Thread.isMainThread)
        switch mode {
        case "pong": deliver(StreamHeader(kind: .pong, timestamp: 0, isKeyframe: false, payloadLength: 1), Data([7]), from: old)
        case "connectionLost": connectionLost(old)
        default: _ = link.unhold(target)
        }
    }
    func connectionLost(_ c: NWConnection) {
""" + loss + """
    }
}
"""
    ready = block(stream, 'var displaySelectionReady:')
    inputs['Client.swift'] = inputs['Client.swift'].replace('var displaySelectionReady = true', ready)
    inputs['Client.swift'] = inputs['Client.swift'].replace('        displaySelectionReady = list.displaySelection == 1 && list.displayInventoryID != nil\n', '')
    accepted = 'guard self.applyVisionInputCatalog(list, from: from) else { return }'
    callback = 'self.observeExtendedDesktopCatalog(list, peer: peer)'
    assert stream.index(accepted) < stream.index(callback), '카탈로그 수용 뒤 소비해야 합니다.'
    class_start = inputs['Client.swift'].index('@MainActor final class Client')
    non_ipad = inputs['Client.swift'][class_start:].replace('#if true', '#if os(iOS)')
    inputs['NonIPadClient.swift'] = 'import Foundation\n' + block(non_ipad, '@MainActor final class Client').replace('final class Client', 'final class NonIPadClient', 1)
    for name in ['StreamClient.swift', 'StreamClient+Viewport.swift', 'StreamScreen.swift']:
        inputs[name+'.swiftparse'] = (root/'iOSClient'/name).read_text()
    print('실제 버튼·송신 메서드·카탈로그 수용 메서드·44pt 배치 검사를 결합했습니다.')


program = ROOT/'Tests/checks/source-request/run.py'
code = program.read_text().replace('sha = lambda data:', 'augment(inputs, block, root, here)\nsha = lambda data:', 1)
code = code.replace("+ list((root/'Sources/StreamProtocol').glob('*.swift'))", "+ list((root/'Sources/StreamProtocol').glob('*.swift')) + list((root/'Tests/checks/ipad-extended-display').glob('*'))")
sys.argv = [str(program), '--suite', 'client', '--output', str(OUT)]
if PREFLIGHT:
    sys.argv.append('--preflight')
exec(compile(code, str(program), 'exec'), {'__file__': str(program), 'augment': augment})
