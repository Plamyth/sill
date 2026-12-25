import AVFoundation
import AVKit
import UIKit
import os

// MARK: - One window's Picture in Picture

/// Picture in Picture for one window's session (issue #291, docs/picture-in-picture-plan.md): AVKit's
/// controller on the session's display layer (`HEVCDisplayView.sampleBufferLayer`), its two delegates, and
/// what their events do. PictureInPicturePolicy decides; this carries it out and tells the client
/// (`StreamClient.pictureInPictureChanged`): the frozen picture, the sound, what runs as in the foreground,
/// the keyframe asks. One per StreamClient, as each Sill window has its own session and layer; no AVKit
/// object exists until the window's picture is first offered, so with the switch off (the default) nothing
/// of this runs.
///
/// Sill starts Picture in Picture itself as the person leaves it (`startAsSillLeaves`), and from its menu:
/// iOS's automatic start (`canStartPictureInPictureAutomaticallyFromInline`) never came on the owner's iPad.
/// App Review rejects an app that does this, so an App Store build has to drop it. It stops it (the
/// session's end, the window back in front, the device's lock, ten minutes paused), which is allowed.
/// Main thread, as AVKit calls its delegates.
final class PictureInPicture: NSObject {
    private weak var client: StreamClient?
    /// AVKit's controller, made the first time this window's picture is offered, kept while the switch is
    /// on (its content source holds this object, the playback delegate, weakly: the client holds it).
    private var controller: AVPictureInPictureController?
    private var controllerLayer: ObjectIdentifier?
    /// The window's Picture in Picture over time (PictureInPicturePolicy.Lifecycle).
    private(set) var lifecycle = PictureInPicturePolicy.Lifecycle()
    var state: PictureInPicturePolicy.State { lifecycle.state }
    /// Offered now (PictureInPictureHub): iOS may take the picture into Picture in Picture as Sill leaves.
    private(set) var offered = false
    /// Asked to hold the app's audio session active (`holdSession`); `sessionHold` says whether it does.
    private var holdsSession = false
    /// The next look at a pause's end (Lifecycle.Effects.lookAt).
    private var look: DispatchWorkItem?
    /// Whether AVKit reads the window as paused, for its own threads (`pictureInPictureControllerIsPlaybackPaused`).
    private let pausedLock = NSLock()
    private var pausedForAVKit = false
    private var playbackController: ObjectIdentifier?
    private var observers: [NSObjectProtocol] = []
    private var possibleObservation: NSKeyValueObservation?

    /// Release builds too (Console, or `log collect` on a Mac): whether the picture was offered, whether AVKit
    /// said Picture in Picture was possible, the audio session and AVKit's callbacks, as Sill leaves.
    static let log = Logger(subsystem: "me.saffer.sill", category: "PictureInPicture")
    /// The Sill menu asks for Picture in Picture now.
    static let startRequested = Notification.Name("SillPictureInPictureStartRequested")

    /// Launch arguments that compare ways to leave on a device (`devicectl … launch <bundle> -SillPiPLeave auto`):
    /// auto (iOS's start only), manual (Sill's only), both; `-SillPiPExclusive 1`: a session that does not mix.
    static let leaveWay = UserDefaults.standard.string(forKey: "SillPiPLeave") ?? "both"
    static let exclusiveSession = UserDefaults.standard.bool(forKey: "SillPiPExclusive")

