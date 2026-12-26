import Foundation
import StreamProtocol

@MainActor
final class FakeCapture: PeerCaptureDriver {
    var onStopped: (() -> Void)?
    var starts = 0
    var stops = 0
    var keyframes = 0
    var rect = CGRect(x: 30, y: 50, width: 800, height: 600)
    var resolveGate: CheckedContinuation<Void, Never>?
    var suspendResolve = false
    var startGate: CheckedContinuation<Void, Never>?
    var suspendStart = false
    var stopOnStarts = 0
    /// Resolves and starts that throw before one goes through: macOS's screen capture answering late, so the bounded
    /// look (`resolve`, 3 s) or start (`WindowCapture.startAnswer`, 5 s) gave up on it (2026-12-18 17:38:09).
    var failResolves = 0
    var failStarts = 0
    var targetExists = true
    var plans: [(source: StreamSource, config: HostConfig, viewport: Viewport?)] = []
    var preparedEpochs: [UUID] = []
    var frames: ((StreamMessage, UUID) -> Void)?
    func resolve(source: StreamSource, display: DisplaySelection?, identity: String?, config: HostConfig,
                 viewport: Viewport?) async throws -> PeerCaptureDescription {
        plans.append((source, config, viewport))
        if failResolves > 0 { failResolves -= 1; throw NativePeerCaptureDriver.Failure.unavailable }
        if suspendResolve { await withCheckedContinuation { resolveGate = $0 } }
        return PeerCaptureDescription(source: source, bounds: rect, width: 1600, height: 1200,
                                      displayID: display?.displayID, windowPID: nil, title: "격리 화면")
    }
    func start(_ description: PeerCaptureDescription, epoch: VideoEpoch,
               output: @escaping (StreamMessage, UUID) -> Void) async throws {
        starts += 1
        frames = output
        preparedEpochs.append(epoch.id)
        if starts <= stopOnStarts {
            onStopped?()
            output(StreamMessage(kind: .frame, timestamp: 0, isKeyframe: true, payload: Data([1])), epoch.id)
        }
        if suspendStart { await withCheckedContinuation { startGate = $0 } }
        if failStarts > 0 { failStarts -= 1; throw NativePeerCaptureDriver.Failure.unavailable }
    }
    func stop() async { stops += 1 }
    func requestKeyframe() { keyframes += 1 }
    func currentBounds() -> CGRect? { targetExists ? rect : nil }
}

