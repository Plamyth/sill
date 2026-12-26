import SwiftUI
import Combine
import AVFoundation
import StreamProtocol

struct IPadRemoteAudioControl: View {
    @ObservedObject var client: StreamClient

    private var detail: String {
        switch client.remoteAudioStatus {
        case .unavailable: return "이 Mac은 iPad 오디오를 지원하지 않습니다."
        case .off: return "꺼짐 · 탭하면 iPad에서 듣습니다."
        case .requesting: return "연결 중 · 탭하면 취소합니다."
        case .starting: return "소리 연결 준비 중 · 탭하면 취소합니다."
        case .listening: return "iPad에서 재생 중 · 탭하면 중지합니다."
        case .failed(let reason): return "\(reason) 탭하면 다시 시도합니다."
        }
    }

    var body: some View {
        Button(action: client.toggleRemoteAudio) {
            HStack(spacing: 12) {
                Image(systemName: client.remoteAudioStatus.requested ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac 오디오").font(.body.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if case .requesting = client.remoteAudioStatus { ProgressView().tint(Palette.accent) }
            }
            .foregroundStyle(Palette.text)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Palette.control, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!client.remoteAudioStatus.available)
        .accessibilityLabel("Mac 오디오")
        .accessibilityValue(detail)
        .accessibilityIdentifier("iPadRemoteAudio")
    }
}

struct IPadMicrophoneControl: View {
    @ObservedObject var client: StreamClient

    private var detail: String {
        if let problem = client.microphoneCleanupProblem { return problem }
        return switch client.microphonePhase {
        case .unavailable: "이 Mac은 iPad 마이크 입력을 지원하지 않습니다."
        case .off: "꺼짐 · 탭하면 iPad 마이크를 Mac과 공유합니다."
        case .authorizing: "iPad 마이크 권한을 확인하는 중 · 탭하면 취소합니다."
        case .cleanupRequired: "Mac의 CCR Sill 설정에서 마이크 정리를 다시 시도하세요."
        case .requesting: "Mac의 입력 허용을 기다리는 중 · 탭하면 취소합니다."
        case .capturing: "iPad 마이크를 시작하는 중 · 탭하면 취소합니다."
        case .live: "켜짐 · 탭하면 마이크 공유를 중지합니다."
        case .stopping: "마이크 입력을 중지하는 중입니다."
        case .failed(let reason): client.microphonePolicy.canStart
            ? "\(reason) 탭하면 다시 시도합니다." : "\(reason) 다시 연결한 뒤 시도하세요."
        }
    }

