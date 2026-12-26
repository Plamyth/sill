import Foundation
import CoreGraphics
import StreamProtocol

typealias pid_t = Int32
final class NWConnection {
    enum State { case ready, cancelled }
    var state = State.ready
}
struct Route { var encrypted = true; var fingerprint: Data? = Data([1]) }
final class Remote { var paired = true; func isPaired(_ fingerprint: Data) -> Bool { paired } }
@MainActor final class SessionLock {
    static let shared = SessionLock()
    var allowed = true
    var unlocked: Bool { allowed }
}
@MainActor final class NSRunningApplication {
    static var apps: [NSRunningApplication] = []
    var bundleIdentifier: String? = "com.example.app"
    var processIdentifier: pid_t = 42
    var isTerminated = false
    var success = true
    var activations = 0
    var onActivate: (() -> Void)?
    func activate(options: [Int]) -> Bool { activations += 1; onActivate?(); return success }
    static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] {
        apps.filter { $0.bundleIdentifier == id }
    }
}
@MainActor final class NSWorkspace {
    final class OpenConfiguration { var activates = true }
    static let shared = NSWorkspace()
    var callbacks: [(NSRunningApplication?, Error?) -> Void] = []
    var opens = 0
    var installed = true
    var onLookup: (() -> Void)?
    func urlForApplication(withBundleIdentifier id: String) -> URL? {
        onLookup?()
        return installed ? URL(fileURLWithPath: "/inert/app") : nil
    }
    func openApplication(at url: URL, configuration: OpenConfiguration, completionHandler: @escaping (NSRunningApplication?, Error?) -> Void) {
        precondition(!configuration.activates)
        opens += 1; callbacks.append(completionHandler)
    }
}
struct Owner { var bundleIdentifier = "com.example.app"; var processID: pid_t = 42 }
final class Window {
    var owningApplication: Owner? = Owner()
    var isOnScreen = true
    var frame = CGRect(x: 700, y: 20, width: 400, height: 300)
}
final class AXUIElement {}
@MainActor final class WindowSizer {
    static var liveFrame: CGRect? = CGRect(x: 20, y: 20, width: 400, height: 300)
    static var onLiveRead: (() -> Void)?
    static func liveBounds(of id: UInt32) -> CGRect? { onLiveRead?(); return liveFrame }
    static var raised = 0, keyed = 0
    static var raiseSuccess = true
    static var onRaise: (() -> Void)?
    var onResolve: (() -> Void)?
    var resolvable = true
    func element(for window: Window, input: Bool) -> AXUIElement? {
        precondition(input); onResolve?(); return resolvable ? AXUIElement() : nil
    }
    static func raise(_ element: AXUIElement) -> Bool { raised += 1; onRaise?(); return raiseSuccess }
    static func makeKey(_ element: AXUIElement) { keyed += 1 }
}
struct Bundle { static let main = Bundle(); var bundleIdentifier: String? { "com.example.host" } }
struct ActivationInventory {
    var revision: UUID? = UUID()
    var infos = [DisplayInfo(id: 1, name: "physical", width: 640, height: 480, isMain: true,
                            bounds: DisplayBounds(x: 0, y: 0, width: 640, height: 480))]
}
struct ActivationDisplay { var frame = CGRect(x: 0, y: 0, width: 640, height: 480) }
func CGDisplayBounds(_ id: UInt32) -> CGRect { CGRect(x: 0, y: 0, width: 640, height: 480) }
@MainActor final class NativeDisplayApplicationActivation {
    static var calls = 0
    static var result: ApplicationActivationResult.Status = .activated
    static var lastBounds: CGRect?
    init(bundleID: String, sizer: WindowSizer, displayMembership: ((CGRect, CGRect) -> Bool)? = nil, displayFrames: (() -> [UInt32: CGRect]?)? = nil) {}
    func perform(_ request: ActivateApplication, bounds: CGRect, current: @escaping @MainActor () -> Bool) async -> ApplicationActivationResult.Status {
        guard current() else { return .refused }
        Self.calls += 1
        Self.lastBounds = bounds
        return Self.result
    }
}
final class WindowCatalog {
    var displayInventory = ActivationInventory()
    var nativeDisplay: ActivationDisplay? = ActivationDisplay()
    var physicalFrames: [UInt32: CGRect]? = [1: CGRect(x: 0, y: 0, width: 640, height: 480)]
    func display(id: UInt32) -> ActivationDisplay? { nativeDisplay }
    func activationDisplayFrames(inventoryID: UUID?) -> [UInt32: CGRect]? {
        guard inventoryID == displayInventory.revision, let nativeDisplay else { return nil }
        return physicalFrames
    }
    static let ownPID: pid_t = 99
    var windows: [UInt32: Window] = [12: Window()]
    func window(id: UInt32) -> Window? { windows[id] }
    static func isPrivateApplication(_ bundleID: String) -> Bool { bundleID == "com.openai.sky.CUAService" }
}
@MainActor final class Lane {
    struct State { var pending: UUID?; var display: DisplaySelection? }
    var state = State()
    var source = StreamSource.desktop
    var epoch: VideoEpoch? = VideoEpoch(generation: "scope", source: .desktop,
        geometry: .init(x: 0, y: 0, width: 640, height: 480), width: 640, height: 480)
    var generation = "scope"
    var incarnation = UUID()
    var isClosed = false
    var rectReady = true
    var hasPendingLaunch = false
    var selectionRevision = "unchanged"
    var displayID: UInt32? = 1
    var currentDisplayID: UInt32? { displayID }
    func inputRect(generation: String?, epoch: UUID?) -> Int? {
        rectReady && generation == self.generation && epoch != nil && epoch == self.epoch?.id ? 1 : nil
    }
}
final class Server {
    var current = true
    var sent: [ApplicationActivationResult] = []
    let sentryAdmission = SentryAdmission()
    func connectionIsCurrent(_ connection: NWConnection) -> Bool { current }
    func send(_ message: StreamMessage, to connection: NWConnection) {
        precondition(message.kind == .applicationActivationResult && message.payload.count <= 4096)
        sent.append(Wire.decode(ApplicationActivationResult.self, from: message.payload)!)
    }
}
@MainActor final class Coordinator {
    var shuttingDown = false, synthetic = false, independentStreamsEnabled = true, switching = false
    var active = StreamSource.desktop
    var inputGeneration = "scope"
    var videoEpoch: VideoEpoch?
    var pendingLaunch: UUID?
    var selectionRevision = "unchanged"
    var peerStreams: [ObjectIdentifier: Lane] = [:]
    var connections: [ObjectIdentifier: NWConnection] = [:]
    var routes: [ObjectIdentifier: Route] = [:]
    var inputFence = SourceInputFence<ObjectIdentifier>()
    let server = Server()
    var remote: Remote? = Remote()
    let catalog = WindowCatalog()
    let sizer = WindowSizer()
    var applicationActivation = ApplicationActivationController<ObjectIdentifier>()
    var tablets = Set<ObjectIdentifier>()
    var workHeld = false
    func isWorkScreen(_ info: DisplayInfo) -> Bool { workHeld && info.role == "ipadExtendedDesktop" && info.isMain }
    __PRODUCTION_ACTIVATION__

