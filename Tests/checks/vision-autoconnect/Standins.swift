import Foundation
import CryptoKit
import Security
import Darwin

enum VisionReleaseTestContext {
    static let isTestBundle = false
    static let usesSceneLifecycle = true
}
enum VisionReleaseRuntimeWriter { static func write() {} }

struct NWInterface: Hashable { let name: String }
enum NWEndpoint: Hashable {
    case service(name: String, type: String, domain: String, interface: NWInterface?)
}
final class NWConnection {
    var cancelled = false
    var stateUpdateHandler: ((Int) -> Void)?
    var pathUpdateHandler: ((Int) -> Void)?
    var viabilityUpdateHandler: ((Bool) -> Void)?
    func cancel() { cancelled = true }
}
struct RemoteIdentity { let fingerprint = DeviceIdentity.fingerprint }
final class RemoteConnector {
    var cancelled = false
    func cancel() { cancelled = true }
}
final class FixtureResource {
    var cancelled = false
    func cancel() { cancelled = true }
}
struct FixtureBrowserLife {
    var rebuildWork: DispatchWorkItem?
    var settleWork: DispatchWorkItem?
}
enum DeviceIdentity {
    static var available = true
    static var fingerprint = Data(repeating: 0x55, count: 32)
    static func existing() -> RemoteIdentity? { available ? RemoteIdentity() : nil }
}
enum UIDevice {
    static let current = UIDeviceValue()
    struct UIDeviceValue { let name = "Fixture Vision" }
}
final class UserDefaults {
    static let standard = UserDefaults()
    var strings: [String: String] = [:]
    func string(forKey key: String) -> String? { strings[key] }
    func set(_ value: String, forKey key: String) { strings[key] = value }
}
final class DispatchWorkItem {
    private let body: () -> Void
    private(set) var cancelled = false
    init(block: @escaping () -> Void) { body = block }
    func cancel() { cancelled = true }
    func performEvenIfCancelled() { body() }
}
final class DispatchQueue {
    static let main = DispatchQueue()
    var scheduled = 0
    var held: [() -> Void] = []
    var hold = false
    var timers: [(DispatchTime, DispatchWorkItem)] = []
    func async(execute: @escaping () -> Void) {
        if self === Self.main || hold { held.append(execute) } else { execute() }
    }
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { scheduled += 1 }
    func asyncAfter(deadline: DispatchTime, execute: DispatchWorkItem) {
        scheduled += 1
        timers.append((deadline, execute))
    }
    func drain() {
        for _ in 0..<1000 {
            guard !held.isEmpty else { return }
            let work = held; held = []; work.forEach { $0() }
        }
        preconditionFailure("Fixture scheduling did not settle")
    }
}
final class HomeDialer {
    /* REAL_DIAL_TYPES */
    static var instances: [HomeDialer] = []
    let targets: [Target]
    let pin: Data?
    var onWinner: ((Winner) -> Void)?
    var onFailed: ((Failed) -> Void)?
    var cancelled = false
    var starts = 0
    private var index = 0
    private var current: NWConnection?
    private var onFallback = false
    private var finished = false
    private var statuses: [Int32] = []
    var dials: [(NWEndpoint, Bool)] = []
    func dial(_ endpoint: NWEndpoint, ipv6Only: Bool, wait: Double) { dials.append((endpoint, ipv6Only)) }
    func finish() { finished = true; onFailed?(Failed(statuses: statuses)) }
    func failCurrent(_ status: Int32? = nil) { ended(NWConnection(), status: status); DispatchQueue.main.drain() }
    /* REAL_DIAL_METHODS */
    init(targets: [Target], pin: Data?, identity: RemoteIdentity, queue: DispatchQueue) {
        self.targets = targets; self.pin = pin
        Self.instances.append(self)
    }
    func start() { starts += 1; dialTarget() }
    func cancel() { cancelled = true }
    func win(_ fingerprint: Data) {
        let target = targets[0]
        onWinner?(Winner(connection: NWConnection(), target: target, endpoint: target.endpoint, fingerprint: fingerprint))
        DispatchQueue.main.drain()
    }
}
/* REAL_ROW */
/* REAL_ASK */

