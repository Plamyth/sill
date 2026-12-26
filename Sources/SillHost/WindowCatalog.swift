import Foundation
import AppKit
import IOKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import StreamProtocol
import IOKit
import IOKit.graphics

/// Knows what is on the Mac: the on-screen windows, a small JPEG thumbnail of each, app icons,
/// and the installed apps for the drawer. Everything here runs on the main actor; callbacks fire
/// there too and the coordinator forwards to the network.
///
/// Idle means idle: with no client connected nothing here runs on a timer. The window list is
/// read once at startup (the coordinator's `refreshWindows()`, so the CLI can print a count) and
/// then only while at least one client is connected: every `pollInterval` when the windows have changed
/// (CatalogGlance), together with the thumbnails (ThumbnailPace). The installed-app scan runs at startup, off the main thread, and looks at the Mac's
/// other volumes when a device connects, again when they changed (`lookAtVolumesIfDue`, #370). So
/// after a spell with no client the last look can be hours old and its display gone: the coordinator
/// looks again before it builds a capture from it (CatalogLook, `lookAge`).
@MainActor
final class WindowCatalog {
    func display(id: CGDirectDisplayID) -> SCDisplay? {
        // The global desktop choice belongs to legacy stepping, never to a peer lookup.
        guard let version = topology.version, version == inventoryTopologyVersion,
              displayInventory.revision != nil else { return nil }
        return displays.first { $0.displayID == id && CGDisplayIsActive(id) != 0 }
    }

    /// The display and this process from the last look, while no display has changed since it, for a capture that then
    /// need not look again. Nil when Sill itself was not in that look: its windows must be left out of every picture.
    func desktopLook(id: CGDirectDisplayID) -> (display: SCDisplay, own: SCRunningApplication)? {
        guard let display = display(id: id), display.frame == CGDisplayBounds(id), let own = ownApplication else { return nil }
        return (display, own)
    }

    private(set) var windows: [SCWindow] = []
    private(set) var infos: [WindowInfo] = []
    private var displays: [SCDisplay] = []
    private var extendedDesktopID: CGDirectDisplayID?
    var ownedDesktopID: () -> CGDirectDisplayID? = { nil }
    private(set) var displayInventory = DisplayInventory()
    private var activationOwners: [UInt32: UInt32]?
    private var activationOwnersInventoryID: UUID?
    var onActivationWindowScopeChanged: (() -> Void)?
    var display: SCDisplay? {
        guard let version = topology.version, version == inventoryTopologyVersion,
              let selection = displayInventory.current else { return nil }
        return displays.first { $0.displayID == selection.displayID && CGDisplayIsActive($0.displayID) != 0 }
    }
    var onDisplaysChanged: (() -> Void)?
    private let topology = DisplayTopology()
    private var inventoryTopologyVersion: UInt64?
    private var resolvedDesktopDisplay: SCDisplay?
    var keepsSills = false
    private(set) var installedApps: [AppInfo] = []
    /// This process as ScreenCaptureKit lists it, from the last look: the Desktop stream leaves it
    /// out, so Sill's own windows (the pairing code above all) never reach a device. Nil when it
    /// is not listed (the CLI has no windows; see `resolveOwnApplication`).
    private(set) var ownApplication: SCRunningApplication?
    /// When the last look (`refreshWindows`) landed, on the clock that keeps counting while the Mac
    /// sleeps. Nil before the first. A capture is built from the look only while it will do
    /// (CatalogLook, the coordinator's `lookAgainIfStale`): after a spell with no device it can be a
    /// day old, its display gone (the black screen of 2026-10-28).
    private(set) var lookedAt: ContinuousClock.Instant?
    /// Seconds since the last look, nil before the first.
    var lookAge: TimeInterval? { lookedAt.map { CatalogLook.seconds(ContinuousClock.now - $0) } }

    /// Fires when the window list changes (new, closed, retitled, resized, reordered).
    var onWindowsChanged: (([WindowInfo]) -> Void)?
    /// Fires after every poll's window-list read (each `pollInterval` while a client is connected),
    /// changed or not: the Desktop's menus follow the frontmost app, and an app's menus that did
    /// not answer are read again (StreamCoordinator's `menusPolled`).
    var onPolled: (@MainActor () -> Void)?
    /// A fresh thumbnail for one window.
    var onThumbnail: ((UInt32, Data) -> Void)?
    /// An icon we have not announced yet (running or installed app). Only fires while a client is
    /// connected; with none it is just stored, and `allIcons` hands it to the next client.
    var onNewIcon: ((String, Data) -> Void)?
    /// The installed-app scan finished (it runs in the background after launch). A client that
    /// connected before this saw an empty "All apps" list; the coordinator re-sends it. Again when a
    /// later look changed the list: the volumes read, or a volume mounted or gone (#370).
    var onInstalledAppsReady: (([AppInfo]) -> Void)?

    /// Thumbnails cost a screenshot per window; only take them while someone is looking. They are
    /// taken inside the client-driven poll, so with `clientCount == 0` none are taken regardless.
    /// Setting this to true (even when already true) means "someone new is looking": the next
    /// pass re-sends every thumbnail kept, and it runs right away. The coordinator sets it in its
    /// client-connected callback, i.e. once the connection is ready and just before it sends the
    /// catalog, so the new client gets the list and icons first and then every thumbnail.
    var thumbnailsWanted = false {
        didSet { if thumbnailsWanted && clientCount > 0 { resendAllThumbnails() } }
    }

    /// This Mac's screen is locked (the coordinator's reading; LockPolicy, docs/locked-mac-plan.md): no
    /// thumbnail is taken, and none that a capture under way brings back is sent, no new icon goes out
    /// and the installed apps are not sent when their scan ends (`allIcons` and `installedApps` keep
    /// them for the unlock, which the coordinator sends). The window list is still read, so the unlock
    /// finds the windows as they are. Unlocked again: every thumbnail kept is sent again.
    var locked = false {
        didSet { if oldValue && !locked { resendAllThumbnails() } }
    }
    /// The lock's gate now (SessionLock's, set on its own queue the moment a witness says locked): asked
    /// before each thumbnail, so none is taken after the lock even before the coordinator has set `locked`.
    var isLocked: () -> Bool = { false }
    /// Locked by either: what this catalog withholds by.
    private var withholding: Bool { locked || isLocked() }
    /// What `locked` withheld from the devices that were connected: the icons announced meanwhile, and
    /// whether the installed apps' scan ended meanwhile (`takeWithheld`).
    private var withheldIcons: [String] = []
    private var appsWithheld = false

    /// What was withheld while locked, once: the coordinator sends it at the unlock to the devices that
    /// were connected before the lock (one that connected while locked gets every icon and the apps).
    func takeWithheld() -> (icons: [(bundleID: String, png: Data)], apps: Bool) {
        defer { withheldIcons = []; appsWithheld = false }
        return (withheldIcons.compactMap { id in icons[id].map { (id, $0) } }, appsWithheld)
    }

