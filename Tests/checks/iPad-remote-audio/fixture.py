from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from swift_platform import select_platform

root = Path(sys.argv[1])
out = Path(sys.argv[2])
client = select_platform((root / 'iOSClient/StreamClient.swift').read_text(), vision=False)
adapter = select_platform((root / 'iOSClient/StreamClient+Audio.swift').read_text(), vision=False)

def body_after(marker, source=client):
    start = source.index(marker)
    brace = source.index('{', start)
    depth = 1
    end = brace + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

properties = client[client.index('    private let remoteAudio ='):client.index('    // Connection. The setters')]
properties = properties.replace('@Published private(set) ', '')
connection = body_after('    var connection: NWConnection?')
fixture = '''import Foundation
import StreamProtocol

final class RemoteAudioPlayer {
    var packets: [Data] = []
    var subscriptions: [UUID] = []
    var stops = 0
    func receive(_ packet: Data, subscription: UUID, admission: IPadAudioAdmission.Ticket? = nil, report: @escaping (IPadRemoteAudioController.PlaybackEvent) -> Void) { packets.append(packet); subscriptions.append(subscription) }
    func stop() { stops += 1 }
}
final class NWConnection {
    enum Completion { case contentProcessed((Error?) -> Void) }
    var writes: [Data] = []
    func send(content: Data?, completion: Completion) {
        if let content { writes.append(content) }
        if case .contentProcessed(let done) = completion { done(nil) }
    }
}
// 43번 upstream 출력 엔진은 이 CCR 33번 검사 범위 밖이다. 전환 시 정지 호출만 기록한다.
final class SoundLifecycleProbe {
    var sessionEnds = 0
    func sessionEnded() { sessionEnds += 1 }
}
final class SessionLink { var connection: NWConnection? }
final class StreamClient {
 func observeAudioDiagnostics() {}
 func refreshExtendedDesktopAdmission() {}
    let sound = SoundLifecycleProbe()
    private let link = SessionLink()
    var selectionRevision: String?
    var sourceCatalogEpoch: UUID?
    var resumeOpportunity: UUID?
    var scheduledAutomaticTicket: UUID?
    func beginAutomaticConnectionOpportunity() {}
    func microphoneBackgrounded() {}
    func microphoneBecameInactive() {}
'''
fixture += properties.replace('    private let remoteAudio', '    let remoteAudio')
for line in client.splitlines():
    if any('var ' + name in line for name in [
        'displays:', 'activeDisplayID:', 'supportsDisplaySelection ',
        'displayInventoryID:', 'desktopSelectionRequired ', 'displayCatalogPeer:', 'automaticDisplaySelection:']):
        fixture += line.replace('@Published private(set) ', '') + '\n'
fixture += connection + '''
    func connectionLost(_ peer: NWConnection, error: Error) {
        if connection === peer { connection = nil }
    }
}
'''
# Mac 순수 fixture는 기존 ios=False 분기를 검사한다. UIKit/음소거/43번 출력 UI는 가져오지 않는다.
# 아래 네 메서드와 playRemoteAudioPacket은 실제 소스 본문 그대로 실행한다.
adapter_methods = ['func toggleRemoteAudio()', 'func beginRemoteAudioRequest()',
                   'func receiveRemoteAudio(', 'func sendRemoteAudio(']
fixture += '\nextension StreamClient {\n' + '\n'.join(body_after(marker, adapter) for marker in adapter_methods) + '\n}\n'
print('범위: Mac 순수 CCR 33번 제어/전송·실제 player 본문; UIKit·iOS 전용 승인·43번 출력·실기 HAL은 미검사')
screen = (root / 'iOSClient/StreamScreen.swift').read_text()
marker = '.onChange(of: scenePhase) { _, phase in'
start = screen.index(marker) + len(marker)
depth = 1
end = start
while depth:
    depth += (screen[end] == '{') - (screen[end] == '}')
    end += 1
scene_body = screen[start:end - 1]
fixture += '''
enum ScenePhase { case active, inactive, background }
@MainActor final class SceneHarness {
    let client: StreamClient
    var scaleOpen = true
    var menuOpen = true
    var displayMenuOpen = true
    var toolbar = IPadToolbarVisibility()
    var windowMenu: Int? = 1
    init(client: StreamClient) { self.client = client }
    func changed(_ phase: ScenePhase) {
''' + scene_body + '''
    }
}
'''
fixture += (root / 'iOSClient/IPadToolbarVisibility.swift').read_text()
(out / 'ClientFixture.swift').write_text(fixture)

checks = {
    'actual origin is passed at delivery': 'handle(header, data, from: c)',
    'kept messages retain origin': 'self.deliver(m.header, m.payload, from: c)',
    'audio adapter is called by handle': 'if receiveRemoteAudio(header, data, from: peer) { return }',
    'window lists retain origin': 'let from: NWConnection? = peer',
    'window lists update capability and source': 'self.remoteAudioControl.receive(list, from: ObjectIdentifier(peer))',
    'source selection revokes before send': 'remoteAudioControl.sourceWillChange()',
    'teardown clears consent': 'remoteAudioControl.setConnection(nil)',
    'handover clears consent': 'remoteAudioControl.setConnection(ObjectIdentifier(c))',
}
for name, needle in checks.items():
    assert needle in client, name
request = body_after('    private func request(')
assert request.index('remoteAudioControl.sourceWillChange()') < request.index('let payload =')
assert 'remoteAudio.receive(data)' not in client
panel = (root / 'iOSClient/HostSettingsPanel.swift').read_text()
assert 'IPadRemoteAudioControl(client: client)' in panel
assert '.disabled(!client.remoteAudioStatus.available)' in (root / 'iOSClient/StreamScreen.swift').read_text()
print(f'PASS {len(checks) + 3} supplementary integration checks')