    init(client: StreamClient) {
        self.client = client
        super.init()
        let center = NotificationCenter.default
        // The device locked: iOS says protected data is about to go (with a passcode, about ten seconds after
        // the lock). Nobody is watching: Picture in Picture stops, and Sill is in the background as before.
        observers.append(center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            self?.end(.deviceLocked, why: "the device locked")
        })
        // This window's scene in front again (the window's return button, or Sill opened any other way): the
        // picture belongs in Sill again. The scene's notification, so another Sill window's coming forward
        // stops nothing here.
        observers.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let scene = note.object as? UIScene, scene === self.client?.displayView.window?.windowScene else { return }
            self.end(.backInFront, why: "its window is in front again")
        })
        // The Sill menu's "PiP로 띄우기": start now, with Sill in front. iOS refuses a start once Sill is in the
        // background (AVKit -1001), and under Stage Manager its automatic start never comes.
        observers.append(center.addObserver(forName: Self.startRequested, object: nil, queue: .main) { [weak self] _ in
            guard let self, let c = self.controller, !c.isPictureInPictureActive else {
                Self.trace("pip: menu start: no controller or already on"); return
            }
            Self.trace("pip: menu start: possible \(c.isPictureInPicturePossible)")
            self.startedInFront = true
            c.startPictureInPicture()
        })
        // This window's scene is about to stop being active, and still is: the last moment iOS takes a start
        // (once it is in the background, AVKit -1001). Something over Sill for a moment (Control Center) starts
        // it too; the scene's coming back ends it, as any return does.
        observers.append(center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let scene = note.object as? UIScene, scene === self.client?.displayView.window?.windowScene else { return }
            self.startAsSillLeaves(scene)
        })
        // As Sill leaves, what iOS's automatic start will find.
        for (name, when) in [(UIApplication.willResignActiveNotification, "Sill resigns active"),
                             (UIApplication.didEnterBackgroundNotification, "Sill entered the background")] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                guard self.offered || self.controller != nil else {
                    Self.trace("pip: \(when): not offered, no controller, switch \(StreamClient.pictureInPictureOn), supported \(Self.systemSupports)")
                    return
                }
                self.logSnapshot(when)
            })
        }
    }

    /// One line of what iOS's automatic start depends on, in Release builds too.
    private func logSnapshot(_ when: String) {
        let c = controller
        let layer = client?.displayView.sampleBufferLayer
        let scene = client?.displayView.window?.windowScene?.activationState
        let line = "pip: \(when): offered \(offered), controller \(c != nil), possible \(c?.isPictureInPicturePossible ?? false), "
            + "active \(c?.isPictureInPictureActive ?? false), autoStart \(c?.canStartPictureInPictureAutomaticallyFromInline ?? false), "
            + "state \(state.active ? (state.paused ? "paused" : "playing") : "off"), "
            + "layer \(layer.map { "status \($0.status.rawValue) ready \($0.isReadyForDisplay) attached \($0.superlayer != nil) same \(ObjectIdentifier($0) == controllerLayer)" } ?? "none"), "
            + "scene \(scene.map { "\($0.rawValue)" } ?? "none"), \(Self.audioSummary())"
        Self.log.notice("\(line, privacy: .public)")
        Self.trace(line)
    }

    /// Release builds too: PiP's lines also go to Caches/CCRPiPDiagnostics.jsonl, read off the device with
    /// `devicectl device copy from --domain-type appDataContainer` when its os_log needs root.
    static func trace(_ line: String) {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              var bytes = try? JSONSerialization.data(withJSONObject: ["t": Date().timeIntervalSince1970, "line": line]) else { return }
        bytes.append(10)
        let url = dir.appendingPathComponent("CCRPiPDiagnostics.jsonl")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size + bytes.count > 262_144 || !FileManager.default.fileExists(atPath: url.path) {
            try? bytes.write(to: url, options: .atomic)
        } else if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: bytes); try? handle.close()
        }
    }

    /// The app's audio session as iOS sees it now.
    static func audioSummary() -> String {
        let s = AVAudioSession.sharedInstance()
        return "audio \(s.category.rawValue) mode \(s.mode.rawValue) options \(s.categoryOptions.rawValue)"
            + (s.categoryOptions.contains(.mixWithOthers) ? " (mixWithOthers)" : "")
            + " otherAudio \(s.isOtherAudioPlaying) silenceHint \(s.secondaryAudioShouldBeSilencedHint)"
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        look?.cancel()
        Self.retire(controller)
        let hold = sessionHold
        Self.sessionQueue.async { hold.set(false) }
    }

    // MARK: Support

    /// iOS has Picture in Picture on this device: what decides whether a controller is made.
    static let systemSupports = AVPictureInPictureController.isPictureInPictureSupported()

    /// iOS has Picture in Picture on this device: the Settings panel's switch shows, and a session can
    /// qualify. DEBUG `-SillPiPSupported 1|0` says otherwise for one run (the harness's photos of the switch,
    /// on a simulator that may say no); AVKit's own answer still decides whether a controller is made.
    static var supported: Bool {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "SillPiPSupported") { return raw == "1" }
        #endif
        return systemSupports
    }

    // MARK: Offered

    /// Offered or not: PictureInPictureHub's decision (PictureInPicturePolicy.offered). Main thread.
    func setOffered(_ on: Bool) {
        // First, whatever the offer: the switch turned off lets the controller go even in a window that was
        // offered nothing (another window chosen, a locked Mac's cover).
        forgetIfUnused()
        guard on != offered else { return }
        offered = on
        client?.displayView.setPictureInPictureOffered(on)
        if on, controller == nil { makeController() }
        controller?.canStartPictureInPictureAutomaticallyFromInline = on && Self.leaveWay != "manual"
        holdSession(on || state.active)
        logSnapshot(on ? "offered: iOS may take this window's picture into Picture in Picture as Sill leaves" : "not offered")
        #if DEBUG
        if on { scheduleDebugStart() }
        #endif
        forgetIfUnused()
    }

    /// HEVC의 nil/child 통지에서 호출한다. 이전 세대의 content source와 늦은 delegate를 철회한다.
    func displayLayerChanged() {
        dispatchPrecondition(condition: .onQueue(.main))
        let layer = client?.displayView.sampleBufferLayer.map(ObjectIdentifier.init)
        guard layer != controllerLayer else {
            if offered, controller == nil, layer != nil { makeController() }
            return
        }
        Self.log.notice("pip: the display layer changed (\(layer == nil ? "gone" : "new", privacy: .public)): controller \(self.offered && layer != nil ? "made again" : "let go", privacy: .public)")
        discardController()
        event("영상 레이어 세대 변경") { $0.ended() }
        if offered { makeController() }
    }

    private func discardController() {
        let old = controller
        controller = nil
        controllerLayer = nil
        pausedLock.withLock { playbackController = nil }
        possibleObservation = nil
        Self.retire(old)
    }

    private static func retire(_ controller: AVPictureInPictureController?) {
        let stop = {
            controller?.canStartPictureInPictureAutomaticallyFromInline = false
            controller?.delegate = nil
            controller?.contentSource = nil
            controller?.stopPictureInPicture()
        }
        if Thread.isMainThread { stop() }
        else { DispatchQueue.main.async(execute: stop) }
    }

    /// AVKit에는 현재 레이어만 연결한다. 오디오 세션은 CCR의 기존 lease arbiter가 관리한다.
    private func makeController() {
        guard Self.systemSupports, controller == nil, let client,
              let layer = client.displayView.sampleBufferLayer else { return }
        holdSession(true)
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer,
                                                               playbackDelegate: self)
        let made = AVPictureInPictureController(contentSource: source)
        made.delegate = self
        made.requiresLinearPlayback = true
        made.canStartPictureInPictureAutomaticallyFromInline = offered && Self.leaveWay != "manual"
        controller = made
        controllerLayer = ObjectIdentifier(layer)
        pausedLock.withLock { playbackController = ObjectIdentifier(made) }
        possibleObservation = made.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { c, _ in
            Self.log.notice("pip: possible \(c.isPictureInPicturePossible, privacy: .public)"); Self.trace("pip: possible \(c.isPictureInPicturePossible)")
        }
        Self.log.notice("pip: controller made on the current display layer (autoStart \(self.offered, privacy: .public))")
    }

    /// The switch off, nothing showing and nothing offered: AVKit's controller goes (the next offer makes one
    /// again), and with it its hold on the layer.
    private func forgetIfUnused() {
        guard controller != nil, !offered, !state.active, !StreamClient.pictureInPictureOn else { return }
        Self.log.notice("pip: controller let go (the switch is off)")
        discardController()
    }

    // MARK: Endings

    private func startAsSillLeaves(_ scene: UIScene) {
        guard Self.leaveWay != "auto", offered, let c = controller, !c.isPictureInPictureActive, !state.active else { return }
        Self.trace("pip: leaving: possible \(c.isPictureInPicturePossible), scene \(scene.activationState.rawValue)")
        guard c.isPictureInPicturePossible else { return }
        c.startPictureInPicture()
    }

    /// One of Sill's endings (PictureInPicturePolicy.Ending): stops Picture in Picture when the rule says.
    /// Main thread.
    func end(_ ending: PictureInPicturePolicy.Ending, why: String) {
        event(why) { $0.ending(ending) }
    }

    /// Runs one event through the lifecycle, tells the client when the state changed, and carries out what
    /// the rule asks.
    private func event(_ why: String, _ change: (inout PictureInPicturePolicy.Lifecycle) -> PictureInPicturePolicy.Lifecycle.Effects) {
        let old = lifecycle.state
        let effects = change(&lifecycle)
        if lifecycle.state != old { stateChanged(from: old, why: why) }
        if !PictureInPicturePolicy.frozen(lifecycle.state) { look?.cancel(); look = nil }
        if let at = effects.lookAt { lookAgain(at: at) }
        if effects.invalidate { controller?.invalidatePlaybackState() }
        if effects.stop {
            Self.log.notice("pip: stopping: \(why, privacy: .public)"); Self.trace("pip: stopping: \(why)")
            controller?.stopPictureInPicture()
        }
    }

    private func stateChanged(from old: PictureInPicturePolicy.State, why: String) {
        let now = lifecycle.state
        pausedLock.withLock { pausedForAVKit = now.paused }
        #if DEBUG
        print("pip: \(now.active ? (now.paused ? "paused" : "playing") : "off") (\(why))")
        #endif
        if !now.active { startedInFront = false }
        holdSession(offered || now.active)
        client?.pictureInPictureChanged(from: old, to: now)
        forgetIfUnused()
    }

    /// A pause's end, looked at when it is due (PictureInPicturePolicy.pauseEnds).
    private func lookAgain(at: Double) {
        look?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.event("paused for \(Int(PictureInPicturePolicy.pausedLimit / 60)) minutes") {
                $0.tick(now: ProcessInfo.processInfo.systemUptime)
            }
        }
        look = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, at - ProcessInfo.processInfo.systemUptime), execute: work)
    }

    // MARK: The audio session

    /// 기존 CCR .remotePlayback lease를 유지한다. 마이크가 사용 중이면 그 category·활성 상태를 보존한다.
    /// 세션 변경은 기존 main-thread arbiter로 모으고 PiP 요청 순서는 sessionQueue에서 유지한다.
    private func holdSession(_ want: Bool) {
        let want = want && Self.holdsAudioSession
        // Not only on a change: a take that failed (a call had the session) is tried again at the next look,
        // which `SessionHold` makes nothing of while it holds already.
        guard want || holdsSession else { return }
        holdsSession = want
        let hold = sessionHold
        Self.sessionQueue.async { hold.set(want) }
    }

    /// The audio session's calls for Picture in Picture, in order, off the main thread.
    private static let sessionQueue = DispatchQueue(label: "sill.pip.session", qos: .userInitiated)
    private let sessionHold = SessionHold()

    /// Whether this window's hold is taken, on `sessionQueue`: a take that failed (another app's call)
    /// holds nothing, so the give that follows gives nothing back.
    private final class SessionHold {
        private var held = false
        private let leaseId = UUID()
        func set(_ want: Bool) {
            let was = held
            if want, !held {
                held = AudioOutput.holdSessionForPictureInPicture(true, leaseId: leaseId)
            } else if !want, held {
                held = AudioOutput.holdSessionForPictureInPicture(false, leaseId: leaseId)
            }
            if held != was || want != held {
                let line = "pip: audio session \(want ? "asked" : "let go"), lease \(held ? "held" : "not held"); \(PictureInPicture.audioSummary())"
                PictureInPicture.log.notice("\(line, privacy: .public)")
            }
        }
    }

    private static var holdsAudioSession: Bool {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "SillPiPSession") {
        case "active"?: return true
        case "inactive"?: return false
        default: break
        }
        #endif
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// The menu (or `-SillPiPStartAt`) started it with Sill in front, on purpose: no stop for that
    /// (`pictureInPictureControllerDidStart`).
    private var startedInFront = false

    // MARK: DEBUG stand-ins for what a test cannot do

    #if DEBUG
    private var debugStartScheduled = false
    private var debugAfterStartScheduled = false

    /// `-SillPiPStartAt <s>`: s seconds after this window's picture is first offered, Picture in Picture
    /// starts as iOS's automatic start would as Sill leaves (startPictureInPicture, with Sill in front: a
    /// stand-in for leaving, which a test cannot do). Once a launch; never in a Release build.
    private func scheduleDebugStart() {
        guard !debugStartScheduled else { return }
        let at = UserDefaults.standard.double(forKey: "SillPiPStartAt")
        guard at > 0 else { return }
        debugStartScheduled = true
        print("pip: -SillPiPStartAt: Picture in Picture starts in \(at) s")
        let expected = controller
        DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self, weak expected] in
            guard let self, let controller = expected, self.controller === controller else { print("pip: -SillPiPStartAt: no controller"); return }
            print("pip: -SillPiPStartAt: starting (possible \(controller.isPictureInPicturePossible))")
            self.startedInFront = self.windowInFront
            controller.startPictureInPicture()
        }
    }

    /// `-SillPiPPauseAt <s>[,<s>…]`: at each of these seconds after Picture in Picture first started, its
    /// window's pause or play button as the person would press it (the playback delegate's setPlaying, the
    /// other way from what it is). `-SillPiPLockAt <s>`: s seconds after it first started, the device's lock
    /// as iOS says it. Once a launch.
    private func scheduleDebugAfterStart() {
        guard !debugAfterStartScheduled else { return }
        debugAfterStartScheduled = true
        let defaults = UserDefaults.standard
        let expected = controller
        let pauses = (defaults.string(forKey: "SillPiPPauseAt") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 > 0 }
        for t in pauses {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self, weak expected] in
                guard let self, let controller = expected, self.controller === controller else { return }
                let playing = self.state.paused
                print("pip: -SillPiPPauseAt: the window's \(playing ? "play" : "pause") button at \(t) s")
                self.pictureInPictureController(controller, setPlaying: playing)
            }
        }
        let lockAt = defaults.double(forKey: "SillPiPLockAt")
        if lockAt > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + lockAt) { [weak self, weak expected] in
                guard let self, let expected, self.controller === expected else { return }
                print("pip: -SillPiPLockAt: the device locks at \(lockAt) s")
                self.end(.deviceLocked, why: "the device locked (-SillPiPLockAt)")
            }
        }
    }
    #endif
}

