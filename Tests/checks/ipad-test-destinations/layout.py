from pathlib import Path
import sys


def block(source, marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


root = Path(__file__).resolve().parents[3]
screen = (root / "iOSClient/StreamScreen.swift").read_text()
portrait = (root / "iOSClient/PortraitStreamScreen.swift").read_text()
menus = (root / "iOSClient/MacMenuButton.swift").read_text()
assert "IPadToolbarLayout(width: width - 2 * bar.padding, baseButtons: isPad ? 5 : 4," in screen
assert "IPadToolbarLayout(width: width, baseButtons: (closeMenu == nil ? 3 : 4) + (isPad ? 1 : 0)," in portrait
# Build 114: the iPad's bars hold the menu's close button, and no Keyboard button (it is in More).
top = block(screen, "private struct TopBar: View")
assert "SkyfallButton(client: client" in top and "SkyfallButton(client: client" in block(portrait, "private func windowBar(")
assert "if UIDevice.current.userInterfaceIdiom != .pad {" in top and "FullScreenPolicy.Copy.closeButtonLabel" in top
assert "toggleKeyboard: { setSettings(false, false); toggleKeyboard() }" in top
assert "FullScreenPolicy.Copy.closeButtonLabel" in block(portrait, "private func windowBar(")
assert 'keyboardShown ? "키보드 숨기기" : "키보드 표시"' in block(screen, "private struct IPadWorkspaceMenuTrigger:")
assert "menusFit: layout.menusInline, workspaceInline: layout.workspaceInline" in screen
assert "if workspaceInline {" in screen and "if layout.workspaceInline {" in portrait
assert "if UIDevice.current.userInterfaceIdiom == .pad {" in block(screen, "private struct TopBar: View")
assert "if UIDevice.current.userInterfaceIdiom == .pad {" in block(portrait, "private func windowBar(")
assert "IPadWorkspaceMenu(" in block(screen, "private struct TopBar: View")
assert "IPadWorkspaceMenu(" in block(portrait, "private func windowBar(")
assert "IPadWorkspaceMenuTrigger(" in block(screen, "struct IPadWorkspaceMenu: View")
assert "private var toolbarPinned:" not in screen and "toolbarAutoHide" not in screen
assert "workspaceMenuOpen ||" in block(screen, "private var keyboardTakers:")
assert "onOpenChange: workspaceMenuChanged" in block(screen, "private struct TopBar: View")
assert "onOpenChange: workspaceMenuChanged" in block(portrait, "private func windowBar(")
assert screen.count("workspaceMenuChanged: { workspaceMenuOpen = $0 }") == 2
assert "MacMenuTriggerButton" in block(screen, "private struct IPadWorkspaceMenuTrigger:")
assert 'UIAction(title: "업데이트"' in block(screen, "private struct IPadWorkspaceMenuTrigger:")
assert "openAppUpdate: openAppUpdate" in block(screen, "struct IPadWorkspaceMenu: View")
content = (root / "iOSClient/ContentView.swift").read_text()
assert 'Button("업데이트"' in content and "if !client.connected, !client.isSecondaryScene {" in content
assert '.environment(\\.openIPadAppUpdate, { client.appUpdatePresented = true })' in content
# Aa is absent from every rendered bar; the viewport's text-scale contract remains.
assert "TextScaleControl(" not in screen + portrait
assert ".tourTarget(.textSize)" not in screen + portrait
assert "@State private var scaleOpen" not in screen and "@Binding var scaleOpen" not in portrait
assert "scale: textScale," in block(screen, "private func sendViewport(")
assert "textScale: $textScale, windowMenu: $windowMenu" in block(screen, "private func portrait(")
assert "onDockSwipe" not in screen + portrait
assert "dockOpen" not in screen + portrait
assert screen.count("RemoteDock(client: client)") == 1
dock = block(screen, "struct RemoteDock: View")
dock_menu = block(dock, ".contextMenu")
assert 'Button("열기", systemImage: "arrow.up.forward.app")' in dock_menu
assert "client.activateApplication(bundleID: app.bundleID)" in dock_menu
assert dock.count("client.activateApplication(bundleID: app.bundleID)") == 2
assert "client.select(" not in dock and "client.launch(" not in dock
assert "applicationActivationMessage" not in dock and "Mac Dock 항목을 불러오는 중" not in dock
inset = block(screen, ".safeAreaInset(edge: .bottom, spacing: 0)")
assert "RemoteDock(client: client)" in inset and "InputOverlay(" not in inset
assert "if !client.dockApps.isEmpty {" in inset
assert ".padding(.vertical, 8)" in inset and ".padding(.horizontal, 18)" in inset
assert "edges: chromeHidden ? (UIDevice.current.userInterfaceIdiom == .pad ? .all : [.top, .leading, .trailing]) : []" in screen
# Available-space and panel measurement occur inside the bottom inset, sharing video/input bounds.
assert screen.index("availableSize = size") < screen.index(".safeAreaInset(edge: .bottom, spacing: 0)")
for text, marker in [(screen, "private func liveContentArea("), (portrait, "private func livePicturePane(")]:
    pane = block(text, marker)
    assert "ZoomedStreamView(client: client, zoom: zoom" in pane and pane.count("InputOverlay(") == 1
    assert ".onGeometryChange(for: CGSize.self" in pane and "RemoteDock(" not in pane
for text, marker in [(screen, "private func contentArea("), (portrait, "private func picturePane(")]:
    assert "if preview {\n            Color.clear" in block(text, marker)
inputs = (root / "iOSClient/InputOverlay.swift").read_text()
assert "onDockSwipe" not in inputs and "edgePan" not in inputs
assert "zoomStroke.panBegan()" in block(inputs, "@objc private func handlePan(")
assert "scroll(gesture, .finger)" in block(inputs, "@objc private func handlePan(")
assert "return proxy.view === self && proxy.remoteInputAllowed" in inputs
assert "prefersPointerLocked" not in screen + portrait + inputs
types = [block(screen, "struct IPadToolbarLayout {"), block(screen, "struct BarMetrics {")]
types.append(block(portrait, "struct PortraitMetrics {").split("    static let phone = PortraitMetrics(")[0] + "}")
types.append("struct MacMenuButton {" + block(menus, "static func fits(") + "}")
checks = r'''
func checkToolbarBounds() {
    func verify(width: CGFloat, padding: CGFloat, base: Int, button: CGFloat, height: CGFloat,
                gap: CGFloat, thumb: CGFloat, workspace: Bool, menus: Bool) {
        let available = width - 2 * padding
        for hasMenus in [false, true] {
            let layout = IPadToolbarLayout(width: available, baseButtons: base,
                                          buttonWidth: button, gap: gap, thumbWidth: thumb, isPad: true, hasMenus: hasMenus)
            precondition(layout.workspaceInline == (workspace || menus), "Wrong workspace placement at \(width) pt")
            precondition(!layout.menusInline, "The iPad's bar has no Menus button (build 112) at \(width) pt")
            let count = base + (layout.workspaceInline ? 1 : 0) + (hasMenus && layout.menusInline ? 1 : 0)
            let controls = CGFloat(count) * (layout.buttonWidth + gap)
            precondition(controls <= available, "Controls overflow at \(width) pt")
            precondition(layout.buttonWidth >= 44 && height >= 44, "Touch target shrank")
            if layout.workspaceInline || hasMenus && layout.menusInline {
                precondition(available - controls >= thumb + 16, "Inline controls displaced the thumbnail")
            }
        }
    }
    let p = PortraitMetrics.compact
    for width: CGFloat in [320, 400, 500] {
        verify(width: width, padding: p.padSide, base: 4, button: p.buttonWidth,
               height: p.buttonHeight, gap: 12, thumb: p.thumbWidth, workspace: width == 500, menus: false)
        verify(width: width, padding: p.padSide, base: 5, button: p.buttonWidth,
               height: p.buttonHeight, gap: 12, thumb: p.thumbWidth, workspace: false, menus: false)
    }
    let l = BarMetrics.compact
    verify(width: 500, padding: l.padding, base: 5, button: l.buttonWidth,
           height: l.buttonHeight, gap: l.gap, thumb: l.thumbWidth, workspace: false, menus: false)
    let regularPortrait = PortraitMetrics.regular
    verify(width: 710, padding: regularPortrait.padSide, base: 4, button: regularPortrait.buttonWidth,
           height: regularPortrait.buttonHeight, gap: 12, thumb: regularPortrait.thumbWidth, workspace: true, menus: true)
    // The iPad mini upright and up, with the close button (build 114): the canvas still fits inline.
    for width: CGFloat in [744, 820, 1032] {
        verify(width: width, padding: regularPortrait.padSide, base: 5, button: regularPortrait.buttonWidth,
               height: regularPortrait.buttonHeight, gap: 12, thumb: regularPortrait.thumbWidth, workspace: true, menus: true)
    }
    let regularLandscape = BarMetrics.regular
    verify(width: 1024, padding: regularLandscape.padding, base: 5, button: regularLandscape.buttonWidth,
           height: regularLandscape.buttonHeight, gap: regularLandscape.gap, thumb: regularLandscape.thumbWidth,
           workspace: true, menus: true)
    for base in [3, 4, 5] {
        for hasMenus in [false, true] {
            let count = base + 1
            let threshold = CGFloat(count) * (l.buttonWidth + l.gap) + l.thumbWidth + 16
            for delta: CGFloat in [-1, 0, 1] {
                let layout = IPadToolbarLayout(width: threshold + delta, baseButtons: base,
                                              buttonWidth: l.buttonWidth, gap: l.gap, thumbWidth: l.thumbWidth,
                                              isPad: true, hasMenus: hasMenus)
                precondition(layout.workspaceInline == (delta >= 0), "Workspace fit boundary is wrong")
            }
        }
        let phone = IPadToolbarLayout(width: 2000, baseButtons: base, buttonWidth: l.buttonWidth,
                                     gap: l.gap, thumbWidth: l.thumbWidth, isPad: false, hasMenus: false)
        precondition(!phone.workspaceInline, "iPad workspace leaked into phone toolbar")
        precondition(phone.buttonWidth == l.buttonWidth, "Phone button width changed")
        precondition(phone.menusInline, "The phone's bar keeps its Menus button")
    }
    print("Toolbar bounds passed for 320/400/500 pt portrait, 500 pt landscape, regular widths and fit boundaries")
}
'''
Path(sys.argv[1]).write_text("import Foundation\n" + "\n".join(types) + checks)
