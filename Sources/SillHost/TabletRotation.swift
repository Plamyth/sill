import ApplicationServices
import Foundation

@MainActor
final class TabletRotation {
    nonisolated static func matches(_ device: String?) -> Bool {
        guard let device else { return false }
        return device == "CCR Android (Eco Smart Display Lite)" || device == "iPad" ||
            device.wholeMatch(of: #/iPad \(iPad[0-9]+,[0-9]+\)/#) != nil
    }

    var displaysTurning: () -> Bool = { false }
    private let queue = DispatchQueue(label: "ccr.sill.tablet-rotation", qos: .userInitiated)
    private var pending: Task<Void, Never>?
    private var stopped = false
    private let driver: Driver?

    init() {
        let preferences = UserDefaults.standard
        guard let key = preferences.string(forKey: "CCRTabletDisplayUUID"),
              let id = UUID(uuidString: key)?.uuidString else { driver = nil; return }
        driver = Driver(target: id, defaults: preferences, read: Self.screens, turn: Self.turn, place: Self.place)
    }

    func update(connected: Bool, kzn: Bool = false) {
        guard let driver, !stopped else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: connected ? .milliseconds(650) : .seconds(1))
                while self?.displaysTurning() == true { try await Task.sleep(for: .milliseconds(200)) }
                try Task.checkCancellation()
                self?.queue.async(execute: DispatchWorkItem { driver.applySession(connected: connected, kzn: kzn) })
            } catch { return }
        }
    }

    // Rotating a physical display can invalidate a live iPad mirror. Complete
    // the physical change on the same queue before WorkScreen saves its layout.
    func prepareForWorkScreen() async {
        guard let driver, !stopped else { return }
        pending?.cancel()
        await withCheckedContinuation { continuation in
            queue.async(execute: DispatchWorkItem {
                driver.apply(connected: true)
                continuation.resume()
            })
        }
    }

    func stop() {
        stopped = true
        pending?.cancel()
        if let driver { queue.sync { driver.applySession(connected: false, kzn: false, exiting: true) } }
    }

    struct Screen: Codable, Equatable {
        var key: String
        var frame: CGRect
        var degrees: Int
        var hz: Int
    }

    struct Driver {
        let target: String
        let defaults: UserDefaults
        let read: () -> [Screen]
        let turn: (Screen) -> Void
        let place: ([Screen]) -> Bool
        var record: String { "CCRTabletPortrait.v1." + target }

        // With shared Spaces the native Dock belongs to the main display. Translate
        // the whole arrangement as a unit and undo this before restoring rotation.
        func applySession(connected: Bool, kzn: Bool, exiting: Bool = false) {
            guard CGDisplayIsInMirrorSet(CGMainDisplayID()) == 0 else { return }
            let key = "CCRTabletPreviousMain.v1." + target
            let previous = defaults.string(forKey: key)
            // The virtual display can disappear after exit and WindowServer can
            // reapply its last primary. Keep the receipt across that transition.
            if let previous, WorkScreen.key(of: CGMainDisplayID()) == target,
               !kzn || CGDisplayRotation(CGMainDisplayID()) != 0 {
                guard TabletRotation.makeMain(previous) else { return }
            }
            apply(connected: connected, retainRecord: exiting)
            if !connected, !exiting, let previous, defaults.data(forKey: record) == nil,
               WorkScreen.key(of: CGMainDisplayID()) == previous {
                defaults.removeObject(forKey: key)
                defaults.synchronize()
            }
            guard connected, kzn, defaults.data(forKey: record) != nil,
                  CGDisplayIsInMirrorSet(CGMainDisplayID()) == 0, let current = WorkScreen.key(of: CGMainDisplayID()), current != target,
                  previous == nil || previous == current,
                  read().contains(where: { $0.key == target && $0.degrees == 0 && $0.frame.width > $0.frame.height })
            else { return }
            if previous == nil {
                defaults.set(current, forKey: key)
                guard defaults.synchronize(), defaults.string(forKey: key) == current else { return }
            }
            _ = TabletRotation.makeMain(target)
        }

        func apply(connected: Bool, retainRecord: Bool = false) {
            let saved = defaults.data(forKey: record)
            guard connected || saved != nil else { return }
            let screens = read()
            guard let monitor = screens.first(where: { $0.key == target }) else { return }
            let original: [Screen]
            if let saved {
                guard let previous = try? JSONDecoder().decode([Screen].self, from: saved) else { return }
                original = previous
            } else {
                guard monitor.degrees == 90, monitor.frame.width < monitor.frame.height,
                      monitor.frame.maxX <= 0,
                      monitor.hz > 0, let data = try? JSONEncoder().encode(screens) else { return }
                defaults.set(data, forKey: record)
                guard defaults.synchronize(), defaults.data(forKey: record) == data else { return }
                original = screens
            }
            guard let portrait = original.first(where: { $0.key == target }),
                  monitor.degrees == 90 || monitor.degrees == 0 else { return }

            // Keep the edge that touches the Mac. The monitors to the left move by the same amount.
            var goal = portrait
            let delta = portrait.frame.height - portrait.frame.width
            if connected {
                goal.degrees = 0
                goal.frame = CGRect(x: portrait.frame.minX - delta, y: portrait.frame.minY,
                                    width: portrait.frame.height, height: portrait.frame.width)
            }
            let rotating = monitor.degrees != goal.degrees
            if rotating { turn(goal) }
            let now = rotating ? read() : screens
            guard let actual = now.first(where: { $0.key == target }),
                  actual.degrees == goal.degrees, actual.frame.size == goal.frame.size, actual.hz == goal.hz else {
                print("Tablet rotation: display mode did not settle. Keeping the original layout.")
                return
            }

            // WorkScreen owns the mirror pair. Only independently placed displays reach this list.
            var moves: [Screen] = []
            for current in now {
                guard var desired = screens.first(where: { $0.key == current.key }) else { continue }
                if current.key == target {
                    desired = goal
                } else if let prior = original.first(where: { $0.key == current.key }),
                          prior.frame.size == current.frame.size {
                    if !connected { desired.frame.origin = prior.frame.origin }
                    else if prior.frame.maxX <= portrait.frame.minX {
                        desired.frame.origin = CGPoint(x: prior.frame.minX - delta, y: prior.frame.minY)
                    }
                }
                if current.frame.origin != desired.frame.origin { moves.append(desired) }
            }
            if !moves.isEmpty {
                let proposed = now.map { current in moves.first(where: { $0.key == current.key }) ?? current }
                for i in proposed.indices where proposed[(i + 1)...].contains(where: { $0.frame.intersects(proposed[i].frame) }) {
                    print("Tablet rotation: skipped overlapping display origins.")
                    return
                }
                guard place(moves) else { print("Tablet rotation: layout change refused."); return }
                let result = read()
                guard moves.allSatisfy({ result.contains($0) }) else {
                    print("Tablet rotation: layout did not settle.")
                    return
                }
            }
            if !connected && !retainRecord {
                defaults.removeObject(forKey: record)
                defaults.synchronize()
            }
            if rotating { print("Tablet rotation: \(goal.degrees) degrees at \(goal.hz) Hz.") }
        }
    }

    nonisolated static func translated(_ frame: CGRect, relativeTo main: CGRect) -> CGPoint {
        CGPoint(x: frame.minX - main.minX, y: frame.minY - main.minY)
    }

    private nonisolated static func makeMain(_ key: String) -> Bool {
        // Never break an unrelated mirror group. Its source owns its position.
        let ids = WindowCatalog.onlineDisplayIDs().filter {
            CGDisplayIsActive($0) != 0 && CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay
        }
        guard let target = ids.first(where: { WorkScreen.key(of: $0) == key }),
              CGDisplayIsInMirrorSet(target) == 0, CGDisplayIsInMirrorSet(CGMainDisplayID()) == 0 else { return false }
        let origin = CGDisplayBounds(target)
        var transaction: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { return false }
        for id in [target] + ids.filter({ $0 != target }) {
            let p = translated(CGDisplayBounds(id), relativeTo: origin)
            guard CGConfigureDisplayOrigin(transaction, id, Int32(p.x), Int32(p.y)) == .success else {
                CGCancelDisplayConfiguration(transaction)
                return false
            }
        }
        guard CGCompleteDisplayConfiguration(transaction, .forSession) == .success else { return false }
        print("Tablet Dock: native main display changed, confirmed=\(CGMainDisplayID() == target)")
        return CGMainDisplayID() == target
    }

    private nonisolated static func screens() -> [Screen] {
        WindowCatalog.onlineDisplayIDs().compactMap { id in
            guard CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0,
                  CGDisplayIsBuiltin(id) == 0, CGDisplayBounds(id).origin != .zero,
                  let key = WorkScreen.key(of: id), let mode = CGDisplayCopyDisplayMode(id) else { return nil }
            return Screen(key: key, frame: CGDisplayBounds(id), degrees: Int(CGDisplayRotation(id)),
                          hz: Int(mode.refreshRate.rounded()))
        }
    }

    private nonisolated static func turn(_ goal: Screen) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/displayplacer")
        process.arguments = ["id:\(goal.key) res:\(Int(goal.frame.width))x\(Int(goal.frame.height)) hz:\(goal.hz) scaling:off degree:\(goal.degrees)"]
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 { print("Tablet rotation: displayplacer exited with \(process.terminationStatus).") }
        } catch { print("Tablet rotation: displayplacer could not run (\(error)).") }
    }

    private nonisolated static func place(_ moves: [Screen]) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        let ids = WindowCatalog.onlineDisplayIDs()
        for move in moves {
            guard let id = ids.first(where: { WorkScreen.key(of: $0) == move.key }),
                  CGDisplayIsInMirrorSet(id) == 0,
                  CGConfigureDisplayOrigin(config, id, Int32(move.frame.minX), Int32(move.frame.minY)) == .success
            else { CGCancelDisplayConfiguration(config); return false }
        }
        return CGCompleteDisplayConfiguration(config, .forSession) == .success
    }
}
