import Foundation
import CoreGraphics
import StreamProtocol

/// A desktop belongs to authenticated sessions, independently of the single-window stage.
@MainActor
final class ExtendedDesktop {
    static let name = "CCR Sill iPad 확장 화면"

    struct Dimensions: Equatable {
        let widthPt: Int
        let heightPt: Int
        let scale = 2
        /// The first viewport asked for the work screen (`Viewport.workScreen`).
        let work: Bool
        var pixelWidth: Int { widthPt * scale }
        var pixelHeight: Int { heightPt * scale }

        init?(viewport: Viewport) {
            let width = viewport.extendedDesktop?.width ?? viewport.width
            let height = viewport.extendedDesktop?.height ?? viewport.height
            guard width.isFinite, height.isFinite,
                  (320...2048).contains(width), (240...2048).contains(height) else { return nil }
            widthPt = Int(width.rounded())
            heightPt = Int(height.rounded())
            work = viewport.workScreen == true
        }
    }

    enum Phase: Equatable {
        case idle, creating, ready, failed(String), shutdown
    }

    struct Resource {
        let id: UInt32
        let waitUntilOnline: @MainActor () async -> Bool
        let configure: @MainActor () async throws -> Void
        let isValid: @MainActor () -> Bool
        let recoverWindows: @MainActor () -> Void
        let destroy: @MainActor () -> Void
        /// Makes this display the Mac's work screen (WorkScreen) and says whether the displays read as planned. Nil
        /// where it cannot be made; then the display stays an extra one, as before.
        var work: (@MainActor () async -> Bool)? = nil
        /// Puts the displays back as the user had them. Idempotent; called before the windows are recovered.
        var unwork: (@MainActor () -> Void)? = nil
        /// Puts the displays back as the user had them (WorkScreen.rest) with this display out of the way at a corner
        /// (`originAtCorner`), and says whether they read so.
        var rest: (@MainActor () async -> Bool)? = nil
        /// Brings the Dock to the main display (DockKeeper.Placer) when a kept work screen is taken back as it was.
        var settle: (@MainActor () -> Void)? = nil
    }

    private(set) var requesters: Set<ObjectIdentifier> = []
    /// The requesters whose device asked for the work screen (`Viewport.workScreen`): while there is one, the
    /// display is the Mac's main display and the built-in panel mirrors it.
    private(set) var workRequesters: Set<ObjectIdentifier> = []
    private(set) var phase: Phase = .idle
    private(set) var dimensions: Dimensions?
    private var generation: UInt64 = 0
    private var resource: Resource?
    private var creation: Task<Void, Never>?
    /// How a work screen with no device on it waits (WorkScreenGrace): still the Mac's main display just after the last
    /// one left, then resting. The first device that asks the same size takes it. Nil when nothing is kept.
    private enum Kept { case holding, resting }
    private var kept: Kept?
    private let restAfter: Duration
    private var restTimer: Task<Void, Never>?
    /// The size the work screen stands at with no device (WorkScreenGrace): the launch's, then the last one kept.
    private var standing: Dimensions?
    /// Times in a row a standing work screen went away and was made again (WorkScreenGrace.standsAgain).
    private var standTries = 0
    /// The work screen is the Mac's main display: an iPad that asked for it has it, or the last one only just left.
    var holdsWorkScreen: Bool { !workRequesters.isEmpty || kept == .holding }
    private let makeDisplay: (Dimensions, @escaping @MainActor () -> Void) throws -> Resource
    private let publishID: (UInt32?) -> Void
    private let reportFailure: (String) -> Void

    init(makeDisplay: @escaping (Dimensions, @escaping @MainActor () -> Void) throws -> Resource,
         publishID: @escaping (UInt32?) -> Void, reportFailure: @escaping (String) -> Void,
         restAfter: Duration = WorkScreenGrace.restAfter) {
        self.restAfter = restAfter
        self.makeDisplay = makeDisplay
        self.publishID = publishID
        self.reportFailure = reportFailure
    }

