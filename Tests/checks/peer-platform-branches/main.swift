import Foundation

struct EventKind: RawRepresentable, Hashable {
    let rawValue: Int
    static let leftMouseDown = Self(rawValue: 1), leftMouseUp = Self(rawValue: 2)
    static let rightMouseDown = Self(rawValue: 3), rightMouseUp = Self(rawValue: 4)
    static let mouseMoved = Self(rawValue: 5), leftMouseDragged = Self(rawValue: 6)
    static let rightMouseDragged = Self(rawValue: 7), scrollWheel = Self(rawValue: 22)
    static let tabletProximity = Self(rawValue: 24)
}

enum CGEventMouseSubtype: Int64 { case tabletPoint = 1 }
enum PenEvents { static let deviceID: Int64 = 304 }

struct CGEventField: RawRepresentable, Hashable {
    let rawValue: Int
    init?(rawValue: Int) { self.rawValue = rawValue }
    private init(_ value: Int) { rawValue = value }
    static let mouseEventSubtype = Self(1), tabletProximityEventDeviceID = Self(2)
    static let tabletProximityEventEnterProximity = Self(3), scrollWheelEventScrollPhase = Self(4)
    static let scrollWheelEventMomentumPhase = Self(5), eventSourceUserData = Self(6)
    static let eventSourceUnixProcessID = Self(7)
}

struct CGEvent {
    let type: EventKind
    let fields: [CGEventField: Int64]
    var location = CGPoint(x: 10, y: 10)
    func getIntegerValueField(_ field: CGEventField) -> Int64 { fields[field] ?? 0 }
    static func tapIsEnabled(tap: Bool) -> Bool { tap }
}

enum InputInjector {
    struct ProtectedPointerScope {
        let device: Int
        let epoch: Epoch
        let isCurrent: () -> Bool
        func matches(_ other: Self) -> Bool { device == other.device && epoch == other.epoch }
    }
    struct Epoch: Equatable { let number: Int; var isValid = true }
}

final class PointerFixture {
    static let remoteEventTag: Int64 = 806
    let eventProcess: Int64 = 174
    var tap: Bool? = true
    var isProtected = true
    var localAuthentication: UUID?
    var rows: [[String: Any]]? = [["id": 1]]
    var posted: [Int32] = []
    var selectedWindow = 10
    var selectedPID: Int32 = 2
    var chosenLaunch = Date(timeIntervalSince1970: 100)
    var stale = false
    var onVerify: () -> Void = {}
    struct PointerTarget {
        let scope: InputInjector.ProtectedPointerScope
        let window: Int
        let pid: Int32
        let launched: Date
    }
    var pointerTargets: [Int: PointerTarget] = [:]
    var scrollHandoff: PointerTarget?
    func verify() -> Bool { onVerify(); return true }
    func currentLocalAuthenticationChallenge() -> UUID? { localAuthentication }
    func pointerTarget(at point: CGPoint, rows: [[String: Any]], scope: InputInjector.ProtectedPointerScope,
                       held: PointerTarget?) -> PointerTarget? {
        guard !rows.isEmpty else { return nil }
        if let held {
            guard held.window == selectedWindow, held.pid == selectedPID, held.launched == chosenLaunch else { return nil }
        }
        return .init(scope: scope, window: selectedWindow, pid: selectedPID, launched: chosenLaunch)
    }
    // @POINTER@

    func scope(_ device: Int = 1, epoch: Int = 1) -> InputInjector.ProtectedPointerScope {
        .init(device: device, epoch: .init(number: epoch), isCurrent: { !self.stale })
    }
    func post(_ kind: EventKind, as scope: InputInjector.ProtectedPointerScope? = nil,
              _ overrides: [CGEventField: Int64] = [:]) -> Bool {
        let fields = [CGEventField.eventSourceUserData: Self.remoteEventTag, .eventSourceUnixProcessID: eventProcess]
            .merging(overrides) { _, new in new }
        return postProtectedPointer(.init(type: kind, fields: fields), scope: scope ?? self.scope())
    }
    func proximity(_ entering: Bool, _ scope: InputInjector.ProtectedPointerScope? = nil,
                   device: Int64 = PenEvents.deviceID) -> Bool {
        post(.tabletProximity, as: scope, [.tabletProximityEventDeviceID: device,
                                         .tabletProximityEventEnterProximity: entering ? 1 : 0])
    }
    func point(_ kind: EventKind, _ scope: InputInjector.ProtectedPointerScope? = nil) -> Bool {
        post(kind, as: scope, [.mouseEventSubtype: CGEventMouseSubtype.tabletPoint.rawValue])
    }
    func gesture(_ kind: Int64, _ phase: Int64, _ scope: InputInjector.ProtectedPointerScope? = nil) -> Bool {
        post(.init(rawValue: 29), as: scope, [CGEventField(rawValue: 110)!: kind, CGEventField(rawValue: 132)!: phase])
    }
}

