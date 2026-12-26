import Foundation
import CoreGraphics
import ScreenCaptureKit
import StreamProtocol

struct PeerCaptureDescription {
    let source: StreamSource
    let bounds: CGRect
    let width: Int
    let height: Int
    let displayID: UInt32?
    let windowPID: pid_t?
    let title: String
    var screenDemandIdentity: RemoteScreenDemandObservation.Source? = nil
}

@MainActor
protocol PeerCaptureDriver: AnyObject {
    func resolve(source: StreamSource, display: DisplaySelection?, identity: String?,
                 config: HostConfig, viewport: Viewport?) async throws -> PeerCaptureDescription
    func start(_ description: PeerCaptureDescription, epoch: VideoEpoch,
               output: @escaping (StreamMessage, UUID) -> Void) async throws
    func stop() async
    func requestKeyframe()
    func currentBounds() -> CGRect?
    var onStopped: (() -> Void)? { get set }
    var usesSoftwareEncoder: Bool { get }
}

extension PeerCaptureDriver {
    var usesSoftwareEncoder: Bool { false }
}

/// Captures the existing window/display in place. Selection has no AX or WindowServer mutation.
@MainActor
final class NativePeerCaptureDriver: PeerCaptureDriver {
    enum Failure: Error { case unavailable, changed, invalidGeometry }
    private struct Plan {
        let filter: SCContentFilter
        let display: SCDisplay?
        let description: PeerCaptureDescription
        let fps: Int
        let bitrate: Int
        let speed: Bool
    }
    private var capture = WindowCapture()
    private var encoder: HEVCEncoder?
    private var plan: Plan?
    private var active: PeerCaptureDescription?
    private var captureToken: UUID?
    var usesPanelPixels: () -> Bool = { false }
    private var software = false
    var usesSoftwareEncoder: Bool { software }
    var onStopped: (() -> Void)?
    /// The catalog's last look at a display, when it will do (WindowCatalog.desktopLook).
    var recentLook: ((CGDirectDisplayID) -> (display: SCDisplay, own: SCRunningApplication)?)?
    /// The last start did not succeed: the next one is built from a look of its own.
    private var looksAfresh = false
    typealias Early = EarlyCapture<EarlyDesktop>
    /// The capture started for this device at its hello, once.
    var takeEarly: (() -> Early?)?
    /// Each display's last start that succeeded: what `early` starts again.
    private static var lastDesktop: [UInt32: Plan] = [:]

    final class EarlyDesktop {
        let capture = WindowCapture()
        let handoff = CaptureHandoff<(CVPixelBuffer, CMTime)>()
        init() {
            capture.onFrame = { [handoff] in handoff.frame(($0, $1)) }
            capture.onStopped = { [handoff] _ in handoff.stop() }
        }
    }

    /// Starts `display` as it was captured last, for a stream that will want it in a moment. Nil when it never was.
    static func early(display: UInt32) -> Early? {
        guard let plan = lastDesktop[display] else { return nil }
        return Early(EarlyDesktop(), shape: shape(plan, software: false), start: { early in
            try await early.capture.start(filter: plan.filter, width: plan.description.width, height: plan.description.height,
                                          fps: plan.fps, showsCursor: false, desktopDisplay: plan.display)
        }, stop: { await $0.capture.stop() })
    }

    private static func shape(_ plan: Plan, software: Bool) -> Early.Shape {
        Early.Shape(display: plan.description.displayID ?? 0, width: plan.description.width, height: plan.description.height,
                    fps: software ? min(plan.fps, 60) : plan.fps)
    }

