import Foundation
import CoreGraphics
import StreamProtocol

@MainActor
final class PeerStreamSession {
    private(set) var state = PeerStreamState()
    private(set) var description: PeerCaptureDescription?
    private(set) var admission = SourcePublicationAdmission()
    private let driver: any PeerCaptureDriver
    private let configuration: () -> HostConfig
    private let inventory: () -> DisplayInventory
    private var viewport: Viewport?
    private var worker: Task<Void, Never>?
    private var desired: PeerStreamState.Ticket?
    private var transportEpoch: UUID?
    // Keep the identity selected by this lane while the catalog is rebuilding.
    // Restoring it still requires a fresh, matching inventory after unlock.
    private(set) var displayIdentity: String?
    private var selectedPhysicalDisplay: DisplayInfo?
    private var recoveryAttempted = false
    /// A resolve or a start that threw is tried again, `startRetryLimit` times `startRetryDelay` apart: for some seconds
    /// after the displays change macOS's screen capture answers late, past the bounded look (3 s) and start (5 s). On
    /// 2026-12-18 at 17:38:09 the work screen's start answered 0.9 s late, the lane gave up at once and the iPad got no
    /// picture. A capture that stops by itself has its own single recovery (`recoveryAttempted`).
    static let startRetryLimit = 3
    private let startRetryDelay: Duration
    private var startRetries = 0
    private var captureAttempt: UUID?
    private var stoppedCapture: UUID?
    private var configurationRevision: UInt64 = 0
    private var appliedConfigurationRevision: UInt64 = 0
    private struct LaunchIntent {
        let token: UUID
        let bundle: String
        let deadline: ContinuousClock.Instant
        var completed = false
    }
    private var launchIntent: LaunchIntent?
    private var launchExpiry: Task<Void, Never>?
    private let launchTimeout: Duration
    var supportsScopedInput = false
    var onChanged: (() -> Void)?
    var onScopeInvalidated: (() -> Void)?
    /// The listed display that shows what this one showed, once this one can no longer be captured: the work screen while
    /// the built-in panel mirrors it, the Mac's own main display once the work screen rests.
    var standIn: ((UInt32) -> UInt32?)?
    /// The Mac's displays are turning or about to: a capture of one started now stalls until its time runs out (5 s; on
    /// 2026-12-25 at 19:25:49 the iPad's first picture came 11 s after its hello, the work screen being ready after 1 s).
    /// A Desktop start waits for this to end, at most `turnWait`.
    var displaysTurning: (() -> Bool)?
    static let turnWait: Duration = .seconds(4)
    var prepare: ((VideoEpoch, SourcePublicationAdmission) -> Void)?
    var commit: ((VideoEpoch, SourcePublicationAdmission, @escaping () -> Void) -> Void)?
    var output: ((StreamMessage, UUID) -> Void)?
    var reset: ((UUID?) -> Void)?

    init(driver: any PeerCaptureDriver, configuration: @escaping () -> HostConfig,
         inventory: @escaping () -> DisplayInventory, launchTimeout: Duration = .seconds(10),
         startRetryDelay: Duration = .seconds(1)) {
        self.driver = driver
        self.startRetryDelay = startRetryDelay
        self.configuration = configuration
        self.inventory = inventory
        self.launchTimeout = launchTimeout
    }

    var source: StreamSource { state.source }
    var epoch: VideoEpoch? { state.epoch }
    var generation: String { state.generation }
    var selectionRevision: String { state.revision }
    var incarnation: UUID { state.incarnation }
    var isClosed: Bool { state.closed }
    var hasPendingLaunch: Bool { launchIntent != nil }
    var softwareEncoder: Bool { driver.usesSoftwareEncoder }
    var currentDisplayID: UInt32? { state.display?.displayID }

    func select(_ request: SourceRequest) {
        let snapshot = inventory()
        let display: DisplaySelection?
        if request.source == .desktop {
            let id = state.display?.displayID ?? snapshot.infos.first(where: { $0.isMain && $0.role == nil })?.id
                ?? snapshot.infos.first(where: { $0.role == "sillHeadless" })?.id
            display = id.flatMap { id in snapshot.revision.map { DisplaySelection(displayID: id, inventoryID: $0) } }
        } else { display = nil }
        select(source: request.source, display: display, origin: request.origin, revision: request.selectionRevision)
    }

    func selectDisplay(_ request: DisplaySelection) {
        select(source: .desktop, display: request, origin: request.origin, revision: request.selectionRevision)
    }

