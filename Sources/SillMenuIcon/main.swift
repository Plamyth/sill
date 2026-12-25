import AppKit

// Sill's menu bar icon, and nothing else (MenuIconProcess, in the app, says why). Reads MenuIconLook lines, writes a line
// for a click, and ends when the app does.

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_DFL)

@MainActor
final class Icon: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?
    private var glyph: StatusGlyph.State?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Thread.detachNewThread {
            while let line = readLine() {
                guard let look = try? JSONDecoder().decode(MenuIconLook.self, from: Data(line.utf8)) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.show(look) } }
            }
            exit(0)
        }
    }

    private func show(_ look: MenuIconLook) {
        let item = self.item ?? make()
        guard let button = item.button else { return }
        let state = StatusGlyph.State.allCases.first { "\($0)" == look.glyph } ?? .idle
        if glyph != state {
            glyph = state
            button.image = StatusGlyph.image(state)
        }
        if button.toolTip != look.toolTip { button.toolTip = look.toolTip }
        if button.accessibilityLabel() != look.label { button.setAccessibilityLabel(look.label) }
        button.highlight(look.menuOpen)
    }

    private func make() -> NSStatusItem {
        let made = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        made.autosaveName = "SillStatusItem"
        made.button?.target = self
        made.button?.action = #selector(clicked)
        made.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item = made
        return made
    }

    @objc private func clicked() {
        guard let button = item?.button, let window = button.window else { return }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        print("\(Double(frame.minX)) \(Double(frame.minY))")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let icon = MainActor.assumeIsolated { Icon() }
app.delegate = icon
app.run()
