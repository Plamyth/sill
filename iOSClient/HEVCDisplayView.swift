import UIKit
import AVFoundation
import Combine
import CoreMedia
import VideoToolbox
import SwiftUI
import StreamProtocol

final class HEVCDisplayView: UIView {
    override class var layerClass: AnyClass { CALayer.self }
    private var nativeLayer: AVSampleBufferDisplayLayer?
    private enum NativeBinding: Equatable {
        case closed
        case legacy
        case epoch(VideoEpoch, ObjectIdentifier)
    }
    private var nativeBinding = NativeBinding.closed
    private var nativeLegacyPeer: ObjectIdentifier?
    private var presentation = VisionPresentation()
    private var retiring: (id: UUID, layer: AVSampleBufferDisplayLayer)?
    private var presentationObservers: [NSObjectProtocol] = []
    // A window can keep showing its picture during an iPadOS transition without accepting input.
    private var presentationForeground = true
    private var presentationVisible = true
    private var transitionPicture: UUID?
    /// PiP가 시작할 때 승인된 epoch·peer만 백그라운드 영상에 사용한다. 입력 승인이 아니다.
    private var pictureInPictureBinding: NativeBinding?
    private var inputPresentation: VisionPresentation.Ticket?
    private var appIsBackgrounded = false
    private var waitingForForegroundIDR = false
    private var pendingLiveIDR: Data?
    private var backgroundReturnPicture: CGImage?
    private var backgroundReturnDeadline: TimeInterval?
    private var backgroundReturnDeviceLocked = false
    private var backgroundReturnExpiry: DispatchWorkItem?

    private var canRenderNativeMedia: Bool {
        (presentationVisible && window != nil) || keepsLayerForPictureInPicture
    }

    /// 이 창의 영상이 PiP로 제안된 상태(PictureInPicture.setOffered). iOS의 자동 시작은 Sill이 떠나는 순간
    /// AVKit controller가 잡은 이 layer가 그대로 재생 중이어야 하므로, 제안 중에는 layer를 유지한다.
    private var pictureInPictureOffered = false
    /// 백그라운드 진입 뒤 iOS의 자동 시작을 기다리는 유예(PictureInPicturePolicy.handoffGrace). 끝나면 종전의
    /// 백그라운드 정리(키프레임 대기, layer 교체)를 그대로 수행한다.
    private var pictureInPictureHandoff: DispatchWorkItem?

    private var keepsLayerForPictureInPicture: Bool {
        guard case .epoch = nativeBinding else { return false }
        return PictureInPicturePolicy.keepsLayer(pipActive: rendersInPictureInPicture,
                                                 offered: pictureInPictureOffered && window != nil,
                                                 appBackgrounded: appIsBackgrounded,
                                                 graceOpen: pictureInPictureHandoff != nil)
    }

    private var rendersInPictureInPicture: Bool {
        guard case .epoch = nativeBinding else { return false }
        return pictureInPictureBinding == nativeBinding
    }
    private let presentationShield = CALayer()
    private let backgroundReturnLabel = UILabel()
    private var pendingNativePS: ParameterSets?
    /// epoch 없는 legacy에만 쓰는 IDR 슬롯. modern은 마지막 수신 화면까지의 GOP를 보존한다.
    private var pendingNativeIDR: Data?
    private struct NativeRecoveryGOP {
        static let maxFrames = 512
        static let maxBytes = StreamMessage.maxFramePayload
        private(set) var frames: [Data] = []
        private(set) var bytes = 0
        private(set) var hasGap = true
        private(set) var revision = UUID()

        mutating func reset() {
            frames = []; bytes = 0; hasGap = true; revision = UUID()
        }

        mutating func append(_ data: Data, keyframe: Bool) -> Bool {
            if keyframe { reset(); hasGap = false }
            guard !hasGap else { return false }
            guard frames.count < Self.maxFrames, data.count <= Self.maxBytes - bytes else {
                reset()
                return false
            }
            frames.append(data); bytes += data.count; revision = UUID()
            return true
        }
    }
    private var nativeRecovery = NativeRecoveryGOP()
    private var mayReplayNativeGOP = false
    private var nativeRecoveryNeeded = false
    private var replayingNativeGOP = false
    private var recoveredDisplay: (ticket: VisionPresentation.Ticket, revision: UUID)?
    var onPresentation: ((VisionPresentation.Ticket?) -> Void)?
    /// PiP에는 현재 승인 세대의 영상 레이어만 노출한다. 없으면 이전 레이어를 재사용하지 않는다.
    var sampleBufferLayer: AVSampleBufferDisplayLayer? { nativeLayer }
    var onSampleBufferLayerChange: ((AVSampleBufferDisplayLayer?) -> Void)?

    private var formatDescription: CMVideoFormatDescription?
    private var waitingForKeyframe = true
    private var lastParameterSets: Data?
    /// Picture in Picture paused (PictureInPicturePolicy.frozen): no frame goes onto the layer, which keeps
    /// the last one it showed, until it plays again (`setFrozen`). On `renderQueue`.
    private var frozen = false

    /// The streamed frame's pixel size, reported on main whenever new parameter sets arrive.
    /// Input needs it: touches are normalized against the video, not against this view.
    var onVideoSize: ((CGSize) -> Void)?
    /// The same event, fired on main right after `onVideoSize`. `StreamClient` owns `onVideoSize`
    /// (it feeds `videoSize`); `StreamView` owns this one and tells the client's pointer on it
    /// (`StreamClient.pointerFrameChanged`). Two hooks instead of a chain, so re-hosting after a
    /// rotation cannot stack closures.
    var onVideoSizeForPointer: ((CGSize) -> Void)?
    /// The queue `apply` and `enqueue` run on (the client's network queue): the layer's own
    /// notifications, which come on whatever thread AVFoundation posts them, are looked at there.
    var renderQueue: DispatchQueue?
    /// The picture was interrupted: the layer was flushed and waits for a keyframe (`checkLayer`),
    /// which a still window on the Mac never sends by itself. The client asks for one
    /// (KeyframeRecovery). On `renderQueue`.
    var onNeedsKeyframe: (() -> Void)?
    /// A keyframe ended a wait: the picture is back (after an interruption, or a new source's first).
    /// When the layer still read interrupted at that keyframe, `checkLayer` throws it away with its
    /// flush and says so first, then `onNeedsKeyframe`: for the client the picture came back and was
    /// lost again at once, so it asks again, as for a repeat (KeyframeRecovery). On `renderQueue`.
    var onPictureBack: (() -> Void)?
    /// The layer's notifications (`observeLayer`).
    private var layerObservers: [NSObjectProtocol] = []
    /// When a keyframe last ended a wait (`CACurrentMediaTime`): a decode failure posted before then
    /// is about a frame from before the picture came back. On `renderQueue`.
    private var resumedAt: CFTimeInterval = 0

    // MARK: The pointer sprite
    //
    // The Mac's cursor is never in the video (the host captures without it), so every pointer the
    // device shows is this sprite, in the Mac's live shape (kind 14). It is one of two things
    // (docs/pointer-visibility-plan.md, "What the device draws"; `StreamClient.renderPointer` decides):
    // the Mac's own pointer, while the Mac or another device moved it last, placed where kind 26
    // says it is and moved at the rate those reports come; or this device's own, for the portrait
    // trackpad (and the Pencil, with Q2's flip), placed at touch rate rather than a network round
    // trip behind, which is where the Mac's cursor in the video would be. All of it main thread.

