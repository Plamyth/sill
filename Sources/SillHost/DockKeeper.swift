import AppKit
import CoreGraphics
import Foundation

// H1 (docs/ccr-ipad-mac-parity-plan.md): while a device is connected the Mac's Dock stays shown, as on a
// MacBook with a screen you can touch, and the user's own setting comes back when the last device leaves.
// "Stays" is kept: a Dock that reads hidden while a device is connected (the user, System Settings, the OS)
// is shown again on the next call, and the host calls every two seconds while a device is connected.
//
// The setting is the running Dock's autohide (CoreDock, below), not only its preference file. The original is written to a record BEFORE the Dock is changed
// and removed only AFTER it is put back and read back, so a crash, a force quit or a restart with a device
// still connected leaves the record, and the next launch puts the Dock back (`apply(clients: 0)`), as
// LocalAudioJournal does for the sound. Every call converges on what `clients` says, whatever a call
// before it left half done: a repeat of the same call changes nothing.
//
// Pure but for its closures (checked in Tests/checks/dock-keeper): the app gives it the Dock's preference and
// the record in UserDefaults; the check gives it a Dock that can fail.

package struct DockKeeper {
    /// What the record holds: the autohide the user had before Sill turned it off. Only ever `true`: a Dock
    /// that was already shown needs no record.
    package struct Record: Codable, Equatable {
        package var originalAutohide: Bool
        package init(originalAutohide: Bool) { self.originalAutohide = originalAutohide }
    }

    /// The Dock's autohide now; nil when it cannot be read.
    package var readAutohide: () -> Bool?
    /// Sets the Dock's autohide and says whether it took (read back).
    package var writeAutohide: (Bool) -> Bool
    package var loadRecord: () -> Record?
    /// Stores the record (nil removes it) and says whether it took (read back).
    package var storeRecord: (Record?) -> Bool

    package init(readAutohide: @escaping () -> Bool?, writeAutohide: @escaping (Bool) -> Bool,
                 loadRecord: @escaping () -> Record?, storeRecord: @escaping (Record?) -> Bool) {
        self.readAutohide = readAutohide; self.writeAutohide = writeAutohide
        self.loadRecord = loadRecord; self.storeRecord = storeRecord
    }

    package enum Outcome: Equatable {
        /// Nothing to do: already as `clients` says.
        case unchanged
        /// The Dock was set to stay shown, its original kept.
        case holding
        /// Holding already, the Dock read hidden (the user or the OS) and was shown again.
        case reshown
        /// The Dock is back as the user had it.
        case restored
        /// A step did not take; the next call tries again from the record.
        case failed(String)
    }

    /// Brings the Dock to what `clients` says: shown while there is one, as the record says at none.
    @discardableResult
    package func apply(clients: Int) -> Outcome {
        let record = loadRecord()
        if clients > 0 {
            guard let current = readAutohide() else { return .failed("the Dock's setting cannot be read") }
            guard current else { return .unchanged }    // shown: nothing to change
            // Hidden: the first time, the user's own value goes to the record first; holding already, the record
            // keeps the value from before the first device and the Dock is shown again.
            if record == nil {
                guard storeRecord(Record(originalAutohide: true)) else { return .failed("the record did not take") }
            }
            guard writeAutohide(false) else {
                // A Dock that still reads hidden did not change: no record of a change of ours.
                if record == nil, readAutohide() == true { _ = storeRecord(nil) }
                return .failed("the Dock did not take autohide off")
            }
            return record == nil ? .holding : .reshown
        }
        guard let record else { return .unchanged }
        guard writeAutohide(record.originalAutohide) else { return .failed("the Dock did not take its setting back") }
        guard storeRecord(nil) else { return .failed("the record was not removed") }
        return .restored
    }
}

extension DockKeeper {
    /// One call at a time, in the order asked, off the main thread: the Dock answers late while the displays turn (about
    /// a second at an iPad's reconnect, 2026-12-25), and the first picture waited for it.
    private static let line = DispatchQueue(label: "sill.dock-keeper", qos: .userInitiated)

    /// `apply` in its turn, without waiting for the Dock.
    package func applyLater(clients: Int) {
        let keeper = self
        Self.line.async { keeper.apply(clients: clients).say() }
    }

    /// `apply` after every call before it, waited for: at launch and before the app goes.
    package func applyNow(clients: Int) { Self.line.sync { apply(clients: clients).say() } }