    var body: some View {
        Button(action: client.toggleIPadMicrophone) {
            HStack(spacing: 12) {
                Image(systemName: client.microphonePhase == .live ? "mic.fill" : "mic.slash")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("iPad 마이크").font(.body.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if client.microphonePhase == .requesting || client.microphonePhase == .capturing {
                    ProgressView().tint(Palette.accent)
                }
            }
            .foregroundStyle(Palette.text)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Palette.control, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(client.microphoneCleanupProblem == nil &&
                  !(client.microphonePolicy.canStart || client.microphonePhase.canStop))
        .accessibilityLabel("iPad 마이크")
        .accessibilityValue(detail)
        .accessibilityIdentifier("iPadMicrophone")
    }
}

// MARK: - Palette

extension Color {
    /// 0xRRGGBB, the way the design boards write colours.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

enum Palette {
    static let bar = Color(hex: 0x16181C)          // top bar and drawer background
    static let control = Color(hex: 0x23262C)      // bar buttons, search field, selected row
    static let controlOpen = Color(hex: 0x2C3550)  // a bar button whose thing is showing
    static let accent = Color(hex: 0x9BB7FF)
    static let text = Color(hex: 0xEEF0F3)
    static let barLabel = Color(hex: 0xC4C9D1)     // the 11pt labels under the bar icons
    static let muted = Color(hex: 0xA4ABB5)        // section headers, window counts, placeholder
    static let panel = Color(hex: 0x1F2126)        // the stream panel behind the video
    static let trackpad = Color(hex: 0x101215)     // the portrait trackpad's well
    static let thumbBody = Color(hex: 0x26282D)    // thumbnail placeholder
    static let thumbTitleBar = Color(hex: 0x34373D)
    static let iconFallback = Color(hex: 0x3A3D44) // two-letter app badge
}

// MARK: - Layout selection

/// Which layout a screen gets, decided from its size in points alone: no device check, no idiom,
/// so an iPad at an odd split size and an iPhone each get the layout their dimensions deserve (only
/// the arrangement `.outerPortrait` draws depends on the device; below). The numbers are written
/// for the iPhone Duo (first guessed at 1000×710 and 500×710; the real sizes, from the iOS 27.1
/// simulator, are these, the stream screen's: docs/iphone-duo-plan.md):
///
/// * inner display sideways, open flat or half-folded (the book pose) — 951×669 → `.innerLandscape`
///   (top bar over the stream)
/// * inner display upright, open flat or half-folded (the laptop pose) — 669×951 → `.innerPortrait`
///   (stream over controls)
/// * the cover on its side — 594×466 (678×466 less the camera's strip) → `.outerLandscape`
/// * the cover upright — 382×678 (466×678 less that strip) → `.outerPortrait`
///
/// The outer display is not a different app: it is the same two layouts at compact sizes, because
/// the posture only changed how much room there is, not what the screen is for. The thresholds sit
/// between those sizes with room to spare — 600 separates the cover's 382 pt width from the inner
/// 669, and 560 the cover's 466 pt height from the inner 669. Where the fold runs across the inner
/// display, and whether it is in the way, is the device's word (iOS 27.1, DuoPosture), not the size's.
///
/// The same sizes catch the phones: every iPhone held upright (375–440 pt wide, 320 with Display
/// Zoom) is `.outerPortrait` and on its side `.outerLandscape`, and so is an iPad window narrower
/// than 600 pt held upright (Slide Over, a narrow Split View). On an iPhone `.outerPortrait` draws
/// the phone's arrangement (Noah, 2026-09-27: the picture in a fixed 16:10 pane on top, then the
/// Keyboard button's row, the thumbnails, six keys and the trackpad; `PhonePortraitLayout`), the
/// Duo's outer display included: it has a phone's shape and the same keyboard over its key row. An
/// iPad keeps the compact halves in such a window, as before: the approval covered iPhones and left
/// the iPad as it was (`phoneArrangement`, the one place the layout reads the idiom). To give the
/// Duo's outer display back the halves, draw `.compact` from 480 pt wide (phones are at most 440;
/// docs/iphone-portrait-plan.md, Detection).
enum DuoLayout {
    case innerLandscape, innerPortrait, outerPortrait, outerLandscape

    /// Narrower than this and taller than wide: the outer display held upright.
    static let outerMaxWidth: CGFloat = 600
    /// Shorter than this and wider than tall: the outer display on its side.
    static let outerMaxHeight: CGFloat = 560

    static func of(_ size: CGSize) -> DuoLayout {
        if size.height > size.width, size.width < outerMaxWidth { return .outerPortrait }
        if size.width > size.height, size.height < outerMaxHeight { return .outerLandscape }
        return size.width > size.height ? .innerLandscape : .innerPortrait
    }

    /// The laptop layout, inner or outer: stream on top, the key row and the trackpad below. Only
    /// there does the device draw its own pointer, for the trackpad (PointerPresence).
    var isPortrait: Bool { self == .innerPortrait || self == .outerPortrait }

    /// Whether `.outerPortrait` draws the phone's arrangement: on an iPhone, yes; on an iPad (a
    /// window narrower than 600 pt held upright), no: the compact halves, as before. DEBUG:
    /// `-SillIdiom pad` (or `phone`) draws the other device's, so the harness can photograph an
    /// iPad window's on an iPhone simulator (ContentView's contract).
    static var phoneArrangement: Bool {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "SillIdiom") {
        case "pad"?: return false
        case "phone"?: return true
        default: break
        }
        #endif
        return UIDevice.current.userInterfaceIdiom == .phone
    }

    /// Whether a screen of this size draws the phone's arrangement.
    static func drawsPhone(_ size: CGSize) -> Bool { of(size) == .outerPortrait && phoneArrangement }
}

// MARK: - Screen

enum IPadViewportSizing {
    static let panelPadding: CGFloat = 8

    /// `room`: the picture's room with Sill's interface hidden (`hiddenRoomSize`), the whole iPad screen, which is
    /// what the Mac's extended desktop is made as big as: the picture fills the iPad with no margin, whether the
    /// interface shows later or not. Zero before the screen has measured one: then the panel's own, as before.
    static func initialSurface(panel: CGSize, available: CGSize, room: CGSize, isPad: Bool) -> CGSize? {
        guard panel.width > 0, panel.height > 0 else { return nil }
        guard isPad else { return panel }
        if room.width > 0, room.height > 0 { return room }
        guard available.width > 0, available.height > 0 else { return nil }
        guard available.width > available.height else { return panel }
        return CGSize(width: available.width - 2 * panelPadding,
                      height: available.height - 2 * panelPadding)
    }
}

/// Sill's hold on the device's own auto-lock (UIApplication.isIdleTimerDisabled) across its windows
/// (DeviceIdlePolicy, PR #230). Each window's WindowSessionObserver says which session it shows and
/// in which UIWindow, both weak as MacMenuHub's are, so a window that closed leaves nothing, whether
/// or not its stream screen ran its onDisappear; every look lists them afresh: whether a window's
/// scene is foreground active now, whether its session is connected and streaming, and when the
/// person last used it (DeviceIdlePolicy.lastUse: input the person sent the Mac, one of the stream
/// screen's controls, the start of a session the person started, the moment the window came to the
/// front; nothing the device did by itself). It looks again when a scene comes, goes or changes its
/// activation, when a session connects, disconnects or changes its source, when the person uses a
/// session while nothing holds, and when the hold would end. Main thread.
final class DeviceIdleTimer {
    static let shared = DeviceIdleTimer()

    private struct Entry {
        weak var client: StreamClient?
        weak var window: UIWindow?
        /// When its window's scene last came to the front (systemUptime); nil while it is not there.
        var frontSince: Double?
    }
    private var entries: [Entry] = []
    private var observers: [NSObjectProtocol] = []
    private var recheck: Timer?
    /// Whether auto-lock is held off now.
    private(set) var holding = false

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

    /// A session's screen moved into `window` (nil: out of every window).
    func session(_ client: StreamClient, window: UIWindow?) {
        let kept = entries.first { $0.client === client }
        entries.removeAll { $0.client == nil || $0.client === client }
        if let window {
            entries.append(Entry(client: client, window: window, frontSince: kept?.window === window ? kept?.frontSince : nil))
        }
        update()
    }

    /// The person used a session (input to the Mac, one of the stream screen's controls). While
    /// auto-lock is held off its timer looks again when the hold would end; while it is not, now.
    func used() { if !holding { update() } }

    /// Lists the windows afresh and applies DeviceIdlePolicy.
    func update() {
        let now = ProcessInfo.processInfo.systemUptime
        entries.removeAll { $0.client == nil || $0.window == nil }
        var windows: [DeviceIdlePolicy.Window] = []
        for i in entries.indices {
            guard let client = entries[i].client, let window = entries[i].window else { continue }
            let streaming = client.connected && client.active != .none
            let front = window.windowScene?.activationState == .foregroundActive
            if !front { entries[i].frontSince = nil } else if entries[i].frontSince == nil { entries[i].frontSince = now }
            let used = DeviceIdlePolicy.lastUse(.init(input: client.lastPersonInputAt, control: client.lastActionAt,
                                                      session: client.personSessionAt, front: entries[i].frontSince,
                                                      recording: client.recordingHoldsAwake(now: now),
                                                      transfer: client.lastFileProgressAt))
            windows.append(DeviceIdlePolicy.Window(foregroundActive: front, streaming: streaming, lastUsedAt: used))
        }
        let ends = DeviceIdlePolicy.holdEnds(windows, now: now, limit: Self.limit)
        recheck?.invalidate()
        recheck = nil
        if let ends {
            let timer = Timer(timeInterval: max(ends - now, 0.5), repeats: false) { [weak self] _ in self?.update() }
            RunLoop.main.add(timer, forMode: .common)
            recheck = timer
        }
        let hold = ends != nil
        guard hold != holding || UIApplication.shared.isIdleTimerDisabled != hold else { return }
        holding = hold
        UIApplication.shared.isIdleTimerDisabled = hold
        #if DEBUG
        if let ends {
            print("idle: auto-lock held off while a window streams, \(Int((ends - now).rounded())) s more without use")
        } else {
            print("idle: auto-lock is the device's own again")
        }
        #endif
    }

    /// DEBUG `-SillIdleLimit <s>`: the hold's limit for one run, to see it end without waiting ten
    /// minutes; DeviceIdlePolicy.idleLimit otherwise, and always in a Release build.
    #if DEBUG
    private static let limit: Double = {
        let s = UserDefaults.standard.double(forKey: "SillIdleLimit")
        return s > 0 ? s : DeviceIdlePolicy.idleLimit
    }()
    #else
    private static let limit = DeviceIdlePolicy.idleLimit
    #endif
}

enum ExternalPictureFit {
    case window, screen

    static func option(external: Bool, situation: FullScreenPolicy.Situation) -> Self? {
        guard external, !situation.somethingOpen else { return nil }
        switch FullScreenPolicy.mustShow(situation) {
        case nil: return .screen
        case .window: return .window
        default: return nil
        }
    }
}

private struct ExternalFitAction: EnvironmentKey {
    static let defaultValue: ExternalFitAction? = nil
    let mode: ExternalPictureFit
    let scale: () -> CGFloat
    let magnify: (CGFloat, CGPoint) -> Void
    let perform: () -> Void
}

private extension EnvironmentValues {
    var externalFit: ExternalFitAction? {
        get { self[ExternalFitAction.self] }
        set { self[ExternalFitAction.self] = newValue }
    }
}

struct StreamScreen: View {
    @ObservedObject var client: StreamClient
    @State private var canvasPresented = CanvasLaunch.opensCanvas

    private func openCanvasWorkspace() {
        guard !client.isSecondaryScene else { return }
        if case .counting = client.recording.phase { client.stopRecording(.cancel) }
        else { client.stopRecording(.leftScreen) }
        canvasPresented = true
    }

    @State private var drawerOpen = false
    @State private var menuOpen = false
    @State private var workspaceMenuOpen = false
    @State private var displayMenuOpen = false
    @State private var keyboardShown = false
    /// Modifiers held down by the portrait key row until the next key, character or click uses
    /// them. Lives up here so rotating the iPad does not drop a half-typed shortcut: while no key row is on
    /// screen to show it (on its side, full screen) nothing carries it, and upright again the row shows it
    /// as it was (ModifierLock.carried, #268).
    @State private var latched: KeyModifiers = []
    /// The part of `latched` a use does not spend: a modifier locked by a long press on its cap
    /// (ModifierLock, with Hold to Lock Modifiers on). Lives here with `latched`, for the same reason.
    @State private var locked: KeyModifiers = []
    /// Hold to Lock Modifiers (Settings › This iPad › Keys; ModifierLock.switchKey): turned off, every lock
    /// is let go (ModifierLock.switchedOff).
    @AppStorage(ModifierLock.switchKey) private var holdToLock = ModifierLock.defaultOn
    /// The bar's Keyboard button drives the overlay's first responder through this.
    @State private var overlay = InputOverlayProxy()
    /// The Mac's text focus and this keyboard (TextFocusKeyboard, row 18).
    @State private var textFocusKeyboard = TextFocusKeyboard()
    /// The trackpad or mouse while the pointer is locked (PointerLockPolicy, LockedMouse): held as `overlay` is.
    @State private var lockedMouse = LockedMouse()
    /// The system has locked the pointer to this scene (FullScreenEdges' report): GCMouse drives the Mac's pointer.
    @State private var pointerLocked = false
    /// The viewport text scale remains independent of toolbar controls and survives rotation.
    @State private var textScale: Double? = nil
    /// The thumbnail whose traffic-light submenu is open (held for ThumbnailHold's length, 0.5 s unless
    /// changed in Settings; issue #113). The bars clip their content, so the submenu is drawn by this
    /// root, anchored to the thumbnail's frame.
    @State private var windowMenu: UInt32? = nil
    /// The Settings panel (the Mac's streaming settings) is open. Up here, next to the drawer, so a
    /// rotation keeps it open and it re-anchors in the other layout.
    @State private var settingsOpen = false
    /// The keyboard was up (the overlay first responder) when the panel opened: closing the panel
    /// puts it back.
    @State private var keyboardBeforeSettings = false
    /// The Menus pull-down closed the Settings panel, which had taken the keyboard down: it comes
    /// back when the pull-down goes (`menusClosed`).
    @State private var keyboardAfterMenus = false
    /// The Menus pull-down is open: it takes the arrows and Return itself, so a hardware keyboard's
    /// hold lets go meanwhile (`keyboardTakers`).
    @State private var menusOpen = false
    /// Pair This iPad… (the panel's Away from home group): the pairing overlay covers the stream.
    /// Up here, like the panel, so a rotation keeps it. An outside sill://pair link shows the same
    /// overlay with its confirmation.
    @State private var pairingOverlay = false
    /// The DEBUG harness's stand-in for the camera (the simulator has none); nil on a device.
    private var scannerOverride: CodeScanner.Mode? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The stream panel's size in points, reported by whichever layout is showing.
    @State private var panelSize: CGSize = .zero
    /// Layout space before the toolbar and keyboard, used only to provision the virtual display.
    @State private var availableSize: CGSize = .zero
    /// The room the picture has with the controls hidden (Full Screen's, FullScreenPolicy.hiddenRoom), in points, measured
    /// whether they show now or not: the viewport's `room` (phase 2b), by which the Mac tells a turn from a tap on Full
    /// Screen; its Virtual Desktop is sized to the panel, the space the picture has.
    @State private var hiddenRoomSize: CGSize = .zero
    /// The picture's pinch zoom (StreamZoom, issue #65): one per stream screen, so a turn keeps it and
    /// the next session starts at 1×. Held, not watched (`@State`, as `overlay` is; a `@StateObject`
    /// would redraw this whole screen at every step of a pinch): only the picture's own view watches it
    /// (ZoomedStreamView).
    @State private var zoom = StreamZoomModel()
    /// The viewport send waiting out its debounce, if any.
    @State private var pendingViewport: Task<Void, Never>? = nil
    /// The line over the stream while the link cannot carry the quality (docs/remote-bundle-plan.md
    /// §6.7; AwayCopy's LinkLine), and its next look (the linger's end).
    @State private var linkLine = LinkLine()
    @State private var linkLineCheck: Task<Void, Never>? = nil

    // The first-run tour (TourPolicy, TourOverlay; docs/first-run-walkthrough-plan.md). One stream
    // screen is one session. What the session decided is `client.tourSession`, which outlives the
    // screen: the automatic reconnect's session goes on with it (TourPolicy.nextSession).
    /// The tour on screen, if any. While it shows the layouts take no touch and the keyboard is down.
    @State private var tour: TourRun? = nil
    /// Where the tour's targets are, as the layout on screen reports them.
    @State private var tourTargets: [TourTarget: CGRect] = [:]
    /// The Keyboard toggle on the Duo's inner display (#215), while it shows: the clipboard's chip keeps clear.
    @State private var keyboardToggleFrame: CGRect? = nil
    /// This session's first picture (the Mac's name, a frame size, a source), systemUptime.
    @State private var pictureAt: Double? = nil
    /// The layout on screen (nil until the screen has a size), and when it began.
    @State private var tourLayout: TourLayout? = nil
    @State private var layoutAt: Double = ProcessInfo.processInfo.systemUptime
    /// The decision waiting out its beat.
    @State private var tourWait: Task<Void, Never>? = nil
    /// Every touch on the screen, taken by none.
    @State private var touches = TouchWatch()
    @State private var tourStore = TourStore()
    /// The keyboard comes back when the tour ends: it was up when the tour came, or when the
    /// Settings panel that started it opened.
    @State private var tourKeyboardAfter = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    /// The Duo's hinge (iOS 27.1, DuoPostureReader): with the fold, the book and laptop poses.
    @Environment(\.duoEnvironment) private var duoEnvironment
    /// This device's Larger Picture switch (the Settings panel's This iPhone; docs/larger-picture-plan.md).
    /// It acts only while a window streams (`largerPictureNow`).
    @AppStorage(StreamClient.largerPictureKey) private var largerPicture = false
    /// This device's touch mode on the stream picture (`TouchMode`, issue #178): Direct Touch by default.
    @AppStorage(TouchMode.defaultsKey) private var touchModeRaw = TouchMode.direct.rawValue
    /// Larger Picture as it was in effect when the Settings panel opened (`largerPictureNow`), which
    /// the arrangement keeps until the panel closes; nil while it is closed. The panel hangs under row
    /// 1, which the arrangement moves by the picture's growth (157 pt on an 18 Pro Max), so a change
    /// applied at once would move the panel under the finger: the switch flipped there, or what
    /// streams changing meanwhile (a window closed on the Mac, another device's pick). It applies as
    /// the panel goes, in the same motion.
    @State private var largerPictureHeld: Bool? = nil

    // Full screen (docs/full-screen-plan.md; FullScreenPolicy, FullScreen.swift): Sill's interface hidden, the
    // picture in the screen's room. Up here, as the drawer is, so a rotation and a trip to another app keep it;
    // a new session's screen (a launch, a reconnect) starts with everything shown, and nothing is stored.
    /// How much of the interface shows.
    @State private var chrome: ChromeLevel = .shown
    /// The swipe in from the left bezel while it drags: how far the interface has come in (0…1), drawn over
    /// the hidden picture (`revealPreview`); nil otherwise.
    @State private var reveal: CGFloat? = nil
    /// Whether the controls slide in and out with the left edge as they come and go; off for the moment an
    /// interactive swipe in lands, whose preview has brought them in already.
    @State private var chromeSlides = true
    /// Sill's window covers the screen (FullScreenEdges; FullScreenPolicy.offered): full screen is offered.
    @State private var coversScreen = true
    @State private var externalScreenID: ObjectIdentifier?
    @State private var fittingExternalWindow = false
    /// An iPad's connection starts with Sill's interface away (docs/ccr-ipad-mac-parity-plan.md, P1): the Mac's
    /// screen fills the iPad, and two fingers down from the top (TwoFingerMenuSwipe) or ⌃⌥⌘S bring the interface (`SillMenuChord`).
    /// It hides once, as soon as nothing keeps it shown (the tour, a pairing, the Mac's cover, nothing
    /// streaming), and never again by itself: a person who brought it in keeps it until they put it away. Anything
    /// of theirs opened first (Settings, the drawer) ends the wait.
    @State private var autoHidePending = UIDevice.current.userInterfaceIdiom == .pad
    /// The iPad's interface is shown because `mustShow` brought it in by itself, not a person: it goes away again
    /// when nothing needs it (`FullScreenPolicy.putAwayAgain`). A person's showing, hiding, or opening something
    /// over it ends it.
    @State private var shownByItself = false
    /// The iPad's own screen (the Mac's work screen), asked once per connection (`askDefaultExtendedDesktop`).
    /// The window's safe area while the controls last showed (its status bar's room included): where the swipe
    /// in's preview lays them out, so they land where the shown layout puts them; nil before any was read.
    @State private var shownInsets: FullScreenPolicy.Insets? = nil
    /// The window's safe area as UIKit has it now (FullScreenEdges): full screen's room is measured by it, since
    /// this screen's reader, which ignores the safe area while hidden, then reports none (`deviceInsets`).
    @State private var windowInsets: FullScreenPolicy.Insets? = nil
    /// The harness's fake screen's safe area (ContentView's LayoutHarness, DEBUG), which stands for the window's
    /// there; nil on a device.
    @Environment(\.harnessSafeArea) private var harnessSafeArea
    /// The person's own software keyboard was up when the interface hid: it comes back with the interface.
    @State private var keyboardBeforeHide = false
    /// The hint over the hidden picture (FullScreenHint), the first few times, and its fade.
    @State private var hintShown = false
    @State private var hintFade: Task<Void, Never>? = nil
    /// How many times the hint has shown on this device (FullScreenPolicy.showsHint).
    @AppStorage(StreamScreen.fullScreenHintsKey) private var hintsShown = 0
    /// Shake to Show Controls (Settings › This iPad): on unless turned off (FullScreenPolicy.shakeShows).
    @AppStorage(FullScreenPolicy.shakeKey) private var shakeShowsControls = true
    /// Pinch (Settings › This iPad, PinchRouting, PR #261): Zoom Picture unless Zoom on ‹Mac› is chosen. Watched to
    /// undo the picture's zoom as fingers' pinch changes hands (`fingersPinch`), and for the tour's pinch row.
    @AppStorage(PinchRouting.zoomOnMacKey) private var pinchZoomsMac = PinchRouting.zoomOnMacDefault(onIPad: UIDevice.current.userInterfaceIdiom == .pad)
    /// Rotate on ‹Mac› (PinchRouting): off unless turned on; for the tour's pinch row.
    @AppStorage(PinchRouting.rotateKey) private var rotateOnMac = PinchRouting.rotateDefault
    /// This screen turned iOS's Shake to Undo off for the app (FullScreenPolicy.shakeToUndoOff), so it is the
    /// one to turn it back on.
    @State private var shakeToUndoTurnedOff = false
    static let fullScreenHintsKey = "Sill.fullScreenHints"
    #if DEBUG
    /// The console says once when a decision starts to wait.
    @State private var tourWaitLogged: Double? = nil
    /// `-SillTourPress skip@S` skips once.
    @State private var tourSkipPressed = false
    #endif

    #if DEBUG
    /// DEBUG only, for the layout harness: start on a given state so a posture can be photographed
    /// with the drawer already open. The legacy scaleOpen argument is accepted without showing a control.
    init(client: StreamClient, drawerOpen: Bool = false, keyboardShown: Bool = false,
         scaleOpen: Bool = false, textScale: Double? = nil, settingsOpen: Bool = false,
         pairingOverlay: Bool = false, scannerOverride: CodeScanner.Mode? = nil) {
        self.client = client
        _drawerOpen = State(initialValue: drawerOpen)
        _keyboardShown = State(initialValue: keyboardShown)
        _textScale = State(initialValue: textScale)
        _settingsOpen = State(initialValue: settingsOpen)
        // The panel open over the keyboard, as in a session: it took the keyboard down, and closing
        // it puts it back (`-SillSettings 1 -SillKeyboard 1`).
        _keyboardBeforeSettings = State(initialValue: settingsOpen && keyboardShown)
        // And it holds the Larger Picture it opened with, as `openSettings` does.
        _largerPictureHeld = State(initialValue: settingsOpen
            ? PhonePortraitLayout.largerPicture(switchOn: UserDefaults.standard.bool(forKey: StreamClient.largerPictureKey),
                                                streaming: .init(client.active))
            : nil)
        _pairingOverlay = State(initialValue: pairingOverlay)
        self.scannerOverride = scannerOverride
        // `-SillFullScreen 1`: the interface hidden from the start (FullScreenDebug), and `-SillFullScreenReveal
        // P` the swipe in caught at P of the way, so each can be photographed.
        let debug = FullScreenDebug.current
        _chrome = State(initialValue: debug.startHidden ? .hidden : .shown)
        _reveal = State(initialValue: debug.startHidden ? debug.reveal : nil)
        _hintShown = State(initialValue: debug.startHidden && debug.hint != .off)
        // `-SillLocked cmd` and `-SillLatched shift`: the key row's modifiers as a hold and a tap leave them,
        // so a photo shows a lock and a latch (the harness never touches a cap).
        let keys = Self.debugModifiers
        _latched = State(initialValue: keys.latched.union(keys.locked))
        _locked = State(initialValue: keys.locked)
    }

    /// DEBUG `-SillLatched` and `-SillLocked`: the modifiers each names (ctrl, opt, cmd and shift, comma
    /// separated, the caps' own words), latched for their one use and locked (a lock is latched too).
    private static var debugModifiers: (latched: KeyModifiers, locked: KeyModifiers) {
        let caps: [String: KeyModifiers] = ["ctrl": .control, "opt": .option, "cmd": .command, "shift": .shift]
        func read(_ key: String) -> KeyModifiers {
            (UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").reduce(into: KeyModifiers()) { set, word in
                if let flag = caps[word.trimmingCharacters(in: .whitespaces).lowercased()] { set.insert(flag) }
            }
        }
        return (read("SillLatched"), read("SillLocked"))
    }
    #endif

    var body: some View {
        // Which layout, and at which size — see `DuoLayout` for the thresholds and the Duo posture
        // behind each one.
        GeometryReader { geo in
            let layoutSize = CGSize(width: geo.size.width, height: geo.size.height + geo.safeAreaInsets.bottom)
            let duo = DuoLayout.of(layoutSize)
            let layout: TourLayout = duo == .innerLandscape || duo == .outerLandscape ? .landscape
                : (DuoLayout.drawsPhone(geo.size) ? .phone : .portrait)
            // The fold across this screen, in its own space (iOS 27.1 on the Duo; else as before).
            let posture = DuoPosture.read(geo, duoEnvironment)
            // Larger Picture on a phone held upright: the software keyboard its rows are kept above;
            // none with the switch off, while the Desktop or nothing streams (`largerPictureNow`),
            // sideways, on an iPad, on the iPhone Duo (a hinge), and where the picture would be no
            // larger (Display Zoom at 320 pt wide). While the Settings panel is open, Larger Picture
            // as it was in effect when it opened (`largerPictureHeld`). The arrangement, its viewport
            // (PortraitStreamScreen's picture) and the tour's targets and words all follow from this.
            let largerKeyboard = layout == .phone
                ? PhonePortraitLayout.keyboard(for: geo.size, largerPicture: largerPictureHeld ?? largerPictureNow,
                                               foldable: posture.hinge != .unknown) : nil
            // The Settings panel's switch: on an iPhone without a hinge whose picture Larger Picture
            // makes larger, judged on this screen held upright, whichever way it is held now.
            let offersLarger = DuoLayout.phoneArrangement && posture.hinge == .unknown
                && PhonePortraitLayout.offersLargerPicture(screen: geo.size)
            // Full screen (docs/full-screen-plan.md): while hidden this reader takes the whole screen (the
            // safe area ignored), and the picture goes in the room FullScreenPolicy gives (clear of the
            // sensor housing, down to the bottom edge; above the fold in the Duo's laptop pose).
            let hidden = chromeHidden || fittingExternalWindow
            let insets = deviceInsets(geo)
            let room = fittingExternalWindow ? CGRect(origin: .zero, size: geo.size)
                : FullScreenPolicy.room(size: geo.size, insets: insets, choice: Self.roomChoice,
                                        topIsStatusBar: !DuoLayout.phoneArrangement,
                                        foldTop: posture.info(in: geo.size).horizontalBand?.minY)
            // The same room measured whether the controls show or not, for the Mac's Virtual Desktop (`Viewport.room`).
            let hiddenRoom = FullScreenPolicy.hiddenRoom(reader: geo.size, readerInsets: Self.insets(geo.safeAreaInsets), insets: insets,
                                                         choice: Self.roomChoice, topIsStatusBar: !DuoLayout.phoneArrangement,
                                                         foldTop: posture.info(in: geo.size).horizontalBand?.minY)
            ZStack {
                Group {
                    layouts(duo, size: geo.size, posture: posture, largerKeyboard: largerKeyboard, hidden: hidden, room: room)
                }
                // Under the pairing overlay, the tour and Settings nothing takes a touch: not the bar, and
                // not the stream's UIKit input view (nor, so, the Pencil, a hover or a key).
                .allowsHitTesting(!overlayShown && tour == nil && !settingsOpen)
                // Under Settings, which covers all of it, nothing for VoiceOver either (the pane is modal too).
                .modifier(HiddenUnderSettings(hidden: settingsOpen))
                // The pointer sprite follows the layout and touch mode: the trackpad's arrow shows in
                // the laptop layout (unless full screen hides the trackpad) or when Trackpad mode is chosen
                // (#178), and a rotation or mode change re-renders it at once; the Mac's arrow stays.
                // Locked, iPadOS draws no pointer: this device's own sprite shows where the locked mouse put it.
                .onChange(of: TouchMode.showsPointer(isPortrait: duo.isPortrait && !hidden,
                                                     mode: TouchMode.stored(touchModeRaw)) || pointerLocked, initial: true) { _, show in
                    client.setPointerLayout(portrait: show)
                }
                // The clipboard's chip on screen or not: its 20 s run only while it is, and VoiceOver
                // is told when it first shows (ClipboardPolicy.chipCounts).
                .onChange(of: clipboardChipOnScreen, initial: true) { _, onScreen in
                    client.clipboardChipShown(onScreen)
                }
                // The swipe in from the left bezel, while it drags: the interface as it will be, coming in
                // with the finger over the hidden picture, which shows through its picture's pane.
                if hidden, let progress = reveal {
                    revealPreview(progress, size: geo.size, posture: posture, insets: insets)
                }
                // The hint, the first few times the interface hides: how to bring it back, by the left edge.
                if hidden, hintShown {
                    FullScreenHint(onIPad: isPadDevice)
                        .padding(.leading, room.minX + 18)
                        .padding(.trailing, 18)
                        .frame(width: geo.size.width, alignment: .leading)
                        .position(x: geo.size.width / 2, y: room.midY)
                        .transition(.opacity)
                }
                // Files and photos (FileChip, docs/files-plan.md §10): the clipboard chip's place and rules,
                // and while it shows the clipboard's chip waits (files first: the overview's §2.3).
                if fileChipAllowed, FileChip.shows(client), let panel = tourTargets[.stream] {
                    let corner = ClipboardPolicy.chipCorner(landscape: layout == .landscape, linkLineShown: streamLine != nil)
                    let widest = corner == .bottomTrailing ? DuoPosture.clipboardChipMaxWidth(panel: panel, toggle: keyboardToggleFrame)
                                                           : max(0, panel.width - 16)
                    FileChip(client: client)
                        .frame(maxWidth: widest, alignment: .trailing)
                        .padding(8)
                        .frame(width: panel.width, height: panel.height,
                               alignment: corner == .topTrailing ? .topTrailing : .bottomTrailing)
                        .position(x: panel.midX, y: panel.midY)
                        .transition(.opacity)
                }
                // The clipboard's chip (docs/clipboard-plan.md): a sibling after the layouts, so its
                // Paste button and Dismiss take their touches over the stream's UIKit input view, and
                // nothing else does (the frame around it is empty). Near the bar, off the link's line,
                // inside the stream panel's corner; never while something is open over the stream.
                // A recording's note (#284) in the chip's corner; the chip waits while it shows.
                if clipboardChipAllowed, let note = client.recordingNote, let panel = tourTargets[.stream] {
                    let corner = ClipboardPolicy.chipCorner(landscape: layout == .landscape, linkLineShown: streamLine != nil)
                    let widest = corner == .bottomTrailing ? DuoPosture.clipboardChipMaxWidth(panel: panel, toggle: keyboardToggleFrame)
                                                           : max(0, panel.width - 16)
                    RecordingNoteView(note: note)
                        .frame(maxWidth: widest, alignment: .trailing)
                        .padding(8)
                        .frame(width: panel.width, height: panel.height,
                               alignment: corner == .topTrailing ? .topTrailing : .bottomTrailing)
                        .position(x: panel.midX, y: panel.midY)
                        .transition(.opacity)
                } else if clipboardChipAllowed, client.clipboardChip || client.clipboardNote != nil, let panel = tourTargets[.stream] {
                    let corner = ClipboardPolicy.chipCorner(landscape: layout == .landscape, linkLineShown: streamLine != nil)
                    // Never over the Keyboard toggle in the pane's other bottom corner (#215).
                    let widest = corner == .bottomTrailing ? DuoPosture.clipboardChipMaxWidth(panel: panel, toggle: keyboardToggleFrame)
                                                           : max(0, panel.width - 16)
                    ClipboardChip(client: client)
                        .frame(maxWidth: widest, alignment: .trailing)
                        .padding(8)
                        .frame(width: panel.width, height: panel.height,
                               alignment: corner == .topTrailing ? .topTrailing : .bottomTrailing)
                        .position(x: panel.midX, y: panel.midY)
                        .transition(.opacity)
                }
                // Settings (docs/settings-pane-plan.md): a whole-screen pane over everything above, a sibling after
                // the layouts so it takes every touch over the stream's UIKit input view, as the pairing overlay
                // does. The layouts stay as they are under it (no viewport changes, the picture keeps decoding).
                // The tour and the pairing overlay close it before they come (its zIndex keeps it over them while
                // it slides away). Its bottom inset, the home indicator's, is the window's (`deviceInsets`): this
                // reader ignores the bottom edge and so reports none there (the review of #393: Disconnect sat
                // 16 pt from the edge, in the home indicator's 34).
                if settingsOpen {
                    HostSettingsPanel(client: client, close: { closeSettings(.done) }, pairThisDevice: openPairingOverlay,
                                      takeTour: takeTour, whatsNew: showWhatsNew, fullScreen: fullScreenRow, bottomInset: insets.bottom)
                        .transition(settingsTransition)
                        .zIndex(1)
                }
                // The tour: a sibling above the layouts, as the pairing overlay is, and under it: an
                // outside link puts the tour aside until the overlay has closed.
                if let run = tour, !overlayShown {
                    // With Larger Picture no thumbnails: the bar card is about Apps, and the cards
                    // upright stand in the picture's whole room, the black under a short picture. The
                    // words follow what this Mac and this device have now (TourFeatures).
                    let features = withPinch(tourFeatures)
                    let copy = tourCopy(run, layout, keysOnItsSide: posture.onInnerDisplay,
                                        thumbnails: largerKeyboard == nil, features: features)
                    TourOverlay(run: run, copy: copy,
                                layout: layout, targets: tourTargets,
                                thumbnails: largerKeyboard == nil,
                                room: largerKeyboard.map { PhonePortraitLayout(size: geo.size, keyboard: $0).picture },
                                screen: geo.size, bottomInset: geo.safeAreaInsets.bottom,
                                next: tourNext, skip: tourSkip, openSettings: tourOpenSettings)
                        .transition(.opacity)
                        #if DEBUG
                        // The console's line for the photo gates: each card's rows and what they looked at.
                        .onChange(of: Self.tourRowsLine(run, copy, features), initial: true) { _, line in print(line) }
                        #endif
                }
                // A sibling in the same stack, not an `.overlay`: over the stream's UIKit input
                // view, only a sibling drawn after it received the touches (measured on the
                // simulator: an overlay's buttons were drawn but never tapped).
                if overlayShown {
                    PairingOverlay(client: client, scannerMode: scannerOverride ?? CodeScanner.currentMode,
                                   close: { withAnimation(.easeOut(duration: 0.2)) { pairingOverlay = false } })
                }
            }
            .coordinateSpace(.named(TourSpace.name))
            .onPreferenceChange(TourTargetsKey.self) { tourTargets = $0 }
            .onPreferenceChange(KeyboardToggleFrameKey.self) { keyboardToggleFrame = $0 }
            .onChange(of: layout, initial: true) { _, now in layoutChanged(to: now) }
            .onChange(of: hiddenRoom.size, initial: true) { _, size in hiddenRoomSize = size }
            // A thumbnail's lights hang from the strip, which Larger Picture's arrangement has none
            // of: when the arrangement changes under them (what streams changed, or a turn), they
            // close rather than wait, unseen, to come back with the strip.
            .onChange(of: largerKeyboard != nil) { _, _ in
                #if DEBUG
                if windowMenu != nil { print("lights: closed, the phone's arrangement changed under them") }
                #endif
                closeWindowMenu()
            }
            .background(TouchWatcher(watch: touches))
            // Full screen's edges on the window: the swipe in from the left edge and the pointer at the edge
            // while the interface is hidden (nothing while it shows), the shake, and whether the window covers
            // the screen.
            .background(fullScreenEdges)
            // Stage Manager's corner handle cannot shrink the window while a Mac is on it (SceneSizeLock, build 114).
            .background(SceneSizeLockApplier(situation: SceneSizeLock.Situation(
                onIPad: isPadDevice, mainScene: !client.isSecondaryScene, externalScreen: externalScreenID != nil,
                connected: client.connected)))
            // The layouts and the overlays share this screen's space, and so its fold; the inner
            // display gives the picture the status bar's strip in every pose.
            .duoFold(posture, size: geo.size, screen: "stream screen")
            .duoStatusBar(posture, size: geo.size)
            .modifier(FullScreenSystem(hidden: chromeHidden, onIPad: isPadDevice))
            .environment(\.externalFit, externalFitAction)
            .environment(\.largerPictureOffered, offersLarger)
            // Whether the Mac takes a pinch, for every trackpad on this screen (TrackpadView: Pinch's Zoom on ‹Mac›).
            .environment(\.macTakesPinch, PinchRouting.macTakes(client.hostPinch))
            #if DEBUG
            // The console's line for the gates: what Larger Picture's rule made of the switch and of
            // what streams, on a phone held upright, each time one of them or the outcome changes.
            .onChange(of: layout == .phone ? largerPictureLine(largerKeyboard) : "", initial: true) { _, line in
                if !line.isEmpty { print(line) }
            }
            #endif
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.size, initial: true) { _, size in availableSize = size }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // The Dock consumes layout space; the picture and its sole input view receive the same smaller region.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if fittingExternalWindow {
                Button("조작 버튼 표시", systemImage: "arrow.down.right.and.arrow.up.left") {
                    showChrome(by: "external window")
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("restoreExternalWindowControls")
            } else if !isPadDevice, !(chromeHidden && externalScreenID != nil) {
                // The iPad has no Dock of Sill's: the Mac's own Dock is in its picture (docs/ccr-ipad-mac-parity-plan.md, P1).
                if !client.dockApps.isEmpty {
                    RemoteDock(client: client)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Color.black)
                        .opacity(settingsOpen ? 0 : 1)
                        .allowsHitTesting(!overlayShown && tour == nil && !settingsOpen)
                        .accessibilityHidden(settingsOpen)
                }
            }
        }
        .background(Color.black)
        .overlay(alignment: .top) {
            if client.voicePhase == .listening {
                HStack(spacing: 16) {
                    Button("취소") { client.cancelVoiceCommand() }.frame(minHeight: 44)
                    Label("듣는 중", systemImage: "waveform").foregroundStyle(.red)
                    Button("완료") { client.finishVoiceCommand() }.frame(minHeight: 44)
                }
                .padding(.horizontal, 18)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 8)
            } else if client.voicePhase == .waiting {
                LinkLineView(text: "Skyfall 응답 대기 중", lines: 1).allowsHitTesting(false)
            } else if let message = client.globalWindowFocusFeedback {
                LinkLineView(text: message, lines: 2)
                    .accessibilityAddTraits(.updatesFrequently)
                    .allowsHitTesting(false)
            }
        }
        .fullScreenCover(isPresented: $canvasPresented) {
            VStack(spacing: 0) {
                HStack {
                    Text("그림판")
                    Spacer()
                    Button("Mac 화면") { canvasPresented = false }
                        .accessibilityIdentifier("closeCanvasBridge")
                }
                .padding(12)
                CanvasWorkspace()
            }
            .background(Color.black.ignoresSafeArea())
            .preferredColorScheme(.dark)
        }
        .overlayPreferenceValue(WindowMenuAnchorKey.self) { anchor in
            if let anchor, let id = windowMenu, client.canCommandWindow(id),
               let window = client.windows.first(where: { $0.id == id }) {
                WindowLightsMenu(anchor: anchor, window: window,
                                 command: { action in client.command(action, window: id); closeWindowMenu() },
                                 dismiss: closeWindowMenu,
                                 alwaysBelow: DuoLayout.drawsPhone)
                    .disabled(client.isSecondaryScene)
            }
        }
        .animation(.spring(duration: 0.25, bounce: 0.2), value: windowMenu)
        .onChange(of: client.canSelectIPadExtendedDesktop, initial: true) { _, _ in askDefaultExtendedDesktop() }
        .onChange(of: client.hostMacParity) { _, _ in askDefaultExtendedDesktop() }
        .onChange(of: client.pendingLink) { _, link in
            // An outside link while streaming: the panel and the keyboard go first, as for Pair This iPad….
            if link != nil { openLinkOverlay() }
        }
        .onChange(of: scenePhase) { _, phase in
            // A gesture cut short by a scene change never ends: put the transient UI away.
            if phase != .active {
                if phase == .background || client.voicePhase != .starting { client.cancelVoiceCommand() }
                windowMenu = nil
                menuOpen = false
                displayMenuOpen = false
                if !client.isSecondaryScene, !client.workspaceWindowsManaged {
                    client.remoteAudioControl.backgrounded()
                    if phase == .background { client.microphoneBackgrounded() }
                    else { client.microphoneBecameInactive() }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue {
                client.cancelVoiceCommand()
            }
            guard !client.isSecondaryScene, !client.workspaceWindowsManaged else { return }
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            if kind == AVAudioSession.InterruptionType.began.rawValue {
                client.audioSessionChanged(.interruptionBegan)
            } else if kind == AVAudioSession.InterruptionType.ended.rawValue {
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
                client.audioSessionChanged(.interruptionEnded(shouldResume:
                    AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { note in
            guard !client.isSecondaryScene, !client.workspaceWindowsManaged else { return }
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            if reason != AVAudioSession.RouteChangeReason.categoryChange.rawValue {
                let unavailable = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ||
                    reason == AVAudioSession.RouteChangeReason.noSuitableRouteForCategory.rawValue
                client.audioSessionChanged(unavailable ? .outputUnavailable : .routeChanged)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: RunLoop.main)) { _ in
            guard !client.isSecondaryScene, !client.workspaceWindowsManaged else { return }
            client.audioSessionChanged(.mediaReset)
        }
        // A thumbnail's traffic lights put the Settings panel away.
        .onChange(of: windowMenu) { _, menu in if menu != nil { closeSettings(.bar) } }
        // Full screen takes the whole screen; otherwise the bottom alone, under the home indicator, as before.
        .ignoresSafeArea(UIDevice.current.userInterfaceIdiom == .pad ? .container : .all,
                         edges: chromeHidden ? (UIDevice.current.userInterfaceIdiom == .pad ? .all : [.top, .leading, .trailing]) : [])
        .onAppear {
            // Where the software keyboard is, from now on: the laptop pose's key row follows it (#215).
            _ = KeyboardFrameMonitor.shared
            // A click, a key, a pick, a menu item or a gesture from anywhere on this screen, before it
            // goes out: the input view sends what is still composed, then forgets what was typed, which
            // dictation and an input method may revise (#138).
            let proxy = overlay
            client.onCaretMayMove = { [weak proxy] in proxy?.caretMayHaveMoved() }
            client.onInputAdmissionChanged = { [weak proxy] in proxy?.inputAdmissionChanged() }
            // A fresh connection starts on the Desktop (the client asks for it as soon as the host
            // reports nothing streaming), so the drawer stays closed until the user opens it.
            sendViewport()
            // A link that came in before this connection did waits here now.
            if client.pendingLink != nil { openLinkOverlay() }
            #if DEBUG
            runLaunchArguments()
            #endif
        }
        // Trackpad mode lies over the picture, so no pinch could undo a zoom made before it (#178).
        .onChange(of: touchModeRaw) { _, _ in zoom.reset() }
        .onChange(of: client.active) { _, source in
            // Another source, whoever picked it: the whole picture again (a new frame size of the same
            // source keeps the zoom where it is on the pane).
            zoom.reset()
            if source != .none { withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false } }
            // Another source, whoever picked it: the Mac's caret is in another window (#138). A pick or a
            // launch from this device has let go of what was typed already, before it went out.
            overlay.caretMayHaveMoved()
            // The host sizes a window as it selects it, from the last viewport it has; this repeat
            // is for a host that restarted, or a window that was picked from the Mac's side.
            sendViewport()
        }
        .onChange(of: client.connected) { _, up in
            if up { sendViewport() }
        }
        // Who two fingers' pinch on the picture belongs to (PinchRouting): under Zoom on ‹Mac› the picture never
        // zooms, so nothing could undo a zoom made before; it is the whole picture again as the choice changes,
        // or as a Mac that takes the pinch comes or goes (the review of #261: a picture left stuck zoomed).
        .onChange(of: fingersPinch) { _, _ in zoom.reset() }
        // A hardware keyboard (docs/hardware-keyboard-plan.md §2): the input view takes the keyboard by
        // itself while one is attached and nothing open takes it, never as the person's own.
        .onReceive(HardwareKeyboardMonitor.shared.$attached) { overlay.update(attached: $0) }
        .onChange(of: keyboardTakers, initial: true) { _, takers in overlay.update(takers: takers) }
        // Rotation animates, and a Mac window resize restarts the stream, so let the size settle.
        .onChange(of: panelSize) { _, _ in sendViewport(after: 0.25) }
        .onChange(of: availableSize) { _, _ in sendViewport(after: 0.25) }
        // Keep the existing text-scale debounce for viewport changes.
        // The room with the controls hidden (a turn, a fold, a resized window): the Mac tells a turn from a tap by it.
        .onChange(of: hiddenRoomSize) { _, _ in sendViewport(after: 0.25) }
        // Same wait for Aa: cycling from Off to 0.8× passes three sizes nobody wants the Mac to try.
        .onChange(of: textScale) { _, _ in sendViewport(after: 0.25) }
        // Hold to Lock Modifiers turned off (Settings): every lock on the key row is let go, as a tap on its
        // cap lets it go; a modifier only latched stays for its one use (ModifierLock.switchedOff, #268).
        .onChange(of: holdToLock) { _, on in
            if !on { (latched, locked) = ModifierLock.switchedOff(latched: latched, locked: locked) }
        }
        // Full screen: the interface comes back by itself whenever something needs it (FullScreenPolicy.mustShow).
        // Shake to Show Controls turned on or off (Settings): Shake to Undo follows while hidden.
        .onChange(of: shakeShowsControls) { _, _ in applyShakeToUndo() }
        .onReceive(client.displayView.$externalScreenID.receive(on: RunLoop.main)) { id in
            guard id != externalScreenID else { return }
            if externalScreenID != nil {
                zoom.reset()
                // An event, with nothing that lasts to put the interface away again for: an iPad stays as it is.
                if isPadDevice { fittingExternalWindow = false } else { showChrome(by: "display changed", person: false) }
            }
            externalScreenID = id
        }
        .onChange(of: FullScreenPolicy.mustShow(fullScreenSituation)) { _, reason in
            if let reason, chrome != .shown || (fittingExternalWindow && reason != .window) {
                showChrome(by: reason.rawValue, person: false)
            }
        }
        // A new iPad connection hides the interface once (`autoHidePending`); something of the person's opened
        // first ends the wait.
        .onChange(of: FullScreenPolicy.hideAllowed(fullScreenSituation), initial: true) { _, _ in autoHideInterface() }
        .onChange(of: fullScreenSituation.somethingOpen) { _, open in if open { autoHidePending = false; shownByItself = false } }
        .onAppear {
            overlay.onSillMenu = { summonSillMenu() }
            overlay.dockScrubs = { PointerLockPolicy.wants(pointerLockSituation) }
        }
        // The stream rate follows the panel (`StreamClient.wantedFPS`): re-send when Low Power Mode
        // toggles or the screen's mode changes. Both notifications can arrive off the main thread.
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            sendViewport(after: 0.25)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.modeDidChangeNotification).receive(on: RunLoop.main)) { _ in
            sendViewport(after: 0.25)
        }
        // Away from home the stream rate follows the route (60 fps through a VPN or the internet): a
        // session that stops being away (the move home) asks for its full rate whatever path it took
        // (docs/remote-bundle-plan.md §7.3).
        .onChange(of: client.remoteRoute) { _, _ in sendViewport() }
        // The link's line over the stream (§6.7): a report arriving or clearing, or the panel, the
        // drawer or the pairing overlay opening or closing over it.
        .onChange(of: linkReportLine, initial: true) { _, _ in updateLinkLine() }
        .onChange(of: linkLineAllowed) { _, _ in updateLinkLine() }
        // The off-console view (docs/off-console-plan.md): VoiceOver hears what the picture is, once, as it comes.
        .onChange(of: client.lockView) { _, on in if on { AccessibilityNotification.Announcement(LockedMac.viewLine).post() } }
        // The tour: the first picture starts its beat; an outside link puts it aside and back.
        .onChange(of: pictureReady, initial: true) { _, ready in if ready { pictureCame() } }
        // The bar's own controls used, by a tap or by VoiceOver, Switch Control, Voice Control or
        // Full Keyboard Access (none of which makes a touch): something happening, for its rule.
        .onChange(of: drawerOpen) { _, _ in client.noteAction() }
        .onChange(of: settingsOpen) { _, _ in client.noteAction() }
        .onChange(of: keyboardShown) { _, _ in client.noteAction() }
        .onChange(of: client.macTextFocus) { _, focus in macTextFocusChanged(focus) }
        .onChange(of: textScale) { _, _ in client.noteAction() }
        .onChange(of: tourCard, initial: true) { _, card in tourCardChanged(card) }
        .onChange(of: tourVoiceOver) { _, _ in carryTour(reason: "VoiceOver") }
        // The session is over: a decision still waiting out its beat must not land in the next
        // session's `client.tourSession`.
        .onDisappear {
            client.cancelVoiceCommand()
            tourWait?.cancel()
            tourWait = nil
            // The proxy holds this closure, and the closure this screen (and so the proxy): let it go.
            overlay.onSillMenu = nil
            overlay.dockScrubs = nil
            lockedMouse.setActive(false)
            overlay.pointerLocked = false
            // Shake to Undo back for the rest of the app, should this screen go while hidden.
            if shakeToUndoTurnedOff {
                UIApplication.shared.applicationSupportsShakeToEdit = true
                shakeToUndoTurnedOff = false
            }
        }
    }

    private var isPadDevice: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // MARK: The link's line

    /// What the Mac's report says for the line now: nil while the link keeps up.
    private var linkReportLine: String? {
        let host = client.settings.host
        return AwayCopy.streamLine(link: host?.link, away: host?.away, mac: client.macName.isEmpty ? "Mac" : client.macName,
                                   onIPad: isPadDevice)
    }

    /// Nothing open over the stream: the Settings panel (which has the callout), the drawer, the
    /// pairing overlay, the first-run tour (its dim and card; VoiceOver is on its card meanwhile).
    private var linkLineAllowed: Bool { !settingsOpen && !drawerOpen && !overlayShown && !tourOnScreen }

    /// The clipboard's chip shows where the link's line may, and not over a thumbnail's lights or the
    /// settings pane (the Settings panel has its own Paste), nor while the files' chip shows in its place.
    private var clipboardChipAllowed: Bool { fileChipAllowed && !FileChip.shows(client) }

    /// The files' chip (FileChip): where the clipboard's may show (the Settings panel has the Files rows and
    /// their line).
    private var fileChipAllowed: Bool { linkLineAllowed && windowMenu == nil }

    /// The chip itself on screen, not its note in its place: its time runs only then.
    private var clipboardChipOnScreen: Bool {
        clipboardChipAllowed && client.clipboardChip && client.clipboardNote == nil && client.recordingNote == nil && tourTargets[.stream] != nil
    }

    /// Runs LinkLine on the report and what is open, says the line once a spell, and looks again at
    /// the linger's end.
    private func updateLinkLine() {
        if let words = linkLine.update(report: linkReportLine, allowed: linkLineAllowed, now: ProcessInfo.processInfo.systemUptime) {
            AccessibilityNotification.Announcement(words).post()
            #if DEBUG
            print("link: the stream's line “\(words)” (announced)")
            #endif
        }
        linkLineCheck?.cancel()
        linkLineCheck = nil
        guard let at = linkLine.recheckAt else { return }
        linkLineCheck = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0.01, at - ProcessInfo.processInfo.systemUptime)))
            if !Task.isCancelled { updateLinkLine() }
        }
    }

    /// The line as it shows over the stream now, or nil.
    private var shownLinkLine: String? { linkLine.visible ? linkLine.text : nil }

    /// The line over the stream: the off-console view's while it lasts and nothing is open over the stream
    /// (LockedMac.viewLine; docs/off-console-plan.md), else the link's.
    private var streamLine: String? {
        if client.lockView { return linkLineAllowed ? LockedMac.viewLine : nil }
        return shownLinkLine
    }
    /// The off-console view's line takes three lines at most, the link's two (an iPad's three: it says how to open Settings too).
    private var streamLineLines: Int { client.lockView || isPadDevice ? 3 : 2 }

    // MARK: Viewport

    /// Tells the host the panel size and text scale, now or after `delay` seconds. A newer call
    /// replaces a pending one, so a burst of changes sends only the last. Nothing goes out until the
    /// panel has been measured, or while disconnected. The first iPad viewport also carries the
    /// native allocation, including the toolbar's space in landscape, without changing panel sizing.
    private func sendViewport(after delay: Double = 0) {
        pendingViewport?.cancel()
        pendingViewport = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
            }
            guard client.connected, panelSize.width > 0, panelSize.height > 0 else { return }
            let fps = StreamClient.wantedFPS(remote: client.awayCapsFrameRate)
            var nativeSize: Viewport.ExtendedDesktopSize?
            if client.lastViewport == nil {
                guard let initial = IPadViewportSizing.initialSurface(
                    panel: panelSize, available: availableSize, room: hiddenRoomSize, isPad: isPadDevice) else { return }
                if isPadDevice {
                    nativeSize = .init(width: Double(initial.width), height: Double(initial.height))
                }
            }
            // The room with the controls hidden (phase 2b): none before the screen has measured one.
            let room = hiddenRoomSize.width > 0 && hiddenRoomSize.height > 0
                ? ViewportRoom(width: Double(hiddenRoomSize.width), height: Double(hiddenRoomSize.height)) : nil
            #if DEBUG
            print("viewport: \(Self.points(panelSize.width))×\(Self.points(panelSize.height)) pt, scale "
                  + (textScale.map { TextScale.number($0) } ?? "off") + ", \(fps) fps"
                  + (room.map { ", room \(Self.points(CGFloat($0.width)))×\(Self.points(CGFloat($0.height))) pt" } ?? ""))
            #endif
            var viewport = Viewport(width: Double(panelSize.width),
                                    height: Double(panelSize.height),
                                    scale: textScale,
                                    fps: fps, extendedDesktop: nativeSize)
            viewport.room = room
            client.sendViewport(viewport)
            askDefaultExtendedDesktop()
        }
    }

    /// The work screen as this connection's first screen (StreamClient.askDefaultWorkScreen, WorkScreenDefault): looked at
    /// again as the first viewport goes out, when it becomes selectable, and when the Mac's parts change.
    private func askDefaultExtendedDesktop() {
        guard harnessSafeArea == nil else { return }
        client.askDefaultWorkScreen()
    }

    #if DEBUG
    /// A length for the console: whole points as whole numbers (within a hundredth: a scaled harness
    /// screen measures 693.99…), anything else to a tenth.
    private static func points(_ value: CGFloat) -> String {
        abs(value - value.rounded()) < 0.01 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)
    }

    /// `larger picture: the switch on, the Desktop streams: the standard arrangement`, or `…, a window
    /// streams: Larger Picture above a 301 pt keyboard`, with `(held … while Settings is open)` while
    /// the panel holds it; nothing while the switch is off and nothing is held (the other gates'
    /// consoles stay as they were).
    private func largerPictureLine(_ keyboard: CGFloat?) -> String {
        guard largerPicture || largerPictureHeld != nil || keyboard != nil else { return "" }
        let streaming: String
        switch client.active {
        case .none: streaming = "nothing streams"
        case .desktop: streaming = "the Desktop streams"
        case .window: streaming = "a window streams"
        }
        var line = "larger picture: the switch " + (largerPicture ? "on" : "off") + ", " + streaming + ": "
        line += keyboard.map { "Larger Picture above a \(Self.points($0)) pt keyboard" } ?? "the standard arrangement"
        if let held = largerPictureHeld { line += " (held " + (held ? "on" : "off") + " while Settings is open)" }
        return line
    }

    /// The harness's arguments that act once the stream screen shows (ContentView's contract), once
    /// per launch. `-SillKeyboard 1` brings the software keyboard up for real in a live session (the
    /// mock only lights the button, from its init); `-SillKeyboardToggle <s>[,<s>…]` toggles it at
    /// those seconds as the Keyboard button does, a stand-in for a tap. In a live session (the
    /// normal app with `-SillConnect`, or `-SillLive 1`) `-SillDrawer 1`, `-SillSettings 1` and
    /// `-SillScaleOpen 1` (with `-SillScale`) open theirs 1.5 s in, once the Desktop has started
    /// (`-SillSettingsCloseAt <s>` closes the panel again s seconds in):
    /// its start closes a drawer opened before it, and the normal app has no harness to pass them
    /// in at the start.
    private func runLaunchArguments() {
        guard !Self.launchArgumentsRan else { return }
        Self.launchArgumentsRan = true
        let defaults = UserDefaults.standard
        let live = !client.mockDiscovery
        func after(_ seconds: Double, _ step: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: step)
        }
        // `-SillRecordFor S` (#284): Start Recording 3 s in (as Record Sound says), then its count, stopped S s after
        // the light.
        let recordFor = defaults.double(forKey: "SillRecordFor")
        if recordFor > 0, live {
            after(3) { client.startRecording() }
            after(3 + Double(RecordingPolicy.countFrom) + recordFor) { client.stopRecording(.stop) }
        }
        if defaults.bool(forKey: "SillKeyboard"), live {
            after(0.5) {
                print("keyboard: -SillKeyboard 1, the input view takes first responder")
                overlay.setKeyboard(shown: true)
            }
        }
        let times = (defaults.string(forKey: "SillKeyboardToggle") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 >= 0 }
        for time in times {
            after(time) {
                print("keyboard: toggled at \(Self.points(CGFloat(time))) s, as the Keyboard button does (it was "
                      + (keyboardShown ? "up" : "down") + ")")
                closeSettings(.bar)
                overlay.toggleKeyboard()
            }
        }
        // `-SillTurnAt <s>[,<s>…]`: at each second the scene is asked for the other orientation (upright
        // or sideways, from the screen's shape then), a turn mid-session with no hand on the simulator
        // (an iPhone's; iPadOS's windowing refuses it, and says so).
        let turns = (defaults.string(forKey: "SillTurnAt") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 >= 0 }
        for time in turns {
            after(time) {
                for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                    let bounds = scene.keyWindow?.bounds ?? .zero
                    let mask: UIInterfaceOrientationMask = bounds.width > bounds.height ? .portrait : .landscapeRight
                    print("turn: at \(Self.points(CGFloat(time))) s, asking for " + (mask == .portrait ? "portrait" : "landscape"))
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                        print("turn: refused: \(error.localizedDescription)")
                    }
                }
            }
        }
        // `-SillAXDump <s>`: s seconds in, the screen's accessibility elements in the order the
        // accessibility tree hands them out (VoiceOver's order, without VoiceOver), labels and frames.
        let dump = defaults.double(forKey: "SillAXDump")
        if dump > 0 { after(dump) { Self.accessibilityDump() } }
        // `-SillAXAction '<label>|<action>'`: half a second after the dump, that element's custom action.
        if dump > 0, let spec = defaults.string(forKey: "SillAXAction") { after(dump + 0.5) { Self.accessibilityPerform(spec) } }
        // `-SillLargerPictureToggle <s>[,<s>…]`: Larger Picture switched at those seconds, as the
        // Settings panel's switch does (saved; without `-Sill.largerPicture`, which would hold it).
        let toggles = (defaults.string(forKey: "SillLargerPictureToggle") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 >= 0 }
        for time in toggles {
            after(time) {
                largerPicture.toggle()
                print("harness: Larger Picture switched " + (largerPicture ? "on" : "off") + " at " + Self.points(CGFloat(time)) + " s"
                      + (largerPictureHeld != nil ? "; the Settings panel is open, so it applies when the panel closes" : ""))
            }
        }
        // `-SillZoom 'S@X,Y[; T S@X,Y …]'`: the picture's zoom for photos (StreamZoom): at T seconds (1
        // without one), one pinch step of factor S about that fraction of the picture's pane (its middle
        // without one), then the lift's settle, as two fingers would leave it: `2.5@0.3,0.4`, then
        // `3 0.1` for a pinch all the way out. In the mock too.
        for (time, factor, point) in Self.zoomSteps(defaults.string(forKey: "SillZoom") ?? "") {
            after(time) {
                var z = zoom.zoom
                let size = z.pane
                guard size.width > 0, size.height > 0 else { print("harness: -SillZoom: no picture pane yet"); return }
                let at = CGPoint(x: point.x * size.width, y: point.y * size.height)
                z.pinch(factor: factor, from: at, to: at, in: size)
                z.settle()
                zoom.set(z)
                print("harness: -SillZoom \(factor)@\(point.x),\(point.y): " + Self.zoomLine(z))
            }
        }
        // `-SillHitTest 'S x,y[; x,y …]'`: at S seconds, what UIKit's hit test finds at each point of the
        // window (its points), for the zoom's gate: a zoomed picture never under the bar's or the keys'
        // touches (StreamZoom; HEVCDisplayView takes none).
        let probe = (defaults.string(forKey: "SillHitTest") ?? "").split(separator: ";").map { $0.split(separator: " ").map(String.init) }
        if let first = probe.first, first.count == 2, let time = Double(first[0]) {
            let points = ([first[1]] + probe.dropFirst().compactMap { $0.first }).compactMap { item -> CGPoint? in
                let xy = item.split(separator: ",").compactMap { Double($0) }
                return xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
            }
            after(time) {
                guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
                for point in points {
                    let hit = window.hitTest(point, with: nil)
                    print("harness: hit test at (\(Self.points(point.x)), \(Self.points(point.y))): "
                          + (hit.map { String(describing: type(of: $0)) } ?? "nothing") + ", the zoom " + Self.zoomLine(zoom.zoom))
                }
            }
        }
        // Full screen (FullScreenDebug; docs/full-screen-plan.md): hidden or shown at these seconds, as Settings ›
        // Full Screen and the swipe in do; a swipe in played; a shake.
        let fullScreen = FullScreenDebug.current
        for time in fullScreen.toggles {
            after(time) {
                print("harness: full screen toggled at " + Self.points(CGFloat(time)) + " s (the controls were " + (chrome == .shown ? "shown" : "hidden") + ")")
                if chrome == .shown { hideChrome(by: "the harness") } else { showChrome(by: "the harness") }
            }
        }
        for time in fullScreen.swipes {
            // Its progress in five steps of 0.1, 30 ms apart, then its lift at a flick's speed.
            for step in 1...5 {
                after(time + Double(step) * 0.03) {
                    let width = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.width }.first ?? 1000
                    revealMoved(step == 1 ? .began : .changed, travel: width * 0.1 * CGFloat(step), speed: 0, width: width)
                }
            }
            after(time + 0.2) {
                let width = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.width }.first ?? 1000
                print("harness: a swipe in from the left edge played at " + Self.points(CGFloat(time)) + " s")
                revealMoved(.ended, travel: width * 0.5, speed: 600, width: width)
            }
        }
        for time in fullScreen.takeBacks {
            // In 60 % of the width in six steps 30 ms apart, then lifted moving back at 1,500 pt/s: it springs back.
            for step in 1...6 {
                after(time + Double(step) * 0.03) {
                    let width = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.width }.first ?? 1000
                    revealMoved(step == 1 ? .began : .changed, travel: width * 0.1 * CGFloat(step), speed: 0, width: width)
                }
            }
            after(time + 0.25) {
                let width = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.width }.first ?? 1000
                print("harness: a swipe in taken back at " + Self.points(CGFloat(time)) + " s")
                revealMoved(.ended, travel: width * 0.6, speed: -1500, width: width)
            }
        }
        for time in fullScreen.shakes {
            after(time) {
                print("harness: a shake at " + Self.points(CGFloat(time)) + " s")
                let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                NotificationCenter.default.post(name: .sillDeviceShaken, object: window)
            }
        }
        if fullScreen.startHidden, fullScreen.hint == .every { showHint() }
        guard live else { return }
        client.runSoundArguments()
        // `-SillDesktopTapAt <s>[,<s>…]` (live): the Desktop button tapped at those seconds, as a finger does
        // (StreamClient.tapDesktop: with the Desktop streaming on a Mac of two stops or more, the next stop), so
        // a gate can show that full screen keeps the stop the Desktop is on (docs/full-screen-plan.md).
        for time in (defaults.string(forKey: "SillDesktopTapAt") ?? "").split(separator: ",").compactMap({ Double($0) }) {
            after(time) {
                print("harness: the Desktop button tapped at " + Self.points(CGFloat(time)) + " s (it read \"" + client.desktopButton.label + "\")")
                client.tapDesktop()
            }
        }
        if defaults.bool(forKey: "SillDrawer") {
            after(1.5) { print("harness: the drawer opened"); withAnimation(.easeOut(duration: 0.18)) { drawerOpen = true } }
        }
        if defaults.bool(forKey: "SillSettings") {
            after(1.5) { print("harness: the Settings panel opened"); openSettings() }
            // `-SillSettingsCloseAt <s>`: closed again s seconds in, as Done does (the clipboard's chip
            // waiting under it, then showing: docs/clipboard-plan.md).
            let closeAt = defaults.double(forKey: "SillSettingsCloseAt")
            if closeAt > 1.5 { after(closeAt) { print("harness: the Settings panel closed"); closeSettings(.harness) } }
        }
        // `-SillScaleScript '<s> <scale|off>[; …]'`: Aa's value set s seconds in, as the ruler's release
        // sets it, whatever streams (a synthetic host streams only the Desktop, over which Aa is dimmed):
        // the viewport it sends (the console's `viewport: …` line), and the host's `win.fitOff` for a
        // scale then Off (issue #179). A test hook: the bars never send a scale while Aa is dimmed.
        for step in (defaults.string(forKey: "SillScaleScript") ?? "").split(separator: ";") {
            let parts = step.split(separator: " ")
            let time = parts.count == 2 ? Double(parts[0]) : nil
            let off = parts.count == 2 && parts[1].lowercased() == "off"
            let scale = parts.count == 2 ? Double(parts[1]).map { TextScale.snap($0, offered: false) } : nil
            guard let time, time >= 0, off || scale != nil else {
                print("harness: -SillScaleScript: “\(step.trimmingCharacters(in: .whitespaces))” is not “<s> <scale|off>”; skipped")
                continue
            }
            after(time) {
                print("harness: Aa set to " + (off ? "Off" : TextScale.title(at: scale!)) + " at " + Self.points(CGFloat(time)) + " s")
                textScale = off ? nil : scale
            }
        }
    }
    private static var launchArgumentsRan = false

    /// `-SillZoom`'s steps: (seconds, factor, the fraction of the pane); none for what does not read.
    static func zoomSteps(_ text: String) -> [(Double, CGFloat, CGPoint)] {
        text.split(separator: ";").compactMap { item in
            let words = item.split(separator: " ", omittingEmptySubsequences: true)
            guard words.count == 1 || words.count == 2 else { return nil }
            let time = words.count == 2 ? Double(words[0]) : 1
            let parts = words[words.count - 1].split(separator: "@")
            guard let time, time >= 0, let factor = Double(parts[0]), factor > 0, parts.count <= 2 else { return nil }
            let xy = parts.count == 2 ? parts[1].split(separator: ",").compactMap { Double($0) } : [0.5, 0.5]
            guard xy.count == 2 else { return nil }
            return (time, CGFloat(factor), CGPoint(x: xy[0], y: xy[1]))
        }
    }

    /// "2.50×, offset (125.0, 60.0) in a 1000×650 pt pane", for the console.
    static func zoomLine(_ z: StreamZoom) -> String {
        String(format: "%.2f×, offset (%.1f, %.1f) in a %@×%@ pt pane", z.scale, z.offset.width, z.offset.height,
               points(z.pane.width), points(z.pane.height))
    }

    /// `-SillAXDump`: walks the key window as an assistive technology does (an element, else its
    /// `accessibilityElements`, else its element count, else its subviews) and prints one line per
    /// element: "ax: 1 Apps (14,454 76×50)".
    static func accessibilityDump() {
        guard let elements = accessibilityElementsInOrder() else { print("ax: no key window"); return }
        for (i, element) in elements.enumerated() {
            let f = element.accessibilityFrame
            let label = element.accessibilityLabel ?? element.accessibilityValue ?? "(no label)"
            // What VoiceOver says after the name: the value, the hint, dimmed and adjustable (Aa's
            // Off and its dimmed state over the Desktop, issue #179); and its actions (the version's Copy).
            var said: [String] = []
            if element.accessibilityLabel != nil, let value = element.accessibilityValue, !value.isEmpty { said.append("value “\(value)”") }
            if let hint = element.accessibilityHint, !hint.isEmpty { said.append("hint “\(hint)”") }
            if element.accessibilityTraits.contains(.notEnabled) { said.append("dimmed") }
            if element.accessibilityTraits.contains(.adjustable) { said.append("adjustable") }
            if let actions = element.accessibilityCustomActions, !actions.isEmpty {
                said.append("actions " + actions.map { "“\($0.name)”" }.joined(separator: ", "))
            }
            print("ax: \(i + 1) \(label) (\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height)))"
                  + (said.isEmpty ? "" : ": " + said.joined(separator: ", ")))
        }
    }

    /// The key window's accessibility elements in the order the tree hands them out.
    private static func accessibilityElementsInOrder() -> [NSObject]? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        var elements: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ object: Any, _ depth: Int) {
            guard depth < 60, seen.count < 5000, let element = object as? NSObject, !element.accessibilityElementsHidden,
                  seen.insert(ObjectIdentifier(element)).inserted else { return }
            if element.isAccessibilityElement { elements.append(element); return }
            if let children = element.accessibilityElements, !children.isEmpty {
                children.forEach { visit($0, depth + 1) }
                return
            }
            let count = element.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                (0..<count).forEach { if let child = element.accessibilityElement(at: $0) { visit(child, depth + 1) } }
                return
            }
            if let view = element as? UIView {
                view.subviews.filter { !$0.isHidden && $0.alpha > 0 }.forEach { visit($0, depth + 1) }
            }
        }
        visit(window, 0)
        return elements
    }

    /// `-SillAXAction '<label>|<action>'`: performs the custom action of that name on the first element
    /// whose label begins with that label, as VoiceOver's actions rotor does, and says what the
    /// clipboard holds after it (the version's Copy: docs/version-label-plan.md).
    static func accessibilityPerform(_ spec: String) {
        let parts = spec.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { print("ax: -SillAXAction wants '<label>|<action>'"); return }
        guard let element = accessibilityElementsInOrder()?.first(where: { ($0.accessibilityLabel ?? "").hasPrefix(parts[0]) }) else {
            print("ax: no element whose label begins “\(parts[0])”"); return
        }
        guard let action = element.accessibilityCustomActions?.first(where: { $0.name == parts[1] }) else {
            print("ax: “\(element.accessibilityLabel ?? "")” has no action “\(parts[1])”"); return
        }
        let done: Bool
        if let handler = action.actionHandler { done = handler(action) }
        else if let target = action.target as? NSObject { _ = target.perform(action.selector, with: action); done = true }
        else { done = false }
        print("ax: performed “\(action.name)” on “\(element.accessibilityLabel ?? "")”: \(done); the clipboard holds "
              + (UIPasteboard.general.string.map { "“\($0)”" } ?? "no text"))
    }
    #endif

    private func closeWindowMenu() { windowMenu = nil }

    /// Pair This iPad…, or an outside link waiting for its confirmation.
    private var overlayShown: Bool { client.manualPairingUIEnabled && (pairingOverlay || client.pendingLink != nil) }

    /// Who two fingers' pinch on the picture belongs to now: the picture's zoom, or the Mac's own pinch under
    /// Zoom on ‹Mac› for a Mac that takes it (PinchRouting).
    private var fingersPinch: PinchRouting.Owner {
        PinchRouting.owner(.fingers, zoomOnMac: pinchZoomsMac, macTakesPinch: PinchRouting.macTakes(client.hostPinch))
    }

    /// The tour's features with Pinch and Rotate on ‹Mac› as fingers have them now (TourFeatures.pinchOnMac): the
    /// picture's card says what a pinch does.
    private func withPinch(_ features: TourFeatures) -> TourFeatures {
        var f = features
        f.pinchOnMac = fingersPinch == .mac
        f.rotateOnMac = PinchRouting.turns(.fingers, zoomOnMac: pinchZoomsMac, rotate: rotateOnMac,
                                           macTakesPinch: PinchRouting.macTakes(client.hostPinch))
        return f
    }

    /// What is open over the stream that takes the keyboard for itself or must keep keys from the Mac
    /// (HardwareKeyboardPolicy.Taker): while any is, a hardware keyboard's hold lets go, and it comes
    /// back when the last closes.
    private var keyboardTakers: Set<HardwareKeyboardPolicy.Taker> {
        var takers: Set<HardwareKeyboardPolicy.Taker> = []
        if settingsOpen { takers.insert(.settings) }
        if overlayShown { takers.insert(.pairing) }
        if tour != nil { takers.insert(.tour) }
        if drawerOpen { takers.insert(.drawer) }
        if menusOpen || menuOpen || displayMenuOpen || workspaceMenuOpen || windowMenu != nil { takers.insert(.menus) }
        if canvasPresented || client.appUpdatePresented { takers.insert(.workspace) }
        if client.audioRouteChooserPresented { takers.insert(.audio) }
        if scenePhase != .active { takers.insert(.inactive) }
        return takers
    }

    /// Pair This iPad…: the panel and the keyboard are put away first, so no key reaches the Mac
    /// while the code is typed, then the overlay covers the stream. What an earlier pairing left
    /// (a "Paired with…" whose fade never ran, an error) goes first: the overlay would show it,
    /// and a stale "Paired" closed it after a second.
    private func openPairingOverlay() {
        guard client.manualPairingUIEnabled else { return }
        putAwayForOverlay()
        client.cancelPairing()
        withAnimation(.easeOut(duration: 0.2)) { pairingOverlay = true }
    }

    /// An outside link to confirm over the stream. The overlay is held open, not shown only while
    /// the link waits: Pair clears the link, and the overlay went with it, before "Pairing with…",
    /// any error or "Paired with…" could show. A pairing still running is left alone; one that
    /// ended earlier leaves nothing behind.
    private func openLinkOverlay() {
        guard client.manualPairingUIEnabled else { return }
        putAwayForOverlay()
        if !pairingOverlay {
            switch client.pairing {
            case .working, .idle: break
            case .failed, .paired: client.pairing = .idle
            }
        }
        withAnimation(.easeOut(duration: 0.2)) { pairingOverlay = true }
    }

    private func putAwayForOverlay() {
        closeSettings(.overlay)
        withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
        windowMenu = nil
        overlay.setKeyboard(shown: false)
    }

    /// Larger Picture in effect now (PhonePortraitLayout's rule): the switch, while a window streams.
    /// The Desktop, which Aa never resizes, and nothing streaming keep the standard arrangement.
    private var largerPictureNow: Bool {
        PhonePortraitLayout.largerPicture(switchOn: largerPicture, streaming: .init(client.active))
    }

    /// Opens Settings, the whole-screen pane (docs/settings-pane-plan.md): the drawer and the traffic lights
    /// go, and the keyboard goes down: with the overlay not first responder no hardware key
    /// reaches the Mac, and Esc (or ⌘.) reaches the pane's Done instead. It comes up from the bottom edge (a
    /// fade under Reduce Motion). While it is open the arrangement under it keeps the Larger Picture it opened
    /// with (`largerPictureHeld`): a change of the switch, or of what streams, applies as it closes, so the
    /// layouts under the pane never change, and no viewport goes to the Mac, while it shows.
    /// The Mac's keyboard focus entered or left a text field (`MacState.textFocus`): the keyboard comes up or goes down with
    /// it, with no hardware keyboard attached (TextFocusKeyboard).
    private func macTextFocusChanged(_ focus: Bool?) {
        guard let focus else { textFocusKeyboard.reset(); return }
        switch textFocusKeyboard.changed(focus: focus, hardwareKeyboard: overlay.policy.attached, keyboardShown: keyboardShown) {
        case .show: overlay.setKeyboard(shown: true)
        case .hide: overlay.setKeyboard(shown: false)
        case .none: break
        }
    }

    private func openSettings() {
        guard !client.isSecondaryScene, !settingsOpen else { return }
        withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
        windowMenu = nil
        keyboardBeforeSettings = keyboardShown
        overlay.setKeyboard(shown: false)
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: SettingsPane.openSeconds, bounce: 0)) {
            settingsOpen = true
            largerPictureHeld = largerPictureNow
        }
    }

    /// Closes Settings for `why` (SettingsPane.Close): back to the stream screen (Done, Esc, ⌘., the VoiceOver
    /// escape gesture, the harness), the keyboard comes back if the pane took it down and VoiceOver reads the
    /// screen afresh once the pane has gone; otherwise what comes next decides about the keyboard (the pairing
    /// overlay, the tour, full screen, a bar's control). It goes down to the bottom edge.
    private func closeSettings(_ why: SettingsPane.Close) {
        guard settingsOpen else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: SettingsPane.closeSeconds)) {
            settingsOpen = false
            largerPictureHeld = nil
        } completion: {
            if why.backToStream, !settingsOpen { AccessibilityNotification.ScreenChanged().post() }
        }
        if why.backToStream, keyboardBeforeSettings { overlay.setKeyboard(shown: true) }
        keyboardBeforeSettings = false
    }

    /// The bars' way to Settings (TopBar, PortraitStreamScreen): open, or close; `restoreKeyboard` false from
    /// the Apps and Keyboard buttons, which decide about the keyboard themselves (a bar's control), true from
    /// the Settings button (the person's own close; under the pane, as are they).
    private func setSettings(_ open: Bool, restoreKeyboard: Bool = true) {
        if open { openSettings() } else { closeSettings(restoreKeyboard ? .done : .bar) }
    }

    /// `then`, once Settings, closed for `why`, has gone, when what follows waits for it (SettingsPane.Close's
    /// `waitsForClose`: the tour, full screen), and only if the session is still the one it closed in.
    private func afterSettings(_ why: SettingsPane.Close, _ then: @escaping @MainActor () -> Void) {
        guard why.waitsForClose else { then(); return }
        let mark = client.connectedAt
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(SettingsPane.closeSeconds))
            guard sameSession(mark) else { return }         // the session ended meanwhile
            then()
        }
    }

    /// The Menus pull-down opened: the drawer, a thumbnail's lights and the Settings panel go, one
    /// thing open at a time; the keyboard stays as it is (the plan's §7.5). The panel had taken it
    /// down, so it comes back, but only when the pull-down goes: raised now, the software keyboard
    /// would come up, and key focus move, under the open menu.
    private func menusOpened() {
        menuOpen = true
        keyboardAfterMenus = settingsOpen && keyboardBeforeSettings
        #if DEBUG
        if settingsOpen { print("menus: the pull-down opened over the Settings panel, which closes; the keyboard " + (keyboardAfterMenus ? "comes back when the pull-down goes" : "was down before it")) }
        #endif
        closeSettings(.bar)
        windowMenu = nil
        withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
        menusOpen = true
    }

    private func menusClosed() {
        menuOpen = false
        #if DEBUG
        if keyboardAfterMenus { print("menus: the pull-down went; the keyboard back up, as before the Settings panel") }
        #endif
        if keyboardAfterMenus { overlay.setKeyboard(shown: true) }
        keyboardAfterMenus = false
        menusOpen = false
    }

    // MARK: Full screen

    /// The interface is hidden (docs/full-screen-plan.md): the picture alone, in the screen's room.
    private var chromeHidden: Bool { chrome == .hidden }

    private var externalFitAction: ExternalFitAction? {
        guard let id = externalScreenID, !fittingExternalWindow, !chromeHidden,
              let mode = ExternalPictureFit.option(external: true, situation: fullScreenSituation) else { return nil }
        func currentScreen() -> UIScreen? {
            guard let screen = client.displayView.window?.windowScene?.screen,
                  ObjectIdentifier(screen) == id, client.displayView.externalScreenID == id,
                  ExternalPictureFit.option(external: true, situation: fullScreenSituation) == mode else { return nil }
            return screen
        }
        return ExternalFitAction(mode: mode, scale: { [zoom] in zoom.zoom.scale }, magnify: { scale, alignment in
            guard let screen = currentScreen() else { return }
            var picture = zoom.zoom
            let rect = HEVCDisplayView.videoRect(in: CGRect(origin: .zero, size: picture.pane),
                                                 videoSize: client.videoSize, screenScale: screen.scale)
            picture.setPictureScale(scale, alignment: alignment, videoRect: rect)
            zoom.set(picture)
            client.noteAction()
        }) {
            guard currentScreen() != nil else { return }
            switch mode {
            case .screen:
                hideChrome(by: "external screen")
            case .window:
                fittingExternalWindow = true
                client.noteAction()
            }
        }
    }

    /// Full screen's edges on the window: the swipe in from the left edge and the pointer at the edge while the
    /// interface is hidden (while it shows nothing of full screen's listens), the shake, whether the window
    /// covers the screen, and its safe area.
    private var fullScreenEdges: FullScreenEdges {
        FullScreenEdges(
            hidden: chrome != .shown,
            onReveal: { state, travel, speed, width in revealMoved(state, travel: travel, speed: speed, width: width) },
            onDwell: { showChrome(by: "the pointer at the left edge") },
            onShake: {
                if FullScreenPolicy.shakeShows(chrome, switchOn: shakeShowsControls) {
                    showChrome(by: "a shake")
                } else if chrome != .shown {
                    #if DEBUG
                    print("full screen: a shake, and Shake to Show Controls is off: the controls stay hidden")
                    #endif
                }
            },
            onCoverage: { coversScreen = $0 },
            onInsets: { e in
                let now = FullScreenPolicy.Insets(top: e.top, left: e.left, bottom: e.bottom, right: e.right)
                windowInsets = now
                if chrome == .shown { shownInsets = now }
            },
            pointerLock: PointerLockPolicy.wants(pointerLockSituation),
            onPointerLocked: { pointerLockChanged($0) },
            onIPad: isPadDevice,
            menuSwipeArmed: chrome != .shown || FullScreenPolicy.hideAllowed(fullScreenSituation),
            menuContext: {
                let s = fullScreenSituation
                return (chrome, FullScreenPolicy.hideAllowed(s) && closesMenuByHand, s.somethingOpen,
                        Double(windowInsets?.top ?? 0))
            },
            onMenuSwipe: { verdict in
                switch verdict {
                case .open: showChrome(by: "two fingers down from the top")
                case .close: if closesMenuByHand { hideChrome(by: "two fingers up") }
                case .macScroll, .notApplicable: break
                }
            })
    }

    /// What pointer lock weighs (PointerLockPolicy): the iPad's main scene on its own screen, streaming, Sill's menu
    /// away and nothing of Sill's open over the picture.
    private var pointerLockSituation: PointerLockPolicy.Situation {
        let s = fullScreenSituation
        return PointerLockPolicy.Situation(onIPad: isPadDevice,
                                           mainScene: !client.isSecondaryScene && externalScreenID == nil,
                                           streaming: s.streaming,
                                           menuHidden: chrome == .hidden,
                                           somethingOpen: s.somethingOpen || s.tour || s.pairing || canvasPresented || settingsOpen)
    }

    /// The system locked the pointer to this scene, or let it go: GCMouse drives the Mac's pointer only while it is
    /// locked; otherwise the input view's touch, hover and scroll paths do, as before (a refusal in Split View or
    /// Stage Manager included).
    private func pointerLockChanged(_ locked: Bool) {
        pointerLocked = locked
        overlay.pointerLocked = locked
        if locked {
            lockedMouse.send = { [client] in client.sendInput($0) }
            lockedMouse.allowed = { [overlay] in overlay.remoteInputAllowed }
            lockedMouse.feed = { [client] in let f = client.pointerFeedState; return (f.anchor, f.reseeds) }
            lockedMouse.pictureSize = { [client] in
                PictureFit.rect(in: client.displayView.bounds, videoSize: client.videoSize,
                                screenScale: client.displayView.window?.windowScene?.screen.scale,
                                pan: client.pictureFillPan).size
            }
            lockedMouse.setPointer = { [client] in client.setOwnPointer($0, from: .trackpad) }
            lockedMouse.scroll = { [overlay] in overlay.view?.lockedMouseScrolled($0) }
            overlay.lockedPlace = { [lockedMouse] in lockedMouse.cursor }
        }
        lockedMouse.setActive(locked)
    }

    /// What FullScreenPolicy weighs: whether a hide may start, and the interface must come back by itself (the
    /// tour, a pairing, the Mac's cover or off-console view, nothing streaming, the window no longer filling the
    /// screen). The link's line is no reason: it shows over the hidden picture by itself (`LinkLineView`).
    private var fullScreenSituation: FullScreenPolicy.Situation {
        FullScreenPolicy.Situation(coversScreen: coversScreen,
                                   streaming: client.active != .none,
                                   somethingOpen: settingsOpen || drawerOpen || menusOpen || windowMenu != nil,
                                   tour: tour != nil,
                                   pairing: overlayShown,
                                   lockCover: client.lockShade != nil,
                                   offConsoleView: client.lockView)
    }

    /// Settings › Full Screen's row: dimmed while a hide could not start (nothing streams, the window does
    /// not fill the screen, something that would bring the controls straight back); the panel itself is
    /// not counted, as the row closes it first.
    private var fullScreenRow: HostSettingsPanel.FullScreenRow {
        var s = fullScreenSituation
        s.somethingOpen = false
        return HostSettingsPanel.FullScreenRow(offered: FullScreenPolicy.hideAllowed(s), coversScreen: coversScreen,
                                               hide: hideFromSettings)
    }

    /// The safe area as FullScreenPolicy takes it.
    private static func insets(_ e: EdgeInsets) -> FullScreenPolicy.Insets {
        FullScreenPolicy.Insets(top: e.top, left: e.leading, bottom: e.bottom, right: e.trailing)
    }

    /// The screen's safe area as full screen measures its room and the swipe in's preview by (the sensor
    /// housing's side, the status bar's room, the home indicator's): the window's, as UIKit gives it, or in the
    /// harness its fake screen's. Not this screen's reader's: a GeometryReader that ignores the safe area, as
    /// this one does while hidden, reports none (the live gate measured the hidden room at 393×852 on a
    /// 393×852 screen with a 59 pt Dynamic Island), so the picture would have gone under the island. The
    /// reader's own only before the window has said.
    private func deviceInsets(_ geo: GeometryProxy) -> FullScreenPolicy.Insets {
        if let harnessSafeArea { return Self.insets(harnessSafeArea) }
        return windowInsets ?? Self.insets(geo.safeAreaInsets)
    }

    /// Where the hidden picture goes: clear of the sensor housing, down to the bottom edge (open question 5;
    /// DEBUG `-SillFullScreenRoom` photographs the others).
    private static var roomChoice: FullScreenPolicy.Room {
        #if DEBUG
        return FullScreenDebug.current.room ?? .clearOfHousing
        #else
        return .clearOfHousing
        #endif
    }

    /// The motion of the controls going and coming: they slide with the left edge, the picture's pane grows
    /// and shrinks; a fade under Reduce Motion.
    private var chromeMotion: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.34, bounce: 0.06)
    }

    /// The controls' own transition as they go and come: out by the left edge and back from it, but not while
    /// an interactive swipe in lands (its preview brought them in already).
    private var chromeTransition: AnyTransition {
        guard chromeSlides else { return .identity }
        return reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity)
    }

    /// Hides the interface: Settings › Full Screen, or the harness. Only while a hide
    /// may start (FullScreenPolicy.hideAllowed). The person's own software keyboard goes with it (a hardware
    /// keyboard's hold stays, and keeps typing to the Mac: HardwareKeyboardPolicy.toggled), and comes back with
    /// the interface. The hint the first few times; VoiceOver hears where the controls went every time.
    private func hideChrome(by how: String, keyboardWasUp: Bool? = nil) {
        guard chrome == .shown else { return }
        guard FullScreenPolicy.hideAllowed(fullScreenSituation) else {
            #if DEBUG
            print("full screen: \(how): not now (" + (FullScreenPolicy.mustShow(fullScreenSituation)?.rawValue ?? "something is open") + ")")
            #endif
            return
        }
        shownByItself = false
        keyboardBeforeHide = keyboardWasUp ?? keyboardShown
        if keyboardShown { overlay.toggleKeyboard() }
        chromeSlides = true
        reveal = nil
        withAnimation(chromeMotion) { chrome = chrome.afterHide }
        applyShakeToUndo()
        client.noteAction()
        if FullScreenPolicy.showsHint(shownBefore: hintsShown, forced: hintForced, onIPad: isPadDevice) {
            hintsShown += 1
            showHint()
        }
        // The screen is new to VoiceOver (the picture alone): it reads it afresh, and says where the controls went.
        UIAccessibility.post(notification: .screenChanged, argument: FullScreenPolicy.Copy.announcement)
        #if DEBUG
        print("full screen: hidden by \(how)" + (keyboardBeforeHide ? "; the keyboard comes back with the controls" : ""))
        #endif
    }

    /// Brings the interface back: the swipe in, a shake, an assistive technology, the pointer at the edge, the
    /// harness, or by itself (`person` false: FullScreenPolicy.mustShow).
    private func showChrome(by why: String, person: Bool = true) {
        if fittingExternalWindow {
            fittingExternalWindow = false
            if person { client.noteAction() }
            return
        }
        guard chrome != .shown else { return }
        shownByItself = !person && isPadDevice && !client.isSecondaryScene
        // A person turned the menu on: the connection's one hide no longer waits for it (build 114).
        autoHidePending = FullScreenPolicy.connectionHidePending(autoHidePending, shownByPerson: person)
        hintFade?.cancel()
        hintFade = nil
        withAnimation(chromeMotion) {
            chrome = chrome.afterReveal
            reveal = nil
            hintShown = false
        }
        applyShakeToUndo()
        if keyboardBeforeHide { overlay.setKeyboard(shown: true) }
        keyboardBeforeHide = false
        if person { client.noteAction() }
        if voiceOverEnabled { UIAccessibility.post(notification: .screenChanged, argument: FullScreenPolicy.Copy.shownAnnouncement) }
        #if DEBUG
        print("full screen: shown by \(why)")
        #endif
    }

    /// An iPad's interface goes away by itself twice: once at the connection, from the first moment nothing keeps it
    /// shown (`autoHidePending`), and again when what brought it back by itself is gone (`shownByItself`).
    private func autoHideInterface() {
        guard !client.isSecondaryScene, harnessSafeArea == nil else { return }
        if autoHidePending, FullScreenPolicy.hideAllowed(fullScreenSituation) {
            autoHidePending = false
            hideChrome(by: "the connection")
        } else if FullScreenPolicy.putAwayAgain(chrome, shownByItself: shownByItself, fullScreenSituation) {
            hideChrome(by: "nothing needs it now")
        }
    }

    /// ⌃⌥⌘S (SillMenuChord, from the input view): the interface in while it is hidden, away while it shows.
    private func summonSillMenu() {
        switch FullScreenPolicy.summon(chrome, hideAllowed: FullScreenPolicy.hideAllowed(fullScreenSituation)) {
        case .show: showChrome(by: "⌃⌥⌘S")
        case .hide: hideChrome(by: "⌃⌥⌘S")
        case nil: break
        }
    }

    /// Whether the iPad's hand ways to close the menu apply: an iPad's main scene (the iPhone is as it was).
    private var closesMenuByHand: Bool { isPadDevice && !client.isSecondaryScene }

    /// The iPad bar's close button (build 114, the menu as a switch): nil where it has none (an iPhone, a second
    /// window); dimmed while a hide could not start.
    private var barCloseMenu: BarCloseMenu? {
        guard closesMenuByHand else { return nil }
        return BarCloseMenu(enabled: FullScreenPolicy.hideAllowed(fullScreenSituation)) { hideChrome(by: "the bar's close button") }
    }

    /// iOS's Shake to Undo for the app: off only while the interface is hidden and a shake is Sill's
    /// (FullScreenPolicy.shakeToUndoOff), so a shake never brings an Undo alert then; otherwise as it was.
    private func applyShakeToUndo() {
        guard !client.isSecondaryScene else { return }
        let off = FullScreenPolicy.shakeToUndoOff(chrome, switchOn: shakeShowsControls)
        guard off != shakeToUndoTurnedOff else { return }
        UIApplication.shared.applicationSupportsShakeToEdit = !off
        shakeToUndoTurnedOff = off
    }

    /// Settings › Full Screen: the pane closes (the keyboard it took down stays down, and comes back with the
    /// controls if it was up before the pane), then, once it has gone, the interface hides.
    private func hideFromSettings() {
        let keyboard = keyboardBeforeSettings
        closeSettings(.fullScreen)
        afterSettings(.fullScreen) { hideChrome(by: "Settings › Full Screen", keyboardWasUp: keyboard) }
    }

    /// The hint: on, then faded after `hintSeconds` (DEBUG `-SillFullScreenHint hold` keeps it).
    private func showHint() {
        hintFade?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { hintShown = true }
        #if DEBUG
        if FullScreenDebug.current.hint == .hold { return }
        #endif
        hintFade = Task { @MainActor in
            try? await Task.sleep(for: .seconds(FullScreenPolicy.hintSeconds))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.35)) { hintShown = false } }
        }
    }

    /// DEBUG `-SillFullScreenHint 1`: the hint every time.
    private var hintForced: Bool {
        #if DEBUG
        return FullScreenDebug.current.hint != .off
        #else
        return false
        #endif
    }

    /// The swipe in from the left bezel (RevealEdgePan): the preview follows the finger, and at the lift it
    /// finishes or springs back (EdgeReveal).
    private func revealMoved(_ state: UIGestureRecognizer.State, travel: CGFloat, speed: CGFloat, width: CGFloat) {
        guard chrome != .shown else { return }
        switch state {
        case .began, .changed:
            reveal = CGFloat(EdgeReveal.progress(translation: Double(travel), width: Double(width)))
        case .ended:
            let finishes = EdgeReveal.finishes(translation: Double(travel), velocity: Double(speed), width: Double(width))
            #if DEBUG
            print(String(format: "reveal: lifted after %.0f pt at %.0f pt/s on a screen %.0f pt wide: %@ (it finishes past %.0f pt)",
                         Double(travel), Double(speed), Double(width), finishes ? "comes in" : "springs back",
                         EdgeReveal.distance(width: Double(width))))
            #endif
            if finishes { landReveal() } else { springBack() }
        default:
            #if DEBUG
            print(String(format: "reveal: cancelled after %.0f pt", Double(travel)))
            #endif
            springBack()
        }
    }

    /// The swipe in finished: the preview the rest of the way in, then the controls in its place with no slide
    /// of their own, and the picture into its pane.
    private func landReveal() {
        withAnimation(.easeOut(duration: 0.14 * revealSlow)) { reveal = 1 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.14 * revealSlow))
            guard chrome != .shown, reveal != nil else { return }
            chromeSlides = false
            showChrome(by: "the swipe in from the left edge")
            try? await Task.sleep(for: .seconds(0.4))
            chromeSlides = true
        }
    }

    /// The swipe in's own animations at their speed (1), or slower for photos mid-way (DEBUG `-SillRevealSlow`).
    private var revealSlow: Double {
        #if DEBUG
        return FullScreenDebug.current.slow
        #else
        return 1
        #endif
    }

    /// The swipe in sprang back: the preview out by the left edge, then gone.
    private func springBack() {
        withAnimation(.easeOut(duration: 0.2 * revealSlow)) { reveal = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.22 * revealSlow))
            if chrome != .shown, reveal == 0 { reveal = nil }
        }
    }

    /// The layout for a screen of `size`: the real one, or (`preview`) the swipe in's picture of it.
    @ViewBuilder
    private func layouts(_ duo: DuoLayout, size: CGSize, posture: DuoPosture, largerKeyboard: CGFloat?, hidden: Bool,
                         room: CGRect, preview: Bool = false) -> some View {
        switch duo {
        case .innerLandscape:
            landscape(bar: .regular, width: size.width, fold: posture.info(in: size), screen: size, hidden: hidden,
                      room: room, preview: preview)
        case .outerLandscape:
            landscape(bar: .compact, width: size.width, fold: posture.info(in: size), screen: size, hidden: hidden,
                      room: room, preview: preview)
        case .innerPortrait:
            portrait(metrics: .regular, hidden: hidden, room: room, preview: preview)
        case .outerPortrait:
            portrait(metrics: DuoLayout.phoneArrangement ? .phone : .compact, largerKeyboard: largerKeyboard,
                     hidden: hidden, room: room, preview: preview)
        }
    }

    /// The swipe in's preview: the interface as it will show, laid out where it will be (the safe area, down to
    /// the bottom edge, as the stream screen is while shown), `progress` of the way in from the left edge, over
    /// the hidden picture. Each layout's preview draws its controls with the background they sit on and nothing
    /// of the picture's place (RevealCut): no pane, panel, rim, margin or black there, by construction, and no
    /// mask or measurement that could arrive a frame late, so the hidden picture is all there is around the
    /// controls until they land. It takes no touch, says nothing to VoiceOver and reports no tour target.
    private func revealPreview(_ progress: CGFloat, size: CGSize, posture: DuoPosture, insets now: FullScreenPolicy.Insets) -> some View {
        // Where the shown layout will be: the safe area now, down to the bottom edge; on an iPad with the status
        // bar's room it had while shown (hidden now, the status bar comes back as the controls land). An iPhone's
        // top inset is its sensor housing's, the same either way, and a turn while hidden changes it.
        let pad = !DuoLayout.phoneArrangement      // an iPad's idiom (DEBUG `-SillIdiom` changes it, as for the layouts)
        let insets = FullScreenPolicy.Insets(top: pad ? (shownInsets?.top ?? now.top) : now.top, left: now.left,
                                             bottom: now.bottom, right: now.right)
        let shown = CGRect(x: insets.left, y: insets.top, width: max(0, size.width - insets.left - insets.right),
                           height: max(0, size.height - insets.top))
        let duo = DuoLayout.of(shown.size)
        let keyboard = DuoLayout.drawsPhone(shown.size)
            ? PhonePortraitLayout.keyboard(for: shown.size, largerPicture: largerPictureNow, foldable: posture.hinge != .unknown) : nil
        return layouts(duo, size: shown.size, posture: posture, largerKeyboard: keyboard, hidden: false, room: .zero, preview: true)
            .frame(width: shown.width, height: shown.height)
            .transformPreference(TourTargetsKey.self) { $0 = [:] }
            .transformPreference(KeyboardToggleFrameKey.self) { $0 = nil }
            .offset(x: shown.minX - (1 - progress) * size.width, y: shown.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.identity)
    }

    // MARK: The tour

    /// The picture, as the tour counts it: the Mac's first window list, a frame size and a source
    /// that streams. A Mac that refuses this device, or cannot capture, never gets here.
    private var pictureReady: Bool {
        // Not in the off-console view: nothing the tour teaches reaches the Mac then (docs/off-console-plan.md).
        !client.macName.isEmpty && client.videoSize != .zero && client.active != .none && !client.lockView
    }

    /// The tour is on screen (not put aside under the pairing overlay).
    private var tourOnScreen: Bool { tour != nil && !overlayShown }

    /// Whether the session a piece of the tour's delayed work began in (`client.connectedAt` then) is
    /// still the one on screen. A stream screen that has gone keeps its last state, and work it left
    /// waiting would act on it (a DEBUG stand-in pressed a card's Next after its session ended), and
    /// now write the next session's `client.tourSession`.
    private func sameSession(_ mark: Date?) -> Bool { client.connected && client.connectedAt == mark }
    /// The card on screen, if any.
    private var tourCard: TourTopic? { tourOnScreen ? tour?.at : nil }

    private var tourVoiceOver: Bool {
        #if DEBUG
        if TourDebug.current.voiceOver { return true }
        #endif
        return voiceOverEnabled
    }

    /// What is open at the decision, if anything (the rule's `busy`), in the console's words.
    private var tourBusy: String? {
        if drawerOpen { return "the Apps list was open" }
        if settingsOpen { return "Settings was open" }
        if windowMenu != nil { return "a window's lights were open" }
        // The person's own keyboard: a hardware keyboard's hold is not theirs, so a person with a
        // keyboard attached still gets the tour (HardwareKeyboardPolicy).
        if keyboardShown { return "the keyboard was up" }
        if overlayShown { return "the pairing overlay was open" }
        // Full screen: the tour points at the controls, which the person has just put away.
        if chrome != .shown { return "the controls were hidden" }
        // UIKit's word, not the scene phase: in a headless simulator the environment's scenePhase
        // stays inactive for an app that is active and on screen.
        if UIApplication.shared.applicationState != .active { return "the app was not active" }
        return nil
    }

    /// `keysOnItsSide`: the iPhone Duo open, whose keys and trackpad come with the device on its side.
    /// `thumbnails`: false for a phone with Larger Picture. `features`: `tourFeatures`.
    private func tourCopy(_ run: TourRun, _ layout: TourLayout, keysOnItsSide: Bool = false, thumbnails: Bool = true,
                          features: TourFeatures) -> TourCopy {
        TourPolicy.copy(run.at, layout, mac: client.macName, device: StreamClient.deviceWord,
                        voiceOver: tourVoiceOver, firstOfRun: run.firstOfRun, keysOnItsSide: keysOnItsSide,
                        thumbnails: thumbnails, features: features)
    }

    /// What the tour's words depend on now (TourFeatures): the Menus button on screen (its target
    /// reported), this device's Hold, Then Drag (TouchHold, PR #292), the Desktop button's stops and
    /// whether the last is the Virtual Desktop (the window list's), the Mac's Virtual Desktop setting and
    /// its Open Apps on the Virtual Desktop as Settings shows them (nil from a Mac without them), whether
    /// Full Screen can hide the controls here (Sill's window covers the screen), on an iPhone its Arrow
    /// Keys and Hide Thumbnails While Typing, this device's Touch Mode and Hold to Lock Modifiers, whether
    /// Settings offers App Icon, and whether this session may send files. The window list comes before the picture and kind 16 right after it, so a card sees them;
    /// a late change redraws its rows.
    private var tourFeatures: TourFeatures {
        let phone = DuoLayout.phoneArrangement
        let defaults = UserDefaults.standard
        let stops = client.hostDesktopDisplays ?? 1
        return TourFeatures(menus: tourTargets[.menus] != nil,
                            holdThenDrag: StreamClient.holdThenDragOn,
                            desktopStops: max(1, stops),
                            virtualDesktopStop: stops > 1 && client.hostDesktopVirtual != nil,
                            virtualDesktop: client.settings.displayed?.virtualDesktop,
                            fullScreen: coversScreen,
                            arrowKeys: PhoneKeyRow.offered(phoneArrangement: phone)
                                ? (defaults.object(forKey: PhoneKeyRow.arrowKeysKey) == nil ? PhoneKeyRow.arrowKeysDefault
                                                                                            : defaults.bool(forKey: PhoneKeyRow.arrowKeysKey))
                                : nil,
                            hideThumbnails: PhoneKeyboardLift.offered(phoneArrangement: phone)
                                ? (defaults.object(forKey: PhoneKeyboardLift.switchKey) == nil ? PhoneKeyboardLift.defaultOn
                                                                                               : defaults.bool(forKey: PhoneKeyboardLift.switchKey))
                                : nil,
                            // Touch Mode (#178): Trackpad gives the picture its own card; none on a Mac (TouchMode.offered).
                            trackpadMode: TouchMode.offered(isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac)
                                ? TouchMode.stored(touchModeRaw) == .trackpad : nil,
                            holdToLock: holdToLock,
                            appIcon: AppIconPicker.offered,
                            virtualDesktopApps: client.settings.displayed?.virtualDesktopApps,
                            files: client.filesOffering == .yes || client.filesOffering == .busy)
    }

    #if DEBUG
    /// "tour: card bar (Windows and Desktop): 3 rows; Menus button, hold then drag, 3 Desktop stops, the last the
    /// Virtual Desktop, Virtual Desktop on, Full Screen, no Arrow Keys, no Hide Thumbnails, no Trackpad mode, no Hold
    /// to Lock, App Icon, Virtual Desktop apps on, no files".
    static func tourRowsLine(_ run: TourRun, _ copy: TourCopy, _ f: TourFeatures) -> String {
        func has(_ on: Bool, _ name: String) -> String { on ? name : "no " + name }
        func offered(_ on: Bool?, _ name: String) -> String { on.map { has($0, name) } ?? name + " not offered" }
        let what = [has(f.menus, "Menus button"), has(f.holdThenDrag, "hold then drag"),
                    "\(f.desktopStops) Desktop stop\(f.desktopStops == 1 ? "" : "s")" + (f.virtualDesktopStop ? ", the last the Virtual Desktop" : ""),
                    f.virtualDesktop.map { "Virtual Desktop " + ($0 ? "on" : "off") } ?? "no Virtual Desktop setting",
                    has(f.fullScreen, "Full Screen"), offered(f.arrowKeys, "Arrow Keys"), offered(f.hideThumbnails, "Hide Thumbnails"),
                    offered(f.trackpadMode, "Trackpad mode"), has(f.holdToLock, "Hold to Lock"), has(f.appIcon, "App Icon"),
                    f.virtualDesktopApps.map { "Virtual Desktop apps " + ($0 ? "on" : "off") } ?? "no Virtual Desktop apps setting",
                    has(f.files, "files")]
        return "tour: card \(run.at.rawValue) (\(copy.title)): \(copy.rows.count) rows; " + what.joined(separator: ", ")
    }
    #endif

    private func tourLog(_ line: @autoclosure () -> String) {
        #if DEBUG
        print("tour: " + line())
        #endif
    }

    /// The first picture: once per session. Its decision comes a beat later.
    private func pictureCame() {
        guard pictureAt == nil else { return }
        pictureAt = ProcessInfo.processInfo.systemUptime
        #if DEBUG
        let debug = TourDebug.current
        let mark = client.connectedAt
        if let step = debug.start {
            // A turn later, once the screen has said which layout it is.
            Task { @MainActor in
                guard sameSession(mark) else { return }
                startTour(TourPolicy.replay(tourLayout ?? .landscape, voiceOver: tourVoiceOver, from: step))
            }
        }
        if let s = debug.activityAt, !TourDebug.touchedOnce {
            TourDebug.touchedOnce = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(s))
                guard sameSession(mark) else { return }
                touches.lastTouchAt = ProcessInfo.processInfo.systemUptime
                tourLog("a stand-in touch \(s) s after the picture")
                considerTour()
            }
        }
        if let s = debug.takeTourAt {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(s))
                guard sameSession(mark) else { return }
                tourLog("a stand-in for Settings, then Take the Tour")
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                guard sameSession(mark) else { return }
                takeTour()
            }
        }
        #endif
        considerTour()
    }

    /// Portrait or landscape changed (a rotation, a resize, the Duo folding), or the screen came.
    /// A turn after the picture's decision gets one of its own; a run on screen follows the layout.
    private func layoutChanged(to layout: TourLayout) {
        let changed = tourLayout != nil && layout != tourLayout
        tourLayout = layout
        if changed {
            layoutAt = ProcessInfo.processInfo.systemUptime
            carryTour(reason: "a turn")
        }
        considerTour()
    }

    /// The run on screen as the layout (or VoiceOver) now has it; it ends, nothing more saved,
    /// when nothing of it is left here.
    private func carryTour(reason: String) {
        guard let run = tour, let layout = tourLayout else { return }
        guard let carried = TourPolicy.carry(run, to: layout, voiceOver: tourVoiceOver, memory: tourStore.memory) else {
            tourLog("ended by \(reason): nothing of it here (\(layout.rawValue))")
            endTour()
            return
        }
        // Shown in this layout now: a later turn back into it offers nothing again this session.
        client.tourSession.offered.insert(layout)
        guard carried != run else { return }
        tourLog("carried to \(carried.at.rawValue) (\(carried.index + 1) of \(carried.count), \(layout.rawValue))")
        tour = carried
    }

    /// The automatic tour's rule (TourPolicy.automatic), asked at the picture, at a layout change
    /// and when a wait runs out. One decision per session and layout.
    private func considerTour() {
        guard !client.isSecondaryScene else { return }
        tourWait?.cancel()
        tourWait = nil
        guard tour == nil, let layout = tourLayout else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A touch anywhere, input sent to the Mac, or a control used by any means. VoiceOver's
        // swipes that only move its focus are reading, as a look around the screen is, and are not
        // counted; VoiceOver also moves its focus by itself as a screen or a layout comes.
        let activity = [touches.lastTouchAt, client.lastInputAt, client.lastActionAt].compactMap { $0 }.max()
        let session = client.tourSession
        let moment = TourMoment(now: now, pictureAt: pictureAt, layoutAt: layoutAt, decided: session.decided,
                                lastActivityAt: activity, touchesDown: touches.down, busy: tourBusy != nil,
                                offered: session.offered.contains(layout), voiceOver: tourVoiceOver,
                                enabled: tourStore.automatic, onIPad: isPadDevice)
        switch TourPolicy.automatic(moment, layout, tourStore.memory) {
        case .wait(let until):
            guard let until else { return }
            #if DEBUG
            if tourWaitLogged != until {
                tourWaitLogged = until
                let owed = TourPolicy.owed(layout, voiceOver: tourVoiceOver, tourStore.memory)
                tourLog("owed here: \(Self.names(owed.map(\.rawValue))) (\(layout.rawValue); seen: \(Self.names(tourStore.memory.names)))")
                tourLog("waiting until 1.0 s after the \(session.decided && layoutAt > (pictureAt ?? 0) ? "turn" : "picture")")
            }
            #endif
            let mark = client.connectedAt
            tourWait = Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(0.01, until - ProcessInfo.processInfo.systemUptime)))
                if !Task.isCancelled, sameSession(mark) { considerTour() }
            }
        case .pass(let reason):
            // A pass before the picture (the tour off) or once decided changes nothing.
            guard pictureAt != nil, moment.enabled, !moment.offered else { return }
            let since = session.decided && layoutAt > (pictureAt ?? 0) ? "the turn" : "the picture"
            client.tourSession.offered.insert(layout)
            client.tourSession.decided = true
            switch reason {
            case .nothingOwed:
                tourLog("nothing owed here (\(layout.rawValue); seen: \(Self.names(tourStore.memory.names))\(tourStore.memory.skipped ? "; skipped" : ""))")
            case .used:
                tourLog("not this session: used within a second of \(since)")
            case .busy:
                tourLog("not this session: \(touches.down > 0 ? "a touch was down" : tourBusy ?? "something was open")")
            }
        case .show(let steps):
            startTour(TourPolicy.run(owed: steps))
        }
    }

    private static func names(_ list: [String]) -> String {
        list.isEmpty ? "none" : list.joined(separator: ", ")
    }

    /// Starts a run: what could be open goes away (as for the pairing overlay), the keyboard goes
    /// down, and so hardware keys stop reaching the Mac. `keyboardAfter` is whether it comes back at
    /// the end (Take the Tour: whether it was up before Settings opened).
    private func startTour(_ run: TourRun?, keyboardAfter: Bool? = nil) {
        guard !client.isSecondaryScene else { return }
        guard let run else { return }
        tourWait?.cancel()
        tourWait = nil
        if let layout = tourLayout { client.tourSession.offered.insert(layout) }
        client.tourSession.decided = true
        client.tourSession.running = true
        let keyboard = keyboardAfter ?? keyboardShown
        putAwayForOverlay()
        tourKeyboardAfter = keyboard
        withAnimation(.easeOut(duration: 0.25)) { tour = run }
    }

    /// Next, or Done on the last card: the step is saved as passed.
    private func tourNext() {
        guard let run = tour else { return }
        tourStore.save(TourPolicy.passed(run.at, tourStore.memory))
        tourLog("passed \(run.at.rawValue)")
        if let next = TourPolicy.next(run) {
            let motion: Animation = reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.1)
            withAnimation(motion) { tour = next }
        } else {
            tourLog("done (saved: \(Self.names(tourStore.memory.names))\(tourStore.writes ? "" : "; this run only"))")
            endTour()
        }
    }

    /// Skip (Esc, VoiceOver's escape gesture): the automatic tour is off for good on this device;
    /// in Take the Tour it only closes the run (TourPolicy.skip).
    private func tourSkip() {
        guard let run = tour else { return }
        let memory = TourPolicy.skip(run, tourStore.memory)
        if memory != tourStore.memory { tourStore.save(memory) }
        tourLog(run.replay ? "closed (Take the Tour; nothing more saved)" : "skipped (saved\(tourStore.writes ? "" : "; this run only"))")
        endTour()
    }

    /// The run ends: Done, Skip, or a turn with nothing of it left. Put aside under the pairing
    /// overlay (an outside link), it ends there too, and the keyboard stays down under that
    /// overlay, as the overlay leaves it at its own close.
    private func endTour() {
        let onScreen = tourOnScreen
        withAnimation(.easeOut(duration: 0.2)) { tour = nil }
        client.tourSession.running = false
        if tourKeyboardAfter && !overlayShown { overlay.setKeyboard(shown: true) }
        tourKeyboardAfter = false
        // VoiceOver reads the stream screen afresh (not from under the pairing overlay).
        if onScreen { AccessibilityNotification.ScreenChanged().post() }
    }

    /// Settings › Take the Tour: the pane closes without putting the keyboard back (the tour does,
    /// at its end, if it was up before the pane opened), then, once it has gone, every step of the
    /// layout on screen.
    private func takeTour() {
        let keyboard = keyboardBeforeSettings
        closeSettings(.tour)
        tourLog("Take the Tour")
        afterSettings(.tour) {
            startTour(TourPolicy.replay(tourLayout ?? .landscape, voiceOver: tourVoiceOver), keyboardAfter: keyboard)
        }
    }

    /// Settings › What's New: as Take the Tour, its one card.
    private func showWhatsNew() {
        let keyboard = keyboardBeforeSettings
        closeSettings(.tour)
        tourLog("What’s New")
        afterSettings(.tour) {
            startTour(TourPolicy.whatsNewRun, keyboardAfter: keyboard)
        }
    }

    /// What's New's Open Settings: its card is passed, as by Done, and Settings opens, the keyboard put back
    /// at its Done when it was up before the tour.
    private func tourOpenSettings() {
        guard let run = tour else { return }
        tourStore.save(TourPolicy.passed(run.at, tourStore.memory))
        tourLog("passed \(run.at.rawValue); Open Settings")
        let keyboard = tourKeyboardAfter
        tourKeyboardAfter = false
        endTour()
        openSettings()
        keyboardBeforeSettings = keyboard
    }

    /// A card came on screen (the tour's first, the next, or the same one back from under the
    /// pairing overlay), or the tour went or was put aside under that overlay.
    private func tourCardChanged(_ card: TourTopic?) {
        // Nothing reaches the Mac as input while a card shows (StreamClient.inputPaused).
        client.inputPaused = card != nil
        guard let run = tour else { return }
        if card != nil {
            let since = pictureAt.map { String(format: ", %.2f s after the picture", ProcessInfo.processInfo.systemUptime - $0) } ?? ""
            tourLog("showing \(run.at.rawValue) (\(run.index + 1) of \(run.count))\(since)")
            tourPressLater(run)
        } else {
            tourLog("put aside for the pairing overlay, at \(run.at.rawValue)")
        }
    }

    /// DEBUG `-SillTourPress`: presses a card's Next (or Skip, once) a while after it appears.
    private func tourPressLater(_ run: TourRun) {
        #if DEBUG
        guard let press = TourDebug.current.press else { return }
        let seconds: Double
        let skip: Bool
        switch press {
        case .next(let s): seconds = s; skip = false
        case .skip(let s): seconds = s; skip = !tourSkipPressed
        }
        if skip { tourSkipPressed = true }
        let mark = client.connectedAt
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard sameSession(mark), tour?.at == run.at, tourOnScreen else { return }
            tourLog("a stand-in presses \(skip ? "Skip" : run.isLast ? "Done" : "Next")")
            if skip { tourSkip() } else { tourNext() }
        }
        #endif
    }

    /// Settings comes up from the bottom edge and goes back down, as a whole-screen page does
    /// (SettingsPane.openSeconds, closeSeconds); a plain fade under Reduce Motion.
    private var settingsTransition: AnyTransition { reduceMotion ? .opacity : .move(edge: .bottom) }

    /// `hidden`: full screen (docs/full-screen-plan.md): no bar, and the stream panel at `room` with no
    /// margin, corner or rim, its letterbox black; the panel is the same view either way (its input view stays
    /// first responder, a composition and a coast go on), so its frame animates. `screen`: this layout's size.
    /// `preview`: the swipe in's picture of the shown layout: the bar alone, which carries its own background;
    /// nothing under it, the picture's place (RevealCut.landscape), is drawn.
    private func landscape(bar plain: BarMetrics, width: CGFloat, fold: FoldInfo, screen: CGSize, hidden: Bool = false,
                           room: CGRect = .zero, preview: Bool = false) -> some View {
        // The book pose (docs/iphone-duo-plan.md, (a)): nothing on the fold's band; elsewhere as before.
        let (bar, stripWidth) = plain.clearing(fold, width: width)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let layout = IPadToolbarLayout(width: width - 2 * bar.padding, baseButtons: isPad ? 5 : 4,
                                      buttonWidth: bar.buttonWidth, gap: bar.gap, thumbWidth: bar.thumbWidth,
                                      isPad: isPad, hasMenus: client.menus.hasMenus)
        return VStack(spacing: 0) {
            if !hidden {
                TopBar(client: client, metrics: bar, stripWidth: stripWidth, drawerOpen: $drawerOpen,
                       keyboardShown: $keyboardShown,
                       windowMenu: $windowMenu,
                       settingsOpen: settingsOpen,
                       menusFit: layout.menusInline, workspaceInline: layout.workspaceInline,
                       buttonWidth: layout.buttonWidth,
                       openCanvas: openCanvasWorkspace,
                       toggleKeyboard: { overlay.toggleKeyboard() },
                       closeMenu: barCloseMenu,
                       setSettings: { setSettings($0, restoreKeyboard: $1) },
                       menusOpened: menusOpened, menusClosed: menusClosed,
                       displayMenuChanged: { displayMenuOpen = $0 },
                       workspaceMenuChanged: { workspaceMenuOpen = $0 })
                    .transition(chromeTransition)
            }
            contentArea(screen: screen, hidden: hidden, room: room, preview: preview)
        }
    }

    /// `largerKeyboard`: Larger Picture's keyboard on a phone (see `body`), nil otherwise. `hidden`, `room`,
    /// `preview`: full screen's, as `landscape`'s.
    private func portrait(metrics: PortraitMetrics, largerKeyboard: CGFloat? = nil, hidden: Bool = false,
                          room: CGRect = .zero, preview: Bool = false) -> some View {
        PortraitStreamScreen(client: client, metrics: metrics, drawerOpen: $drawerOpen,
                             keyboardShown: $keyboardShown,
                             textScale: $textScale, windowMenu: $windowMenu,
                             latched: $latched, locked: $locked, overlay: overlay,
                             settingsOpen: settingsOpen,
                             setSettings: { setSettings($0, restoreKeyboard: $1) },
                             menusOpened: menusOpened, menusClosed: menusClosed,
                             openCanvas: openCanvasWorkspace,
                             onPanelSize: { if !preview { panelSize = $0 } },
                             displayMenuChanged: { displayMenuOpen = $0 },
                             workspaceMenuChanged: { workspaceMenuOpen = $0 },
                             linkLine: streamLine,
                             linkLineLines: streamLineLines,
                             largerKeyboard: largerKeyboard,
                             zoom: zoom,
                             hidden: hidden, room: room, preview: preview,
                             chromeTransition: chromeTransition,
                             showChrome: { showChrome(by: "an assistive technology") },
                             closeMenu: barCloseMenu)
    }

    /// The stream panel's shape: rounded inside its margin, square while full screen.
    private func streamShape(_ hidden: Bool) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: hidden || externalScreenID != nil ? 0 : 12, style: .continuous)
    }

    /// Under the bar: the stream panel and the drawer (Settings covers the whole screen: StreamScreen's `body`).
    /// In the swipe in's preview, nothing at
    /// all: it is the picture's place (RevealCut.landscape), so no pane, rim, margin or black can come in with
    /// the bar, by construction (Noah, 2026-11-12: "no bezel gets rendered above or below the controls until
    /// they are fully summoned").
    @ViewBuilder
    private func contentArea(screen: CGSize, hidden: Bool, room: CGRect, preview: Bool) -> some View {
        if preview {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            liveContentArea(screen: screen, hidden: hidden, room: room)
        }
    }

    private func liveContentArea(screen: CGSize, hidden: Bool, room: CGRect) -> some View {
        // A layout on its side has no key row, so nothing typed or clicked in it carries what the portrait
        // row latched or locked (ModifierLock.carried, #268).
        let keys = ModifierLock.keyRowOnScreen(upright: false, controlsHidden: hidden, rowDisplaced: false)
        return ZStack(alignment: .topLeading) {
            Color.black

            ZStack {
                // Scaled and moved by the picture's zoom, inside the clip below.
                // An iPad's real monitor fills the pane, panned by the Mac's pointer (StreamClient.pictureFillPan).
                ZoomedStreamView(client: client, zoom: zoom, fills: isPadDevice)
                // Same frame as the video, so a touch maps straight onto the streamed frame (through the
                // zoom, StreamZoom.unzoomedPoint, and the fill's pan).
                InputOverlay(videoSize: client.videoSize,
                             send: { client.sendInput($0) },
                             setOwnPointer: { client.setOwnPointer($0, from: $1) },
                             proxy: overlay,
                             isKeyboardShown: $keyboardShown,
                             latchedModifiers: ModifierLock.carried(latched, keyRowOnScreen: keys),
                             lockedModifiers: ModifierLock.carried(locked, keyRowOnScreen: keys),
                             onModifiersConsumed: { latched = ModifierLock.spent(locked: locked) },
                             sendGesture: { gesture, fingers in
                                 guard overlay.remoteInputAllowed else { return false }
                                 return client.sendGesture(gesture, fingers: fingers)
                             },
                             pen: client.penLink,
                             macRepeatsKeys: { KeyTyping.macRepeats(keyRepeat: client.hostKeyRepeat) },
                             macTakesPinch: { PinchRouting.macTakes(client.hostPinch) },
                             macHasISOKeys: { ISOKeys.macHasThem(keyRepeat: client.hostKeyRepeat) },
                             readZoom: { [zoom] in zoom.zoom },
                             writeZoom: { [zoom] in zoom.set($0) },
                             fillPan: isPadDevice ? { [client] in client.pictureFillPan } : nil,
                             captureInputSender: { client.captureSurfaceSender() },
                             titleBarHit: { [client] in client.landsOnTitleBar(x: $0, y: $1) },
                             macTakesGlobe: { [client] in client.macTakesGlobe },
                             requestScreenshot: { [client] in client.requestScreenshot() },
                             magnifierOn: { [client] in client.macMagnifier.on },
                             onHeld: isPadDevice ? { [client] in client.pictureHeld = $0 } : nil)
                // Trackpad mode (TouchMode, #178): the whole picture is the Mac's trackpad, over the input view,
                // which still takes the Pencil, iPadOS's pointer and the keyboard (`pointerTouch`). Its clicks carry
                // the key row's latch and lock as the input view's touches do: none here, on the device's side (#268).
                if TouchMode.stored(touchModeRaw) == .trackpad {
                    TrackpadView(send: { client.sendInput($0) },
                                 setPointer: { client.setOwnPointer($0, from: .trackpad) },
                                 feed: { let f = client.pointerFeedState; return (f.anchor, f.reseeds) },
                                 onFingers: { client.trackpadFingers($0) },
                                 latched: ModifierLock.carried(latched, keyRowOnScreen: keys),
                                 onModifiersConsumed: { latched = ModifierLock.spent(locked: locked) },
                                 locked: ModifierLock.carried(locked, keyRowOnScreen: keys),
                                 verticalSpan: nil,
                                 sendGesture: { gesture, fingers in
                                     guard overlay.remoteInputAllowed else { return false }
                                     return client.sendGesture(gesture, fingers: fingers)
                                 },
                                 overPicture: true,
                                 pointerTouch: { [overlay] in overlay.view?.takePointerTouch($0, $1, with: $2) },
                                 // A palm resting here while the Pencil draws on the picture under it (PenStrokes.Palm, #175) says nothing.
                                 fingersSilent: { client.fingersSilent(strokeBeganAt: $0) },
                                 currentPermit: { client.trackpadPermit },
                                 captureInputSender: { client.captureSurfaceSender() },
                                 // An iPad's filling picture: the pad's strokes measured against what shows (build 113).
                                 pictureRect: { [client] bounds in
                                     guard isPadDevice else { return nil }
                                     let rect = HEVCDisplayView.videoRect(in: bounds, videoSize: client.videoSize,
                                                                          screenScale: client.displayView.window?.windowScene?.screen.scale,
                                                                          pan: client.pictureFillPan)
                                     return rect.isEmpty ? nil : rect
                                 })
                        .environment(\.trackpadFollow, externalScreenID == nil ? TrackpadFollow() : TrackpadFollow(
                            zoom: { [zoom] in zoom.zoom },
                            follow: { [zoom, client] point in
                                zoom.followTrackpadPointer(point, videoSize: client.videoSize,
                                                          screenScale: client.displayView.window?.windowScene?.screen.scale)
                            }))
                }
            }
            // Full screen's letterbox is black, as a film's; the panel's own grey otherwise.
            .background(hidden ? Color.black : Palette.panel)
            // A locked Mac: its cover over the picture (LockedMac), under the link's line.
            .overlay { LockedMacShade(client: client) }
            // A recording's count and light (#284), over the cover too: it records what the Mac sends.
            .overlay { RecordingLight(client: client, linkLineShown: streamLine != nil) }
            .overlay(alignment: .top) { LinkLineView(text: streamLine, lines: streamLineLines) }
            // Sill's magnifier on (MacMagnifier): its indicator, a tap turns it off.
            .overlay(alignment: .topTrailing) { MacMagnifierBadge(client: client) }
            // Full screen: the picture as one element for VoiceOver, Switch Control and Voice Control.
            .overlay { HiddenPictureElement(hidden: hidden, mac: client.macName.isEmpty ? "Mac" : client.macName,
                                            show: { showChrome(by: "an assistive technology") }) }
            .clipShape(streamShape(hidden))
            .overlay(streamShape(hidden).strokeBorder(Color.white.opacity(hidden ? 0 : 0.09), lineWidth: 1))
            // The panel itself, inside the padding: the size the host fits the Mac window to.
            .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { panelSize = $0 })
            .tourTarget(.stream)
            // 8 pt all round; full screen, the room (the panel's frame is the room, in this area's space).
            .padding(hidden ? EdgeInsets(top: room.minY, leading: room.minX, bottom: max(0, screen.height - room.maxY),
                                         trailing: max(0, screen.width - room.maxX))
                            : EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))

            // The dim comes after the overlay on purpose: with the drawer open a tap on the dim
            // closes the drawer instead of clicking the Mac.
            if drawerOpen {
                Color.black.opacity(0.58)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false } }
                    .accessibilityHidden(true)
                    .transition(.opacity)

                AppDrawer(client: client, drawerOpen: $drawerOpen)
                    .frame(width: 380)
                    .frame(maxHeight: .infinity)
                    .padding(.leading, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A stable touch surface for the Mac's pinned Dock apps. The host supplies Dock order; the iPad
/// owns presentation so macOS auto-hide and another pointer cannot remove it mid-tap.
struct RemoteDock: View {
    @ObservedObject var client: StreamClient
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(client.dockApps) { app in
                    Button { client.activateApplication(bundleID: app.bundleID) } label: {
                        VStack(spacing: 3) {
                            AppIcon(image: client.icons[app.bundleID], name: app.name,
                                    size: 44, radius: 10, fontSize: 13)
                            Text(app.name)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .frame(width: 60)
                            Circle().fill(app.isRunning == true ? Palette.text : Color.clear)
                                .frame(width: 4, height: 4)
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Palette.text)
                        .frame(width: 64, height: 67)
                    }
                    .disabled(!client.canActivateApplication)
                    .accessibilityLabel("\(app.name) 활성화")
                    .accessibilityValue(app.isRunning.map { $0 ? "실행 중" : "실행 안 함" } ?? "실행 상태 알 수 없음")
                    .contextMenu {
                        Button("열기", systemImage: "arrow.up.forward.app") {
                            client.activateApplication(bundleID: app.bundleID)
                        }
                        .disabled(!client.canActivateApplication)
                        if let menu = client.otherMacWindows(for: app.bundleID), !menu.windows.isEmpty {
                            Section("Mac에서 창 앞으로 가져오기") {
                                ForEach(menu.windows) { window in
                                    Button(window.title.isEmpty ? window.appName : window.title) {
                                        client.activateApplication(bundleID: window.bundleID, windowID: window.id,
                                                                   globalFocusToken: menu.token)
                                    }
                                    .disabled(!client.canActivateApplication)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(height: 67)
        .padding(10)
        .background(Palette.bar.opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }
}

// MARK: - The link's line

/// The line over the stream while the link cannot carry the quality (docs/remote-bundle-plan.md §6.7):
/// a capsule at the top centre of the stream panel, 8 pt inside its top edge and at most the panel's
/// width less 32 pt, footnote text on the bar's colour; two lines at most, the text no larger than
/// xxLarge. It never takes a touch meant for the Mac, and comes and goes with a fade (with Reduce
/// Motion too). VoiceOver hears it once a spell (StreamScreen.updateLinkLine) and can read it here.
/// In the iPhone Duo's book pose it is centred on the leading page instead, off the fold
/// (docs/iphone-duo-plan.md).
struct LinkLineView: View {
    let text: String?
    /// Two lines for the link's words; the off-console view's take three (docs/off-console-plan.md).
    var lines = 2
    /// The Duo's hinge (iOS 27.1): with the fold, where the line goes.
    @Environment(\.duoEnvironment) private var duoEnvironment
    var body: some View {
        GeometryReader { geo in
            let page = DuoPosture.leadingPage(DuoPosture.read(geo, duoEnvironment).info(in: geo.size))
            line
                .frame(width: page ?? geo.size.width)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }

    private var line: some View {
        ZStack {
            if let text {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(lines)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule(style: .continuous).fill(Palette.bar.opacity(0.92)))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: text)
    }
}

// MARK: - Under Settings

/// The stream screen's layouts while Settings covers them (docs/settings-pane-plan.md): hidden from VoiceOver and
/// the other assistive technologies, and otherwise as if the modifier were not there (iOS 18's `isEnabled:`, as
/// PortraitStreamScreen's `accessibilityHidden(while:)`: a plain `accessibilityHidden(false)` would show what the
/// layouts hide themselves). The same views either way, so nothing under the pane is built anew. Before iOS 18
/// the pane's modal trait alone keeps VoiceOver in it, as it kept it in the panel.
private struct HiddenUnderSettings: ViewModifier {
    let hidden: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.accessibilityHidden(true, isEnabled: hidden)
        } else {
            content
        }
    }
}

// MARK: - A locked Mac's cover

/// What covers the stream while the Mac shows nothing of itself (`StreamClient.lockShade`, LockedMac,
/// docs/locked-mac-plan.md): an opaque panel with why, then after the unlock "Unlocking…" until its
/// picture's first keyframe. The picture under it was removed at the lock (HEVCDisplayView.blank), and the
/// Mac streams a black placeholder meanwhile. It takes no touch: a paired device's keys and taps still
/// reach a locked screen, where the Mac takes them; off console the Mac drops them. VoiceOver reads it as
/// one element.
struct LockedMacShade: View {
    @ObservedObject var client: StreamClient

    var body: some View {
        ZStack {
            if let shade = client.lockShade {
                Palette.panel
                VStack(spacing: 10) {
                    if shade == .unlocking {
                        ProgressView().tint(Palette.muted)
                    } else {
                        Image(systemName: shade == .locked(.otherUser) ? "person.2.fill" : "lock.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                    }
                    Text(LockedMac.title(mac: client.macName, shade: shade))
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                        .multilineTextAlignment(.center)
                    if let detail = LockedMac.detail(shade: shade, paired: client.settings.host?.sessionPaired) {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .frame(maxWidth: 440)
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: client.lockShade)
    }
}

// MARK: - Top bar

/// The landscape top bar's numbers. The inner display gets the Main board's roomy bar; the outer
/// display gets the Laptop board's compact one, which is 8 pt shorter and tighter all round — on a
/// 500 pt tall screen the bar is a sixth of everything there is, so every point it gives back is a
/// point of Mac. Text scale remains a viewport contract without a toolbar slot.
struct BarMetrics {
    let height: CGFloat
    let padding: CGFloat
    let gap: CGFloat
    let buttonWidth: CGFloat
    let buttonHeight: CGFloat
    let buttonSpacing: CGFloat      // between a button's icon and its label
    let thumbWidth: CGFloat
    let thumbHeight: CGFloat
    let thumbRadius: CGFloat
    let thumbSpacing: CGFloat
    let thumbPad: CGFloat
    let thumbFade: Double
    let showsTextSize: Bool

    static let regular = BarMetrics(height: 86, padding: 22, gap: 12,
                                    buttonWidth: 66, buttonHeight: 66, buttonSpacing: 4,
                                    thumbWidth: 104, thumbHeight: 66, thumbRadius: 10,
                                    thumbSpacing: 16, thumbPad: 10, thumbFade: 0.86,
                                    showsTextSize: false)

    static let compact = BarMetrics(height: 78, padding: 14, gap: 12,
                                    buttonWidth: 64, buttonHeight: 58, buttonSpacing: 3,
                                    thumbWidth: 92, thumbHeight: 58, thumbRadius: 9,
                                    thumbSpacing: 14, thumbPad: 10, thumbFade: 0.88,
                                    showsTextSize: false)
}

struct IPadToolbarLayout {
    let workspaceInline: Bool
    let menusInline: Bool
    let buttonWidth: CGFloat

    init(width: CGFloat, baseButtons: Int, buttonWidth: CGFloat, gap: CGFloat, thumbWidth: CGFloat, isPad: Bool, hasMenus: Bool) {
        self.buttonWidth = isPad
            ? min(buttonWidth, max(44, (width - CGFloat(baseButtons) * gap - thumbWidth - 16) / CGFloat(baseButtons)))
            : buttonWidth
        // The iPad's bar has no Menus button (build 112, Noah: "상단바에 앱, 메뉴 이건 없어도될거같고", the Apps
        // button kept): the Mac's own menu bar is in the picture, and the pointer reaches it. Its room is the Canvas's.
        workspaceInline = isPad && MacMenuButton.fits(width: width, buttons: baseButtons + 1,
                                                     buttonWidth: self.buttonWidth, gap: gap, thumbWidth: thumbWidth)
        menusInline = !isPad && MacMenuButton.fits(width: width, buttons: baseButtons + 1,
                                                  buttonWidth: self.buttonWidth, gap: gap, thumbWidth: thumbWidth)
    }
}

/// The iPad bar's close button for Sill's menu (build 114): one of the three ways to put it away, with two fingers
/// up and ⌃⌥⌘S.
struct BarCloseMenu {
    static let symbol = "chevron.up.square"
    let enabled: Bool
    let close: () -> Void
}

struct IPadWorkspaceMenu: View {
    @Environment(\.openIPadAppUpdate) private var openAppUpdate
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 16
    var iconSize: CGFloat = 22
    let spacing: CGFloat
    let settingsOpen: Bool
    let openSettings: () -> Void
    let openCanvas: () -> Void
    var magnifierOn = false
    var toggleMagnifier: () -> Void = {}
    /// The software keyboard (build 114: off the iPad's bar, here until the Mac reports a text field's focus).
    var keyboardShown = false
    var toggleKeyboard: (() -> Void)? = nil
    /// Applies a window preset on the Mac (`StreamClient.arrangeWindows`); nil while the Mac does not offer them.
    var arrangeWindows: ((String) -> Void)? = nil

    let onOpenChange: (Bool) -> Void

    var body: some View {
        VStack(spacing: spacing) {
            Image(systemName: "ellipsis.circle").font(.system(size: iconSize))
                .foregroundStyle(Palette.text)
            Text("더 보기").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.barLabel)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(settingsOpen ? Palette.controlOpen : Palette.control))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay {
            IPadWorkspaceMenuTrigger(settingsOpen: settingsOpen, openSettings: openSettings,
                openCanvas: openCanvas,
                magnifierOn: magnifierOn, toggleMagnifier: toggleMagnifier,
                keyboardShown: keyboardShown, toggleKeyboard: toggleKeyboard,
                arrangeWindows: arrangeWindows,
                openAppUpdate: openAppUpdate,
                onOpenChange: onOpenChange)
        }
        .onDisappear { onOpenChange(false) }
    }
}

private struct IPadWorkspaceMenuTrigger: UIViewRepresentable {
    @Environment(\.externalFit) private var externalFit
    @Environment(\.workspaceControlWindow) private var workspaceControlWindow
    let settingsOpen: Bool
    let openSettings: () -> Void
    let openCanvas: () -> Void
    let magnifierOn: Bool
    let toggleMagnifier: () -> Void
    let keyboardShown: Bool
    let toggleKeyboard: (() -> Void)?
    let arrangeWindows: ((String) -> Void)?
    let openAppUpdate: () -> Void
    let onOpenChange: (Bool) -> Void

    func makeUIView(context: Context) -> MacMenuTriggerButton {
        let button = MacMenuTriggerButton(type: .custom)
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.backgroundColor = .clear
        button.isAccessibilityElement = true
        button.accessibilityTraits = .button
        button.accessibilityIdentifier = "workspaceOverflow"
        updateUIView(button, context: context)
        return button
    }

    func updateUIView(_ button: MacMenuTriggerButton, context: Context) {
        button.onOpenChange = { open in DispatchQueue.main.async { onOpenChange(open) } }
        // Opening it re-renders this view (onOpenChange): a new menu then would leave the shown one dead to taps.
        guard !button.menuShown else { return }
        let title = settingsOpen ? "설정 닫기" : "설정"
        let attributes: UIMenuElement.Attributes = workspaceControlWindow == nil ? [] : [.disabled]
        var actions: [UIMenuElement] = [
            UIAction(title: title, image: UIImage(systemName: "gearshape"), attributes: attributes) { _ in openSettings() },
            UIAction(title: "그림판", image: UIImage(systemName: "pencil.tip.crop.circle"), attributes: attributes) { _ in openCanvas() },
            UIAction(title: MacMagnifier.buttonTitle, image: UIImage(systemName: "plus.magnifyingglass"),
                     state: magnifierOn ? .on : .off) { _ in toggleMagnifier() },
            UIAction(title: "업데이트", image: UIImage(systemName: "arrow.down.app"), attributes: attributes) { _ in openAppUpdate() }
        ]
        if PictureInPicture.supported, StreamClient.pictureInPictureOn {
            actions.append(UIAction(title: "PiP로 띄우기", image: UIImage(systemName: "pip.enter")) { _ in
                NotificationCenter.default.post(name: PictureInPicture.startRequested, object: nil)
            })
        }
        if let toggleKeyboard {
            actions.insert(UIAction(title: keyboardShown ? "키보드 숨기기" : "키보드 표시", image: UIImage(systemName: "keyboard"),
                                    state: keyboardShown ? .on : .off) { _ in toggleKeyboard() }, at: 0)
        }
        if let externalFit {
            let action = UIAction(title: externalFit.mode == .screen ? "외장 화면 맞춤" : "외장 창에 맞춤",
                                  image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { _ in
                externalFit.perform()
            }
            if externalFit.mode == .window { action.subtitle = "창 최대화는 iPadOS 창 메뉴에서 할 수 있습니다." }
            actions.append(action)
            actions.append(zoomMenu(externalFit))
        }
        if let arrangeWindows { actions.insert(presetMenu(arrangeWindows), at: 3) }
        let keyboard = toggleKeyboard == nil ? "" : "키보드, "
        let arrange = arrangeWindows == nil ? "" : "창 배치, "
        button.accessibilityLabel = externalFit == nil ? "더 보기. \(keyboard)설정, 그림판, 돋보기, \(arrange)업데이트" : "더 보기. \(keyboard)설정, 그림판, 돋보기, \(arrange)업데이트, 외장 맞춤, 영상 확대"
        if let workspaceControlWindow {
            actions.append(UIAction(title: "공유 제어 창 열기", image: UIImage(systemName: "rectangle.on.rectangle")) { _ in workspaceControlWindow() })
        }
        button.menu = UIMenu(children: actions)
    }

    /// "창 배치": the five presets as a grid of thumbnails (the host's own cells, `WindowPreset.thumbnailCells`), one tap applies, and
    /// "되돌리기" under them. No guide or confirmation: the Mac's windows move and the picture shows it.
    private func presetMenu(_ apply: @escaping (String) -> Void) -> UIMenu {
        let size = CGSize(width: 44, height: 32)
        let thumbnails = WindowPreset.allCases.map { preset in
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                UIColor.black.setFill()
                for cell in preset.thumbnailCells(in: size, gap: 3) { UIBezierPath(roundedRect: cell, cornerRadius: 2.5).fill() }
            }.withRenderingMode(.alwaysTemplate)
            return UIAction(title: preset.title, image: image) { _ in apply(preset.rawValue) }
        }
        let grid = UIMenu(options: .displayInline, children: thumbnails)
        grid.preferredElementSize = .medium
        let undo = UIAction(title: "되돌리기", image: UIImage(systemName: "arrow.uturn.backward")) { _ in apply(ArrangeWindows.undo) }
        return UIMenu(title: "창 배치", image: UIImage(systemName: "rectangle.split.2x2"), children: [grid, undo])
    }

    private func zoomMenu(_ fit: ExternalFitAction) -> UIMenu {
        // A pinch can change the scale without rebuilding the toolbar.
        let choices = UIDeferredMenuElement.uncached { completion in
            let current = fit.scale()
            var items: [UIMenuElement] = [100, 125, 150, 200].map { percent in
                let factor = CGFloat(percent) / 100
                return UIAction(title: percent == 100 ? "100% · 원래 크기" : "\(percent)%",
                                state: abs(current - factor) < 0.001 ? .on : .off) { _ in
                    fit.magnify(factor, CGPoint(x: 0.5, y: 0.5))
                }
            }
            if current > 1 {
                let positions = ["왼쪽 위", "위쪽", "오른쪽 위", "왼쪽", "가운데", "오른쪽", "왼쪽 아래", "아래쪽", "오른쪽 아래"]
                let moves = positions.enumerated().map { index, title in
                    UIAction(title: title) { _ in
                        fit.magnify(current, CGPoint(x: CGFloat(index % 3) / 2, y: CGFloat(index / 3) / 2))
                    }
                }
                items.append(UIMenu(title: "확대 위치", children: moves))
            }
            completion(items)
        }
        return UIMenu(title: "영상 확대", image: UIImage(systemName: "plus.magnifyingglass"), children: [choices])
    }
}

struct SkyfallButton: View {
    @ObservedObject var client: StreamClient
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let live = client.voicePhase == .listening
        BarButton(open: live, width: width, height: height,
                  accessibilityLabel: live ? "녹음을 끝내고 Skyfall로 보내기" : "Skyfall 음성 명령",
                  action: {
                      if live { client.finishVoiceCommand() }
                      else { Task { await client.startVoiceCommand() } }
                  }) {
            VStack(spacing: 4) {
                Image(systemName: live ? "stop.circle.fill" : "mic.fill").font(.system(size: 21))
                Text(live ? "완료" : "음성").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(live ? Palette.accent : Palette.text)
        }
        .accessibilityIdentifier("skyfallVoice")
        .disabled(client.isSecondaryScene || client.voicePhase == .waiting || client.voicePhase == .starting)
    }
}

private struct TopBar: View {
    @ObservedObject var client: StreamClient
    let metrics: BarMetrics
    /// The book pose: the strip's width, so that it ends short of the fold (BarMetrics.clearing);
    /// nil: it takes the room there is, as before.
    var stripWidth: CGFloat? = nil
    @Binding var drawerOpen: Bool
    @Binding var keyboardShown: Bool
    @Binding var windowMenu: UInt32?
    let settingsOpen: Bool
    /// Whether the bar holds the Menus button and still a whole thumbnail (`MacMenuButton.fits`).
    let menusFit: Bool
    let workspaceInline: Bool
    let buttonWidth: CGFloat
    let openCanvas: () -> Void
    let toggleKeyboard: () -> Void
    /// The iPad's close button in place of the Keyboard button (build 114); the keyboard is in More.
    let closeMenu: BarCloseMenu?
    /// Opens or closes the Settings panel; the second argument says whether closing puts the
    /// keyboard back (see `StreamScreen.setSettings`).
    let setSettings: (_ open: Bool, _ restoreKeyboard: Bool) -> Void
    /// The Menus pull-down opened and went (see `StreamScreen.menusOpened`).
    let menusOpened: () -> Void
    let menusClosed: () -> Void
    let displayMenuChanged: (Bool) -> Void
    let workspaceMenuChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: metrics.gap) {
            button(open: drawerOpen, symbol: "magnifyingglass", label: "앱",
                   accessibilityLabel: drawerOpen ? "앱 목록 닫기" : "앱 목록 열기",
                   action: {
                       setSettings(false, false)
                       withAnimation(.easeOut(duration: 0.18)) { drawerOpen.toggle() }
                   })

            // The iPad has no strip of windows: the Mac's own Dock and Mission Control switch them
            // (docs/ccr-ipad-mac-parity-plan.md, P1); the buttons keep the bar's right side.
            if UIDevice.current.userInterfaceIdiom == .pad {
                Spacer(minLength: 0)
            } else {
                WindowStrip(client: client, width: metrics.thumbWidth, height: metrics.thumbHeight,
                            radius: metrics.thumbRadius, spacing: metrics.thumbSpacing,
                            pad: metrics.thumbPad, fade: metrics.thumbFade, menuFor: $windowMenu)
                    .frame(width: stripWidth)
                    .tourTarget(.strip, inset: WindowStrip.tourBand(pad: metrics.thumbPad))
                // The book pose: the fold's band, and nothing on it, between the strip and the buttons.
                if stripWidth != nil { Spacer(minLength: 0) }
            }

            // The Mac's menus of the streamed app, next to the thumbnails because they are the picked
            // window's app's. Only while the Mac sent some, and where the bar holds it: with none the
            // strip takes its room back.
            if client.menus.hasMenus, menusFit {
                MacMenuButton(client: client, width: buttonWidth, height: metrics.buttonHeight,
                              spacing: metrics.buttonSpacing, onOpen: menusOpened, onClose: menusClosed)
                    .transition(.opacity)
            }

            if UIDevice.current.userInterfaceIdiom == .pad {
                SkyfallButton(client: client, width: buttonWidth, height: metrics.buttonHeight)
            }

            if workspaceInline {
                button(open: false, symbol: "pencil.tip.crop.circle", label: "그림판",
                       accessibilityLabel: "그림판 열기", action: openCanvas)
                    .disabled(client.isSecondaryScene)
                .accessibilityIdentifier("openCanvasBridge")
            }

            // The iPad (build 114): no Keyboard button (a hardware keyboard types to the Mac by itself; the software
            // one is in More until the Mac says a text field has the focus); the menu's close button in its place.
            if UIDevice.current.userInterfaceIdiom != .pad {
                button(open: keyboardShown, symbol: "keyboard", label: "키보드",
                       accessibilityLabel: keyboardShown ? "키보드 숨기기" : "키보드 표시",
                       action: { setSettings(false, false); toggleKeyboard() })
            } else if let closeMenu {
                button(open: false, symbol: BarCloseMenu.symbol, label: FullScreenPolicy.Copy.closeButton,
                       accessibilityLabel: FullScreenPolicy.Copy.closeButtonLabel, action: closeMenu.close)
                    .disabled(!closeMenu.enabled)
            }

            MacDisplayChooser(client: client, width: buttonWidth, height: metrics.buttonHeight,
                              spacing: metrics.buttonSpacing, onOpenChange: displayMenuChanged)
                .tourTarget(.desktop)

            Group {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    IPadWorkspaceMenu(width: buttonWidth, height: metrics.buttonHeight,
                                      spacing: metrics.buttonSpacing, settingsOpen: settingsOpen,
                                      openSettings: { setSettings(!settingsOpen, true) },
                                      openCanvas: openCanvas,
                                      magnifierOn: client.macMagnifier.on,
                                      toggleMagnifier: { client.toggleMacMagnifier() },
                                      keyboardShown: keyboardShown,
                                      toggleKeyboard: { setSettings(false, false); toggleKeyboard() },
                                      arrangeWindows: client.macOffersWindowPresets ? { client.arrangeWindows($0) } : nil,
                                      onOpenChange: workspaceMenuChanged)
                } else {
                    button(open: settingsOpen, symbol: "gearshape", label: "설정",
                           accessibilityLabel: settingsOpen ? "설정 닫기" : "\(client.macName.isEmpty ? "Mac" : client.macName) 설정",
                           action: { setSettings(!settingsOpen, true) })
                }
            }
                .tourTarget(.settings)
        }
        .animation(.easeOut(duration: 0.18), value: client.menus.hasMenus)
        .frame(height: metrics.height)
        .padding(.horizontal, metrics.padding)
        // The bar's colour runs to the screen edge; its contents stay inside the safe area.
        .background(Palette.bar.ignoresSafeArea(edges: .top))
    }

    private func button(open: Bool, symbol: String, label: String, accessibilityLabel: String,
                        action: @escaping () -> Void) -> some View {
        BarButton(open: open, width: buttonWidth, height: metrics.buttonHeight,
                  accessibilityLabel: accessibilityLabel, action: action) {
            VStack(spacing: metrics.buttonSpacing) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(open ? Palette.accent : Palette.text)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(open ? Palette.accent : Palette.barLabel)
            }
        }
    }
}

// MARK: - Spotlight

/// Spotlight on the Mac: exactly ⌘Space, down then up. Whatever modifiers are latched never join
/// it — the button means Spotlight, not "space with whatever happens to be held".
enum Spotlight {
    /// The sparkle magnifier where the system has it. The Apps button already uses the plain
    /// magnifier, so the fallback must still look different from it.
    static let symbol: String = UIImage(systemName: "sparkle.magnifyingglass") != nil
        ? "sparkle.magnifyingglass" : "magnifyingglass.circle"

    static func press(send: (InputEvent) -> Void) {
        KeyChord.spotlight.forEach(send)
    }
}

/// A bar button: 66×66 in the roomy top bar, 64×58 in the compact one and the portrait window bar,
/// 56×50 with a 14 pt radius in the outer display's portrait bar, and 50 pt tall with its share of
/// the row's width in a phone's row 1.
struct BarButton<Content: View>: View {
    let open: Bool
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    let accessibilityLabel: String
    let action: () -> Void
    let content: () -> Content

    init(open: Bool, width: CGFloat = 66, height: CGFloat = 66, radius: CGFloat = 16,
         accessibilityLabel: String,
         action: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.open = open
        self.width = width
        self.height = height
        self.radius = radius
        self.accessibilityLabel = accessibilityLabel
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: width, height: height)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(open ? Palette.controlOpen : Palette.control))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

enum IPadExtendedDisplaySelection {
    static func candidate(displays: [DisplayInfo], ready: Bool) -> DisplayInfo? {
        guard ready, Set(displays.map(\.id)).count == displays.count else { return nil }
        let owned = displays.filter { $0.role == "ipadExtendedDesktop" }
        return owned.count == 1 ? owned.first : nil
    }
}

struct MacDisplayChooser: View {
    #if os(iOS)
    @Environment(\.requestIPadSecondaryScene) private var requestSecondaryScene
    @Environment(\.canOpenWorkspaceWindow) private var canOpenWorkspaceWindow
    #endif
    @ObservedObject var client: StreamClient
    var width: CGFloat
    var height: CGFloat
    var spacing: CGFloat
    var iconSize: CGFloat = 22
    var radius: CGFloat = 16
    var onOpenChange: (Bool) -> Void = { _ in }
    @State private var pickerOpen = false

    private var selected: Bool { client.active == .desktop }
    private var hasChoices: Bool {
        client.supportsDisplaySelection || (isPad && client.extendedDesktopProblem != nil)
    }
    private var currentName: String {
        guard selected, let id = client.activeDisplayID else { return "선택 안 됨" }
        if isPad, extendedSelected { return "iPad 확장 화면" }
        return client.displays.first { $0.id == id }?.name ?? "선택 안 됨"
    }

    private var desktop: DesktopDisplays.Button {
        var face = client.desktopButton
        face.label = "데스크탑"
        face.accessibilityLabel = "Mac 데스크탑 표시"
        if let count = client.hostDesktopDisplays, count > 1,
           let n = client.hostDesktopDisplay, (1...count).contains(n) {
            let virtual = n == client.hostDesktopVirtual
            face.label = virtual ? "가상 화면" : "화면 \(n)"
            let names = client.hostDesktopDisplayNames
            let name = virtual ? "가상 데스크탑" : (names?.count == count ? names?[n - 1] : nil)
            face.accessibilityValue = "\(count)개 중 \(n)번째 화면" + (name.map { ", \($0)" } ?? "")
            face.accessibilityHint = face.steps ? "다음 화면을 표시합니다." : "Mac 데스크탑을 표시합니다."
        }
        return face
    }

    private var label: some View {
        VStack(spacing: spacing) {
            Image(systemName: hasChoices ? "desktopcomputer" : desktop.symbol).font(.system(size: iconSize))
                .foregroundStyle(selected ? Palette.accent : Palette.text)
            Text(hasChoices ? "모니터" : desktop.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Palette.accent : Palette.barLabel)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(selected ? Palette.controlOpen : Palette.control))
    }

    var body: some View {
        Group {
            if hasChoices {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Button { pickerOpen = true } label: { label }
                        .popover(isPresented: $pickerOpen) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) { displayChoices }
                                    .buttonStyle(.bordered)
                                    .padding()
                            }
                            .frame(minWidth: 280, idealHeight: 320)
                            .presentationCompactAdaptation(.popover)
                        }
                        .accessibilityLabel("Mac 모니터 선택")
                        .accessibilityValue(currentName)
                } else {
                    Menu { displayChoices } label: { label }
                        .accessibilityLabel("Mac 모니터 선택")
                        .accessibilityValue(currentName)
                }
            } else {
                Button { client.tapDesktop() } label: { label }
                    .accessibilityLabel(desktop.accessibilityLabel)
                    .desktopStops(desktop, inset: height >= 58 ? 3.5 : 1.5, dot: height >= 58 ? 4 : 3)
                    .disabled(client.isSecondaryScene)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("macDisplayChooser")
        .onChange(of: pickerOpen) { _, open in onOpenChange(open) }
        .onDisappear { if pickerOpen { pickerOpen = false; onOpenChange(false) } }
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var extendedCandidate: DisplayInfo? {
        IPadExtendedDisplaySelection.candidate(displays: client.displays, ready: client.displaySelectionReady)
    }
    private var extendedSelected: Bool {
        selected && extendedCandidate.map { $0.id == client.activeDisplayID } == true
    }

    private func selectExtendedDisplay() {
        client.selectIPadExtendedDesktop()
    }

    @ViewBuilder private var displayChoices: some View {
        Text("Mac 모니터 선택")
        #if os(iOS)
        if let requestSecondaryScene {
            Button("새 원격 창", systemImage: "plus.rectangle.on.rectangle") { requestSecondaryScene(client) }
                .disabled(!canOpenWorkspaceWindow)
        }
        #endif
        if !client.supportsDisplaySelection {
            Button("Mac 데스크탑 전체 표시") {
                client.select(.desktop)
                pickerOpen = false
            }
            .disabled(client.isSecondaryScene)
        } else if !client.displaySelectionReady { Text("모니터 목록을 갱신하는 중입니다.") }
        else if client.displays.isEmpty { Text("연결된 모니터가 없습니다.") }
        let monitors = client.displays.filter { client.isSecondaryScene ? $0.role == nil : (!isPad || $0.role != "ipadExtendedDesktop") }
        ForEach(Array(monitors.enumerated()), id: \.element.id) { index, display in
            Button {
                // A person's own pick of another monitor holds for this connection (WorkScreenDefault).
                if !client.isSecondaryScene { client.workScreenPicked = true }
                client.selectDisplay(display)
                pickerOpen = false
            } label: {
                let title = "\(index + 1). \(display.name) · \(display.width)×\(display.height)\(display.isMain ? " · 주 모니터" : "")"
                if selected && client.activeDisplayID == display.id {
                    Label(title, systemImage: "checkmark")
                } else { Text(title) }
            }
            .disabled(!client.displaySelectionReady)
        }
        if isPad, client.extendedDesktopControl == 1 || extendedCandidate != nil {
            Button(action: selectExtendedDisplay) {
                Label("iPad 확장 화면", systemImage: extendedSelected ? "checkmark" : "ipad.landscape")
            }
            .disabled(!client.canSelectIPadExtendedDesktop)
            .accessibilityIdentifier("iPadExtendedDisplayChoice")
            .accessibilityValue(extendedSelected ? "선택됨" : "선택 안 됨")
        }
        if isPad {
            if client.extendedDesktopRequestPending {
                ProgressView("확장 화면 요청 중")
            } else if let problem = client.extendedDesktopProblem {
                Text(problem).font(.caption).foregroundStyle(Palette.muted)
            }
        }
    }
}

extension View {
    /// The Desktop button beyond its label and symbol (DesktopDisplays.button), on a Mac with two stops or
    /// more: VoiceOver's value ("Display 2 of 3, DELL U2723QE") and hint ("Shows the next display." while
    /// a tap steps), and the stops' dots, the shown one filled ("3/7" from seven), over the button's bottom
    /// margin `inset` from its edge while the Desktop streams, so no bar's layout moves for them. Nothing
    /// with one stop or a Mac from before this, as before.
    func desktopStops(_ face: DesktopDisplays.Button, inset: CGFloat, dot: CGFloat = 4) -> some View {
        accessibilityValue(face.accessibilityValue ?? "")
            .accessibilityHint(face.accessibilityHint ?? "")
            .overlay(alignment: .bottom) { DesktopStopDots(face: face, dot: dot).padding(.bottom, inset) }
    }
}

/// The Desktop button's place among the Mac's stops while the Desktop streams (DesktopDisplays): one dot per
/// stop, the shown one filled, as a page control shows a page; "3/7" in place of seven dots or more. The
/// button reads it whole; VoiceOver hears its value instead.
struct DesktopStopDots: View {
    let face: DesktopDisplays.Button
    var dot: CGFloat = 4

    var body: some View {
        Group {
            if let counter = face.counter {
                // As tall as the dots it stands for, so its digits sit where they would and never reach the
                // label above (an 8 pt line of its own overlapped "Desktop 3" in a 58 pt window bar).
                Text(counter)
                    .font(.system(size: dot + 3, weight: .bold).monospacedDigit())
                    .foregroundStyle(Palette.accent)
                    .frame(height: dot)
            } else if face.dots > 0 {
                HStack(spacing: dot * 0.75) {
                    ForEach(1...face.dots, id: \.self) { i in
                        Circle()
                            .fill(Palette.accent.opacity(i == face.lit ? 1 : 0.32))
                            .frame(width: dot, height: dot)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Window thumbnails

/// The live window thumbnails. Defaults are the roomy top bar's numbers; the compact bars are
/// tighter (92×58 gap 14 fade 88%, and 80×50 radius 8 gap 12 with a 22 pt badge on the outer
/// display), so every size travels as a parameter and the thumbnail, its badge and its active halo
/// stay one view in every posture.
struct WindowStrip: View {
    @ObservedObject var client: StreamClient
    var width: CGFloat = 104
    var height: CGFloat = 66
    var radius: CGFloat = 10
    var spacing: CGFloat = 16
    /// Room above and below for the badge (6 pt out) and the active halo (5 pt out), which the
    /// ScrollView would otherwise clip. It is also what makes the strip as tall as its bar.
    var pad: CGFloat = 10
    var fade: Double = 0.86
    var badge: CGFloat = 24
    /// Which thumbnail has its traffic-light submenu open. Owned by the screen root, which draws
    /// the submenu outside this clipped strip.
    @Binding var menuFor: UInt32?

    /// Press and hold a thumbnail for the hold (ThumbnailHold: 0.5 s unless changed in Settings ›
    /// This iPad or iPhone, 0.2 to 3 s; issue #113, it was a fixed 1.5 s): it starts to wiggle and its traffic
    /// lights (close, minimize, full screen) appear in a submenu beside it, the way a held Home Screen
    /// icon offers its menu. Keep holding and move: the submenu goes, the thumbnail lifts and drags
    /// into a new slot. The arrangement is the device's own, persisted per Mac. A tap selects.
    ///
    /// `Sill.thumbnailHold`, read for its changes (the panel's stepper writes it, and this redraws the
    /// strip, whose thumbnails take the new length at once); the length itself through
    /// `ThumbnailHold.seconds(stored:)`, since `-Sill.thumbnailHold 0.3` is a string in UserDefaults.
    @AppStorage(ThumbnailHold.key) private var storedHold = ThumbnailHold.standard
    private var hold: TimeInterval {
        _ = storedHold
        return ThumbnailHold.seconds(stored: UserDefaults.standard.object(forKey: ThumbnailHold.key))
    }
    #if DEBUG
    /// The last length the console was told ("thumbnails: hold 0.5 s"), so a strip that comes and goes
    /// (a rotation, another bar) says it only when it changes.
    @MainActor private static var loggedHold: TimeInterval?
    @MainActor private static func logHold(_ hold: TimeInterval) {
        guard loggedHold != hold else { return }
        loggedHold = hold
        print(ThumbnailHold.consoleLine(hold))
    }
    #endif
    /// What the tour lights of the strip: its thumbnails' band (the strip is as tall as its bar),
    /// with the active halo's 5 pt above and the app badge's 6 pt below.
    static func tourBand(pad: CGFloat) -> EdgeInsets {
        EdgeInsets(top: max(0, pad - 5), leading: 0, bottom: max(0, pad - 6), trailing: 0)
    }
    @State private var holdingWindow: UInt32?
    @State private var lifted: UInt32? = nil
    @State private var liftOffset: CGFloat = 0
    @State private var liftStartIndex = 0

    var body: some View {
        let windows = client.activationWindows
        let slot = width + spacing
        let hold = self.hold    // read here, in the body, so a change of the setting redraws the strip
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                    WindowThumbnail(window: window,
                                    image: client.thumbnails[window.id],
                                    icon: client.icons[window.bundleID],
                                    isActive: client.active == .window(window.id),
                                    width: width, height: height, radius: radius, badge: badge,
                                    menuOpen: menuFor == window.id,
                                    lifted: lifted == window.id,
                                    onSelect: { client.activateApplication(bundleID: window.bundleID, windowID: window.id) },
                                    onCommand: client.canCommandWindow(window.id) ? { client.command($0, window: window.id) } : nil,
                                    onMove: { step in
                                        client.moveWindow(window.id, to: index + step)
                                        client.persistWindowOrder()
                                    })
                        .overlay {
                            HoldDragOverlay(minimumHold: hold,
                                            onTap: { if menuFor != nil { closeMenu() } else { client.activateApplication(bundleID: window.bundleID, windowID: window.id) } },
                                            onHold: {
                                                guard holdingWindow == nil else { return }
                                                holdingWindow = window.id
                                                openMenu(for: window.id)
                                            },
                                            onMove: { t in holdMoved(window: window, index: index, count: windows.count, slot: slot, translation: t) },
                                            onEnd: { holdEnded(window: window) })
                        }
                        .offset(x: lifted == window.id ? liftOffset : 0)
                        .zIndex(lifted == window.id ? 1 : 0)
                        // The lifted thumbnail follows the finger: its slot change must not animate,
                        // or the layout springs one way while the compensating offset jumps the other.
                        .transaction { if lifted == window.id { $0.animation = nil } }
                }
            }
            .padding(.vertical, pad)
            .padding(.horizontal, 8)
        }
        .coordinateSpace(name: "strip")
        .scrollDisabled(lifted != nil)
        .frame(maxWidth: .infinity)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                     .init(color: .black, location: fade),
                                     .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .onChange(of: Set(windows.map(\.id))) { _, now in
            holdingWindow = nil
            if let id = menuFor, !now.contains(id) { closeMenu() }
            if lifted != nil {
                lifted = nil; liftOffset = 0
                client.persistWindowOrder()
            }
        }
        .onDisappear { holdingWindow = nil; lifted = nil; liftOffset = 0 }
        #if DEBUG
        // Harness: `-SillWindowMenu 1` opens the first window's submenu at launch.
        .onAppear {
            Self.logHold(hold)
            if UserDefaults.standard.bool(forKey: "SillWindowMenu"), let first = client.activationWindows.first { menuFor = first.id }
        }
        .onChange(of: hold) { _, now in Self.logHold(now) }
        #endif
    }

    /// The finger moved while the hold is still down. More than 8 pt lifts the thumbnail and
    /// drags it; the drag reorders live: crossing the middle of a neighbour swaps slots, and the
    /// lifted thumbnail's offset is corrected by the slots it has moved so it stays under the finger.
    private func holdMoved(window: WindowInfo, index: Int, count: Int, slot: CGFloat, translation t: CGSize) {
        guard holdingWindow == window.id else { return }
        if lifted == nil {
            guard client.activationWindows.contains(where: { $0.id == window.id }),
                  abs(t.width) > 8 || abs(t.height) > 8 else { return }
            closeMenu()
            lifted = window.id
            liftStartIndex = index
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        guard lifted == window.id else { return }
        let shift = Int((t.width / slot).rounded())
        let target = max(0, min(count - 1, liftStartIndex + shift))
        if let current = client.activationWindows.firstIndex(where: { $0.id == window.id }), current != target {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(duration: 0.3, bounce: 0.15)) { client.moveWindow(window.id, to: target) }
        }
        liftOffset = t.width - CGFloat(target - liftStartIndex) * slot
    }

    /// The finger lifted after a hold: drop the thumbnail (the submenu, if open, stays).
    private func holdEnded(window: WindowInfo) {
        if holdingWindow == window.id { holdingWindow = nil }
        guard lifted == window.id else { return }
        withAnimation(.spring(duration: 0.3, bounce: 0.2)) { lifted = nil; liftOffset = 0 }
        client.persistWindowOrder()
    }

    private func openMenu(for id: UInt32) {
        guard menuFor != id, client.canCommandWindow(id),
              client.activationWindows.contains(where: { $0.id == id }) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menuFor = id
    }

    private func closeMenu() { menuFor = nil }
}

/// A thumbnail's touch handling, in UIKit: a tap selects; a hold of `minimumHold` opens the
/// submenu and keeps tracking the finger, so moving it afterwards drags. UIKit rather than SwiftUI
/// gestures because a SwiftUI long press sequenced with a drag swallowed plain taps inside the
/// ScrollView (2026-09-23), and UIKit's long press is exactly the Home Screen mechanic: by the time
/// it recognizes, the scroll view's pan has already given up, so the drag is ours.
struct HoldDragOverlay: UIViewRepresentable {
    /// The hold's length (ThumbnailHold): a change reaches the long press already made, so the
    /// thumbnails on screen wait the new length from their next press.
    var minimumHold: TimeInterval
    var onTap: () -> Void
    var onHold: () -> Void
    /// Translation since the hold began, in window coordinates (stable while the view moves).
    var onMove: (CGSize) -> Void
    var onEnd: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = minimumHold
        hold.allowableMovement = 12        // more than this before the hold fires is a scroll, not a hold
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(hold)
        context.coordinator.hold = hold
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        // Settings › This iPad (or iPhone) changed the hold: this thumbnail's next press waits the new length.
        if let hold = context.coordinator.hold, hold.minimumPressDuration != minimumHold { hold.minimumPressDuration = minimumHold }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: HoldDragOverlay
        /// The thumbnail's long press, for `updateUIView` to give it a new length.
        weak var hold: UILongPressGestureRecognizer?
        private var start = CGPoint.zero
        init(_ parent: HoldDragOverlay) { self.parent = parent }

        @objc func tapped() { parent.onTap() }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: g.view?.window)
            switch g.state {
            case .began: start = p; parent.onHold()
            case .changed: parent.onMove(CGSize(width: p.x - start.x, height: p.y - start.y))
            case .ended, .cancelled, .failed: parent.onEnd()
            default: break
            }
        }
    }
}

/// The frame of the thumbnail whose submenu is open, reported up to the screen root.
struct WindowMenuAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

/// macOS's three lights in a floating submenu beside the held thumbnail: below it when the bar
/// is at the top of the screen, above it when the bar is at the bottom (portrait's halves), and
/// always below it on a phone upright, where the strip sits under row 1 and the key row below has
/// room on every phone (above, it would cover row 1 on the shortest). A tap anywhere else
/// dismisses it. Drawn by the screen root, over everything.
struct WindowLightsMenu: View {
    let anchor: Anchor<CGRect>
    let window: WindowInfo
    let command: (WindowCommand.Action) -> Void
    let dismiss: () -> Void
    /// Whether a screen of this size always puts the lights below the thumbnail (the phone's
    /// arrangement); otherwise they go on the side of the screen's middle away from it.
    var alwaysBelow: (CGSize) -> Bool = { _ in false }

    private static let size = CGSize(width: 214, height: 62)
    /// The Duo's hinge (iOS 27.1): the lights keep off its fold.
    @Environment(\.duoEnvironment) private var duoEnvironment

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy[anchor]
            let w = Self.size.width, h = Self.size.height
            // Off the Duo's fold (iOS 27.1): onto a page beside it, below the thumbnail when above it
            // would sit on it; elsewhere as before.
            let at = DuoPosture.lightsMenu(x: min(max(frame.midX, w / 2 + 8), proxy.size.width - w / 2 - 8),
                                           below: alwaysBelow(proxy.size) || frame.midY < proxy.size.height / 2,
                                           thumbnail: frame, size: Self.size, gap: 8, screenWidth: proxy.size.width,
                                           fold: DuoPosture.read(proxy, duoEnvironment).info(in: proxy.size))
            let below = at.below, x = at.x, y = at.y
            ZStack {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss)
                HStack(spacing: 6) {
                    light(.close, Color(hex: 0xFF5F57), "xmark", "닫기")
                    light(.minimize, Color(hex: 0xFEBC2E), "minus", "최소화")
                    light(.fullScreen, Color(hex: 0x28C840), "arrow.up.left.and.arrow.down.right", "전체 화면")
                }
                .padding(.horizontal, 10)
                .frame(width: w, height: h)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Palette.control)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                )
                .position(x: x, y: y)
                .transition(.scale(scale: 0.8, anchor: below ? .top : .bottom).combined(with: .opacity))
            }
            .accessibilityLabel("\(window.appName) window actions")
        }
    }

    private func light(_ action: WindowCommand.Action, _ color: Color, _ symbol: String, _ label: String) -> some View {
        Button { command(action) } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(color).frame(width: 24, height: 24)
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.black.opacity(0.65))
                }
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Palette.barLabel)
                    .lineLimit(1)
            }
            .frame(width: 60)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) window")
    }
}

