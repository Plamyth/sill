import CoreGraphics
import Foundation

// The work screen (docs/ccr-ipad-mac-parity-plan.md, "A screen the iPad's own size"): while an iPad that asked for it
// is connected, the virtual display Sill made at the iPad's exact pixels (ExtendedDesktop) becomes the Mac's main
// display and the built-in panel mirrors it, so the menu bar, the Dock and the user's windows are on the picture the
// iPad shows, as on the MacBook itself. The user's other monitors keep their places around it.
//
// What this file decides is pure: where every display goes (`plan`), and the order that keeps the user's own
// arrangement safe, as DockKeeper does for the Dock. The arrangement as it was is written to a record BEFORE
// anything moves and removed only AFTER it is put back, so a crash, a force quit or a restart leaves the record and
// the next launch (`apply(virtual: nil)`) puts every display back. Every call converges on what `virtual` says; a
// repeat of the same call changes nothing. WorkScreenLive.swift holds the CoreGraphics calls.
//
// Checked in Tests/checks/work-screen.

package struct WorkScreen {
    /// A display as the arrangement sees it. `key` is the display's UUID: a display's ID changes between runs.
    package struct Screen: Equatable {
        package var key: String
        /// Points, global, as CGDisplayBounds reads it.
        package var frame: CGRect
        package var builtIn: Bool
        /// The key of the display this one mirrors; nil when it mirrors none.
        package var mirrors: String?

        package init(key: String, frame: CGRect, builtIn: Bool = false, mirrors: String? = nil) {
            self.key = key; self.frame = frame; self.builtIn = builtIn; self.mirrors = mirrors
        }
    }

    /// The virtual display being made the work screen.
    package struct Virtual: Equatable {
        package var key: String
        /// Its size in points (what windows see).
        package var size: CGSize
        package init(key: String, size: CGSize) { self.key = key; self.size = size }
    }

    /// Where a display was: what a restore puts back.
    package struct Placed: Codable, Equatable {
        package var key: String
        package var x: Double
        package var y: Double
        package var mirrors: String?
        package init(key: String, x: Double, y: Double, mirrors: String?) { self.key = key; self.x = x; self.y = y; self.mirrors = mirrors }
    }

    /// What the record holds: every display's place before the first change.
    package struct Record: Codable, Equatable {
        package var placed: [Placed]
        package init(placed: [Placed]) { self.placed = placed }
    }

    /// Where displays go: the virtual at the origin (the main display), `mirrors` onto it, `origins` for the rest.
    package struct Plan: Equatable {
        package var mirrors: [String]
        package var origins: [Origin]
        package struct Origin: Equatable {
            package var key: String
            package var x: Double
            package var y: Double
        }
    }

    /// The built-in panel (and anything that mirrored it) mirrors the virtual display, which becomes the origin. The
    /// panel's place in the arrangement is taken by the virtual display, so every other display keeps its place
    /// around it: those to its right or below it move by the difference in size (so they still touch it and never
    /// overlap), and everything is then shifted so the virtual display is at (0, 0). Nil when there is nothing to
    /// mirror (no built-in panel on its own: a closed lid, or one that already mirrors another display), the size
    /// is not a size, or the result would put two displays over one another: the virtual display then stays an
    /// extended screen, as before. `screens` does not include the virtual display.
    package static func plan(screens: [Screen], virtualSize: CGSize) -> Plan? {
        guard virtualSize.width.isFinite, virtualSize.height.isFinite, virtualSize.width > 0, virtualSize.height > 0,
              let panel = screens.first(where: { $0.builtIn && $0.mirrors == nil }) else { return nil }
        let b = panel.frame
        guard !b.isEmpty, !b.isInfinite, !b.isNull else { return nil }
        let dx = virtualSize.width - b.width, dy = virtualSize.height - b.height
        var mirrors = [panel.key]
        var origins: [Plan.Origin] = []
        var kept: [CGRect] = [CGRect(origin: .zero, size: virtualSize)]
        for s in screens where s.key != panel.key {
            if s.mirrors == panel.key { mirrors.append(s.key); continue }
            if s.mirrors != nil { continue }                 // in another mirror set: it follows its own master
            guard !s.frame.isEmpty, !s.frame.isInfinite, !s.frame.isNull else { return nil }
            var x = s.frame.minX, y = s.frame.minY
            if s.frame.minX >= b.maxX { x += dx }
            if s.frame.minY >= b.maxY { y += dy }
            x -= b.minX; y -= b.minY
            origins.append(.init(key: s.key, x: x, y: y))
            kept.append(CGRect(x: x, y: y, width: s.frame.width, height: s.frame.height))
        }
        for i in kept.indices {
            for j in kept.indices where j > i && overlaps(kept[i], kept[j]) { return nil }
        }
        return Plan(mirrors: mirrors, origins: origins)
    }

    /// Whether two rectangles share area: displays that only touch do not overlap.
    package static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > 0.5 && i.height > 0.5
    }

    package static func record(of screens: [Screen]) -> Record {
        Record(placed: screens.map { Placed(key: $0.key, x: $0.frame.minX, y: $0.frame.minY, mirrors: $0.mirrors) })
    }

    // MARK: The keeper

    /// The displays now, without the one named (the virtual display, while it is being made the work screen).
    package var readScreens: (_ excluding: String?) -> [Screen]
    /// Asks the system to make `plan` for `virtual` and says whether it accepted. The system takes a moment to show
    /// it: the caller (ExtendedDesktop) waits for the displays to read as planned and undoes it when they do not.
    package var applyPlan: (Plan, Virtual) -> Bool
    /// Asks the system to put every recorded display that is online back as the record says and says whether it
    /// accepted. A recorded display that is gone is not an error.
    package var restore: (Record) -> Bool
    /// The same, and in the same change the display named mirrors the built-in panel. No record: only that. False when
    /// there is no built-in panel on its own to mirror.
    package var restoreResting: (Record?, String) -> Bool
    package var loadRecord: () -> Record?
    /// Stores the record (nil removes it) and says whether it took (read back).
    package var storeRecord: (Record?) -> Bool

    package init(readScreens: @escaping (String?) -> [Screen], applyPlan: @escaping (Plan, Virtual) -> Bool,
                 restore: @escaping (Record) -> Bool, restoreResting: @escaping (Record?, String) -> Bool, loadRecord: @escaping () -> Record?,
                 storeRecord: @escaping (Record?) -> Bool) {
        self.readScreens = readScreens; self.applyPlan = applyPlan; self.restore = restore
        self.restoreResting = restoreResting
        self.loadRecord = loadRecord; self.storeRecord = storeRecord
    }

    package enum Outcome: Equatable {
        /// Nothing to do: already as `virtual` says.
        case unchanged
        /// The virtual display is the work screen.
        case holding
        /// The displays are back as the user had them.
        case restored
        /// The same, with the virtual display mirroring the built-in panel, which takes its windows.
        case resting
        /// The Mac has no arrangement this can make; nothing was changed.
        case unavailable(String)
        /// A step did not take; the next call tries again from the record.
        case failed(String)
    }

    /// Brings the arrangement to what `virtual` says: the work screen while there is one, as the record says at none.
    @discardableResult
    package func apply(virtual: Virtual?) -> Outcome {
        if let virtual {
            let screens = readScreens(virtual.key)
            if let record = loadRecord() {
                // Holding already (the user's own arrangement is in the record), unless the displays are back where
                // the record has them: then it is a record nothing changed for, and it goes.
                if !Self.misplaced(record, now: screens).isEmpty { return .unchanged }
                guard storeRecord(nil) else { return .failed("the record was not removed") }
            }
            guard let plan = Self.plan(screens: screens, virtualSize: virtual.size) else {
                return .unavailable("there is no built-in display on its own to mirror, or the layout would overlap")
            }
            let original = Self.record(of: screens)
            guard storeRecord(original) else { return .failed("the record did not take") }
            guard applyPlan(plan, virtual) else {
                if restore(original) { _ = storeRecord(nil) }   // nothing changed that stays: no record of a change
                return .failed("the displays did not take the arrangement")
            }
            return .holding
        }
        guard let record = loadRecord() else { return .unchanged }
        let moved = !Self.misplaced(record, now: readScreens(nil)).isEmpty
        if moved { guard restore(record) else { return .failed("the displays did not go back") } }
        guard storeRecord(nil) else { return .failed("the record was not removed") }
        return moved ? .restored : .unchanged
    }
}

