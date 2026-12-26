import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import GameController
import os
import StreamProtocol

/// What the stream's surfaces need of the client for an Apple Pencil (`StreamClient.penLink`).
struct PenLink {
    /// Whether a stroke that begins now goes to the Mac as a pen's (kind 45): the switch, and the Mac.
    var asPen: () -> Bool = { false }
    /// One Pencil message (`StreamClient.sendPen`).
    var send: (PenInput) -> Void = { _ in }
    /// The tip landed (`true`) or lifted, at a touch's time.
    var touching: (Bool, TimeInterval) -> Void = { _, _ in }
    /// Whether a finger stroke that began at this time says nothing: a palm resting while the Pencil
    /// draws (PenStrokes.Palm), while Ignore Fingers While Drawing is on.
    var fingersSilent: (TimeInterval) -> Bool = { _ in false }
    /// This device's Pencil switches, read as a stroke or a hover begins (PencilSettings).
    var settings: () -> PencilSettings = { PencilSettings() }
}

/// The touch layer over the streamed video. Direct-touch model: where you touch is where the Mac's
/// pointer goes, and the Apple Pencil is the mouse. Everything leaves here as an `InputEvent` whose
/// position is a fraction of the *video frame*, not of this view — the video is drawn aspect-fit by
/// `HEVCDisplayView`, so the letterbox has to be taken out before normalizing.
///
/// It is also where the keyboard goes: keys and typed text reach the Mac only while this view is first
/// responder, which its `InputOverlayProxy` decides (HardwareKeyboardPolicy: by itself whenever a
/// hardware keyboard is attached, else with the Keyboard button), and a trackpad's or a mouse's
/// scrolling over the picture comes here too (docs/hardware-keyboard-plan.md). It is a text input, not
/// only a key input, so an input method's composition and dictation reach the Mac (#138,
/// `TextComposition`), in whichever keyboards and dictation languages the person set up in iOS
/// Settings; Scribble never writes into it, as the Pencil is the Mac's mouse here.
final class InputOverlayView: UIView, UITextInput, UIGestureRecognizerDelegate {
    /// Pixel size of the streamed frame. Zero until the host's parameter sets arrive; input is
    /// ignored until then, since there is nothing on screen to aim at.
    var videoSize: CGSize = .zero
    /// The pan of a picture that fills the pane (`StreamClient.pictureFillPan`), read for every touch so it lands
    /// where the layer draws it; nil, or a closure that says nil, where the picture is letterboxed.
    var fillPan: (() -> PicturePan?)?
    var send: (InputEvent) -> Void = { _ in }
    /// Whether a finger landing at these frame fractions is on a window's title bar (`StreamClient.landsOnTitleBar`, row 38):
    /// false from a Mac that sends no window frames, where only a long press drags a window (TouchHold).
    var titleBarHit: (Double, Double) -> Bool = { _, _ in false }
    /// Whether the Mac takes the Globe key (`StreamClient.macTakesGlobe`): the top edge's right quarter is Control Center.
    var macTakesGlobe: () -> Bool = { false }
    /// Asks the Mac for a screenshot of the display shown (`StreamClient.requestScreenshot`); false from a Mac that has
    /// none, and ⌘⇧3 goes as before.
    var requestScreenshot: () -> Bool = { false }
    var captureInputSender: (() -> (InputEvent) -> Void)?
    private var inputGeneration = 0
    private var recognizerInputs: [ObjectIdentifier: (InputEvent) -> Void] = [:]
    private var pointerInputs: [ObjectIdentifier: (send: (InputEvent) -> Void, secondary: Bool, at: CGPoint)] = [:]

    /// The pointer is locked (InputOverlayProxy.pointerLocked).
    private var pointerLocked: Bool { keyboardProxy?.pointerLocked == true }

    private var allowsRemoteInput: Bool {
        guard let proxy = keyboardProxy else { return true }
        return proxy.view === self && proxy.remoteInputAllowed
    }

    private func capturedSender() -> (InputEvent) -> Void {
        let send = captureInputSender?() ?? send
        let generation = inputGeneration
        return { [weak self] event in
            // 해제는 시작한 세대로 보낸다. 도구 화면에서는 새 입력을 만들지 않는다.
            switch event {
            case .key(_, false, _), .pointer(.leftUp, _, _), .pointer(.rightUp, _, _),
                 .scrollGesture(.ended, _, _), .scrollGesture(.momentumEnded, _, _),
                 .magnify(.ended, _, _, _), .rotate(.ended, _, _, _):
                send(event)
            default:
                guard let self, self.inputGeneration == generation, self.allowsRemoteInput else { return }
                send(event)
            }
        }
    }

    private func sender(for gesture: UIGestureRecognizer, startsNewGesture: Bool = false) -> (InputEvent) -> Void {
        let id = ObjectIdentifier(gesture)
        if !startsNewGesture, let send = recognizerInputs[id] { return send }
        let send = capturedSender()
        recognizerInputs[id] = send
        return send
    }
    /// Who decides when this view holds the keyboard, told when it joins or leaves a window and when it
    /// becomes or resigns first responder (only the proxy's current view counts).
    weak var keyboardProxy: InputOverlayProxy?
    /// This view holds the keyboard for a hardware keyboard, not as the person's own: an empty input
    /// view, so iPadOS draws no keyboard and no shortcuts bar over the stream (`inputView`).
    private(set) var holdsForHardwareKeyboard = false
    /// What the proxy asked for (`take`), while UIKit makes this view first responder; nil when UIKit
    /// does it by itself.
    private var askedAutomatic: Bool?
    /// The input view while the hardware keyboard holds the keyboard: nothing, zero tall.
    private lazy var emptyInputView = UIView(frame: .zero)
    /// The assistant item's groups, put back when the person's own keyboard holds it.
    private var assistantGroups: (leading: [UIBarButtonItemGroup], trailing: [UIBarButtonItemGroup])?

    /// Modifiers the portrait key row is holding down for the next keystroke, while a key row is on
    /// screen to show them: empty on the device's side, in full screen and under the laptop pose's
    /// Keyboard toggle, whatever the row latched or locked before (ModifierLock.carried, #268).
    var latchedModifiers: KeyModifiers = []
    /// The part of `latchedModifiers` a use leaves latched: locked on the key row (ModifierLock).
    var lockedModifiers: KeyModifiers = []
    /// Fires once a latch has been spent, so the key row can un-highlight itself.
    var onModifiersConsumed: (() -> Void)?

    /// What iPadOS's text system sees: the composition in progress and what was typed since the Mac's
    /// caret last moved some other way.
    private var composition = TextComposition()
    /// A trim of what was typed waits for the next turn of the main queue (`typed`).
    private var trimQueued = false
    private var textSender: ((InputEvent) -> Void)?
    /// The composition in progress, drawn over the picture: the Mac has none of it until it is chosen.
    private lazy var compositionLabel: UILabel = {
        let label = PaddedLabel()
        label.font = .preferredFont(forTextStyle: .title3)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.backgroundColor = .secondarySystemBackground.withAlphaComponent(0.92)
        label.layer.cornerRadius = 8
        label.layer.masksToBounds = true
        label.isHidden = true
        label.isUserInteractionEnabled = false
        addSubview(label)
        return label
    }()
    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?

    /// Writes this device's own pointer and what drew it (`StreamClient.setOwnPointer`: a fraction of
    /// the video frame, nil for none). Only ever alongside what is sent anyway; it never sends
    /// anything itself. Everything here hands this device the pointer, and none of it shows an arrow
    /// by default (docs/pointer-visibility-plan.md, "What the device draws"): a finger is its own
    /// feedback and has just moved the Mac's cursor out from under it; the iPad's own trackpad or
    /// mouse has iPadOS's pointer; typing and keys stand in for the Mac hiding its cursor while you
    /// type. The Pencil's position is kept, from `.pencil`, and drawn only with Q2's flip
    /// (`PointerPresence.pencilShowsPointer`), in any layout, as a Pencil here is a mouse.
    var setOwnPointer: (CGPoint?, PointerPresence.Origin) -> Void = { _, _ in }

    /// Pan translation already turned into scroll, so each callback sends only the new delta.
    private var lastPanTranslation: CGPoint = .zero
    /// The iPad's trackpad's or a wheel's scroll in progress: where the pointer was as it began, where all
    /// of it goes, and its readings added up (PointerScroll).
    private var pointerScroll = PointerScroll()
    /// True between the `.scrollGesture(.began)` this view sent and its `.ended`, so an end is
    /// never sent for a pan that could not begin (no video yet).
    private var scrollGestureOpen = false
    private var pencilOwner: ObjectIdentifier?
    private var strokeSender: ((InputEvent) -> Void)?
    private var pointerPinchSender: ((InputEvent) -> Void)?
    private var fingerDragInput: (send: (InputEvent) -> Void, at: CGPoint)?
    private var scrollSender: ((InputEvent) -> Void)?
    /// The scroll in progress has had a change since it began. A finger's pan that UIKit lets begin only as the
    /// finger lifts (full screen's swipe in held it while it judged a touch at the left edge with the controls
    /// hidden, and the lift said it was not one: EdgeRecognizers.releasedAtLift) begins and ends with no change
    /// between, and its end then sends the travel first, so none is lost. Every other pan is as before.
    private var scrollChanged = false
    /// -1 while Reverse Scrolling turns the scroll in progress around (a finger's drag; a connected
    /// trackpad's or wheel's never), else 1 (`ScrollDirection`): read as each scroll begins, so its
    /// deltas and the coast after its lift keep the direction it began with.
    private var scrollFactor = 1.0
    /// The coast after a flick.
    private let momentum = ScrollMomentum()
    /// A locked GCMouse scroll gesture this view opened (`lockedMouseScrolled`), and its translation so far.
    private var lockedOpen = false
    private var lockedTotal = CGPoint.zero
    /// Which locked scroll path a gesture took, once a lock, for a device to show (LockedScrollPath).
    private static let scrollLog = Logger(subsystem: "sill.scroll", category: "scroll")
    /// True once the hover in progress has shown itself to be a Pencil. Sticky for the session so a
    /// Pencil reading zero for a moment at the bottom of its range does not flicker the pointer.
    private var hoverIsPencil = false
    /// Whether the session's Mac repeats a key held down (`StreamClient.hostKeyRepeat`, the window list's
    /// `keyRepeat`): a hardware keyboard's characters go to it as keys only then (KeyTyping), as a Mac that
    /// repeats none would type each once. Asked as each key goes down.
    var macRepeatsKeys: () -> Bool = { false }
    /// Whether the session's Mac has the ISO keyboards' two extra keys (ISOKeys.macHasThem, its window list's
    /// `keyRepeat` 2 or more): ⌥ with one of them goes to it as a key only then, and to a Mac before them
    /// through iPadOS's text system (ForwardedKeys.isoTyped). Asked as each key goes down.
    var macHasISOKeys: () -> Bool = { false }
    /// A three- or four-finger gesture this view decided, for the Mac (`StreamClient.sendGesture`,
    /// which checks this device's switch and the Mac's `gestures`, and shows the Desktop first while
    /// a window streams). True when it went.
    var sendGesture: (TrackpadGestures.Gesture, Int) -> Bool = { _, _ in false }
    /// Every direct touch, for three-finger strokes: from the moment three fingers are down, nothing
    /// of the stroke reaches the Mac but its gesture (`strokes.silent`, each finger handler's first
    /// line).
    private let strokes = StrokeObserver()
    /// The Pencil as a pen (docs/pencil-pressure-plan.md §5.2): the client's side of it, and this
    /// view's stroke and hover (PenStrokes), which say what goes to the Mac as kind 45.
    var pen = PenLink()
    private var penStrokes = PenStrokes()
    /// Smooth Pencil Lines' filter for the stroke under way (PenSmoothing), nil while it is off or between
    /// strokes.
    private var penSmoothing: PenSmoothing?
    /// A finger stroke that says nothing because the Pencil's tip is, or just was, on the glass: a
    /// resting palm must not click, right-click, scroll or make a gesture (each finger handler).
    private var palm: Bool { pen.fingersSilent(strokes.strokeBeganAt) }
    /// The finger pan, for where a scroll that a stroke's silence closes ends.
    private weak var scrollPan: UIPanGestureRecognizer?
    /// Whether this session's Mac takes a two-finger pinch and turn (`StreamClient.hostPinch`, the window
    /// list's `pinch`): Pinch's Zoom on ‹Mac› sends them only to a Mac that does (PinchRouting); on any other
    /// the picture zooms as before. Asked as each stroke begins and as a trackpad's pinch begins.
    var macTakesPinch: () -> Bool = { false }
    /// A trackpad connected to an iPad pinching and turning over the picture (iPadOS's transform events, at its
    /// pointer): the Mac's pinch and turn under Zoom on ‹Mac› (`handlePointerPinch`, `handlePointerRotation`).
    /// They take no touch at all (`gestureRecognizer(_:shouldReceive:)`), so a click of that trackpad and the
    /// Apple Pencil are never held back or cancelled by them. Fingers have no recognizer of their own for a
    /// pinch: the stroke rule decides them (StreamZoom.Stroke, `zoomTouch`).
    private weak var pointerPinch: UIPinchGestureRecognizer?
    private weak var pointerRotation: UIRotationGestureRecognizer?
    /// The Mac's pinch and turn this view has open, and where (a frame fraction): from a stroke of fingers
    /// (`stroke`, at the place the stroke rule gives) or a connected trackpad (`pointer`, where its pointer was
    /// as it began). Each gesture's began went out, its ended not yet.
    private var macPinch = MacPinchSent()
    /// The trackpad's pinch scale and turn at the last event sent, so each event carries only its own change.
    private var pointerPinchLast: CGFloat = 1
    private var pointerRotationLast: CGFloat = 0
    /// The iPad's trackpad (two fingers) or a Magic Mouse, and a mouse's wheel: scroll events over the
    /// picture, which carry no touch (`handleTrackpadScroll`, `handleWheel`).
    private weak var trackpadScroll: UIPanGestureRecognizer?
    private weak var wheelScroll: UIPanGestureRecognizer?
    /// The Pencil's hover and the iPad's pointer, which the pointer's scrolls recognize alongside.
    private weak var hover: UIHoverGestureRecognizer?
    /// The picture's zoom (StreamZoom, issue #65), whoever keeps it: the stream screen's, through these
    /// (InputOverlay), or this view alone (the touch rig). Read for every touch; written while two
    /// fingers pinch or move the picture.
    var readZoom: (() -> StreamZoom)?
    var writeZoom: ((StreamZoom) -> Void)?
    private var ownZoom = StreamZoom()
    var zoom: StreamZoom {
        get { readZoom?() ?? ownZoom }
        set { if let writeZoom { writeZoom(newValue) } else { ownZoom = newValue } }
    }
    /// Who the stroke on the picture belongs to, the Mac or the picture (StreamZoom.Stroke), from every
    /// direct touch the stroke observer sees.
    private var zoomStroke = StreamZoom.Stroke()
    private var strokeInputGeneration = 0
    /// The finger pan opened the Mac's scroll (its stroke was the Mac's when it began): its steps and its
    /// end go out. A pan whose stroke the picture took sends nothing at all.
    private var fingerScroll = false
    /// A finger held on the picture: with Hold, Then Drag on (the default), a right click at its lift or a
    /// left drag once it moves; off, a right click at once (TouchHold).
    private var hold = TouchHold()
    /// An iPad: macOS 27's touch rules (build 113, docs/macos27-touch-reference.md) apply on top of the old ones. An
    /// iPhone keeps what it did.
    private let onIPad = UIDevice.current.userInterfaceIdiom == .pad
    /// Two taps the Mac should count as a double click go out at one place (TapSnap, row 3).
    private var tapSnap = TapSnap()
    private var tapLanding: CGPoint?
    /// An iPad's fingers by count (FingerMap): its double pinch's clock.
    private var fingerMap = FingerMap()
    /// A pinch going out as zoom keys (PadPinch): its steps so far, and whether its began went.
    private var pinchKeys = PinchKeys()
    private var pinchKeysOpen = false
    /// Sill's magnifier is on (`StreamClient.macMagnifier`): an iPad's pinch is the Mac's Accessibility Zoom (PadPinch).
    var magnifierOn: () -> Bool = { false }
    /// Something is pressed on the picture or not: a finger, the Pencil, a click (EdgeFit waits while it is).
    var onHeld: ((Bool) -> Void)?
    private var heldFingers: Set<Int> = []
    private var reportedHeld = false
    private func reportHeld() {
        let held = !heldFingers.isEmpty || !pointerInputs.isEmpty || pencilOwner != nil
        guard held != reportedHeld else { return }
        reportedHeld = held
        onHeld?(held)
    }
    /// Two fingers tapped twice: the trackpad's smart zoom (SmartZoom, row 21).
    private var smartZoom = SmartZoom()
    /// The one-finger pan in progress is an edge swipe in, not a scroll (MacEdgeSwipe, rows 28 and 29): it has done
    /// what it does and sends nothing more.
    private var edgeSwipe: MacEdgeSwipe?
    /// The one-finger pan in progress is a window dragged by its title bar, from where the finger landed (TitleBarDrag).
    private var titleDrag = false
    /// The ring under a held finger: it is grabbed, and moving it drags (TouchHold.ringShown).
    private lazy var grabRing: CAShapeLayer = {
        let ring = CAShapeLayer()
        let d = Self.grabRingDiameter
        ring.path = UIBezierPath(ovalIn: CGRect(x: -d / 2, y: -d / 2, width: d, height: d)).cgPath
        ring.fillColor = UIColor.white.withAlphaComponent(0.18).cgColor
        ring.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
        ring.lineWidth = 2
        ring.shadowColor = UIColor.black.cgColor
        ring.shadowOpacity = 0.45
        ring.shadowRadius = 3
        ring.shadowOffset = .zero
        ring.isHidden = true
        layer.addSublayer(ring)
        return ring
    }()
    /// About a fingertip: big enough to see round the finger, small enough not to hide what it drags.
    private static let grabRingDiameter: CGFloat = 44
    /// A finger along the Mac's Dock (DockScrub): its touch, its stroke, and where its events go.
    private var dockScrub: (touch: UITouch, stroke: DockScrub, send: (InputEvent) -> Void, landedAt: TimeInterval, corner: CGPoint?)?
    /// A moment's word over the picture (CornerSwipe's shot).
    private lazy var noticeLabel: UILabel = {
        let l = PaddedNoticeLabel()
        l.font = .systemFont(ofSize: 14, weight: .semibold)
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        l.layer.cornerRadius = 10
        l.layer.masksToBounds = true
        l.numberOfLines = 0
        l.textAlignment = .center
        l.isHidden = true
        addSubview(l)
        return l
    }()
    private func showNotice(_ text: String) {
        noticeLabel.text = text
        let size = noticeLabel.sizeThatFits(CGSize(width: min(bounds.width - 40, 420), height: .greatestFiniteMagnitude))
        noticeLabel.frame = CGRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height - 80, width: size.width, height: size.height)
        noticeLabel.isHidden = false
        bringSubviewToFront(noticeLabel)
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.noticeLabel.text == text else { return }
            self.noticeLabel.isHidden = true
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true

        // Every finger recognizer is direct-touch only. Two reasons: a Pencil drag must never also
        // scroll, and a recognizer that does not track a touch does not cancel it, so Pencil touches
        // reach touchesBegan/Moved/Ended below intact.
        let directOnly = [NSNumber(value: UITouch.TouchType.direct.rawValue)]

        // One tap recognizer, no double-tap recognizer. Two quick single taps still become a Mac
        // double-click. A two-finger chord must win before the one-finger click is sent, or a
        // right-click over the Dock can launch the app beneath the first finger.
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.numberOfTapsRequired = 1
        tap.numberOfTouchesRequired = 1
        tap.allowedTouchTypes = directOnly
        tap.delegate = self
        addGestureRecognizer(tap)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.allowedTouchTypes = directOnly
        twoFingerTap.delegate = self
        addGestureRecognizer(twoFingerTap)
        tap.require(toFail: twoFingerTap)