    static func eligible(appKitLoop: Bool, synthetic: Bool, connected: Bool,
                         encrypted: Bool, paired: Bool, device: String?) -> Bool {
        guard appKitLoop, !synthetic, connected, encrypted, paired, let device else { return false }
        return device == "iPad" || device.range(of: #"\(iPad[0-9]+,[0-9]+\)$"#, options: .regularExpression) != nil
    }

    var displayID: UInt32? { phase == .ready && kept != .resting ? resource?.id : nil }

    /// The work screen while it rests: online, and no source for a device.
    var restingID: UInt32? { kept == .resting ? resource?.id : nil }

    /// The displays are changing for a device that asked for the work screen.
    var bringsWorkScreen: Bool { phase == .creating && !workRequesters.isEmpty }

    /// The displays are turning back so the work screen rests at a corner.
    var restsWorkScreen: Bool { kept == .resting && creation != nil }

    /// The Mac's displays are turning for the work screen, either becoming the main display or going to rest.
    var beforeWork: (@MainActor () async -> Void)?
    var turnsDisplays: Bool { bringsWorkScreen || restsWorkScreen }

    func request(_ requester: ObjectIdentifier) {
        guard phase != .shutdown else { return }
        requesters.insert(requester)
    }

    /// A device says whether it wants the work screen, with each viewport. Made before the display is published when
    /// it is wanted from the start; later, in place.
    func setWork(_ wanted: Bool, for requester: ObjectIdentifier) {
        guard requesters.contains(requester) else { return }
        let before = workRequesters.isEmpty
        if wanted { workRequesters.insert(requester) } else { workRequesters.remove(requester) }
        guard phase == .ready, kept == nil, let resource, before != workRequesters.isEmpty else { return }
        if workRequesters.isEmpty { resource.unwork?() } else if let work = resource.work { Task { @MainActor in _ = await work() } }
    }

    /// The device that had the work screen last is back and will ask for it again: it is brought at once, at the size it
    /// rests at. The caller releases the device if it does not ask.
    func welcomeBack(_ requester: ObjectIdentifier) -> Bool {
        guard kept != nil, let dimensions else { return false }
        request(requester)
        setWork(true, for: requester)
        updateViewport(dimensions, for: requester)
        return true
    }

    /// Makes the work screen with no device on it, resting, at a size an iPad asked before, so the first iPad to connect
    /// need not wait for a new display (WorkScreenGrace). Nothing while a display is there or being made, or a device is connected.
    func standUp(_ dimensions: Dimensions) {
        standing = dimensions
        guard phase == .idle, requesters.isEmpty else { return }
        print("Work screen: made before any iPad connects, \(dimensions.widthPt)×\(dimensions.heightPt) pt.")
        make(dimensions)
    }

    func updateViewport(_ dimensions: Dimensions, for requester: ObjectIdentifier) {
        guard requesters.contains(requester) else { return }
        if kept != nil, let current = self.dimensions {
            switch WorkScreenGrace.onReturn(kept: CGSize(width: current.widthPt, height: current.heightPt),
                                            asked: CGSize(width: dimensions.widthPt, height: dimensions.heightPt),
                                            askedWork: workRequesters.contains(requester)) {
            case .reuse:
                let was = kept
                kept = nil
                restTimer?.cancel()
                if was == .resting, let resource {
                    print("Work screen: an iPad connected; the resting work screen becomes the Mac's main display.")
                    let interruptedRest = creation != nil
                    phase = .creating
                    creation?.cancel()
                    if interruptedRest { publishID(nil) }
                    let token = generation
                    creation = Task { @MainActor [weak self] in await self?.bring(resource, resting: true, token: token) }
                    return
                }
                print("Work screen: an iPad connected; it takes the work screen as it is, with no display change.")
                resource?.settle?()     // the Dock to it, as when the work screen is made
                return
            case .rebuild:
                self.dimensions = nil
                retire(to: .idle)
            }
        }
        guard phase == .idle else { return }
        make(dimensions)
    }

    private func make(_ dimensions: Dimensions) {
        self.dimensions = dimensions
        generation &+= 1
        let token = generation
        phase = .creating
        do {
            let display = try makeDisplay(dimensions) { [weak self] in self?.lost(token: token) }
            resource = display
            creation = Task { @MainActor [weak self] in
                let online = await display.waitUntilOnline()
                guard let self, self.generation == token, !Task.isCancelled else { return }
                guard online else { self.fail("display did not come online", token: token); return }
                do {
                    try await display.configure()
                    guard self.generation == token, !Task.isCancelled else { return }
                    guard display.isValid() else {
                        self.fail("display geometry or non-mirror verification failed", token: token)
                        return
                    }
                    await self.bring(display, resting: false, token: token)
                } catch {
                    self.fail(String(describing: error), token: token)
                }
            }
        } catch {
            fail(String(describing: error), token: token)
        }
    }

    private var place: WorkScreenGrace.Place {
        WorkScreenGrace.place(workDevices: !workRequesters.isEmpty, anyDevice: !requesters.isEmpty)
    }

    /// Puts the display where who is connected wants it, then publishes it, so the picture is not captured through the
    /// change. `resting`: it rests now; otherwise it is an extra screen, just configured.
    private func bring(_ display: Resource, resting: Bool, token: UInt64) async {
        func current() -> Bool { generation == token && !Task.isCancelled }
        var resting = resting
        if place == .rest {
            // With no device it rests or it is nothing: an extra screen nobody sees would only be somewhere for
            // windows to go.
            let rests = await display.rest?() == true
            guard current() else { return }
            guard rests else { fail("the work screen could not rest", token: token); return }
            resting = true
        }
        if place == .work, let beforeWork {
            await beforeWork()
            guard current() else { return }
        }
        if place == .work, let work = display.work {
            let working = await work()
            guard current() else { return }
            if working { resting = false }
            if working, place != .work { display.unwork?() }
        }
        if resting, place != .rest {
            // It rests and could not be the work screen, or a device came that did not ask for it: made an extra screen.
            do { try await display.configure() } catch {
                if current() { fail(String(describing: error), token: token) }
                return
            }
            guard current() else { return }
        }
        creation = nil
        standTries = 0
        phase = .ready
        if place == .rest { kept = .resting } else { publishID(display.id) }
    }

    func release(_ requester: ObjectIdentifier) {
        guard requesters.remove(requester) != nil else { return }
        let lastWork = workRequesters.remove(requester) != nil && workRequesters.isEmpty
        if kept != nil { return }       // it left before it took the kept display
        if requesters.isEmpty,
           WorkScreenGrace.onLastLeave(ready: phase == .ready, holdsWork: lastWork && resource?.work != nil) == .keep {
            keep()
            return
        }
        if lastWork, phase == .ready { resource?.unwork?() }
        guard requesters.isEmpty else { return }
        dimensions = nil
        retire(to: .idle)
        if let standing { standUp(standing) }       // the work screen stands again for the next iPad
    }

    func checkDisplay() {
        guard creation == nil else { return }       // the displays are turning; whoever turns them checks them
        if phase == .ready, resource?.isValid() != true { lost(token: generation) }
    }

    func shutdown() {
        requesters.removeAll()
        workRequesters.removeAll()
        dimensions = nil
        retire(to: .shutdown)
    }

    /// The last iPad left its work screen: it stays as it is for `restAfter`, then rests.
    private func keep() {
        kept = .holding
        standing = dimensions
        let token = generation
        print("Work screen: the last iPad left; the Mac gets its own screen back in \(restAfter) unless one returns.")
        restTimer?.cancel()
        restTimer = Task { @MainActor [weak self, restAfter] in
            do { try await Task.sleep(for: restAfter) } catch { return }
            guard let self, !Task.isCancelled, self.generation == token, self.kept == .holding, let resource = self.resource else { return }
            self.kept = .resting
            self.creation = Task { @MainActor [weak self] in
                let rests = await resource.rest?() == true
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.creation = nil
                self.publishID(nil)
                if !rests { self.fail("the work screen could not rest", token: token) }
            }
        }
    }

    private func lost(token: UInt64) { fail("the system removed or changed the display", token: token) }

    private func fail(_ reason: String, token: UInt64) {
        guard generation == token, phase != .shutdown else { return }
        let bounded = String(reason.prefix(240))
        let anyDevice = !requesters.isEmpty
        let again = WorkScreenGrace.standsAgain(anyDevice: anyDevice, tries: standTries)
        // With no device the phase goes back to idle, so a device that connects later still gets a display made.
        retire(to: anyDevice ? .failed(bounded) : .idle)
        reportFailure(bounded)
        guard again, let standing else { return }
        standTries += 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))     // the displays settle first
            self?.standUp(standing)
        }
    }

    private func retire(to next: Phase) {
        generation &+= 1
        kept = nil
        restTimer?.cancel()
        creation?.cancel()
        creation = nil
        let old = resource
        resource = nil
        phase = next
        publishID(nil)
        old?.unwork?()          // the displays first, so the windows have a screen to go to
        old?.recoverWindows()
        old?.destroy()
    }

    static func originRight(of displays: [CGRect], size: CGSize) -> CGPoint? {
        let usable = displays.filter { !$0.isEmpty && !$0.isInfinite && !$0.isNull }
        guard let right = usable.max(by: { $0.maxX < $1.maxX }),
              right.maxX.isFinite, right.minY.isFinite,
              right.maxX >= Double(Int32.min), right.maxX < Double(Int32.max) - size.width,
              right.minY >= Double(Int32.min), right.minY < Double(Int32.max) - size.height else { return nil }
        return CGPoint(x: ceil(right.maxX), y: ceil(right.minY))
    }

    /// Where a resting display goes: at a corner of one of the displays, touching no display's edge, so the pointer has
    /// no way onto it. Nil when every corner is taken.
    static func originAtCorner(of displays: [CGRect], size: CGSize) -> CGPoint? {
        let usable = displays.filter { !$0.isEmpty && !$0.isInfinite && !$0.isNull }
        for d in usable {
            for origin in [CGPoint(x: d.maxX, y: d.maxY), CGPoint(x: d.minX - size.width, y: d.maxY),
                           CGPoint(x: d.maxX, y: d.minY - size.height), CGPoint(x: d.minX - size.width, y: d.minY - size.height)] {
                let rect = CGRect(origin: origin, size: size)
                // Sharing an edge or area with another display reads as a rectangle with some length either way.
                if usable.allSatisfy({ let i = rect.intersection($0); return i.isNull || (i.width < 0.5 && i.height < 0.5) }) { return origin }
            }
        }
        return nil
    }

    static func ownsWindow(_ frame: CGRect, bounds: CGRect) -> Bool {
        !frame.isEmpty && !bounds.isEmpty && bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }
}