    private func select(source: StreamSource, display: DisplaySelection?, origin: SourceRequest.Origin?, revision: String?) {
        guard !state.closed else { return }
        let snapshot = inventory()
        // A repeat of the already presented source is observational; it does not replace an encoder.
        if origin != .automatic, state.pending == nil, state.epoch != nil, state.source == source,
           (source != .desktop || (display.map(snapshot.contains) == true &&
                state.display?.displayID == display?.displayID &&
                display.flatMap { snapshot.identity(of: $0.displayID) } == displayIdentity)),
           driver.currentBounds() == description?.bounds {
            cancelLaunch()
            refreshDisplay(in: snapshot)
            state.acknowledgeCurrentSelection()
            onChanged?()
            driver.requestKeyframe()
            return
        }
        // The display being started, asked for again (the lane went to the work screen itself, then the device picks it).
        if origin != .automatic, source == .desktop, let display, let pending = state.pending, pending.source == .desktop,
           pending.display?.displayID == display.displayID, pending.display?.inventoryID == display.inventoryID,
           snapshot.contains(display) {
            cancelLaunch()
            state.acknowledgePendingSelection()
            onChanged?()
            return
        }
        guard let ticket = state.request(source, display: display, origin: origin, revision: revision, inventory: snapshot) else {
            onChanged?()
            return
        }
        cancelLaunch()
        displayIdentity = display.flatMap { snapshot.identity(of: $0.displayID) }
        recoveryAttempted = false
        startRetries = 0
        enqueue(ticket)
    }

    private func enqueue(_ ticket: PeerStreamState.Ticket) {
        admission.invalidate()
        captureAttempt = nil
        driver.onStopped = nil
        admission = SourcePublicationAdmission()
        onScopeInvalidated?()
        resetTransport()
        desired = ticket
        onChanged?()
        guard worker == nil else { return }
        worker = Task { [weak self] in await self?.runSelections() }
    }

    private func resetTransport() {
        guard let previous = transportEpoch else { return }
        transportEpoch = nil
        reset?(previous)
    }

