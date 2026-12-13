import Foundation
import CoreGraphics
import StreamProtocol

struct FixtureApp { let processID: Int32; let applicationName: String; let bundleIdentifier: String }
struct SCWindow {
    let windowID: UInt32
    var frame: CGRect
    var isOnScreen = true
    var title: String? { "fixture-\(windowID)" }
    var owningApplication: FixtureApp? { FixtureApp(processID: 42, applicationName: "fixture", bundleIdentifier: "test.fixture") }
}
struct FixtureDisplay { let displayID: UInt32; let frame: CGRect }
struct FixtureContent { var windows: [SCWindow]; var applications: [FixtureApp] = []; var displays: [FixtureDisplay] = [] }
@MainActor enum Graphics {
    static var displays: [UInt32: CGRect] = [:]
    static var windows: [UInt32: CGRect] = [:]
}
@MainActor func fixtureDisplayBounds(_ id: UInt32) -> CGRect { Graphics.displays[id] ?? .null }
@MainActor enum WindowSizer { static func liveBounds(of id: UInt32) -> CGRect? { Graphics.windows[id] } }
@MainActor enum Stats { static let shared = Counts(); final class Counts { var windowCount = 0 } }

@MainActor final class Catalog {
    static var content: FixtureContent?
    static let ownPID: Int32 = 999
    static func shareableContent(excludingDesktopWindows: Bool, onScreenWindowsOnly: Bool, timeout: TimeInterval) async -> FixtureContent? { content }
    static func isShareableWindow(_ window: SCWindow) -> Bool { true }
    var refreshSeq = 0, appliedSeq = 0
    var topology = Topology()
    struct Topology { var version: UInt64? = 1 }
    var inventoryTopologyVersion: UInt64? = 1
    var displayInventory = DisplayInventory()
    var ownApplication: FixtureApp?
    var stagedWindowID: UInt32?
    var seenOrder: [UInt32] = []
    var windows: [SCWindow] = []
    var infos: [WindowInfo] = []
    var activationOwners: [UInt32: UInt32]?
    var activationOwnersInventoryID: UUID?
    var onWindowsChanged: (([WindowInfo]) -> Void)?
    var onActivationWindowScopeChanged: (() -> Void)?
    func updateDisplays(_ displays: [FixtureDisplay]) {}
    func announceIconIfNeeded(for app: FixtureApp?) {}
    func display(id: UInt32) -> FixtureDisplay? { Graphics.displays[id].map { FixtureDisplay(displayID: id, frame: $0) } }
    var display: FixtureDisplay? { displayInventory.current.flatMap { display(id: $0.displayID) } }
    __CATALOG_FRAMES__
    __CATALOG_IDS__
    __CATALOG_REFRESH__
}

final class NWConnection {}
struct FixtureInventory { let revision: UUID?; let infos: [DisplayInfo] }
@MainActor final class PeerStreamSession {
    struct State {
        var source: StreamSource
        var generation: String
        var epoch: VideoEpoch?
        var revision = "peer-revision"
        var failure: String?
        var display: DisplaySelection?
    }
    var state: State
    let snapshot: FixtureInventory
    init(_ state: State, snapshot: FixtureInventory) { self.state = state; self.snapshot = snapshot }
    func inventory() -> FixtureInventory { snapshot }
    __PEER_DECORATE__
}
struct FixturePrivacy { var state: AudioPrivacyState? = nil }
struct FixtureInjector { var configuredCraftReady = false }
enum FixtureDirection { case input }
struct FixtureMicrophonePeer { let id: UUID; let fingerprint: Data }
struct FixtureIngress { func peer(_ connection: NWConnection) -> FixtureMicrophonePeer? { nil } }
struct FixtureReceiver {
    func capability(peer: UUID, source: StreamSource, inputGeneration: UUID, videoEpoch: UUID, fingerprint: Data) -> MicrophoneCapability? { nil }
}
@MainActor final class Coordinator {
    let catalog: Catalog
    var macName = "fixture", launchID = "fixture-launch", hostVersion: String? = nil
    var active: StreamSource = .desktop
    var synthetic = false
    var independentStreamsEnabled = true
    var audioPrivacy: FixturePrivacy? = nil
    var selectionRevision = "primary-revision", inputGeneration = "primary"
    var videoEpoch: VideoEpoch?
    var configuredCraftRuntime: Int? = nil
    var injector = FixtureInjector()
    var microphoneIngress = FixtureIngress(), microphoneReceiver = FixtureReceiver()
    var broadcasts = 0
    var selectionEffects = 0, inputPermitChanges = 0, microphoneOwnerChanges = 0
    init(_ catalog: Catalog) { self.catalog = catalog }
    func dockApps() -> [AppInfo] { [] }
    func audioPrivacyReady() -> Bool { true }
    func nativeAudioBindingReady(_ connection: NWConnection, direction: FixtureDirection) -> Bool { true }
    func broadcastList() { broadcasts += 1 }
    func bindScopeChange() { __SCOPE_CALLBACK__ }
    __PRIMARY_LIST__
    __ACTIVATION_DECORATE__
    __PEER_CATALOG__
    __MICROPHONE_CATALOG__
}