final class FixtureCraftAction { func cancel() {}; func refresh() {} }
final class StreamClient {
    let visionConfiguredCraftAction = FixtureCraftAction()
    func resumeOwnerEnrollment() {}
    func cancelOwnerEnrollment() {}
    // 최초 등록은 별도 전송 계약 검사에서 확인한다. 이 fixture는 기존 저장 신뢰의 수명주기만 실행한다.
    func armOwnerBootstrap() {}
    func startOwnerBootstrap() {}
    func resumeOwnerBootstrapAfterForeground() {}
    func cancelOwnerBootstrap(resumable: Bool = false) {}
    enum PairingPhase: Equatable { case idle, working }
    enum HomeExchange { case answer(PairResult, SymmetricKey?), noAnswer }
    enum Route { case network, remote; var isRemote: Bool { self == .remote } }
    struct Session { var macID: String?; var route: Route; var home: DiscoveryPolicy.HomeTrust?; var bonjourName: String? = nil; var why: DialReason = .automatic }
    /* REAL_RECONNECT */
    static let preferredTrustedMacKey = "Sill.preferredTrustedMacID"
    static let deviceWord = "Apple Vision Pro"
    static let debugBuild = false
    static let keepsLoopback = false
    static let lookingOnNetwork = "looking"
    private var startupAutoConnection: StartupAutoConnection = .unarmed
    private var startupRemoteCheck: DispatchWorkItem?
    private var visionWindowReconnectTarget: VisionStartupTarget?
    var visionCableBootstrap: VisionCableBootstrap<FoundMac>
    var savedMacs: [SavedMac] = []
    var macs: [FoundMac] = []
    var connected = false
    var connection: NWConnection?
    var reconnect: Reconnect?
    var remoteDial: RemoteConnector?
    var pairingDial: RemoteConnector?
    var homeDialer: HomeDialer?
    var homeAsk: HomeAsk?
    var pairing = PairingPhase.idle
    var pairingAttempt = 0
    var appInForeground = true
    var lifecycleObservers: [NSObjectProtocol] = []
    var visionWindowRetired = false
    var browsing = false
    var networkBrowser: FixtureResource?
    var nearbyBrowser: FixtureResource?
    var pathMonitor: FixtureResource?
    var networkLife = FixtureBrowserLife()
    var nearbyLife = FixtureBrowserLife()
    var reconnectCheck: DispatchWorkItem?
    var discoveryRecheck: DispatchWorkItem?
    var settingsExpiry: DispatchWorkItem?
    var menusExpiry: DispatchWorkItem?
    var lingerRender: DispatchWorkItem?
    var pathSignature = "fixture"
    var directWirelessMacs: Set<String> = []
    var moveUnderWay = false
    struct Sightings { var since: [String: Double] = [:]; var leftAt: [String: Double] = [:] }
    var sightings = Sightings(), savedSightings = Sightings()
    var directSince: [String: Double] = [:]
    func dial(_ row: FoundMac, macID: String?, tap: Bool) -> Bool {
        guard let id = macID, let pin = savedMac(id)?.fingerprintData else { return false }
        return dialRow(row, macID: id, trust: .saved(pin: pin), tagNamed: true, tap: tap)
    }
    var measurementStops = 0
    func stopMeasuring() { measurementStops += 1 }
    func admitVisionDisplays(lease: VisionWindowLease?, foreground: Bool) {}
    var visionStartupStarted = true