    private let cursorLayer = HEVCDisplayView.makeCursorLayer()
    /// Where the sprite's tip is, a fraction of the video frame, or nil when hidden: what
    /// `StreamClient.renderPointer` last handed over.
    private var pointer: CGPoint?
    /// Main-thread copy of the frame size the layer draws. `apply` runs on the network queue and
    /// hops here with it; `clear` zeroes it. Zero hides the sprite: there is no frame to point into.
    private var pointerVideoSize: CGSize = .zero
    /// The picture's zoom (StreamZoom; ZoomedStreamView scales this whole view by it): the sprite is
    /// drawn at the zoomed place by that, and at its own size by the inverse scale about its hotspot,
    /// as iPadOS's pointer and the Mac's own stay their size over a zoomed picture.
    private var zoom = StreamZoom()
    /// Stacking inside this view's layer, which is the video layer: sibling sublayers draw in
    /// zPosition order, so the sprite sits above the picture whatever the display layer adds
    /// underneath, and the DEBUG readout sits above the sprite.
    private static let cursorZ: CGFloat = 100
    private static let hudZ: CGFloat = 200

    #if DEBUG
    /// The `-SillHUD 1` readout and its subscriptions to the client. nil unless that argument is set.
    private var hud: DiagnosticsHUDView?
    private var hudSubscriptions = Set<AnyCancellable>()
    #endif

    /// Where a `videoSize` frame is drawn inside `bounds` on a screen of `screenScale` pixels a point (PictureFit): the
    /// letterboxed rect `resizeAspect` draws, or one for one at the top-left where the picture is the pane's own pixels
    /// less a hairline (an iPhone's pixel-for-pixel Virtual Desktop); what maps a touch to a fraction of the frame.
    /// Returns `.zero` while the video size is unknown, so callers can tell "no video" from "top left".
    ///
    /// `pan`: the picture fills the pane instead, the overflow cropped (the iPad's main scene on a real monitor,
    /// `StreamClient.pictureFillPan`): the rect is then larger than `bounds` on the overflowing axis.
    static func videoRect(in bounds: CGRect, videoSize: CGSize, screenScale: CGFloat? = nil, pan: PicturePan? = nil) -> CGRect {
        PictureFit.rect(in: bounds, videoSize: videoSize, screenScale: screenScale, pan: pan)
    }

    /// How the picture is drawn in this pane right now: the filling pan, or nil for the picture as it was
    /// (`StreamClient.pictureFillPan`, set by `StreamView` where the screen fills the pane).
    private(set) var fillPan: (() -> PicturePan?)?

    /// Which screen draws this view filling its pane (`StreamView.fills`): nil where the picture is letterboxed as before.
    func setFillPan(_ provider: (() -> PicturePan?)?) {
        let changed = (fillPan == nil) != (provider == nil)
        fillPan = provider
        if changed { setNeedsLayout() }
    }

    /// Where the picture is drawn in this view: the pane for a letterboxed one, which the layer fits itself, and the
    /// whole of a filling picture, which the clip below cuts to the pane.
    private var pictureFrame: CGRect {
        guard let pan = fillPan?() else { return bounds }
        let rect = Self.videoRect(in: bounds, videoSize: pointerVideoSize, screenScale: screenScale, pan: pan)
        return rect.isEmpty ? bounds : rect
    }

    /// The pointer moved far enough to pan the filling picture (`StreamClient.followPictureCursor`): lay it out again.
    func pictureFillChanged() { setNeedsLayout() }