    /// Connected clients, from the server. 0→N starts polling (with an immediate pass); N→0 stops
    /// it, so an idle host makes no ScreenCaptureKit calls at all.
    ///
    /// Ordering on connect: the server reports the new count when it admits the connection (at
    /// ready, once its origin passed), just before the coordinator's `sendCatalog` runs. The pass
    /// started here awaits `SCShareableContent` (tens of ms), so it usually finishes after
    /// `sendCatalog` has already sent the list as of the last look. That is fine: when the fresh
    /// list differs, `onWindowsChanged` fires and the coordinator broadcasts it, so the client is
    /// at most one round trip stale, never a poll interval. If the refresh lands before ready,
    /// `sendCatalog` simply sends the fresh list. New icons found by that pass are broadcast, and
    /// also stored first, so `allIcons` covers a client that was not ready for the broadcast.
    var clientCount = 0 {
        didSet {
            guard clientCount != oldValue else { return }
            Stats.shared.activeClients = clientCount
            if oldValue == 0 && clientCount > 0 {
                devicesArrived()
                startPolling()
            } else if oldValue > 0 && clientCount == 0 {
                devicesLeftAt = .now
                stopPolling()
            } else if clientCount > oldValue {
                resendAllThumbnails()      // another client joined; it has no thumbnails yet
            }
        }
    }

    /// The window being streamed, if the coordinator tells us. Its thumbnail refreshes every pass
    /// because its contents are the ones changing. Nil is fine: it is then treated like any other.
    var activeWindowID: UInt32?

    /// The Desktop's stop a device stepped to (kind 47, DesktopDisplays), by its UUID: kept across sleeps,
    /// where a display's ID can change, while a device is connected and for DesktopDisplays.choiceGrace
    /// after the last one left (`clientCount`), so a reconnect or a move to the cable comes back to it and a
    /// later session begins on the main display. Nil until a device steps; while its display is unplugged
    /// the Desktop is on the main display, and back on it when it returns.
    private(set) var desktopDisplayUUID: String?
    /// When the last device left, on the clock that keeps counting while the Mac sleeps: the choice's span.
    private var devicesLeftAt: ContinuousClock.Instant?
    /// The Desktop's stops from the last look, in the cycle's order (DesktopDisplays.candidates: the main
    /// display first, never Sill's own display or macOS's stand-in, one per mirror set): the window list's
    /// `desktopDisplays`, `desktopDisplay` and `desktopDisplayNames`.
    private(set) var desktopCandidates: [DesktopDisplays.Display] = []
    /// The stop the Desktop shows, or comes back to while a window streams: `display`'s ID, or a test
    /// host's stop's (`testDisplays`). Nil with no display at all.
    private(set) var desktopDisplayID: UInt32?
    /// The displays the last look listed, which the stops are chosen among (where PR #200 puts its pool:
    /// a real display, else Sill's, else macOS's stand-in; never the stage's display, nor one gone, by role:
    /// HeadlessDesktopPolicy.pool and `headlessKind`).
    private var lookedDisplays: [SCDisplay] = []
    /// The Desktop on the main display alone (DesktopDisplays.resolve's `mainOnly`): this Mac locked, or
    /// another user on its screen (the coordinator's lock reading). The choice is kept, and the Desktop
    /// goes back to it when this is cleared.
    var mainOnly = false {
        didSet { if mainOnly != oldValue { resolveDesktopDisplay() } }
    }
    /// The displays the stage made this run (VirtualStage: a picked window's own display), by ID: never one of the
    /// Desktop's stops, also once one has gone and reads no monitor (vendor 0xFFFFFFFF) while an old look still lists it
    /// (DesktopDisplays.role). Kept for the run; an ID that now reads another display's identity is that display.
    var stageDisplayIDs: Set<CGDirectDisplayID> = []
    /// TEST ONLY (SILL_TEST_DISPLAYS on a --synthetic host, DesktopDisplaysHook): the stops a test host
    /// lists in place of this Mac's displays, the first its main display. Nil on every other host.
    var testDisplays: [DesktopDisplays.Display]? {
        didSet { resolveDesktopDisplay() }
    }
    /// The Virtual Desktop's stop (phase 2b, the coordinator's: its switch on and this Mac able to make it): the stops end
    /// with it (DesktopDisplays.candidates' `virtualDesktop`), listed before its display exists; a step onto it makes it.
    var virtualDesktopStop = false {
        didSet { if virtualDesktopStop != oldValue { resolveDesktopDisplay() } }
    }
    /// Sill's display is the Virtual Desktop (VirtualDesktopLife's role, the coordinator's): a look keeps it beside the real
    /// screens among the displays the Desktop may stream (HeadlessDesktopPolicy.pool's `virtualDesktop`), so its stop has
    /// its display from the next look on.
    var sillsAsVirtualDesktop = false
    /// The Desktop's stops, which one it shows, or their names changed: the list goes out again, and a
    /// Desktop streaming another display restarts on the one it shows now.
    var onDesktopDisplaysChanged: (() -> Void)?

    /// `--virtual-display`: the window the coordinator has moved onto the virtual display. Set right
    /// after a successful placement, cleared on release. If ScreenCaptureKit stops treating it as
    /// on-screen there (unverified), it is fetched from the full window list so its tile stays in
    /// the client's bar and the coordinator can still find it.
    var stagedWindowID: CGWindowID?

    /// A window in the plain values CatalogWindows judges it by.
    static func plain(_ w: SCWindow) -> CatalogWindows.Window {
        CatalogWindows.Window(title: w.title, appName: w.owningApplication?.applicationName,
                              bundleID: w.owningApplication?.bundleIdentifier,
                              pid: w.owningApplication?.processID ?? -1, layer: w.windowLayer,
                              width: Double(w.frame.width), height: Double(w.frame.height))
    }

    static func isSystemHelperWindow(_ w: SCWindow) -> Bool {
        (w.title ?? "").lowercased().contains("layerprobe")
    }

    nonisolated static func isPrivateApplication(_ bundleID: String) -> Bool {
        bundleID == "com.openai.sky.CUAService"
    }

    static func isShareableWindow(_ w: SCWindow) -> Bool {
        guard let app = w.owningApplication, !app.applicationName.isEmpty else { return false }
        return w.windowLayer == 0 && w.frame.width > 100 && w.frame.height > 100
            && app.processID != ownPID && !isPrivateApplication(app.bundleIdentifier)
            && !isSystemHelperWindow(w)
    }
    /// A window's identity and frame for spotting a macOS native tab switch (#366).
    static func tab(_ w: SCWindow) -> CatalogWindows.Tab {
        CatalogWindows.Tab(id: w.windowID, pid: w.owningApplication?.processID ?? -1,
                           x: Double(w.frame.origin.x), y: Double(w.frame.origin.y),
                           width: Double(w.frame.width), height: Double(w.frame.height))
    }

    /// The last look's windows, and the native tab switches still to follow (`oldID -> newID`, #366):
    /// each while its new tab is on the screen and its old window off it, or streams (CatalogWindows.
    /// mergedSwaps). The coordinator takes the streamed window's (`followTabSwap`).
    private var lastTabs: [CatalogWindows.Tab] = []
    var tabSwaps: [CGWindowID: CGWindowID] = [:]