final class SCShareableContent: @unchecked Sendable {
    enum Plan: Sendable { case immediate, never, late }
    nonisolated(unsafe) static var plan = Plan.immediate
    nonisolated(unsafe) static var calls = 0
    static func getExcludingDesktopWindows(_ excluding: Bool, onScreenWindowsOnly onScreen: Bool,
                                          _ completion: @escaping @Sendable (SCShareableContent?, Error?) -> Void) {
        calls += 1
        switch plan {
        case .immediate: completion(SCShareableContent(), nil); completion(nil, nil)
        case .never: break
        case .late: DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { completion(SCShareableContent(), nil) }
        }
    }
}

enum WindowCatalogFixture {
    nonisolated(unsafe) static var screenless = false
    // @ENUMERATE@
}

func dimensions(points: CGSize, knob requested: CGFloat, backing: Float, software: Bool) -> CGSize {
    let quality = (captureScale: requested, unused: 0)
    let filter = (pointPixelScale: backing, unused: 0)
    // @PIXELS@
    return .init(width: pixels(points.width), height: pixels(points.height))
}

@main enum Check {
    static func main() async {
        var checks = 0
        func need(_ value: Bool, _ label: String) {
            precondition(value, label)
            checks += 1
        }
        let p = PointerFixture()
        need(!p.point(.leftMouseDown), "pen tip starts only after proximity")
        need(!p.proximity(true, device: 900), "unrelated tablet events are not carried")
        need(p.proximity(true), "verified pen enters")
        need(p.point(.mouseMoved), "pen hover stays targeted")
        need(!p.point(.leftMouseDown, p.scope(2)), "a different session cannot own the pen tip")
        p.selectedWindow = 11
        need(!p.point(.leftMouseDown), "the pen tip does not switch windows after proximity")
        p.selectedWindow = 10
        need(p.point(.leftMouseDown), "pen tip attaches to the held target")
        need(p.point(.leftMouseDragged), "same-scope drag stays on the target")
        need(!p.proximity(false), "proximity cannot leave before tip release")
        p.stale = true
        need(!p.point(.leftMouseDragged), "stale target stops continued pen movement")
        need(p.point(.leftMouseUp), "held tip can clean up after scope expires")
        need(p.proximity(false), "held proximity can clean up after scope expires")
        need(p.pointerTargets.isEmpty, "both completed pen holds retire")
        p.stale = false
        need(p.gesture(8, 1), "magnify starts and holds")
        need(!p.gesture(5, 1, p.scope(2)), "rotate cannot inherit a different session's hold")
        need(p.gesture(5, 1), "matching rotate uses the same target")
        need(!p.gesture(8, 2, p.scope(epoch: 2)), "a new epoch does not inherit gesture updates")
        p.localAuthentication = UUID()
        need(!p.gesture(5, 2), "local authentication pauses remote gestures")
        p.localAuthentication = nil
        need(p.gesture(5, 4) && p.gesture(8, 4), "each gesture ends its own hold")
        need(p.pointerTargets.isEmpty && p.posted == Array(repeating: 2, count: 10),
             "only validated input reaches the inert receiver")
        p.tap = false
        need(!p.proximity(true), "an unavailable input filter stops pen dispatch")
        p.tap = true
        p.onVerify = { p.stale = true }
        need(!p.gesture(8, 1), "scope is rechecked at dispatch after verification")
        need(p.pointerTargets.isEmpty && p.posted.count == 10, "failed admission leaves no hold and no recorded event")

        let size = CGSize(width: 501, height: 307)
        need(dimensions(points: size, knob: 2, backing: 1, software: false) == CGSize(width: 500, height: 306),
             "peer sizing uses display backing and even pixels")
        need(dimensions(points: size, knob: 2, backing: 2, software: false) == CGSize(width: 1002, height: 614),
             "native capture retains requested retina sizing")
        need(dimensions(points: size, knob: 2, backing: 2, software: true) == CGSize(width: 500, height: 306),
             "software scale stays capped")
        need(dimensions(points: CGSize(width: 1, height: 50_000), knob: 1, backing: 0, software: false)
             == CGSize(width: 2, height: 16384), "invalid scale and extreme sizes remain bounded")
        let t: TimeInterval = 0.03
        WindowCatalogFixture.screenless = true
        let skipped = await WindowCatalogFixture.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: t)
        need(skipped == nil && SCShareableContent.calls == 0, "screenless mode never enumerates")
        WindowCatalogFixture.screenless = false
        let ready = await WindowCatalogFixture.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: t)
        need(ready != nil && SCShareableContent.calls == 1, "first result wins duplicate callbacks")
        SCShareableContent.plan = .never
        let missing = await WindowCatalogFixture.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: t)
        need(missing == nil && SCShareableContent.calls == 2, "a missing answer releases capture preparation")
        SCShareableContent.plan = .late
        let late = await WindowCatalogFixture.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: t)
        need(late == nil && SCShareableContent.calls == 3, "timeout wins a delayed answer")
        try? await Task.sleep(nanoseconds: 150_000_000)
        print("PASS \(checks) peer pen, gesture, capture-sizing and time-bound checks; no OS input or screen capture")
    }
}