struct FixtureRoute { let encrypted = true; let pairedName: String? = "fixture" }
final class FixtureClient { let route = FixtureRoute(); let connection = NWConnection() }
struct FixtureSentry {
    func status(for id: ObjectIdentifier) -> SentryState? { nil }
    func sourceSelectionAdmission(for id: ObjectIdentifier) -> SourceSelectionAdmission? { nil }
}
@MainActor final class Server {
    let sentryAdmission = FixtureSentry()
    var epoch: VideoEpoch?
    struct Admission { let current: VideoEpoch? }
    func currentVideoAdmission(for client: FixtureClient) -> Admission { Admission(current: epoch) }
    func catalog(_ message: StreamMessage) -> WindowList {
        var raw = message.serialized()
        let header = StreamMessage.parseHeader(raw)!
        let client = FixtureClient()
        __SERVER_REENCODE__
        return Wire.decode(WindowList.self, from: Data(raw.dropFirst(StreamMessage.headerLength)))!
    }
}

@main struct WindowScopeCatalogChecks {
    @MainActor static func main() async {
        var checks = 0, failures = 0
        func check(_ ok: Bool, _ label: String) { checks += 1; if !ok { failures += 1; print("FAIL \(label)") } }
        func list(_ message: StreamMessage) -> WindowList { Wire.decode(WindowList.self, from: message.payload)! }
        func epoch(_ generation: String, source: StreamSource = .desktop) -> VideoEpoch {
            VideoEpoch(generation: generation, source: source, geometry: .init(x: 0, y: 0, width: 1512, height: 982), width: 1512, height: 982)
        }
        let a = CGRect(x: 0, y: 0, width: 1512, height: 982), b = CGRect(x: 1512, y: 0, width: 1440, height: 2560)
        Graphics.displays = [1: a, 2: b]
        Graphics.windows = [7: CGRect(x: 601, y: 104, width: 573, height: 707), 8: CGRect(x: 1700, y: 104, width: 573, height: 707), 9: CGRect(x: 1000, y: 104, width: 516, height: 707)]
        let catalog = Catalog()
        let displays = [DisplayInfo(id: 1, name: "A", width: 1512, height: 982, isMain: true, bounds: .init(x: 0, y: 0, width: 1512, height: 982)), DisplayInfo(id: 2, name: "B", width: 1440, height: 2560, isMain: false, bounds: .init(x: 1512, y: 0, width: 1440, height: 2560))]
        catalog.displayInventory.update(displays, signatures: ["A", "B"])
        let revision = catalog.displayInventory.revision!
        Catalog.content = FixtureContent(windows: [7, 8, 9].map { SCWindow(windowID: $0, frame: Graphics.windows[$0]!) })
        var globalChanges = 0
        catalog.onWindowsChanged = { _ in globalChanges += 1 }
        let initialRefresh = await catalog.refreshWindows()
        check(initialRefresh && catalog.infos.map(\.id) == [7, 8, 9], "global source catalog unchanged")
        let coordinator = Coordinator(catalog)
        coordinator.videoEpoch = epoch("primary")
        coordinator.bindScopeChange()
        let snapshot = FixtureInventory(revision: revision, infos: displays)
        let peerA = PeerStreamSession(.init(source: .desktop, generation: "A", epoch: epoch("A"), display: .init(displayID: 1, inventoryID: revision)), snapshot: snapshot)
        let peerB = PeerStreamSession(.init(source: .desktop, generation: "B", epoch: epoch("B"), display: .init(displayID: 2, inventoryID: revision)), snapshot: snapshot)
        let connection = NWConnection()
        check(list(coordinator.listMessage()).moveWindowToSelectedDisplay == 1, "current physical desktop advertises explicit move opt-in")
        check(list(coordinator.listMessage()).activationWindowIDs == [7, 9], "primary candidates include unchanged four-point edge")
        check(list(coordinator.listMessage()).globalWindowFocus == 1, "production catalogs advertise verified exact global focus")
        coordinator.synthetic = true
        check(list(coordinator.listMessage()).globalWindowFocus == nil, "synthetic catalogs cannot advertise exact global focus")
        coordinator.synthetic = false
        coordinator.independentStreamsEnabled = false
        check(list(coordinator.listMessage()).globalWindowFocus == nil, "legacy hosts do not advertise independent desktop focus")
        coordinator.independentStreamsEnabled = true
        check(list(coordinator.peerCatalog(to: connection, lane: peerA)).activationWindowIDs == [7, 9], "peer A own scope")
        check(list(coordinator.peerCatalog(to: connection, lane: peerB)).activationWindowIDs == [8], "peer B replaces primary candidates after decorate")
        let selectedDisplay = peerA.state.display
        peerA.state.display = .init(displayID: 1, inventoryID: UUID())
        check(list(coordinator.peerCatalog(to: connection, lane: peerA)).moveWindowToSelectedDisplay == nil, "stale peer cannot advertise move")
        check(list(coordinator.peerCatalog(to: connection, lane: peerA)).activationWindowIDs == nil, "stale peer selection inventory cannot advertise current snapshot candidates")
        peerA.state.display = selectedDisplay
        check(list(coordinator.peerCatalog(to: connection, lane: peerA)).activationWindowIDs == [7, 9], "matching peer selection inventory restores candidates")
        check(list(coordinator.microphoneCatalog(to: connection)).activationWindowIDs == [7, 9], "microphone early return preserves candidates")
        let epochA = peerA.state.epoch, epochB = peerB.state.epoch
        Graphics.windows[7] = CGRect(x: 1700, y: 104, width: 573, height: 707)
        let movedRefresh = await catalog.refreshWindows()
        check(movedRefresh && globalChanges == 1 && coordinator.broadcasts == 1, "position-only movement publishes metadata, not global list change")
        check(catalog.activationWindowIDs(for: 1, inventoryID: revision) == [9], "moved window removed from A candidates")
        check(catalog.activationWindowIDs(for: 2, inventoryID: revision) == [7, 8], "moved window added to B candidates")
        check(peerA.state.epoch == epochA && peerB.state.epoch == epochB && coordinator.selectionEffects == 0 && coordinator.inputPermitChanges == 0 && coordinator.microphoneOwnerChanges == 0, "movement preserves epochs, input and microphone")
        Graphics.windows[8] = nil
        _ = await catalog.refreshWindows()
        check(catalog.activationWindowIDs(for: 2, inventoryID: revision) == [7], "one vanished frame only removes that candidate")
        let broadcasts = coordinator.broadcasts
        Catalog.content = nil
        let failedRefresh = await catalog.refreshWindows()
        check(!failedRefresh && coordinator.broadcasts == broadcasts && catalog.activationWindowIDs(for: 2, inventoryID: revision) == [7], "failed SC read does not fabricate empty snapshot")
        Catalog.content = FixtureContent(windows: catalog.windows)
        Graphics.windows[7] = nil
        _ = await catalog.refreshWindows()
        check(catalog.activationWindowIDs(for: 2, inventoryID: revision) == [], "known scope with no verified candidate is empty")
        for source in [StreamSource.none, .window(7)] {
            peerB.state.source = source
            let result = list(coordinator.peerCatalog(to: connection, lane: peerB))
            check(result.moveWindowToSelectedDisplay == nil, "non-desktop never advertises move")
            check(result.activationWindowIDs == nil && result.windows.map(\.id) == [7, 8, 9], "non-desktop clears primary hint and preserves global recovery catalog")
        }
        peerB.state.source = .desktop; peerB.state.epoch = nil
        check(list(coordinator.peerCatalog(to: connection, lane: peerB)).activationWindowIDs == nil, "unpresented peer clears candidates")
        var invalid = list(coordinator.listMessage())
        invalid.displayInventoryID = UUID(); coordinator.decorateActivationWindows(&invalid)
        check(invalid.activationWindowIDs == nil && invalid.moveWindowToSelectedDisplay == nil, "inventory mismatch unconfirmed")
        invalid = list(coordinator.listMessage()); invalid.inputGeneration = "different"; coordinator.decorateActivationWindows(&invalid)
        check(invalid.activationWindowIDs == nil && invalid.moveWindowToSelectedDisplay == nil, "generation mismatch unconfirmed")
        let server = Server(), primary = coordinator.listMessage()
        server.epoch = coordinator.videoEpoch
        check(server.catalog(primary).activationWindowIDs == [9], "server matching epoch preserves hint")
        server.epoch = epoch("other")
        let stripped = server.catalog(primary)
        check(stripped.videoEpoch == nil && stripped.activationWindowIDs == nil && stripped.moveWindowToSelectedDisplay == nil && stripped.windows.map(\.id) == [7, 8, 9], "server stripped epoch also strips scope hint")
        let legacy = WindowList(macName: "fixture", windows: catalog.infos, active: .none)
        let data = Wire.encode(legacy), object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        check(object["activationWindowIDs"] == nil && Wire.decode(WindowList.self, from: data)?.activationWindowIDs == nil, "old wire nil remains absent and decodable")
        struct LegacyList: Decodable { let macName: String; let windows: [WindowInfo]; let active: StreamSource }
        check((try? JSONDecoder().decode(LegacyList.self, from: primary.payload))?.windows.map(\.id) == [7, 8, 9], "old decoder ignores optional hint, global windows retained")
        Graphics.displays[2] = b.offsetBy(dx: 10, dy: 0)
        check(catalog.activationWindowIDs(for: 1, inventoryID: revision) == nil, "live topology mismatch unconfirmed")
        print("\(checks - failures) passed, \(failures) failed; actual catalog/peer/server methods with inert OS adapters")
        if failures > 0 { exit(1) }
    }
}