    /// This view's screen's pixels a point (the pointer sprite's and the readout's `videoRect`).
    private var screenScale: CGFloat? { window?.screen.scale ?? traitCollection.displayScale }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        presentationShield.backgroundColor = UIColor.black.cgColor
        presentationShield.contentsGravity = .resizeAspect
        presentationShield.zPosition = 90
        layer.addSublayer(presentationShield)
        backgroundReturnLabel.layer.zPosition = presentationShield.zPosition + 1
        backgroundReturnLabel.isHidden = true
        backgroundReturnLabel.text = "Mac 화면을 다시 불러오는 중"
        backgroundReturnLabel.font = .preferredFont(forTextStyle: .footnote)
        backgroundReturnLabel.adjustsFontForContentSizeCategory = true
        backgroundReturnLabel.textAlignment = .center
        backgroundReturnLabel.textColor = .white
        addSubview(backgroundReturnLabel)
        isUserInteractionEnabled = false
        layer.addSublayer(cursorLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        layerObservers.forEach(NotificationCenter.default.removeObserver)
        presentationObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The layer says it could not decode a frame, or that it needs a flush before it decodes again
    /// (iOS says so when Sill goes to the background, or another app takes the decoder): looked at on
    /// `renderQueue` at once, since a still window sends no frame that would show it (`checkLayer`).
    private func observeLayer(_ displayLayer: AVSampleBufferDisplayLayer) {
        let center = NotificationCenter.default
        layerObservers.forEach(center.removeObserver)
        layerObservers = []
        layerObservers.append(center.addObserver(forName: .AVSampleBufferDisplayLayerFailedToDecode, object: displayLayer,
                                                 queue: nil) { [weak self, weak displayLayer] note in
            let error = note.userInfo?[AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey] as? Error
            let postedAt = CACurrentMediaTime()
            DispatchQueue.main.async { [weak self, weak displayLayer] in
                guard let self, let displayLayer, self.nativeLayer === displayLayer, postedAt >= self.resumedAt else { return }
                self.checkLayer("(its notification)", failedToDecode: error)
            }
        })
        layerObservers.append(center.addObserver(forName: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange,
                                                 object: displayLayer, queue: nil) { [weak self, weak displayLayer] _ in
            DispatchQueue.main.async { [weak self, weak displayLayer] in
                guard let self, let displayLayer, self.nativeLayer === displayLayer else { return }
                self.checkLayer("(its notification)")
            }
        })
    }

    @Published private(set) var externalScreenID: ObjectIdentifier?

    private func updateDisplay() {
        #if os(iOS)
        guard let screen = window?.windowScene?.screen else { return }
        let external = UIDevice.current.userInterfaceIdiom == .pad && screen !== UIScreen.main && screen.mirrored == nil
        let id = external ? ObjectIdentifier(screen) : nil
        if externalScreenID != id { externalScreenID = id }
        #endif
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplay()
        // A standalone layer renders at 1× unless told otherwise; the arrow should be crisp.
        cursorLayer.contentsScale = traitCollection.displayScale
        if canRenderNativeMedia { restoreNativePresentation(newActivation: true) }
        else { suspendNativePresentation() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateDisplay()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let picture = pictureFrame
        // Only a filling picture is cut to the pane: a letterboxed one never leaves it.
        clipsToBounds = fillPan?() != nil
        nativeLayer?.frame = picture
        presentationShield.frame = picture
        backgroundReturnLabel.frame = bounds
        CATransaction.commit()
        placeCursor()   // rotation and letterbox changes move the video rect under it
        #if DEBUG
        if let debugFrame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            debugFrame.frame = Self.videoRect(in: bounds, videoSize: pointerVideoSize, screenScale: screenScale, pan: fillPan?())
            CATransaction.commit()
        }
        if let hud {
            // Rotation reparents this view into a new SwiftUI host; keep the readout above anything
            // added since and pinned to the new bounds (the part of them the zoom shows).
            bringSubviewToFront(hud)
            hud.place(in: zoom.visibleRect(in: bounds.size), scale: zoom.scale)
        }
        #endif
    }

    /// The picture's zoom changed (ZoomedStreamView, as it scales this view): the sprite keeps its size,
    /// and the DEBUG readout its corner. Main thread.
    func setZoom(_ new: StreamZoom) {
        guard new != zoom else { return }
        zoom = new
        placeCursor()
        #if DEBUG
        if hud != nil { setNeedsLayout() }
        #endif
    }

    #if DEBUG
    /// Shows the diagnostics readout fed by `client`, when launched with `-SillHUD 1`. Idempotent:
    /// the view is shared across layouts, so every re-host calls this and only the first one counts.
    func attachDiagnostics(to client: StreamClient) {
        guard DiagnosticsHUDView.isEnabled, hud == nil else { return }
        let hud = DiagnosticsHUDView(frame: .zero)
        hud.layer.zPosition = Self.hudZ   // above the pointer sprite
        addSubview(hud)
        self.hud = hud
        // [weak hud]: the view owns the subscriptions, the subscriptions must not own the view.
        Publishers.CombineLatest(client.$linkStats, client.$videoSize)
            .receive(on: DispatchQueue.main)
            .sink { [weak hud] stats, size in hud?.update(stats: stats, videoSize: size) }
            .store(in: &hudSubscriptions)
        setNeedsLayout()
    }
    #endif

    /// Shows the sprite at `p` (a fraction of the video frame) or hides it (nil): the Mac's pointer
    /// or this device's own, whichever `StreamClient.renderPointer` says. Up to 120 times a second.
    /// Main thread.
    func setPointer(_ p: CGPoint?) {
        pointer = p
        placeCursor()
    }

    #if DEBUG
    /// The layout harness (`-SillPointer`): the frame size the sprite needs, as the host's parameter
    /// sets would give it, for a mock that never streams; and a dim rectangle where that frame is
    /// drawn, so a photo shows what the sprite points into (the mock's picture is black).
    func debugFrameSize(_ size: CGSize) {
        pointerVideoSize = size
        if debugFrame == nil {
            let frame = CALayer()
            frame.backgroundColor = UIColor(white: 0.16, alpha: 1).cgColor
            frame.zPosition = Self.cursorZ - 1
            layer.addSublayer(frame)
            debugFrame = frame
        }
        setNeedsLayout()
        placeCursor()
    }

    /// `debugFrameSize`'s rectangle; nil unless the harness asked for it.
    private var debugFrame: CALayer?
    #endif

    /// Gives the sprite the Mac's current cursor image (I-beam, hand, resize…) with its hotspot at
    /// the layer's anchor, or falls back to the built-in arrow when nil. Sizes are Mac points, drawn
    /// 1:1 in device points. Main thread, never animated.
    func setCursorShape(_ shape: StreamClient.CursorShape?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let shape, let cg = shape.image.cgImage, shape.size.width > 0, shape.size.height > 0 {
            cursorLayer.path = nil
            cursorLayer.shadowPath = nil
            cursorLayer.shadowOpacity = 0
            cursorLayer.contents = cg
            cursorLayer.contentsGravity = .resize
            cursorLayer.bounds = CGRect(origin: .zero, size: shape.size)
            cursorLayer.anchorPoint = CGPoint(x: shape.hotspot.x / shape.size.width, y: shape.hotspot.y / shape.size.height)
        } else {
            let arrow = Self.arrowPath
            cursorLayer.contents = nil
            cursorLayer.path = arrow
            cursorLayer.shadowPath = arrow
            cursorLayer.shadowOpacity = 0.3
            cursorLayer.bounds = arrow.boundingBox
            cursorLayer.anchorPoint = .zero
        }
        placeCursor()
    }

    /// Puts the sprite's tip on the pointer inside the letterboxed video rect, or hides it when
    /// there is no pointer or no video yet. Never animated: an implicit 0.25 s action on a
    /// standalone layer is exactly the lag the sprite exists to remove. Main thread.
    private func placeCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if case .epoch = nativeBinding, presentation.admitted == nil { cursorLayer.isHidden = true; return }
        let rect = Self.videoRect(in: bounds, videoSize: pointerVideoSize, screenScale: screenScale, pan: fillPan?())
        guard let p = pointer, rect.width > 0, rect.height > 0 else {
            cursorLayer.isHidden = true
            return
        }
        let x = min(max(p.x, 0), 1), y = min(max(p.y, 0), 1)
        cursorLayer.position = CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        // About the anchor, which is the hotspot: the tip stays on the point.
        let unscale = 1 / max(StreamZoom.minScale, zoom.scale)
        cursorLayer.setAffineTransform(zoom.isZoomed ? CGAffineTransform(scaleX: unscale, y: unscale) : .identity)
        cursorLayer.isHidden = false
    }

    /// A macOS-style arrow, about 20 pt tall: white, 1 pt black outline, a soft shadow. Its tip is
    /// the hotspot and sits at the layer's origin, so `position` is the point being pointed at.
    static let arrowPath: CGPath = {
        let arrow = CGMutablePath()
        arrow.addLines(between: [
            CGPoint(x: 0, y: 0),        // tip
            CGPoint(x: 0, y: 16.8),     // down the straight left edge
            CGPoint(x: 4.0, y: 12.8),   // in to the tail
            CGPoint(x: 6.8, y: 19.2),   // tail, lower left
            CGPoint(x: 9.6, y: 18.0),   // tail, lower right
            CGPoint(x: 6.9, y: 12.0),   // back up to the head
            CGPoint(x: 12.0, y: 12.0),  // right wing
        ])
        arrow.closeSubpath()
        return arrow
    }()

    private static func makeCursorLayer() -> CAShapeLayer {
        let arrow = arrowPath
        let shape = CAShapeLayer()
        shape.path = arrow
        shape.fillColor = UIColor.white.cgColor
        shape.strokeColor = UIColor.black.cgColor
        shape.lineWidth = 1
        shape.lineJoin = .round        // a mitred 45° tip would poke 1.3 pt past the hotspot
        shape.bounds = arrow.boundingBox
        shape.anchorPoint = .zero
        shape.shadowPath = arrow       // spares Core Animation an offscreen pass to find the shape
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.3
        shape.shadowRadius = 1
        shape.shadowOffset = CGSize(width: 0, height: 1)
        shape.zPosition = cursorZ
        shape.isHidden = true
        return shape
    }

    func apply(_ ps: ParameterSets) {
        return
    }