    /// The MacBook's own screen in points, as the last look that saw it had it, kept in the preferences so a relaunch
    /// with the lid already closed still knows it (#200's). Sill's display for a Mac with no working screen is the
    /// device's size since 2026-11-18 (VirtualDesktopSize); this is kept for phase 3's choice "Same as this Mac's
    /// screen", and written only by Sill.app (`remembersBuiltIn`), never into the CLI's defaults (the assessment's
    /// defect 10).
    static var lastBuiltIn: (widthPt: Int, heightPt: Int)? {
        guard let a = UserDefaults.standard.array(forKey: builtInKey) as? [Int], a.count == 2 else { return nil }
        return (a[0], a[1])
    }
    private static let builtInKey = "lastBuiltInDisplayPoints"
    private static func rememberBuiltIn(widthPt: Int, heightPt: Int) {
        guard widthPt > 0, heightPt > 0, lastBuiltIn.map({ $0 == (widthPt, heightPt) }) != true else { return }
        UserDefaults.standard.set([widthPt, heightPt], forKey: builtInKey)
    }
    /// Whether a look writes `lastBuiltIn` (Sill.app's coordinator sets it; the CLI never does).
    var remembersBuiltIn = false
    /// The owners whose left-out windows Sill.log has named (CatalogWindows.leftOutLines): once each.
    private var leftOutNamed: Set<String> = []

    /// Window list and thumbnails, while a client is connected.
    static let pollInterval: Duration = .seconds(2)

    private var seenOrder: [UInt32] = []
    private var icons: [String: Data] = [:]
    private var announcedIcons: Set<String> = []
    private var started = false

    private var pollTask: Task<Void, Never>?
    /// The poll loop's current sleep, separate so a kick can end it early without cancelling the loop.
    private var sleeper: Task<Void, Never>?
    /// Set by a kick that arrives mid-pass: run another pass instead of sleeping.
    private var passOwed = false
    /// Each window's last capture: how the window looked, when, and the thumbnail, nil if none came. Kept with no device
    /// connected too: the next one is sent these, and no window is shot again for it.
    private var thumbs: [UInt32: (info: WindowInfo, at: ContinuousClock.Instant, jpeg: Data?)] = [:]
    /// Send every thumbnail kept, at the next pass.
    private var thumbsOwed = false
    private var lastThumbAt: ContinuousClock.Instant?
    /// No capture before this: a device just connected, or the last one failed (ThumbnailPace's rests).
    private var thumbsRestUntil: ContinuousClock.Instant?
    /// The window server's list as the last poll's look began, and when that look landed (CatalogGlance).
    private var glanced: (rows: [CatalogGlance.Row], at: ContinuousClock.Instant)?
    /// Refreshes can overlap (startup call plus the first poll); only the newest result applies.
    private var refreshSeq = 0
    private var appliedSeq = 0
    /// A look at the windows is waited for at most `lookAnswer` (AnswerWithin; CaptureRestart): a capture service that
    /// stopped answering left every look, and the switch that awaited one, waiting for good. While one is unanswered past
    /// its wait, no other is asked for `lookQuiet` (its late answer, if it comes, ends that sooner), so unanswered calls
    /// do not pile up two seconds apart. `lookAnswered`: the last look answered (false while one is unanswered).
    static let lookAnswer: TimeInterval = 5
    static let lookQuiet: TimeInterval = 30
    private var lookUnansweredSince: ContinuousClock.Instant?
    private(set) var lookAnswered = true
    private var lookRefusedAt: ContinuousClock.Instant?

    static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// TEST ONLY (SILL_TEST_NO_SCREEN=1 on a --synthetic host, set by the coordinator): the catalog
    /// never touches ScreenCaptureKit: no window list (it stays empty), no thumbnails, no display
    /// lookup, so a test host that an agent runs with a client connected asks macOS for no screen
    /// recording (every ScreenCaptureKit call is checked against the responsible app's grant, and
    /// macOS reminds the person about it once a month and after every rebuilt binary). The Desktop
    /// is the test pattern anyway. Read off the main actor by the bounded lookup below.
    nonisolated(unsafe) static var screenless = false