    func send(_ request: ActivateApplication, connection: NWConnection) {
        activateApplication(StreamMessage(kind: .activateApplication, timestamp: 0, isKeyframe: false, payload: Wire.encode(request)), from: connection)
    }
    func sendRaw(_ bytes: Data, connection: NWConnection) {
        activateApplication(StreamMessage(kind: .activateApplication, timestamp: 0, isKeyframe: false, payload: bytes), from: connection)
    }
}

@main struct CoordinatorChecks {
    @MainActor static func main() async {
        func setup(idle: Bool = false, legacy: Bool = false) -> (Coordinator, NWConnection, Lane, ActivateApplication, NSRunningApplication) {
            let host = Coordinator(), connection = NWConnection(), lane = Lane(), app = NSRunningApplication()
            let id = ObjectIdentifier(connection)
            host.connections[id] = connection; host.routes[id] = Route(); host.peerStreams[id] = lane
            host.videoEpoch = lane.epoch
            if idle { lane.source = .none; lane.epoch = nil; host.active = .none; host.videoEpoch = nil }
            if legacy {
                host.independentStreamsEnabled = false
                precondition(host.inputFence.join(id, source: host.active, switching: false))
                host.inputFence.negotiate(id, supportsScoped: true)
            } else { precondition(!host.inputFence.contains(id)) }
            SessionLock.shared.allowed = true
            NSWorkspace.shared.callbacks = []; NSWorkspace.shared.opens = 0; NSWorkspace.shared.installed = true; NSWorkspace.shared.onLookup = nil
            NSRunningApplication.apps = [app]
            WindowSizer.raised = 0; WindowSizer.keyed = 0; WindowSizer.raiseSuccess = true; WindowSizer.onRaise = nil
            WindowSizer.liveFrame = CGRect(x: 20, y: 20, width: 400, height: 300); WindowSizer.onLiveRead = nil
            NativeDisplayApplicationActivation.calls = 0; NativeDisplayApplicationActivation.result = .activated
            return (host, connection, lane, ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: lane.generation, videoEpoch: lane.epoch?.id), app)
        }
        func settle(_ app: NSRunningApplication?) async {
            if !NSWorkspace.shared.callbacks.isEmpty { NSWorkspace.shared.callbacks.removeFirst()(app, nil) }
            for _ in 0..<20 { await Task.yield() }
        }
        if CommandLine.arguments.contains("--global-window-focus") {
            var checks = 0, failures = 0
            func check(_ value: Bool, _ label: String) { checks += 1; if !value { failures += 1; print("FAIL " + label) } }
            for status in [ApplicationActivationResult.Status.activated, .failed, .refused] {
                let (host, connection, lane, original, app) = setup()
                var request = original; request.windowID = 12
                let epoch = lane.epoch, source = lane.source
                NativeDisplayApplicationActivation.calls = 0; NativeDisplayApplicationActivation.result = status
                host.send(request, connection: connection); await settle(app)
                check(NativeDisplayApplicationActivation.calls == 1 && host.server.sent.last?.status == status, "exact global result comes from verified Native focus " + status.rawValue)
                check(NSWorkspace.shared.opens == 0 && lane.epoch == epoch && lane.source == source && lane.displayID == 1, "exact global focus preserves capture and never reopens application")
            }
            for state in ["other physical display", "minimized known frame", "unknown frame", "off all displays", "tied displays", "inventory changed", "window moved display"] {
                let (host, connection, lane, original, app) = setup()
                var request = original; request.windowID = 12
                let a = CGRect(x: 0, y: 0, width: 640, height: 480), b = CGRect(x: 640, y: 0, width: 640, height: 480)
                host.catalog.physicalFrames = [1: a, 2: b]
                WindowSizer.liveFrame = CGRect(x: 700, y: 20, width: 400, height: 300)
                if state == "minimized known frame" { WindowSizer.liveFrame = nil; host.catalog.windows[12]?.isOnScreen = false }
                if state == "unknown frame" { WindowSizer.liveFrame = nil }
                if state == "off all displays" { WindowSizer.liveFrame = CGRect(x: 2000, y: 20, width: 100, height: 100) }
                if state == "tied displays" { WindowSizer.liveFrame = CGRect(x: 590, y: 20, width: 100, height: 100) }
                host.send(request, connection: connection)
                if state == "inventory changed" { host.catalog.displayInventory.revision = UUID() }
                if state == "window moved display" { WindowSizer.liveFrame = CGRect(x: 20, y: 20, width: 400, height: 300) }
                await settle(app)
                let success = state == "other physical display" || state == "minimized known frame"
                check((host.server.sent.last?.status == .activated) == success && NativeDisplayApplicationActivation.calls == (success ? 1 : 0), "global physical target admission " + state)
                if success { check(NativeDisplayApplicationActivation.lastBounds == b && lane.displayID == 1, "actual focus display differs from unchanged capture display") }
                check(NSWorkspace.shared.opens == 0 && app.activations == 0 && lane.source == .desktop, "global target never reopens or changes capture " + state)
            }
            NativeDisplayApplicationActivation.result = .activated
            for context in ["legacy", "window", "known virtual"] {
                let (host, connection, lane, original, app) = setup(legacy: context == "legacy")
                var request = original; request.windowID = 12
                WindowSizer.liveFrame = nil
                if context == "window" {
                    lane.source = .window(77)
                    lane.epoch = VideoEpoch(generation: lane.generation, source: lane.source, geometry: .init(x: 0, y: 0, width: 640, height: 480), width: 640, height: 480)
                    request.videoEpoch = lane.epoch?.id
                }
                if context == "known virtual" {
                    lane.state.display = .init(displayID: 1, inventoryID: host.catalog.displayInventory.revision!)
                    host.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop"
                }
                host.send(request, connection: connection); await settle(app)
                check(host.server.sent.last?.status == .activated && NativeDisplayApplicationActivation.calls == 0 && app.activations == 1, "existing non-desktop/legacy/virtual focus behavior preserved " + context)
            }
            print("\(checks - failures) passed, \(failures) failed; exact global routing; inert adapters")
            if failures > 0 { exit(1) }
            return
        }
        for legacy in [false, true] {
            for idle in [false, true] {
                let (host, connection, lane, request, app) = setup(idle: idle, legacy: legacy)
                let other = Lane(); other.source = .window(90)
                other.epoch = VideoEpoch(generation: other.generation, source: other.source, geometry: .init(x: 0, y: 0, width: 640, height: 480), width: 640, height: 480)
                let otherPeer = NWConnection(); host.peerStreams[ObjectIdentifier(otherPeer)] = other
                let epoch = lane.epoch, otherEpoch = other.epoch, revision = lane.selectionRevision, source = lane.source
                host.send(request, connection: connection); await settle(app)
                precondition(host.server.sent.last?.status == .activated && app.activations == 1)
                precondition(lane.source == source && lane.epoch == epoch && lane.selectionRevision == revision && lane.displayID == 1)
                precondition(other.source == .window(90) && other.epoch == otherEpoch && host.pendingLaunch == nil)
                precondition(host.selectionRevision == "unchanged")
            }
        }
        for idle in [false, true] {
            let (host, connection, lane, request, app) = setup(idle: idle)
            let id = ObjectIdentifier(connection)
            host.server.sentryAdmission.configure(latched: true, persistenceHealthy: true)
            host.server.sentryAdmission.register(id, externalRoute: false)
            host.server.sentryAdmission.admit(id)
            host.server.sentryAdmission.capture(lane.epoch?.id, for: id)
            host.server.sentryAdmission.update(verified: true, persistenceHealthy: true, reason: nil)
            host.send(request, connection: connection); await settle(app)
            precondition(app.activations == 1 && host.server.sent.last?.status == .activated)
        }
        for idle in [false, true] {
            let (host, connection, lane, request, app) = setup(idle: idle)
            lane.hasPendingLaunch = true
            host.send(request, connection: connection)
            precondition(NSWorkspace.shared.opens == 0 && app.activations == 0 && host.server.sent.last?.status == .refused)
            lane.hasPendingLaunch = false
            var own = request; own.requestID = UUID(); own.bundleID = "com.example.host"
            host.send(own, connection: connection)
            precondition(NSWorkspace.shared.opens == 0 && host.server.sent.last?.status == .refused)
            own.requestID = UUID(); own.bundleID = request.bundleID
            host.send(own, connection: connection); app.processIdentifier = WindowCatalog.ownPID
            await settle(app)
            precondition(app.activations == 0 && host.server.sent.last?.status == .refused)
        }
        do {
            let (host, connection, _, request, app) = setup()
            host.applicationActivation = ApplicationActivationController<ObjectIdentifier>(timeout: .milliseconds(20))
            NSWorkspace.shared.onLookup = { Thread.sleep(forTimeInterval: 0.04) }
            host.send(request, connection: connection)
            precondition(NSWorkspace.shared.opens == 0 && app.activations == 0, "deadline after lookup must stop initial OS open")
            precondition(host.server.sent.last?.status == .failed)
        }
        do {
            let (host, connection, _, original, app) = setup()
            host.applicationActivation = ApplicationActivationController<ObjectIdentifier>(timeout: .milliseconds(20))
            WindowSizer.onLiveRead = { Thread.sleep(forTimeInterval: 0.04) }
            var request = original; request.windowID = 12
            host.send(request, connection: connection); await settle(app)
            precondition(app.activations == 0 && WindowSizer.raised == 0 && WindowSizer.keyed == 0)
            precondition(host.server.sent.last?.status == .failed)
        }
        let cases: [(String, (Coordinator, NWConnection, Lane) -> Void)] = [
            ("stale connection", { h, _, _ in h.server.current = false }),
            ("replaced connection", { h, c, _ in h.connections[ObjectIdentifier(c)] = NWConnection() }),
            ("not ready", { _, c, _ in c.state = .cancelled }),
            ("unpaired", { h, _, _ in h.remote?.paired = false }),
            ("cleartext", { h, c, _ in h.routes[ObjectIdentifier(c)]?.encrypted = false }),
            ("missing fingerprint", { h, c, _ in h.routes[ObjectIdentifier(c)]?.fingerprint = nil }),
            ("locked", { _, _, _ in SessionLock.shared.allowed = false }),
            ("closed lane", { _, _, l in l.isClosed = true }),
            ("old launch started", { _, _, l in l.hasPendingLaunch = true }),
            ("stale generation", { _, _, l in l.generation = "new" }),
            ("stale epoch", { _, _, l in l.epoch = nil }),
            ("capture not ready", { _, _, l in l.rectReady = false }),
            ("Sentry refused", { h, _, _ in h.server.sentryAdmission.configure(latched: true, persistenceHealthy: false) })
        ]
        for (label, mutate) in cases {
            let (host, connection, lane, request, app) = setup()
            mutate(host, connection, lane); host.send(request, connection: connection)
            precondition(NSWorkspace.shared.opens == 0 && app.activations == 0 && host.server.sent.allSatisfy { $0.status == .refused }, label)
            let (delayed, c, l, r, a) = setup()
            delayed.send(r, connection: c); mutate(delayed, c, l); await settle(a)
            precondition(a.activations == 0, "delayed " + label)
        }
        for replacement in [false, true] {
            let (host, connection, lane, request, app) = setup()
            host.send(request, connection: connection)
            if replacement {
                let next = Lane(); next.incarnation = lane.incarnation; next.epoch = lane.epoch
                host.peerStreams[ObjectIdentifier(connection)] = next
            } else { lane.incarnation = UUID() }
            await settle(app)
            precondition(app.activations == 0 && host.server.sent.last?.status == .refused)
        }
        for legacy in [false, true] {
            let (host, connection, lane, request, app) = setup(idle: true, legacy: legacy)
            if legacy { host.pendingLaunch = UUID() } else { lane.state.pending = UUID() }
            host.send(request, connection: connection)
            precondition(NSWorkspace.shared.opens == 0 && app.activations == 0)
        }
        for action in ["exact", "foreign", "gone", "duplicate PID", "stale callback", "resolve revoke", "activate revoke", "raise revoke", "activate false", "raise false"] {
            let (host, connection, lane, original, app) = setup()
            lane.source = .window(77)
            lane.epoch = VideoEpoch(generation: lane.generation, source: lane.source, geometry: .init(x: 0, y: 0, width: 640, height: 480), width: 640, height: 480)
            host.videoEpoch = lane.epoch
            var request = original; request.videoEpoch = lane.epoch?.id; request.windowID = 12
            switch action {
            case "foreign": host.catalog.windows[12]?.owningApplication?.bundleIdentifier = "other"
            case "gone": host.catalog.windows.removeAll()
            case "duplicate PID": NSRunningApplication.apps.append(NSRunningApplication())
            case "resolve revoke": host.sizer.onResolve = { SessionLock.shared.allowed = false }
            case "activate revoke": app.onActivate = { SessionLock.shared.allowed = false }
            case "raise revoke": WindowSizer.onRaise = { SessionLock.shared.allowed = false }
            case "activate false": app.success = false
            case "raise false": WindowSizer.raiseSuccess = false
            default: break
            }
            host.send(request, connection: connection)
            if !NSWorkspace.shared.callbacks.isEmpty {
                if action == "stale callback" { host.catalog.windows.removeAll() }
                await settle(app)
            }
            if action == "exact" {
                precondition(app.activations == 1 && WindowSizer.raised == 1 && WindowSizer.keyed == 1 && host.server.sent.last?.status == .activated)
            } else {
                precondition(WindowSizer.keyed == 0 && host.server.sent.last?.status != .activated, action)
            }
            precondition(lane.source == .window(77) && lane.epoch == host.videoEpoch && lane.selectionRevision == "unchanged")
        }
        do {
            let (host, connection, _, request, app) = setup()
            host.send(request, connection: connection)
            host.applicationActivation.disconnect(ObjectIdentifier(connection))
            await settle(app)
            precondition(app.activations == 0)
        }
        do {
            let (host, connection, _, request, app) = setup()
            host.send(request, connection: connection); await settle(nil)
            precondition(app.activations == 0 && host.server.sent.last?.status == .failed)
            host.sendRaw(Data(repeating: 0, count: 4097), connection: connection)
            host.sendRaw(Data("{".utf8), connection: connection)
            precondition(NSWorkspace.shared.opens == 1)
        }
        let scopeCases: [(String, (Coordinator, NWConnection, Lane, inout ActivateApplication) -> Void)] = [
            ("valid", { _, _, _, _ in }),
            ("work screen", { h, c, _, r in
                h.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop"
                h.workHeld = true; h.tablets.insert(ObjectIdentifier(c)); r.moveWindowToSelectedDisplay = true
            }),
            ("other device", { h, _, _, r in
                h.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop"
                h.workHeld = true; r.moveWindowToSelectedDisplay = true
            }),
            ("resting display", { h, c, _, r in
                h.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop"
                h.tablets.insert(ObjectIdentifier(c)); r.moveWindowToSelectedDisplay = true
            }),
            ("other virtual display", { h, c, _, r in
                h.catalog.displayInventory.infos[0].role = "sillVirtualDesktop"
                h.workHeld = true; h.tablets.insert(ObjectIdentifier(c)); r.moveWindowToSelectedDisplay = true
            }),
            ("wrong display", { _, _, _, r in r.displayID = 2 }),
            ("old inventory", { _, _, _, r in r.displayInventoryID = UUID() }),
            ("partial pair", { _, _, _, r in r.displayInventoryID = nil }),
            ("none", { _, _, l, _ in l.source = .none; l.epoch = nil }),
            ("window", { _, _, l, _ in l.source = .window(12) }),
            ("pending", { _, _, l, _ in l.state.pending = UUID() }),
            ("virtual", { h, _, _, _ in h.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop" }),
            ("no geometry", { h, _, _, _ in h.catalog.displayInventory.infos[0].bounds = nil }),
            ("stale geometry", { h, _, _, _ in h.catalog.displayInventory.infos[0].bounds?.x = 10 }),
            ("duplicate display", { h, _, _, _ in h.catalog.displayInventory.infos.append(h.catalog.displayInventory.infos[0]) }),
            ("topology invalid", { h, _, _, _ in h.catalog.nativeDisplay = nil }),
            ("peer display changed", { _, _, l, _ in l.displayID = 2 }),
            ("peer inventory changed", { _, _, l, _ in l.state.display?.inventoryID = UUID() }),
            ("legacy", { h, c, _, _ in h.independentStreamsEnabled = false; _ = h.inputFence.join(ObjectIdentifier(c), source: .desktop, switching: false) })
        ]
        for (label, mutate) in scopeCases {
            let (h, c, l, original, app) = setup()
            var request = original
            request.displayID = 1; request.displayInventoryID = h.catalog.displayInventory.revision
            l.state.display = DisplaySelection(displayID: 1, inventoryID: request.displayInventoryID!)
            NativeDisplayApplicationActivation.calls = 0
            mutate(h, c, l, &request)
            let epoch = l.epoch, revision = l.selectionRevision, source = l.source
            h.send(request, connection: c)
            for _ in 0..<20 { await Task.yield() }
            if label == "valid" || label == "work screen" {
                precondition(NativeDisplayApplicationActivation.calls == 1 && h.server.sent.last?.status == .activated)
            } else {
                precondition(NativeDisplayApplicationActivation.calls == 0 && h.server.sent.allSatisfy { $0.status != .activated }, label)
            }
            precondition(NSWorkspace.shared.opens == 0 && app.activations == 0 && l.epoch == epoch && l.selectionRevision == revision && l.source == source)
        }
        do {
            let (h, c, l, original, _) = setup()
            var r = original; r.displayID = 1; r.displayInventoryID = h.catalog.displayInventory.revision
            l.state.display = DisplaySelection(displayID: 1, inventoryID: r.displayInventoryID!)
            NativeDisplayApplicationActivation.calls = 0
            h.send(r, connection: c)
            l.state.pending = UUID()
            for _ in 0..<20 { await Task.yield() }
            precondition(NativeDisplayApplicationActivation.calls == 0 && h.server.sent.last?.status == .refused)
        }
        print("PASS extracted scoped peer admission and asynchronous revocation; native effects replaced by inert adapter")
        print("NOTE legacy scope branches use a counterfactual isolated mode; production independentStreamsEnabled is always true for nonsynthetic hosts, so these are not legacy runtime acceptance")
        print("PASS extracted production coordinator activation/current/window functions; isolated authority/workspace/capture fakes, actual OS effects 0; production TLS acceptance not claimed")
    }
}
