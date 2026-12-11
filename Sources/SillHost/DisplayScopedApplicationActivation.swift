import Foundation
import CoreGraphics
import StreamProtocol

@MainActor
struct DisplayScopedApplicationActivation<Element> {
    struct Window {
        let id: UInt32
        let pid: Int32
        let frame: CGRect
        var isVisible = true
        var isApplicationWindow = true
    }

    var runningPIDs: () -> [Int32]?
    var windows: () async -> [Window]?
    var axWindowCount: (Int32) -> Int? = { _ in nil }
    var launch: () async -> Int32?
    var resolve: (Window) -> Element?
    var frame: (Window, Element) -> CGRect?
    var move: (Element, CGPoint) -> Bool
    var raise: (Element) -> Bool
    var makeKey: (Element) -> Void
    var activate: (Int32) -> Bool
    var focused: (Element, Int32) -> Bool
    var pause: () async -> Void

    static func valid(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.maxX.isFinite && frame.maxY.isFinite
    }

    func perform(windowID: UInt32?, bounds: CGRect,
                 current: @escaping @MainActor () -> Bool) async -> ApplicationActivationResult.Status {
        guard current() else { return .refused }
        guard Self.valid(bounds) else { return .failed }
        guard let pids = runningPIDs(), pids.count <= 1, pids.allSatisfy({ $0 > 0 }), let before = await windows() else { return .failed }
        guard current() else { return .refused }
        let pid: Int32
        let launched: Bool
        if let existing = pids.first {
            guard runningPIDs() == pids else { return .failed }
            pid = existing
            if windowID == nil, !before.contains(where: { $0.pid == existing && $0.isApplicationWindow }) {
                guard axWindowCount(existing) == 0, current(), runningPIDs() == pids else { return .failed }
                guard let opened = await launch() else { return .failed }
                guard current() else { return .refused }
                guard opened == existing, runningPIDs() == pids else { return .failed }
                launched = true
            } else {
                launched = false
            }
        } else {
            guard windowID == nil, runningPIDs() == [], current() else { return .failed }
            guard let opened = await launch() else { return .failed }
            guard current() else { return .refused }
            guard opened > 0, runningPIDs() == [opened], !before.contains(where: { $0.pid == opened }) else { return .failed }
            pid = opened
            launched = true
        }
        let oldIDs = Set(before.map(\.id))
        for attempt in 0..<16 {
            guard current() else { return .refused }
            guard runningPIDs() == [pid], let snapshot = await windows() else { return .failed }
            guard current() else { return .refused }
            let owned = snapshot.filter { $0.pid == pid && $0.isVisible && Self.valid($0.frame) }
            let candidates = owned.filter { window in
                if let windowID { return window.id == windowID && bounds.contains(window.frame) }
                return launched ? !oldIDs.contains(window.id) : bounds.contains(window.frame)
            }.sorted { a, b in
                let aInside = bounds.contains(a.frame), bInside = bounds.contains(b.frame)
                return aInside == bInside ? a.id < b.id : aInside
            }
            if let window = candidates.first {
                guard let element = resolve(window), current(), runningPIDs() == [pid],
                      let initial = frame(window, element), Self.valid(initial) else { return .failed }
                guard current() else { return .refused }
                if !bounds.contains(initial) {
                    guard launched, !oldIDs.contains(window.id), initial.width <= bounds.width, initial.height <= bounds.height else { return .failed }
                    let origin = CGPoint(x: bounds.midX - initial.width / 2, y: bounds.midY - initial.height / 2)
                    guard current(), runningPIDs() == [pid], frame(window, element) == initial, current() else { return .refused }
                    guard move(element, origin) else { return .failed }
                    for _ in 0..<6 {
                        guard current() else { return .refused }
                        if let live = frame(window, element), Self.valid(live), bounds.contains(live) { break }
                        await pause()
                    }
                }
                func targetIsCurrent() -> Bool {
                    guard current(), runningPIDs() == [pid], let live = frame(window, element),
                          Self.valid(live), bounds.contains(live) else { return false }
                    return current()
                }
                guard targetIsCurrent() else { return current() ? .failed : .refused }
                guard raise(element) else { return .failed }
                guard targetIsCurrent() else { return current() ? .failed : .refused }
                makeKey(element)
                guard targetIsCurrent() else { return current() ? .failed : .refused }
                guard activate(pid) else { return .failed }
                for _ in 0..<6 {
                    guard targetIsCurrent() else { return current() ? .failed : .refused }
                    if focused(element, pid), targetIsCurrent() { return .activated }
                    await pause()
                }
                return current() ? .failed : .refused
            }
            if !launched { return .failed }
            if attempt < 15 { await pause() }
        }
        return .failed
    }
}