    /// Starts the installed-app scan, and polling if a client is already connected. `volumes`: the
    /// scan also reads the volumes of one's own (InstalledApps) once a device connects, not on a test
    /// host. Does not read the window list itself: the coordinator awaits `refreshWindows()` right after.
    func start(volumes: Bool) {
        guard !started else { return }
        started = true
        topology.onChange = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.displayInventory.invalidate()
                self.onDisplaysChanged?()
                await self.refreshWindows()
            }
        }
        scanInstalledApps(volumes: volumes)
        if clientCount > 0 { startPolling() }
    }

    func selectDisplay(_ selection: DisplaySelection) -> Bool {
        guard let version = topology.version, version == inventoryTopologyVersion else { return false }
        return displayInventory.select(selection)
    }

    func setExtendedDesktopDisplay(_ id: CGDirectDisplayID?) {
        guard extendedDesktopID != id else { return }
        if let old = extendedDesktopID { displays.removeAll { $0.displayID == old } }
        extendedDesktopID = id
        displayInventory.invalidate()
        onDisplaysChanged?()
        if clientCount > 0 { Task { @MainActor [weak self] in await self?.refreshWindows() } }
    }

    func window(id: UInt32) -> SCWindow? { windows.first { $0.windowID == id && Self.isShareableWindow($0) } }

    func activationDisplayFrames(inventoryID: UUID?) -> [UInt32: CGRect]? {
        guard let inventoryID, inventoryID == displayInventory.revision,
              let version = topology.version, version == inventoryTopologyVersion else { return nil }
        let selectable = displayInventory.infos.filter { info in
            if info.role == nil { return CGDisplayMirrorsDisplay(info.id) == kCGNullDirectDisplay }
            return info.id == extendedDesktopID && info.role == "ipadExtendedDesktop" &&
                info.isMain && CGMainDisplayID() == info.id
        }
        guard !selectable.isEmpty, Set(selectable.map(\.id)).count == selectable.count else { return nil }
        var frames: [UInt32: CGRect] = [:]
        for info in selectable {
            guard let bounds = info.bounds, bounds.isValid, let display = display(id: info.id) else { return nil }
            let frame = CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
            guard display.frame == frame, CGDisplayBounds(info.id) == frame else { return nil }
            frames[info.id] = frame
        }
        return frames
    }

    func activationWindowIDs(for displayID: UInt32, inventoryID: UUID) -> [UInt32]? {
        guard inventoryID == activationOwnersInventoryID,
              let displays = activationDisplayFrames(inventoryID: inventoryID), displays[displayID] != nil,
              let owners = activationOwners else { return nil }
        return infos.compactMap { owners[$0.id] == displayID ? $0.id : nil }
    }

    /// `window(id:)`, else one look at every window the system knows (on-screen or not). The
    /// coordinator uses it for the staged window, whose SCWindow must be fresh after the move: the
    /// probe refetched too before capturing on the virtual display. Never one of Sill's own
    /// windows, as in the catalog: a device may name any window ID in a pick, and one just above
    /// the newest it knows could be the pairing window with its code.
    func resolveWindow(id: UInt32) async -> SCWindow? {
        if let w = window(id: id) { return w }
        guard let all = await Self.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 3) else { return nil }
        return all.windows.first { $0.windowID == id && Self.isShareableWindow($0) }
    }

    /// `ownApplication`, else one look at every window (on screen or not) for this process. The
    /// on-screen look can miss Sill while it shows nothing on screen: its status item's window
    /// leaves the list while a full-screen app hides the menu bar, and a Desktop stream started
    /// then would leave nothing out, so a pairing window opened later would reach the devices. Nil
    /// when this process has no window at all (the CLI).
    func resolveOwnApplication() async -> SCRunningApplication? {
        if let own = ownApplication { return own }
        guard let all = await Self.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 3) else { return nil }
        return all.applications.first { $0.processID == Self.ownPID }
            ?? all.windows.first { Self.isOwn($0) }?.owningApplication
    }

    /// One of this process's own windows (Settings, the log, the pairing window with its code).
    static func isOwn(_ w: SCWindow) -> Bool { w.owningApplication?.processID == ownPID }

    /// The displays macOS has active now (connected, awake, drawable; Sill's own virtual display too
    /// while it exists), by ID: what the last look's display is judged against before a capture is
    /// built from it (CatalogLook). No ScreenCaptureKit call. Empty when the call fails.
    nonisolated static func activeDisplayIDs() -> [UInt32] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// The displays macOS has online now: the active ones and those asleep (a display asleep is online, not
    /// active), by ID. No ScreenCaptureKit call. Empty when the call fails.
    nonisolated static func onlineDisplayIDs() -> [UInt32] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// Whether a MacBook's lid is closed, by the lid's own sensor (IOPMrootDomain's AppleClamshellState): false with
    /// it open, and on a Mac with no lid, which has no such property. About 10 µs a read.
    nonisolated static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return (IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool) ?? false
    }

    /// The displays as `LockPolicy.displaysLine` counts them, read now ("Sill's": the stage's and the Desktop's, by their
    /// identities; off the main actor, so not by the IDs the stage made, which only a gone display needs).
    nonisolated static func displaysLine() -> String {
        let online = onlineDisplayIDs()
        let kinds = online.map { HeadlessDesktopPolicy.kind(role(of: $0, madeByStage: false), online: true) }
        return LockPolicy.displaysLine(online: online.count, active: activeDisplayIDs().count,
                                       asleep: online.filter { CGDisplayIsAsleep($0) != 0 }.count,
                                       sills: kinds.filter { $0 == .sills || $0 == .stage }.count,
                                       standIn: kinds.filter { $0 == .standIn }.count)
    }

    /// A display's role (DesktopDisplays.role) by what CoreGraphics reads of its ID now: its vendor and product, and
    /// `madeByStage`, whether the stage made this ID this run (a display it removed reads no monitor, 0xFFFFFFFF).
    nonisolated static func role(of id: CGDirectDisplayID, madeByStage: Bool) -> DesktopDisplays.Role {
        DesktopDisplays.role(vendor: CGDisplayVendorNumber(id), product: CGDisplayModelNumber(id), madeByStage: madeByStage)
    }

    /// A display's role, with the IDs the stage made this run (`stageDisplayIDs`).
    func role(of id: CGDirectDisplayID) -> DesktopDisplays.Role {
        Self.role(of: id, madeByStage: stageDisplayIDs.contains(id))
    }

    /// What Sill's Desktop display rules make of a display (HeadlessDesktopPolicy.kind): by its role, and nothing of
    /// one that has gone (a gone display's ID reads online -1).
    func headlessKind(of id: CGDirectDisplayID) -> HeadlessDesktopPolicy.Kind {
        HeadlessDesktopPolicy.kind(role(of: id), online: CGDisplayIsOnline(id) > 0)
    }

    /// `SCShareableContent`, but never for longer than `timeout`. Measured 2026-09-22: in a process
    /// without Screen Recording the call never returned once a virtual display existed (it returns
    /// promptly, with no windows, without one). The virtual-display paths use this so a hang there
    /// costs seconds and a fallback, not the coordinator's `switching` flag for good. The default
    /// catalog also uses this bound so a monitor selection cannot wait forever for inventory.
    nonisolated static func shareableContent(excludingDesktopWindows: Bool, onScreenWindowsOnly: Bool, timeout: TimeInterval) async -> SCShareableContent? {
        if screenless { return nil }                 // TEST ONLY: ScreenCaptureKit never asked
        final class Once: @unchecked Sendable {
            private let lock = NSLock(); private var done = false
            func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<SCShareableContent?, Never>) in
            SCShareableContent.getExcludingDesktopWindows(excludingDesktopWindows, onScreenWindowsOnly: onScreenWindowsOnly) { content, _ in
                if once.first() { c.resume(returning: content) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.first() { c.resume(returning: nil) }   // the late answer, if any, is dropped
            }
        }
    }

    /// Every icon we know, for a client that just connected.
    var allIcons: [(bundleID: String, png: Data)] { icons.map { ($0.key, $0.value) } }

    // MARK: Polling (only while a client is connected)

    private func startPolling() {
        guard started, pollTask == nil else { return }
        oweThumbnails()
        // A look from before a spell with no device is none to judge a tab switch by: anything happened
        // meanwhile (a tab moved out and another shown where it was read as a switch, #368's review), so
        // the first look after it sees none. The switches held from before are judged by that look
        // (CatalogWindows.mergedSwaps), as at every look.
        lastTabs = []
        pollTask = Task { @MainActor [weak self] in await self?.pollLoop() }
    }

    private func stopPolling() {
        pollTask?.cancel()
        sleeper?.cancel()
        pollTask = nil
    }

    /// One pass right away, then one every `pollInterval`, until cancelled. A pass is a window
    /// list refresh followed by whichever thumbnails are due.
    private func pollLoop() async {
        while !Task.isCancelled {
            passOwed = false
            await lookIfChanged()
            if Task.isCancelled { break }
            onPolled?()
            if thumbnailsWanted && !withholding { await refreshThumbnails() }
            if Task.isCancelled { break }
            if passOwed { continue }
            let nap = Task { _ = try? await Task.sleep(for: Self.pollInterval) }
            sleeper = nap
            await nap.value
            if sleeper == nap { sleeper = nil }
        }
    }

    /// A poll's look, unless the last one still holds (CatalogGlance): then it counts as made now (`lookAge`).
    private func lookIfChanged() async {
        let rows = Self.glance()
        if let topologyVersion = topology.version, topologyVersion == inventoryTopologyVersion, lookAnswered,
           !CatalogGlance.asks(rows, last: glanced?.rows, age: glanced.map { CatalogLook.seconds(ContinuousClock.now - $0.at) }) {
            lookedAt = .now
            return
        }
        // Refused by macOS, which may have put its alert up: the polls do not ask again at once.
        if let refused = lookRefusedAt, CatalogLook.seconds(ContinuousClock.now - refused) < Self.lookQuiet { return }
        glanced = await refreshWindows() ? (rows, .now) : nil
    }

    /// The windows on screen that can be an app's, and all of Sill's own (`ownApplication`).
    private static func glance() -> [CatalogGlance.Row] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 || pid == ownPID,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return CatalogGlance.Row(id: id, pid: pid, frame: frame, title: row[kCGWindowName as String] as? String)
        }
    }

    /// The next pass looks afresh and sends every thumbnail kept, but none is taken for a while: one taken as the
    /// displays turned for a device took ScreenCaptureKit 3.6 s, and the device's picture waited behind it (2026-12-25).
    private func oweThumbnails() {
        thumbsOwed = true
        glanced = nil
        thumbsRestUntil = max(thumbsRestUntil ?? .now, .now + .seconds(ThumbnailPace.connectRest))
    }

    /// Send every thumbnail kept, in a pass now (or right after the current one).
    private func resendAllThumbnails() {
        guard pollTask != nil else { return }
        oweThumbnails()
        passOwed = true
        sleeper?.cancel()
    }

    // MARK: Windows

    /// `evenUnanswered`: ask even while a look is unanswered (`lookQuiet`): CaptureRestart's tries, a few and spaced,
    /// each look afresh, so a capture service that answers again is found at the next try.
    @discardableResult
    func refreshWindows(evenUnanswered: Bool = false) async -> Bool {
        if evenUnanswered { return await lookOnce(evenUnanswered: true) }
        return await sharedLook { [weak self] in await self?.lookOnce(evenUnanswered: false) ?? false }
    }

    private let sharedLook = SharedLook()
    /// The Mac's displays are being turned, and a look is asked for once they have: one made now is stale when it answers
    /// and holds up the one that counts.
    var displaysTurning: () -> Bool = { false }

    private func lookOnce(evenUnanswered: Bool) async -> Bool {
        guard !displaysTurning() else { return false }
        refreshSeq += 1
        let seq = refreshSeq
        guard let topologyVersion = topology.version else { return false }
        guard !Self.screenless else { return false }      // TEST ONLY: ScreenCaptureKit never asked
        guard let content = await lookAtWindows(evenUnanswered: evenUnanswered) else { return false }
        // An app's own windows only (CatalogWindows): no widgets, wallpaper or backstop, nothing of
        // Sill's, and no helper's window (LayerProbeParent, macOS's own interface, a tool's overlay).
        let plain = content.windows.map(Self.plain)
        var visible = zip(content.windows, plain).filter { CatalogWindows.lists($1, ownPID: Self.ownPID) && $0.owningApplication.map({ !Self.isPrivateApplication($0.bundleIdentifier) }) == true }.map(\.0)
        let currentTabs = visible.map(Self.tab)
        let onScreen = Set(currentTabs.map(\.id))
        let swaps = CatalogWindows.tabSwaps(from: lastTabs, to: currentTabs)
        // The staged window, if the on-screen list dropped it without another tab of its window taking its
        // place, in this look or one the coordinator has not followed yet (#366): one extra
        // SCShareableContent call per poll, and only then. Fetched before the sequence check so its await
        // cannot let an older refresh overwrite a newer one.
        var pinned: SCWindow? = nil
        if let id = stagedWindowID,
           CatalogWindows.mergedSwaps(existing: tabSwaps, next: swaps, onScreen: onScreen, streaming: activeWindowID)[id] == nil,
           !content.windows.contains(where: { $0.windowID == id }),
           let all = await Self.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 3) {
            pinned = all.windows.first { $0.windowID == id && Self.isShareableWindow($0) }
            if pinned != nil { print("Catalog: the staged window \(id) is not in the on-screen list; pinned it from the full list.") }
        }
        guard seq > appliedSeq, topology.version == topologyVersion else { return false }
        appliedSeq = seq
        inventoryTopologyVersion = topologyVersion
        updateDisplays(content.displays)
        lookedAt = .now
        ownApplication = content.applications.first { $0.processID == Self.ownPID }
        if remembersBuiltIn, let b = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }) {
            Self.rememberBuiltIn(widthPt: b.width, heightPt: b.height)
        }
        lookedDisplays = HeadlessDesktopPolicy.pool(content.displays, kind: { self.headlessKind(of: $0.displayID) }, sillsFirst: keepsSills,
                                                    virtualDesktop: sillsAsVirtualDesktop)
        resolveDesktopDisplay()
        // Merged again after the await above: the coordinator may have followed one meanwhile.
        tabSwaps = CatalogWindows.mergedSwaps(existing: tabSwaps, next: swaps, onScreen: onScreen, streaming: activeWindowID)
        for line in CatalogWindows.leftOutLines(plain, ownPID: Self.ownPID, named: &leftOutNamed) { print(line) }
        if let pinned, !visible.contains(where: { $0.windowID == pinned.windowID }) { visible.append(pinned) }
        lastTabs = visible.map(Self.tab)
        // The system's order is not front-to-back and shuffles between polls. The brief wants a
        // fixed order in the bar, so keep first-seen order (a native tab taking its previous tab's
        // slot, #366) and append newcomers.
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.windowID, $0) })
        seenOrder = CatalogWindows.orderedIDs(seenOrder: seenOrder, currentIDs: visible.map(\.windowID), swaps: swaps)
        let ordered = seenOrder.compactMap { byID[$0] }
        // Where each window is, on its own display, and in front of which (MacParity.windowFrames): a device that
        // shows the display knows which title bar its finger is on. A window moving changes its info and so the
        // list, at most once a poll; its thumbnail does not (`refreshThumbnails` compares `withoutFrame`).
        let placed = WindowFrames.frames(of: ordered.map { WindowFrames.Place(id: $0.windowID, rect: $0.frame) },
                                         displays: displays.map { ($0.displayID, $0.frame) }, front: Self.frontToBack())
        let newInfos = ordered.map { w in
            WindowInfo(id: w.windowID,
                       title: w.title ?? "",
                       appName: w.owningApplication?.applicationName ?? "",
                       bundleID: w.owningApplication?.bundleIdentifier ?? "",
                       width: Int(w.frame.width), height: Int(w.frame.height), frame: placed[w.windowID])
        }
        let frames = activationDisplayFrames(inventoryID: displayInventory.revision)
        var owners: [UInt32: UInt32]? = frames == nil ? nil : [:]
        if let frames {
            for window in ordered {
                guard let frame = WindowSizer.liveBounds(of: window.windowID) ?? (!window.isOnScreen ? window.frame : nil),
                      WindowDisplayScope.valid(frame) else { continue }
                if let owner = WindowDisplayScope.owner(of: frame, displays: frames) { owners?[window.windowID] = owner }
            }
        }
        let ownerScopeChanged = owners != activationOwners || activationOwnersInventoryID != displayInventory.revision
        activationOwners = owners
        activationOwnersInventoryID = displayInventory.revision
        windows = ordered
        Stats.shared.windowCount = ordered.count
        for w in ordered { announceIconIfNeeded(for: w.owningApplication) }
        if newInfos != infos {
            infos = newInfos
            onWindowsChanged?(newInfos)
        } else if ownerScopeChanged {
            onActivationWindowScopeChanged?()
        }
        return true
    }

    /// The on-screen windows' ids, front to back, as the window server lists them.
    nonisolated private static func frontToBack() -> [UInt32] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
    }

    private func updateDisplays(_ candidates: [SCDisplay]) {
        let physical = Set(Self.physicalDisplayIDs())
        // The iPad extension shares the Desktop's vendor and product. Only the live owner identifies our Desktop.
        let desktopID = ownedDesktopID().flatMap { id in
            id != 0 && id != extendedDesktopID && role(of: id) == .sillDesktop ? id : nil
        }
        displays = candidates.filter { display in
            let id = display.displayID
            if id == desktopID { return CGDisplayIsActive(id) > 0 }
            return Self.admitsDisplay(id: id, active: CGDisplayIsActive(id) != 0,
                sillVirtual: CGDisplayVendorNumber(id) == VirtualStage.vendorID,
                physical: physical.contains(id), ownedID: extendedDesktopID)
        }.sorted { $0.displayID < $1.displayID }
        var infos = DisplayInventory.uniqueStableIdentities(displays.enumerated().map { index, display in
            let id = display.displayID
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            let uuid = physical.contains(id) && id != extendedDesktopID && id != desktopID && CGDisplayVendorNumber(id) != VirtualStage.vendorID
                ? CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() : nil
            let stableIdentity = uuid.map { "cgdisplay:" + (CFUUIDCreateString(nil, $0) as String).lowercased() }
            let rect = CGDisplayBounds(id)
            let bounds = DisplayBounds(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
            return DisplayInfo(id: id, name: id == extendedDesktopID ? ExtendedDesktop.name : screen?.localizedName ?? "모니터 \(index + 1)",
                               width: display.width, height: display.height, isMain: id == CGMainDisplayID(),
                               role: id != 0 && id == extendedDesktopID ? "ipadExtendedDesktop" : nil,
                               stableIdentity: stableIdentity, bounds: bounds.isValid ? bounds : nil)
        })
        if let desktopID, let index = infos.firstIndex(where: { $0.id == desktopID }) {
            infos[index].role = sillsAsVirtualDesktop ? "sillVirtualDesktop" : "sillHeadless"
        }
        let signatures = displays.map { display in
            let uuid = CGDisplayCreateUUIDFromDisplayID(display.displayID)?.takeRetainedValue()
            return "\(uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "")/\(display.frame)"
        }
        if displayInventory.update(infos, signatures: signatures) {
            print("Catalog: displays \(infos.map { "\($0.id)\($0.isMain ? " main" : "")\($0.role.map { " " + $0 } ?? "")" }.joined(separator: ", ")).")
            onDisplaysChanged?()
        }
    }

    static func admitsDisplay(id: UInt32, active: Bool, sillVirtual: Bool, physical: Bool, ownedID: UInt32?) -> Bool {
        active && ((id != 0 && id == ownedID) || (!sillVirtual && physical))
    }



    static func physicalDisplayIDs() -> [CGDirectDisplayID] {
        let hardware = hardwareDisplays()
        return onlineDisplayIDs().filter { id in
            CGDisplayIsActive(id) != 0 && CGDisplayVendorNumber(id) != VirtualStage.vendorID &&
                (CGDisplayIsBuiltin(id) != 0 || hardware.contains { $0.matches(id) })
        }.sorted { $0 < $1 }
    }

    private struct HardwareDisplay {
        let vendor: UInt32
        let product: UInt32
        let serial: UInt32?

        func matches(_ id: CGDirectDisplayID) -> Bool {
            vendor == CGDisplayVendorNumber(id) && product == CGDisplayModelNumber(id) &&
                (serial == nil || serial == 0 || serial == CGDisplaySerialNumber(id))
        }
    }

    /// Hardware registry entries keep Sidecar, AirPlay and software displays out of the chooser.
    private static func hardwareDisplays() -> [HardwareDisplay] {
        var result: [HardwareDisplay] = []
        for serviceClass in ["IODisplayConnect", "IOMobileFramebuffer"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(serviceClass), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                if serviceClass == "IODisplayConnect",
                   let info = IODisplayCreateInfoDictionary(service, 0)?.takeRetainedValue() as? [String: Any],
                   let vendor = info["DisplayVendorID"] as? NSNumber, let product = info["DisplayProductID"] as? NSNumber {
                    result.append(HardwareDisplay(vendor: vendor.uint32Value, product: product.uint32Value,
                                                  serial: (info["DisplaySerialNumber"] as? NSNumber)?.uint32Value))
                } else if let attributes = IORegistryEntryCreateCFProperty(service, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                          let productAttributes = attributes["ProductAttributes"] as? [String: Any],
                          let vendor = productAttributes["LegacyManufacturerID"] as? NSNumber,
                          let product = productAttributes["ProductID"] as? NSNumber {
                    result.append(HardwareDisplay(vendor: vendor.uint32Value, product: product.uint32Value,
                                                  serial: (productAttributes["SerialNumber"] as? NSNumber)?.uint32Value))
                }
            }
        }
        return result
    }

    /// `refreshWindows`' one ScreenCaptureKit call, waited for at most `lookAnswer`, and not made while an unanswered
    /// one is younger than `lookQuiet` (but `evenUnanswered`); nil when it failed, did not answer, or was not made
    /// (`lookAnswered` says which).
    private func lookAtWindows(evenUnanswered: Bool) async -> SCShareableContent? {
        if !evenUnanswered, let since = lookUnansweredSince, CatalogLook.seconds(ContinuousClock.now - since) < Self.lookQuiet {
            lookAnswered = false
            return nil
        }
        lookUnansweredSince = nil
        do {
            let content: SCShareableContent = try await AnswerWithin.wait(seconds: Self.lookAnswer, what: "a look at the windows") { answer in
                SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
                    if let content { answer(.success(content)) } else { answer(.failure(error ?? (CancellationError() as Error))) }
                }
            } late: { [weak self] _, behind in
                Task { @MainActor in
                    print("Catalog: ScreenCaptureKit answered a look at the windows \(AnswerWithin.words(CaptureRestart.tenths(behind))) late.")
                    self?.lookUnansweredSince = nil
                }
            }
            lookAnswered = true
            lookRefusedAt = nil
            return content
        } catch let noAnswer as AnswerWithin.NoAnswer {
            lookAnswered = false
            lookUnansweredSince = .now
            print("Catalog: \(noAnswer.description); no other look for \(AnswerWithin.words(Self.lookQuiet)) unless it answers.")
            return nil
        } catch {
            lookAnswered = true      // it answered, with an error (as the plain call's `try?` took it)
            if (error as? SCStreamError)?.code == .userDeclined { lookRefusedAt = .now }
            return nil
        }
    }

    /// Steps the Desktop to the stop after the one it shows (kind 47), from the last look: kept by its
    /// UUID, and `display` at once. Nil with fewer than two stops, or while only the main display shows.
    func chooseNextDesktopDisplay() -> DesktopDisplays.Display? {
        guard !mainOnly, let next = DesktopDisplays.next(after: desktopDisplayID, in: desktopCandidates) else { return nil }
        chooseDesktopDisplay(next.uuid)
        return next
    }

    /// The Desktop's stop by UUID (nil: none chosen, the main display), and `display` from the last look
    /// at once.
    func chooseDesktopDisplay(_ uuid: String?) {
        desktopDisplayUUID = uuid
        resolveDesktopDisplay()
    }

    /// The stop the Desktop shows now, if it is one.
    var desktopStop: DesktopDisplays.Display? { desktopCandidates.first { $0.id == desktopDisplayID } }

    /// The main display as the last look has it, whatever the Desktop shows: the Desktop's sound is built
    /// on it (the coordinator's `makeAudioSource`), so a step never restarts the sound. Else macOS's first.
    var mainDisplay: SCDisplay? { lookedDisplays.first { $0.displayID == CGMainDisplayID() } ?? lookedDisplays.first }

    /// A device is connected again after none was: a choice older than its span is forgotten, so the
    /// session begins on the main display (DesktopDisplays.keepsChoice); and the Apps list looks at the
    /// volumes when that is due.
    private func devicesArrived() {
        lookAtVolumesIfDue()                // the Apps list's second look, when it is due (#370)
        defer { devicesLeftAt = nil }
        guard desktopDisplayUUID != nil, let left = devicesLeftAt else { return }
        let gone = CatalogLook.seconds(ContinuousClock.now - left)
        if !DesktopDisplays.keepsChoice(devices: 0, leftAt: 0, now: gone) { chooseDesktopDisplay(nil) }
    }

    /// `display` from the last look (DesktopDisplays.resolve): the main display while `mainOnly`; else the
    /// stop a device stepped to while it is connected; else the main display, with Virtual Display on or
    /// off (issue #345). With no stop at all (every display Sill's own or macOS's stand-in): the main
    /// display, else macOS's first, as before. The Virtual Desktop's stop before its display exists: the main
    /// display meanwhile (DesktopDisplays.streamed).
    private func resolveDesktopDisplay() {
        let before = (desktopCandidates.map(\.id), desktopCandidates.map(\.name), desktopDisplayID)
        let stops = testDisplays ?? lookedDisplays.map(described)
        desktopCandidates = DesktopDisplays.candidates(stops, main: testDisplays?.first?.id ?? CGMainDisplayID(),
                                                       virtualDesktop: virtualDesktopStop)
        let id = DesktopDisplays.streamed(chosen: desktopDisplayUUID, among: desktopCandidates, mainOnly: mainOnly)?.id
        resolvedDesktopDisplay = lookedDisplays.first { $0.displayID == id } ?? mainDisplay
        desktopDisplayID = testDisplays != nil ? id : resolvedDesktopDisplay?.displayID
        if before != (desktopCandidates.map(\.id), desktopCandidates.map(\.name), desktopDisplayID) {
            onDesktopDisplaysChanged?()
        }
    }

    /// A display as DesktopDisplays judges it: its UUID, frame, what it is (the stage's by the IDs the stage made, or
    /// by its identity read now: DesktopDisplays.role), whether it is there now, the display it mirrors, its refresh
    /// rate and its name.
    private func described(_ d: SCDisplay) -> DesktopDisplays.Display {
        let id = d.displayID
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        let mirrors = CGDisplayMirrorsDisplay(id)
        let refresh = CGDisplayCopyDisplayMode(id).map { $0.refreshRate }
        return DesktopDisplays.Display(id: id, uuid: uuid ?? "display \(id)", frame: d.frame,
                                       role: role(of: id), online: CGDisplayIsOnline(id) > 0,   // a gone display's ID reads -1
                                       mirrors: mirrors == kCGNullDirectDisplay ? nil : mirrors,
                                       refreshHz: refresh.flatMap { $0 > 0 ? $0 : nil },
                                       name: VirtualStage.screen(for: id)?.localizedName)
    }

    /// Sends the thumbnails kept when a device is owed them, then takes at most one (ThumbnailPace).
    private func refreshThumbnails() async {
        guard !Self.screenless else { return }      // TEST ONLY: no captures either
        let now = ContinuousClock.now
        let infoByID = Dictionary(uniqueKeysWithValues: infos.map { ($0.id, $0) })
        thumbs = thumbs.filter { infoByID[$0.key] != nil }      // forget closed windows
        if thumbsOwed {
            thumbsOwed = false
            for info in infos { if let jpeg = thumbs[info.id]?.jpeg { onThumbnail?(info.id, jpeg) } }
        }
        if let until = thumbsRestUntil, now < until { return }
        let paced = windows.compactMap { w -> ThumbnailPace.Window? in
            guard let info = infoByID[w.windowID] else { return nil }
            let last = thumbs[w.windowID]
            return ThumbnailPace.Window(id: w.windowID, age: last.map { CatalogLook.seconds(now - $0.at) },
                                        changed: last.map { $0.info.withoutFrame != info.withoutFrame } ?? false)
        }
        guard let id = ThumbnailPace.pick(paced, active: activeWindowID, sinceLast: lastThumbAt.map { CatalogLook.seconds(now - $0) }),
              let w = windows.first(where: { $0.windowID == id }), let info = infoByID[id] else { return }
        lastThumbAt = now
        thumbs[id] = (info, now, thumbs[id]?.jpeg)
        // 2× the 104×66 pt tile in the client's bar. Fit the window's aspect inside that box.
        let box = CGSize(width: 208, height: 132)
        let sf = min(box.width / w.frame.width, box.height / w.frame.height)
        let config = SCStreamConfiguration()
        config.width = max(2, Int(w.frame.width * sf))
        config.height = max(2, Int(w.frame.height * sf))
        config.showsCursor = false
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config)
        } catch {
            let refused = (error as? SCStreamError)?.code == .userDeclined
            let rest = refused ? ThumbnailPace.refusedRest : ThumbnailPace.failedRest
            thumbsRestUntil = now + .seconds(rest)
            print("Catalog: window \(id)'s thumbnail \(refused ? "was refused by macOS" : "failed") (\((error as NSError).code)); no other for \(Int(rest)) s.")
            return
        }
        // Locked while it was taken: dropped, and due again after the unlock.
        if withholding { thumbs[id] = nil; return }
        guard let jpeg = Self.jpeg(image, quality: 0.6) else { return }
        thumbs[id] = (info, now, jpeg)
        onThumbnail?(id, jpeg)
    }

    // MARK: Icons

    private func announceIconIfNeeded(for app: SCRunningApplication?) {
        guard let app else { return }
        let id = app.bundleIdentifier
        guard !id.isEmpty, !announcedIcons.contains(id) else { return }
        let image = NSRunningApplication(processIdentifier: app.processID)?.icon
            ?? NSWorkspace.shared.icon(forFile: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path ?? "")
        guard let png = Self.png(image, size: 64) else { return }
        announce(bundleID: id, png: png)
    }

    private func announce(bundleID: String, png: Data) {
        icons[bundleID] = png
        announcedIcons.insert(bundleID)
        // With nobody connected a broadcast reaches no one; `allIcons` carries it to the next client.
        // While locked it waits for the unlock (`takeWithheld`).
        if clientCount > 0 && !withholding { onNewIcon?(bundleID, png) } else if withholding { withheldIcons.append(bundleID) }
    }

    // MARK: Installed apps

    /// At startup: this Mac's own disk, at once. The second look, with the volumes of one's own too
    /// (InstalledApps, #370), waits for a device (`lookAtVolumesIfDue`), and a test host never takes it:
    /// macOS would ask the app that runs it (Terminal, an agent's) whether it may read a removable volume.
    private func scanInstalledApps(volumes: Bool) {
        readsVolumes = volumes
        lookAtApps(volumes: false, cause: nil)
        lookAtVolumesIfDue()
    }

    /// The second look, when it is due (InstalledApps.secondLookDue): a device is connected, and the
    /// volumes of one's own are not the ones the last second look was asked with. So macOS's question
    /// whether Sill may read a removable volume comes when a device connects, never at a login. The
    /// mount table and the I/O Registry: nothing on a volume is read here.
    private func lookAtVolumesIfDue() {
        guard readsVolumes else { return }
        let own = InstalledApps.volumes(InstalledApps.mounted())
        guard InstalledApps.secondLookDue(devices: clientCount, own: own, asked: volumesAsked) else { return }
        let cause: String? = volumesAsked == nil ? nil : "the volumes changed"
        volumesAsked = own
        lookAtApps(volumes: true, cause: cause)
    }

    /// The looks run here, one after another, in the order asked. A queue of its own rather than the
    /// cooperative pool: a look at a removable volume can wait for as long as macOS's question whether
    /// Sill may read it goes unanswered (the first look reads no other volume, so the Mac's own apps
    /// never wait for it).
    nonisolated private static let appsQueue = DispatchQueue(label: "me.saffer.sill.installed-apps", qos: .utility)
    /// The bundle IDs whose icons a look has rendered: a later look renders only new ones. On `appsQueue` alone.
    nonisolated(unsafe) private static var iconsRendered: Set<String> = []
    /// Each look's number, and the newest one that landed: a look that lands after a newer one is dropped.
    private var appsLooks = 0
    private var appsLookLanded = 0
    /// Where each listed app is, from the look that landed: a launch's way to an app Launch Services
    /// does not know (one on another disk it never registered, #370).
    private var installedPaths: [String: String] = [:]
    /// This host takes the second look (`start(volumes:)`): not a test host.
    private var readsVolumes = false
    /// The volumes of one's own (InstalledApps.volumes) when the newest look at them was asked for, nil
    /// before one was: a change that leaves them as they were brings no look, also while a look waits
    /// on macOS's question (Time Machine mounts its snapshots every hour).
    private var volumesAsked: [String]?
    private var volumeObservers: [NSObjectProtocol] = []
    private var volumesSettle: Task<Void, Never>?
    /// How long after a volume mounts, unmounts or is renamed the volumes are looked at: a disk with
    /// several volumes mounts them one by one.
    static let volumesSettleTime: Duration = .seconds(2)

    /// This Mac's applications folders, read by every look in this order (the first bundle with an ID wins).
    /// Both Utilities folders are read twice, as a folder inside /Applications or /System/Applications and as
    /// given: harmless, since the first bundle with an ID wins and the second read finds the same ones.
    nonisolated private static var applicationFolders: [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
    }

    /// One look, off the main thread: listing ~100 bundles and rendering their icons takes 150–300 ms,
    /// which on the main actor would hold up startup and the first window refresh, so all of it runs on
    /// `appsQueue` and only the results hop back. Without `volumes` it reads this Mac's own disk alone;
    /// with them, also the Applications folder at the top of each volume of one's own, and what a link
    /// or an alias points at there. `cause`: why it looks again, nil for the first look of each kind.
    private func lookAtApps(volumes: Bool, cause: String?) {
        appsLooks += 1
        let look = appsLooks
        Self.appsQueue.async { [weak self] in
            let t0 = Date()
            let own = volumes ? InstalledApps.volumes(InstalledApps.mounted()) : nil
            let read = InstalledApps.applicationFolders(on: own ?? [])
            let found = InstalledApps.find(in: Self.applicationFolders + read, reach: InstalledApps.Reach(volumes: own))
            let t1 = Date()
            let rendered = Self.renderIcons(found)
            let t2 = Date()
            let took = "\(Int(t1.timeIntervalSince(t0) * 1000)) ms (+ icons \(Int(t2.timeIntervalSince(t1) * 1000)) ms"
            if let own {
                // Only with a volume of one's own, or after a change: a Mac with none prints what it always did.
                if !own.isEmpty || cause != nil {
                    let listed: [String] = read.map { folder -> String in
                        "\(folder): \(found.filter { InstalledApps.inside($0.path, folder) }.count)"
                    }
                    let with: String = own.isEmpty ? "no other volume" : own.joined(separator: ", ")
                    let why: String = cause.map { " (\($0))" } ?? ""
                    let from: String = listed.isEmpty ? "" : "; listed from " + listed.joined(separator: ", ")
                    print("installed apps with \(with)\(why): \(found.count) in \(took))\(from)")
                }
            } else {
                print("installed apps: \(found.count) in \(took), off the main thread)")
            }
            Task { @MainActor in self?.installedAppsFound(found, icons: rendered, look: look) }
        }
    }

    /// The icons of the apps no earlier look rendered, 64 pixels square. On `appsQueue` alone.
    nonisolated private static func renderIcons(_ found: [InstalledApps.App]) -> [(bundleID: String, png: Data)] {
        var rendered: [(bundleID: String, png: Data)] = []
        for app in found where !iconsRendered.contains(app.bundleID) {
            iconsRendered.insert(app.bundleID)
            if let icon = png(NSWorkspace.shared.icon(forFile: app.path), size: 64) { rendered.append((app.bundleID, icon)) }
        }
        return rendered
    }

    private func installedAppsFound(_ found: [InstalledApps.App], icons rendered: [(bundleID: String, png: Data)], look: Int) {
        // A running app's icon, announced by a window refresh meanwhile, wins over the file icon. A look's
        // icons count even when a newer look landed first: that one renders none of them again.
        for (id, png) in rendered where !announcedIcons.contains(id) { announce(bundleID: id, png: png) }
        guard look > appsLookLanded else { return }
        let first = appsLookLanded == 0
        appsLookLanded = look
        let apps = found.map { AppInfo(name: $0.name, bundleID: $0.bundleID) }
        let changed = apps != installedApps
        installedApps = apps
        installedPaths = Dictionary(found.map { ($0.bundleID, $0.path) }, uniquingKeysWith: { kept, _ in kept })
        // The first look always goes out (a device that connected before it saw an empty list), a later
        // one when it changed the list.
        guard first || changed else { return }
        if clientCount > 0 && !withholding { onInstalledAppsReady?(apps) } else if withholding { appsWithheld = true }   // the unlock sends them
    }

    /// Where the Apps list found the app with this bundle ID, if it did: a launch's way to an app Launch
    /// Services does not know (one on another disk it never registered, #370).
    func installedAppURL(for bundleID: String) -> URL? {
        installedPaths[bundleID].map { URL(fileURLWithPath: $0) }
    }

    /// Under the AppKit loop (Sill.app; the CLI's dispatchMain never delivers these): a volume mounted,
    /// unmounted or renamed brings a look at the volumes again, `volumesSettleTime` after the last of a
    /// burst, when it is due (`lookAtVolumesIfDue`): while a device is connected, and when the volumes of
    /// one's own are not the ones the newest look was asked for with. A disk image, a share or Recovery
    /// coming and going brings none; a change with no device connected waits for the next one.
    func watchVolumes() {
        guard volumeObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            volumeObservers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.volumesChanged() }
            })
        }
    }

    private func volumesChanged() {
        volumesSettle?.cancel()
        volumesSettle = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.volumesSettleTime)
            guard !Task.isCancelled, let self else { return }
            self.lookAtVolumesIfDue()
        }
    }

    // MARK: Image encoding (thread-safe)

    nonisolated private static func jpeg(_ image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Draws into its own bitmap context, so it is safe off the main thread.
    nonisolated private static func png(_ image: NSImage, size: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

/// The counter changes on the CoreGraphics callback thread, before the main actor handles loss.
private final class DisplayTopology: @unchecked Sendable {
    private let lock = NSLock()
    private var counter: UInt64 = 0
    private var configuring = false
    private var registered = false
    private var handler: (@Sendable () -> Void)?
    var onChange: (@Sendable () -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return handler }
        set { lock.lock(); defer { lock.unlock() }; handler = newValue }
    }
    var version: UInt64? {
        lock.lock(); defer { lock.unlock() }
        return registered && !configuring ? counter : nil
    }

    private static let callback: CGDisplayReconfigurationCallBack = { _, flags, context in
        guard let context else { return }
        let topology = Unmanaged<DisplayTopology>.fromOpaque(context).takeUnretainedValue()
        topology.lock.lock()
        topology.counter &+= 1
        topology.configuring = flags.contains(.beginConfigurationFlag)
        let onChange = topology.handler
        topology.lock.unlock()
        onChange?()
    }

    init() {
        let result = CGDisplayRegisterReconfigurationCallback(Self.callback, Unmanaged.passUnretained(self).toOpaque())
        lock.lock()
        registered = result == .success
        lock.unlock()
    }

    deinit {
        if registered { CGDisplayRemoveReconfigurationCallback(Self.callback, Unmanaged.passUnretained(self).toOpaque()) }
    }
}