        // An iPad: two fingers tapped twice are the trackpad's smart zoom (row 21). The single two-finger tap, the
        // right click, waits for it to fail, as a Mac with Smart Zoom on waits.
        if onIPad {
            let twoFingerDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerDoubleTap))
            twoFingerDoubleTap.numberOfTapsRequired = 2
            twoFingerDoubleTap.numberOfTouchesRequired = 2
            twoFingerDoubleTap.allowedTouchTypes = directOnly
            twoFingerDoubleTap.delegate = self
            addGestureRecognizer(twoFingerDoubleTap)
            twoFingerTap.require(toFail: twoFingerDoubleTap)
            // Three fingers tapped twice: undo, as iPadOS's productivity gesture (FingerMap).
            let threeFingerDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerDoubleTap))
            threeFingerDoubleTap.numberOfTapsRequired = 2
            threeFingerDoubleTap.numberOfTouchesRequired = 3
            threeFingerDoubleTap.allowedTouchTypes = directOnly
            threeFingerDoubleTap.delegate = self
            addGestureRecognizer(threeFingerDoubleTap)
        }

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress))
        longPress.minimumPressDuration = TouchHold.press
        longPress.allowableMovement = TouchHold.moveSlop
        longPress.numberOfTouchesRequired = 1
        longPress.allowedTouchTypes = directOnly
        longPress.delegate = self
        addGestureRecognizer(longPress)

        // One or two fingers scroll; the Mac gets the content delta, not a drag.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        pan.allowedTouchTypes = directOnly
        pan.delegate = self
        addGestureRecognizer(pan)

        // Pencil hover on the iPads that support it, and the trackpad/mouse pointer everywhere.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover))
        addGestureRecognizer(hover)
        self.hover = hover

        // The iPad's own trackpad and mouse scroll with scroll events, not touches, which only a pan
        // that allows them gets (#68): one for a trackpad's two fingers (continuous: a gesture with a
        // lift, then Sill's own coast, as a finger's), one for a wheel (discrete: plain deltas). Scroll
        // events only: no touch, so a click or a drag with the trackpad stays the pointer's
        // (`touchesBegan`), and a finger stays the finger pan's.
        let pointerOnly = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        for (mask, action) in [(UIScrollTypeMask.continuous, #selector(handleTrackpadScroll)),
                               (UIScrollTypeMask.discrete, #selector(handleWheel))] {
            let scroll = UIPanGestureRecognizer(target: self, action: action)
            scroll.allowedScrollTypesMask = mask
            scroll.maximumNumberOfTouches = 0
            scroll.allowedTouchTypes = pointerOnly
            scroll.delegate = self
            addGestureRecognizer(scroll)
            if mask == .continuous { trackpadScroll = scroll } else { wheelScroll = scroll }
        }

        // A trackpad connected to an iPad pinching or turning over the picture: the Mac's own pinch and turn,
        // at the pointer, under Pinch's Zoom on ‹Mac› (PinchRouting; Rotate on ‹Mac› for the turn), and nothing
        // otherwise, as before. iPadOS hands them over as transform events, which only a recognizer allowing
        // `.indirectPointer` gets; neither takes a touch (`gestureRecognizer(_:shouldReceive:)`), nor would
        // cancel or delay one it saw, so a click of that trackpad stays the pointer's (`touchesBegan`) and the
        // Pencil's touches reach this view whole, as "every finger recognizer is direct-touch only" keeps them.
        let pointerPinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePointerPinch))
        let pointerRotation = UIRotationGestureRecognizer(target: self, action: #selector(handlePointerRotation))
        for recognizer in [pointerPinch, pointerRotation] as [UIGestureRecognizer] {
            recognizer.allowedTouchTypes = pointerOnly
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        self.pointerPinch = pointerPinch
        self.pointerRotation = pointerRotation

        // Three fingers or more: a gesture for the Mac, never a click, a right click or a scroll
        // (StrokeObserver, TrackpadGestures). It only watches: it takes no touch from the
        // recognizers above and delays none. Two fingers that pinch, and any two on a zoomed picture,
        // are the picture's (StreamZoom.Stroke, from the same touches): no recognizer of their own, so
        // nothing of theirs can begin, end or scroll the Mac behind the rule's back. Under Pinch's Zoom on
        // ‹Mac› the same rule makes them the Mac's own pinch, and its turn with Rotate on ‹Mac› (`zoomTouch`).
        scrollPan = pan
        strokes.holding = { [weak self] in self?.hold.isDragging ?? false }
        strokes.onSilenced = { [weak self] in self?.strokeSilenced() }
        strokes.onGesture = { [weak self] gesture, fingers in
            guard let self, !self.palm, self.allowsRemoteInput, self.strokeInputGeneration == self.inputGeneration else { return }
            // An iPad: three fingers edit, four are the Mac's (FingerMap).
            if self.onIPad {
                switch self.fingerMap.action(for: gesture, fingers: fingers, at: ProcessInfo.processInfo.systemUptime) {
                case .keys(let s)?: if StreamClient.gesturesOn { self.sendChord(s.usage, modifiers: s.modifiers) }
                case .mac(let g)?: _ = self.sendGesture(g, fingers)
                case nil: break
                }
                return
            }
            _ = self.sendGesture(gesture, fingers)
        }
        strokes.onTouch = { [weak self] touch in self?.zoomTouch(touch) }
        addGestureRecognizer(strokes)

        // iPadOS shows no input source switch while the hardware keyboard's hold draws nothing: the
        // composition label says it instead, for a moment.
        NotificationCenter.default.addObserver(self, selector: #selector(inputModeChanged),
                                               name: UITextInputMode.currentInputModeDidChangeNotification, object: nil)

        // Scribble writes into any editable text input, which this view is since #138, so without this
        // the Pencil's strokes over the picture, which are the Mac's clicks and drags, could become
        // handwriting typed on the Mac. It never starts here (`scribbleInteraction(_:shouldBeginAt:)`).
        addInteraction(UIScribbleInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Not an element for VoiceOver, as it was not before it became a text input (#138): to an assistive
    /// technology a text input reads as an unlabeled text field ("is editing") over the whole picture,
    /// the stream screen's first element (the simulator's accessibility tree, 2026-10-20). What an input
    /// method composes shows in a label of its own, an element while it shows.
    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    /// A composition on show keeps to the top middle of the picture when this view changes size.
    override func layoutSubviews() {
        super.layoutSubviews()
        if composition.isComposing { layoutCompositionLabel() }
    }

    // MARK: - Coordinates

    /// Where the layer actually draws the video inside this view (PictureFit: one for one where the picture is this
    /// pane's own pixels less a hairline, as the stream view's frame is then).
    /// A filling picture is larger than this view and partly off it (`fillPan`): the part on it is the view's.
    private var videoRect: CGRect { HEVCDisplayView.videoRect(in: bounds, videoSize: videoSize, screenScale: screenScale, pan: fillPan?()) }

    /// This view's screen's pixels a point.
    private var screenScale: CGFloat? { window?.screen.scale ?? traitCollection.displayScale }

    /// A point in this view as a fraction of the video frame. Points in the letterbox are clamped to
    /// the video's edge when `clamped` (moves and drags should keep working past the edge) and
    /// rejected otherwise (a tap on the black bars is not a click on the Mac).
    private func normalized(_ point: CGPoint, clamped: Bool) -> (x: Double, y: Double)? {
        let rect = videoRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let u = zoom.unzoomedPoint(point, in: bounds.size)
        let x = (u.x - rect.minX) / rect.width
        let y = (u.y - rect.minY) / rect.height
        if x < 0 || x > 1 || y < 0 || y > 1 {
            guard clamped else { return nil }
            return (Double(min(max(x, 0), 1)), Double(min(max(y, 0), 1)))
        }
        return (Double(x), Double(y))
    }

    /// Sends `action` at `point` and returns the frame fraction it went out at, or nil when the point
    /// was rejected (the letterbox, or no video yet) and nothing was sent.
    @discardableResult
    private func sendPointer(_ action: PointerAction, at point: CGPoint, clamped: Bool,
                             using sender: ((InputEvent) -> Void)? = nil) -> CGPoint? {
        guard let p = normalized(point, clamped: clamped) else { return nil }
        (sender ?? capturedSender())(.pointer(action, x: p.x, y: p.y))
        return CGPoint(x: p.x, y: p.y)
    }

    // MARK: - Finger gestures

    /// Single tap: put the pointer there first, then click. The move matters — the Mac's cursor is
    /// wherever the last event left it, and hover state (menus, tooltips) follows it.
    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        #if DEBUG
        recordPencilBoundary("finger-tap")
        #endif
        guard !strokes.silent, !palm else { return }
        let send = sender(for: gesture)
        recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
        let point = gesture.location(in: self)
        guard onIPad else { tap(at: point, using: send); return }
        guard normalized(point, clamped: false) != nil else { return }
        let aim = TapSnap.aim(landing: tapLanding, lift: point)
        tap(at: tapSnap.place(aim, at: ProcessInfo.processInfo.systemUptime), using: send)
    }

    /// Two fingers tapped twice (an iPad): the trackpad's smart zoom where they are (SmartZoom). A Mac that takes
    /// the pinch gets one; any other ⌘= or ⌘-.
    @objc private func handleThreeFingerDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, allowsRemoteInput, !palm, let s = FingerMap.tap(count: 2) else { return }
        sendChord(s.usage, modifiers: s.modifiers)
    }

    @objc private func handleTwoFingerDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard !strokes.silent, !palm, allowsRemoteInput else { return }
        let send = sender(for: gesture)
        recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
        guard !macPinch.isOpen, let p = normalized(gesture.location(in: self), clamped: false) else { return }
        momentum.stop()
        setOwnPointer(nil, .none)
        guard macTakesPinch() else {
            sendChord(smartZoom.key(), modifiers: SystemShortcuts.command)
            return
        }
        send(.magnify(.began, x: p.x, y: p.y, amount: 0))
        for amount in smartZoom.toggle() { send(.magnify(.changed, x: p.x, y: p.y, amount: amount)) }
        send(.magnify(.ended, x: p.x, y: p.y, amount: 0))
    }

    /// A shortcut a touch makes (SmartZoom, PadPinch): its key down and up at once with its modifiers, so no key
    /// is ever left held on the Mac.
    private func sendChord(_ usage: UInt16, modifiers: UInt64) {
        let send = capturedSender()
        setOwnPointer(nil, .none)
        forgetTyped()
        send(.key(hidUsage: usage, down: true, modifiers: modifiers))
        send(.key(hidUsage: usage, down: false, modifiers: modifiers))
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        #if DEBUG
        recordPencilBoundary("two-finger-tap")
        #endif
        guard !strokes.silent, !palm else { return }
        let send = sender(for: gesture)
        recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
        let point = gesture.location(in: self)
        setOwnPointer(nil, .none)
        guard sendPointer(.move, at: point, clamped: false, using: send) != nil else { return }
        forgetTyped()
        sendPointer(.rightDown, at: point, clamped: false, using: send)
        sendPointer(.rightUp, at: point, clamped: false, using: send)
    }

    /// A finger's tap at `point`, in this view: the pointer goes there, then clicks.
    private func tap(at point: CGPoint, using sender: ((InputEvent) -> Void)? = nil) {
        let send = sender ?? capturedSender()
        setOwnPointer(nil, .none)
        guard sendPointer(.move, at: point, clamped: false, using: send) != nil else { return }
        forgetTyped()
        sendPointer(.leftDown, at: point, clamped: false, using: send)
        sendPointer(.leftUp, at: point, clamped: false, using: send)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard !strokes.silent, !palm, allowsRemoteInput else { return }
            let send = sender(for: gesture)
            momentum.stop()
            if scrollGestureOpen {
                scrollGestureOpen = false
                let at = normalized(point, clamped: true) ?? (x: 0.5, y: 0.5)
                (scrollSender ?? send)(.scrollGesture(.ended, x: at.x, y: at.y))
                scrollSender = nil
            }
            setOwnPointer(nil, .none)
            guard let at = sendPointer(.move, at: point, clamped: false, using: send) else { return }
            forgetTyped()
            fingerDragInput = (send, at)
            sendHeld(hold.began(at: point, drags: StreamClient.holdThenDragOn))
            showGrabRing(at: point)
        case .changed:
            sendHeld(hold.moved(to: point))
            showGrabRing(at: point)
        case .ended, .cancelled, .failed:
            recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
            sendHeld(gesture.state == .ended ? hold.ended(at: point) : hold.cancelled())
            showGrabRing(at: point)
        default: break
        }
    }

    /// The ring under a held finger (an iPad), at `point`, while the hold says it shows; hidden otherwise.
    private func showGrabRing(at point: CGPoint) {
        guard onIPad else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grabRing.position = point
        grabRing.isHidden = !hold.ringShown
        CATransaction.commit()
    }

    private func sendHeld(_ held: [TouchHold.Send]) {
        guard let input = fingerDragInput else { return }
        defer { if !hold.isHeld { fingerDragInput = nil } }
        for step in held {
            switch step {
            case .leftDown(let p):
                sendPointer(.leftDown, at: p, clamped: true, using: input.send)
            case .move(let p):
                if let at = sendPointer(.move, at: p, clamped: true, using: input.send) { fingerDragInput?.at = at }
            case .leftUp(let p):
                let at = normalized(p, clamped: true) ?? (x: Double(input.at.x), y: Double(input.at.y))
                input.send(.pointer(.leftUp, x: at.x, y: at.y))
            case .rightClick(let p):
                sendPointer(.rightDown, at: p, clamped: false, using: input.send)
                sendPointer(.rightUp, at: p, clamped: false, using: input.send)
            }
        }
    }

    /// Finger pan: scrolling, not dragging, shaped like a Mac trackpad gesture so the Mac
    /// rubber-bands at the edges and coasts after a flick:
    /// `.began` → one `.scroll` per callback → `.ended`, then maybe momentum (`startMomentum`).
    /// Deltas are fractions of the video rect, natural sign (finger down = content down =
    /// positive dy), turned around while this device's Reverse Scrolling is on (`ScrollDirection`).
    ///
    /// Only a stroke that is the Mac's when the pan begins scrolls it: two fingers that pinch, and any
    /// two on a zoomed picture, are the picture's (StreamZoom.Stroke), and their pan sends nothing,
    /// to its end, even after one of them lifts.
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let send = sender(for: gesture)
        if hold.isHeld { return }
        if titleDrag { continueTitleDrag(gesture, send); return }
        guard !strokes.silent else { return }
        // The Pencil landed during this scroll, or the scroll is a palm's: it ends here, with no
        // coast, as a stroke that goes silent ends one.
        if palm { strokeSilenced(); return }
        if gesture.state == .began {
            edgeSwipe = nil
            if swipedInFromEdge(gesture) { return }
            if beganTitleDrag(gesture, send) { return }
            zoomStroke.panBegan()
            sendMacSteps()
            fingerScroll = zoomStroke.scrollsMac
        } else if edgeSwipe != nil {
            if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
                edgeSwipe = nil
                recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
            }
            return
        } else if gesture.state == .ended, !fingerScroll, !scrollGestureOpen, EdgeRecognizers.releasedAtLift(in: window) {
            // UIKit let the pan go only at the lift (full screen's swipe in held it there,
            // EdgeRecognizers.releasedAtLift) and ended it without a begin: it begins here, so its end carries the
            // travel (`scrollChanged`).
            zoomStroke.panBegan()
            sendMacSteps()
            fingerScroll = zoomStroke.scrollsMac
            if fingerScroll {
                scroll(.began, at: gesture.location(in: self), translation: .zero, velocity: .zero, from: .finger, using: send)
                carryHeldTravel(gesture)
            }
        }
        guard fingerScroll else { return }
        if gesture.state == .ended || gesture.state == .cancelled { fingerScroll = false }
        scroll(gesture, .finger)
        if gesture.state == .began { carryHeldTravel(gesture) }
    }

    /// One finger swiping in from the top or the right edge while the Mac's own screen fills an iPad (MacEdgeSwipe):
    /// the pointer to the top of the Mac's screen, or a click on its clock. True when it was one: the pan then sends
    /// nothing more, to its end.
    private func swipedInFromEdge(_ gesture: UIPanGestureRecognizer) -> Bool {
        guard onIPad, gesture.numberOfTouches == 1, fillPan?() != nil, zoom.scale <= 1 else { return false }
        // Where the finger landed: the swipe in's held landing when it held the stroke (the menu's band at the top,
        // `carryHeldTravel`), else where the pan's translation counts from.
        let location = gesture.location(in: self), t = gesture.translation(in: self)
        let held = window.flatMap { w in EdgeRecognizers.heldLanding(in: w).map { convert($0, from: w) } }
        let start = held ?? CGPoint(x: location.x - t.x, y: location.y - t.y)
        let travel = CGVector(dx: location.x - start.x, dy: location.y - start.y)
        guard let swipe = MacEdgeSwipe.judge(start: start, travel: travel, in: bounds.size, controlCenter: macTakesGlobe()),
              let at = normalized(start, clamped: true) else { return false }
        edgeSwipe = swipe
        let send = sender(for: gesture)
        momentum.stop()
        setOwnPointer(nil, .none)
        switch swipe {
        case .menuBar:
            send(.pointer(.move, x: at.x, y: 0))
        case .controlCenter:
            send(.globe(hidUsage: 0x06))        // 🌐C
        case .notificationCenter:
            guard let clock = MacEdgeSwipe.clock(videoSize: videoSize) else { return true }
            forgetTyped()
            send(.pointer(.move, x: clock.x, y: clock.y))
            send(.pointer(.leftDown, x: clock.x, y: clock.y))
            send(.pointer(.leftUp, x: clock.x, y: clock.y))
        }
        return true
    }

    /// One finger that lands on a window's title bar and moves drags that window at once (row 38): the left button goes down
    /// where the finger landed and follows it, and comes up where it lifts. True when it was one. A tap never gets here, and a
    /// Mac that sends no window frames never does (`titleBarHit`): its windows move by a long press (TouchHold).
    private func beganTitleDrag(_ gesture: UIPanGestureRecognizer, _ send: @escaping (InputEvent) -> Void) -> Bool {
        guard gesture.numberOfTouches == 1, zoom.scale <= 1 else { return false }
        let location = gesture.location(in: self), t = gesture.translation(in: self)
        let landing = CGPoint(x: location.x - t.x, y: location.y - t.y)
        guard let at = normalized(landing, clamped: false), titleBarHit(at.x, at.y) else { return false }
        titleDrag = true
        momentum.stop()
        setOwnPointer(nil, .none)
        sendPointer(.move, at: landing, clamped: true, using: send)
        sendPointer(.leftDown, at: landing, clamped: true, using: send)
        sendPointer(.move, at: location, clamped: true, using: send)
        return true
    }

    private func continueTitleDrag(_ gesture: UIPanGestureRecognizer, _ send: @escaping (InputEvent) -> Void) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .changed:
            sendPointer(.move, at: location, clamped: true, using: send)
        case .ended, .cancelled, .failed:
            titleDrag = false
            recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
            sendPointer(.leftUp, at: location, clamped: true, using: send)
        default: break
        }
    }

    /// A finger's pan full screen's swipe in held while it judged a stroke at the left edge, the controls hidden
    /// (EdgeRecognizers.heldLanding): UIKit begins it only as the swipe in lets the stroke go and counts its
    /// translation from there, where on its own it counts from 10 pt past the landing
    /// (EdgeRecognizers.panHysteresis). The next delta carries the difference, so the Mac scrolls what the same
    /// stroke scrolls anywhere else. A pan that began on its own, as the swipe in let go, needs nothing: its
    /// translation's origin is already there.
    private func carryHeldTravel(_ gesture: UIPanGestureRecognizer) {
        guard gesture.numberOfTouches <= 1, let window, let held = EdgeRecognizers.heldLanding(in: window) else { return }
        let landing = convert(held, from: window)
        let location = gesture.location(in: self)
        let t = gesture.translation(in: self)
        let d = CGPoint(x: location.x - landing.x, y: location.y - landing.y)
        let length = hypot(d.x, d.y)
        let h = EdgeRecognizers.panHysteresis
        guard length > h else { return }
        let own = CGPoint(x: landing.x + d.x / length * h, y: landing.y + d.y / length * h)
        let now = CGPoint(x: location.x - t.x, y: location.y - t.y)
        lastPanTranslation = CGPoint(x: own.x - now.x, y: own.y - now.y)
    }

    /// Every direct touch on the picture, from the stroke observer: who the stroke belongs to, and while
    /// it is the picture's, its pinch, in this view's points (StreamZoom.Stroke). Before there is a
    /// picture the stroke is judged as ever but nothing zooms. Under Pinch's Zoom on ‹Mac›, for a Mac that
    /// takes it (PinchRouting, read as the stroke's first finger lands), a pinch is the Mac's instead, by
    /// the same rule: its steps go out as the Mac's pinch and turn (`sendMacSteps`), and nothing zooms.
    private func zoomTouch(_ touch: StrokeObserver.Touch) {
        switch touch {
        case .down(let id, _): heldFingers.insert(id)
        case .up(let id), .cancelled(let id): heldFingers.remove(id)
        case .moved: break
        }
        reportHeld()
        var z = zoom
        var changed = false
        switch touch {
        case .down(let id, let point):
            if zoomStroke.fingers == 0 {
                strokeInputGeneration = inputGeneration
                strokeSender = capturedSender()
            }
            zoomStroke.down(id, at: point, zoom: z, target: fingerTarget())
        case .moved(let moves):
            if palm {
                if zoomStroke.owner != .gesture { strokeSilenced() }
                return
            }
            if videoRect.isEmpty {
                var scratch = z
                zoomStroke.moved(moves, zoom: &scratch, in: bounds.size)
            } else {
                changed = zoomStroke.moved(moves, zoom: &z, in: bounds.size)
            }
        case .up(let id), .cancelled(let id):
            changed = zoomStroke.up(id, zoom: &z)
        }
        if changed { zoom = z }
        sendMacSteps()
        if zoomStroke.fingers == 0 { strokeSender = nil }
    }

    /// What a stroke's pinch is for, as its first finger lands: the picture's zoom, or under Zoom on ‹Mac› for a
    /// Mac that takes it, the Mac's own pinch, and its turn with Rotate on ‹Mac› (PinchRouting).
    private func fingerTarget() -> StreamZoom.Stroke.Target {
        // An iPad: a pinch is always the Mac's (PadPinch); it turns only as the app's magnify with Rotate on ‹Mac›.
        if onIPad {
            let route = PadPinch.route(magnifierOn: magnifierOn(), macTakesPinch: macTakesPinch())
            return .mac(turns: route == .appMagnify && PinchRouting.rotateStored)
        }
        let zoomOnMac = PinchRouting.zoomOnMacStored(onIPad: onIPad), takes = macTakesPinch()
        guard PinchRouting.owner(.fingers, zoomOnMac: zoomOnMac, macTakesPinch: takes) == .mac else { return .picture }
        return .mac(turns: PinchRouting.turns(.fingers, zoomOnMac: zoomOnMac, rotate: PinchRouting.rotateStored, macTakesPinch: takes))
    }

    /// The Mac's pinch and turn from the stroke's last step (StreamZoom.Stroke.macSteps), at the stroke's place:
    /// the point where the fingers landed, as a frame fraction fixed as the first gesture opens. Before there is
    /// a picture nothing goes, and an end goes only for a gesture whose began did.
    private func sendMacSteps() {
        for step in zoomStroke.macSteps {
            switch step {
            case .magnify(let phase, let amount): sendMac(.magnify, phase, amount, from: .stroke)
            case .rotate(let phase, let degrees): sendMac(.rotate, phase, degrees, from: .stroke)
            }
        }
    }

    /// One event of the Mac's pinch or turn, from a stroke of fingers or a connected trackpad, through
    /// `macPinch` (MacPinchSent.event): a began only with a place on the picture (the stroke's, or the pointer's
    /// `point`), a change or an end only while its began is out, every event of one gesture at its began's place.
    /// The first to begin stops a coasting flick and hands this device the pointer, as a scroll does.
    private func sendMac(_ kind: MacPinchSent.Kind, _ phase: StreamZoom.Stroke.MacStep.Phase, _ value: Double,
                         from source: MacPinchSent.Source, at point: CGPoint? = nil) {
        // An iPad with the magnifier on, or a Mac that takes no pinch: zoom keys instead (PadPinch).
        if onIPad {
            let route = PadPinch.route(magnifierOn: magnifierOn(), macTakesPinch: macTakesPinch())
            if route != .appMagnify {
                if kind == .magnify { pinchKeysStep(phase, value, route: route, from: source) }
                return
            }
        }
        // Only to a Mac that takes the pinch (the window list's `pinch`): one that stopped taking it (another
        // session) is sent nothing more of what was open.
        guard macTakesPinch() else { macPinch.forget(); return }
        if phase == .began {
            guard allowsRemoteInput else { return }
            if source == .stroke {
                guard !palm, strokeInputGeneration == inputGeneration else { return }
            } else if macPinch.place(.pointer) == nil {
                pointerPinchSender = capturedSender()
            }
        }
        let wasOpen = macPinch.isOpen
        guard let event = macPinch.event(kind, phase, value, from: source, at: { [self] in
            (point ?? zoomStroke.macAt).flatMap { normalized($0, clamped: true) }
        }) else { return }
        if phase == .began, !wasOpen { momentum.stop(); setOwnPointer(nil, .none) }
        (source == .stroke ? strokeSender : pointerPinchSender)?(event)
        if source == .pointer, macPinch.place(.pointer) == nil { pointerPinchSender = nil }
    }

    /// A pinch as zoom keys (PadPinch, PinchKeys): from its began, one key a step, the Mac's zoom with the magnifier on,
    /// the app's otherwise. A began only from a stroke that may send; nothing for a change or an end of none.
    private func pinchKeysStep(_ phase: StreamZoom.Stroke.MacStep.Phase, _ amount: Double, route: PadPinch,
                               from source: MacPinchSent.Source) {
        switch phase {
        case .began:
            guard allowsRemoteInput, source != .stroke || (!palm && strokeInputGeneration == inputGeneration) else { return }
            momentum.stop()
            pinchKeys.began()
            pinchKeysOpen = true
        case .changed:
            guard pinchKeysOpen else { return }
            for direction in pinchKeys.changed(amount) {
                if let key = PadPinch.key(route, zoomIn: direction > 0) { sendChord(key.usage, modifiers: key.modifiers) }
            }
        case .ended:
            pinchKeysOpen = false
        }
    }

    /// The iPad's trackpad (two fingers) or a Magic Mouse over the picture: the finger pan's path, at
    /// the pointer, with its lift's coast. iPadOS hands a pan no momentum of its own (a scroll view
    /// decelerates by itself; in the simulator, scroll events marked as momentum after a scroll's end
    /// never reached a pan), so the coast is Sill's alone, as a finger's.
    @objc private func handleTrackpadScroll(_ gesture: UIPanGestureRecognizer) {
        if pointerLocked, gesture.state == .began { uikitScrollsLocked() }
        scroll(gesture, .trackpad)
    }

    /// A mouse's wheel over the picture: plain deltas at the pointer, no gesture around them and no
    /// coast, which the Mac posts as a wheel's.
    @objc private func handleWheel(_ gesture: UIPanGestureRecognizer) {
        if pointerLocked, gesture.state == .began { uikitScrollsLocked() }
        scroll(gesture, .wheel)
    }

    /// UIKit hands this scene its trackpad's or wheel's scroll events while the pointer is locked: they are the
    /// locked scroll from now on (LockedScrollPath), and a GCMouse gesture still open ends here, with no coast.
    private func uikitScrollsLocked() {
        guard let proxy = keyboardProxy else { return }
        proxy.lockedScrollPath.uikitScrolled()
        if lockedOpen {
            lockedOpen = false
            scroll(.cancelled, at: .zero, translation: lockedTotal, velocity: .zero, from: .lockedMouse)
        }
        if proxy.lockedScrollPath.used(.uikit) {
            Self.scrollLog.notice("\(LockedScrollPath.line(.uikit, speed: PointerLockPolicy.ScrollSpeed.stored), privacy: .public)")
        }
    }

    /// GCMouse's scroll while the pointer is locked (LockedMouse, LockedScroll), when UIKit hands none
    /// (LockedScrollPath): the same path as the trackpad's, at the Mac's pointer, with the coast after its end. A
    /// gesture begins only while no other scroll is open, and its change and end go only for one that began.
    func lockedMouseScrolled(_ step: LockedScroll.Step) {
        switch step {
        case .began(let total):
            guard let proxy = keyboardProxy, proxy.lockedScrollPath.takesGCMouse, allowsRemoteInput, !scrollGestureOpen else { return }
            if proxy.lockedScrollPath.used(.gcmouse) {
                Self.scrollLog.notice("\(LockedScrollPath.line(.gcmouse, speed: PointerLockPolicy.ScrollSpeed.stored), privacy: .public)")
            }
            lockedOpen = true
            lockedTotal = total
            scroll(.began, at: .zero, translation: total, velocity: .zero, from: .lockedMouse)
        case .changed(let total):
            guard lockedOpen else { return }
            lockedTotal = total
            scroll(.changed, at: .zero, translation: total, velocity: .zero, from: .lockedMouse)
        case .ended(let velocity):
            guard lockedOpen else { return }
            lockedOpen = false
            scroll(.ended, at: .zero, translation: lockedTotal, velocity: velocity, from: .lockedMouse)
        }
    }

    /// Where a scroll from `source` goes, as a frame fraction (PointerLockPolicy.scrollPlace): a finger's under the
    /// finger; a trackpad's, a wheel's and GCMouse's at the Mac's pointer while the pointer is locked.
    private func scrollPlace(_ location: CGPoint, from source: ScrollSource) -> (x: Double, y: Double)? {
        let under = normalized(location, clamped: true).map { CGPoint(x: $0.x, y: $0.y) }
        let pointer = pointerLocked ? keyboardProxy?.lockedPlace?() : nil
        guard let p = PointerLockPolicy.scrollPlace(under: under, pointer: pointer, locked: pointerLocked,
                                                    finger: source == .finger) else { return nil }
        return (Double(p.x), Double(p.y))
    }

    /// Where a scroll on the picture comes from: a finger, the iPad's trackpad, or a wheel.
    enum ScrollSource: String {
        /// `lockedMouse`: GCMouse's scroll while the pointer is locked and UIKit hands none (LockedScroll), already
        /// accelerated and scaled by Scroll Speed.
        case finger, trackpad, wheel, lockedMouse
        /// A gesture with phases around its deltas (the Mac rubber-bands and springs back), and a
        /// lift that coasts: a finger and a trackpad. A wheel's deltas are plain.
        var phased: Bool { self != .wheel }
        /// The same source for Reverse Scrolling's rule, which turns only a finger's around: a
        /// trackpad's and a wheel's scroll events come already turned the way iPadOS's own Natural
        /// Scrolling says.
        var direction: ScrollDirection.Source {
            switch self {
            case .finger: return .finger
            case .trackpad, .lockedMouse: return .trackpad
            case .wheel: return .wheel
            }
        }
    }

    private func scroll(_ gesture: UIPanGestureRecognizer, _ source: ScrollSource) {
        // A new indirect gesture can arrive after UIKit skipped the old gesture's end on app switch.
        let send = sender(for: gesture, startsNewGesture: source != .finger && gesture.state == .began)
        defer {
            if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
                recognizerInputs.removeValue(forKey: ObjectIdentifier(gesture))
            }
        }
        let velocity = gesture.state == .ended ? gesture.velocity(in: self) : .zero
        guard source != .finger else {
            scroll(gesture.state, at: gesture.location(in: self), translation: gesture.translation(in: self),
                   velocity: velocity, from: source, using: send)
            return
        }
        // The iPad's trackpad or a wheel: no finger moves, and the pan's location runs on with its
        // translation while the pointer stays put, so the whole scroll goes where the pointer was as it
        // began; each reading is taken and the translation zeroed, so it is what moved since the last
        // one however UIKit counts (PointerScroll, #130).
        let reading = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        if gesture.state == .began {
            pointerScroll.began(at: gesture.location(in: self), reading: reading)
        } else {
            pointerScroll.moved(reading)
        }
        #if DEBUG
        if gesture.state == .ended || gesture.state == .cancelled {
            // One line a scroll (a trackpad's gesture, a wheel's notches): how far, where, and how far UIKit's
            // own location for the pan had run from there, for a device to show what the simulator did.
            let own = gesture.location(in: self), at = pointerScroll.at, total = pointerScroll.total
            print(String(format: "scroll: %@ %@ by %.1f,%.1f pt at %.1f,%.1f; the pan's own location ended %.1f,%.1f pt from it",
                         source.rawValue, gesture.state == .ended ? "ended" : "cancelled", total.x, total.y,
                         at.x, at.y, own.x - at.x, own.y - at.y))
        }
        #endif
        scroll(gesture.state, at: pointerScroll.at, translation: pointerScroll.total, velocity: velocity, from: source, using: send)
    }

    /// Every scroll on the picture, finger, trackpad or wheel: `state`, where it is (the finger, or the
    /// pointer), its translation since it began and, at its end, its velocity (points per second).
    func scroll(_ state: UIGestureRecognizer.State, at location: CGPoint, translation: CGPoint,
                velocity: CGPoint, from source: ScrollSource, using sender: ((InputEvent) -> Void)? = nil) {
        let send = state == .began ? (sender ?? capturedSender()) : (scrollSender ?? sender ?? capturedSender())
        switch state {
        case .began:
            setOwnPointer(nil, .none)
            lastPanTranslation = .zero
            scrollChanged = false
            // A new pan while the last flick is still coasting ends the coast first, so the Mac
            // sees momentumEnded before this gesture's began. (touchesBegan has usually done it.)
            momentum.stop()
            scrollSender = send
            // A trackpad's and a wheel's UIKit scroll take Scroll Speed's factor (build 116); GCMouse's has it already.
            let speed = source == .trackpad || source == .wheel ? PointerLockPolicy.ScrollSpeed.factor(speed: PointerLockPolicy.ScrollSpeed.stored) : 1
            scrollFactor = ScrollDirection.factor(source.direction, reversed: StreamClient.reverseScrollOn) * speed
            guard let p = scrollPlace(location, from: source) else { return }
            if source.phased {
                send(.scrollGesture(.began, x: p.x, y: p.y))
                scrollGestureOpen = true
            }
            // A trackpad's or a wheel's first scroll event begins the pan with its delta already in the
            // translation, and a wheel's single notch has no change after it (measured in the iOS 27
            // simulator: began at 3 pt, ended 0.2 s later at 3 pt): sent here. A finger's pan begins
            // once it has moved, and its first change carries that, as always.
            if source != .finger { scrolled(to: translation, at: location, from: source, using: send) }
        case .changed:
            scrollChanged = true
            scrolled(to: translation, at: location, from: source, using: send)
        case .ended, .cancelled:
            // What a trackpad's or a wheel's last event moved, if its change never came; and a finger's whole
            // travel when its pan began only at the lift (`scrollChanged`).
            if source != .finger, state == .ended { scrolled(to: translation, at: location, from: source, using: send) }
            if source == .finger, state == .ended, !scrollChanged, scrollGestureOpen, EdgeRecognizers.releasedAtLift(in: window) {
                scrolled(to: translation, at: location, from: source, using: send)
            }
            lastPanTranslation = .zero
            // A wheel never opened a gesture: nothing to close, and no coast.
            guard scrollGestureOpen else { return }
            scrollGestureOpen = false
            let p = scrollPlace(location, from: source) ?? (x: 0.5, y: 0.5)
            send(.scrollGesture(.ended, x: p.x, y: p.y))
            // Only a real lift coasts. A cancel means the system took the touch (an alert, a
            // system gesture), and flinging the Mac's content then would be a surprise.
            if state == .ended { startMomentum(velocity: velocity, at: p, using: send) }
            scrollSender = nil
        default:
            lastPanTranslation = .zero
        }
    }

    /// The scroll from the last translation sent to `translation`, as fractions of the picture, at
    /// `location`: nothing when it has not moved, or before there is a picture.
    private func scrolled(to translation: CGPoint, at location: CGPoint, from source: ScrollSource, using send: (InputEvent) -> Void) {
        let rect = videoRect
        guard rect.width > 0, rect.height > 0 else { return }
        let rawDelta = CGPoint(x: translation.x - lastPanTranslation.x, y: translation.y - lastPanTranslation.y)
        let scaled = zoom.unzoomedDelta(rawDelta)
        let dx = scaled.x / rect.width
        let dy = scaled.y / rect.height
        lastPanTranslation = translation
        guard dx != 0 || dy != 0, let p = scrollPlace(location, from: source) else { return }
        send(.scroll(x: p.x, y: p.y, dx: Double(dx) * scrollFactor, dy: Double(dy) * scrollFactor))
    }

    // MARK: A connected trackpad's pinch and turn

    /// A trackpad connected to an iPad pinching over the picture: under Zoom on ‹Mac›, for a Mac that takes it
    /// (`gestureRecognizerShouldBegin`), the Mac's own pinch where iPadOS's pointer is as it begins, each event
    /// the scale's change since the last. Its end, or a cancel, ends it.
    @objc private func handlePointerPinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pointerPinchLast = gesture.scale
            sendMac(.magnify, .began, 0, from: .pointer, at: gesture.location(in: self))
        case .changed:
            let scale = gesture.scale
            guard scale > 0, pointerPinchLast > 0, scale.isFinite else { return }
            let amount = Double(scale / pointerPinchLast - 1)
            pointerPinchLast = scale
            guard amount != 0 else { return }
            sendMac(.magnify, .changed, amount, from: .pointer)
        default:
            sendMac(.magnify, .ended, 0, from: .pointer)
        }
    }

    /// The same trackpad turning, with Rotate on ‹Mac› as well: the Mac's turn, counterclockwise positive as the
    /// Mac shows it (UIKit's rotation grows clockwise on screen).
    @objc private func handlePointerRotation(_ gesture: UIRotationGestureRecognizer) {
        switch gesture.state {
        case .began:
            pointerRotationLast = gesture.rotation
            sendMac(.rotate, .began, 0, from: .pointer, at: gesture.location(in: self))
        case .changed:
            let rotation = gesture.rotation
            guard rotation.isFinite else { return }
            let turn = rotation - pointerRotationLast
            pointerRotationLast = rotation
            guard turn != 0 else { return }
            sendMac(.rotate, .changed, StreamZoom.Stroke.macDegrees(turn), from: .pointer)
        default:
            sendMac(.rotate, .ended, 0, from: .pointer)
        }
    }

    // MARK: Which recognizer may scroll

    /// One scroll at a time: none of the finger pan, the trackpad's and the wheel's begins while
    /// another's gesture is open, so the Mac never gets two gestures' phases interleaved. Nothing else
    /// changes for the finger pan: no other scroll was ever open before these.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === scrollPan || gestureRecognizer === trackpadScroll || gestureRecognizer === wheelScroll {
            // UIKit's scroll while locked: it wins over GCMouse's from now on, even when a GCMouse gesture is open.
            if pointerLocked, gestureRecognizer !== scrollPan { uikitScrollsLocked() }
            return allowsRemoteInput && !scrollGestureOpen
        }
        // A connected trackpad's pinch and turn: the Mac's under Zoom on ‹Mac› (Rotate on ‹Mac› for the turn), for a
        // Mac that takes them, and never while a scroll is open (a trackpad's two fingers scroll or pinch, as on a
        // Mac). Under Zoom Picture they go nowhere, as before (PinchRouting).
        if gestureRecognizer === pointerPinch || gestureRecognizer === pointerRotation {
            let zoomOnMac = PinchRouting.zoomOnMacStored(onIPad: onIPad), takes = macTakesPinch()
            let mine = gestureRecognizer === pointerPinch
                ? PinchRouting.owner(.pointer, zoomOnMac: zoomOnMac, macTakesPinch: takes) == .mac
                : PinchRouting.turns(.pointer, zoomOnMac: zoomOnMac, rotate: PinchRouting.rotateStored, macTakesPinch: takes)
            return allowsRemoteInput && mine && !scrollGestureOpen
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// The pointer's scrolls take scroll events only, and a connected trackpad's pinch and turn transform events
    /// only: no touch at all (UIKit asks this for touches, not for those events).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !(gestureRecognizer === trackpadScroll || gestureRecognizer === wheelScroll
                || gestureRecognizer === pointerPinch || gestureRecognizer === pointerRotation) else { return false }
        guard allowsRemoteInput else { return false }
        // A finger along the Mac's Dock is this view's own touch (`touchesBegan`), never a tap, a hold or a scroll.
        if touch.type == .direct, dockScrub?.touch === touch || landsOnDock(touch) { return false }
        if gestureRecognizer.numberOfTouches == 0 {
            if onIPad, let tap = gestureRecognizer as? UITapGestureRecognizer,
               tap.numberOfTouchesRequired == 1, tap.numberOfTapsRequired == 1 {
                let point = touch.location(in: self)
                tapLanding = normalized(point, clamped: false) == nil ? nil : point
            }
            recognizerInputs[ObjectIdentifier(gestureRecognizer)] = capturedSender()
        }
        return true
    }

    /// The pointer's scrolls and its hover run together: the pointer rests over the picture while two
    /// fingers scroll.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let scrolls = [trackpadScroll, wheelScroll].compactMap { $0 }
        // A connected trackpad's pinch and turn run together, one hand's gesture, with the pointer's hover too.
        let transforms = [pointerPinch, pointerRotation].compactMap { $0 } as [UIGestureRecognizer]
        if transforms.contains(where: { $0 === gestureRecognizer }) {
            return transforms.contains { $0 === other } || other === hover
        }
        if transforms.contains(where: { $0 === other }) { return gestureRecognizer === hover }
        return (scrolls.contains { $0 === gestureRecognizer } && other === hover)
            || (scrolls.contains { $0 === other } && gestureRecognizer === hover)
    }

    /// A stroke just went silent (TrackpadGestures: three fingers down): a scroll it had begun (a first
    /// finger that slid before the others landed) ends here, with no coast; the Mac got deltas of less
    /// than `chordTravel`. Nothing else of the stroke goes out but its gesture, and a picture its first
    /// two fingers had pinched goes back to how the stroke found it (StreamZoom.Stroke).
    private func strokeSilenced() {
        lastPanTranslation = .zero
        fingerScroll = false
        sendHeld(hold.cancelled())
        if onIPad { grabRing.isHidden = true }
        var z = zoom
        if zoomStroke.silenced(zoom: &z) { zoom = z }
        sendMacSteps()
        guard scrollGestureOpen else { return }
        scrollGestureOpen = false
        let p = scrollPan.flatMap { normalized($0.location(in: self), clamped: true) } ?? (x: 0.5, y: 0.5)
        let send = scrollSender ?? capturedSender()
        scrollSender = nil
        send(.scrollGesture(.ended, x: p.x, y: p.y))
    }

    /// The coast after a flick, at the point the finger lifted. Steps are converted to fractions
    /// of the video rect exactly as live pan deltas are, so the coast continues at the speed the
    /// content was moving under the finger, and in its direction (`scrollFactor`).
    private func startMomentum(velocity: CGPoint, at p: (x: Double, y: Double), using send: @escaping (InputEvent) -> Void) {
        // Begin and end capture the send closure rather than self, so the end still goes out if
        // this view is torn down mid-coast.
        momentum.start(
            velocity: CGPoint(x: velocity.x * scrollFactor, y: velocity.y * scrollFactor),
            onBegin: { send(.scrollGesture(.momentumBegan, x: p.x, y: p.y)) },
            onStep: { [weak self] step in
                guard let self else { return }
                let rect = self.videoRect
                guard rect.width > 0, rect.height > 0 else { return }
                let scaled = self.zoom.unzoomedDelta(step)
                send(.scroll(x: p.x, y: p.y,
                                  dx: Double(scaled.x / rect.width), dy: Double(scaled.y / rect.height)))
            },
            onEnd: { send(.scrollGesture(.momentumEnded, x: p.x, y: p.y)) })
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if DEBUG
        recordPencilBoundary(window == nil ? "overlay-detached" : "overlay-attached")
        #endif
        if window == nil {
            commitComposition("left its window")
            suspendRemoteInput()
        }
        // A session's start, a rotation's other layout, a reconnect's new screen: the proxy takes the
        // keyboard for a hardware keyboard (on the next turn, once this view is settled in the window).
        if window != nil { keyboardProxy?.joined(self) } else { keyboardProxy?.left(self) }
        #if DEBUG
        if window != nil {
            InputScript.overlay = self
            runInputTest()
        } else if InputScript.overlay === self {
            InputScript.overlay = nil
        }
        #endif
    }

    #if DEBUG
    /// `-SillInputScript`'s `tap X,Y` (ContentView): a finger's tap at that fraction of the video
    /// frame, through the tap's own path.
    /// The frame's point is where the picture's zoom shows it, so the tap lands on it whatever the zoom
    /// (a frame point zoomed off the pane is tapped where it would be, which is outside the view).
    func scriptTap(x: Double, y: Double) {
        let rect = videoRect
        guard rect.width > 0, rect.height > 0 else { return }
        tap(at: zoom.zoomedPoint(CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height), in: bounds.size))
    }

    /// `touch X,Y`: a finger's tap at that fraction of the picture's pane on screen, through the tap's
    /// own path, whatever the zoom shows there; returns the fraction of the frame it went out at (nil:
    /// the letterbox, or no picture).
    func scriptTouch(x: Double, y: Double) -> CGPoint? {
        let point = CGPoint(x: x * bounds.width, y: y * bounds.height)
        let at = normalized(point, clamped: false)
        tap(at: point)
        return at.map { CGPoint(x: $0.x, y: $0.y) }
    }

    /// `pinch FACTOR[@X,Y]`: two fingers landing 60 pt apart about that fraction of the pane (its middle
    /// without one), their spacing times FACTOR in eight steps, then lifted, through the stroke rule's
    /// own path (who owns the stroke, the pinch's steps, the settle at the lift) as the stroke observer
    /// feeds it; no pan begins, as none would for fingers moving apart about a still midpoint. Returns
    /// the zoom after.
    func scriptPinch(factor: Double, x: Double, y: Double) -> StreamZoom {
        let c = CGPoint(x: x * bounds.width, y: y * bounds.height)
        let ids = [1_000_000, 1_000_001]   // numbers no observer hands out
        func fingers(_ spacing: Double) -> [CGPoint] {
            [CGPoint(x: c.x - spacing / 2, y: c.y), CGPoint(x: c.x + spacing / 2, y: c.y)]
        }
        let start = fingers(60)
        for (id, p) in zip(ids, start) { zoomTouch(.down(id, p)) }
        for step in 1...8 {
            zoomTouch(.moved(Dictionary(uniqueKeysWithValues: zip(ids, fingers(60 * pow(max(factor, 0.01), Double(step) / 8))))))
        }
        for id in ids { zoomTouch(.up(id)) }
        return zoom
    }

    /// `pen hover|down|move|up|away X,Y[,P[,ALT,AZ]]`: a Pencil at that fraction of the video frame,
    /// through the Pencil's own path below the touch callbacks, as a pen's or, when the stroke is the
    /// mouse's (the switch off, a Mac that takes no pen), as the mouse events those callbacks send.
    /// Says which.
    func scriptPen(_ what: String, x: Double, y: Double, pressure: Double?, altitude: Double?, azimuth: Double?) -> String {
        let now = ProcessInfo.processInfo.systemUptime
        let reading = PenStrokes.Reading(x: x, y: y, pressure: pressure ?? 0.5, altitude: altitude, azimuth: azimuth, time: now)
        switch what {
        case "hover":
            switch penStrokes.hover(isPencil: true, penMode: pen.asPen()) {
            case .ignore: return "ignored: the tip is down"
            case .pen: pencilHover((x, y), altitude: altitude ?? .pi / 2, azimuth: azimuth ?? 0); return "a pen's"
            case .mouse: send(.pointer(.move, x: x, y: y))
            }
        case "down":
            if pencilDown(reading, at: now) { return "a pen's" }
            send(.pointer(.move, x: x, y: y)); send(.pointer(.leftDown, x: x, y: y))
        case "move":
            if pencilMoved([reading]) { return "a pen's" }
            send(.pointer(.move, x: x, y: y))
        case "up":
            if pencilUp(reading, at: now, as: PenInput.up) { return "a pen's" }
            send(.pointer(.leftUp, x: x, y: y))
        case "away":
            pencilHoverEnded()
            return "the hover ended"
        default:
            return "not a pen step"
        }
        return "the mouse's"
    }

    /// `key USAGE`: a hardware key, down and up with no modifier, as `pressesBegan` and
    /// `pressesEnded` send a raw key: this device's pointer hides.
    func scriptKey(_ usage: UInt16) {
        let send = capturedSender()
        setOwnPointer(nil, .none)
        send(.key(hidUsage: usage, down: true, modifiers: 0))
        send(.key(hidUsage: usage, down: false, modifiers: 0))
    }

    /// `type TEXT`: the on-screen keyboard's typing, as it hands this view its text (`insertText`): typed
    /// text for the Mac whoever types a hardware keyboard's characters (KeyTyping is for presses only).
    func scriptType(_ text: String) {
        insertText(text)
    }

    /// `esc [MODS]`: Esc as its key command reaches this view, only while it takes Esc (it holds the
    /// keyboard and no EscapeKey is on screen in its window). False when it does not.
    func scriptEscape(_ modifiers: UIKeyModifierFlags) -> Bool {
        guard takesEscape, let command = Self.escapeCommands.first(where: { $0.modifierFlags == modifiers }) else { return false }
        escapeKeyCommand(command)
        return true
    }

    /// `drag DX,DY`, `scroll DX,DY` and `wheel DX,DY`: a finger dragged over the picture or the iPad's
    /// trackpad (a gesture of five steps to DX, DY points at the picture's middle, lifted at 600 pt/s
    /// along it, so it coasts) or a wheel (plain deltas), through the scroll path the recognizers take.
    func scriptScroll(dx: Double, dy: Double, from source: ScrollSource) {
        let send = capturedSender()
        let rect = videoRect
        guard rect.width > 0, rect.height > 0 else { return }
        let at = CGPoint(x: rect.midX, y: rect.midY)
        scroll(.began, at: at, translation: .zero, velocity: .zero, from: source, using: send)
        for step in 1...5 {
            scroll(.changed, at: at, translation: CGPoint(x: dx * Double(step) / 5, y: dy * Double(step) / 5),
                   velocity: .zero, from: source, using: send)
        }
        let length = hypot(dx, dy)
        let velocity = length > 0 ? CGPoint(x: dx / length * 600, y: dy / length * 600) : .zero
        scroll(.ended, at: at, translation: CGPoint(x: dx, y: dy), velocity: velocity, from: source, using: send)
    }

    /// `-SillInputTest 1`'s third part (InputTest), in every layout, 4.4 s after the overlay joins a
    /// window (after the portrait key row's and trackpad's): Esc and ⇧Esc through the key command's own
    /// action, each only while this view takes Esc; at 5 s a trackpad's two-finger scroll of 40 pt down
    /// with its lift's coast; at 7.2 s a wheel's 30 pt up, plain deltas.
    private func runInputTest() {
        guard InputTest.claim("overlay") else { return }
        let start = DispatchTime.now()
        func at(_ seconds: Double, _ step: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: start + seconds, execute: step)
        }
        at(4.4) { [weak self] in
            guard let self else { return }
            for flags: UIKeyModifierFlags in [[], .shift] {
                let name = flags.isEmpty ? "Esc" : "⇧Esc"
                print("input test: \(name) " + (self.scriptEscape(flags) ? "through the key command"
                    : "not taken: " + (self.isFirstResponder ? "an EscapeKey is on screen in its window" : "this view does not hold the keyboard")))
            }
        }
        at(5.0) { [weak self] in
            self?.scriptScroll(dx: 0, dy: 40, from: .trackpad)
            print("input test: a trackpad's two-finger scroll done (40 pt down in five steps, lifted at 600 pt/s: it coasts)")
        }
        at(7.2) { [weak self] in
            self?.scriptScroll(dx: 0, dy: -30, from: .wheel)
            print("input test: a wheel's scroll done (30 pt up in five steps, plain deltas, no coast)")
        }
    }
    #endif

    /// Pencil hover (and a trackpad pointer): cursor only, no buttons.
    ///
    /// Both send the same moves; they differ only in what drew this device's pointer: the Pencil's
    /// position is kept (drawn only with Q2's flip), the iPad's own pointer keeps none, as iPadOS
    /// draws it. Only a Pencil reports a height or a tilt (a trackpad or mouse pointer reads 0 for
    /// both), which is how the two are told apart here.
    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        guard allowsRemoteInput else { return }
        switch gesture.state {
        case .began, .changed:
            if gesture.state == .began { hoverIsPencil = false }
            if gesture.zOffset > 0 || gesture.altitudeAngle > 0 { hoverIsPencil = true }
            switch penStrokes.hover(isPencil: hoverIsPencil, penMode: pen.asPen()) {
            case .ignore:
                return   // stale: the Pencil's tip is on the glass (PenStrokes.hover)
            case .pen:
                // As a pen (kind 45): the hover with the Pencil's angles, so the Mac's app sees a pen
                // in range, leaning as it leans.
                pencilHover(normalized(gesture.location(in: self), clamped: true),
                            altitude: Double(gesture.altitudeAngle), azimuth: Double(gesture.azimuthAngle(in: self)))
                return
            case .mouse:
                break
            }
            guard pointerInputs.isEmpty, hoverIsPencil || !pointerLocked else { return }
            let at = sendPointer(.move, at: gesture.location(in: self), clamped: true)
            if hoverIsPencil { setOwnPointer(at, .pencil) } else { setOwnPointer(nil, .none) }
        default:
            // The tip landed, or the Pencil left: which, a moment later (`leaveCheck`).
            if hoverIsPencil { pencilHoverEnded() }
            hoverIsPencil = false
        }
    }

    // MARK: - The Pencil as a pen
    //
    // What the touch and hover callbacks below do with a Pencil in pen mode, apart from reading the
    // touch: each returns true when it took the event as a pen's (kind 45), and false when the
    // stroke is the mouse's and the callback goes on as before. DEBUG's `-SillInputScript` calls
    // them too, with readings of its own.

    /// A pen's hover at `p` (nil with no picture to place it in), with its angles, once
    /// `PenStrokes.hover` has said it is one. The arrow shows where it hovers, in the Mac cursor's
    /// shape (`.penHover`: a drawing app's brush outline), until the tip lands.
    private func pencilHover(_ p: (x: Double, y: Double)?, altitude: Double, azimuth: Double) {
        guard let p else { return }
        pen.send(PenStrokes.message(PenInput.hover, PenStrokes.Reading(x: p.x, y: p.y, pressure: nil, altitude: altitude, azimuth: azimuth,
                                                                      time: ProcessInfo.processInfo.systemUptime)))
        // The brush outline only with its switch (Brush Outline While Hovering); else nothing under the
        // hovering Pencil, as under one that is the mouse.
        setOwnPointer(CGPoint(x: p.x, y: p.y), pen.settings().showsOutline(penMode: true) ? .penHover : .pencil)
    }

    /// The hover ended: the tip landed, or the Pencil left. Which, a moment later (`leaveCheck`).
    private func pencilHoverEnded() {
        penStrokes.hoverEnded(now: ProcessInfo.processInfo.systemUptime)
        leaveCheck()
    }

    /// The Pencil's tip landed, at `time`: fingers say nothing from here (a resting palm), whichever
    /// way the stroke goes. As a pen: the down with its pressure and tilt. A down off the picture
    /// (no `reading`) cannot start a remote stroke. The receiver admits moves only after a down.
    private func pencilDown(_ reading: PenStrokes.Reading?, at time: TimeInterval) -> Bool {
        pen.touching(true, time)
        guard penStrokes.touchBegan(penMode: pen.asPen(), at: time) == .pen else { return false }
        // Smooth Pencil Lines, read as the stroke begins: its moves through the filter, never its down or up.
        penSmoothing = pen.settings().smooths(penMode: true)
            ? PenSmoothing(aspect: videoSize.width > 0 ? Double(videoSize.height / videoSize.width) : 1) : nil
        guard let reading else { return true }
        penSmoothing?.begin(reading)
        pen.send(PenStrokes.message(PenInput.down, reading))
        setOwnPointer(CGPoint(x: reading.x, y: reading.y), .pencil)
        return true
    }

    /// The tip moved: every reading since the last callback (the Pencil reports 240 a second, a
    /// callback comes once a frame), oldest first, so a stroke loses none.
    private func pencilMoved(_ readings: [PenStrokes.Reading]) -> Bool {
        guard penStrokes.stroke == .pen else { return false }
        let sent = penSmoothing == nil ? readings : readings.map { penSmoothing!.smooth($0) }
        for message in PenStrokes.moves(sent, since: penStrokes.strokeBegan) { pen.send(message) }
        if let last = readings.last { setOwnPointer(CGPoint(x: last.x, y: last.y), .pencil) }
        return true
    }

    /// The tip lifted (`PenInput.up`) or the stroke was taken away (`PenInput.cancel`), at `time`. As
    /// a pen: its end where the tip was, without pressure; with no picture to place it in, a cancel
    /// alone, which lets the button up where the Mac's pointer is.
    private func pencilUp(_ reading: PenStrokes.Reading?, at time: TimeInterval, as phase: String) -> Bool {
        pen.touching(false, time)
        let began = penStrokes.strokeBegan
        guard penStrokes.touchEnded(now: time) == .pen else { return false }
        penSmoothing = nil
        if var reading {
            reading.pressure = nil
            pen.send(PenStrokes.message(phase, reading, since: began))
            setOwnPointer(CGPoint(x: reading.x, y: reading.y), .pencil)
        } else {
            pen.send(PenInput(phase: PenInput.cancel))
        }
        leaveCheck()
        return true
    }

    /// `PenStrokes.leaveDelay` after the Pencil stopped touching or hovering: tells the Mac it left,
    /// unless it is doing either again by then (a hover ends as the tip lands and begins as it lifts).
    private func leaveCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + PenStrokes.leaveDelay + 0.01) { [weak self] in
            guard let self, self.penStrokes.leaveDue(now: ProcessInfo.processInfo.systemUptime) else { return }
            self.pen.send(PenInput(phase: PenInput.leave))
        }
    }

    /// One reading of a Pencil touch: where its tip is in the frame (nil off the picture when not
    /// `clamped`, as a tap there is no click), its force and its angles.
    private func reading(of touch: UITouch, clamped: Bool) -> PenStrokes.Reading? {
        guard let p = normalized(touch.preciseLocation(in: self), clamped: clamped) else { return nil }
        return PenStrokes.Reading(x: p.x, y: p.y,
                                  pressure: PenStrokes.pressure(force: Double(touch.force), maximum: Double(touch.maximumPossibleForce)),
                                  altitude: Double(touch.altitudeAngle), azimuth: Double(touch.azimuthAngle(in: self)),
                                  time: touch.timestamp)
    }

    // MARK: - Pencil

    // The Pencil is the left mouse button held down: touch down clicks, moving drags, lifting
    // releases. It bypasses the gesture recognizers entirely (they are direct-touch only), so the
    // events are built straight from the touches.

    /// Pencil and iPad trackpad/mouse touches are handled here as a pointer: move, then a click.
    /// Finger touches stay with the gesture recognizers above (tap, long-press, pan).
    private static func pointerTouch(in touches: Set<UITouch>) -> UITouch? {
        touches.first { $0.type == .pencil || $0.type == .indirectPointer }
    }

    private func ownedPointerTouch(in touches: Set<UITouch>) -> UITouch? {
        #if os(iOS)
        return touches.first { pencilOwner == ObjectIdentifier($0) || pointerInputs[ObjectIdentifier($0)] != nil }
        #else
        return Self.pointerTouch(in: touches)
        #endif
    }

    /// This device's own pointer after a pointer touch at `at`: the Pencil's position, from
    /// `.pencil`; none for the iPad's own trackpad or mouse, whose pointer iPadOS draws.
    private func ownPointer(_ at: CGPoint?, for touch: UITouch) {
        if touch.type == .pencil { setOwnPointer(at, .pencil) } else { setOwnPointer(nil, .none) }
    }
    /// Which button the current pointer press holds down, so the up matches the down.

    #if DEBUG
    private func recordPencilBoundary(_ label: String, touch: UITouch? = nil) {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ccr-pencil-boundaries.log")
        let line = "\(ProcessInfo.processInfo.systemUptime) \(label) \(touch.map { String(describing: ObjectIdentifier($0)) } ?? "-")\n"
        let bytes = Data(line.utf8)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: bytes)
        } else if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: bytes)
            try? handle.close()
        }
    }
    #endif

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if DEBUG
        let fingers = touches.filter { $0.type == .direct }.count
        if fingers > 0 { recordPencilBoundary("finger-began-\(fingers)") }
        #endif
        // Any new touch stops a coasting flick, the way touching a moving list does on iOS (and
        // before the Pencil clicks on content that is still sliding).
        momentum.stop()
        dockBegan(touches, with: event)
        guard let touch = Self.pointerTouch(in: touches) else {
            super.touchesBegan(touches, with: event); return
        }
        pointerBegan(touch, with: event)
    }

    // MARK: - A finger along the Mac's Dock (DockScrub)

    /// Whether a finger landing now is the Dock's: the moments it applies, on the Mac's screen in its bottom band.
    private func landsOnDock(_ touch: UITouch) -> Bool {
        guard keyboardProxy?.dockScrubs?() == true, allowsRemoteInput, !strokes.silent, !palm,
              let p = normalized(touch.location(in: self), clamped: false) else { return false }
        return DockScrub.lands(applies: true, y: p.y)
    }

    private func dockSend(_ events: [DockScrub.Event], _ send: (InputEvent) -> Void) {
        for e in events {
            switch e {
            case .move(let x, let y): send(.pointer(.move, x: x, y: y))
            case .leftDown(let x, let y): forgetTyped(); send(.pointer(.leftDown, x: x, y: y))
            case .leftUp(let x, let y): send(.pointer(.leftUp, x: x, y: y))
            case .rightDown(let x, let y): forgetTyped(); send(.pointer(.rightDown, x: x, y: y))
            case .rightUp(let x, let y): send(.pointer(.rightUp, x: x, y: y))
            }
        }
    }

    /// One finger alone landing in the band starts a stroke along the Dock: the pointer goes there at once. A second
    /// finger gives it up (no click): the touch goes on as two fingers would.
    private func dockBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let fingers = touches.filter { $0.type == .direct }
        guard !fingers.isEmpty else { return }
        if dockScrub != nil {
            dockScrub = nil
            #if DEBUG
            print("dock: another finger, given up")
            #endif
            return
        }
        let down = event?.allTouches?.filter { $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled }.count ?? fingers.count
        guard fingers.count == 1, down == 1, let touch = fingers.first, landsOnDock(touch),
              let p = normalized(touch.location(in: self), clamped: false),
              let (stroke, events) = DockScrub.begin(applies: true, x: p.x, y: p.y) else { return }
        let send = capturedSender()
        setOwnPointer(nil, .none)
        let landed = touch.location(in: self)
        dockScrub = (touch, stroke, send, touch.timestamp, onIPad && CornerSwipe.inCorner(landed, in: bounds.size) ? landed : nil)
        #if DEBUG
        print(String(format: "dock: a finger at %.3f, %.3f: the pointer there", p.x, p.y))
        #endif
        dockSend(events, send)
    }

    private func dockMoved(_ touches: Set<UITouch>) {
        guard var d = dockScrub, touches.contains(d.touch), let p = normalized(d.touch.location(in: self), clamped: true) else { return }
        // From a bottom corner, the diagonal: the Mac's screenshot, and the Dock's stroke given up (CornerSwipe).
        if let start = d.corner {
            let now = d.touch.location(in: self)
            if let shot = CornerSwipe.judge(start: start, moved: CGVector(dx: now.x - start.x, dy: now.y - start.y), in: bounds.size) {
                dockScrub = nil
                // The left corner asks a Mac that takes it for the shown display alone (H7, kind 52); the rest, and an
                // older Mac, press the shortcut as ever.
                if shot == .screenshot, requestScreenshot() { showNotice(CornerSwipe.requestedNotice); return }
                for e in SystemShortcuts.press(shot.shortcut) { d.send(.key(hidUsage: e.usage, down: e.down, modifiers: e.modifiers)) }
                showNotice(shot.notice)
                return
            }
            if hypot(now.x - start.x, now.y - start.y) >= CornerSwipe.travel { d.corner = nil }
        }
        let events = d.stroke.moved(x: p.x, y: p.y)
        dockScrub = d
        dockSend(events, d.send)
    }

    private func dockEnded(_ touches: Set<UITouch>, cancelled: Bool) {
        guard let d = dockScrub, touches.contains(d.touch) else { return }
        dockScrub = nil
        #if DEBUG
        print("dock: lifted " + (cancelled ? "(cancelled): no click" : d.stroke.givenUp ? "far above the Dock: no click" : "on the Dock: a click"))
        #endif
        if !cancelled { dockSend(d.stroke.ended(held: d.touch.timestamp - d.landedAt), d.send) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        dockMoved(touches)
        guard let touch = ownedPointerTouch(in: touches) else {
            super.touchesMoved(touches, with: event); return
        }
        pointerMoved(touch, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if DEBUG
        let fingers = touches.filter { $0.type == .direct }.count
        if fingers > 0 { recordPencilBoundary("finger-ended-\(fingers)") }
        #endif
        dockEnded(touches, cancelled: false)
        guard let touch = ownedPointerTouch(in: touches) else {
            super.touchesEnded(touches, with: event); return
        }
        pointerEnded(touch)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if DEBUG
        let fingers = touches.filter { $0.type == .direct }.count
        if fingers > 0 { recordPencilBoundary("finger-cancelled-\(fingers)") }
        #endif
        dockEnded(touches, cancelled: true)
        guard let touch = ownedPointerTouch(in: touches) else {
            super.touchesCancelled(touches, with: event); return
        }
        pointerCancelled(touch)
    }

    /// Trackpad mode (TouchMode, #178): the trackpad over the picture hands on the Apple Pencil's touches and a
    /// connected trackpad's or mouse's clicks, which land on it and not here (`TrackpadSurface.pointerTouch`). They
    /// are the pointer's here as in Direct Touch: the Pencil clicks and drags where it touches, a trackpad's click
    /// where iPadOS's pointer is (TouchMode.taker), each through the path of this view's own touches below.
    func takePointerTouch(_ phase: UITouch.Phase, _ touch: UITouch, with event: UIEvent?) {
        guard touch.type == .pencil || touch.type == .indirectPointer else { return }
        switch phase {
        case .began:
            momentum.stop()
            pointerBegan(touch, with: event)
        case .moved: pointerMoved(touch, with: event)
        case .ended: pointerEnded(touch)
        case .cancelled: pointerCancelled(touch)
        default: break
        }
    }

    private func pointerBegan(_ touch: UITouch, with event: UIEvent?) {
        guard allowsRemoteInput, pointerInputs.isEmpty, pencilOwner == nil else { return }
        // Locked, the trackpad's or mouse's click is GCMouse's (LockedMouse).
        if touch.type == .indirectPointer, pointerLocked { return }
        if touch.type == .pencil {
            #if DEBUG
            recordPencilBoundary("pencil-began", touch: touch)
            #endif
            pencilOwner = ObjectIdentifier(touch)
            reportHeld()
            if pencilDown(reading(of: touch, clamped: false), at: touch.timestamp) { return }
        }
        let point = touch.location(in: self)
        let send = capturedSender()
        guard let at = sendPointer(.move, at: point, clamped: false, using: send) else { return }
        ownPointer(at, for: touch)
        forgetTyped()
        // A trackpad's secondary click (two fingers, or right button) is a right click on the Mac.
        let secondary = touch.type == .indirectPointer && (event?.buttonMask.contains(.secondary) ?? false)
        pointerInputs[ObjectIdentifier(touch)] = (send, secondary, at)
        reportHeld()
        sendPointer(secondary ? .rightDown : .leftDown, at: point, clamped: false, using: send)
    }

    private func pointerMoved(_ touch: UITouch, with event: UIEvent?) {
        if touch.type == .pencil {
            guard pencilOwner == ObjectIdentifier(touch) else { return }
            if pencilMoved((event?.coalescedTouches(for: touch) ?? [touch]).compactMap({ reading(of: $0, clamped: true) })) { return }
        }
        // A move while the button is down is a drag on the host's side.
        guard let input = pointerInputs[ObjectIdentifier(touch)] else { return }
        if let at = sendPointer(.move, at: touch.location(in: self), clamped: true, using: input.send) {
            pointerInputs[ObjectIdentifier(touch)]?.at = at
            ownPointer(at, for: touch)
        }
    }

    private func pointerEnded(_ touch: UITouch) {
        defer { reportHeld() }
        if touch.type == .pencil {
            guard pencilOwner == ObjectIdentifier(touch) else { return }
            pencilOwner = nil
            #if DEBUG
            recordPencilBoundary("pencil-ended", touch: touch)
            #endif
            if pencilUp(reading(of: touch, clamped: true), at: touch.timestamp, as: PenInput.up) { return }
        }
        guard let input = pointerInputs.removeValue(forKey: ObjectIdentifier(touch)) else { return }
        let point = touch.location(in: self)
        let position = normalized(point, clamped: true).map { CGPoint(x: $0.x, y: $0.y) } ?? input.at
        if touch.type == .indirectPointer, position != input.at {
            input.send(.pointer(.move, x: Double(position.x), y: Double(position.y)))
        }
        input.send(.pointer(input.secondary ? .rightUp : .leftUp, x: Double(position.x), y: Double(position.y)))
        ownPointer(position, for: touch)
    }

    private func pointerCancelled(_ touch: UITouch) {
        defer { reportHeld() }
        if touch.type == .pencil {
            guard pencilOwner == ObjectIdentifier(touch) else { return }
            pencilOwner = nil
            #if DEBUG
            recordPencilBoundary("pencil-cancelled", touch: touch)
            #endif
            if pencilUp(reading(of: touch, clamped: true), at: touch.timestamp, as: PenInput.cancel) { return }
        }
        // Never leave the button stuck down.
        guard let input = pointerInputs.removeValue(forKey: ObjectIdentifier(touch)) else { return }
        let position = input.at
        input.send(.pointer(input.secondary ? .rightUp : .leftUp, x: Double(position.x), y: Double(position.y)))
        ownPointer(position, for: touch)
    }

    // MARK: - Keyboard

    override var canBecomeFirstResponder: Bool { allowsRemoteInput }

    /// None of iPadOS's three-finger editing gestures (undo and redo, copy, cut and paste, the edit
    /// bar): three fingers here are the Mac's (docs/trackpad-gestures-plan.md §6.5). This view is the
    /// one responder Sill makes first, in every layout, and holds no text of its own; the Mac's undo
    /// is ⌘Z.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    @objc var keyboardType: UIKeyboardType = .default
    @objc var autocorrectionType: UITextAutocorrectionType = .no
    @objc var autocapitalizationType: UITextAutocapitalizationType = .none
    @objc var smartQuotesType: UITextSmartQuotesType = .no
    @objc var smartDashesType: UITextSmartDashesType = .no
    @objc var spellCheckingType: UITextSpellCheckingType = .no
    @objc var inlinePredictionType: UITextInlinePredictionType = .no
    // Nor any of iPadOS's newer helpers that rewrite text already typed: what this view remembers is the
    // Mac's (TextComposition), and a rewrite of it would go out as backspaces and retyping there. Only an
    // input method or dictation revises it.
    @available(iOS 18.0, *)
    @objc var writingToolsBehavior: UIWritingToolsBehavior { get { .none } set {} }
    @available(iOS 18.0, *)
    @objc var mathExpressionCompletionType: UITextMathExpressionCompletionType { get { .no } set {} }
    @available(iOS 27.0, *)
    @objc var grammarCheckingType: UITextGrammarCheckingType { get { .no } set {} }

    /// Always true: there is text on the Mac, and the delete key has to keep working even though
    /// this view holds no text of its own.
    var hasText: Bool { true }

    // The latched-modifier rule, which decides which of the two keyboard paths a character takes:
    //
    //   • Shift alone changes what character the software keyboard produces, and it already did:
    //     `insertText` receives the shifted text. So a shift latch sends plain `.text`, exactly
    //     like ordinary typing, but for return and tab, whose "\n" and "\t" carry no shift: those
    //     go out as ⇧Return and ⇧Tab keys, as a hardware keyboard's do. (It earns its keep on the
    //     arrows and on clicks too, where it rides along in the modifier bits instead.)
    //
    //   • Control, option and command never produce characters on a Mac — they make shortcuts —
    //     and the software keyboard has no way to express them. While one of them is latched a
    //     typed character therefore goes out as a raw `.key` down/up carrying the latched bits
    //     (⌘S), not as `.text`, which is the same split the hardware-key path makes below.
    //
    // Either way the latch is spent afterwards: it is a one-shot, like a sticky key, but for what is
    // locked on the key row (Hold to Lock Modifiers, ModifierLock), which stays for every key after.

    func insertText(_ text: String) {
        guard allowsRemoteInput else { return }
        Self.textinput("insertText \(text.debugDescription)" + (composition.isComposing ? " over the composition" : "")
                       + (composition.retype.isEmpty ? "" : ", after a deletion that left \(composition.retype.debugDescription) before the fence"))
        setOwnPointer(nil, .none)
        if !composition.isComposing, !latchedModifiers.isDisjoint(with: .shortcutMakers), text.count == 1,
           let character = text.first, let usage = HIDKey.usage(for: character) {
            sendLatched(usage)
            return
        }
        // The key row's shift latched, then a return or tab from the text system (the software
        // keyboard's, or a hardware one's without shift): ⇧Return and ⇧Tab as keys, as a hardware
        // keyboard sends them with shift held (ForwardedKeys.shiftedKeyUsages), since "\n" and "\t"
        // as text carry no shift. Not while an input method composes: what it hands over then
        // replaces its composition, and its Return is its own.
        if !composition.isComposing, latchedModifiers.contains(.shift), text == "\n" || text == "\t",
           let character = text.first, let usage = HIDKey.usage(for: character),
           ForwardedKeys.shiftedKeyUsages.contains(usage) {
            sendLatched(usage)
            return
        }
        typed(composition.insert(text))
        consumeLatch()
    }

    func deleteBackward() {
        guard allowsRemoteInput else { return }
        Self.textinput("deleteBackward" + (composition.isComposing ? " in the composition" : ""))
        setOwnPointer(nil, .none)
        if !composition.isComposing, !latchedModifiers.isDisjoint(with: .shortcutMakers) {
            sendLatched(HIDKey.deleteBackward)
            return
        }
        typed(composition.deleteBackward())
        if !composition.retype.isEmpty {
            Self.textinput("what it selected before the last Return or Tab typed stays: \(composition.retype.debugDescription)")
        }
        consumeLatch()
    }

    /// One key, down and up, carrying the latched modifier bits, then the latch is spent.
    private func sendLatched(_ usage: UInt16) {
        forgetTyped()
        KeyChord.press(usage, with: latchedModifiers).forEach(capturedSender())
        consumeLatch()
    }

    /// What the text system's edit leaves for the Mac: text, and a backspace for each character to
    /// delete (as the keyboard's own backspace goes); the composition label follows. A Return or a Tab
    /// among the text has made what came before it final (`TextComposition.fence`): what was typed is
    /// kept, as are the text system's positions, and no later edit reaches back across it. A tail grown
    /// past `TextComposition.limit` is trimmed at the next turn, outside the text system's call.
    private func typed(_ outputs: [TextComposition.Output]) {
        let send = textSender ?? capturedSender()
        textSender = send
        for output in outputs {
            switch output {
            case .text(let text):
                Self.textinput("sent \(text.debugDescription)" + (TextInputRules.carriesReturnOrTab(text)
                    ? "; what was typed up to its last Return or Tab is final: \(composition.fence) of \(composition.sent.utf16.count) units" : ""))
                send(.text(text))
            case .backspaces(let count):
                Self.textinput("sent \(count) backspace" + (count == 1 ? "" : "s"))
                for _ in 0..<count { send(.text("\u{8}")) }
            }
        }
        showComposition()
        if composition.wantsTrim, !trimQueued {
            trimQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.trimQueued = false
                guard self.composition.wantsTrim else { return }
                Self.textinput("what was typed trimmed to its last \(TextComposition.keep) characters")
                self.changeUnasked { $0.trim(); return [] }
            }
        }
    }

    /// The Mac's caret is about to move some other way than typing (a click, an arrow, a shortcut, a pick,
    /// from this view or from anywhere else: `InputOverlayProxy.caretMayHaveMoved`, called before what
    /// moves it goes out): what an input method is still composing goes to the Mac first, as it stands,
    /// where the caret still is (`TextComposition.forget`), as a tap in a text field keeps a composition;
    /// then what was typed, which can no longer be revised there, is forgotten, and the text system is
    /// told. A composition kept on the device across it was lost: the input method, told the document
    /// changed, dropped it at the next key (Zhuyin in the simulator, 2026-10-20). A Return or a Tab this
    /// view types is no such move: what was typed is kept, what came before it final
    /// (`TextComposition.fence`), so dictation's "new line" said mid-utterance loses none of its words.
    func forgetTyped() {
        defer { textSender = nil }
        guard !composition.sent.isEmpty || composition.isComposing else { return }
        if let marked = composition.marked {
            Self.textinput("the composition \(marked.debugDescription) goes to the Mac first, as it stands: its caret may move")
        }
        Self.textinput("forgot the \(composition.sent.count) characters typed: the Mac's caret may have moved")
        changeUnasked { $0.forget() }
    }

    /// A change to the document the text system did not ask for (a forget, a trim), with it told before
    /// and after: every offset it holds moves. What the change sends goes to the Mac in between.
    private func changeUnasked(_ change: (inout TextComposition) -> [TextComposition.Output]) {
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.textWillChange(self)
        typed(change(&composition))
        inputDelegate?.textDidChange(self)
        inputDelegate?.selectionDidChange(self)
    }

    /// What an input method or dictation left composed when this view stops being the text system's
    /// (it resigns, or leaves its window) goes to the Mac as it stands, as a text field on iPadOS keeps
    /// it: it would otherwise stay over the picture, never sent, and every hardware key after it would
    /// go to an input method that no longer composes it (`pressesBegan`).
    private func commitComposition(_ why: String) {
        guard let marked = composition.marked else { return }
        Self.textinput("\(why): the composition \(marked.debugDescription) goes to the Mac as it stands")
        typed(composition.unmark())
    }

    private func consumeLatch() {
        guard let left = ModifierLock.used(latched: latchedModifiers, locked: lockedModifiers) else { return }
        latchedModifiers = left
        onModifiersConsumed?()
    }

    /// 로컬 도구 아래에 남은 입력을 닫고, 늦은 IME 수정이 다음 Mac 문서에 적용되지 않게 한다.
    func suspendRemoteInput() {
        momentum.stop()
        if scrollGestureOpen {
            (scrollSender ?? capturedSender())(.scrollGesture(.ended, x: 0.5, y: 0.5))
            scrollGestureOpen = false
        }
        scrollSender = nil
        for input in pointerInputs.values {
            input.send(.pointer(input.secondary ? .rightUp : .leftUp, x: Double(input.at.x), y: Double(input.at.y)))
        }
        pointerInputs.removeAll()
        heldFingers.removeAll()
        reportHeld()
        if hold.isDragging, let input = fingerDragInput {
            input.send(.pointer(.leftUp, x: Double(input.at.x), y: Double(input.at.y)))
        }
        fingerDragInput = nil
        _ = hold.cancelled()
        for (kind, opened) in macPinch.open {
            sendMac(kind, .ended, 0, from: opened.source)
        }
        strokeSender = nil
        pointerPinchSender = nil
        if penStrokes.stroke != nil { pen.touching(false, ProcessInfo.processInfo.systemUptime) }
        if penStrokes.stroke == .pen { pen.send(PenInput(phase: PenInput.cancel)) }
        if penStrokes.gone() { pen.send(PenInput(phase: PenInput.leave)) }
        pencilOwner = nil
        reportHeld()
        penSmoothing = nil
        inputGeneration &+= 1
        releaseForwardedKeys()
        changeUnasked { document in _ = document.forget(); return [] }
        textSender = nil
        fingerScroll = false
    }

    // MARK: Who holds the keyboard (InputOverlayProxy, HardwareKeyboardPolicy)

    /// The proxy's `take`: first responder, for the hardware keyboard (`automatic`) or as the person's.
    func take(automatic: Bool) {
        askedAutomatic = automatic
        _ = becomeFirstResponder()
        askedAutomatic = nil
    }

    /// The proxy's `makeOwn` and `makeAutomatic`: the same first responder, now the person's (the
    /// system keyboard: the software one, or with a hardware keyboard iPadOS's own small bar) or the
    /// hardware keyboard's (no keyboard drawn).
    func setHoldsForHardwareKeyboard(_ automatic: Bool) {
        guard automatic != holdsForHardwareKeyboard else { return }
        applyInputViews(automatic: automatic)
        if isFirstResponder { reloadInputViews() }
    }

    override func becomeFirstResponder() -> Bool {
        guard allowsRemoteInput else { return false }
        // Before UIKit reads `inputView`: what this holding is, asked or (UIKit's own) as the rule says.
        let automatic = askedAutomatic ?? (keyboardProxy?.unpromptedKindIsAutomatic(for: self) ?? false)
        let before = holdsForHardwareKeyboard
        applyInputViews(automatic: automatic)
        let became = super.becomeFirstResponder()
        if became {
            #if DEBUG
            Self.textinput("first responder; the keyboards set up: "
                           + UITextInputMode.activeInputModes.compactMap(\.primaryLanguage).joined(separator: ", ")
                           + "; this one " + (textInputMode?.primaryLanguage ?? "unknown")
                           + "; a hardware keyboard's characters: " + typingNote(keyTyping))
            #endif
            keyboardProxy?.became(self, automatic: askedAutomatic)
            KeyboardFrameMonitor.shared.holds(self, true)
            KeyboardFrameMonitor.shared.modeChanged(to: textInputMode?.primaryLanguage)
        } else {
            applyInputViews(automatic: before)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            releaseForwardedKeys()
            commitComposition("resigned")
            keyboardProxy?.resigned(self)
            KeyboardFrameMonitor.shared.holds(self, false)
        }
        return resigned
    }

    /// Nothing drawn while the hardware keyboard holds the keyboard: an empty input view (iPadOS then
    /// shows no software keyboard, even for a keyboard it counts as gone a moment before GameController
    /// does) and no assistant groups; the system keyboard and its groups for the person's own.
    override var inputView: UIView? { holdsForHardwareKeyboard ? emptyInputView : nil }

    #if DEBUG
    /// `-SillTallKeyboard N` (the harness's; ContentView's contract): a band N pt tall over the software
    /// keyboard, as this view's input accessory view, so UIKit's keyboard is N pt taller and its reports say
    /// so, as a third-party keyboard with a bar of its own would be (a simulator installs none): a phone's
    /// rows then have a taller keyboard to stay above (PhoneKeyboardLift). It says it is a stand-in, for the
    /// photos. Never while the hardware keyboard holds the keyboard (nothing is drawn then).
    private lazy var tallKeyboardStandIn: UIView? = {
        let height = UserDefaults.standard.double(forKey: "SillTallKeyboard")
        guard height > 0 else { return nil }
        let band = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: height))
        band.autoresizingMask = [.flexibleWidth]
        band.backgroundColor = .systemGray3
        let label = UILabel(frame: band.bounds)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.text = "시험용 키보드 높이 +\(Int(height))pt"
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .label
        label.textAlignment = .center
        band.addSubview(label)
        return band
    }()

    override var inputAccessoryView: UIView? { holdsForHardwareKeyboard ? nil : tallKeyboardStandIn }
    #endif

    /// An input method is composing here (marked text): KeyboardFrameMonitor reloads no input views then.
    var isComposingText: Bool { composition.isComposing }



    private func applyInputViews(automatic: Bool) {
        holdsForHardwareKeyboard = automatic
        let item = inputAssistantItem
        if automatic {
            if assistantGroups == nil { assistantGroups = (item.leadingBarButtonGroups, item.trailingBarButtonGroups) }
            item.leadingBarButtonGroups = []
            item.trailingBarButtonGroups = []
        } else if let groups = assistantGroups {
            item.leadingBarButtonGroups = groups.leading
            item.trailingBarButtonGroups = groups.trailing
        }
    }

    // MARK: Esc (#67)

    /// Esc with each of the sixteen combinations of ⌃, ⌥, ⇧ and ⌘, asking for priority over the focus
    /// and text-editing systems, which iPadOS can let take a hardware Escape before pressesBegan. No
    /// title: listed in neither iPadOS's shortcut overlay nor the menu bar. In the iOS 27 simulator a
    /// virtual keyboard's Esc reaches pressesBegan, which keeps it, and the command never fires; a device
    /// that keeps it from pressesBegan fires the command instead (ForwardedKeys: one key press, sent
    /// once, whichever comes).
    private static let escapeCommands: [UIKeyCommand] = (0..<16).map { mask in
        var flags = UIKeyModifierFlags()
        for (bit, flag) in [UIKeyModifierFlags.shift, .control, .alternate, .command].enumerated() where mask & (1 << bit) != 0 {
            flags.insert(flag)
        }
        let command = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: flags,
                                   action: #selector(InputOverlayView.escapeKeyCommand(_:)))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// Key commands for the `⌘` shortcuts of `ForwardedKeys.shortcutCommandKeys` (`⌘W`, `⌘C`, `⌘V`, `⌘X`,
    /// `⌘Z`, `⌘A`, `⌘F`, `⌘,` and the rest), each with the eight combinations of ⇧, ⌃ and ⌥, asking for
    /// priority over the focus and text-editing systems: on a Mac running the iPad app, whose own menu bar
    /// may take them before `pressesBegan` (issue #129; `claimsShortcuts`). Sent once through
    /// `ForwardedKeys.commanded`, whichever channel delivers the press. No title: in no menu and no list
    /// of shortcuts. No automatic localization or mirroring: a command fires only for the character it
    /// names, the one `shortcutCommandKeys` gives a key for, never for another key UIKit would move it to
    /// on a layout without that character.
    private static let shortcutCommands: [UIKeyCommand] = ForwardedKeys.shortcutCommandKeys.flatMap { entry in
        (0..<8).map { mask in
            var flags: UIKeyModifierFlags = [.command]
            for (bit, flag) in [UIKeyModifierFlags.shift, .control, .alternate].enumerated() where mask & (1 << bit) != 0 {
                flags.insert(flag)
            }
            let command = UIKeyCommand(input: entry.input, modifierFlags: flags,
                                       action: #selector(InputOverlayView.shortcutKeyCommand(_:)))
            command.wantsPriorityOverSystemBehavior = true
            command.allowsAutomaticLocalization = false
            command.allowsAutomaticMirroring = false
            return command
        }
    }

    /// Whether this view claims the `⌘` shortcuts with key commands (`shortcutCommands`): on a Mac running
    /// the iPad app with Send ⌘ Shortcuts to ‹Mac› on (MacKeyCommands, Settings › This iPad › Keys, on unless
    /// turned off), read at each ask, so the switch acts at once. On an iPad they reach `pressesBegan` as they
    /// are (docs/menu-bar-plan.md, "Why the device never registers the Mac's shortcuts as key commands"), which
    /// keeps the key pressed and the Mac's own repeat for a held one. DEBUG `-SillMacKeyCommands 0|1` says so
    /// for a run instead, over the switch and on an iPad too, so a Mac can show which channel takes each
    /// shortcut with them and without them (the `hwkey:` lines); the console says which at the first ask and
    /// at each change.
    private static var claimsShortcuts: Bool {
        let claims = MacKeyCommands.claims(isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac,
                                           switchOn: MacKeyCommands.on(stored: UserDefaults.standard.object(forKey: MacKeyCommands.key)),
                                           override: keyCommandsSaid)
        #if DEBUG
        if claims != claimsSaid {
            claimsSaid = claims
            print("keyboard: the ⌘ shortcuts' key commands " + (claims ? "on" : "off")
                  + (ProcessInfo.processInfo.isiOSAppOnMac ? " (a Mac running the iPad app)" : " (not a Mac)")
                  + (keyCommandsSaid != nil ? ", as -SillMacKeyCommands says" : ProcessInfo.processInfo.isiOSAppOnMac
                     ? ", as Send ⌘ Shortcuts says" : ""))
        }
        #endif
        return claims
    }

    #if DEBUG
    /// DEBUG `-SillMacKeyCommands 0|1`, read at each ask: the commands off or on for a run, whatever the switch says.
    private static var keyCommandsSaid: Bool? { UserDefaults.standard.string(forKey: "SillMacKeyCommands").map { $0 == "1" } }
    /// What the console last said of `claimsShortcuts`, so it speaks at the first ask and at each change only.
    private static var claimsSaid: Bool?
    #else
    private static var keyCommandsSaid: Bool? { nil }
    #endif

    /// This view takes Esc and priority `⌘` shortcuts: it is first responder (it holds the keyboard), and
    /// no EscapeKey is on screen in its window (the tour, the pairing overlay, the Settings panel, whose
    /// Esc closes them). Only its own window's: Settings open in another Sill window, behind this one,
    /// never sees a key pressed here. A leaf view is in the responder chain only while it is first
    /// responder, so this says again what the chain does.
    private var takesEscape: Bool { isFirstResponder && !composition.isComposing && !EscapeKey.onScreen(in: window) }

    override var keyCommands: [UIKeyCommand]? {
        guard takesEscape else { return super.keyCommands }
        let claims = Self.claimsShortcuts
        // ⌘H is one of the Mac's ⌘ shortcuts too: asked for once.
        let system = claims ? Self.systemCommands.filter { ForwardedKeys.shortcutUsage(forInput: $0.input) == nil } : Self.systemCommands
        return (super.keyCommands ?? []) + Self.escapeCommands + system + (claims ? Self.shortcutCommands : [])
    }

    // MARK: The shortcuts iPadOS keeps (SystemShortcuts, build 112)

    /// ⌘Space, ⌘Tab, ⌘⇧Tab, ⌘H, ⌘⌥D, ⌘⇧3/4/5, asked for with priority over the system's behavior, on an iPad too:
    /// whether iPadOS lets an app have them is the device's to show (`shortcutLog`).
    private static let systemCommands: [UIKeyCommand] = SystemShortcuts.all.map { s in
        let command = UIKeyCommand(input: s.input, modifierFlags: UIKeyModifierFlags(rawValue: Int(s.modifiers)),
                                   action: #selector(InputOverlayView.systemShortcutKeyCommand(_:)))
        command.wantsPriorityOverSystemBehavior = true
        command.allowsAutomaticLocalization = false
        command.allowsAutomaticMirroring = false
        return command
    }

    /// One press heard by the key command and by GameController goes once.
    private var shortcutGate = SystemShortcuts.Gate()
    /// Console.app or `log stream --predicate 'subsystem == "sill.shortcuts"'` on a Mac with the iPad attached:
    /// the last shortcut heard, by which channel, and what became of it.
    private static let shortcutLog = Logger(subsystem: "sill.shortcuts", category: "shortcuts")
    /// GameController's keyboard handler, while the pointer is locked.
    private var keyboardConnects: NSObjectProtocol?

    @objc private func systemShortcutKeyCommand(_ command: UIKeyCommand) {
        guard let s = SystemShortcuts.shortcut(input: command.input, modifiers: UInt64(command.modifierFlags.rawValue)) else { return }
        systemShortcut(s, via: .uikit)
    }

    /// A shortcut iPadOS keeps, heard by `channel`: to the Mac down and up at once (`sendKeyCommand`, which also keeps
    /// a press pressesBegan hands over later from going twice), unless it is the other channel's echo.
    private func systemShortcut(_ s: SystemShortcuts.Shortcut, via channel: SystemShortcuts.Channel) {
        guard shortcutGate.fire(s, via: channel, at: ProcessInfo.processInfo.systemUptime) else {
            Self.shortcutLog.notice("마지막으로 받은 단축키: \(s.name, privacy: .public) (\(channel.rawValue, privacy: .public)) - 같은 누름이라 다시 보내지 않음")
            return
        }
        let sent = takesEscape
        Self.shortcutLog.notice("마지막으로 받은 단축키: \(s.name, privacy: .public) (\(channel.rawValue, privacy: .public)) - \(sent ? "맥으로 보냄" : "입력 보기가 키보드를 갖고 있지 않아 보내지 않음", privacy: .public)")
        #if DEBUG
        print("shortcut: \(s.name) via \(channel.rawValue): " + (sent ? "to the Mac" : "not first responder, dropped"))
        #endif
        guard sent else { return }
        sendKeyCommand(usage: s.usage, modifiers: s.modifiers, via: channel == .uikit ? "keyCommand \(s.name)" : "GameController \(s.name)")
    }

    /// While the pointer is locked GameController's keyboard hears the shortcuts iPadOS keeps as well: a second
    /// channel for them, and only for them (every other key stays UIKit's, so nothing goes twice).
    func listenToGameControllerKeys(_ on: Bool) {
        if let token = keyboardConnects { NotificationCenter.default.removeObserver(token); keyboardConnects = nil }
        guard on else { GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil; return }
        let install = { [weak self] in
            GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { input, _, code, pressed in
                guard pressed else { return }
                let usage = UInt16(truncatingIfNeeded: code.rawValue)
                guard let s = SystemShortcuts.shortcut(usage: usage, modifiers: Self.modifiers(of: input)) else { return }
                DispatchQueue.main.async { self?.systemShortcut(s, via: .gameController) }
            }
        }
        install()
        keyboardConnects = NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in install() }
    }

    /// The modifiers GameController's keyboard holds, as UIKeyModifierFlags' bits.
    private static func modifiers(of input: GCKeyboardInput) -> UInt64 {
        func held(_ codes: [GCKeyCode]) -> Bool { codes.contains { input.button(forKeyCode: $0)?.isPressed == true } }
        var m: UInt64 = 0
        if held([.leftGUI, .rightGUI]) { m |= SystemShortcuts.command }
        if held([.leftShift, .rightShift]) { m |= SystemShortcuts.shift }
        if held([.leftAlt, .rightAlt]) { m |= SystemShortcuts.option }
        if held([.leftControl, .rightControl]) { m |= SystemShortcuts.control }
        return m
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(InputOverlayView.escapeKeyCommand(_:)) { return takesEscape }
        if action == #selector(InputOverlayView.systemShortcutKeyCommand(_:)) { return takesEscape }
        // A ⌘ shortcut's command only while the commands are claimed: Send ⌘ Shortcuts turned off acts at once,
        // even on a command UIKit still holds from before.
        if action == #selector(InputOverlayView.shortcutKeyCommand(_:)) { return takesEscape && Self.claimsShortcuts }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Esc to the Mac, down and up at once with the command's modifiers, through `ForwardedKeys` as a
    /// pressed key goes; nothing when its press came first (its own up follows).
    @objc private func escapeKeyCommand(_ command: UIKeyCommand) {
        sendKeyCommand(usage: HIDKey.escape, modifiers: UInt64(command.modifierFlags.rawValue))
    }

    /// A `⌘` shortcut to the Mac (#129), down and up at once with the command's modifiers, as the key a US
    /// keyboard types its character with (`ForwardedKeys.shortcutCommandKeys`), through `ForwardedKeys` as
    /// a pressed key goes; nothing when its press came first (its own key, and its own up, follow).
    @objc private func shortcutKeyCommand(_ command: UIKeyCommand) {
        guard let usage = ForwardedKeys.shortcutUsage(forInput: command.input) else { return }
        sendKeyCommand(usage: usage, modifiers: UInt64(command.modifierFlags.rawValue),
                       via: "keyCommand \"\(command.input ?? "")\"")
    }

    /// A key command's key to the Mac, down and up at once; `via`, the channel the `hwkey:` line names.
    private func sendKeyCommand(usage: UInt16, modifiers: UInt64, via channel: String = "keyCommand") {
        guard takesEscape else { return }
        let events = forwarded.commanded(usage, modifiers: modifiers, at: ProcessInfo.processInfo.systemUptime)
        Self.hwkey(usage, down: true, via: channel, modifiers: modifiers,
                   to: events.isEmpty ? "already down through pressesBegan" : "to the Mac")
        guard !events.isEmpty else { return }
        setOwnPointer(nil, .none)
        forgetTyped()
        events.forEach(capturedSender())
    }

    /// DEBUG: every hardware key this view sees, and which way it went ("hwkey: usage 41 down via
    /// keyCommand (shift): to the Mac"), so a device shows which channel delivered Esc; `note`, what more
    /// the line says (who types, the keys a switch let go), is made only in a Debug build.
    static func hwkey(_ usage: UInt16, down: Bool, via channel: String, modifiers: UInt64? = nil, to outcome: String? = nil,
                      note: @autoclosure () -> String? = nil) {
        #if DEBUG
        var line = "hwkey: usage \(usage) \(down ? "down" : "up") via \(channel)"
        if let modifiers { line += " (" + InputOverlayView.modifierNames(modifiers) + ")" }
        if let outcome { line += ": " + outcome }
        if let note = note() { line += "; " + note }
        print(line)
        #endif
    }

    /// DEBUG: each call iPadOS's text system makes here and what went to the Mac ("textinput:
    /// setMarkedText "ㄋㄧˇ" (3,0)", "textinput: sent "你""), so a device shows what an input method or
    /// dictation did (#138). Nothing in a Release build.
    static func textinput(_ line: @autoclosure () -> String) {
        #if DEBUG
        print("textinput: " + line())
        #endif
    }

    #if DEBUG
    static func modifierNames(_ modifiers: UInt64) -> String {
        let names = [(KeyModifiers.capsLock, "caps lock"), (.control, "control"), (.option, "option"), (.shift, "shift"),
                     (.command, "command")]
            .filter { modifiers & $0.0.rawValue != 0 }.map(\.1)
        return names.isEmpty ? "none" : names.joined(separator: "+")
    }
    #endif

    // MARK: - Hardware keys

    // The split between the two keyboard paths, which must not overlap or everything is typed twice:
    //
    //   • Raw path (`.key`): the keys go to the Mac as keys, down and up, as from a keyboard plugged
    //     into it, so it repeats a held one at its own Delay Until Repeat and Key Repeat Rate (KeyRepeat,
    //     on the host) and its own layout and dead keys make the characters. Always: what the text path
    //     never delivers, the arrows, escape, the function keys, home/end/page up/down, forward delete, ⌘,
    //     ⌃ and ⌥ themselves, *any* key while command, control or option is held, because those
    //     combinations are shortcuts (⌘S, ⌃A, ⌥←) and never reach `insertText` (but for ⌥ with an ISO
    //     keyboard's extra key to a Mac without them, below: ForwardedKeys.isoTyped), and return and tab with
    //     shift, which the text path would hand over as a bare "\n" and "\t" (⇧Return a plain Return on
    //     the Mac). And while the Mac types the characters (`KeyTyping.keys`: it says it repeats held keys,
    //     the keyboard selected on the iPad types the Latin alphabet directly, nothing is composed and no
    //     modifier is latched), every key that types one too: the letters, digits, punctuation, Space,
    //     Delete, Return, Tab and Shift (ForwardedKeys.characterUsages), which iPadOS's text system then
    //     never sees (#162: it typed a held letter once and gave it its accent popover, and repeated Delete
    //     and Space at its own timing, each repeat a separate press on the Mac).
    //
    //   • Text path (`insertText` / `deleteBackward`, and an input method's and dictation's marked text
    //     and corrections: `TextComposition`) owns the rest: every key that produces characters while
    //     iPadOS's text system types them (`KeyTyping.text`: a Mac from before key repeat, a keyboard in
    //     another script, an input method's, while the key row has a modifier latched), with or without
    //     shift, and return and tab without it, and the few character keys no Sill for Mac has (the
    //     keypad, the ISO keyboards' extra keys) and Caps Lock whoever types, and ⌥ with those ISO keys for
    //     a Mac that has not said it has them (`macHasISOKeys`: a Spanish keyboard's ⌥º, the backslash,
    //     which a Mac before them dropped as a key). Those arrive already
    //     composed — shifted, dead-keyed, chosen from an input method's candidates, dictated — which is
    //     exactly what we want to send as `.text`, as iPadOS types it: the Mac never repeats a key the
    //     text system takes (iPadOS types a held letter once, and repeats Delete and Space itself). While
    //     an input method composes, every key is the text path's (`KeyTyping.composing`, `pressesBegan`).
    //
    // Which path a key takes is decided when it goes down (ForwardedKeys.goesAsKey), and its up takes the
    // same one whatever the flags or the keyboard say by then (ForwardedKeys): ⌘'s own release and a key
    // let go after ⌘ reach the Mac, a letter held while the keyboard switches comes up where it went down,
    // and a key the text system took never sends a stray up. Presses we do not take are handed to super
    // so the text input system still sees them.

    /// The hardware keys down on the Mac, so each one's up follows its down.
    private var forwarded = ForwardedKeys()
    /// The S of ⌃⌥⌘S is down: its up is Sill's too (SillMenuChord).
    private var summonKeyDown = false
    #if os(iOS)
    private var hardwareInputs: [ObjectIdentifier: (send: (InputEvent) -> Void, usage: UInt16)] = [:]
    private var hardwareOwners: [UInt16: ObjectIdentifier] = [:]
    #endif

    /// Each press to the Mac as a key (`send`) or back to the text system (returned, for super), by
    /// ForwardedKeys: a key going down by `typing` (who types the characters now), a key coming up the way
    /// its down went.
    private func forward(_ presses: Set<UIPress>, down: Bool, via channel: String, typing: KeyTyping = .text) -> Set<UIPress> {
        var unhandled: Set<UIPress> = []
        for press in presses {
            guard let key = press.key else { unhandled.insert(press); continue }
            let usage = UInt16(key.keyCode.rawValue)
            #if os(iOS)
            let id = ObjectIdentifier(press)
            if !down, let owner = hardwareOwners[usage], owner != id { continue }
            #endif
            let modifiers = UInt64(key.modifierFlags.rawValue)
            #if DEBUG
            // `-SillEscViaCommand 1`: this view leaves Esc to the text system, as a device that keeps it
            // from pressesBegan does, so the simulator's Esc fires the key command instead.
            if usage == HIDKey.escape, Self.escViaCommand {
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "handed on (-SillEscViaCommand)")
                unhandled.insert(press)
                continue
            }
            #endif
            // ⌃⌥⌘S (SillMenuChord) is Sill's, not the Mac's: its S goes nowhere, down or up (the modifiers went
            // already, as they do, and come up on their own), and the stream screen brings its interface in or
            // puts it away. Held, it does not repeat.
            if down, SillMenuChord.matches(usage: usage, modifiers: modifiers) {
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "Sill's own: the interface")
                if !summonKeyDown { keyboardProxy?.onSillMenu?() }
                summonKeyDown = true
                continue
            }
            if !down, usage == SillMenuChord.usage, summonKeyDown {
                summonKeyDown = false
                continue
            }
            // Caps Lock 한·영 전환과 ⌃Space는 iPadOS에 넘긴다. Caps 설정의 활성 여부를 추정해 바꾸지 않는다.
            // ⌃Space with keyboards in two languages or more set up in iOS Settings: iPadOS's switch
            // between them (to Zhuyin, say), never the Mac's; with one, the Mac's shortcut, as before
            // (TextInputRules.isKeyboardSwitch, #138). At the press only: its release follows it, to the
            // text system unless the press went to the Mac (`forwarded`). The Mac never hears this Space go
            // down, which on a Mac stops the key repeating before it: the keys held down on the Mac but
            // the modifiers come up now (ForwardedKeys.keyboardSwitch), or a letter held across the switch
            // went on repeating there, as ⌃P while ⌃ was down.
            if down, TextInputRules.isKeyboardSwitch(usage: usage, modifiers: modifiers,
                                                     keyboards: UITextInputMode.activeInputModes.compactMap(\.primaryLanguage)) {
                let ups = releaseForKeyboardSwitch()
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "iPadOS's keyboard switch",
                           note: ups.isEmpty ? nil : "let go on the Mac: " + ups.map { event -> String in
                               if case .key(let u, _, _) = event { return "usage \(u)" } else { return "\(event)" } }.joined(separator: ", "))
                unhandled.insert(press)
                continue
            }
            let isoKeys = down && macHasISOKeys()
            let outcome = down ? forwarded.pressed(usage, modifiers: modifiers, at: press.timestamp, typing: typing, macHasISOKeys: isoKeys)
                               : forwarded.released(usage)
            switch outcome {
            case .send(let event):
                if down { forgetTyped() }
                #if os(iOS)
                if down {
                    let send = hardwareInputs[id]?.send ?? capturedSender()
                    hardwareInputs[id] = (send, usage)
                    hardwareOwners[usage] = id
                    send(event)
                } else if let input = hardwareInputs.removeValue(forKey: id), hardwareOwners[usage] == id {
                    hardwareOwners.removeValue(forKey: usage)
                    input.send(event)
                }
                #else
                send(event)
                #endif
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "to the Mac",
                           note: down ? typingNote(typing) : nil)
            case .text:
                unhandled.insert(press)
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "the text system's",
                           note: !down ? nil : ForwardedKeys.isoTyped(usage, modifiers: modifiers, macHasISOKeys: isoKeys)
                               ? "iPadOS types it: this Mac has no key for it (keyRepeat under 2)" : typingNote(typing))
            case .swallow:
                Self.hwkey(usage, down: down, via: channel, modifiers: modifiers, to: "the key command sent it")
            }
        }
        return unhandled
    }

    #if DEBUG
    private static let escViaCommand = UserDefaults.standard.bool(forKey: "SillEscViaCommand")
    #endif

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard allowsRemoteInput else {
            super.pressesBegan(presses, with: event)
            return
        }
        // A hardware key hides this device's pointer, as typing does (`setOwnPointer`).
        if presses.contains(where: { $0.key != nil }) { setOwnPointer(nil, .none) }
        // Who types the characters, as these keys go down (KeyTyping). While an input method composes,
        // every key is its own: the arrows move through its candidates, Return chooses, Esc does what that
        // input method does with it. None reaches the Mac until the composition is chosen.
        let typing = keyTyping
        if typing == .composing {
            #if DEBUG
            for press in presses {
                guard let key = press.key else { continue }
                Self.hwkey(UInt16(key.keyCode.rawValue), down: true, via: "pressesBegan", modifiers: UInt64(key.modifierFlags.rawValue),
                           to: "the text system's", note: typingNote(typing))
            }
            #endif
            super.pressesBegan(presses, with: event)
            return
        }
        let unhandled = forward(presses, down: true, via: "pressesBegan", typing: typing)
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    /// 한·영 키보드가 함께 등록되면 문자 입력은 양쪽 언어 모두 iPadOS가 맡는다.
    /// 그 밖의 Latin 키보드는 기존 Mac 키 반복을 사용하고, 조합·래치 입력은 텍스트로 보낸다.
    private var keyTyping: KeyTyping {
        KeyTyping.of(inputMode: textInputMode?.primaryLanguage,
                     keyboards: UITextInputMode.activeInputModes.compactMap(\.primaryLanguage),
                     composing: composition.isComposing, latched: !latchedModifiers.isEmpty, macRepeats: macRepeatsKeys())
    }

    #if DEBUG
    /// DEBUG: who types and why, for the hwkey line of a key going down ("the Mac types: en-US").
    private func typingNote(_ typing: KeyTyping) -> String {
        let keyboard = textInputMode?.primaryLanguage ?? "no keyboard selected"
        switch typing {
        case .keys: return "the Mac types: " + keyboard
        case .text:
            if !macRepeatsKeys() { return "iPadOS types: the Mac repeats no key (a Sill for Mac before key repeat)" }
            return "iPadOS types: " + (latchedModifiers.isEmpty ? keyboard : "a modifier latched on the key row")
        case .composing: return "the input method composes"
        }
    }
    #else
    private func typingNote(_ typing: KeyTyping) -> String { "" }
    #endif

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = forward(presses, down: false, via: "pressesEnded")
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    /// A press cancelled (the app going to the background, the keyboard disconnected): its key comes
    /// up on the Mac as if released, so neither it nor a modifier stays down there.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = forward(presses, down: false, via: "pressesCancelled")
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    /// 일반 키의 release만 시작 당시 peer/epoch sender로 보낸다. modifier의 실제 release는 그대로 따른다.
    @discardableResult
    private func releaseForKeyboardSwitch() -> [InputEvent] {
        let ups = forwarded.keyboardSwitch()
        for up in ups {
            #if os(iOS)
            if case .key(let usage, _, _) = up, let owner = hardwareOwners.removeValue(forKey: usage),
               let input = hardwareInputs.removeValue(forKey: owner) { input.send(up) }
            #else
            send(up)
            #endif
        }
        return ups
    }

    /// Every hardware key still down on the Mac comes up: this view no longer takes keys (the Settings
    /// panel took the keyboard, the tour showed) or is leaving the screen, and UIKit sends it no
    /// release for them.
    private func releaseForwardedKeys() {
        summonKeyDown = false
        #if os(iOS)
        for up in forwarded.releaseAll() {
            if case .key(let usage, _, _) = up, let id = hardwareOwners[usage], let input = hardwareInputs[id] { input.send(up) }
        }
        hardwareInputs = [:]
        hardwareOwners = [:]
        #else
        for up in forwarded.releaseAll() { send(up) }
        #endif
    }

    #if os(visionOS)
    func takeVisionKeyReleases() -> [InputEvent] {
        latchedModifiers = []
        let releases = forwarded.releaseAll()
        _ = resignFirstResponder()
        return releases
    }
    #endif
}