    func applyLegacy(_ ps: ParameterSets, peer: ObjectIdentifier) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationVisible, self.window != nil,
                  self.nativeBinding == .legacy, self.nativeLegacyPeer == peer else { return }
            if let prior = self.lastParameterSets, prior != ps.encoded() { self.invalidateNativeMedia() }
            if let prior = self.pendingNativePS, prior.encoded() != ps.encoded() { self.pendingNativeIDR = nil }
            self.pendingNativePS = ps
            self.rebuildNativeLayer()
            if self.nativeLayer != nil { self.applyFormat(ps) }
        }
    }

    private func applyFormat(_ ps: ParameterSets) {
        // The host repeats the parameter sets with every keyframe. Only a real change (a new source,
        // a resize) needs a new format description and a blank layer; a repeat must not flicker.
        let encoded = ps.encoded()
        if encoded == lastParameterSets, formatDescription != nil { return }
        lastParameterSets = encoded
        let buffers = ps.sets.map { set -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
            set.copyBytes(to: p, count: set.count)
            return p
        }
        defer { buffers.forEach { $0.deallocate() } }
        let pointers = buffers.map { UnsafePointer($0) }
        let sizes = ps.sets.map(\.count)

        var desc: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
            allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
            parameterSetSizes: sizes, nalUnitHeaderLength: Int32(ps.nalUnitHeaderLength),
            extensions: nil, formatDescriptionOut: &desc)
        guard status == noErr, let desc else { print("format description failed: \(status)"); return }
        if case .epoch(let epoch, _) = nativeBinding {
            let dimensions = CMVideoFormatDescriptionGetDimensions(desc)
            guard epoch.matchesEncodedDimensions(width: Int(dimensions.width), height: Int(dimensions.height)) else {
                invalidateNativeMedia()
                return
            }
        }
        formatDescription = desc
        waitingForKeyframe = true
        let dimensions = CMVideoFormatDescriptionGetDimensions(desc)
        let size = CGSize(width: CGFloat(dimensions.width), height: CGFloat(dimensions.height))
        pointerVideoSize = size
        onVideoSize?(size)
        placeCursor()
        onVideoSizeForPointer?(size)
        // Remove the last frame too: switching sources should show black until the new keyframe,
        // not the previous window frozen in place.
    }

    /// Picture in Picture's pause (`on`) and play: paused, frames are dropped before they are decoded and the
    /// layer keeps its last picture; played again, the picture waits for a keyframe, since the frames in
    /// between were never decoded, and the client is told it needs one (`onNeedsKeyframe`: KeyframeRecovery
    /// asks the Mac, which a still window would otherwise never send). On `renderQueue`.
    func setFrozen(_ on: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setFrozen(on) }
            return
        }
        guard on != frozen else { return }
        frozen = on
        #if DEBUG
        print("display: \(on ? "frozen: Picture in Picture is paused" : "frozen no more: waiting for a keyframe")")
        #endif
        if on { suspendNativePresentation(); return }
        restoreNativePresentation(newActivation: true)
        if waitingForKeyframe { onNeedsKeyframe?() }
    }

    /// A locked Mac (docs/locked-mac-plan.md): the picture removed at once, nothing shown until the next
    /// keyframe, the format kept. On `renderQueue` (the client's network queue), as `apply` and `enqueue`.
    func blank() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.blank() }
            return
        }
        let parameters = pendingNativePS
        let binding = nativeBinding
        let peer = nativeLegacyPeer
        invalidateNativeMedia()
        guard nativeBinding == binding, nativeLegacyPeer == peer else { return }
        pendingNativePS = parameters
        rebuildNativeLayer()
    }

    /// Session over: drop the picture and forget the format so the next Mac starts clean. (A frozen picture
    /// is let go by the client on `renderQueue`, after any freeze still queued: `setFrozen(false)`.)
    func clear() {
        nativeBinding = .closed
        pictureInPictureBinding = nil
        nativeLegacyPeer = nil
        invalidateNativeMedia()
        return
    }

    func enqueue(_ data: Data, isKeyframe: Bool) {
        return
    }

    func enqueueLegacy(_ data: Data, isKeyframe: Bool, peer: ObjectIdentifier) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationVisible, self.window != nil,
                  self.nativeBinding == .legacy, self.nativeLegacyPeer == peer else { return }
            guard self.nativeLayer != nil else {
                if isKeyframe { self.pendingNativeIDR = data }
                return
            }
            self.enqueueSample(data, isKeyframe: isKeyframe)
        }
    }

    @discardableResult
    private func enqueueSample(_ data: Data, isKeyframe: Bool, display: Bool = true) -> Bool {
        guard let displayLayer = nativeLayer, let desc = formatDescription, !frozen else { return false }
        let resuming = waitingForKeyframe
        if waitingForKeyframe {
            guard isKeyframe else { return false }
        }

        let count = data.count
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: count, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block,
              CMBlockBufferAssureBlockMemory(block) == noErr else { return false }
        let replaced = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: count)
        }
        guard replaced == noErr else { return false }

        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid)
        var size = count
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: desc, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                        sampleBufferOut: &sample) == noErr, let sample else { return false }

        // Show each frame as soon as it decodes instead of scheduling by timestamp.
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as NSArray?,
              let first = attachments.firstObject as? NSMutableDictionary else { return false }
        first[kCMSampleAttachmentKey_DisplayImmediately as String] = display
        if !display { first[kCMSampleAttachmentKey_DoNotDisplay as String] = true }

        var lost: Error?
        #if DEBUG
        if resuming, interruptedAt != nil, keyframesToLose > 0 {     // -SillKeyframeLost
            keyframesToLose -= 1
            print("display: -SillKeyframeLost: the keyframe that ends the wait is thrown away, as though the layer still read failed (\(keyframesToLose) more)")
            lost = NSError(domain: "SillKeyframeLost", code: 0)
        }
        #endif
        if checkLayer("at a frame", failedToDecode: lost, droppingKeyframe: resuming) { return false }
        if resuming { resumedAt = CACurrentMediaTime() }
        displayLayer.sampleBufferRenderer.enqueue(sample)
        waitingForKeyframe = false
        if let ticket = presentation.ticket {
            if isKeyframe { presentation.enqueuedIDR(ticket) }
            readPresentation(ticket)
        }
        if resuming {
            #if DEBUG
            if let at = interruptedAt {
                print("display: the picture is back, \(Int(((CACurrentMediaTime() - at) * 1000).rounded())) ms after it was interrupted")
                interruptedAt = nil
            }
            armLayerFailure()
            #endif
            if !replayingNativeGOP { onPictureBack?() }
        }
        return true
    }

    /// Whether the picture was interrupted: the layer failed (its `status`, with its `error`), could
    /// not decode a frame (`failedToDecode`, from its notification), or needs a flush before it
    /// decodes again (Sill was in the background, or another app took the decoder). If so the layer
    /// is flushed (it keeps the last image it showed), waits for a keyframe, and `onNeedsKeyframe` is
    /// told, since a still window on the Mac sends none. The Mac sends its parameter sets before
    /// every keyframe and every sample carries the format, so nothing else needs sending again. From
    /// each frame let through, the layer's notifications, and the picture's window becoming active
    /// (StreamClient). `droppingKeyframe`: the frame is the keyframe that ends the wait, which the
    /// flush throws away: `onPictureBack` is told first, so the client counts the picture back and
    /// lost again and asks again at a repeat's spacing (KeyframeRecovery), rather than taking the
    /// layer's word as part of an interruption whose keyframe already came. On `renderQueue`. True
    /// when it flushed.
    @discardableResult
    func checkLayer(_ why: String, failedToDecode: Error? = nil, droppingKeyframe: Bool = false) -> Bool {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.checkLayer(why, failedToDecode: failedToDecode, droppingKeyframe: droppingKeyframe)
            }
            return false
        }
        guard let displayLayer = nativeLayer, formatDescription != nil else { return false }
        let failed = displayLayer.status == .failed || displayLayer.error != nil
        let needsFlush = displayLayer.requiresFlushToResumeDecoding
        guard failed || needsFlush || failedToDecode != nil else { return false }
        #if DEBUG
        let what = failedToDecode.map { "could not decode a frame (\(($0 as NSError).code))" }
            ?? (failed ? "failed (\(displayLayer.error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "no error"))"
                       : "needs a flush to decode again")
        print("display: the picture was interrupted \(why): the layer \(what)\(needsFlush && failed ? " and needs a flush" : ""); flushed"
              + (droppingKeyframe ? " with the keyframe it waited for" : "") + ", waiting for a keyframe")
        if interruptedAt == nil { interruptedAt = CACurrentMediaTime() }
        #endif
        // 실패한 복구 GOP를 새 delta로 되살리지 않는다. 다음 live IDR가 필요하다.
        if recoveredDisplay != nil { nativeRecovery.reset() }
        // CCR 승인 ticket은 decode 실패와 함께 철회한다. 원본의 keyframe 요청·복구 순서는 유지한다.
        invalidateNativeMedia(preservingRecovery: true)
        rebuildNativeLayer()
        waitingForKeyframe = true
        if droppingKeyframe { onPictureBack?() }    // first: both reach the client in this order
        onNeedsKeyframe?()
        return true
    }

    #if DEBUG
    /// When the picture was first interrupted, for the console's "back, N ms after" line.
    private var interruptedAt: CFTimeInterval?
    /// `-SillKeyframeLost <n>` (ContentView's harness contract): the first n keyframes that end a wait
    /// after an interruption are thrown away by `checkLayer`'s flush, as though the layer still read
    /// failed when they came (as it can while another app holds the decoder), so the client's next
    /// ask runs for real.
    private var keyframesToLose = UserDefaults.standard.integer(forKey: "SillKeyframeLost")
    /// `-SillLayerFail <s>[,<s>…]` (ContentView's harness contract): at each of these seconds after the
    /// launch's first picture, a frame that cannot decode goes onto the layer, so the recovery runs for
    /// real: the layer's notification, the flush, the client's one ask (kind 44) and the Mac's keyframe.
    private static let layerFailTimes: [Double] = (UserDefaults.standard.string(forKey: "SillLayerFail") ?? "")
        .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 > 0 }
    private var layerFailArmed = true

    /// On the first picture of the launch (`enqueue`, on `renderQueue`).
    private func armLayerFailure() {
        guard layerFailArmed, !Self.layerFailTimes.isEmpty, let queue = renderQueue else { return }
        layerFailArmed = false
        print("display: -SillLayerFail: a frame that cannot decode goes onto the layer at \(Self.layerFailTimes) s")
        for time in Self.layerFailTimes {
            queue.asyncAfter(deadline: .now() + time) { [weak self] in self?.breakLayer() }
        }
    }

    /// A sample of noise behind an HEVC NAL length far longer than the sample, marked a keyframe to be
    /// shown at once, in the stream's own format: the decoder refuses it.
    private func breakLayer() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.breakLayer() }
            return
        }
        guard let displayLayer = nativeLayer, let desc = formatDescription else { print("display: -SillLayerFail: no picture to break"); return }
        var bytes: [UInt8] = [0x7F, 0xFF, 0xFF, 0xFF, 0x26, 0x01]
        bytes += (0..<506).map { _ in UInt8.random(in: 0...255) }
        var block: CMBlockBuffer?
        var sample: CMSampleBuffer?
        var size = bytes.count
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid)
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: bytes, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count) == noErr,
              CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: desc, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else {
            print("display: -SillLayerFail: could not make the frame"); return
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as NSArray?,
           let first = attachments.firstObject as? NSMutableDictionary {
            first[kCMSampleAttachmentKey_DisplayImmediately as String] = true
        }
        print("display: -SillLayerFail: a frame that cannot decode goes onto the layer now")
        displayLayer.enqueue(sample)
    }
    #endif

    func setPresentation(epoch: VideoEpoch?, peer: ObjectIdentifier?, modern: Bool) {
        let next: NativeBinding
        if modern, let epoch, let peer { next = .epoch(epoch, peer) }
        else { next = modern ? .closed : .legacy }
        guard nativeBinding != next || (next == .legacy && nativeLegacyPeer != peer) else { return }
        pictureInPictureBinding = nil
        nativeLegacyPeer = modern ? nil : peer
        nativeBinding = next
        invalidateNativeMedia()
        rebuildNativeLayer()
    }

    private func suspendNativePresentation(keepingVisiblePicture: Bool = false) {
        showBackgroundReturnPicture(nil, neutral: hasActiveBackgroundReturn)
        if !keepingVisiblePicture {
            // epoch 없는 legacy에는 같은 source임을 증명할 수 있는 복구 캐시를 만들지 않는다.
            guard case .epoch = nativeBinding else { invalidateNativeMedia(); return }
            presentationShield.isHidden = false
        }
        inputPresentation = nil
        cursorLayer.isHidden = true
        onPresentation?(nil)
    }

    private func restoreNativePresentation(newActivation: Bool = false) {
        guard canRenderNativeMedia else { suspendNativePresentation(); return }
        if presentationForeground && !appIsBackgrounded { showActiveBackgroundReturn() }
        if newActivation { mayReplayNativeGOP = true }
        if nativeRecoveryNeeded, nativeLayer != nil, recoveredDisplay == nil {
            invalidateNativeMedia(preservingRecovery: true)
        }
        rebuildNativeLayer()
        guard nativeLayer != nil else { return }
        if checkLayer("as the same presentation returned") { return }
        if waitingForKeyframe { replayPreservedKeyframe() }
        if let ticket = presentation.ticket { readPresentation(ticket) }
    }

    private func replayPreservedKeyframe() {
        guard canRenderNativeMedia, !frozen, mayReplayNativeGOP, nativeRecoveryNeeded,
              case .epoch = nativeBinding, let child = nativeLayer, !child.isReadyForDisplay, formatDescription != nil,
              !nativeRecovery.hasGap, let ticket = presentation.ticket,
              let ps = pendingNativePS, let idr = nativeRecovery.frames.first,
              PresentationMedia.validFrame(idr, nalLength: ps.nalUnitHeaderLength, keyframe: true) else { return }
        let frames = nativeRecovery.frames
        let revision = nativeRecovery.revision
        mayReplayNativeGOP = false
        replayingNativeGOP = true
        recoveredDisplay = (ticket, revision)
        // 새 layer에서 참조 프레임은 decode만 하고, 마지막 수신 프레임 하나만 표시한다.
        for (index, frame) in frames.enumerated() {
            guard nativeLayer === child, presentation.ticket == ticket, nativeRecovery.revision == revision,
                  enqueueSample(frame, isKeyframe: index == 0, display: index == frames.count - 1) else {
                replayingNativeGOP = false
                if nativeRecovery.revision == revision { nativeRecovery.reset() }
                if nativeLayer === child { invalidateNativeMedia(preservingRecovery: true); rebuildNativeLayer() }
                return
            }
        }
        replayingNativeGOP = false
        readPresentation(ticket)
    }

    private func loseNativeContinuity() {
        nativeRecovery.reset()
        mayReplayNativeGOP = false
        nativeRecoveryNeeded = true
        invalidateNativeMedia(preservingRecovery: true)
        rebuildNativeLayer()
        onNeedsKeyframe?()
    }

    func captureBackgroundReturnPicture() {
        guard case .epoch = nativeBinding, !rendersInPictureInPicture, !frozen, !backgroundReturnDeviceLocked,
              backgroundReturnDeadline == nil else { return }
        backgroundReturnDeadline = ProcessInfo.processInfo.systemUptime + 12
        let expiry = DispatchWorkItem { [weak self] in self?.clearBackgroundReturnPicture() }
        backgroundReturnExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(12), execute: expiry)
        if #available(iOS 17.4, *), presentation.admitted != nil,
           let pixels = nativeLayer?.sampleBufferRenderer.displayedPixelBuffer() {
            var image: CGImage?
            if VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr {
                backgroundReturnPicture = image
            }
        }
    }

    func setBackgroundReturnDeviceLocked(_ locked: Bool) {
        backgroundReturnDeviceLocked = locked
        if locked { clearBackgroundReturnPicture() }
    }

    private func clearBackgroundReturnPicture() {
        backgroundReturnExpiry?.cancel()
        backgroundReturnExpiry = nil
        backgroundReturnDeadline = nil
        backgroundReturnPicture = nil
        showBackgroundReturnPicture(nil)
    }

    private var hasActiveBackgroundReturn: Bool {
        backgroundReturnDeadline.map { ProcessInfo.processInfo.systemUptime < $0 } ?? false
    }

    private func showActiveBackgroundReturn() {
        guard backgroundReturnDeadline != nil else { return }
        guard hasActiveBackgroundReturn else {
            clearBackgroundReturnPicture()
            return
        }
        showBackgroundReturnPicture(backgroundReturnPicture, waiting: true)
    }

    private func showBackgroundReturnPicture(_ image: CGImage?, waiting: Bool = false, neutral: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        presentationShield.contents = image
        presentationShield.backgroundColor = ((neutral || waiting && image == nil) ? UIColor(white: 0.14, alpha: 1) : UIColor.black).cgColor
        backgroundReturnLabel.isHidden = !waiting || image != nil
        CATransaction.commit()
    }

    func prepareForAppBackground() {
        captureBackgroundReturnPicture()
        appIsBackgrounded = true
        guard case .epoch = nativeBinding, !rendersInPictureInPicture else {
            clearBackgroundReturnPicture()
            return
        }
        if pictureInPictureOffered, window != nil {
            // iOS가 자동 PiP를 시작할 controller와 layer를 남겨 둔다. 유예가 끝날 때까지 시작하지 않으면 정리한다.
            pictureInPictureHandoff?.cancel()
            let handoff = DispatchWorkItem { [weak self] in self?.endPictureInPictureHandoff(teardown: true) }
            pictureInPictureHandoff = handoff
            DispatchQueue.main.asyncAfter(deadline: .now() + PictureInPicturePolicy.handoffGrace, execute: handoff)
            PictureInPicture.log.notice("display: Sill left with the picture offered: layer kept \(PictureInPicturePolicy.handoffGrace, privacy: .public) s for iOS's automatic start")
            return
        }
        leaveForBackground()
    }

    /// The background's teardown: the layer waits for a live keyframe on the return.
    private func leaveForBackground() {
        awaitLiveKeyframe()
        // A scene animation can make Sill visible before the active notification. It may show a
        // neutral cover during that interval, but only an active scene may reveal the saved image.
        showBackgroundReturnPicture(nil, neutral: hasActiveBackgroundReturn)
    }

    /// The handoff ends: PiP started (no teardown), Sill came back, or the grace or the offer ended without a
    /// start (the background's teardown, if Sill is still away).
    private func endPictureInPictureHandoff(teardown: Bool) {
        guard let handoff = pictureInPictureHandoff else { return }
        handoff.cancel()
        pictureInPictureHandoff = nil
        guard teardown, appIsBackgrounded, case .epoch = nativeBinding, !rendersInPictureInPicture else { return }
        PictureInPicture.log.notice("display: iOS did not start Picture in Picture within the handoff: the background's teardown runs")
        leaveForBackground()
    }

    /// PictureInPicture's offer for this window's picture (main thread).
    func setPictureInPictureOffered(_ offered: Bool) {
        guard pictureInPictureOffered != offered else { return }
        pictureInPictureOffered = offered
        if !offered { endPictureInPictureHandoff(teardown: true) }
    }

    func resumeFromAppBackground() {
        endPictureInPictureHandoff(teardown: false)
        appIsBackgrounded = false
        if presentationForeground && canRenderNativeMedia { showActiveBackgroundReturn() }
        requestForegroundIDRIfReady()
    }

    private func awaitLiveKeyframe(_ idr: Data? = nil) {
        nativeRecovery.reset()
        mayReplayNativeGOP = false
        waitingForForegroundIDR = true
        pendingLiveIDR = idr
        let binding = nativeBinding
        invalidateNativeMedia(preservingRecovery: true)
        guard nativeBinding == binding else { return }
        nativeRecoveryNeeded = false
        rebuildNativeLayer()
    }

    private func requestForegroundIDRIfReady() {
        guard waitingForForegroundIDR, !appIsBackgrounded || rendersInPictureInPicture,
              presentationForeground || rendersInPictureInPicture,
              canRenderNativeMedia, nativeLayer != nil else { return }
        waitingForForegroundIDR = false
        let idr = pendingLiveIDR
        pendingLiveIDR = nil
        if let idr, let ps = pendingNativePS, case .epoch(let epoch, let peer) = nativeBinding,
           PresentationMedia.validFrame(idr, nalLength: ps.nalUnitHeaderLength, keyframe: true) {
            receiveFrame(idr, keyframe: true, epoch: epoch.id, peer: peer)
            return
        }
        onNeedsKeyframe?()
    }

    func setPresentationForeground(_ foreground: Bool, visible: Bool? = nil) {
        let visible = visible ?? foreground
        guard presentationForeground != foreground || presentationVisible != visible else { return }
        let becameVisible = visible && !presentationVisible
        if !foreground { transitionPicture = visible ? UUID() : nil }
        presentationForeground = foreground
        presentationVisible = visible
        if !foreground { suspendNativePresentation(keepingVisiblePicture: visible && canRenderNativeMedia) }
        if canRenderNativeMedia && (foreground || becameVisible || rendersInPictureInPicture) {
            restoreNativePresentation(newActivation: foreground || becameVisible)
        }
        requestForegroundIDRIfReady()
        if foreground, let transition = transitionPicture {
            // A still Mac may send nothing while AVFoundation is stuck in not-ready.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                guard let self, self.transitionPicture == transition, self.presentationForeground,
                      let ticket = self.presentation.ticket else { return }
                self.transitionPicture = nil
                self.readPresentation(ticket)
            }
        }
    }

    /// PiP 승인은 영상에만 사용한다. 입력 ticket은 전경 복귀 시 새로 발행한다.
    func setPictureInPictureActive(_ active: Bool) {
        defer { PictureInPicture.trace("display: active \(active), renders \(rendersInPictureInPicture), admitted \(presentation.admitted != nil), layer frame \(nativeLayer?.frame ?? .zero) in \(bounds)") }
        if active {
            if let ticket = presentation.ticket { readPresentation(ticket) }
            guard pictureInPictureBinding == nil,
                  case .epoch = nativeBinding, presentation.admitted != nil else { return }
            pictureInPictureBinding = nativeBinding
            endPictureInPictureHandoff(teardown: false)
            clearBackgroundReturnPicture()
        } else {
            guard pictureInPictureBinding != nil else { return }
            pictureInPictureBinding = nil
            if appIsBackgrounded { awaitLiveKeyframe() }
        }
        if canRenderNativeMedia { restoreNativePresentation() }
        else { suspendNativePresentation() }
    }

    func receiveParameters(_ ps: ParameterSets, epoch: UUID, peer: ObjectIdentifier) {
        guard case .epoch(let binding, let expected) = nativeBinding, binding.id == epoch, expected == peer,
              ps.encoded().count <= StreamMessage.maxOtherHostPayload else { return }
        if let prior = pendingNativePS, prior.encoded() != ps.encoded() {
            invalidateNativeMedia(keepingReturnCover: true)
            // 외부 철회 callback이 source를 바꿨다면 이 패킷의 자료를 다시 넣지 않는다.
            guard nativeBinding == .epoch(binding, expected) else { return }
        }
        pendingNativePS = ps
        guard canRenderNativeMedia else { return }
        rebuildNativeLayer()
        if nativeLayer != nil { applyFormat(ps) }
    }

    func receiveFrame(_ data: Data, keyframe: Bool, epoch: UUID, peer: ObjectIdentifier) {
        guard case .epoch(let binding, let expected) = nativeBinding, binding.id == epoch, expected == peer,
              !appIsBackgrounded || keepsLayerForPictureInPicture, let ps = pendingNativePS else { return }
        guard data.count <= StreamMessage.maxFramePayload,
              PresentationMedia.validFrame(data, nalLength: ps.nalUnitHeaderLength, keyframe: keyframe) else {
            pendingLiveIDR = nil
            if !nativeRecovery.hasGap { loseNativeContinuity() }
            return
        }
        if waitingForForegroundIDR {
            // Without the intervening deltas, only an unbroken live IDR can seed the replacement layer.
            pendingLiveIDR = keyframe ? data : nil
            return
        }
        // 복구 tail의 표시 확인 전에 더 새 패킷이 오면 과거 tail로 입력을 열지 않는다.
        if recoveredDisplay != nil {
            // Another replay would race the next delta again. Recover from a live IDR after the flush.
            awaitLiveKeyframe(keyframe ? data : nil)
            return
        }
        let hadGOP = !nativeRecovery.hasGap
        guard nativeRecovery.append(data, keyframe: keyframe) else {
            if hadGOP { loseNativeContinuity() }
            return
        }
        mayReplayNativeGOP = true
        guard canRenderNativeMedia, !frozen else {
            nativeRecoveryNeeded = true
            waitingForKeyframe = true
            return
        }
        if nativeLayer == nil {
            nativeRecoveryNeeded = true
            rebuildNativeLayer()
            return
        }
        if nativeRecoveryNeeded {
            restoreNativePresentation()
            return
        }
        if !enqueueSample(data, isKeyframe: keyframe) {
            invalidateNativeMedia(preservingRecovery: true)
            rebuildNativeLayer()
        }
    }

    private func invalidateNativeMedia(preservingRecovery: Bool = false, keepingReturnCover: Bool = false, line: Int = #line) {
        if pictureInPictureOffered { PictureInPicture.trace("display: layer let go, line \(line)") }
        // 이전 layer와 observer 정리를 외부 callback보다 먼저 확정한다. 중첩 철회는 기존 barrier를 유지한다.
        let old = nativeLayer
        nativeLayer = nil
        let retirementID = UUID()
        if let old {
            old.isHidden = true
            old.removeFromSuperlayer()
            retiring = (retirementID, old)
        }
        layerObservers.forEach { NotificationCenter.default.removeObserver($0) }
        layerObservers = []
        presentationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        presentationObservers = []
        presentation.revoke()
        transitionPicture = nil
        inputPresentation = nil
        presentationShield.isHidden = false
        cursorLayer.isHidden = true
        formatDescription = nil
        lastParameterSets = nil
        waitingForKeyframe = true
        recoveredDisplay = nil
        if !preservingRecovery {
            if keepingReturnCover && hasActiveBackgroundReturn {
                backgroundReturnPicture = nil
                showBackgroundReturnPicture(nil, waiting: presentationForeground && !appIsBackgrounded, neutral: true)
            } else {
                clearBackgroundReturnPicture()
            }
            waitingForForegroundIDR = appIsBackgrounded && !rendersInPictureInPicture
            pendingLiveIDR = nil
            pendingNativePS = nil
            pendingNativeIDR = nil
            nativeRecovery.reset()
            mayReplayNativeGOP = false
            nativeRecoveryNeeded = false
        } else {
            nativeRecoveryNeeded = true
        }
        pointerVideoSize = .zero
        onPresentation?(nil)
        onVideoSize?(.zero)
        onSampleBufferLayerChange?(nil)
        guard let old else { return }
        old.sampleBufferRenderer.flush(removingDisplayedImage: true) { [weak self, old] in
            DispatchQueue.main.async {
                guard let self, self.retiring?.id == retirementID, self.retiring?.layer === old else { return }
                self.retiring = nil
                self.rebuildNativeLayer()
            }
        }
    }

    private func rebuildNativeLayer() {
        guard canRenderNativeMedia, nativeLayer == nil, retiring == nil, nativeBinding != .closed else { return }
        let child = AVSampleBufferDisplayLayer()
        child.videoGravity = .resizeAspect
        child.frame = pictureFrame
        layer.insertSublayer(child, at: 0)
        nativeLayer = child
        observeLayer(child)
        switch nativeBinding {
        case .epoch(let epoch, let peer):
            presentation.begin(epoch: epoch, peer: peer, layer: ObjectIdentifier(child))
            let ticket = presentation.ticket!
            for name in [NSNotification.Name.AVSampleBufferDisplayLayerReadyForDisplayDidChange] {
                presentationObservers.append(NotificationCenter.default.addObserver(forName: name, object: child, queue: .main) { [weak self, weak child] note in
                    guard let self, let child, self.nativeLayer === child, self.presentation.ticket == ticket else { return }
                    self.readPresentation(ticket)
                })
            }
        case .legacy: presentationShield.isHidden = true
        case .closed: break
        }
        onSampleBufferLayerChange?(child)
        if let ps = pendingNativePS { applyFormat(ps) }
        if case .epoch = nativeBinding { replayPreservedKeyframe() }
        else if let idr = pendingNativeIDR { pendingNativeIDR = nil; enqueueSample(idr, isKeyframe: true) }
        requestForegroundIDRIfReady()
    }

    /// Retire input tokens without replacing the picture, decoder or native layer. The existing
    /// readiness/health/foreground checks are the only way a fresh input ticket can be issued.
    func renewInputPresentation() {
        inputPresentation = nil
        onPresentation?(nil)
        if let ticket = presentation.ticket { readPresentation(ticket) }
    }

    private func readPresentation(_ ticket: VisionPresentation.Ticket) {
        guard presentation.ticket == ticket, let child = nativeLayer, ObjectIdentifier(child) == ticket.layer else { return }
        guard !replayingNativeGOP else { return }
        if frozen || (nativeRecovery.hasGap && nativeBinding != .legacy) {
            inputPresentation = nil
            presentationShield.isHidden = false
            cursorLayer.isHidden = true
            onPresentation?(nil)
            return
        }
        // 비활성·이탈 중의 readiness 하강은 입력을 철회할 뿐 정상 decoder를 파괴하지 않는다.
        guard canRenderNativeMedia else { suspendNativePresentation(); return }
        if checkLayer("as presentation became ready") { return }
        let ready = child.isReadyForDisplay
        let healthy = child.status != .failed && !child.requiresFlushToResumeDecoding
        // Activation can arrive before the layer becomes ready again. Wait for its next ready signal
        // without opening input or replacing the already-admitted picture.
        if transitionPicture != nil, healthy, presentation.admitted == ticket {
            if !ready { return }
            if presentationForeground { transitionPicture = nil }
        }
        presentation.observe(ticket, ready: ready, healthy: healthy,
                             attached: window != nil || rendersInPictureInPicture, foreground: canRenderNativeMedia)
        guard presentation.ticket != nil else {
            invalidateNativeMedia(preservingRecovery: true)
            rebuildNativeLayer()
            onNeedsKeyframe?()
            return
        }
        let admitted = presentation.admitted
        var recoveredPicture = false
        if let recovery = recoveredDisplay {
            // 새 layer의 참조 프레임은 DoNotDisplay다. 첫 표시 readiness는 오직 복구 tail의 증명이다.
            guard recovery.ticket == ticket, recovery.revision == nativeRecovery.revision,
                  admitted != nil else {
                inputPresentation = nil
                presentationShield.isHidden = false
                cursorLayer.isHidden = true
                onPresentation?(nil)
                return
            }
            recoveredDisplay = nil
            nativeRecoveryNeeded = false
            recoveredPicture = true
        }
        presentationShield.isHidden = admitted != nil
        if admitted != nil, presentationForeground, backgroundReturnExpiry != nil {
            clearBackgroundReturnPicture()
        }
        guard presentationForeground, window != nil, !waitingForKeyframe, let admitted else {
            inputPresentation = nil
            onPresentation?(nil)
            return
        }
        if inputPresentation?.epoch != admitted.epoch || inputPresentation?.peer != admitted.peer
            || inputPresentation?.layer != admitted.layer {
            inputPresentation = VisionPresentation.Ticket(epoch: admitted.epoch, peer: admitted.peer, layer: admitted.layer)
        }
        onPresentation?(inputPresentation)
        if recoveredPicture, nativeLayer === child, presentation.ticket == ticket { onPictureBack?() }
    }
}