// MARK: macOS display adapter

import AppKit
import ApplicationServices

extension ExtendedDesktop {
    enum Failure: Error { case screenRecordingOff, noPhysicalDisplay, configuration, verification, notListedBySCK }

    /// `workScreen`: how this Mac makes the display its main one while an iPad that asked is connected; nil (the CLI, a test
    /// host) leaves it an extra display.
    convenience init(catalog: WindowCatalog, workScreen: WorkScreen? = nil) {
        let dock = workScreen != nil ? DockKeeper.Placer() : nil
        self.init(makeDisplay: { dimensions, lost in
            guard CGPreflightScreenCaptureAccess() else { throw Failure.screenRecordingOff }
            guard !WindowCatalog.physicalDisplayIDs().isEmpty else { throw Failure.noPhysicalDisplay }
            let display = try VirtualDisplay(name: Self.name, widthPt: dimensions.widthPt, heightPt: dimensions.heightPt,
                scale: dimensions.scale, refreshHz: 60, vendorID: VirtualStage.vendorID, productID: 0x0002, serialNum: 1)
            let id = display.displayID
            var ownedBounds = CGRect.zero
            var place = WorkScreenGrace.Place.extra
            display.onTerminated = { Task { @MainActor in lost() } }
            var resource = Resource(id: id, waitUntilOnline: { await Self.waitUntilOnline(display) },
                configure: {
                    place = .extra
                    try await Self.configure(display, .extra)
                    ownedBounds = display.bounds
                    guard let content = await WindowCatalog.shareableContent(excludingDesktopWindows: false,
                        onScreenWindowsOnly: true, timeout: 3),
                        content.displays.contains(where: { $0.displayID == id }) else { throw Failure.notListedBySCK }
                    try Task.checkCancellation()
                },
                isValid: {
                    guard Self.valid(display, place) else { return false }
                    ownedBounds = place == .rest ? .zero : display.bounds
                    return true
                },
                recoverWindows: { _ = Self.recoverWindows(in: Self.recoveryBounds(display, lastKnown: ownedBounds)) },
                destroy: { display.onTerminated = nil; display.destroy() })
            if let keeper = workScreen {
                resource.work = {
                    let virtual = WorkScreen.Virtual(key: WorkScreen.key(of: id) ?? "",
                                                     size: CGSize(width: display.widthPt, height: display.heightPt))
                    let outcome = keeper.apply(virtual: virtual)
                    outcome.say()
                    guard outcome == .holding || outcome == .unchanged else { return false }
                    place = .work
                    for turn in 0..<40 {
                        // A display that mirrored the panel may come back in the panel's mode.
                        if turn % 10 == 5, !display.hasRequestedMode { display.selectRequestedMode() }
                        if Self.valid(display, .work) {
                            ownedBounds = display.bounds
                            if let to = WorkScreen.pointerHome(pointer: CGEvent(source: nil)?.location, screen: display.bounds) {
                                CGWarpMouseCursorPosition(to)
                                print("Work screen: the pointer was on another display; it is on the work screen now.")
                            }
                            Self.settleDock(dock)
                            return true
                        }
                        do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
                    }
                    // The displays did not read as planned: back to the extra screen it was, which is still a picture.
                    place = .extra
                    keeper.apply(virtual: nil).say()
                    print("Work screen: the displays did not read as planned in time; the iPad's screen stays an extra display.")
                    return false
                }
                resource.unwork = {
                    if place == .work { place = .extra }
                    keeper.apply(virtual: nil).say()
                    Self.settleDock(dock)
                }
                resource.rest = {
                    place = .rest
                    ownedBounds = .zero
                    let outcome = keeper.rest(key: WorkScreen.key(of: id) ?? "")
                    outcome.say()
                    guard outcome == .resting else { return false }
                    do {
                        for _ in 0..<40 where CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay {
                            try await Task.sleep(for: .milliseconds(50))
                        }
                        try await Self.configure(display, .rest)
                        // A window the system put back on it.
                        for _ in 0..<10 {
                            try await Task.sleep(for: .milliseconds(200))
                            if Self.recoverWindows(in: display.bounds) == 0 { break }
                        }
                    } catch {
                        if !(error is CancellationError) { print("Work screen: it could not rest (\(error)).") }
                        return false
                    }
                    Self.settleDock(dock)
                    return true
                }
                resource.settle = { Self.settleDock(dock) }
            }
            return resource
        }, publishID: { [weak catalog] in catalog?.setExtendedDesktopDisplay($0) },
        reportFailure: { print("iPad extended desktop unavailable: \($0). Physical monitors remain available; reconnect to try again.") })
    }