// MARK: - Text input (#138)

/// What iPadOS's text system edits (`TextComposition`): an input method's composition, shown over the
/// picture and sent once chosen, and dictation's text and corrections. The caret is always at the end;
/// the Mac's own caret is wherever it is there.
extension InputOverlayView {
    /// An offset into the document, and the document it was taken in (`TextComposition.generation`):
    /// one taken before a forget or a trim is stale, whatever its offset.
    final class Position: UITextPosition {
        let offset: Int
        let generation: Int
        init(_ offset: Int, _ generation: Int) { self.offset = offset; self.generation = generation }
    }

    final class Range: UITextRange {
        let range: NSRange
        let generation: Int
        init(_ range: NSRange, _ generation: Int) { self.range = range; self.generation = generation }
        override var start: UITextPosition { Position(range.location, generation) }
        override var end: UITextPosition { Position(range.location + range.length, generation) }
        override var isEmpty: Bool { range.length == 0 }
    }

    /// The offsets `range` spans, lower first, as the text system holds them, and the oldest document
    /// either end was taken in: an older one than now when it took them before what was typed was
    /// forgotten (`forgetTyped`) or trimmed, which `TextComposition.replace` judges.
    private func offsets(_ range: UITextRange) -> (range: NSRange, generation: Int)? {
        guard let start = range.start as? Position, let end = range.end as? Position else { return nil }
        let lower = max(min(start.offset, end.offset), 0), upper = max(start.offset, end.offset, 0)
        return (NSRange(location: lower, length: upper - lower), min(start.generation, end.generation))
    }

