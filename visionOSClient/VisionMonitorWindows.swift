import Foundation

/// Accessed only by MainActor sessions. Leases identify closes, targets identify displays.
struct VisionMonitorWindows {
    typealias Target = VisionDisplaySelection.WindowTarget
    enum SceneID: String, CaseIterable {
        case primary = "mac", left = "mac-left", right = "mac-right"
        case above = "mac-above", below = "mac-below"
        init(_ direction: VisionSpatialMonitorLayout.Direction?) {
            switch direction {
            case .left: self = .left
            case .right: self = .right
            case .above: self = .above
            case .below: self = .below
            case nil: self = .primary
            }
        }
    }
    private struct Entry {
        let lease: VisionWindowLease
        let scene: SceneID
        var target: Target?
    }
    private struct Pending {
        let target: Target
        let scene: SceneID
        let at: TimeInterval
    }
    private var windows: [UUID: Entry] = [:]
    private var pending: [Target: Pending] = [:]

    private mutating func expire(_ now: TimeInterval) {
        pending = pending.filter { now >= $0.value.at && now - $0.value.at < 15 }
    }
    mutating func contains(_ target: Target, except lease: VisionWindowLease? = nil, now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0 else { return true }
        expire(now)
        return pending[target] != nil || windows.values.contains { $0.lease != lease && $0.target == target }
    }
    mutating func reserve(_ target: Target, scene: SceneID, now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, target.openingID != nil else { return false }
        expire(now)
        guard !contains(target, now: now) else { return false }
        pending[target] = Pending(target: target, scene: scene, at: now)
        return true
    }
    @discardableResult
    mutating func claim(_ target: Target?, scene: SceneID, lease: VisionWindowLease, now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0 else { return false }
        expire(now)
        if let old = windows[lease.window] { return old.lease == lease && old.scene == scene && old.target == target }
        if let target {
            guard !windows.values.contains(where: { $0.target == target }) else { return false }
            if let opening = pending[target] {
                guard opening.scene == scene, opening.target.openingID == target.openingID,
                      opening.target.sameOpeningScope(as: target) else { return false }
                pending.removeValue(forKey: target)
            }
        }
        windows[lease.window] = Entry(lease: lease, scene: scene, target: target)
        return true
    }
    @discardableResult
    mutating func update(_ target: Target, lease: VisionWindowLease, now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0 else { return false }
        expire(now)
        guard var entry = windows[lease.window], entry.lease == lease,
              !contains(target, except: lease, now: now) else { return false }
        entry.target = target
        windows[lease.window] = entry
        return true
    }
    @discardableResult
    mutating func release(_ lease: VisionWindowLease) -> Bool {
        guard windows[lease.window]?.lease == lease else { return false }
        windows.removeValue(forKey: lease.window)
        return true
    }
    func primaryTarget(macID: String) -> Target? {
        let anchors = windows.values.filter { $0.scene == .primary }
        guard anchors.count == 1, let target = anchors.first?.target, target.macID == macID else { return nil }
        return target
    }
    func scene(for target: Target, selection: VisionDisplaySelection) -> SceneID {
        guard let anchor = primaryTarget(macID: target.macID),
              anchor.matches(macID: target.macID, catalog: selection.catalog),
              let layout = VisionSpatialMonitorLayout(selection: selection, macID: target.macID) else { return .primary }
        return SceneID(layout.direction(of: target, relativeTo: anchor))
    }
    // WindowProxy exposes group ID, not typed value or Host. Reject ambiguous anchors/groups.
    func canPlace(_ scene: SceneID, contextIDs: [String?], now: TimeInterval) -> Bool {
        guard scene != .primary, now.isFinite,
              contextIDs.filter({ $0 == SceneID.primary.rawValue }).count == 1,
              let anchor = windows.values.filter({ $0.scene == .primary }).only?.target else { return false }
        let existing = windows.values.filter { $0.scene == scene }
        guard existing.allSatisfy({ $0.target != nil }) else { return false }
        let hosts = existing.compactMap { $0.target?.macID } +
            pending.values.filter { $0.scene == scene && now >= $0.at && now - $0.at < 15 }.map { $0.target.macID }
        return !hosts.isEmpty && hosts.allSatisfy { $0 == anchor.macID }
    }
    mutating func targetsToOpen(selection: VisionDisplaySelection, macID: String, now: TimeInterval) -> [Target] {
        guard now.isFinite, now >= 0 else { return [] }
        expire(now)
        guard selection.foreground, selection.lease != nil, selection.token != nil,
              selection.independentWindowsAvailable, !selection.inputBlocked else { return [] }
        return selection.choices.compactMap { display in
            guard display.id != selection.observedDisplay,
                  let target = selection.windowTarget(macID: macID, displayID: display.id),
                  !contains(target, now: now) else { return nil }
            return target
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

/// Value-only placement snapshot. The SDK callback has no MainActor guarantee.
final class VisionMonitorPlacementDirectory: @unchecked Sendable {
    static let shared = VisionMonitorPlacementDirectory()
    private let lock = NSLock()
    private var snapshot = VisionMonitorWindows()

    func publish(_ value: VisionMonitorWindows) {
        lock.lock(); defer { lock.unlock() }
        snapshot = value
    }

    func canPlace(_ scene: VisionMonitorWindows.SceneID, contextIDs: [String?], now: TimeInterval) -> Bool {
        lock.lock()
        let value = snapshot
        lock.unlock()
        return value.canPlace(scene, contextIDs: contextIDs, now: now)
    }
}