// MARK: - AVKit's delegates

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        Self.log.notice("pip: willStart"); Self.trace("pip: willStart")
        event("iOS starts Picture in Picture") { $0.willStart() }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        Self.log.notice("pip: didStart"); Self.trace("pip: didStart")
        #if DEBUG
        print("pip: started")
        scheduleDebugAfterStart()
        #endif
        // Home, then straight back: the window's activation can come before iOS starts Picture in Picture, and
        // then nothing would stop it over Sill in front. Looked at a moment later, once the scene's state has
        // settled (a scene in the middle of leaving can still read active).
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle) { [weak self] in
            guard let self, self.controller === pictureInPictureController, self.state.active, self.windowInFront else { return }
            if self.startedInFront { return }      // the menu starts it with Sill in front, on purpose
            self.end(.backInFront, why: "its window was in front as it started")
        }
    }

    /// How long after Picture in Picture starts its window is looked at (`pictureInPictureControllerDidStart`).
    private static let settle = 0.5

    /// This window's scene is foreground active.
    private var windowInFront: Bool {
        client?.displayView.window?.windowScene?.activationState == .foregroundActive
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        guard controller === pictureInPictureController else { return }
        let e = error as NSError
        Self.log.error("pip: failed to start: \(e.domain, privacy: .public) \(e.code, privacy: .public) \(e.localizedDescription, privacy: .public) reason \(e.localizedFailureReason ?? "none", privacy: .public)")
        Self.trace("pip: failed to start: \(e.domain) \(e.code) \(e.localizedDescription) reason \(e.localizedFailureReason ?? "none")")
        startedInFront = false
        event("it failed to start") { $0.ended() }
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        Self.log.notice("pip: willStop"); Self.trace("pip: willStop")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard controller === pictureInPictureController else { return }
        Self.log.notice("pip: didStop"); Self.trace("pip: didStop")
        event("it stopped") { $0.ended() }
    }

    /// The window's return button: iOS brings Sill forward. The picture is Sill's own layer, still in the
    /// stream screen, so the interface is there as it was.
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        guard controller === pictureInPictureController else { completionHandler(false); return }
        #if DEBUG
        print("pip: the window's return button: Sill's interface restored")
        #endif
        completionHandler(true)
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    /// The window's play and pause button (PictureInPicturePolicy.Lifecycle.setPlaying): a pause freezes the
    /// picture and the sound, a play lets the live picture back.
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let apply = { [weak self] in
            guard let self, self.controller === pictureInPictureController else { return }
            self.event(playing ? "the window's play button" : "the window's pause button") { $0.setPlaying(playing, now: now) }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// Live: a range of infinite duration (the header: kCMTimeInfinity "to indicate live content"). Its start
    /// is not documented: zero, not negative infinity, which cost a lot of CPU from iOS 16.1 (Apple Developer
    /// Forums 724632).
    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        pausedLock.withLock {
            playbackController == ObjectIdentifier(pictureInPictureController) ? pausedForAVKit : true
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        Self.trace("pip: render size \(newRenderSize.width)×\(newRenderSize.height)")
        #if DEBUG
        print("pip: the window shows the picture at \(newRenderSize.width)×\(newRenderSize.height) px")
        #endif
    }

    /// Nothing to skip in a live picture (`requiresLinearPlayback` hides the buttons); the completion is owed
    /// whatever, or the window stays in a seeking state for good (the header).
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    /// The sound goes on while the window is tucked against the screen's edge, as the picture does.
    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }
}

