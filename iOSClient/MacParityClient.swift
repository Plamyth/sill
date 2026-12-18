import Foundation
#if canImport(StreamProtocol)
import StreamProtocol
#endif

// What an iPad does with the Mac's parity parts (StreamProtocol/MacParity.swift; docs/ccr-ipad-mac-parity-plan.md H6, H7),
// each judged here as a pure rule and each behind the window list's say (`MacParity.has`): a Mac that names none, such as
// Host 256, gets what the device sent before. Checked in Tests/checks/mac-parity-client.

/// Row 38: a finger that lands on a window's title bar drags the window at once, no long press first.
enum TitleBarDrag {
    /// Whether a finger landing at (`x`, `y`), fractions of the picture, is on a title bar: only while the Desktop of one
    /// display streams (`display`), the host sends frames (`capable`), and the front window under it has its title bar there.
    static func lands(x: Double, y: Double, display: DisplayInfo?, windows: [WindowInfo], capable: Bool) -> Bool {
        guard capable, let display, display.width > 0, display.height > 0 else { return false }
        let framed = windows.compactMap { w in w.frame.map { (id: w.id, frame: $0) } }
        return WindowFrame.titleBar(at: x * Double(display.width), y * Double(display.height), display: display.id, in: framed) != nil
    }
}

/// Row 18: the iPad's keyboard comes up as the Mac's keyboard focus enters a text field and goes down as it leaves, when no
/// hardware keyboard is attached. Only an edge acts: a person who put the keyboard away while the focus stays is not fought,
/// and a keyboard the person opened is never taken down by the focus leaving.
struct TextFocusKeyboard {
    enum Action: Equatable { case none, show, hide }
    private var focused = false
    private var shownByFocus = false

    /// The Mac's `textFocus` as the host last said, with the hardware keyboard and the soft keyboard now.
    mutating func changed(focus: Bool, hardwareKeyboard: Bool, keyboardShown: Bool) -> Action {
        guard focus != focused else { return .none }
        focused = focus
        if focus {
            guard !hardwareKeyboard, !keyboardShown else { return .none }
            shownByFocus = true
            return .show
        }
        defer { shownByFocus = false }
        return shownByFocus && keyboardShown && !hardwareKeyboard ? .hide : .none
    }

    /// A session ended or another began: no focus is remembered.
    mutating func reset() { self = TextFocusKeyboard() }
}

/// H7: the screenshot requests this device has out, and the answers that settle them. One answer settles one request:
/// a repeat, a stranger's and a late one (after its time ran out) settle nothing.
struct ScreenshotPending {
    static let timeout: TimeInterval = 20
    static let timedOutNotice = "Mac 스크린샷이 오지 않았습니다. Mac 데스크탑에는 저장됐을 수 있습니다."
    private var open: [UUID: Date] = [:]

    var isEmpty: Bool { open.isEmpty }

    mutating func request(_ id: UUID, at now: Date) { open[id] = now }

    /// Whether `id` is a request still waiting; settling it removes it.
    mutating func settle(_ id: UUID, at now: Date) -> Bool {
        guard let sent = open.removeValue(forKey: id) else { return false }
        return now.timeIntervalSince(sent) <= Self.timeout
    }

    /// The requests that waited out their time, forgotten; how many.
    mutating func expire(at now: Date) -> Int {
        let late = open.filter { now.timeIntervalSince($0.value) > Self.timeout }.keys
        for id in late { open[id] = nil }
        return late.count
    }

    mutating func reset() { open = [:] }

    /// What the device says of an answer: nil when it saves the picture, else the short notice.
    static func notice(for result: ScreenshotResult) -> String? {
        result.ok ? nil : "Mac 스크린샷을 받지 못했습니다" + (result.reason.map { ": \(SafeText.label($0, limit: 80))" } ?? "") + "."
    }
}

/// H10: the iPad's own work screen (`role: ipadExtendedDesktop`) is the first screen of every connection (Noah, 2026-12-18:
/// "디폴트는 아이패드에서 접속하게되면 해당 아이패드 전용 확장화면으로 최대한 빨리"). Every connection asks once; a person's pick of
/// another monitor holds for that connection only, and the next one asks again.
enum WorkScreenDefault {
    /// Whether this connection is to open on the work screen: an iPad's primary window, the switch (Mac screen settings) on,
    /// no person's pick of another monitor on this connection, and a Mac that makes it (names `MacParity.workScreen`) or
    /// already lists it.
    static func wanted(pad: Bool, primary: Bool, switchOn: Bool, personPicked: Bool, hostNames: Bool, listed: Bool) -> Bool {
        pad && primary && switchOn && !personPicked && (hostNames || listed)
    }

    /// Whether the connection's automatic pick of the main monitor waits: the work screen is wanted, listed already, and not
    /// yet asked for, so the first picture is the work screen's, never the main monitor's first.
    static func holdsMain(wanted: Bool, listed: Bool, asked: Bool) -> Bool {
        wanted && listed && !asked
    }

    /// The connection's automatic pick when nothing was remembered, never none while the Mac lists any display: the work
    /// screen while it is wanted; else the one main monitor that is no device's own screen; else the work screen (a Mac
    /// whose main display is the work screen, Host 486); else the one main display; else the first.
    static func automaticPick(_ displays: [DisplayInfo], wanted: Bool) -> DisplayInfo? {
        let work = displays.filter { $0.role == role }
        let workScreen = work.count == 1 ? work.first : nil
        if wanted, let workScreen { return workScreen }
        let main = displays.filter { $0.isMain && $0.role == nil }
        if main.count == 1 { return main.first }
        let anyMain = displays.filter(\.isMain)
        return workScreen ?? (anyMain.count == 1 ? anyMain.first : nil) ?? displays.first
    }

    /// The work screen's role in the Mac's display list.
    static let role = "ipadExtendedDesktop"
}