@main
struct Checks {
    @MainActor static func main() async {
        var count = 0
        var failures = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            count += 1
            if !condition() { failures += 1; print("FAIL \(name)") }
        }
        var inventory = DisplayInventory()
        _ = inventory.update([DisplayInfo(id: 1, name: "주 화면", width: 800, height: 600, isMain: true),
                              DisplayInfo(id: 2, name: "다른 화면", width: 800, height: 600, isMain: false)],
                             signatures: ["physical1/rect", "physical2/rect"])
        let driverA = FakeCapture(), driverB = FakeCapture()
        let a = PeerStreamSession(driver: driverA, configuration: { .standard }, inventory: { inventory })
        let b = PeerStreamSession(driver: driverB, configuration: { .standard }, inventory: { inventory })
        var releaseA = 0, releaseB = 0, commitsA = 0, commitsB = 0
        a.onScopeInvalidated = { releaseA += 1 }; b.onScopeInvalidated = { releaseB += 1 }
        a.commit = { _, _, _ in commitsA += 1 }; b.commit = { _, _, _ in commitsB += 1 }
        func settle() async { for _ in 0..<40 { await Task.yield() } }
        var screens = DisplayInventory()
        screens.update([DisplayInfo(id: 5, name: "개인", width: 800, height: 600, isMain: false, role: "sillVirtualDesktop"),
                        DisplayInfo(id: 9, name: "물리", width: 800, height: 600, isMain: true)],
                       signatures: ["private/one", "physical/two"])
        let privatePick = DisplaySelection(displayID: 5, inventoryID: screens.revision!, origin: .human)
        let filtered = screens.visibleToPeer(virtualDesktop: false)
        check(screens.visibleToPeer(virtualDesktop: true).contains(privatePick), "owner sees virtual desktop")
        check(filtered.revision == screens.revision && !filtered.contains(privatePick), "other peer cannot select owned desktop")
        check(filtered.identity(of: 5) == nil && filtered.identity(of: 9) == "9/physical", "filter keeps matching physical signatures")
        let other = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { filtered })
        other.selectDisplay(privatePick); await settle()
        check(other.epoch == nil, "hidden virtual display rejects direct request")
        var fallback = DisplayInventory()
        fallback.update([DisplayInfo(id: 7, name: "헤드리스", width: 800, height: 600, isMain: false, role: "sillHeadless")],
                        signatures: ["headless/three"])
        let isolated = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { fallback })
        isolated.select(SourceRequest(source: .desktop, origin: .human)); await settle()
        check(isolated.epoch != nil && isolated.currentDisplayID == 7, "headless fallback without a physical main display")
        await isolated.close()
        await other.close()
        a.select(SourceRequest(source: .window(10), origin: .human))
        b.select(SourceRequest(source: .window(20), origin: .human))
        await settle()
        check(a.source == .window(10), "A keeps window10")
        check(b.source == .window(20), "B keeps window20")
        check(a.epoch?.id != b.epoch?.id, "distinct peer epochs")
        check(a.generation != b.generation, "distinct generations")
        check(a.selectionRevision != b.selectionRevision, "distinct CAS scopes")
        let bEpoch = b.epoch!, bRevision = b.selectionRevision
        let aEpoch = a.epoch!, oldAdmission = a.admission
        check(a.inputRect(generation: aEpoch.generation, epoch: aEpoch.id) != nil, "A own input accepted")
        check(b.inputRect(generation: aEpoch.generation, epoch: aEpoch.id) == nil, "A input rejected by B")
        a.select(SourceRequest(source: .window(11), origin: .human))
        check(a.inputRect(generation: aEpoch.generation, epoch: aEpoch.id) == nil, "old input blocked before async work")
        var oldPublish = false; oldAdmission.publish { oldPublish = true }
        check(!oldPublish, "old encoder publication invalidated synchronously")
        await settle()
        check(a.source == .window(11), "A new selection commits")
        check(b.epoch == bEpoch && b.selectionRevision == bRevision, "A selection leaves B epoch and CAS intact")
        check(driverB.starts == 1 && releaseB == 1, "A selection never restarts or releases B")
        let starts = driverA.starts
        let repeatRevision = a.selectionRevision, repeatEpoch = a.epoch, repeatReleases = releaseA
        let repeatKeyframes = driverA.keyframes
        a.select(SourceRequest(source: .window(11), origin: .human)); await settle()
        check(driverA.starts == starts, "same source repeat keeps capture")
        check(driverA.keyframes == repeatKeyframes + 1, "same-source acknowledgement requests a fresh keyframe after catalog publication")
        check(a.selectionRevision != repeatRevision, "same-source request has a fresh processed-intent revision")
        check(a.epoch == repeatEpoch && a.generation == repeatEpoch?.generation && releaseA == repeatReleases, "same-source acknowledgement preserves media and input admission")
        check(b.epoch == bEpoch && b.selectionRevision == bRevision, "same-source acknowledgement cannot change another peer")
        a.updateViewport(Viewport(width: 20000, height: 400, scale: 2, fps: 30)); await settle()
        check(driverA.starts == starts, "out-of-range viewport cannot restart the encoder")
        a.updateViewport(Viewport(width: 300, height: 400, scale: 5, fps: 30)); await settle()
        check(driverA.starts == starts, "bad scale cannot replace a peer viewport")
        a.updateViewport(Viewport(width: 300, height: 400, scale: 2, fps: 60)); await settle()
        check(driverA.starts == starts, "panel dimensions never resize or restart source")
        a.updateViewport(Viewport(width: 300, height: 400, scale: 2, fps: 30)); await settle()
        check(driverA.starts == starts + 1, "A rate changes only A encoder")
        check(driverB.starts == 1 && b.epoch == bEpoch, "B independent of A viewport")
        driverA.suspendResolve = true
        a.select(SourceRequest(source: .window(30), origin: .human)); await settle()
        check(driverA.resolveGate != nil, "delayed production resolve in progress")
        a.select(SourceRequest(source: .window(31), origin: .human))
        driverA.suspendResolve = false; driverA.resolveGate?.resume(); driverA.resolveGate = nil
        await settle()
        check(a.source == .window(31), "late old resolve cannot overwrite newest intent")
        check(b.epoch == bEpoch, "late A resolve never alters B")
        let epoch = a.epoch!
        driverA.rect.origin.x += 100
        check(a.inputRect(generation: epoch.generation, epoch: epoch.id) == nil, "moved source blocks old geometry input")
        a.catalogChanged(); await settle()
        check(a.epoch?.geometry.x == Double(driverA.rect.minX), "own geometry change refreshes own epoch")
        check(b.epoch == bEpoch, "geometry refresh leaves B intact")
        var listA = WindowList(macName: "격리", windows: [], active: .none)
        var listB = listA
        a.decorate(&listA); b.decorate(&listB)
        check(listA.active == .window(31) && listB.active == .window(20), "targeted catalogs keep distinct sources")
        check(listA.independentStreams == 1 && listA.sourceSelectionEffects == 0, "explicit independent observational capability")
        check(listA.videoEpoch != listB.videoEpoch, "catalogs carry own epochs")
        await a.close()
        check(a.isClosed && a.epoch == nil, "A close invalidates own scope")
        check(b.epoch == bEpoch && driverB.stops == 1, "A close leaves B capture running")
        let closedRevision = a.selectionRevision
        a.select(SourceRequest(source: .window(77), origin: .human)); await settle()
        check(a.selectionRevision == closedRevision && a.epoch == nil, "closed incarnation cannot restart")
        let c = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { inventory })
        check(c.incarnation != a.incarnation, "reconnect has new incarnation")
        let selection = DisplaySelection(displayID: 1, inventoryID: inventory.revision!, origin: .automatic,
                                         selectionRevision: c.selectionRevision)
        c.selectDisplay(selection); await settle()
        check(c.source == .desktop && c.currentDisplayID == 1, "empty peer automatic desktop CAS")
        let current = c.epoch
        c.selectDisplay(selection); await settle()
        check(c.epoch == current, "old automatic CAS not replayed")
        check(b.epoch == bEpoch, "C automatic selection does not join or overwrite B")

        let stoppedDriver = FakeCapture()
        stoppedDriver.stopOnStarts = 1
        let stopped = PeerStreamSession(driver: stoppedDriver, configuration: { .standard }, inventory: { inventory })
        var stoppedCommits: [UUID] = [], stoppedResets: [UUID?] = []
        var stoppedOutputs = 0
        stopped.output = { _, _ in stoppedOutputs += 1 }
        stopped.commit = { epoch, _, _ in stoppedCommits.append(epoch.id) }
        stopped.reset = { stoppedResets.append($0) }
        stopped.select(SourceRequest(source: .window(40), origin: .human)); await settle()
        check(stoppedDriver.starts == 2 && stoppedCommits.count == 1,
              "start-time stop recovers once before commit; starts=\(stoppedDriver.starts), commits=\(stoppedCommits.count)")
        check(stoppedCommits.first != stoppedDriver.preparedEpochs.first,
              "stopped start epoch is never committed")
        check(stoppedOutputs == 0, "start-time stop immediately closes old frame publication")
        check(!stoppedResets.contains(where: { $0 == nil }), "no reset before the first prepared epoch")
        check(stoppedResets.compactMap { $0 } == Array(stoppedDriver.preparedEpochs.prefix(1)),
              "failed prepared epoch is reset with its exact UUID")
        await stopped.close()

        let brokenDriver = FakeCapture()
        brokenDriver.stopOnStarts = .max
        let broken = PeerStreamSession(driver: brokenDriver, configuration: { .standard }, inventory: { inventory })
        var brokenCommits = 0
        broken.commit = { _, _, _ in brokenCommits += 1 }
        broken.select(SourceRequest(source: .window(41), origin: .human)); await settle()
        check(brokenDriver.starts == 2 && broken.epoch == nil && brokenCommits == 0,
              "repeated start-time stop terminates recovery; starts=\(brokenDriver.starts), commits=\(brokenCommits)")
        check(broken.state.failure != nil, "failed recovery reports unavailable source")
        await broken.close()

        // The work screen of 2026-12-18 17:37:52: macOS's capture answered a look and a start late for some seconds
        // after the displays changed; the lane gave up at the first late start and the iPad never got its picture.
        let lateDriver = FakeCapture()
        lateDriver.failResolves = 1
        lateDriver.failStarts = 1
        let late = PeerStreamSession(driver: lateDriver, configuration: { .standard }, inventory: { inventory },
                                     startRetryDelay: .zero)
        var lateCommits = 0
        late.commit = { _, _, _ in lateCommits += 1 }
        late.selectDisplay(DisplaySelection(displayID: 1, inventoryID: inventory.revision!, origin: .human)); for _ in 0..<5 { await settle() }
        check(late.epoch != nil && late.currentDisplayID == 1 && lateCommits == 1 && late.state.failure == nil,
              "a late look and a late start are tried again until the work screen streams; starts=\(lateDriver.starts), commits=\(lateCommits)")
        await late.close()
        let deadDriver = FakeCapture()
        deadDriver.failStarts = .max
        let dead = PeerStreamSession(driver: deadDriver, configuration: { .standard }, inventory: { inventory },
                                     startRetryDelay: .zero)
        dead.selectDisplay(DisplaySelection(displayID: 1, inventoryID: inventory.revision!, origin: .human)); for _ in 0..<5 { await settle() }
        check(dead.epoch == nil && dead.state.failure != nil && deadDriver.starts == 1 + PeerStreamSession.startRetryLimit,
              "a start that never answers is tried a bounded number of times, then reported; starts=\(deadDriver.starts)")
        await dead.close()

        // The built-in panel starts to mirror the work screen (2026-12-25): a lane that asked for the panel, or shows it,
        // goes on with the display that shows the same, without using up its tries; with none it is as before.
        var layout = DisplayInventory()
        layout.update([DisplayInfo(id: 1, name: "패널", width: 800, height: 600, isMain: true)], signatures: ["panel/rect"])
        var shown: UInt32?
        let movedDriver = FakeCapture()
        let moved = PeerStreamSession(driver: movedDriver, configuration: { .standard }, inventory: { layout }, startRetryDelay: .milliseconds(50))
        moved.standIn = { $0 == 1 ? shown : nil }
        movedDriver.suspendResolve = true
        moved.selectDisplay(DisplaySelection(displayID: 1, inventoryID: layout.revision!, origin: .human)); await settle()
        layout.invalidate()
        layout.update([DisplayInfo(id: 15, name: "작업 화면", width: 800, height: 600, isMain: true, role: "ipadExtendedDesktop")], signatures: ["work/rect"])
        movedDriver.suspendResolve = false
        movedDriver.resolveGate?.resume(); movedDriver.resolveGate = nil; await settle()
        check(moved.epoch == nil && moved.state.failure == nil, "not listed yet: it waits")
        shown = 15
        try? await Task.sleep(for: .milliseconds(120)); await settle()
        check(moved.epoch != nil && moved.currentDisplayID == 15 && moved.state.failure == nil, "listed: it streams the display that shows the same, now \(String(describing: moved.currentDisplayID))")
        layout.invalidate()
        layout.update([DisplayInfo(id: 1, name: "패널", width: 800, height: 600, isMain: true)], signatures: ["panel/rect"])
        moved.standIn = { $0 == 15 ? 1 : nil }
        moved.catalogChanged(); for _ in 0..<5 { await settle() }
        check(moved.epoch != nil && moved.currentDisplayID == 1, "the work screen gone to rest: the Mac's own display, now \(String(describing: moved.currentDisplayID))")
        layout.invalidate()
        layout.update([DisplayInfo(id: 3, name: "다른 화면", width: 800, height: 600, isMain: true)], signatures: ["other/rect"])
        moved.catalogChanged(); for _ in 0..<5 { await settle() }
        check(moved.epoch == nil && moved.source == .none, "no display stands in: nothing is picked for the device")
        await moved.close()

        // The displays turn while a device picks the Mac's own (2026-12-25 19:25:49): no capture is started on the display
        // that is about to go; once turned, the first start is the work screen's, and the device's own pick of it joins it.
        layout.invalidate()
        layout.update([DisplayInfo(id: 1, name: "패널", width: 800, height: 600, isMain: true)], signatures: ["panel/rect"])
        var turning = true
        shown = nil
        let turnedDriver = FakeCapture()
        let turned = PeerStreamSession(driver: turnedDriver, configuration: { .standard }, inventory: { layout }, startRetryDelay: .milliseconds(50))
        turned.standIn = { $0 == 1 ? shown : nil }
        turned.displaysTurning = { turning }
        turned.selectDisplay(DisplaySelection(displayID: 1, inventoryID: layout.revision!, origin: .human))
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(turnedDriver.plans.isEmpty && turnedDriver.starts == 0 && turned.state.pending != nil, "displays turning: nothing is captured yet")
        layout.invalidate()
        layout.update([DisplayInfo(id: 15, name: "작업 화면", width: 800, height: 600, isMain: true, role: "ipadExtendedDesktop")], signatures: ["work/rect"])
        shown = 15
        turnedDriver.suspendStart = true
        turning = false
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(turnedDriver.plans.count == 1 && turnedDriver.starts == 1 && turned.state.pending?.display?.displayID == 15, "turned: the first start is the work screen's; starts=\(turnedDriver.starts)")
        let asked = turned.selectionRevision
        turned.selectDisplay(DisplaySelection(displayID: 15, inventoryID: layout.revision!, origin: .human)); await settle()
        check(turned.selectionRevision != asked, "the device's pick of the display being started is acknowledged")
        turnedDriver.suspendStart = false
        turnedDriver.startGate?.resume(); turnedDriver.startGate = nil; for _ in 0..<5 { await settle() }
        check(turned.currentDisplayID == 15 && turned.epoch != nil && turnedDriver.starts == 1, "it does not start the picture again; starts=\(turnedDriver.starts)")
        await turned.close()

        // An already-streaming device (KZN case, 2026-12-25): when an iPad connects or leaves and displays turn,
        // capture stops; the lane waits while displaysTurning is true and switches straight to the stand-in display
        // without wasting a 5 s failing capture start on the disappearing display.
        layout.invalidate()
        layout.update([DisplayInfo(id: 1, name: "패널", width: 800, height: 600, isMain: true)], signatures: ["panel/rect"])
        turning = false
        shown = nil
        let existingDriver = FakeCapture()
        let existing = PeerStreamSession(driver: existingDriver, configuration: { .standard }, inventory: { layout }, startRetryDelay: .milliseconds(50))
        existing.standIn = { id in
            if id == 1 { return shown }
            if id == 15 { return shown }
            return nil
        }
        existing.displaysTurning = { turning }
        existing.selectDisplay(DisplaySelection(displayID: 1, inventoryID: layout.revision!, origin: .human))
        for _ in 0..<5 { await settle() }
        check(existing.currentDisplayID == 1 && existingDriver.starts == 1, "already streaming display 1")
        // 1) iPad connects -> displays turn -> existing capture stops -> waits, then switches straight to 15.
        turning = true
        existingDriver.onStopped?()
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existingDriver.starts == 1 && existing.state.pending != nil, "existing stream waits while displays turn on iPad connect; starts=\(existingDriver.starts)")
        layout.invalidate()
        layout.update([DisplayInfo(id: 15, name: "작업 화면", width: 800, height: 600, isMain: true, role: "ipadExtendedDesktop")], signatures: ["work/rect"])
        shown = 15
        turning = false
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existing.currentDisplayID == 15 && existing.epoch != nil && existingDriver.starts == 2,
              "existing stream switches straight to work screen 15 with 0 wasted starts on 1; id=\(String(describing: existing.currentDisplayID)) starts=\(existingDriver.starts)")
        // 2) iPad leaves -> work screen rests -> displays turn -> existing capture stops -> waits, then switches straight to 1.
        turning = true
        shown = nil
        existingDriver.onStopped?()
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existingDriver.starts == 2 && existing.state.pending != nil, "existing stream waits while work screen rests; starts=\(existingDriver.starts)")
        layout.invalidate()
        layout.update([DisplayInfo(id: 1, name: "패널", width: 800, height: 600, isMain: true)], signatures: ["panel/rect"])
        shown = 1
        turning = false
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existing.currentDisplayID == 1 && existing.epoch != nil && existingDriver.starts == 3,
              "existing stream switches straight back to display 1 with 0 wasted starts on 15; id=\(String(describing: existing.currentDisplayID)) starts=\(existingDriver.starts)")
        // 3) Inventory already invalidated (revision == nil) when captureStopped fires during a turn: catalogChanged recovers to 15 with 0 wasted starts.
        turning = true
        shown = nil
        layout.invalidate()
        existingDriver.onStopped?()
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existingDriver.starts == 3, "invalidated inventory + captureStopped starts nothing while turning; starts=\(existingDriver.starts)")
        layout.update([DisplayInfo(id: 15, name: "작업 화면", width: 800, height: 600, isMain: true, role: "ipadExtendedDesktop")], signatures: ["work/rect"])
        shown = 15
        turning = false
        existing.catalogChanged()
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(existing.currentDisplayID == 15 && existing.epoch != nil && existingDriver.starts == 4,
              "catalogChanged switches straight to 15 with 0 wasted starts; id=\(String(describing: existing.currentDisplayID)) starts=\(existingDriver.starts)")
        await existing.close()

        // A newer pick ends the wait, and a turn that never ends does not hold the picture for good.
        turning = true
        let waitingDriver = FakeCapture()
        let waiting = PeerStreamSession(driver: waitingDriver, configuration: { .standard }, inventory: { layout })
        waiting.displaysTurning = { turning }
        waiting.selectDisplay(DisplaySelection(displayID: 15, inventoryID: layout.revision!, origin: .human)); await settle()
        waiting.select(SourceRequest(source: .window(77), origin: .human))
        try? await Task.sleep(for: .milliseconds(100)); await settle()
        check(waiting.source == .window(77) && waitingDriver.starts == 1, "a window picked meanwhile starts at once")
        waiting.selectDisplay(DisplaySelection(displayID: 15, inventoryID: layout.revision!, origin: .human))
        try? await Task.sleep(for: PeerStreamSession.turnWait + .milliseconds(500)); await settle()
        check(waiting.currentDisplayID == 15 && waiting.epoch != nil, "the wait is bounded")
        await waiting.close()

        var latestConfig = HostConfig.standard
        let pendingDriver = FakeCapture()
        pendingDriver.suspendResolve = true
        let pending = PeerStreamSession(driver: pendingDriver, configuration: { latestConfig }, inventory: { inventory })
        pending.select(SourceRequest(source: .window(50), origin: .human)); await settle()
        latestConfig.bitrate = 8_000_000
        pending.configurationChanged()
        pending.updateViewport(Viewport(width: 400, height: 300, scale: nil, fps: 30))
        pendingDriver.suspendResolve = false
        pendingDriver.resolveGate?.resume(); pendingDriver.resolveGate = nil
        await settle()
        check(pendingDriver.plans.last?.config.bitrate == 8_000_000 && pendingDriver.plans.last?.viewport?.fps == 30,
              "pending resolve converges to latest config and FPS; bitrate=\(pendingDriver.plans.last?.config.bitrate ?? -1), fps=\(pendingDriver.plans.last?.viewport?.fps ?? -1)")
        pendingDriver.suspendStart = true
        pending.select(SourceRequest(source: .window(51), origin: .human)); await settle()
        check(pendingDriver.startGate != nil, "production start suspended for settings update")
        latestConfig.bitrate = 6_000_000
        pending.configurationChanged()
        pending.updateViewport(Viewport(width: 400, height: 300, scale: nil, fps: 24))
        pendingDriver.suspendStart = false
        pendingDriver.startGate?.resume(); pendingDriver.startGate = nil
        await settle()
        check(pendingDriver.plans.last?.config.bitrate == 6_000_000 && pendingDriver.plans.last?.viewport?.fps == 24,
              "pending start converges to latest config and FPS")
        pendingDriver.suspendResolve = true
        pending.select(SourceRequest(source: .window(52), origin: .human)); await settle()
        latestConfig.bitrate = 5_000_000
        pending.configurationChanged()
        pending.select(SourceRequest(source: .window(53), origin: .human))
        pendingDriver.suspendResolve = false
        pendingDriver.resolveGate?.resume(); pendingDriver.resolveGate = nil
        await settle()
        check(pending.source == .window(53) && pendingDriver.plans.last?.config.bitrate == 5_000_000,
              "settings convergence never restores an older human selection")
        await pending.close()

        var scoped = inventory
        var target = scoped.infos[0]
        target.bounds = DisplayBounds(x: 30, y: 50, width: 800, height: 600)
        func refresh(_ signature: String) {
            scoped.update([target, inventory.infos[1]], signatures: ["physical1/rect", signature])
        }
        refresh("other/before")
        let driver = FakeCapture()
        let scopedPeer = PeerStreamSession(driver: driver, configuration: { .standard }, inventory: { scoped })
        let original = DisplaySelection(displayID: 1, inventoryID: scoped.revision!, origin: .human)
        scopedPeer.selectDisplay(original); await settle()
        let first = scopedPeer.epoch, revision = scopedPeer.selectionRevision
        refresh("other/after")
        scopedPeer.catalogChanged(); await settle()
        check(scopedPeer.state.display?.inventoryID == scoped.revision,
              "Dock gets the current inventory when only the other monitor changed")
        check(first != nil && scopedPeer.epoch == first && driver.starts == 1 && scopedPeer.selectionRevision == revision,
              "inventory refresh cannot restart video or impersonate a selection")
        scopedPeer.selectDisplay(original); await settle()
        check(scopedPeer.selectionRevision == revision, "old requests stay invalid after inventory refresh")
        let valid = scoped.revision
        target.bounds?.x = 31
        refresh("other/moved")
        scopedPeer.catalogChanged(); await settle()
        check(scopedPeer.state.display?.inventoryID == valid, "different frame cannot renew Dock authority")
        target.bounds?.x = 30
        target.role = "ipadExtendedDesktop"
        refresh("other/virtual")
        scopedPeer.catalogChanged(); await settle()
        check(scopedPeer.state.display?.inventoryID == valid, "a virtual role cannot renew a physical selection")
        target.role = nil
        target.bounds?.x = 31
        driver.rect.origin.x = 31
        refresh("other/reposition")
        scopedPeer.catalogChanged(); await settle()
        let repositioned = scopedPeer.epoch
        check(repositioned != nil && repositioned != first && driver.starts == 2,
              "moving the selected monitor establishes a new video epoch")
        refresh("other/reconnect")
        scopedPeer.catalogChanged(); await settle()
        check(scopedPeer.state.display?.inventoryID == scoped.revision &&
              scopedPeer.epoch == repositioned && driver.starts == 2,
              "after verified restart, unrelated changes renew Dock for the new frame")
        target.bounds?.x = 32
        driver.rect.origin.x = 32
        refresh("other/start")
        scopedPeer.catalogChanged()
        refresh("other/while-pending")
        await settle()
        check(scopedPeer.state.display?.inventoryID == scoped.revision &&
              scopedPeer.epoch != repositioned && driver.starts == 3,
              "a second inventory change before the capture starts keeps the ticket's physical frame")
        // A rotation can complete after the selection but before capture resolves.
        driver.suspendResolve = true
        scopedPeer.configurationChanged(); await settle()
        target.bounds?.x = 0
        driver.rect.origin.x = 0
        refresh("other/now-main")
        driver.suspendResolve = false
        driver.resolveGate?.resume(); driver.resolveGate = nil
        await settle()
        check(scopedPeer.epoch?.geometry.x == 0 && scopedPeer.state.display?.inventoryID == scoped.revision,
              "newly captured main display binds the verified post-rotation Dock frame")
        let pickedIdentity = scoped.identity(of: 1)
        scoped.invalidate()
        check(pickedIdentity != nil && scoped.identity(of: 1) == nil && scopedPeer.displayIdentity == pickedIdentity,
              "lock during topology change retains the original selection for validation after unlock")
        await scopedPeer.close()

        target.bounds?.x = 30
        target.role = "ipadExtendedDesktop"
        target.isMain = true
        refresh("gx/portrait")
        let work = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { scoped })
        work.selectDisplay(DisplaySelection(displayID: 1, inventoryID: scoped.revision!, origin: .human))
        await settle()
        let workEpoch = work.epoch
        refresh("gx/landscape")
        work.catalogChanged(); await settle()
        check(workEpoch != nil && work.epoch == workEpoch && work.state.display?.inventoryID == scoped.revision,
              "same iPad main display keeps native Dock after GX turns")
        let activeWork = scoped.revision
        target.isMain = false
        refresh("gx/primary")
        work.catalogChanged(); await settle()
        check(work.state.display?.inventoryID == activeWork, "a resting work display cannot renew Dock access")
        await work.close()

        let displayDriver = FakeCapture()
        let displayPeer = PeerStreamSession(driver: displayDriver, configuration: { .standard }, inventory: { inventory })
        displayPeer.selectDisplay(DisplaySelection(displayID: 1, inventoryID: inventory.revision!)); await settle()
        let displayEpoch = displayPeer.epoch, displayStarts = displayDriver.starts
        inventory.invalidate()
        displayPeer.catalogChanged(); b.catalogChanged(); await settle()
        check(displayPeer.epoch == displayEpoch && displayDriver.starts == displayStarts,
              "inventory observation preserves the selected peer epoch")
        _ = inventory.update([DisplayInfo(id: 1, name: "주 화면", width: 800, height: 600, isMain: true),
                              DisplayInfo(id: 2, name: "다른 화면", width: 900, height: 600, isMain: false)],
                             signatures: ["physical1/rect", "physical2/changed"])
        displayPeer.catalogChanged(); await settle()
        check(displayPeer.epoch == displayEpoch && displayDriver.starts == displayStarts,
              "another display topology change preserves selected physical capture")
        _ = inventory.update(inventory.infos, signatures: ["replacement/rect", "physical2/changed"])
        displayPeer.catalogChanged(); await settle()
        check(displayPeer.source == .none && displayPeer.epoch == nil, "selected physical replacement stops its own scope")
        check(b.epoch == bEpoch && driverB.starts == 1, "display replacement leaves other peer capture intact")
        await displayPeer.close()

        let repeatedDisplay = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { inventory })
        let repeatedTarget = DisplaySelection(displayID: 1, inventoryID: inventory.revision!, origin: .human)
        repeatedDisplay.selectDisplay(repeatedTarget); await settle()
        let displayedEpoch = repeatedDisplay.epoch, displayedRevision = repeatedDisplay.selectionRevision
        let pendingSameLaunch = repeatedDisplay.beginLaunch("test.cancelled.by.display")
        repeatedDisplay.selectDisplay(repeatedTarget); await settle()
        check(repeatedDisplay.selectionRevision != displayedRevision && repeatedDisplay.epoch == displayedEpoch,
              "same physical display confirms request without replacing its video epoch")
        repeatedDisplay.finishLaunch(pendingSameLaunch, windowID: 800); await settle()
        check(repeatedDisplay.source == .desktop, "same-display explicit request still cancels pending launch")
        let staleLaunch = repeatedDisplay.beginLaunch("test.preserved.by.stale.display")
        let staleRevision = repeatedDisplay.selectionRevision
        repeatedDisplay.selectDisplay(DisplaySelection(displayID: 1, inventoryID: UUID(), origin: .human)); await settle()
        check(repeatedDisplay.selectionRevision == staleRevision && repeatedDisplay.epoch == displayedEpoch,
              "stale inventory cannot receive a same-display processed revision")
        repeatedDisplay.finishLaunch(staleLaunch, windowID: 801); await settle()
        check(repeatedDisplay.source == .window(801), "stale inventory cannot cancel a pending launch")
        await repeatedDisplay.close()
        let launched = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { inventory })
        let launch = launched.beginLaunch("test.delayed")
        launched.finishLaunch(launch, windowID: nil)
        launched.finishLaunch(launch, windowID: 60); await settle()
        check(launched.source == .window(60), "launch completion without a window keeps the launch intent")
        let superseded = launched.beginLaunch("test.cancelled")
        launched.select(SourceRequest(source: .window(60), origin: .human))
        launched.finishLaunch(superseded, windowID: 61); await settle()
        check(launched.source == .window(60), "even a same-source human selection cancels a pending launch")
        await launched.close()

        let boundaryDriver = FakeCapture()
        boundaryDriver.suspendResolve = true
        let boundary = PeerStreamSession(driver: boundaryDriver, configuration: { .standard }, inventory: { inventory })
        var boundaryResets: [UUID?] = [], boundaryCommits: [UUID] = []
        var boundaryOutputs = 0
        boundary.reset = { boundaryResets.append($0) }
        boundary.commit = { epoch, _, _ in boundaryCommits.append(epoch.id) }
        boundary.output = { _, _ in boundaryOutputs += 1 }
        boundary.select(SourceRequest(source: .window(70), origin: .human)); await settle()
        boundary.select(SourceRequest(source: .window(71), origin: .human))
        check(boundaryResets.isEmpty, "superseded resolve before prepare performs no transport reset")
        boundaryDriver.suspendResolve = false
        boundaryDriver.resolveGate?.resume(); boundaryDriver.resolveGate = nil
        await settle()
        check(boundary.source == .window(71) && boundaryDriver.starts == 1, "only latest pre-prepare selection starts capture")
        let committedEpoch = boundary.epoch!
        let oldFrame = boundaryDriver.frames, oldStop = boundaryDriver.onStopped
        boundaryDriver.suspendStart = true
        boundary.select(SourceRequest(source: .window(72), origin: .human)); await settle()
        let preparedEpoch = boundaryDriver.preparedEpochs.last!
        boundary.select(SourceRequest(source: .window(73), origin: .human))
        check(boundaryResets.compactMap { $0 } == [committedEpoch.id, preparedEpoch],
              "committed and uncommitted transport epochs reset by their exact UUIDs")
        oldFrame?(StreamMessage(kind: .frame, timestamp: 0, isKeyframe: true, payload: Data([1])), committedEpoch.id)
        check(boundaryOutputs == 0, "replaced capture callback cannot publish into the new selection")
        boundaryDriver.suspendStart = false
        boundaryDriver.startGate?.resume(); boundaryDriver.startGate = nil
        await settle()
        oldStop?(); await settle()
        check(boundary.source == .window(73) && boundaryCommits.count == 2 && !boundaryCommits.contains(preparedEpoch),
              "late old stop and old start never replace or commit the newer selection")
        let finalBoundaryEpoch = boundary.epoch!
        await boundary.close()
        check(boundaryResets.compactMap { $0 } == [committedEpoch.id, preparedEpoch, finalBoundaryEpoch.id],
              "close resets only its final committed epoch")

        let missingDriver = FakeCapture()
        let missing = PeerStreamSession(driver: missingDriver, configuration: { .standard }, inventory: { inventory })
        missing.select(SourceRequest(source: .window(80), origin: .human)); await settle()
        let missingEpoch = missing.epoch
        inventory.invalidate(); missingDriver.targetExists = false
        missing.catalogChanged(); await settle()
        check(missing.epoch == missingEpoch, "incomplete inventory defers even a temporarily missing target")
        _ = inventory.update(inventory.infos, signatures: ["replacement/rect", "physical2/changed"])
        missing.catalogChanged(); await settle()
        check(missing.source == .none && missing.epoch == nil, "valid snapshot confirms target loss and closes only that peer")
        check(b.epoch == bEpoch && driverB.starts == 1, "target loss never restarts another peer")
        await missing.close()

        let recoveryDriver = FakeCapture()
        let recovery = PeerStreamSession(driver: recoveryDriver, configuration: { .standard }, inventory: { inventory })
        recovery.selectDisplay(DisplaySelection(displayID: 1, inventoryID: inventory.revision!)); await settle()
        let recoveryEpoch = recovery.epoch!
        inventory.invalidate()
        recoveryDriver.onStopped?()
        check(recovery.inputRect(generation: recoveryEpoch.generation, epoch: recoveryEpoch.id) == nil,
              "stopped capture immediately rejects input while inventory is observing")
        _ = inventory.update(inventory.infos, signatures: ["replacement/rect", "physical2/changed"])
        recovery.catalogChanged(); await settle()
        check(recovery.epoch != nil && recovery.epoch != recoveryEpoch && recoveryDriver.starts == 2,
              "deferred capture recovery resumes after a valid inventory")
        await recovery.close()

        func window(_ id: UInt32, _ bundle: String) -> WindowInfo {
            WindowInfo(id: id, title: "격리 창", appName: "격리 앱", bundleID: bundle, width: 800, height: 600)
        }
        let delayedDriver = FakeCapture()
        let delayed = PeerStreamSession(driver: delayedDriver, configuration: { .standard }, inventory: { inventory })
        let delayedToken = delayed.beginLaunch("test.delayed")
        delayed.windowsChanged([window(90, "test.delayed")]); await settle()
        check(delayed.epoch == nil, "catalog does not consume a launch before successful completion")
        delayed.finishLaunch(delayedToken, windowID: nil)
        delayed.windowsChanged([window(91, "test.unrelated")]); await settle()
        check(delayed.epoch == nil, "late launch only matches its requested bundle")
        delayed.windowsChanged([window(90, "test.delayed")]); await settle()
        check(delayed.source == .window(90), "windowsChanged consumes the first late matching window")
        let failedToken = delayed.beginLaunch("test.failed")
        delayed.finishLaunch(failedToken, windowID: nil, failed: true)
        delayed.windowsChanged([window(92, "test.failed")]); await settle()
        check(delayed.source == .window(90), "explicit launch failure cancels late-window selection")
        let oldToken = delayed.beginLaunch("test.old")
        let newToken = delayed.beginLaunch("test.new")
        delayed.finishLaunch(oldToken, windowID: 93)
        delayed.finishLaunch(newToken, windowID: nil)
        delayed.windowsChanged([window(93, "test.old")]); await settle()
        check(delayed.source == .window(90), "stale completion and old-bundle windows cannot consume a newer launch")
        delayed.windowsChanged([window(94, "test.new")]); await settle()
        check(delayed.source == .window(94), "latest launch retains its own first window")
        let closeToken = delayed.beginLaunch("test.closed")
        delayed.finishLaunch(closeToken, windowID: nil)
        await delayed.close()
        delayed.windowsChanged([window(95, "test.closed")]); await settle()
        check(delayed.isClosed && delayed.epoch == nil, "close cancels a launch without reopening capture")
        let expiring = PeerStreamSession(driver: FakeCapture(), configuration: { .standard }, inventory: { inventory },
                                        launchTimeout: .milliseconds(20))
        let expiredToken = expiring.beginLaunch("test.expired")
        expiring.finishLaunch(expiredToken, windowID: nil)
        try? await Task.sleep(for: .milliseconds(50))
        expiring.windowsChanged([window(96, "test.expired")])
        expiring.finishLaunch(expiredToken, windowID: 96); await settle()
        check(expiring.epoch == nil, "expired launch cannot select a late window or accept a late completion")
        await expiring.close()
        await b.close(); await c.close()
        check(commitsA >= 4 && commitsB == 1 && releaseA > releaseB, "production callbacks remain peer scoped")
        if failures > 0 { print("FAIL \(failures) of \(count) production peer stream session checks"); exit(1) }
        print("PASS \(count) production peer stream session checks; inert capture and transport; no host or device effects")
    }
}