private struct WindowThumbnail: View {
    let window: WindowInfo
    let image: UIImage?
    let icon: UIImage?
    let isActive: Bool
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    let badge: CGFloat
    let menuOpen: Bool
    let lifted: Bool
    /// VoiceOver's routes to what the finger does with a tap, the hold submenu and the drag.
    let onSelect: () -> Void
    let onCommand: ((WindowCommand.Action) -> Void)?
    let onMove: (Int) -> Void

    var body: some View {
        if let onCommand {
            accessibleCard
                .accessibilityAction(named: "창 닫기") { onCommand(.close) }
                .accessibilityAction(named: "창 최소화") { onCommand(.minimize) }
                .accessibilityAction(named: "전체 화면") { onCommand(.fullScreen) }
        } else {
            accessibleCard
        }
    }

    private var accessibleCard: some View {
        card
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(window.appName) window: \(window.title)" + (isActive ? ", showing now" : ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { onSelect() }
            .accessibilityAction(named: "왼쪽으로 이동") { onMove(-1) }
            .accessibilityAction(named: "오른쪽으로 이동") { onMove(1) }
    }

    /// The thumbnail with its badge, halo, wiggle and lift.
    private var card: some View {
        let halo = RoundedRectangle(cornerRadius: radius + 5, style: .continuous)
            .strokeBorder(Palette.accent, lineWidth: 2)
            .padding(-5)
        return preview
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            // The active halo sits under the app badge: the badge's bar-coloured ring then reads as
            // cutting through the halo, instead of the halo slicing across the icon. It follows the
            // thumbnail's own radius so both sizes keep the same 3 pt gap.
            .overlay { if isActive { halo } }
            // The badge barely scales with the thumbnail; it is the app's identity, not chrome,
            // so it only shrinks once, to 22 pt, on the outer display's smallest bar.
            .overlay(alignment: .bottomLeading) { appBadge.offset(x: -6, y: 6) }
            // Held: the Home Screen wiggle, until the submenu is dismissed. Lifted: bigger, with a shadow.
            .rotationEffect(.degrees(menuOpen ? 1.8 : 0))
            .offset(y: menuOpen ? -1 : 0)
            .animation(menuOpen ? .easeInOut(duration: 0.13).repeatForever(autoreverses: true) : .easeOut(duration: 0.15),
                       value: menuOpen)
            .scaleEffect(lifted ? 1.08 : (menuOpen ? 1.04 : 1))
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 10, y: 4)
            .anchorPreference(key: WindowMenuAnchorKey.self, value: .bounds) { menuOpen ? $0 : nil }
    }

    @ViewBuilder private var preview: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            VStack(spacing: 0) {
                Palette.thumbTitleBar.frame(height: 9)
                Palette.thumbBody
            }
        }
    }

    /// The app icon, with a 2 pt bar-coloured ring around it so it cuts through the thumbnail's
    /// edge and its halo instead of sitting on top of them.
    private var appBadge: some View {
        let corner = (badge * 0.29).rounded()      // 7 at 24 pt, 6 at 22
        return AppIcon(image: icon, name: window.appName, size: badge, radius: corner,
                       fontSize: (badge * 0.42).rounded())
            .background {
                RoundedRectangle(cornerRadius: corner + 2, style: .continuous)
                    .fill(Palette.bar)
                    .frame(width: badge + 4, height: badge + 4)
            }
    }
}

