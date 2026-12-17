import GameController
import StreamProtocol
import UIKit

// Pointer lock's glue (docs/ccr-ipad-mac-parity-plan.md, P2; the rules are PointerLockPolicy.swift's): the scene's
// preference on SwiftUI's own root view controller, and the locked trackpad or mouse read through GameController.

// MARK: - The scene's preference

/// The app is a SwiftUI `WindowGroup`, so the view controller UIKit asks for `prefersPointerLocked` (the window's
/// root) is SwiftUI's hosting controller, not one of Sill's. Its class gets this one getter, answered per instance from
/// `wanting`: the scene whose screen asks for the lock says so with `set(_:on:)`. Everything else about the hosting
/// controller stays SwiftUI's. The alternative, a UIKit scene delegate with a hosting controller subclass at the root,
/// would replace the whole scene lifecycle every scene of the app (the external display's, the second scene) rides on.
enum PointerLockRoot {
    private static var wanting = Set<ObjectIdentifier>()
    private static var patched = Set<ObjectIdentifier>()

    /// Whether `window`'s scene asks for the lock now. UIKit is told at each change.
    static func set(_ wants: Bool, on window: UIWindow) {
        guard let root = window.rootViewController else { return }
        patch(type(of: root))
        let id = ObjectIdentifier(root)
        let changed = wants ? wanting.insert(id).inserted : wanting.remove(id) != nil
        if changed { root.setNeedsUpdateOfPrefersPointerLocked() }
    }

    /// Whether the system has locked the pointer to `window`'s scene (it may refuse: Split View, Stage Manager).
    static func isLocked(_ window: UIWindow?) -> Bool {
        window?.windowScene?.pointerLockState?.isLocked == true
    }

    private static func patch(_ cls: AnyClass) {
        guard patched.insert(ObjectIdentifier(cls)).inserted else { return }
        let getter: @convention(block) (UIViewController) -> Bool = { vc in
            PointerLockRoot.wanting.contains(ObjectIdentifier(vc))
        }
        class_replaceMethod(cls, #selector(getter: UIViewController.prefersPointerLocked),
                            imp_implementationWithBlock(getter), "B@:")
    }
}

// MARK: - The locked trackpad or mouse

/// While the pointer is locked iPadOS draws no pointer and sends no hover; the trackpad's or mouse's motion, buttons and
/// scroll come from `GCMouse`. The motion goes through the on-screen trackpad's cursor (PadCursor: it carries on from
/// the feed's anchor, catches up when the Mac moved the pointer, stops at the edges), so the Mac's pointer, this
/// device's own sprite and the filling picture's follow (StreamClient.followPictureCursor) move as one. Main thread
/// (GameController's handlers run on the main queue by default).
final class LockedMouse {
    var send: (InputEvent) -> Void = { _ in }
    /// Whether new input may go now (the input view's `remoteInputAllowed`); an up always goes.
    var allowed: () -> Bool = { true }
    var feed: () -> (anchor: CGPoint?, reseeds: Int) = { (nil, 0) }
    /// The drawn picture's size in points (PictureFit.rect, the fill's included).
    var pictureSize: () -> CGSize = { .zero }
    /// This device's own pointer for the sprite.
    var setPointer: (CGPoint) -> Void = { _ in }
    /// GCMouse's scroll as one gesture (LockedScroll), for the input view's scroll path (`lockedMouseScrolled`),
    /// which weighs it against UIKit's own scroll (LockedScrollPath) and adds the coast.
    var scroll: (LockedScroll.Step) -> Void = { _ in }

    /// Where the Mac's pointer is, as a frame fraction: where a locked scroll goes.
    var cursor: CGPoint { pad.cursor }