    func text(in range: UITextRange) -> String? {
        guard let range = offsets(range)?.range else { return nil }
        let length = composition.length
        let lower = min(range.location, length), upper = min(range.location + range.length, length)
        return (composition.document as NSString).substring(with: NSRange(location: lower, length: upper - lower))
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard allowsRemoteInput else { return }
        guard let (range, taken) = offsets(range) else { return }
        Self.textinput("replace (\(range.location),\(range.length)) with \(text.debugDescription)"
                       + (composition.refusal(range, with: text, taken: taken).map { ", \($0.rawValue): nothing sent" } ?? ""))
        setOwnPointer(nil, .none)
        typed(composition.replace(range, with: text, taken: taken))
    }

    var selectedTextRange: UITextRange? {
        get { Range(composition.selectedRange, composition.generation) }
        set {
            // What the text system selects of what was typed is kept for its next edit, which replaces it
            // (Korean's syllables built again, a backspace's character: TextComposition.selection); a caret
            // moved without a selection stays at the end, as the Mac's caret cannot be moved from here. A
            // range taken before a forget or a trim points at nothing now.
            guard let (asked, taken) = newValue.flatMap(offsets) else { return }
            guard taken == composition.generation else {
                Self.textinput("selectedTextRange (\(asked.location),\(asked.length)) asked for, taken before a forget: not taken")
                return
            }
            composition.select(asked)
            if asked != composition.selectedRange {
                Self.textinput("selectedTextRange (\(asked.location),\(asked.length)) asked for, not taken: "
                               + (composition.isComposing ? "the input method composes"
                                  : asked.length > 0 && asked.location + asked.length <= composition.fence
                                    ? "it is all before a Return or a Tab typed, the caret stays at the end"
                                    : "the caret stays at the end"))
            } else if composition.selection != nil {
                Self.textinput("selected (\(asked.location),\(asked.length)) of what was typed, for the next edit")
            }
        }
    }