struct StreamView: UIViewRepresentable {
    let client: StreamClient
    /// The picture's zoom, which the sprite counters (`HEVCDisplayView.setZoom`).
    var zoom = StreamZoom()
    /// The iPad's main scene on a real monitor draws the picture filling the pane, its overflow cropped, and panned by
    /// the Mac's pointer (`StreamClient.pictureFillPan`, which says no for any other source). Every other screen
    /// leaves it false: the picture letterboxed as it was.
    var fills = false

    /// Hosts the client's single display view. SwiftUI may build the new layout's host before it
    /// dismantles the old one, so detach the view from wherever it was first.
    func makeUIView(context: Context) -> HEVCDisplayView {
        let view = client.displayView
        view.removeFromSuperview()
        #if DEBUG
        view.attachDiagnostics(to: client)
        #endif
        wirePointer(view)
        view.setZoom(zoom)
        view.setFillPan(fillProvider)
        return view
    }

    /// Connects the client's pointer to the sprite, with no SwiftUI in between (a re-render per move
    /// is the lag this avoids). Runs on every re-host, rotation included: the hooks are plain
    /// assignments, so the newest replaces the last instead of stacking. This is the only place that
    /// sets `onPointerChange`. Main thread, like everything the closures touch.
    private func wirePointer(_ view: HEVCDisplayView) {
        let client = self.client
        client.onCursorShapeChange = { [weak view] shape in view?.setCursorShape(shape) }
        view.setCursorShape(client.cursorShape)
        client.onPointerChange = { [weak view] p in view?.setPointer(p) }
        // A new frame size (another source, an Aa resize) changes what a fraction means: this
        // device's own pointer, while it shows, starts again in the middle and the Mac's goes there
        // too (after the tour, while one shows: `pointerFrameChanged`); the Mac's arrow follows the
        // host's next report.
        view.onVideoSizeForPointer = { [weak client] _ in client?.pointerFrameChanged() }
        // Catch up with what the sprite shows now (a pointer set before this view was hosted).
        client.renderPointer()
    }