/// An app icon, or its first two letters while the host has not sent one.
struct AppIcon: View {
    let image: UIImage?
    let name: String
    let size: CGFloat
    let radius: CGFloat
    let fontSize: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Palette.iconFallback.overlay(
                    Text(String(name.prefix(2)))
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - App drawer

private struct OpenApp: Identifiable {
    let bundleID: String
    let name: String
    let windows: [WindowInfo]
    var id: String { bundleID }
}

struct AppDrawer: View {
    @ObservedObject var client: StreamClient
    @Binding var drawerOpen: Bool
    @State private var search = ""
    @State private var layout = AppDrawerLayout()
    @State private var folderID: UUID?
    @State private var editingMac: String?
    /// The search field has the keyboard. Set only by DEBUG `-SillDrawerSearch` (ContentView's
    /// contract); a tap focuses the field as before.
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            if let why = client.lockWhy, !client.lockView {
                // A locked Mac sends no windows, apps or icons (its LockPolicy, docs/locked-mac-plan.md),
                // and launches nothing: one line where they would be.
                lockedLine(why)
                Spacer(minLength: 0)
            } else {
                // The off-console view (docs/off-console-plan.md): what the picture is, above the open apps; nothing
                // is launched then, so no All apps.
                if client.lockView { viewLine }
                HStack {
                    searchField
                    if !client.isSecondaryScene, let mac = client.appDrawerMacID, !client.lockView {
                        Button {
                            searchFocused = false
                            editingMac = mac
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("앱 목록 정리")
                    }
                }
                ScrollView {
                    VStack(spacing: 6) {
                        if client.lockView {
                            header("열린 창")
                            ForEach(openApps.filter { matches($0.name) }) { app in
                                appRow(AppInfo(name: app.name, bundleID: app.bundleID), open: app)
                            }
                        } else {
                            organizedApps
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            if client.lockWhy == nil, !client.lockView, !opensOnVirtualDesktop, let message = client.applicationActivationMessage {
                Text(message).font(.caption).padding(.top, 4)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.bar))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.65), radius: 30, x: 0, y: 24)
        .onChange(of: client.appDrawerMacID, initial: true) { _, mac in
            editingMac = nil
            folderID = nil
            layout = mac.flatMap {
                UserDefaults.standard.data(forKey: storageKey($0))
            }.flatMap {
                try? JSONDecoder().decode(AppDrawerLayout.self, from: $0)
            } ?? AppDrawerLayout()
        }
        .onChange(of: client.lockWhy) { _, why in
            if why != nil { editingMac = nil }
        }
        .sheet(isPresented: Binding(get: { editingMac != nil }, set: { if !$0 { editingMac = nil } })) {
            if let mac = editingMac {
                AppDrawerEditor(layout: layout, apps: allApps, folderID: folderID) { updated in
                    guard !client.isSecondaryScene, mac == client.appDrawerMacID, client.lockWhy == nil, !client.lockView,
                          let data = try? JSONEncoder().encode(updated) else { return }
                    UserDefaults.standard.set(data, forKey: storageKey(mac))
                    layout = updated
                    if !layout.folders.contains(where: { $0.id == folderID }) { folderID = nil }
                }
            }
        }
    }

    private func storageKey(_ mac: String) -> String { "sill.appDrawer.layout.v1.\(mac)" }

    @ViewBuilder private var organizedApps: some View {
        let open = openApps
        let apps = drawerApps(open: open)
        let openByID = Dictionary(uniqueKeysWithValues: open.map { ($0.bundleID, $0) })
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0) })
        if !layout.isCustomized {
            let matching = apps.filter { matches($0.name) }
            let opened = matching.filter { openByID[$0.bundleID] != nil }
            let others = matching.filter { openByID[$0.bundleID] == nil }
            if !opened.isEmpty {
                header("열린 창")
                ForEach(opened) { appRow($0, open: openByID[$0.bundleID]) }
            }
            if !others.isEmpty {
                header("모든 앱")
                ForEach(others) { appRow($0, open: nil) }
            }
        } else if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let folder = layout.folders.first(where: { $0.id == folderID }) {
                DrawerRow(height: 44, highlighted: false, title: folder.name, trailing: nil,
                          action: { folderID = nil }) {
                    Image(systemName: "chevron.left").frame(width: 32)
                }
                .accessibilityHint("앱 목록으로 돌아가기")
            } else {
                ForEach(layout.folders) { folder in
                    DrawerRow(height: 46, highlighted: false, title: folder.name, trailing: nil,
                              action: { folderID = folder.id }) {
                        Image(systemName: "folder").frame(width: 32)
                    }
                }
            }
            ForEach(layout.apps(in: folderID, available: apps.map(\.bundleID)).compactMap { byID[$0] }) {
                appRow($0, open: openByID[$0.bundleID])
            }
        } else {
            ForEach(apps.filter { matches($0.name) }) { appRow($0, open: openByID[$0.bundleID]) }
        }
    }

    private var opensOnVirtualDesktop: Bool {
        !client.isSecondaryScene && client.active == .desktop && client.settings.host?.opensAppsOnVirtualDesktop == true
    }

    private func appRow(_ app: AppInfo, open: OpenApp?) -> some View {
        let count = open.map { "\($0.windows.count)개 창" }
        return DrawerRow(height: 46, highlighted: app.bundleID == activeBundleID, title: app.name,
                         trailing: count, action: {
                            if opensOnVirtualDesktop {
                                client.launch(bundleID: app.bundleID)
                                withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
                            } else {
                                client.activateApplication(bundleID: app.bundleID)
                            }
                         }) {
            AppIcon(image: client.icons[app.bundleID], name: app.name, size: 32, radius: 9, fontSize: 12)
        }
        .disabled(client.lockView || (!opensOnVirtualDesktop && !client.canActivateApplication))
    }

    /// A locked Mac (`StreamClient.lockWhy`): one line in place of the search field and both lists, read
    /// by VoiceOver as it is (the lock symbol is not).
    private func lockedLine(_ why: LockedMac.Why) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: why == .otherUser ? "person.2.fill" : "lock.fill")
                .font(.system(size: 15))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text(LockedMac.line(mac: client.macName, why: why))
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.control))
    }

    /// The off-console view's line, in the locked line's look (person.2.fill), read by VoiceOver as it is.
    private var viewLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 15))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text(LockedMac.viewPanelLine)
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.control))
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18))
                .foregroundStyle(Palette.muted)
            TextField("", text: $search,
                      prompt: Text("\(client.macName)의 앱 검색").foregroundColor(Palette.muted))
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityLabel("이 Mac의 앱 검색")
                .focused($searchFocused)
        }
        .frame(height: 48)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.control))
        #if DEBUG
        .onAppear(perform: searchFromLaunchArguments)
        #endif
    }

    #if DEBUG
    /// `-SillDrawerSearch <text>` (ContentView's contract): the drawer, once open, searches for that
    /// text with the keyboard up for its field, as a tap and typing would, so a photo shows what the
    /// keyboard leaves in view of the results.
    private func searchFromLaunchArguments() {
        guard let query = UserDefaults.standard.string(forKey: "SillDrawerSearch") else { return }
        search = query
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            searchFocused = true
            print("harness: the drawer's search field has the keyboard, searching for \"\(query)\"")
        }
    }
    #endif

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
    }

    // MARK: Contents

    /// Running apps, grouped from the window list and kept in its front-to-back order.
    private var openApps: [OpenApp] {
        var order: [String] = []
        var names: [String: String] = [:]
        var grouped: [String: [WindowInfo]] = [:]
        for window in client.windows {
            if grouped[window.bundleID] == nil {
                order.append(window.bundleID)
                names[window.bundleID] = window.appName
            }
            grouped[window.bundleID, default: []].append(window)
        }
        return order.map { OpenApp(bundleID: $0, name: names[$0] ?? $0, windows: grouped[$0] ?? []) }
    }

    private var allApps: [AppInfo] { drawerApps(open: openApps) }

    private func drawerApps(open: [OpenApp]) -> [AppInfo] {
        var seen = Set(open.map(\.bundleID))
        let installed = client.apps.filter { seen.insert($0.bundleID).inserted }
        return open.map { AppInfo(name: $0.name, bundleID: $0.bundleID) } + installed.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var activeBundleID: String? {
        guard case .window(let id) = client.active else { return nil }
        return client.windows.first { $0.id == id }?.bundleID
    }

    private func matches(_ name: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || name.range(of: query, options: .caseInsensitive) != nil
    }
}