    var visionTextForeground = false
    let displayView = FixtureDisplay()
    let visionAudio = FixtureAudio()
    var visionDisplaySelection = FixtureSelection()
    func revokeVisionTextDrafts() {}
    func microphoneApplicationActive(_ active: Bool) {}
    func microphoneBackgrounded() {}
    func revokeVisionMacAudioRoutes(foreground: Bool) {}
    func rebuildIfDue(_ kind: FixtureBrowserKind, cameForward: Bool) {}
    enum FixtureBrowserKind { case network, nearby }
    func fixtureBackground() { wentToBackground() }
    func fixtureActive() { cameForward() }
    var localNetworkDenied = false
    var queue = DispatchQueue()
    var session: Session?
    var afterPairingWatch: DispatchWorkItem?
    var pinRefusedRows = Set<String>()
    var status = ""
    var hostName = ""
    var cable = true
    var allowedTestOverride: Bool?
    var reply: PairResult?
    var pendingReply: ((HomeExchange) -> Void)?
    var sentMethods: [String] = []
    var sentCable: [Bool?] = []
    var sessionPins: [Data] = []
    var sessionRows: [FoundMac] = []
    enum DialReason { case launchArgument, automatic, afterPairing, tap, connectRemotely }
    var remoteAttempts: [(String, DialReason)] = []
    var writes = 0
    var identityCalls = 0
    var withdrawals = 0
    init(_ launch: VisionCableBootstrap<FoundMac>.Launch) {
        visionCableBootstrap = VisionCableBootstrap(launch: launch)
    }
    func deviceIdentity() -> RemoteIdentity? { identityCalls += 1; return DeviceIdentity.existing() }
    func savedMac(_ id: String) -> SavedMac? { savedMacs.first { $0.macID == id } }
    func persistSavedMacs() { writes += 1 }
    func displayName(_ id: String) -> String { savedMac(id)?.name ?? "Mac" }
    func cableCheck(_ connection: NWConnection, allowTestOverride: Bool = true) -> DiscoveryPolicy.CableCheck {
        allowedTestOverride = allowTestOverride
        return DiscoveryPolicy.CableCheck(cable: cable, console: "fixture")
    }
    func homeExchange(_ winner: HomeDialer.Winner, identity: RemoteIdentity, deviceName: String, method: String,
                      cable: Bool?, key: ((Data) -> SymmetricKey?)?, done: @escaping (HomeExchange) -> Void) {
        sentMethods.append(method); sentCable.append(cable)
        if let reply { done(.answer(reply, nil)) } else { pendingReply = done }
    }
    func withdrawAsk(at target: HomeDialer.Target, key: Data) { withdrawals += 1 }
    func markNewKey(_ id: String) { savedMacs = SavedMacs.markingNewKey(id, in: savedMacs) ?? savedMacs }
    func updateDiscovery() {}
    func discoveryChanged() { trySavedMacAutoConnect(); considerVisionCableBootstrap() }
    func tearDown(status: String, restartSearch: Bool = true) { self.status = status; connected = false }
    func dialRow(_ row: FoundMac, macID: String?, trust: DiscoveryPolicy.HomeTrust, tagNamed: Bool, tap: Bool = false) -> Bool {
        guard DeviceIdentity.existing() != nil, case .saved(let pin) = trust else { return false }
        sessionPins.append(pin)
        sessionRows.append(row)
        session = Session(macID: macID, route: .network, home: trust)
        connection = NWConnection()
        return true
    }
    func dialSaved(_ macID: String, why: DialReason) {
        remoteAttempts.append((macID, why))
        remoteDial = RemoteConnector()
    }
    func connect(to endpoint: NWEndpoint, name: String, peerToPeer: Bool, macID: String?, trust: DiscoveryPolicy.HomeTrust) {
        if case .saved(let pin) = trust { sessionPins.append(pin) }
        session = Session(macID: macID, route: .network, home: trust)
        connection = NWConnection()
    }
    /* REAL_CLIENT_METHODS */
}

enum PairRequest { static let ask = "ask" }
enum RemoteCopy {
    static func vpnLabel(_ candidate: RemoteDialPolicy.Candidate) -> String? { nil }
    static func dialFailure(_ failure: RemoteDialPolicy.Failure, mac: String, candidate: RemoteDialPolicy.Candidate?, vpnName: String?, device: String) -> String { "inert failure copy" }
}
enum HostConfigDefaults { static let remotePort = 5318 }