    private(set) var active = false
    private var pad = PadCursor()
    private var buttons = LockedButtons()
    /// When the last move came, for its speed (PointerLockPolicy.Acceleration).
    private var lastMove: TimeInterval?
    private var scrolling = LockedScroll()
    /// Ends GCMouse's scroll gesture after its quiet (LockedScroll.quiet).
    private var scrollQuiet: Timer?
    private var connected: NSObjectProtocol?

    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on {
            let f = feed()
            pad.adopt(anchor: f.anchor, reseeds: f.reseeds)
            GCMouse.mice().forEach(attach)
            connected = NotificationCenter.default.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] note in
                if let mouse = note.object as? GCMouse { self?.attach(mouse) }
            }
        } else {
            if let connected { NotificationCenter.default.removeObserver(connected) }
            connected = nil
            GCMouse.mice().forEach(detach)
            for edge in buttons.releaseAll() { press(edge) }
            scrollQuiet?.invalidate()
            scrollQuiet = nil
            if let end = scrolling.cancel() { scroll(end) }
        }
        #if DEBUG
        print("pointer lock: GCMouse \(on ? "read" : "let go") (\(GCMouse.mice().count) connected)")
        #endif
    }

    private func attach(_ mouse: GCMouse) {
        guard active, let input = mouse.mouseInput else { return }
        input.mouseMovedHandler = { [weak self] _, dx, dy in self?.moved(dx: Double(dx), dy: Double(dy)) }
        input.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in self?.button(.left, pressed) }
        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in self?.button(.right, pressed) }
        input.scroll.valueChangedHandler = { [weak self] _, x, y in self?.scrolled(x: Double(x), y: Double(y)) }
    }

    private func detach(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }
        input.mouseMovedHandler = nil
        input.leftButton.pressedChangedHandler = nil
        input.rightButton?.pressedChangedHandler = nil
        input.scroll.valueChangedHandler = nil
    }

    private func moved(dx: Double, dy: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastMove.map { now - $0 }
        lastMove = now
        let speed = UserDefaults.standard.object(forKey: PointerLockPolicy.Acceleration.key) as? Double ?? PointerLockPolicy.Acceleration.defaultSpeed
        guard active, allowed(), let step = PointerLockPolicy.step(dx: dx, dy: dy, dt: dt, speed: speed, picture: pictureSize()) else { return }
        let f = feed()
        pad.catchUp(anchor: f.anchor, reseeds: f.reseeds)
        pad.move(dx: Double(step.dx), dy: Double(step.dy))
        setPointer(pad.cursor)
        send(.pointer(.move, x: Double(pad.cursor.x), y: Double(pad.cursor.y)))
    }

    private func button(_ button: LockedButtons.Button, _ pressed: Bool) {
        guard active, !pressed || allowed() else { return }
        if pressed {
            let f = feed()
            pad.catchUp(anchor: f.anchor, reseeds: f.reseeds)
        }
        if let edge = buttons.set(button, pressed: pressed) { press(edge) }
    }

    private func press(_ edge: LockedButtons.Edge) {
        let action: PointerAction
        switch edge {
        case .leftDown: action = .leftDown
        case .leftUp: action = .leftUp
        case .rightDown: action = .rightDown
        case .rightUp: action = .rightUp
        }
        send(.pointer(action, x: Double(pad.cursor.x), y: Double(pad.cursor.y)))
    }

    private func scrolled(x: Double, y: Double) {
        guard active else { return }
        let steps = scrolling.report(x: x, y: y, now: ProcessInfo.processInfo.systemUptime, speed: PointerLockPolicy.ScrollSpeed.stored)
        if case .began? = steps.last {
            let f = feed()
            pad.catchUp(anchor: f.anchor, reseeds: f.reseeds)
        }
        steps.forEach(scroll)
        scrollQuiet?.invalidate()
        scrollQuiet = Timer.scheduledTimer(withTimeInterval: LockedScroll.quiet + 0.005, repeats: false) { [weak self] _ in
            guard let self else { return }
            if let end = self.scrolling.idle(now: ProcessInfo.processInfo.systemUptime) { self.scroll(end) }
        }
    }
}