    /// The Dock to the main display once the displays have settled (DockKeeper.Placer): it moves with them a moment late.
    private static func settleDock(_ dock: DockKeeper.Placer?) {
        guard let dock else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            dock.settle()
        }
    }

    /// The stage's legacy wait swallows sleep cancellation. Disconnect must stop this wait.
    private static func waitUntilOnline(_ display: VirtualDisplay) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        var nextSelect = Date()
        while !Task.isCancelled, display.isAlive, Date() < deadline {
            if display.hasRequestedMode { return true }
            if display.bounds.width > 0, Date() >= nextSelect {
                display.selectRequestedMode()
                nextSelect = Date().addingTimeInterval(0.5)
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return !Task.isCancelled && display.isAlive && display.hasRequestedMode
    }

    private static func configure(_ display: VirtualDisplay, _ place: WorkScreenGrace.Place) async throws {
        let physical = WindowCatalog.physicalDisplayIDs()
        guard !physical.isEmpty else { throw Failure.noPhysicalDisplay }
        // Include other virtual screens so VirtualStage's eviction area cannot overlap this one.
        let others = WindowCatalog.onlineDisplayIDs().filter { $0 != display.displayID }
        let around = others.map { CGDisplayBounds($0) }, size = CGSize(width: display.widthPt, height: display.heightPt)
        guard let origin = (place == .rest ? originAtCorner(of: around, size: size) : nil) ?? originRight(of: around, size: size)
        else { throw Failure.configuration }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { throw Failure.configuration }
        guard CGConfigureDisplayMirrorOfDisplay(config, display.displayID, kCGNullDirectDisplay) == .success,
              CGConfigureDisplayOrigin(config, display.displayID, Int32(origin.x), Int32(origin.y)) == .success else {
            CGCancelDisplayConfiguration(config)
            throw Failure.configuration
        }
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else { throw Failure.configuration }
        for _ in 0..<20 {
            try Task.checkCancellation()
            if valid(display, place), display.bounds.origin == origin { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure.verification
    }

    /// Whether the display is as asked. `.work`: the Mac's main display with another display mirroring it (WorkScreen),
    /// so the built-in panel overlaps it by design and it is in a mirror set. `.extra`: it stands alone, clear of every
    /// physical display. `.rest`: it stands alone anywhere around them, in whatever mode; a device's turn asks its own.
    private static func valid(_ display: VirtualDisplay, _ place: WorkScreenGrace.Place) -> Bool {
        let id = display.displayID
        if place == .rest {
            return id != 0 && display.isAlive && CGDisplayIsActive(id) != 0 && CGDisplayIsInMirrorSet(id) == 0 &&
                CGMainDisplayID() != id && WindowCatalog.physicalDisplayIDs().allSatisfy { !display.bounds.intersects(CGDisplayBounds($0)) }
        }
        let pixels = display.pixelSize
        let refreshHz = CGDisplayCopyDisplayMode(id)?.refreshRate ?? 0
        guard id != 0, display.isAlive, CGDisplayIsActive(id) != 0, CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay,
              display.bounds.size == CGSize(width: display.widthPt, height: display.heightPt),
              pixels.width == display.widthPt * display.scale && pixels.height == display.heightPt * display.scale,
              abs(refreshHz - 60) < 0.5, !display.bounds.isInfinite, !display.bounds.isNull else { return false }
        if place == .work {
            return CGMainDisplayID() == id && display.bounds.origin == .zero &&
                WindowCatalog.onlineDisplayIDs().contains { $0 != id && CGDisplayMirrorsDisplay($0) == id }
        }
        let physical = WindowCatalog.physicalDisplayIDs().map { CGDisplayBounds($0) }
        return CGDisplayIsInMirrorSet(id) == 0 && !physical.isEmpty &&
            physical.allSatisfy { display.bounds.minX >= $0.maxX && !display.bounds.intersects($0) }
    }

    private static func recoveryBounds(_ display: VirtualDisplay, lastKnown: CGRect) -> CGRect {
        valid(display, .extra) ? display.bounds : lastKnown
    }

    /// How many windows it asked to move.
    private static func recoverWindows(in bounds: CGRect) -> Int {
        let physical = WindowCatalog.physicalDisplayIDs()
        guard !bounds.isEmpty, AXIsProcessTrusted(),
              let homeID = physical.first, physical.allSatisfy({ !bounds.intersects(CGDisplayBounds($0)) }),
              let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            print("iPad extended desktop cleanup: WindowServer handles remaining windows, including fullscreen windows.")
            return 0
        }
        let home = VirtualStage.usableArea(of: homeID) ?? CGDisplayBounds(homeID)
        let deadline = Date().addingTimeInterval(0.4)
        var attempted = 0
        var moved = 0
        for row in rows {
            guard attempted < 4, Date() < deadline else { break }
            guard (row[kCGWindowLayer as String] as? Int) == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary), ownsWindow(frame, bounds: bounds) else { continue }
            attempted += 1
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.05)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for window in windows.prefix(16) {
                guard Date() < deadline else { break }
                AXUIElementSetMessagingTimeout(window, 0.05)
                guard let live = WindowSizer.frame(of: window), ownsWindow(live, bounds: bounds),
                      abs(live.minX - frame.minX) < 2, abs(live.minY - frame.minY) < 2,
                      abs(live.width - frame.width) < 2, abs(live.height - frame.height) < 2 else { continue }
                guard Date() < deadline, !WindowSizer.isFullScreen(window) else { break }
                let origin = CGPoint(x: home.minX + max(0, (home.width - live.width) / 2),
                                     y: home.minY + max(0, (home.height - live.height) / 2))
                if WindowSizer.setPosition(window, origin) == .success { moved += 1 }
                break
            }
        }
        print("iPad extended desktop cleanup: \(moved) window move requests accepted. WindowServer handles remaining/fullscreen windows; physical recovery is unverified.")
        return moved
    }
}