private struct AppDrawerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var layout: AppDrawerLayout
    let apps: [AppInfo]
    @State var folderID: UUID?
    let save: (AppDrawerLayout) -> Void
    @State private var naming = false
    @State private var renameID: UUID?
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section("폴더") {
                    Button {
                        folderID = nil
                    } label: {
                        Label("앱 목록", systemImage: folderID == nil ? "checkmark" : "square.grid.2x2")
                    }
                    ForEach(layout.folders) { folder in
                        HStack {
                            Button {
                                folderID = folder.id
                            } label: {
                                Label(folder.name, systemImage: folderID == folder.id ? "checkmark" : "folder")
                            }
                            .buttonStyle(.borderless)
                            Spacer()
                            Menu {
                                Button("이름 변경") {
                                    renameID = folder.id
                                    name = folder.name
                                    naming = true
                                }
                                Button("폴더 해제") {
                                    layout.removeFolder(folder.id)
                                    if folderID == folder.id { folderID = nil }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("\(folder.name) 폴더 설정")
                        }
                    }
                    .onMove { layout.folders.move(fromOffsets: $0, toOffset: $1) }
                }
                Section(layout.folders.first { $0.id == folderID }?.name ?? "앱 목록") {
                    let ids = layout.apps(in: folderID, available: apps.map(\.bundleID))
                    let names = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0.name) })
                    ForEach(ids, id: \.self) { id in
                        HStack {
                            Text(names[id] ?? id)
                            Spacer()
                            Menu {
                                if folderID != nil {
                                    Button("앱 목록으로 이동") { layout.moveApp(id, to: nil) }
                                }
                                ForEach(layout.folders.filter { $0.id != folderID }) { folder in
                                    Button(folder.name) { layout.moveApp(id, to: folder.id) }
                                }
                            } label: {
                                Image(systemName: "folder")
                            }
                            .disabled(layout.folders.isEmpty)
                            .accessibilityLabel("\(names[id] ?? id) 이동")
                        }
                    }
                    .onMove { offsets, destination in
                        var ordered = ids
                        ordered.move(fromOffsets: offsets, toOffset: destination)
                        layout.reorderApps(ordered, in: folderID)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("앱 목록 정리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button {
                        renameID = nil
                        name = ""
                        naming = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("새 폴더")
                    Button("저장") { save(layout); dismiss() }
                }
            }
            .alert(renameID == nil ? "새 폴더" : "폴더 이름 변경", isPresented: $naming) {
                TextField("폴더 이름", text: $name)
                Button("취소", role: .cancel) {}
                Button("확인") {
                    if let renameID { layout.renameFolder(renameID, to: name) }
                    else { layout.createFolder(named: name) }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

/// One app row: icon, name, optional trailing count.
struct DrawerRow<Leading: View>: View {
    let height: CGFloat
    let highlighted: Bool
    let title: String
    let trailing: String?
    let action: () -> Void
    let leading: () -> Leading

    init(height: CGFloat, highlighted: Bool, title: String, trailing: String?,
         action: @escaping () -> Void, @ViewBuilder leading: @escaping () -> Leading) {
        self.height = height
        self.highlighted = highlighted
        self.title = title
        self.trailing = trailing
        self.action = action
        self.leading = leading
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                leading()
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let trailing {
                    // Whole, on one line, whatever the title's length: the title truncates instead
                    // ("Not paired", "Update Sill" and "3 windows" hold a space).
                    Text(trailing)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(highlighted ? Palette.control : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Larger Picture's view of what streams

extension PhonePortraitLayout.Streaming {
    /// What the Mac's window list says streams (`StreamClient.active`), as Larger Picture's rule
    /// (`PhonePortraitLayout.largerPicture(switchOn:streaming:)`) reads it.
    init(_ source: StreamSource) {
        switch source {
        case .none: self = .nothing
        case .desktop: self = .desktop
        case .window: self = .window
        }
    }
}

/// Sill's magnifier on (MacMagnifier, build 113): a small "돋보기 켜짐 · 끄기" at the picture's top right whose tap turns
/// the Mac's zoom off. Where the Mac's keyboard shortcut for zoom is turned on, Settings' footnote says (build 115).
private struct MacMagnifierBadge: View {
    @ObservedObject var client: StreamClient

    var body: some View {
        if client.macMagnifier.on {
            VStack(alignment: .trailing, spacing: 6) {
                Button { client.toggleMacMagnifier(off: true) } label: {
                    Label(MacMagnifier.indicator, systemImage: "plus.magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.72)))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("돋보기 켜짐. 끄기")
            }
            .padding(12)
        }
    }
}