enum RemoteTLS { static let dialTimeout = 5 }
final class FixtureLaunchClient {
    var visionDisplaySelection = FixtureSelection()
    func savedMac(_ id: String) -> SavedMac? { transport.savedMac(id) }
    func connectVisionTrustedMac(_ id: String) { calls.append("oneShotTap") }
    var retired = false
    let transport = StreamClient(.ordinary)
    func retireVisionWindow() { transport.retireVisionWindow(); retired = true }
    var disconnects = 0
    func disconnect() { disconnects += 1; transport.disconnect() }
    func admitVisionDisplays(lease: VisionWindowLease?, foreground: Bool) {}
    let visionAudio = FixtureAudio()
    let bootstrap = VisionCableBootstrap<Int>(launch: .cable(.init(pin: Data(repeating: 1, count: 32), service: "fixture")))
    var visionStartupForeground = false {
        didSet { transport.visionStartupForeground = visionStartupForeground }
    }
    var visionStartupStarted = false
    var visionExpectedMacPin: Data? = nil
    var calls: [String] = []
    func startRemote() { calls.append("startRemote") }
    func armSavedMacAutoConnect(targetMacID: String? = nil) {
        calls.append(targetMacID == nil ? "armSavedMacAutoConnect" : "armTargetMacAutoConnect")
        transport.visionDisplaySelection = visionDisplaySelection
        transport.armSavedMacAutoConnect(targetMacID: targetMacID)
    }
    func stopSavedMacAutoConnect() { transport.stopSavedMacAutoConnect() }
    func startBrowsing() { calls.append("startBrowsing") }
    func setVisionPresentationForeground(_ active: Bool) { transport.setVisionPresentationForeground(active) }
    var microphoneScenes: [(VisionWindowLease?, VisionMicrophoneAdmission.Scene)] = []
    func microphoneSceneChanged(lease: VisionWindowLease?, scene: VisionMicrophoneAdmission.Scene) {
        microphoneScenes.append((lease, scene))
    }
    func stopVisionCableBootstrap(_ reason: VisionCableBootstrapReason) { bootstrap.stop(reason) }
}
struct FixtureWindowTarget { let macID: String }
struct FixtureSelection { var lease: VisionWindowLease?; var windowTarget: FixtureWindowTarget? }
final class FixtureDisplay { func setPresentationForeground(_ active: Bool) {} }
final class FixtureAudio { func setForeground(_ active: Bool) {} }
enum VisionMicrophoneAdmission { enum Scene { case active, inactive, background } }
enum ScenePhase { case active, inactive, background }
final class FixtureInput {
    var allowed = true
    func bind(_ client: FixtureLaunchClient) {}
    func releaseAll() {}
}
final class FixtureStats { func attach(to client: FixtureLaunchClient) {} }
final class FixtureControlEvents {
    func claim() {}
    func release() {}
    func setForeground(_ active: Bool) {}
}
final class FixtureControlEnrollment { func restore() {} }
struct FixtureRegistry {
    mutating func claim(_ target: FixtureWindowTarget?, scene: Int, lease: VisionWindowLease, now: TimeInterval) -> Bool { true }
    @discardableResult mutating func release(_ lease: VisionWindowLease) -> Bool { true }
}
final class FixtureAppOwner {
    private static var monitorWindows = FixtureRegistry()
    private let scene = 0
    private var message = ""
    var windowLease: VisionWindowLease?
    var windowOwner: UUID? { windowLease?.window }
    var foreground = false
    private var started = false
    private var expectedPin: Data?
    let client = FixtureLaunchClient()
    let input = FixtureInput()
    let stats = FixtureStats()
    let controlEvents = FixtureControlEvents()
    let controlEnrollment = FixtureControlEnrollment()
    func refresh() {}
    /* REAL_OWNER_METHODS */
}

// The startup fixture does not instantiate the audio graph or shared authority.
enum VisionRemoteAudioStore {
    static let shared = InertAudioRetirement()
    final class InertAudioRetirement {
        func retire(_ client: StreamClient) {}
        func refresh() {}
    }
}