    private func runSelections() async {
        defer { worker = nil }
        while let ticket = desired {
            desired = nil
            captureAttempt = nil
            driver.onStopped = nil
            await driver.stop()
            description = nil
            guard state.isCurrent(ticket) else { continue }
            if ticket.source == .none {
                _ = state.commit(ticket, epoch: nil)
                onChanged?()
                continue
            }
            if ticket.source == .desktop, await waitForDisplays(ticket) {
                guard state.isCurrent(ticket) else { continue }
                if followStandIn(for: ticket.display) { continue }
            }
            let publication = admission
            let configurationVersion = configurationRevision
            let attempt = UUID()
            do {
                let resolved = try await driver.resolve(source: ticket.source, display: ticket.display,
                    identity: displayIdentity, config: configuration(), viewport: viewport)
                guard state.isCurrent(ticket) else { continue }
                if configurationVersion != configurationRevision { enqueue(ticket); continue }
                let snapshot = inventory()
                if let display = ticket.display, snapshot.revision != nil {
                    guard snapshot.identity(of: display.displayID) == displayIdentity else { throw NativePeerCaptureDriver.Failure.changed }
                }
                let rect = resolved.bounds
                let epoch = VideoEpoch(generation: UUID().uuidString, source: ticket.source,
                    geometry: .init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height),
                    width: resolved.width, height: resolved.height)
                guard epoch.isValid else { throw NativePeerCaptureDriver.Failure.invalidGeometry }
                transportEpoch = epoch.id
                prepare?(epoch, publication)
                guard state.isCurrent(ticket) else { continue }
                captureAttempt = attempt
                driver.onStopped = { [weak self] in self?.captureStopped(attempt) }
                let emit = output
                try await driver.start(resolved, epoch: epoch) { message, id in
                    publication.publish { emit?(message, id) }
                }
                guard state.isCurrent(ticket) else {
                    await driver.stop()
                    continue
                }
                guard stoppedCapture != attempt else { throw NativePeerCaptureDriver.Failure.unavailable }
                if configurationVersion != configurationRevision { enqueue(ticket); continue }
                let currentInventory = inventory()
                if let display = ticket.display, currentInventory.revision != nil {
                    guard currentInventory.identity(of: display.displayID) == displayIdentity else { throw NativePeerCaptureDriver.Failure.changed }
                }
                guard driver.currentBounds() == resolved.bounds else { throw NativePeerCaptureDriver.Failure.changed }
                guard state.commit(ticket, epoch: epoch) else { continue }
                startRetries = 0
                appliedConfigurationRevision = configurationVersion
                description = resolved
                selectedPhysicalDisplay = ticket.physicalDisplay
                refreshDisplay(in: currentInventory)
                commit?(epoch, publication, { [weak driver] in Task { @MainActor in driver?.requestKeyframe() } })
                onChanged?()
            } catch {
                publication.invalidate()
                captureAttempt = nil
                driver.onStopped = nil
                await driver.stop()
                guard state.isCurrent(ticket) else { continue }
                admission = SourcePublicationAdmission()
                resetTransport()
                if stoppedCapture == attempt, !recoveryAttempted {
                    recoveryAttempted = true
                    desired = ticket
                    continue
                }
                if followStandIn(for: ticket.display) { continue }
                if stoppedCapture != attempt, startRetries < Self.startRetryLimit {
                    startRetries += 1
                    print("Peer stream: \(ticket.source) \(ticket.display.map { "\($0.displayID) " } ?? "")did not start (\(error)); trying again (\(startRetries) of \(Self.startRetryLimit)).")
                    // The display that stands in may be listed any moment.
                    for _ in 0..<10 where desired == nil && state.isCurrent(ticket) {
                        try? await Task.sleep(for: startRetryDelay / 10)
                        if followStandIn(for: ticket.display) { break }
                    }
                    if desired == nil, state.isCurrent(ticket) { desired = ticket }
                    continue
                }
                print("Peer stream: \(ticket.source) did not start (\(error)); the device is told it failed.")
                state.fail(ticket, reason: "선택한 화면을 현재 위치에서 캡처할 수 없습니다.")
                onChanged?()
            }
        }
    }

    /// Whether it had to wait for the displays (`displaysTurning`). A newer selection ends the wait.
    private func waitForDisplays(_ ticket: PeerStreamState.Ticket) async -> Bool {
        guard displaysTurning?() == true else { return false }
        let deadline = ContinuousClock.now.advanced(by: Self.turnWait)
        while state.isCurrent(ticket), displaysTurning?() == true, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Selects the display that stands in for `display` when there is one; false changes nothing.
    private func followStandIn(for display: DisplaySelection?) -> Bool {
        guard let id = display?.displayID, let other = standIn?(id), other != id, let revision = inventory().revision else { return false }
        print("Peer stream: display \(other) shows what display \(id) did; streaming it.")
        select(source: .desktop, display: DisplaySelection(displayID: other, inventoryID: revision), origin: nil, revision: nil)
        return desired != nil
    }

    func updateViewport(_ value: Viewport) {
        guard ViewportBounds.refusal(value) == nil else { return }
        let changedFPS = (viewport?.fps ?? 60) != (value.fps ?? 60)
        viewport = value
        // Panel size and scale never resize or move a Mac window.
        if changedFPS { configurationChanged() }
    }

    func configurationChanged() {
        configurationRevision &+= 1
        restartPresentedSource()
    }

    // An unrelated monitor can change the inventory without replacing this stream.
    // Renew only the catalog binding. Existing requests still carry the old revision.
    private func refreshDisplay(in snapshot: DisplayInventory) {
        guard let revision = snapshot.revision, state.display?.inventoryID != revision,
              let id = currentDisplayID, let original = selectedPhysicalDisplay, original.id == id,
              let identity = displayIdentity, snapshot.identity(of: id) == identity,
              snapshot.infos.filter({ $0.id == id }).count == 1,
              let info = snapshot.infos.first(where: { $0.id == id }), info.role == original.role,
              info.role == nil || (info.role == "ipadExtendedDesktop" && info.isMain && original.isMain),
              info.stableIdentity == original.stableIdentity,
              let bounds = info.bounds, bounds.isValid,
              (original.bounds == bounds && info.width == original.width && info.height == original.height) ||
                (info.role == nil && original.bounds != nil && original.bounds != bounds &&
                 Double(info.width) == bounds.width && Double(info.height) == bounds.height),
              let epoch = state.epoch, epoch.source == .desktop, description?.displayID == id,
              epoch.geometry.x == bounds.x, epoch.geometry.y == bounds.y,
              epoch.geometry.width == bounds.width, epoch.geometry.height == bounds.height,
              inputRect(generation: epoch.generation, epoch: epoch.id) ==
                CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height) else { return }
        // A physical screen can turn or become main between selection and
        // capture. Only the current epoch AND the live driver can confirm that
        // new frame. Never transfer this permission to another screen or role.
        selectedPhysicalDisplay = info
        state.refreshDisplayInventory(revision)
    }

    func catalogChanged() {
        guard !state.closed, state.pending == nil, let description else { return }
        let snapshot = inventory()
        guard snapshot.revision != nil else { return }
        if let id = currentDisplayID, snapshot.identity(of: id) != displayIdentity {
            if followStandIn(for: state.display) { return }
            select(SourceRequest(source: .none, origin: .human))
            return
        }
        guard let bounds = driver.currentBounds() else {
            select(SourceRequest(source: .none, origin: .human))
            return
        }
        if bounds != description.bounds || appliedConfigurationRevision != configurationRevision ||
           (captureAttempt != nil && captureAttempt == stoppedCapture) { restartPresentedSource() }
        else { refreshDisplay(in: snapshot) }
    }

    func privacyChanged() { restartPresentedSource() }

    private func restartPresentedSource() {
        guard state.pending == nil, state.source != .none else { return }
        let snapshot = inventory()
        let display = state.display.flatMap { old in snapshot.revision.map { DisplaySelection(displayID: old.displayID, inventoryID: $0) } }
        guard let ticket = state.request(state.source, display: display, origin: .human, revision: nil, inventory: snapshot) else { return }
        enqueue(ticket)
    }

    private func captureStopped(_ attempt: UUID) {
        guard !state.closed, captureAttempt == attempt else { return }
        stoppedCapture = attempt
        admission.invalidate()
        guard state.pending == nil, state.source != .none else { return }
        if recoveryAttempted {
            select(SourceRequest(source: .none, origin: .human))
        } else {
            recoveryAttempted = true
            restartPresentedSource()
        }
    }

    func beginLaunch(_ bundle: String) -> UUID {
        let token = UUID()
        cancelLaunch()
        guard !state.closed else { return token }
        let deadline = ContinuousClock.now.advanced(by: launchTimeout)
        launchIntent = LaunchIntent(token: token, bundle: bundle, deadline: deadline)
        launchExpiry = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard self?.launchIntent?.token == token else { return }
            self?.cancelLaunch()
        }
        return token
    }

    private func cancelLaunch() {
        launchExpiry?.cancel()
        launchExpiry = nil
        launchIntent = nil
    }

    func finishLaunch(_ token: UUID, windowID: UInt32?, failed: Bool = false) {
        guard launchIntent?.token == token, !state.closed else { return }
        guard let intent = launchIntent, ContinuousClock.now < intent.deadline else { cancelLaunch(); return }
        if failed { cancelLaunch(); return }
        launchIntent?.completed = true
        guard let windowID else { return }
        cancelLaunch()
        select(SourceRequest(source: .window(windowID), origin: .human))
    }

    func windowsChanged(_ windows: [WindowInfo]) {
        guard let intent = launchIntent, intent.completed,
              let window = windows.first(where: { $0.bundleID == intent.bundle }) else { return }
        finishLaunch(intent.token, windowID: window.id)
    }

    func requestKeyframe() { driver.requestKeyframe() }

    func inputRect(generation: String?, epoch: UUID?) -> CGRect? {
        guard captureAttempt != nil, captureAttempt != stoppedCapture,
              state.accepts(generation: generation, epoch: epoch), let description,
              let live = driver.currentBounds(), live == description.bounds else { return nil }
        return live
    }

    func decorate(_ list: inout WindowList) {
        let snapshot = inventory()
        list.active = state.source
        list.inputGeneration = state.generation
        list.videoEpoch = state.epoch
        list.selectionRevision = state.revision
        list.automaticDisplaySelection = 1
        list.independentStreams = 1
        list.sourceSelectionEffects = 0
        list.sourceSelectionFailure = state.failure
        list.displayInventoryID = snapshot.revision
        list.activeDisplayID = state.epoch == nil ? nil : state.display?.displayID
        list.desktopSelectionRequired = state.source != .desktop || state.epoch == nil
        list.displays = snapshot.infos
        list.microphone = nil
    }

    func invalidateForShutdown() {
        cancelLaunch()
        captureAttempt = nil
        driver.onStopped = nil
        admission.invalidate()
        desired = nil
        onScopeInvalidated?()
    }

    func close() async {
        guard !state.closed else { return }
        state.close()
        cancelLaunch()
        captureAttempt = nil
        driver.onStopped = nil
        desired = nil
        admission.invalidate()
        onScopeInvalidated?()
        resetTransport()
        await worker?.value
        await driver.stop()
        description = nil
    }
}