    var markedTextRange: UITextRange? { composition.markedRange.map { Range($0, composition.generation) } }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        guard allowsRemoteInput else { return }
        Self.textinput("setMarkedText \(markedText?.debugDescription ?? "nil") (\(selectedRange.location),\(selectedRange.length))")
        setOwnPointer(nil, .none)
        typed(composition.setMarked(markedText, selected: selectedRange))
    }

    func unmarkText() {
        guard allowsRemoteInput else { return }
        Self.textinput("unmarkText" + (composition.isComposing ? "" : ", nothing composed"))
        typed(composition.unmark())
    }

    var beginningOfDocument: UITextPosition { Position(0, composition.generation) }
    var endOfDocument: UITextPosition { Position(composition.length, composition.generation) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let from = fromPosition as? Position, let to = toPosition as? Position else { return nil }
        return Range(NSRange(location: min(from.offset, to.offset), length: abs(to.offset - from.offset)),
                     min(from.generation, to.generation))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? Position else { return nil }
        let new = position.offset + offset
        return (0...composition.length).contains(new) ? Position(new, position.generation) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -offset : offset)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = (position as? Position)?.offset ?? 0, b = (other as? Position)?.offset ?? 0
        return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        ((toPosition as? Position)?.offset ?? 0) - ((from as? Position)?.offset ?? 0)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        direction == .left || direction == .up ? textRange(from: beginningOfDocument, to: position)
            : textRange(from: position, to: endOfDocument)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    /// Where an input method's candidates go with a hardware keyboard: beside the composition label.
    func firstRect(for range: UITextRange) -> CGRect { compositionLabel.isHidden ? caretRect(for: endOfDocument) : compositionLabel.frame }
    func caretRect(for position: UITextPosition) -> CGRect {
        let anchor = compositionLabel.isHidden ? compositionAnchor : compositionLabel.frame
        return CGRect(x: anchor.maxX, y: anchor.minY, width: 2, height: max(anchor.height, 24))
    }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }

    /// The top middle of the picture, where the composition shows.
    private var compositionAnchor: CGRect {
        let rect = videoRect.intersection(bounds)
        let area = rect.width > 0 ? rect : bounds
        return CGRect(x: area.midX, y: area.minY + 16, width: 0, height: 0)
    }

    /// The keyboard just switched (⌃Space, the Globe key): its name, for a second. Not Emoji's or
    /// dictation's, which are no keyboard typed with (TextInputRules.isKeyboard).
    @objc func inputModeChanged() {
        // 알림 자체가 전환 경계다. 같은 primaryLanguage의 다른 layout도 있으며 release는 멱등적이다.
        if isFirstResponder, allowsRemoteInput { releaseForKeyboardSwitch() }
        // A switch while the keyboard is up, the emoji key's too (its input mode unchanged): the keyboard is
        // read again (KeyboardFrameMonitor).
        if isFirstResponder { KeyboardFrameMonitor.shared.modeChanged(to: textInputMode?.primaryLanguage) }
        Self.textinput("the keyboard is now " + (textInputMode?.primaryLanguage ?? "unknown") + (isFirstResponder ? "" : " (not first responder)")
                       + "; a hardware keyboard's characters: " + typingNote(keyTyping))
        guard isFirstResponder, !composition.isComposing, let language = textInputMode?.primaryLanguage,
              TextInputRules.isKeyboard(language) else { return }
        place(Locale.current.localizedString(forIdentifier: language) ?? language)
        let shown = compositionLabel.text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.composition.isComposing, self.compositionLabel.text == shown else { return }
            self.compositionLabel.isHidden = true
        }
    }

    /// The composition label: the marked text while an input method composes, hidden otherwise.
    func showComposition() {
        guard let marked = composition.marked else { compositionLabel.isHidden = true; return }
        place(marked)
    }

    /// The composition label, showing `text` at the top middle of the picture.
    private func place(_ text: String) {
        compositionLabel.text = text
        layoutCompositionLabel()
        compositionLabel.isHidden = false
        bringSubviewToFront(compositionLabel)
    }

    /// The composition label's frame for its text, at the top middle of the picture.
    private func layoutCompositionLabel() {
        let size = compositionLabel.sizeThatFits(CGSize(width: bounds.width - 32, height: .greatestFiniteMagnitude))
        let anchor = compositionAnchor
        let width = min(size.width, bounds.width - 32)
        compositionLabel.frame = CGRect(x: min(max(anchor.minX - width / 2, 16), bounds.width - 16 - width),
                                        y: anchor.minY, width: width, height: size.height)
    }
}