    func resolve(source: StreamSource, display: DisplaySelection?, identity: String?,
                 config: HostConfig, viewport: Viewport?) async throws -> PeerCaptureDescription {
        let recent = source == .desktop && !looksAfresh ? display.flatMap { recentLook?($0.displayID) } : nil
        let content = recent == nil ? await WindowCatalog.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 3) : nil
        guard recent != nil || content != nil else { throw Failure.unavailable }
        let filter: SCContentFilter
        let screen: SCDisplay?
        let bounds: CGRect
        let pid: pid_t?
        let title: String
        switch source {
        case .window(let id):
            guard let window = content?.windows.first(where: { $0.windowID == id }),
                  let app = window.owningApplication,
                  WindowCatalog.isShareableWindow(window), window.isOnScreen else { throw Failure.unavailable }
            filter = SCContentFilter(desktopIndependentWindow: window)
            bounds = window.frame
            screen = nil
            pid = app.processID
            title = window.title ?? app.applicationName
        case .desktop:
            guard let display, let item = recent?.display ?? content?.displays.first(where: { $0.displayID == display.displayID }),
                  let uuid = CGDisplayCreateUUIDFromDisplayID(display.displayID)?.takeRetainedValue(),
                  let expected = identity,
                  expected == "\(display.displayID)/\(CFUUIDCreateString(nil, uuid) as String)" else { throw Failure.changed }
            let own = recent.map { [$0.own] } ?? content?.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier } ?? []
            filter = SCContentFilter(display: item, excludingApplications: own, exceptingWindows: [])
            screen = item
            bounds = item.frame
            pid = nil
            title = "Mac 모니터"
        case .none: throw Failure.unavailable
        }
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { throw Failure.invalidGeometry }
        let quality = config.effective(away: false)
        let knob = min(max(quality.captureScale, 0.5), software ? 1 : 2)
        var scale = CaptureScale.effective(knob: knob, displayScale: CGFloat(filter.pointPixelScale))
        if screen != nil, usesPanelPixels(), let viewport {
            scale = CaptureScale.forPanel(scale, source: bounds.size,
                panel: CGSize(width: viewport.width, height: viewport.height))
        }
        func pixels(_ points: CGFloat) -> Int { max(2, min(16384, Int(points * scale)) & ~1) }
        let description = PeerCaptureDescription(source: source, bounds: bounds, width: pixels(bounds.width),
            height: pixels(bounds.height), displayID: screen?.displayID, windowPID: pid, title: title,
            screenDemandIdentity: RemoteScreenDemandIdentity.read(source: source, windowPID: pid, displayID: screen?.displayID))
        plan = Plan(filter: filter, display: screen, description: description,
                    fps: min(software ? 60 : 120, min(config.maxFPS, max(24, viewport?.fps ?? 60))), bitrate: quality.bitrate, speed: config.prioritizeSpeed)
        return description
    }

    func start(_ description: PeerCaptureDescription, epoch: VideoEpoch,
               output: @escaping (StreamMessage, UUID) -> Void) async throws {
        guard let plan, plan.description.source == description.source,
              plan.description.bounds == description.bounds else { throw Failure.changed }
        let enc: HEVCEncoder
        do {
            enc = try HEVCEncoder(width: description.width, height: description.height, fps: plan.fps,
                                  bitrate: plan.bitrate, prioritizeSpeed: plan.speed, software: software)
        } catch {
            guard !software else { throw error }
            software = true
            enc = try HEVCEncoder(width: description.width, height: description.height, fps: min(plan.fps, 60),
                                  bitrate: plan.bitrate, prioritizeSpeed: plan.speed, software: true)
        }
        enc.onEncoded = { data, key, sets in
            let now = Date().timeIntervalSince1970
            if let sets { output(StreamMessage(kind: .parameterSets, timestamp: now, isKeyframe: true, payload: sets.encoded()), epoch.id) }
            output(StreamMessage(kind: .frame, timestamp: now, isKeyframe: key, payload: data), epoch.id)
        }
        enc.onHung = { [weak self, weak enc] in
            Task { @MainActor in
                guard let self, let enc, self.encoder === enc else { return }
                self.software = true
                self.onStopped?()
            }
        }
        let token = UUID()
        captureToken = token
        let stopped = { [weak self] in
            _ = Task { @MainActor in
                guard let self, self.captureToken == token else { return }
                self.onStopped?()
            }
        }
        encoder = enc
        active = description
        if let early = takeEarly?(), let taken = await early.take(Self.shape(plan, software: software)) {
            print("Capture: using the one started at the device's hello.")
            capture = taken.capture
            taken.handoff.connect(onFrame: { enc.encode($0.0, pts: $0.1) }, onStopped: stopped)
            return
        }
        capture.onStopped = { _ in stopped() }
        capture.onFrame = { buffer, pts in enc.encode(buffer, pts: pts) }
        looksAfresh = true
        try await capture.start(filter: plan.filter, width: description.width, height: description.height,
                                fps: software ? min(plan.fps, 60) : plan.fps, showsCursor: false, desktopDisplay: plan.display)
        looksAfresh = false
        if let display = description.displayID, !software { Self.lastDesktop[display] = plan }
    }

    func stop() async {
        captureToken = nil
        capture.onStopped = nil
        await capture.stop()
        capture.onFrame = nil
        encoder = nil
        active = nil
    }

    func requestKeyframe() { encoder?.requestKeyframe() }

    func tabletRate() -> RateGovernor.Tablet? {
        guard let encoder, let plan else { return nil }
        return RateGovernor.Tablet(cap: plan.bitrate, fps: software ? min(plan.fps, 60) : plan.fps,
                                   start: QualityPreset.efficient.rawValue) { [weak encoder] target in
            encoder?.setTarget(target)
            print("Tablet stream: \(target.bitrate / 1000) kbps at up to \(target.fps) fps.")
        }
    }

    func currentBounds() -> CGRect? {
        guard let active else { return nil }
        if case .window(let id) = active.source {
            guard let entries = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  let entry = entries.first,
                  (entry[kCGWindowOwnerPID as String] as? Int32) == active.windowPID,
                  let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return nil }
            return bounds
        }
        guard let id = active.displayID, CGDisplayIsActive(id) != 0 else { return nil }
        return CGDisplayBounds(id)
    }
}
