import ApplicationServices
import CoreGraphics
import Foundation

// The CoreGraphics half of WorkScreen: this Mac's displays read as `WorkScreen.Screen`, one configuration that
// makes a plan or puts a record back, and the record in UserDefaults. Nothing here runs until `WorkScreen.apply`
// is called, and it is called only for an iPad that asked (ExtendedDesktop). Every change is one display
// configuration for the session (`.forSession`: never written to the user's saved display settings), so a
// logout or a restart also ends it. Not reachable from a check: it needs real displays.

extension WorkScreen {
    package static let recordKey = "CCRHostWorkScreenOriginal.v1"

    package static func live(defaults: UserDefaults) -> WorkScreen {
        WorkScreen(
            readScreens: { Live.screens(excluding: $0) },
            applyPlan: { Live.apply($0, virtual: $1) },
            restore: { Live.restore($0, resting: nil) },
            restoreResting: { Live.restore($0, resting: $1) },
            loadRecord: { defaults.data(forKey: recordKey).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } },
            storeRecord: { record in
                if let record, let data = try? JSONEncoder().encode(record) {
                    defaults.set(data, forKey: recordKey)
                    return defaults.synchronize() && defaults.data(forKey: recordKey) == data
                }
                defaults.removeObject(forKey: recordKey)
                return defaults.synchronize() && defaults.data(forKey: recordKey) == nil
            })
    }

    /// A display's key, the UUID the system keeps for it across runs.
    static func key(of id: CGDirectDisplayID) -> String? {
        CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
    }

    private enum Live {
        static func online() -> [CGDirectDisplayID] {
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
            return Array(ids.prefix(Int(count)))
        }

        static func displayID(for key: String, in ids: [CGDirectDisplayID]) -> CGDirectDisplayID? {
            ids.first { WorkScreen.key(of: $0) == key }
        }

        static func screens(excluding excluded: String?) -> [Screen] {
            online().compactMap { id in
                guard let key = WorkScreen.key(of: id), key != excluded else { return nil }
                let master = CGDisplayMirrorsDisplay(id)
                return Screen(key: key, frame: CGDisplayBounds(id), builtIn: CGDisplayIsBuiltin(id) != 0,
                              mirrors: master == kCGNullDirectDisplay ? nil : WorkScreen.key(of: master))
            }
        }

        /// One configuration: the panel (and what mirrored it) mirrors the virtual display, which goes to the
        /// origin, and the others take their planned places.
        static func apply(_ plan: Plan, virtual: Virtual) -> Bool {
            let ids = online()
            guard let virtualID = displayID(for: virtual.key, in: ids) else { return false }
            return configure { config in
                // Resting, it mirrors the panel that is about to mirror it.
                guard CGConfigureDisplayMirrorOfDisplay(config, virtualID, kCGNullDirectDisplay) == .success else { return false }
                for key in plan.mirrors {
                    guard let id = displayID(for: key, in: ids),
                          CGConfigureDisplayMirrorOfDisplay(config, id, virtualID) == .success else { return false }
                }
                guard CGConfigureDisplayOrigin(config, virtualID, 0, 0) == .success else { return false }
                for o in plan.origins {
                    guard let id = displayID(for: o.key, in: ids),
                          CGConfigureDisplayOrigin(config, id, Int32(o.x.rounded()), Int32(o.y.rounded())) == .success else { return false }
                }
                return true
            }
        }

        /// One configuration: every misplaced display that is online leaves its mirror set (or joins the one it was
        /// in) and goes to its recorded place, and a display of Sill's own that the record does not hold (the iPad's
        /// screen, which was the origin) goes to the right of them all, so nothing overlaps; the one named `resting`
        /// mirrors the built-in panel instead.
        static func restore(_ asked: Record?, resting: String?) -> Bool {
            let ids = online()
            let now = screens(excluding: resting)
            let record = asked ?? WorkScreen.record(of: now)
            let moved = misplaced(record, now: now)
            var rest: (id: CGDirectDisplayID, panel: CGDirectDisplayID)?
            if let resting {
                guard let id = displayID(for: resting, in: ids), let panel = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }),
                      record.placed.contains(where: { $0.key == WorkScreen.key(of: panel) && $0.mirrors == nil }) else { return false }
                rest = (id, panel)
            }
            guard !moved.isEmpty || rest != nil else { return true }
            let recorded = Set(record.placed.map(\.key) + [resting].compactMap { $0 })
            // Called on the main thread (ExtendedDesktop, the exit path), where the stage's identity is read.
            let sill = MainActor.assumeIsolated { VirtualStage.vendorID }
            let own = ids.filter { id in
                CGDisplayVendorNumber(id) == sill && WorkScreen.key(of: id).map { !recorded.contains($0) } == true
            }
            // The right edge of the recorded displays, and the top of the one that ends there, in their own modes.
            let edge = record.placed.compactMap { p -> (x: Double, y: Double)? in
                guard p.mirrors == nil, let id = displayID(for: p.key, in: ids), let mode = CGDisplayCopyDisplayMode(id) else { return nil }
                return (p.x + Double(mode.width), p.y)
            }.max { $0.x < $1.x }
            return configure { config in
                for p in moved {
                    guard let id = displayID(for: p.key, in: ids) else { continue }
                    let master = p.mirrors.flatMap { displayID(for: $0, in: ids) } ?? kCGNullDirectDisplay
                    guard CGConfigureDisplayMirrorOfDisplay(config, id, master) == .success else { return false }
                }
                for p in moved where p.mirrors == nil {
                    guard let id = displayID(for: p.key, in: ids) else { continue }
                    guard CGConfigureDisplayOrigin(config, id, Int32(p.x.rounded()), Int32(p.y.rounded())) == .success else { return false }
                }
                if let rest, CGConfigureDisplayMirrorOfDisplay(config, rest.id, rest.panel) != .success { return false }
                if let edge {
                    for id in own {
                        guard CGConfigureDisplayOrigin(config, id, Int32(edge.x.rounded(.up)), Int32(edge.y.rounded())) == .success else { return false }
                    }
                }
                return true
            }
        }

        static func configure(_ build: (CGDisplayConfigRef) -> Bool) -> Bool {
            var config: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
            guard build(config) else { CGCancelDisplayConfiguration(config); return false }
            return CGCompleteDisplayConfiguration(config, .forSession) == .success
        }
    }
}