/// Scribble never writes here: the Apple Pencil is the Mac's mouse over the picture (`touchesBegan`),
/// and its strokes are clicks and drags, never handwriting.
extension InputOverlayView: UIScribbleInteractionDelegate {
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool { false }
}

/// A label with room around its text.
private final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fits = super.sizeThatFits(CGSize(width: size.width - insets.left - insets.right, height: size.height))
        return CGSize(width: fits.width + insets.left + insets.right, height: fits.height + insets.top + insets.bottom)
    }
}

/// Who holds the keyboard on the stream screen: the stream screen's Keyboard button, the Settings
/// panel, the tour and the pairing overlay reach the overlay's first responder through this, and it
/// takes the keyboard by itself while a hardware keyboard is attached (HardwareKeyboardPolicy, which it
/// owns; docs/hardware-keyboard-plan.md §2). One per stream screen, so it outlives a rotation (whose
/// other layout's input view becomes `view`); a new session's screen makes a new one.
final class InputOverlayProxy {
    private var foregroundObservers: [NSObjectProtocol] = []

    init() {
        // The app back in front, or the input view's window key again: a moment (`HardwareKeyboardPolicy.foregrounded`).
        // A turn later, when the window's key status and the scene phase have settled.
        let center = NotificationCenter.default
        foregroundObservers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.foregrounded() }
            },
            center.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
                guard let window = note.object as? UIWindow else { return }
                DispatchQueue.main.async { if self?.view?.window === window { self?.foregrounded() } }
            },
        ]
    }

    deinit { foregroundObservers.forEach(NotificationCenter.default.removeObserver) }

    private func foregrounded() { change("the app came back") { $0.foregrounded() } }

    /// The current input view (CurrentInputView): the newest made that is in a window. Another's events (a
    /// rotation's old view resigning on its way out) change nothing here.
    var view: InputOverlayView? {
        CurrentInputView.pick(made: madeViews.compactMap(\.view), inWindow: { $0.window != nil })
    }
    private struct Made { weak var view: InputOverlayView? }
    /// Every input view the layouts made, oldest first, while it lives.
    private var madeViews: [Made] = []

    /// A layout made `view` (InputOverlay.makeUIView).
    func made(_ view: InputOverlayView) {
        madeViews.removeAll { $0.view == nil }
        madeViews.append(Made(view: view))
    }
    /// The rule, and what it was told.
    private(set) var policy = HardwareKeyboardPolicy(attached: HardwareKeyboardMonitor.shared.attached)
    /// The person's own keyboard came up or went: the Keyboard button lights, the tour counts it.
    /// The hardware keyboard's holding never calls it.
    var onOwnChange: ((Bool) -> Void)?
    /// ⌃⌥⌘S pressed on a hardware keyboard (SillMenuChord): the stream screen brings its interface in or puts it away.
    var onSillMenu: (() -> Void)?
    /// The pointer is locked to the scene (PointerLockPolicy): the trackpad or mouse reaches the Mac through GCMouse
    /// (LockedMouse), and the input view leaves iPadOS's pointer touches, hover and scroll events alone, so nothing
    /// goes twice.
    var pointerLocked = false {
        didSet {
            guard pointerLocked != oldValue else { return }
            view?.listenToGameControllerKeys(pointerLocked)
            lockedScrollPath.lockChanged()
        }
    }
    /// Which locked scroll reaches the Mac (build 116): UIKit's once it hands one over, GCMouse's until then.
    var lockedScrollPath = LockedScrollPath()
    /// The Mac's pointer while the pointer is locked, a frame fraction (LockedMouse.cursor): where a locked scroll goes.
    var lockedPlace: (() -> CGPoint?)?
    /// A finger landing in the band along the bottom of the Mac's screen is the Mac's pointer along its Dock
    /// (DockScrub): an iPad's main screen with Sill's menu away (PointerLockPolicy.wants's moments).
    var dockScrubs: (() -> Bool)?

    /// The Keyboard button (and the portrait key row's keyboard cap).
    func toggleKeyboard() { change("the Keyboard button") { $0.toggled() } }
    /// Takes the keyboard down or puts the person's back, and with it hardware-key forwarding to the
    /// Mac: the overlay forwards keys only while it is first responder. The Settings panel takes it
    /// down while open, so Esc reaches its Done button instead of the Mac, and puts the person's back
    /// after (a hardware keyboard's hold comes back by itself, `takers`).
    func setKeyboard(shown: Bool) { change(shown ? "the person's keyboard back" : "taken down") { $0.shown(shown) } }
    /// A hardware keyboard attached or the last one went (HardwareKeyboardMonitor).
    func update(attached: Bool) { change(attached ? "a keyboard attached" : "the keyboard went") { $0.keyboard(attached: attached) } }
    /// CCR 그림판·작업 도구·오디오 선택·비활성 화면에서는 사용자 소유도 차단한다.
    var remoteInputAllowed: Bool {
        policy.takers.isDisjoint(with: [.workspace, .audio, .inactive])
    }

    /// What is open over the stream that takes the keyboard (StreamScreen).
    func update(takers: Set<HardwareKeyboardPolicy.Taker>) {
        if remoteInputAllowed, !takers.isDisjoint(with: [.workspace, .audio, .inactive]) { view?.suspendRemoteInput() }
        change(takers.isEmpty ? "nothing open" : takers.map(\.rawValue).sorted().joined(separator: ", ") + " open") { $0.takers(takers) }
    }
    /// Something that may move the Mac's caret is going to the Mac, from anywhere on the stream screen
    /// (StreamClient.onCaretMayMove, before it goes out: the portrait trackpad's clicks, the key row's
    /// keys, a pick, a menu item, a gesture, and the input view's own clicks and keys), or the streamed
    /// source changed: what an input method is still composing goes to the Mac first, as it stands, and
    /// the input view forgets what it remembers of what was typed (#138, `forgetTyped`), so a correction
    /// dictation makes later never backspaces where the caret is now.
    func caretMayHaveMoved() { view?.forgetTyped() }

    func inputAdmissionChanged() { view?.suspendRemoteInput() }

    // From the view (only the current one counts)

    func joined(_ view: InputOverlayView) {
        guard view === self.view else { return }
        // A turn later: SwiftUI is still placing the view, and a first responder taken mid-update can
        // be lost to the old layout's teardown.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, view === self.view, view.window != nil else { return }
            self.change("an input view in a window") { $0.joined() }
        }
    }

    func left(_ view: InputOverlayView) {
        let made = madeViews.compactMap(\.view)
        switch CurrentInputView.leaving(ObjectIdentifier(view), made: made.map(ObjectIdentifier.init),
                                        inWindow: { id in made.first { ObjectIdentifier($0) == id }?.window != nil }) {
        case .notCurrent: return
        case .gone: change("the input view left its window") { $0.left(); return [] }
        case .handedTo:
            // The layout's view that stayed on screen is the current one again: it joins as a new view does.
            change("the input view left its window; the one on screen takes over") { $0.joined() }
        }
    }

    func unpromptedKindIsAutomatic(for view: InputOverlayView) -> Bool {
        view === self.view && policy.unpromptedKind == .automatic
    }

    func became(_ view: InputOverlayView, automatic: Bool?) {
        guard view === self.view else { return }
        change(automatic == nil ? "UIKit gave the keyboard back" : "took the keyboard") { $0.became(automatic: automatic) }
    }

    func resigned(_ view: InputOverlayView) {
        guard view === self.view else { return }
        change("let go of the keyboard") { $0.resigned(); return [] }
    }

    /// What `onOwnChange` last said.
    private var reportedOwn = false

    /// One event: the rule's answer done in order, and the person's own keyboard reported when that
    /// changed. Re-entrant: the view's first responder changes report back here as they happen.
    private func change(_ event: String, _ step: (inout HardwareKeyboardPolicy) -> [HardwareKeyboardPolicy.Action]) {
        let before = policy.hold
        let actions = step(&policy)
        #if DEBUG
        if !actions.isEmpty || before != policy.hold {
            print("keyboard: \(event): \(before.rawValue) → \(policy.hold.rawValue)"
                  + (actions.isEmpty ? "" : "; " + actions.map(\.description).joined(separator: ", ")))
        }
        #endif
        for action in actions {
            switch action {
            case .take(let automatic): view?.take(automatic: automatic)
            case .makeOwn: view?.setHoldsForHardwareKeyboard(false)
            case .makeAutomatic: view?.setHoldsForHardwareKeyboard(true)
            case .letGo: if view?.isFirstResponder == true { _ = view?.resignFirstResponder() }
            }
        }
        if policy.isOwn != reportedOwn {
            reportedOwn = policy.isOwn
            onOwnChange?(reportedOwn)
        }
    }
}

