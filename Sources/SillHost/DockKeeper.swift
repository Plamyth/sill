import AppKit
import CoreGraphics
import Foundation

// H1 (docs/ccr-ipad-mac-parity-plan.md): while a device is connected the Mac's Dock stays shown, as on a
// MacBook with a screen you can touch, and the user's own setting comes back when the last device leaves.
//
// The setting is `com.apple.dock autohide`. The original is written to a record BEFORE the Dock is changed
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
            if record != nil { return .unchanged }      // already holding; the user's own value is in the record
            guard let current = readAutohide() else { return .failed("the Dock's setting cannot be read") }
            guard current else { return .unchanged }    // shown already: nothing to change, nothing to restore
            guard storeRecord(Record(originalAutohide: true)) else { return .failed("the record did not take") }
            guard writeAutohide(false) else {
                _ = storeRecord(nil)                     // the Dock did not change: no record of a change
                return .failed("the Dock did not take autohide off")
            }
            return .holding
        }
        guard let record else { return .unchanged }
        guard writeAutohide(record.originalAutohide) else { return .failed("the Dock did not take its setting back") }
        guard storeRecord(nil) else { return .failed("the record was not removed") }
        return .restored
    }
}

extension DockKeeper {
    package static let domain = "com.apple.dock"
    package static let key = "autohide"
    package static let recordKey = "CCRHostDockAutohideOriginal.v1"
    /// The Dock listens for this and reloads its preferences, as System Settings' own switch posts it.
    package static let changedNotification = "com.apple.dock.prefchanged"

    /// The app's keeper: the Dock's preference through CFPreferences (never a shell, never `killall Dock`),
    /// the record in `defaults`. Nothing here runs until `apply` is called.
    package static func live(defaults: UserDefaults) -> DockKeeper {
        DockKeeper(
            readAutohide: {
                CFPreferencesAppSynchronize(domain as CFString)
                guard let value = CFPreferencesCopyAppValue(key as CFString, domain as CFString) else { return false }   // unset is off
                return (value as? Bool) ?? (value as? NSNumber)?.boolValue
            },
            writeAutohide: { on in
                CFPreferencesSetAppValue(key as CFString, on ? kCFBooleanTrue : kCFBooleanFalse, domain as CFString)
                guard CFPreferencesAppSynchronize(domain as CFString) else { return false }
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name(changedNotification), object: nil, userInfo: nil, deliverImmediately: true)
                return (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Bool) == on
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
// the user's GX320; `killall Dock` brought it to the work screen). The autohide write above posts
// `com.apple.dock.prefchanged`, which reloads the Dock's settings, not its display. So after the work screen is made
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
        case .holding: print("Dock: kept shown while a device is connected.")
        case .restored: print("Dock: put back as the Mac's user had it.")
        case .failed(let why): print("Dock: not changed, \(why); the next device change tries again.")
        }
    }
}
