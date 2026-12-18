import SwiftUI
import UIKit

// Full screen's glue (docs/full-screen-plan.md): the swipe in's recognizer on the window (RevealEdgePan.swift)
// and the pointer's dwell at the left edge, whether Sill's window covers the screen, the shake, the hint, and
// the hidden picture as one element for VoiceOver, Switch Control and Voice Control. The rules are
// FullScreenPolicy.swift's; StreamScreen owns the state (`chrome`) and PortraitStreamScreen draws its part.

// MARK: - The window's edges

/// A view with no size and no touch that puts full screen's recognizers on its window, as TouchWatcher puts
/// the tour's: the swipe in from the left edge and a hover that sees the iPad's pointer held at the left edge,
/// both only while the interface is hidden (`hidden`): while it shows, neither listens and no touch waits for
/// either. It also says whether the window covers the screen, as it joins a window and at every layout (a
/// Stage Manager window resized, Split View): FullScreenPolicy.offered.
struct FullScreenEdges: UIViewRepresentable {
    var hidden: Bool
    /// The swipe in: `.began`, `.changed` with the finger's travel, `.ended` or `.cancelled` with its travel
    /// and speed (points, points a second, rightward).
    var onReveal: (UIGestureRecognizer.State, CGFloat, CGFloat, CGFloat) -> Void
    /// The pointer stayed at the left edge (EdgeDwell).
    var onDwell: () -> Void
    /// The device was shaken while this window was key (UIKit hands a shake to the key window's responders).
    var onShake: () -> Void
    /// Whether the window covers the screen.
    var onCoverage: (Bool) -> Void
    /// The window's safe area, as it changes (the swipe in's preview lands where the shown layout will be,
    /// the status bar's room included).
    var onInsets: (UIEdgeInsets) -> Void = { _ in }
    /// The scene asks for pointer lock (PointerLockPolicy.wants), on its window's root view controller
    /// (PointerLockRoot).
    var pointerLock = false
    /// Whether the system has locked the pointer to this window's scene, said when it changes.
    var onPointerLocked: (Bool) -> Void = { _ in }
    /// An iPad: Sill's menu comes and goes by two fingers from the top (MenuSwipePan, TwoFingerMenuSwipe), and the
    /// left edge's swipe in and pointer dwell are off (that edge is Stage Manager's). False keeps the iPhone's.
    var onIPad = false
    /// While the iPad's two-finger stroke may run (the menu away, or shown with nothing open over it), and what its
    /// rule weighs as a stroke lands.
    var menuSwipeArmed = false
    var menuContext: () -> (level: ChromeLevel, hideAllowed: Bool, panelOpen: Bool, topInset: Double) = { (.shown, false, true, 0) }
    /// The two-finger stroke finished: `.open` or `.close`.
    var onMenuSwipe: (TwoFingerMenuSwipe.Verdict) -> Void = { _ in }

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.reveal.isEnabled = hidden && !onIPad
        anchor.hover.isEnabled = hidden && !onIPad
        anchor.dwellArmed = hidden && !onIPad
        anchor.menuSwipe.isEnabled = onIPad && menuSwipeArmed
        anchor.menuSwipe.context = menuContext
        anchor.onMenuSwipe = onMenuSwipe
        anchor.onReveal = onReveal
        anchor.onDwell = onDwell
        anchor.onShake = onShake
        anchor.onCoverage = onCoverage
        anchor.onInsets = onInsets
        anchor.onPointerLocked = onPointerLocked
        anchor.wantsLock = pointerLock
        anchor.reportCoverage()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        let reveal = RevealEdgePan(target: nil, action: nil)
        let hover = UIHoverGestureRecognizer(target: nil, action: nil)
        let menuSwipe = MenuSwipePan(target: nil, action: nil)
        var onMenuSwipe: (TwoFingerMenuSwipe.Verdict) -> Void = { _ in }
        var dwellArmed = false {
            didSet {
                guard dwellArmed != oldValue, !dwellArmed else { return }
                dwell.ended()
                dwellCheck?.invalidate()
                dwellCheck = nil
            }
        }
        var onReveal: (UIGestureRecognizer.State, CGFloat, CGFloat, CGFloat) -> Void = { _, _, _, _ in }
        var onDwell: () -> Void = {}
        var onShake: () -> Void = {}
        var onCoverage: (Bool) -> Void = { _ in }
        var onInsets: (UIEdgeInsets) -> Void = { _ in }
        var onPointerLocked: (Bool) -> Void = { _ in }
        var wantsLock = false {
            didSet { if wantsLock != oldValue { applyLock() } }
        }
        private var locked: Bool?
        private var lockChanges: NSObjectProtocol?
        private var insets: UIEdgeInsets?
        private var shakes: NSObjectProtocol?
        private var dwell = EdgeDwell()
        private var dwellCheck: Timer?
        private var covers: Bool?
        private weak var host: UIWindow?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            reveal.addTarget(self, action: #selector(revealChanged))
            reveal.isEnabled = false
            hover.addTarget(self, action: #selector(hovered))
            hover.isEnabled = false
            hover.delegate = self
            menuSwipe.addTarget(self, action: #selector(menuSwiped))
            menuSwipe.isEnabled = false
            // A shake reaches the window it was given to (UIWindow.motionEnded, below): this one's only.
            shakes = NotificationCenter.default.addObserver(forName: .sillDeviceShaken, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = self.window, note.object as? UIWindow === window else { return }
                self.onShake()
            }
            lockChanges = NotificationCenter.default.addObserver(forName: UIPointerLockState.didChangeNotification, object: nil,
                                                                 queue: .main) { [weak self] _ in self?.reportLock() }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        deinit {
            if let shakes { NotificationCenter.default.removeObserver(shakes) }
            if let lockChanges { NotificationCenter.default.removeObserver(lockChanges) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { detach(); return }
            reportCoverage()
            guard host !== window else { return }
            detach()
            window.addGestureRecognizer(reveal)
            window.addGestureRecognizer(hover)
            window.addGestureRecognizer(menuSwipe)
            host = window
            applyLock()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportCoverage()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportCoverage()
        }

        func detach() {
            if let host { PointerLockRoot.set(false, on: host) }
            reportLock()
            for recognizer in [reveal, hover, menuSwipe] as [UIGestureRecognizer] { host?.removeGestureRecognizer(recognizer) }
            host = nil
            dwellCheck?.invalidate()
            dwellCheck = nil
        }

        /// Whether the window covers its screen, and its safe area, each said when it changes.
        func reportCoverage() {
            guard let window, let screen = window.windowScene?.screen else { return }
            if window.safeAreaInsets != insets {
                insets = window.safeAreaInsets
                let report = onInsets, now = window.safeAreaInsets
                DispatchQueue.main.async { report(now) }
            }
            let frame = window.convert(window.bounds, to: screen.coordinateSpace)
            let now = FullScreenPolicy.offered(window: frame, screen: screen.bounds)
            guard now != covers else { return }
            covers = now
            #if DEBUG
            // Each change, with the frames that made it: on the first build Noah's iPad brought the controls back
            // by itself three times, a narrower window each time (docs/full-screen-plan.md, "The window").
            print(String(format: "full screen: Sill's window %@ the screen: the window %.0f×%.0f at %.0f,%.0f on a screen %.0f×%.0f",
                         now ? "fills" : "does not fill", frame.width, frame.height, frame.minX, frame.minY,
                         screen.bounds.width, screen.bounds.height))
            #endif
            let report = onCoverage
            DispatchQueue.main.async { report(now) }
        }

        /// The preference on this window's scene, then what the system made of it.
        private func applyLock() {
            guard let window else { return }
            PointerLockRoot.set(wantsLock, on: window)
            reportLock()
        }

        /// Whether the pointer is locked to this window's scene now (false off a window), said when it changes.
        private func reportLock() {
            let now = PointerLockRoot.isLocked(window) && wantsLock
            guard now != locked else { return }
            locked = now
            #if DEBUG
            print("pointer lock: \(now ? "locked" : "not locked")" + (wantsLock && !now ? " (asked for; the system has not locked it)" : ""))
            #endif
            let report = onPointerLocked
            DispatchQueue.main.async { report(now) }
        }

        /// The two-finger stroke's lift: the menu comes or goes past its distance or at a flick (TwoFingerMenuSwipe).
        @objc private func menuSwiped() {
            guard menuSwipe.state == .ended else { return }
            let travel = Double(menuSwipe.translation(in: window).y), speed = Double(menuSwipe.velocity(in: window).y)
            let verdict = menuSwipe.verdict
            #if DEBUG
            print(String(format: "menu swipe: lifted after %.0f pt at %.0f pt/s: %@", travel, speed,
                         TwoFingerMenuSwipe.completes(verdict, travel: travel, velocity: speed) ? "done" : "springs back"))
            #endif
            if TwoFingerMenuSwipe.completes(verdict, travel: travel, velocity: speed) { onMenuSwipe(verdict) }
        }

        @objc private func revealChanged() {
            let travel = reveal.translation(in: window).x
            let speed = reveal.velocity(in: window).x
            onReveal(reveal.state, travel, speed, window?.bounds.width ?? 0)
        }

        // The pointer at the left edge (EdgeDwell): hovering only, a Pencil never.
        @objc private func hovered() {
            guard dwellArmed, let window else { return }
            switch hover.state {
            case .began, .changed:
                let pencil = hover.zOffset > 0 || hover.altitudeAngle > 0
                let x = Double(hover.location(in: window).x)
                if dwell.hover(x: x, t: ProcessInfo.processInfo.systemUptime, pencil: pencil) {
                    onDwell()
                } else if dwell.since != nil, !dwell.fired, dwellCheck == nil {
                    // A pointer held still sends nothing more: look again when the dwell has run.
                    dwellCheck = Timer.scheduledTimer(withTimeInterval: EdgeDwell.dwell + 0.01, repeats: false) { [weak self] _ in
                        guard let self else { return }
                        self.dwellCheck = nil
                        if self.dwellArmed, self.dwell.check(t: ProcessInfo.processInfo.systemUptime) { self.onDwell() }
                    }
                }
            default:
                dwell.ended()
                dwellCheck?.invalidate()
                dwellCheck = nil
            }
        }

        // The hover only watches: beside the picture's own hover, never in its way.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    }
}

/// The safe area the harness's fake screen stands for (ContentView's LayoutHarness, DEBUG): full screen measures
/// its room by it there (StreamScreen's `deviceInsets`), as on a device by the window's. Nil on a device.
struct HarnessSafeAreaKey: EnvironmentKey {
    static let defaultValue: EdgeInsets? = nil
}

extension EnvironmentValues {
    var harnessSafeArea: EdgeInsets? {
        get { self[HarnessSafeAreaKey.self] }
        set { self[HarnessSafeAreaKey.self] = newValue }
    }
}

// MARK: - The system's own overlays

/// While hidden: no status bar, the home indicator fades (`persistentSystemOverlays`, UIKit's
/// prefersHomeIndicatorAutoHidden), and iPadOS's own left-edge gesture (Stage Manager's recent apps) waits for
/// a second swipe (`defersSystemGestures`, UIKit's preferredScreenEdgesDeferringSystemGestures), so the first is
/// Sill's swipe in; asked for only then. The status bar's preference in a background, as `duoStatusBar` puts
/// its own, so that hiding and showing it never rebuilds the screen's views.
struct FullScreenSystem: ViewModifier {
    let hidden: Bool
    /// An iPad has no swipe in from the left edge (that edge is Stage Manager's); its top edge is Sill's menu and the
    /// Mac's menu bar, its bottom edge the Mac's Dock (FullScreenPolicy.deferredEdges).
    var onIPad = false

    private var deferred: Edge.Set {
        let edges = FullScreenPolicy.deferredEdges(hidden: hidden, onIPad: onIPad)
        return Edge.Set().union(edges.contains(.leading) ? .leading : []).union(edges.contains(.top) ? .top : [])
            .union(edges.contains(.bottom) ? .bottom : [])
    }

    func body(content: Content) -> some View {
        content
            .background { if hidden { Color.clear.statusBarHidden(true) } }
            .persistentSystemOverlays(hidden ? .hidden : .automatic)
            .defersSystemGestures(on: deferred)
    }
}

// MARK: - The window held at the screen's size

/// SceneSizeLock on the stream screen's window scene (build 114): the screen's size as the scene's minimum and
/// maximum while it locks, read again at every layout (a turn, a display change), and the system's own limits,
/// as first read, back when it no longer locks or the stream screen goes (a disconnect).
struct SceneSizeLockApplier: UIViewRepresentable {
    let situation: SceneSizeLock.Situation

    func makeUIView(context: Context) -> SceneSizeLockView {
        let view = SceneSizeLockView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SceneSizeLockView, context: Context) { view.situation = situation }

    static func dismantleUIView(_ view: SceneSizeLockView, coordinator: ()) { view.release() }
}

final class SceneSizeLockView: UIView {
    var situation = SceneSizeLock.Situation(onIPad: false, mainScene: false, externalScreen: false, connected: false) {
        didSet { if situation != oldValue { apply() } }
    }
    private weak var scene: UIWindowScene?
    private var released: SceneSizeLock.Limits?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { release() } else { apply() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply()
    }

    private func apply() {
        guard let scene = window?.windowScene, let restrictions = scene.sizeRestrictions else { return }
        if self.scene !== scene { release(); self.scene = scene }
        let current = SceneSizeLock.Limits(minimum: restrictions.minimumSize, maximum: restrictions.maximumSize)
        let system = released ?? current
        released = system
        let target = SceneSizeLock.limits(situation, screen: scene.screen.bounds.size, released: system)
        guard target != current else { return }
        // The limit that widens goes first, so the other never crosses it on the way.
        if target != system {
            restrictions.maximumSize = target.maximum
            restrictions.minimumSize = target.minimum
        } else {
            restrictions.minimumSize = target.minimum
            restrictions.maximumSize = target.maximum
        }
        print("scene size: " + (target == system ? "the system's limits back" : "held at \(Int(target.minimum.width))×\(Int(target.minimum.height))"))
    }

    func release() {
        defer { scene = nil; released = nil }
        guard let scene, let released, let restrictions = scene.sizeRestrictions else { return }
        let current = SceneSizeLock.Limits(minimum: restrictions.minimumSize, maximum: restrictions.maximumSize)
        guard current != released else { return }
        restrictions.minimumSize = released.minimum
        restrictions.maximumSize = released.maximum
        print("scene size: the system's limits back")
    }
}

// MARK: - The shake

extension Notification.Name {
    /// The device was shaken (UIKit's motion event, from the window: `UIWindow.motionEnded`).
    static let sillDeviceShaken = Notification.Name("SillDeviceShaken")
}

/// UIKit hands a shake to the first responder (the stream's input view, while a keyboard holds it), which
/// passes it up its responder chain to the window, or straight to the key window when nothing is first
/// responder: here, then, it is seen either way, and passed on as UIKit would (its next responder). While the
/// interface is hidden the stream screen turns iOS's Shake to Undo off for the app
/// (`applicationSupportsShakeToEdit`), so the shake brings Sill's controls back and never an Undo alert.
extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { NotificationCenter.default.post(name: .sillDeviceShaken, object: self) }
        super.motionEnded(motion, with: event)
    }
}

// MARK: - The hint

/// As the interface hides, the first few times (FullScreenPolicy.showsHint): how to bring it back, by the left
/// edge where the swipe starts, for `hintSeconds`, then it fades. It takes no touch; VoiceOver hears it as an
/// announcement every time instead (StreamScreen), so it is hidden from it here.
struct FullScreenHint: View {
    /// An iPad: two fingers from the top (TwoFingerMenuSwipe), not the left edge.
    var onIPad = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                Capsule().fill(Palette.accent).frame(width: 3, height: 22)
                Image(systemName: onIPad ? "chevron.down" : "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(FullScreenPolicy.Copy.hintTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text(FullScreenPolicy.Copy.hint(onIPad: onIPad))
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.bar.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .frame(maxWidth: 340, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The hidden picture for assistive technologies

/// While hidden, the picture is the only thing on the screen, and the stream's input view is not an element
/// (it would read as an unlabeled text field): one element over it, named for the Mac, whose activation, its
/// Show Controls action and VoiceOver's escape gesture bring the controls back, and which Voice Control knows
/// as "Show Controls". It takes no touch. While the controls show it is hidden from every assistive
/// technology, and the screen reads as before.
struct HiddenPictureElement: View {
    let hidden: Bool
    let mac: String
    let show: () -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(FullScreenPolicy.Copy.pictureLabel(mac: mac))
            .accessibilityAddTraits(.isButton)
            .accessibilityInputLabels(FullScreenPolicy.Copy.inputLabels)
            .accessibilityAction { show() }
            .accessibilityAction(named: FullScreenPolicy.Copy.action) { show() }
            .accessibilityAction(.escape) { show() }
            .accessibilityHidden(!hidden)
    }
}

// MARK: - DEBUG

#if DEBUG
/// The harness's full screen (ContentView's contract): `-SillFullScreen 1` hidden from the start (in the mock
/// and live), `-SillFullScreenReveal P` with it, the swipe in caught at P of the way (0…1) for a photo,
/// `-SillFullScreenHint 1` the hint every time it hides (`hold`: and kept up, for a photo),
/// `-SillFullScreenRoom screen|housing|safe` where the hidden picture goes (FullScreenPolicy.Room),
/// `-SillFullScreenToggle <s>[,<s>…]` hidden or shown at those seconds after the stream screen shows (as
/// Settings › Full Screen and the swipe in do), `-SillFullScreenSwipe <s>[,<s>…]` a swipe in from the left edge
/// played at those seconds (its progress in steps, then its lift), `-SillFullScreenTakeBack <s>[,<s>…]` one taken
/// back (in 60 % of the width, then lifted moving back: it springs back), `-SillRevealSlow F` the swipe in's own
/// animations F times slower (photos mid-way), and `-SillShakeAt <s>[,<s>…]` a shake (the
/// window's notification) at those seconds.
struct FullScreenDebug {
    enum Hint { case off, every, hold }
    var startHidden = false
    var reveal: CGFloat? = nil
    var hint: Hint = .off
    var room: FullScreenPolicy.Room? = nil
    var toggles: [Double] = []
    var swipes: [Double] = []
    var takeBacks: [Double] = []
    var shakes: [Double] = []
    /// The swipe in's own animations (its landing, its spring back) this many times slower, for photos of them
    /// mid-way (`-SillRevealSlow`; 1 to 50).
    var slow: Double = 1

    static let current: FullScreenDebug = {
        let d = UserDefaults.standard
        func seconds(_ key: String) -> [Double] {
            (d.string(forKey: key) ?? "").split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 >= 0 }
        }
        var debug = FullScreenDebug()
        debug.startHidden = d.bool(forKey: "SillFullScreen")
        if let raw = d.string(forKey: "SillFullScreenReveal"), let p = Double(raw) { debug.reveal = CGFloat(min(max(p, 0), 1)) }
        switch d.string(forKey: "SillFullScreenHint") {
        case "hold"?: debug.hint = .hold
        case let v? where v != "0": debug.hint = .every
        default: break
        }
        debug.room = d.string(forKey: "SillFullScreenRoom").flatMap(FullScreenPolicy.Room.init(rawValue:))
        debug.toggles = seconds("SillFullScreenToggle")
        debug.swipes = seconds("SillFullScreenSwipe")
        debug.takeBacks = seconds("SillFullScreenTakeBack")
        debug.shakes = seconds("SillShakeAt")
        if let raw = d.string(forKey: "SillRevealSlow"), let f = Double(raw) { debug.slow = min(max(f, 1), 50) }
        return debug
    }()
}
#endif