/// Whether a hardware keyboard is attached: GameController's coalesced keyboard, and its connect and
/// disconnect notifications (all keyboards count as one). DEBUG `-SillHardwareKeyboard 1|0` says so
/// instead for a run (the harness, the gates), and `-SillKeyProbe 1` prints every key GameController
/// sees ("hwkey: usage 41 down via GameController"), beside UIKit's own channels. Main thread.
final class HardwareKeyboardMonitor: ObservableObject {
    static let shared = HardwareKeyboardMonitor()
    @Published private(set) var attached: Bool

    private init() {
        attached = HardwareKeyboardPolicy.isAttached(coalesced: GCKeyboard.coalesced != nil,
                                                     isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac,
                                                     override: Self.override)
        let center = NotificationCenter.default
        center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in self?.connected(true) }
        center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in self?.connected(false) }
        #if DEBUG
        installProbe()
        #endif
    }

    private func connected(_ now: Bool) {
        #if DEBUG
        print("keyboard: GameController says a keyboard is \(now ? "attached" : "gone")"
              + (Self.override.map { " (-SillHardwareKeyboard \($0 ? 1 : 0) keeps it \($0 ? "attached" : "gone"))" } ?? ""))
        if now { installProbe() }
        #endif
        let effective = HardwareKeyboardPolicy.isAttached(coalesced: now,
                                                          isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac,
                                                          override: Self.override)
        guard effective != attached else { return }
        attached = effective
    }

    private static var override: Bool? {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "SillHardwareKeyboard") { return raw == "1" }
        #endif
        return nil
    }

    #if DEBUG
    /// `-SillInputScript`'s `keyboard attach|detach`: as GameController's notifications would say.
    func scriptSet(attached now: Bool) {
        print("keyboard: the input script says a keyboard is \(now ? "attached" : "gone")")
        attached = now
    }

    private func installProbe() {
        guard UserDefaults.standard.bool(forKey: "SillKeyProbe") else { return }
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { _, _, code, pressed in
            InputOverlayView.hwkey(UInt16(truncatingIfNeeded: code.rawValue), down: pressed, via: "GameController")
        }
    }
    #endif
}

/// Where the software keyboard is: as UIKit reports it (`frame`, the end frame of its notifications, in
/// the screen's coordinates, the stream screen's window filling its screen; nil while none is up), and as
/// Sill read it (`read`). The inner display's stand-in for the rows follows the glass (#215,
/// DuoPosture.keyboardStandIn). In the laptop pose iOS 27.1 reports every keyboard as the whole lower page
/// (0, 455.5, 669×495.5 on the Duo), whatever it draws at the foot (English from 555, emoji and Pinyin from
/// 506). Two ways to read where it is drawn (the iOS 27.1 simulator, 2026-11-11):
/// - A look (DuoPosture.keyboardLook): the keyboard's own views in the scene's other window (a container
///   and the remote keyboard's placeholder, found by geometry, never by class) sit where the keyboard is,
///   updated as UIKit posts each show and switch, so a look inside that report decides as fast as the report
///   (a show inside its own animation; a switch 55–190 ms after UITextInputMode's notification). It costs
///   nothing and changes nothing, so the emoji search stays open. Undocumented structure: checked for
///   geometry, and replaced by a reload where it tells nothing or is off.
/// - A reload (`reloadInputViews`, nothing else changed): UIKit then reports the keyboard up as its begin
///   frame, exactly, with no animation and no hide (DuoPosture.keyboardReportIsReading). But it closes the
///   emoji search if that is open, and from then on UIKit posts no report of its own at a switch and the
///   keyboard's views are the page too (looks tell nothing until the keyboard goes): so only when a look
///   tells nothing (something else reloaded the input views: Sill's own hold for a hardware keyboard, say),
///   when a switch brings no report within DuoPosture.keyboardSwitchReportWait (the emoji search left, two
///   keyboards of one height), or when looks are off (a switch's report put the keyboard left elsewhere than
///   the last look did: around the emoji search; or the screen folded) and the look leaves the row room,
///   which the emoji search never does. Reloads follow DuoPosture.keyboardReadDelays.
/// Until the keyboard is first put away after Sill opens, looks tell; after that (and after any reload) iOS
/// posts no report of its own at a switch and the views are the page, and only reloads tell (the iOS 27.1
/// simulator, 2026-11-11: this is what left the toggle over the English keyboard in 4e9f412, which waited
/// for that report). So Sill also assumes at once what its last readings say (DuoPosture.KeyboardHints,
/// kept across launches, filled only by readings): at a show the mode's letters keyboard; at a switch to
/// another input mode its letters keyboard; within one mode the other keyboard from the letters one and the
/// letters keyboard from anything else; and the reloads that follow correct it. After a fold the reload's
/// report goes on giving the other pose's keyboard for about a second (DuoPosture.keyboardReadingIsStale):
/// those readings are skipped, and nothing stands in until a true one.
/// The reading is kept until another differs (a reading equal to what is on screen changes nothing on
/// screen); it is forgotten only when the keyboard goes. Only while the stream screen wants readings
/// (`setWantsReadings`: the Duo's inner display in the laptop pose with the person's keyboard up), never a
/// reload while an input method composes, at most `reloadsPer10s` reloads; off the Duo nothing changes.
/// Every notification counts, the will and the did: on fresh simulators a will-change went unheard now and
/// then. A change of `frame`, and a look made with it, are published inside the keyboard's own animation,
/// so what follows them moves with it. Started by the first stream screen (`StreamScreen`), so it outlives a
/// rotation. Main thread.
final class KeyboardFrameMonitor: ObservableObject {
    static let shared = KeyboardFrameMonitor()
    @Published private(set) var frame: CGRect? = nil
    /// The keyboard as Sill last read it (a look or a reload's report), until the keyboard goes.
    @Published private(set) var read: CGRect? = nil
    /// No reading yet and one on its way (a reload, after a show where looks tell nothing): from the change
    /// until the reading or DuoPosture.keyboardSettle, nothing stands in, so the toggle does not flash.
    @Published private(set) var settling = false
    /// Readings are wanted (the laptop pose with the person's keyboard up), as the stream screen last said:
    /// until it says so, its first render there counts as settling.
    @Published private(set) var readingsWanted = false
    /// After a fold: the frame UIKit reported before it, which its reports go on giving for a while.
    private var staleFrame: CGRect? = nil
    private var staleUntil: Double = 0
    /// The stream's input view while it holds the keyboard (first responder): the one a reload reloads.
    private weak var holder: InputOverlayView?
    private var wantsReadings = false
    /// Where the stream screen's controls begin on the screen: whether a look leaves the row room.
    private var controlsTop: CGFloat = 0
    /// What is scheduled after the last change: looks, reloads, the wait for a switch's own report.
    private var scheduled: [DispatchWorkItem] = []
    private var reloadsStarted = false
    /// The reload readings since the last change (one per reload answered), and the reading before it.
    private var readings: [CGRect] = []
    private var before: CGRect? = nil
    private var reloadedAt: Double? = nil
    private var reloadAnswered = false
    private var settleEnd: DispatchWorkItem? = nil
    /// The last look that told where the keyboard is, and whether looks are off this time the keyboard is up.
    private var lastLook: CGRect? = nil
    private var looksOff = false
    /// UITextInputMode's notification came, and no report of the switch yet.
    private var switchAwaitingReport = false
    /// The input mode, and what came before the next reading (what it teaches, what to assume): a show, a
    /// switch to another mode or within it; with the height read before it.
    private var mode: String? = nil
    private var cause: DuoPosture.KeyboardCause = .other
    private var causeBefore: Double? = nil
    /// The last readings of each keyboard (DuoPosture.KeyboardHints), kept across launches.
    private var hints: DuoPosture.KeyboardHints = KeyboardFrameMonitor.loadHints()
    private static let hintsKey = "Sill.keyboardHints"
    /// The reading on screen is an assumption from the hints, until a reading replaces it.
    private var predicted = false
    private var changedAt: Double = 0
    private var changeWhy = ""
    /// The reloads of the last ten seconds: never more than `reloadsPer10s`, whatever the reports do (a
    /// switch while only reloads tell makes up to eight).
    private var recentReloads: [Double] = []
    private static let reloadsPer10s = 40
    /// `reloadsPer10s`; DEBUG `-SillKeyboardReloadCap N` another for a test (dense reloads under typing).
    private static let reloadCap: Int = {
        #if DEBUG
        let cap = UserDefaults.standard.integer(forKey: "SillKeyboardReloadCap")
        if cap > 0 { return cap }
        #endif
        return reloadsPer10s
    }()

    private static let hides: Set<Notification.Name> = [UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification]