    func updateUIView(_ uiView: HEVCDisplayView, context: Context) {
        uiView.setZoom(zoom)
        uiView.setFillPan(fillProvider)
    }

    private var fillProvider: (() -> PicturePan?)? { fills ? { [weak client] in client?.pictureFillPan } : nil }
}

// MARK: - The picture's zoom

/// The picture's zoom for one stream screen (StreamZoom; issue #65): StreamScreen's, so a turn keeps it
/// and the next session starts at 1×. The input view reads it for every touch and writes it while two
/// fingers pinch or move the picture (InputOverlay's `readZoom` and `writeZoom`); only
/// `ZoomedStreamView` watches it, so a pinch redraws the picture's transform and nothing else of the
/// stream screen.
final class StreamZoomModel: ObservableObject {
    @Published private(set) var zoom = StreamZoom()

    func set(_ new: StreamZoom) {
        if new != zoom { zoom = new }
    }

    /// Another source, whoever picked it: the whole picture.
    func reset() {
        var z = zoom
        z.reset()
        set(z)
    }

    /// The picture's pane is another size: the zoom stays on the same point of the picture.
    func paneResized(to size: CGSize) {
        var z = zoom
        z.resized(to: size)
        set(z)
    }

    /// Only a pointer move sent by the on-screen trackpad follows the pointer, never a click,
    /// scroll, direct touch or a pointer report from the Mac; and only with Follow the Pointer on,
    /// which the trackpad checks before it calls this (StreamZoom.FollowPointer, `TrackpadSurface.picture`).
    /// `screenScale`: the screen's pixels a point, so the picture's rect is the one PictureFit draws
    /// (one for one at the pane's top-left for an iPhone's pixel-for-pixel Virtual Desktop, #408).
    func followTrackpadPointer(_ point: CGPoint, videoSize: CGSize, screenScale: CGFloat?) {
        var z = zoom
        let videoRect = HEVCDisplayView.videoRect(in: CGRect(origin: .zero, size: z.pane),
                                                videoSize: videoSize, screenScale: screenScale)
        z.followTrackpadPointer(point, videoRect: videoRect)
        set(z)
    }
}