    package static let recordKey = "CCRHostDockAutohideOriginal.v1"
    /// The running Dock's own autohide switch, the one System Settings and the Dock's menu use: the private but long
    /// stable `CoreDockGetAutoHideEnabled`/`CoreDockSetAutoHideEnabled` in ApplicationServices. Writing
    /// `com.apple.dock autohide` and posting `com.apple.dock.prefchanged` changes the file and not the running Dock
    /// (2026-12-18, macOS 27: the file read 0, the Dock stayed hidden); this needs no permission and no Apple Event.
    struct CoreDock {
        let get: @convention(c) () -> Bool
        let set: @convention(c) (Bool) -> Void
        static let shared: CoreDock? = {
            guard let lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
                  let get = dlsym(lib, "CoreDockGetAutoHideEnabled"), let set = dlsym(lib, "CoreDockSetAutoHideEnabled") else { return nil }
            return CoreDock(get: unsafeBitCast(get, to: (@convention(c) () -> Bool).self),
                            set: unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self))
        }()
    }

    /// The app's keeper: the running Dock's autohide (CoreDock), read back from the Dock itself, never a shell or
    /// an Apple Event; the record in `defaults`. Nothing here runs until `apply` is called. Without CoreDock the Dock
    /// cannot be read, and `apply` says so and changes nothing.
    package static func live(defaults: UserDefaults) -> DockKeeper {
        DockKeeper(
            readAutohide: { CoreDock.shared?.get() },
            writeAutohide: { on in
                guard let dock = CoreDock.shared else { return false }
                dock.set(on)
                for _ in 0..<10 {                        // the Dock takes it a moment late: up to half a second
                    if dock.get() == on { return true }
                    usleep(50_000)
                }
                return false
            },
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
}

// The Dock's display (the work screen, WorkScreen): a Dock that is shown stays on the display it was on when another
// display becomes the main one, and the field showed it so (2026-12-18: the work screen was main, the Dock stayed on
// the user's GX320; `killall Dock` brought it to the work screen). The autohide switch above changes
// whether the Dock hides, not its display. So after the work screen is made
// main, and again after the user's arrangement is put back, the Dock is restarted, as `killall Dock` does, but only
// when it is read on a display that is not the main one and no restart came in the last `restartGap` seconds: a
// repeat, a Dock that cannot be read and a Dock already on the main display restart nothing, so it never loops.

extension DockKeeper {
    /// Seconds after one Dock restart in which another is not made.
    package static let restartGap: Double = 10

    /// Whether the Dock has to be restarted to come to the main display. `dock`: the frames of the Dock's windows at the
    /// Dock's level, each the frame of the display it is on; `sinceRestart`: seconds since Sill last restarted it, nil
    /// for never. False when no frame is a frame (the Dock cannot be read), when one is on the main display (its
    /// middle inside `main`), or within `restartGap` of the last restart.
    package static func needsMove(dock: [CGRect], main: CGRect, sinceRestart: Double?) -> Bool {
        let frames = dock.filter { !$0.isEmpty && !$0.isNull && !$0.isInfinite }
        guard !frames.isEmpty, !main.isEmpty, !main.isNull, !main.isInfinite else { return false }
        if frames.contains(where: { main.contains(CGPoint(x: $0.midX, y: $0.midY)) }) { return false }
        guard let sinceRestart else { return true }
        return sinceRestart >= restartGap
    }

    /// The app's Dock mover: one for the host, so the gap holds across iPad displays.
    @MainActor
    package final class Placer {
        private var restartedAt: Double?
        package init() {}

        /// Restarts the Dock when `needsMove` says so; one log line when it does or cannot.
        package func settle() {
            let now = ProcessInfo.processInfo.systemUptime
            let main = CGDisplayBounds(CGMainDisplayID())
            guard DockKeeper.needsMove(dock: Self.dockFrames(), main: main, sinceRestart: restartedAt.map { now - $0 }) else { return }
            restartedAt = now
            print(Self.restartDock() ? "Dock: restarted so it comes to the main display."
                                     : "Dock: not on the main display, and it could not be restarted.")
        }

        /// The Dock's windows at the Dock's level (the window list's bounds need no permission).
        static func dockFrames() -> [CGRect] {
            guard let rows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
            let level = Int(CGWindowLevelForKey(.dockWindow))
            return rows.compactMap { row in
                guard (row[kCGWindowOwnerName as String] as? String) == "Dock", (row[kCGWindowLayer as String] as? Int) == level,
                      let raw = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
                return CGRect(dictionaryRepresentation: raw as CFDictionary)
            }
        }

        /// What `killall Dock` does: SIGTERM to the user's Dock, which launchd starts again, on the main display.
        static func restartDock() -> Bool {
            guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
            return kill(dock.processIdentifier, SIGTERM) == 0
        }
    }
}

extension DockKeeper.Outcome {
    /// One log line for a change or a failure; nothing for a call that changed nothing.
    package func say() {
        switch self {
        case .unchanged: break
        case .holding: print("Dock: kept shown while a device is connected (the running Dock reads it shown).")
        case .reshown: print("Dock: it was hidden while a device is connected; shown again.")
        case .restored: print("Dock: put back as the Mac's user had it.")
        case .failed(let why): print("Dock: not changed, \(why); the next device change tries again.")
        }
    }
}