    private init() {
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
                     UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification]
                    + Array(Self.hides) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in self?.changed(note) }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.change("back to the front")
        }
    }

    private static func now() -> Double { CACurrentMediaTime() }

    /// The stream's input view took the keyboard (first responder) or let it go.
    func holds(_ view: InputOverlayView, _ holding: Bool) {
        if holding { holder = view } else if holder === view { holder = nil }
    }

    /// The stream screen wants readings (the Duo's inner display in the laptop pose, the person's keyboard
    /// up), with its controls' top on the screen, or no longer does.
    func setWantsReadings(_ wants: Bool, controlsTop: CGFloat) {
        self.controlsTop = controlsTop
        guard wants != wantsReadings else { return }
        wantsReadings = wants
        if readingsWanted != wants { readingsWanted = wants }
        if wants { change("the laptop pose with the keyboard up") } else { forget() }
    }

    /// The stream screen's fold changed while it shows (a fold or an unfold): looks may be stale.
    func poseChanged() {
        if read != nil { looksOff = true }
        staleFrame = frame
        staleUntil = Self.now() + 2
        change("a fold", kind: .fold)
    }

    /// UITextInputMode's notification: a switch while the keyboard is up (the 😀 key, ABC, the Globe key, the
    /// emoji search), its input mode the same or not; also as the input view becomes first responder.
    func modeChanged(to newMode: String?) {
        if frame != nil {
            cause = newMode != mode ? .modeChange : .sameMode
            causeBefore = read.map { Double($0.height) }
        }
        mode = newMode
        switchAwaitingReport = frame != nil
        change("a switch (\(newMode ?? "no input mode"))", predict: frame != nil)
    }

    /// After a change: look now and a few times after; reload where looks cannot tell.
    private func change(_ why: String, up: Bool? = nil, kind: DuoPosture.KeyboardChange = .other, predict: Bool = false) {
        scheduled.forEach { $0.cancel() }
        scheduled = []
        reloadsStarted = false
        readings = []
        // The glass before the change: the last reading, never an assumption on screen.
        if !predicted { before = read }
        reloadedAt = nil
        changeWhy = why
        changedAt = Self.now()
        guard wantsReadings, up ?? (frame != nil) else { stopSettling(); return }
        let told = look()
        if !told {
            // Nothing to look at: assume at once what the last readings say (a show, a switch), and read.
            if predict { assume(why) }
            startReloads(kind)
        }
        for delay in DuoPosture.keyboardLookDelays {
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.look() else { return }
                self.startReloads(.other)
            }
            scheduled.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
        if switchAwaitingReport {
            let wait = DispatchWorkItem { [weak self] in
                guard let self, self.switchAwaitingReport else { return }
                self.switchAwaitingReport = false
                #if DEBUG
                print("keyboard: no report of the switch in \(DuoPosture.keyboardSwitchReportWait) s: reading by reloads")
                #endif
                self.startReloads(.other, now: true)
            }
            scheduled.append(wait)
            DispatchQueue.main.asyncAfter(deadline: .now() + DuoPosture.keyboardSwitchReportWait, execute: wait)
        }
        #if DEBUG
        print("keyboard: change: \(why)")
        #endif
    }

    /// The keyboard's own views (DuoPosture.keyboardLook): true when they tell where it is; published unless
    /// looks are off and this one leaves the row room (then reloads check it).
    @discardableResult
    private func look() -> Bool {
        guard wantsReadings, frame != nil else { return false }
        guard let screen = holder?.window?.screen.bounds,
              let look = DuoPosture.keyboardLook(Self.keyboardViewFrames(holder?.window), reported: frame, screen: screen.size) else {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "SillKeyboardProbe"), let screen = holder?.window?.screen.bounds {
                let wide = Self.keyboardViewFrames(holder?.window).filter { abs($0.width - screen.width) <= 1 && $0.height > 1 }
                print("keyboard probe: a look told nothing; the views as wide as the screen: " + wide.map { Self.describe($0) }.joined(separator: "; "))
            }
            #endif
            return false
        }
        if looksOff, DuoPosture.keyboardRowFits(glassTop: look.minY, controlsTop: controlsTop) {
            if !reloadsStarted {
                #if DEBUG
                print("keyboard: a look \(Self.describe(look)) leaves the row room but looks are off: reading by reloads")
                #endif
                startReloads(.other, now: true)
            }
            return true
        }
        lastLook = look
        learn(look)
        if read != look {
            read = look
            #if DEBUG
            print(String(format: "keyboard: looked: %@ (%.3f s after %@)", Self.describe(look), Self.now() - changedAt, changeWhy))
            #endif
        }
        stopSettling()
        return true
    }

    /// The keyboard the hints say a show or a switch brings, on screen at once until it is read
    /// (DuoPosture.keyboardPrediction).
    private func assume(_ why: String) {
        guard let screen = holder?.window?.screen.bounds,
              let height = DuoPosture.keyboardPrediction(cause: cause, current: read.map { Double($0.height) }, hints: hints,
                                                          key: DuoPosture.keyboardHintKey(mode: mode, width: screen.width),
                                                          widthKey: DuoPosture.keyboardWidthKey(screen.width)) else { return }
        let assumed = CGRect(x: 0, y: screen.height - CGFloat(height), width: screen.width, height: CGFloat(height))
        predicted = true
        if read != assumed { read = assumed }
        stopSettling()
        #if DEBUG
        print("keyboard: assumed \(Self.describe(assumed)) from the last readings (\(why))")
        #endif
    }

    /// A reading (a look or a reload's report) teaches the hints what the keyboard after `cause` is.
    private func learn(_ reading: CGRect) {
        predicted = false
        guard let width = holder?.window?.screen.bounds.width, cause != .other else { return }
        let learned = DuoPosture.keyboardHints(hints, after: Double(reading.height), cause: cause, before: causeBefore,
                                               key: DuoPosture.keyboardHintKey(mode: mode, width: width),
                                               widthKey: DuoPosture.keyboardWidthKey(width))
        if cause != .sameMode || !DuoPosture.sameKeyboard(Double(reading.height), causeBefore) { cause = .other }
        guard learned != hints else { return }
        hints = learned
        if let data = try? JSONEncoder().encode(hints) { UserDefaults.standard.set(data, forKey: Self.hintsKey) }
        #if DEBUG
        print("keyboard: remembered: letters \(hints.letters), other \(hints.other)")
        #endif
    }

    private static func loadHints() -> DuoPosture.KeyboardHints {
        guard let data = UserDefaults.standard.data(forKey: hintsKey),
              let hints = try? JSONDecoder().decode(DuoPosture.KeyboardHints.self, from: data) else { return DuoPosture.KeyboardHints() }
        return hints
    }

    /// The frames, on the screen, of the views of the scene's windows other than `window` (the keyboard's),
    /// outermost first; public properties only.
    private static func keyboardViewFrames(_ window: UIWindow?) -> [CGRect] {
        guard let window, let scene = window.windowScene else { return [] }
        var frames: [CGRect] = []
        for other in scene.windows where other !== window && !other.isHidden {
            var level: [UIView] = other.subviews
            for _ in 0..<6 {
                var next: [UIView] = []
                for view in level where !view.isHidden && view.alpha > 0 {
                    frames.append(view.convert(view.bounds, to: nil))
                    next.append(contentsOf: view.subviews)
                }
                level = next
            }
        }
        return frames
    }

    private func startReloads(_ kind: DuoPosture.KeyboardChange, now: Bool = false) {
        guard !reloadsStarted, wantsReadings, frame != nil else { return }
        reloadsStarted = true
        if read == nil, !settling {
            settling = true
            let end = DispatchWorkItem { [weak self] in self?.stopSettling() }
            settleEnd = end
            DispatchQueue.main.asyncAfter(deadline: .now() + DuoPosture.keyboardSettle(after: kind), execute: end)
        }
        let delays = Self.readDelays(kind)
        let offset = now ? (delays.first ?? 0) : 0
        for delay in delays {
            let item = DispatchWorkItem { [weak self] in self?.reload(late: delay >= DuoPosture.keyboardLateRead) }
            scheduled.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay - offset), execute: item)
        }
    }

    private func forget() {
        scheduled.forEach { $0.cancel() }
        scheduled = []
        reloadsStarted = false
        readings = []
        reloadedAt = nil
        lastLook = nil
        looksOff = false
        switchAwaitingReport = false
        predicted = false
        before = nil
        if read != nil { read = nil }
        stopSettling()
    }

    private func stopSettling() {
        settleEnd?.cancel()
        settleEnd = nil
        if settling { settling = false }
    }

    /// A reading by reload: UIKit reports the keyboard up now (`changed`). Early ones until a reading differs
    /// from the glass before the change and one more confirms it (DuoPosture.keyboardReadsAgain); late ones
    /// always.
    private func reload(late: Bool) {
        guard wantsReadings, frame != nil, let holder, holder.isFirstResponder else { return }
        guard late || DuoPosture.keyboardReadsAgain(readings, before: before) else { return }
        if holder.isComposingText {
            #if DEBUG
            print("keyboard: not reading while an input method composes")
            #endif
            return
        }
        let now = Self.now()
        recentReloads = recentReloads.filter { now - $0 < 10 }
        guard recentReloads.count < Self.reloadCap else {
            #if DEBUG
            print("keyboard: not reading: \(Self.reloadCap) reloads in ten seconds already")
            #endif
            return
        }
        recentReloads.append(now)
        reloadedAt = now
        reloadAnswered = false
        #if DEBUG
        print(String(format: "keyboard: reload %.3f s after %@", now - changedAt, changeWhy))
        #endif
        holder.reloadInputViews()
    }

    /// DuoPosture.keyboardReadDelays; DEBUG `-SillKeyboardReadDelays '1.5,3'` sets others for a test.
    private static func readDelays(_ change: DuoPosture.KeyboardChange) -> [Double] {
        #if DEBUG
        if let list = UserDefaults.standard.string(forKey: "SillKeyboardReadDelays") {
            return list.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
        #endif
        return DuoPosture.keyboardReadDelays(after: change)
    }

    private func changed(_ note: Notification) {
        let info = note.userInfo ?? [:]
        // Another app's keyboard (beside Sill on an iPad) covers none of Sill's screen.
        if let local = info[UIResponder.keyboardIsLocalUserInfoKey] as? Bool, !local { return }
        let hiding = Self.hides.contains(note.name)
        let begin = info[UIResponder.keyboardFrameBeginUserInfoKey] as? CGRect
        let end = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        let now: CGRect? = hiding ? nil : end.flatMap { $0.height > 0 && !$0.isNull ? $0 : nil }
        let at = Self.now()
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0
        let reading = DuoPosture.keyboardReportIsReading(at: at, reloadedAt: reloadedAt, hiding: hiding, animated: duration > 0,
                                                         begin: begin)
        #if DEBUG
        // `-SillKeyboardProbe 1`: every notification as UIKit sends it (how the inner display's numbers
        // were measured).
        if UserDefaults.standard.bool(forKey: "SillKeyboardProbe") {
            print(String(format: "keyboard probe %.3f: ", at) + "\(note.name.rawValue): begin \(Self.describe(begin)), "
                  + "end \(Self.describe(end)); " + (reading ? "a reading" : "a change"))
        }
        #endif
        if reading {
            guard let begin, wantsReadings else { return }
            if DuoPosture.keyboardReadingIsStale(begin, staleFrame: staleFrame, at: at, staleUntil: staleUntil) {
                #if DEBUG
                if !reloadAnswered { print("keyboard: a stale reading \(Self.describe(begin)) (the pose before the fold): reading on") }
                #endif
                reloadAnswered = true
                return
            }
            if !reloadAnswered {
                reloadAnswered = true
                readings.append(begin)
                #if DEBUG
                print(String(format: "keyboard: read %@ (%.3f s after %@, %.0f ms after the reload)", Self.describe(begin),
                             at - changedAt, changeWhy, (at - (reloadedAt ?? at)) * 1000))
                #endif
            }
            learn(begin)
            if read != begin { read = begin }
            stopSettling()
            return
        }
        if hiding {
            forget()
        } else if switchAwaitingReport {
            switchAwaitingReport = false
            if DuoPosture.keyboardLookIsOff(lastLook: lastLook, begin: begin) {
                looksOff = true
                #if DEBUG
                print("keyboard: looks are off: UIKit put the keyboard left at \(Self.describe(begin)), the last look at \(Self.describe(lastLook))")
                #endif
            }
        }
        let wasUp = frame != nil
        let update = {
            if now != self.frame { self.frame = now }
            if !hiding {
                let did = note.name == UIResponder.keyboardDidShowNotification || note.name == UIResponder.keyboardDidChangeFrameNotification
                let kind: DuoPosture.KeyboardChange = duration > 0 ? (did ? .animated : .animating(duration)) : .other
                let coming = !wasUp
                if coming { self.cause = .show; self.causeBefore = nil }
                self.change(coming ? "the keyboard coming" : "a report Sill did not provoke", up: now != nil, kind: kind,
                            predict: coming)
            }
        }
        #if DEBUG
        if now != frame { print("keyboard frame: " + (now.map { "top \(Self.points($0.minY)), \(Self.points($0.height)) pt tall" } ?? "none")) }
        #endif
        // Inside the keyboard's own animation: its frame, and a look made with it (the row comes with the keyboard).
        if duration > 0 {
            withAnimation(.easeOut(duration: duration)) { update() }
        } else {
            update()
        }
    }

    #if DEBUG
    private static func points(_ value: CGFloat) -> String {
        abs(value - value.rounded()) < 0.01 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)
    }

    static func describe(_ rect: CGRect?) -> String {
        guard let rect else { return "none" }
        return "\(points(rect.minX)),\(points(rect.minY)) \(points(rect.width))×\(points(rect.height))"
    }
    #endif
}

struct InputOverlay: UIViewRepresentable {
    let videoSize: CGSize
    let send: (InputEvent) -> Void
    /// `StreamClient.setOwnPointer`; see `InputOverlayView.setOwnPointer`.
    let setOwnPointer: (CGPoint?, PointerPresence.Origin) -> Void
    let proxy: InputOverlayProxy
    /// The person's own keyboard is up (the proxy's `onOwnChange`): never the hardware keyboard's hold.
    @Binding var isKeyboardShown: Bool
    var latchedModifiers: KeyModifiers = []
    var lockedModifiers: KeyModifiers = []
    var onModifiersConsumed: () -> Void = {}
    /// `StreamClient.sendGesture`; see `InputOverlayView.sendGesture`.
    var sendGesture: (TrackpadGestures.Gesture, Int) -> Bool = { _, _ in false }
    /// `StreamClient.penLink`; see `InputOverlayView.pen`.
    var pen = PenLink()
    /// Whether the session's Mac repeats a held key (`StreamClient.hostKeyRepeat`); see
    /// `InputOverlayView.macRepeatsKeys`.
    var macRepeatsKeys: () -> Bool = { false }
    /// Whether the session's Mac takes a two-finger pinch and turn (`StreamClient.hostPinch`); see
    /// `InputOverlayView.macTakesPinch`. Before `readZoom`, so the stream screens' calls end as they did.
    var macTakesPinch: () -> Bool = { false }
    /// Whether the session's Mac has the ISO keyboards' two extra keys (ISOKeys.macHasThem of
    /// `StreamClient.hostKeyRepeat`); see `InputOverlayView.macHasISOKeys`.
    var macHasISOKeys: () -> Bool = { false }
    /// The picture's zoom, kept by the stream screen (its StreamZoomModel, which ZoomedStreamView draws):
    /// read for every touch, written while two fingers pinch or move the picture. Nil keeps it in the
    /// view.
    var readZoom: (() -> StreamZoom)? = nil
    var writeZoom: ((StreamZoom) -> Void)? = nil
    /// `InputOverlayView.fillPan`: the landscape screen's, where the picture fills the pane.
    var fillPan: (() -> PicturePan?)? = nil
    var captureInputSender: (() -> (InputEvent) -> Void)? = nil
    /// `InputOverlayView.titleBarHit`, `macTakesGlobe` and `requestScreenshot`: the Mac's parity parts (MacParity).
    var titleBarHit: (Double, Double) -> Bool = { _, _ in false }
    var macTakesGlobe: () -> Bool = { false }
    var requestScreenshot: () -> Bool = { false }
    /// `InputOverlayView.magnifierOn`: the iPad's magnifier (`StreamClient.macMagnifier`).
    var magnifierOn: () -> Bool = { false }
    /// `InputOverlayView.onHeld`: `StreamClient.pictureHeld`, where the picture fills the pane.
    var onHeld: ((Bool) -> Void)? = nil

    func makeUIView(context: Context) -> InputOverlayView {
        let view = InputOverlayView(frame: .zero)
        view.keyboardProxy = proxy
        proxy.made(view)
        return view
    }

    func updateUIView(_ uiView: InputOverlayView, context: Context) {
        uiView.videoSize = videoSize
        uiView.send = send
        uiView.captureInputSender = captureInputSender
        uiView.setOwnPointer = setOwnPointer
        uiView.lockedModifiers = lockedModifiers
        uiView.latchedModifiers = latchedModifiers
        uiView.sendGesture = sendGesture
        uiView.pen = pen
        uiView.macRepeatsKeys = macRepeatsKeys
        uiView.macHasISOKeys = macHasISOKeys
        uiView.readZoom = readZoom
        uiView.writeZoom = writeZoom
        uiView.fillPan = fillPan
        uiView.titleBarHit = titleBarHit
        uiView.macTakesGlobe = macTakesGlobe
        uiView.requestScreenshot = requestScreenshot
        uiView.macTakesPinch = macTakesPinch
        uiView.magnifierOn = magnifierOn
        uiView.onHeld = onHeld
        // Called straight from a UIKit text-input callback, never from inside a SwiftUI update,
        // so writing the binding here needs no hop.
        uiView.onModifiersConsumed = onModifiersConsumed
        proxy.onOwnChange = { shown in
            // Hops to the next runloop turn: resigning can happen inside a SwiftUI update
            // (a teardown, say), and writing the binding there is a "modifying state during
            // view update" warning waiting to happen.
            DispatchQueue.main.async { isKeyboardShown = shown }
        }
    }
}

// MARK: - The Mac's pinch and turn, as they go out

extension MacPinchSent {
    /// One step of the Mac's pinch or turn from `source` (PinchRouting's MacPinchSent, which keeps what is open), as
    /// the wire's event (`InputEvent.magnify`, `.rotate`), or nil when nothing goes: a began needs a place (a frame
    /// fraction, from `place`: nil when there is nowhere, and then nothing goes) unless `source` has a gesture open,
    /// whose place it joins; a change or an end goes only while its began is out, at its place. For the picture's
    /// input view and for a trackpad of Sill's own alike.
    mutating func event(_ kind: Kind, _ phase: StreamZoom.Stroke.MacStep.Phase, _ value: Double, from source: Source,
                        at place: () -> (x: Double, y: Double)?) -> InputEvent? {
        let at: (x: Double, y: Double)
        switch phase {
        case .began:
            guard let p = self.place(source) ?? place() else { return nil }
            at = p
            began(kind, source, at: p)
        case .changed:
            guard let p = self.at(kind, source) else { return nil }
            at = p
        case .ended:
            guard let p = self.at(kind, source) else { return nil }
            at = p
            ended(kind)
        }
        let wire: PinchPhase = phase == .began ? .began : phase == .changed ? .changed : .ended
        switch kind {
        case .magnify: return .magnify(wire, x: at.x, y: at.y, amount: value)
        case .rotate: return .rotate(wire, x: at.x, y: at.y, degrees: value)
        }
    }
}

// MARK: - Stroke observer

/// Feeds a surface's `TrackpadGestures` with every direct touch, so a stroke that has three fingers
/// down before any has moved sends the Mac nothing but its gesture, if it makes one
/// (docs/trackpad-gestures-plan.md §6.2). One on each glass surface: the portrait trackpad and the
/// stream. The stream's also hands each touch on (`onTouch`), for who two fingers belong to: the Mac's
/// scroll or the picture's zoom (StreamZoom.Stroke).
///
/// An observer, not the view's own touch callbacks: the pans, taps and long presses cancel the
/// view's touches as they recognize, after which the view hears no more of the stroke. This one sees
/// every direct touch and never recognizes (it stays possible, so UIKit ends it with the last
/// finger), takes none (`cancelsTouchesInView` off), delays none, can neither prevent another
/// recognizer nor be prevented by one, and is its own delegate so it runs beside all of them.
/// Only direct touches are fingers: a Pencil is the mouse, and a Magic Keyboard trackpad's click is
/// one indirect touch. Those only end a finished stroke's silence (`otherTouch`), since the
/// portrait trackpad's recognizers take them too.
final class StrokeObserver: UIGestureRecognizer, UIGestureRecognizerDelegate, WatchesTouchesOnly {
    private var strokes = TrackpadGestures()
    /// From three fingers down until the next stroke's first touch: the surface sends nothing.
    var silent: Bool { strokes.silent }
    /// A button the surface pressed is held (the trackpad's press-and-hold drag); asked as each
    /// finger lands, and no stroke goes silent while it is (its button must still come up).
    var holding: () -> Bool = { false }
    /// The stroke just went silent: close what it had opened (a scroll).
    var onSilenced: () -> Void = {}
    /// The decision, at the first lift of a finger that armed the stroke: the gesture and its
    /// fingers, 3 or 4.
    var onGesture: (TrackpadGestures.Gesture, Int) -> Void = { _, _ in }
    /// When the first finger of the finger stroke under way, or the last one, landed (a touch's
    /// clock): what a resting palm is judged by (PenStrokes.Palm).
    private(set) var strokeBeganAt: TimeInterval = 0
    /// A direct touch of the stroke, by its number, in the view's points: after the gestures' own look
    /// at it (and after `onSilenced`, for the finger that silences the stroke). The picture's zoom
    /// decides who a stroke belongs to from these (InputOverlayView, StreamZoom.Stroke).
    enum Touch {
        /// A touch event's moves together, each touch's number to where it is now.
        case down(Int, CGPoint), moved([Int: CGPoint]), up(Int), cancelled(Int)
    }
    var onTouch: (Touch) -> Void = { _ in }
    /// Each touch of the stroke, numbered as it lands.
    private var ids: [ObjectIdentifier: Int] = [:]
    private var nextID = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// Several touches of one event in a fixed order (by where they are), so the same touches always
    /// make the same stroke.
    private func ordered(_ touches: Set<UITouch>) -> [UITouch] {
        touches.sorted { a, b in
            let p = a.location(in: view), q = b.location(in: view)
            return p.x != q.x ? p.x < q.x : p.y < q.y
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in ordered(touches) {
            guard touch.type == .direct else { strokes.otherTouch(); continue }
            if ids.isEmpty { strokeBeganAt = touch.timestamp }
            let id = nextID
            nextID += 1
            ids[ObjectIdentifier(touch)] = id
            let point = touch.location(in: view)
            if strokes.down(id, at: point, time: touch.timestamp, holding: holding()) == .silenced { onSilenced() }
            onTouch(.down(id, point))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        var moves: [Int: CGPoint] = [:]
        for touch in ordered(touches) {
            guard let id = ids[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: view)
            strokes.moved(id, to: point, time: touch.timestamp)
            moves[id] = point
        }
        if !moves.isEmpty { onTouch(.moved(moves)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in ordered(touches) {
            guard let id = ids.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if case .gesture(let gesture, let fingers) = strokes.up(id, at: touch.location(in: view), time: touch.timestamp) {
                onGesture(gesture, fingers)
            }
            onTouch(.up(id))
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in ordered(touches) {
            guard let id = ids.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            strokes.cancelled(id)
            onTouch(.cancelled(id))
        }
    }

    /// UIKit ends the observer with the stroke's last finger, after its touches have ended. A touch
    /// it never heard end (the observer ended early) counts as cancelled, so the next stroke starts
    /// clean and this one decides nothing more.
    override func reset() {
        super.reset()
        for id in ids.values.sorted() {
            strokes.cancelled(id)
            onTouch(.cancelled(id))
        }
        ids.removeAll()
    }
}

// MARK: - Scroll momentum

/// The coast after a flicked scroll, generated here because the Mac will not make one: macOS adds
/// momentum in its trackpad driver, below the point where injected CGEvents enter, so a synthetic
/// gesture that ends simply stops. After a fast enough lift this emits one delta per display frame,
/// starting at the lift-off velocity and decaying exponentially, until the step is too small to
/// matter or `stop()` is called (a new touch).
///
/// Steps are in the owner's view points; the owner converts them to frame fractions exactly as it
/// does live pan deltas and brackets the run with `.momentumBegan` / `.momentumEnded` via the
/// callbacks. One run at a time: `start` stops any run still going (firing its end) first, and
/// `stop` always fires the end of a run that was going, so the host never sees an unclosed coast.
///
/// Main thread only (display link and gesture callbacks).
final class ScrollMomentum: NSObject {
    /// Lift-off speed, in points per second, below which a pan just stops. Anything slower is a
    /// placement, not a flick — roughly where UIScrollView's own coast stops being noticeable.
    private static let minimumSpeed: CGFloat = 150
    /// The rate the decay is defined at, and the rate the link is pinned to: a 120 Hz display
    /// would otherwise double the message rate for no visible gain on a 60 fps stream.
    private static let tickRate: Double = 60
    /// Velocity kept per 1/60 s tick. An iPad (build 113): iOS's normal deceleration, 0.998 a millisecond
    /// (TouchHold.momentumDecayPerMillisecond, the touch reference's row 9), ≈ 0.967 a tick. An iPhone, as before:
    /// At 0.96 a coast travels ≈ 0.42 s × lift-off speed, and a
    /// typical 1000–3000 pt/s flick coasts for ~1.6–2.1 s before `stopBelow` (a gentle 300 pt/s
    /// one for ~1.1 s), inside the 1.5–2.5 s tail of a Mac trackpad. By the same arithmetic 0.95
    /// gives ~1.3–1.7 s, short of it, and 0.97 ~2.2–2.8 s, past it. Tune here after trying it.
    private static let decayPerTick: Double = UIDevice.current.userInterfaceIdiom == .pad
        ? TouchHold.decayPerTick(rate: tickRate) : 0.96
    /// Stop once a tick would move less than this many points: past here the tail is invisible,
    /// and still sending it would only hold the Mac's gesture open.
    private static let stopBelow: Double = 0.3

    private var link: CADisplayLink?
    /// Points per second, decaying.
    private var velocity = CGPoint.zero
    private var lastTimestamp: CFTimeInterval = 0
    private var onStep: ((CGPoint) -> Void)?
    private var onEnd: (() -> Void)?

    /// Starts a coast if `velocity` (points per second, from the pan recognizer) is a flick, and
    /// does nothing otherwise. `onBegin` and the first step fire straight away, so the momentum
    /// follows the gesture's end without waiting a frame, as a real trackpad's does.
    func start(velocity: CGPoint, onBegin: () -> Void,
               onStep: @escaping (CGPoint) -> Void, onEnd: @escaping () -> Void) {
        stop()
        guard hypot(velocity.x, velocity.y) > Self.minimumSpeed else { return }
        self.velocity = velocity
        self.onStep = onStep
        self.onEnd = onEnd
        onBegin()
        let tick = 1 / Self.tickRate
        onStep(CGPoint(x: velocity.x * tick, y: velocity.y * tick))

        // The link retains this object until it is invalidated, which `stop` always does, and a
        // run always ends on its own within a few seconds.
        let link = CADisplayLink(target: self, selector: #selector(advance))
        let rate = Float(Self.tickRate)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = CACurrentMediaTime()
    }

    /// Ends the run in progress, if any, firing its `onEnd`. Safe to call at any time.
    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        let end = onEnd
        onStep = nil
        onEnd = nil
        end?()
    }

    @objc private func advance(_ link: CADisplayLink) {
        // Real elapsed time rather than an assumed 1/60 s, so a skipped frame does not slow the
        // coast; clamped so a long stall (the app switcher) cannot turn into one big jump.
        let now = link.targetTimestamp
        let dt = min(now - lastTimestamp, 0.1)
        guard dt > 0 else { return }
        lastTimestamp = now

        let decay = CGFloat(pow(Self.decayPerTick, dt * Self.tickRate))
        velocity.x *= decay
        velocity.y *= decay
        // The stop rule is per 60 Hz tick whatever the actual frame interval was.
        guard Double(hypot(velocity.x, velocity.y)) / Self.tickRate >= Self.stopBelow else {
            stop()
            return
        }
        onStep?(CGPoint(x: velocity.x * dt, y: velocity.y * dt))
    }
}

/// The notice's label, with room around its words.
private final class PaddedNoticeLabel: UILabel {
    private let inset = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let s = super.sizeThatFits(CGSize(width: size.width - inset.left - inset.right, height: size.height))
        return CGSize(width: s.width + inset.left + inset.right, height: s.height + inset.top + inset.bottom)
    }
}