// MARK: - Which window offers it

/// Which of Sill's windows offers Picture in Picture (PictureInPicturePolicy.chosen: the one used last among
/// those in front, and while none is in front the last choice), and so each window's offer: one per process,
/// as DeviceIdleTimer is. Each window's WindowSessionObserver says which session it shows and in which
/// UIWindow, both weak, so a window that closed leaves nothing; every look lists them afresh. It looks when a
/// scene comes, goes or changes its activation, when a session connects, ends, changes its source, gets its
/// picture or a cover over it, when the switch changes, and when the person uses a window that is not the
/// chosen one. Main thread.
final class PictureInPictureHub {
    static let shared = PictureInPictureHub()

    private struct Entry {
        weak var client: StreamClient?
        weak var window: UIWindow?
        let id: Int
        /// When its window's scene last came to the front (systemUptime); nil while it is not there.
        var frontSince: Double?
    }
    private var entries: [Entry] = []
    private var nextID = 1
    /// The window whose session offers Picture in Picture (its entry's id), kept while Sill is away.
    private var chosen: Int?
    private var observers: [NSObjectProtocol] = []

    private init() {
        for name in [UIScene.willConnectNotification, UIScene.didDisconnectNotification, UIScene.didActivateNotification,
                     UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                     UIScene.willEnterForegroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // A scene's activation state reads its new value once its notification has gone out.
                DispatchQueue.main.async { self?.update() }
            })
        }
    }

    /// A session's screen moved into `window` (nil: out of every window, and so offered nowhere).
    func session(_ client: StreamClient, window: UIWindow?) {
        let kept = entries.first { $0.client === client }
        entries.removeAll { $0.client == nil || $0.client === client }
        if let window {
            let id: Int
            if let kept { id = kept.id } else { id = nextID; nextID += 1 }
            entries.append(Entry(client: client, window: window, id: id, frontSince: kept?.window === window ? kept?.frontSince : nil))
        } else {
            client.pictureInPicture.setOffered(false)
        }
        update()
    }

    /// The person used `client`'s window (input to the Mac, one of the stream screen's controls): with
    /// several windows the choice may move to it. Cheap when it is the chosen one already, or the only one.
    func used(_ client: StreamClient) {
        guard entries.count > 1, let entry = entries.first(where: { $0.client === client }), entry.id != chosen else { return }
        update()
    }

    /// Lists the windows afresh, chooses, and tells each session whether it is offered.
    func update() {
        let now = ProcessInfo.processInfo.systemUptime
        entries.removeAll { $0.client == nil || $0.window == nil }
        var windows: [PictureInPicturePolicy.Window] = []
        var sessions: [Int: PictureInPicturePolicy.Session] = [:]
        for i in entries.indices {
            guard let client = entries[i].client, let window = entries[i].window else { continue }
            let front = window.windowScene?.activationState == .foregroundActive
            if !front { entries[i].frontSince = nil } else if entries[i].frontSince == nil { entries[i].frontSince = now }
            let session = client.pictureInPictureSession
            sessions[entries[i].id] = session
            let used = DeviceIdlePolicy.lastUse(.init(input: client.lastPersonInputAt, control: client.lastActionAt,
                                                      session: client.personSessionAt, front: entries[i].frontSince))
            windows.append(PictureInPicturePolicy.Window(id: entries[i].id, foregroundActive: front,
                                                         qualifies: PictureInPicturePolicy.qualifies(session), lastUsedAt: used))
        }
        #if DEBUG
        let was = chosen
        #endif
        chosen = PictureInPicturePolicy.chosen(windows, previous: chosen)
        #if DEBUG
        if chosen != was, entries.count > 1 {
            print("pip: window \(chosen.map(String.init) ?? "none") of \(entries.count) offers Picture in Picture")
        }
        #endif
        for entry in entries {
            guard let client = entry.client, let session = sessions[entry.id] else { continue }
            let offered = PictureInPicturePolicy.offered(session, chosen: entry.id == chosen)
            // With the switch on, why a window's picture is offered or not, once a change (the gates read it),
            // in Release builds too.
            if session.switchOn {
                let front = windows.first { $0.id == entry.id }?.foregroundActive ?? false
                let line = "pip: window \(entry.id) \(offered ? "offered" : "not offered"): iOS has it \(session.supported) "
                    + "(AVKit \(PictureInPicture.systemSupports)), connected \(session.connected), streaming \(session.streaming), "
                    + "picture \(session.pictureCame), covered \(session.covered), in front \(front), chosen \(entry.id == chosen)"
                if debugLines[entry.id] != line { debugLines[entry.id] = line; PictureInPicture.log.notice("\(line, privacy: .public)") }
            }
            client.pictureInPicture.setOffered(offered)
        }
    }

    /// Each window's last "offered or not, and why" line, so each prints once a change.
    private var debugLines: [Int: String] = [:]
}