/// The stream's view as the picture's zoom shows it: scaled about the pane's middle and moved
/// (`.scaleEffect(scale).offset(offset)`, which `StreamZoom`'s mapping is the inverse of), inside the
/// pane's clip; the pointer sprite at its own size (`StreamView.zoom`). The view fills the pane, but for a
/// picture that is the pane's own pixels less a hairline (PictureFit: an iPhone's pixel-for-pixel Virtual
/// Desktop): then it is the picture's own size at the pane's top-left, so the layer draws it one for one,
/// never scaled by a hair; the zoom still scales the whole pane about its middle.
struct ZoomedStreamView: View {
    let client: StreamClient
    @ObservedObject var zoom: StreamZoomModel
    /// `StreamView.fills`.
    private let fills: Bool
    private let videoSize: CGSize
    @Environment(\.displayScale) private var displayScale

    init(client: StreamClient, zoom: StreamZoomModel, fills: Bool = false) {
        self.client = client
        self.zoom = zoom
        self.fills = fills
        videoSize = client.videoSize
    }

    var body: some View {
        GeometryReader { pane in
            let bounds = CGRect(origin: .zero, size: pane.size)
            let fit = PictureFit.oneToOne(in: bounds, videoSize: videoSize, screenScale: displayScale)
                ? PictureFit.rect(in: bounds, videoSize: videoSize, screenScale: displayScale).size : pane.size
            StreamView(client: client, zoom: zoom.zoom, fills: fills)
                .frame(width: fit.width, height: fit.height)
                .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { zoom.paneResized(to: $0) }
        .scaleEffect(zoom.zoom.scale)
        .offset(zoom.zoom.offset)
        // Drawn past the pane when zoomed, and a clip does not clip hit testing: never a touch's target
        // (sideways the bar comes before the picture, and its buttons' touches must stay theirs).
        .allowsHitTesting(false)
    }
}