extension WorkScreen {
    /// Puts the displays back as the user had them with the virtual display mirroring the built-in panel, so the system
    /// moves its windows to the panel. ExtendedDesktop then stands it apart.
    package func rest(key: String) -> Outcome {
        guard restoreResting(loadRecord(), key) else { return .failed("the displays did not go back") }
        guard storeRecord(nil) else { return .failed("the record was not removed") }
        return .resting
    }
}

extension WorkScreen {
    /// What a restore has to move: the recorded displays that are online and not where the record says. Empty when
    /// everything is back already, so a restore that has nothing to do touches nothing.
    package static func misplaced(_ record: Record, now screens: [Screen]) -> [Placed] {
        record.placed.filter { p in
            guard let s = screens.first(where: { $0.key == p.key }) else { return false }
            if s.mirrors != p.mirrors { return true }
            return p.mirrors == nil && (abs(s.frame.minX - p.x) > 0.5 || abs(s.frame.minY - p.y) > 0.5)
        }
    }
}

extension WorkScreen {
    /// Where the pointer goes when the work screen is made: nil when it is on it already (or cannot be read), else the
    /// work screen's middle. A pointer left on another monitor is not on the picture the iPad shows, as a MacBook's own
    /// pointer is on its screen. `screen` holds its left and top edges and not its right and bottom ones, as the window
    /// server gives a point on an edge two displays share (CGGetDisplaysWithPoint).
    package static func pointerHome(pointer: CGPoint?, screen: CGRect) -> CGPoint? {
        guard let p = pointer, !screen.isEmpty, !screen.isNull, !screen.isInfinite else { return nil }
        if p.x >= screen.minX, p.x < screen.maxX, p.y >= screen.minY, p.y < screen.maxY { return nil }
        return CGPoint(x: screen.midX, y: screen.midY)
    }
}

extension WorkScreen.Outcome {
    /// One log line for a change or a failure; nothing for a call that changed nothing.
    package func say() {
        switch self {
        case .unchanged: break
        case .holding: print("Work screen: the iPad's screen is the Mac's main display; the built-in panel mirrors it.")
        case .restored: print("Work screen: the displays are back as the Mac's user had them.")
        case .resting: print("Work screen: no iPad has it; the Mac's displays are back as its user had them.")
        case .unavailable(let why): print("Work screen: not made, \(why); the iPad's screen stays an extra display.")
        case .failed(let why): print("Work screen: not changed, \(why); the next change tries again.")
        }
    }
}
