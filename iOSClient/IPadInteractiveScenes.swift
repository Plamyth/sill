#if os(iOS)
import SwiftUI
import UIKit
import Combine
import StreamProtocol

// Explicit build opt-in only. The ordinary iPad source-identity plist remains single-scene.
enum IPadInteractiveSceneFeature {
    static var enabled: Bool {
        UIDevice.current.userInterfaceIdiom == .pad &&
            Bundle.main.object(forInfoDictionaryKey: "CCRInteractiveScenesEnabled") as? Bool == true
    }
}

private struct PrimarySceneReporterKey: EnvironmentKey {
    static let defaultValue: (StreamClient?) -> Void = { _ in }
}
private struct SecondarySceneRequestKey: EnvironmentKey {
    static let defaultValue: ((StreamClient) -> Void)? = nil
}
extension EnvironmentValues {
    var reportIPadPrimaryScene: (StreamClient?) -> Void {
        get { self[PrimarySceneReporterKey.self] }
        set { self[PrimarySceneReporterKey.self] = newValue }
    }
    var requestIPadSecondaryScene: ((StreamClient) -> Void)? {
        get { self[SecondarySceneRequestKey.self] }
        set { self[SecondarySceneRequestKey.self] = newValue }
    }
}

final class IPadInteractiveScenes: ObservableObject {
    @Published private(set) var slots = IPadSceneSlots()
    @Published private(set) var target: IPadInteractiveTarget?
    @Published private(set) var authenticatedTarget: IPadInteractiveTarget?
    private weak var primary: StreamClient?
    private var primaryObservation: AnyCancellable?
    private var pendingOpen: IPadInteractiveTarget?
    private var stops: [UUID: () -> Void] = [:]

    func bindPrimary(_ client: StreamClient?) {
        guard primary !== client else { refreshTarget(); return }
        primaryObservation = nil
        primary = client
        primaryObservation = client?.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshTarget() }
        }
        refreshTarget()
    }
    private func refreshTarget() {
        let authenticated = primary?.interactivePrimaryTarget
        if authenticatedTarget != authenticated { authenticatedTarget = authenticated }
        let continuing = target.flatMap { primary?.permitsInteractiveContinuation($0) == true ? $0 : nil }
        let next = authenticated ?? continuing
        guard target != next else { return }
        pendingOpen = nil
        // Cancel the old peer before exposing another primary Mac. Keep the OS window reusable.
        if let owner = slots.owners[.secondary] { stops[owner]?() }
        target = next
    }
    func permits(_ candidate: IPadInteractiveTarget) -> Bool {
        slots.owners[.primary] != nil &&
            (primary?.interactivePrimaryTarget == candidate ||
             (target == candidate && primary?.permitsInteractiveContinuation(candidate) == true))
    }
    func permitsNewConnection(_ candidate: IPadInteractiveTarget) -> Bool {
        slots.owners[.primary] != nil && primary?.interactivePrimaryTarget == candidate
    }
    func prepareOpen(from client: StreamClient) -> Bool {
        guard client === primary, let candidate = client.interactivePrimaryTarget, permitsNewConnection(candidate) else { return false }
        if slots.owners[.secondary] == nil { pendingOpen = candidate }
        return true
    }
    func takeExplicitOpen() -> IPadInteractiveTarget? {
        defer { pendingOpen = nil }
        guard let pendingOpen, permitsNewConnection(pendingOpen) else { return nil }
        return pendingOpen
    }
    func claim(_ slot: IPadSceneSlot, owner: UUID) { _ = slots.claim(slot, owner: owner) }
    func retire(_ slot: IPadSceneSlot, owner: UUID) {
        guard slots.release(slot, owner: owner) else { return }
        let stop = stops.removeValue(forKey: owner)
        stop?()
        if slot == .primary { bindPrimary(nil) }
    }
    func onRetire(owner: UUID, stop: @escaping () -> Void) { stops[owner] = stop }
}

struct IPadInteractiveSceneRoot<Primary: View>: View {
    let slot: IPadSceneSlot
    @ObservedObject var scenes: IPadInteractiveScenes
    @ViewBuilder let primary: () -> Primary
    @State private var owner = UUID()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        Group {
            if scenes.slots.owners[slot] == owner {
                if slot == .primary {
                    primary()
                        .environment(\.reportIPadPrimaryScene, { client in
                            guard scenes.slots.owners[.primary] == owner else { return }
                            scenes.bindPrimary(client)
                        })
                        .environment(\.requestIPadSecondaryScene, { client in
                            guard supportsMultipleWindows, scenes.prepareOpen(from: client) else { return }
                            openWindow(id: "ipad-interactive", value: IPadSceneSlot.secondary)
                        })
                }
                else { IPadSecondaryScene(scenes: scenes, owner: owner) }
            } else {
                Text("이 화면의 창이 이미 열려 있습니다.")
            }
        }
        .background(SceneLifetimeObserver(attached: { scenes.claim(slot, owner: owner) },
                                          disconnected: { scenes.retire(slot, owner: owner) }))
        .onAppear { scenes.claim(slot, owner: owner) }
        .onDisappear { scenes.retire(slot, owner: owner) }
    }
}

/// Tracks this window only. Background/inactive is not a scene discard or a different window's close.
private struct SceneLifetimeObserver: UIViewRepresentable {
    let attached: () -> Void
    let disconnected: () -> Void

    func makeUIView(context: Context) -> LifetimeView {
        LifetimeView(attached: attached, disconnected: disconnected)
    }
    func updateUIView(_ view: LifetimeView, context: Context) {}

    final class LifetimeView: UIView {
        private let attached: () -> Void
        private let disconnected: () -> Void
        private weak var scene: UIWindowScene?
        private var token: NSObjectProtocol?

        init(attached: @escaping () -> Void, disconnected: @escaping () -> Void) {
            self.attached = attached; self.disconnected = disconnected
            super.init(frame: .zero)
            isHidden = true; isUserInteractionEnabled = false
            token = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification,
                object: nil, queue: .main) { [weak self] note in
                    guard let self, let scene = note.object as? UIWindowScene, scene === self.scene else { return }
                    self.disconnected()
                }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            self.scene = scene
            DispatchQueue.main.async { [weak self] in self?.attached() }
        }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}

/// Deliberately has no settings, pairing, audio, Sentry, Canvas or app-launch surfaces.
private struct IPadSecondaryScene: View {
    @ObservedObject var scenes: IPadInteractiveScenes
    let owner: UUID
    @StateObject private var client = StreamClient(secondaryScene: true)
    @State private var overlay = InputOverlayProxy()
    @State private var keyboardShown = false
    @State private var appsOpen = false
    @State private var panel = CGSize.zero
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("보조 화면")
                Spacer()
                if client.connected {
                    Menu("모니터", systemImage: "display") {
                        ForEach(client.displays.filter { $0.role == nil }, id: \.id) { display in
                            Button("\(display.name) · \(display.width)×\(display.height)") {
                                client.selectDisplay(display)
                            }
                            .disabled(!client.displaySelectionReady)
                        }
                    }
                    Button("앱 목록", systemImage: "square.grid.2x2") { appsOpen = true }
                    Button("키보드", systemImage: "keyboard") { overlay.setKeyboard(shown: !keyboardShown) }
                    Button("연결 해제", systemImage: "xmark") { client.closeSecondaryScene() }
                } else {
                    Button("주 창의 Mac에 연결", systemImage: "desktopcomputer") {
                        if let target = scenes.authenticatedTarget { connect(target) }
                    }
                    .disabled(scenes.authenticatedTarget == nil)
                }
            }
            .padding(12)
            if client.connected {
                ZStack {
                    StreamView(client: client)
                    InputOverlay(videoSize: client.videoSize, send: { client.sendInput($0) },
                        setOwnPointer: { client.setOwnPointer($0, from: $1) }, proxy: overlay,
                        isKeyboardShown: $keyboardShown,
                        macRepeatsKeys: { KeyTyping.macRepeats(keyRepeat: client.hostKeyRepeat) },
                        captureInputSender: { client.captureInputSender() })
                }
                .overlay { LockedMacShade(client: client) }
                .clipped()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { panel = $0; sendViewport() }
            } else {
                Text(client.status).padding()
                Spacer()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if client.connected {
                RemoteDock(client: client).padding(.horizontal, 18).padding(.vertical, 8).background(.black)
            }
        }
        .sheet(isPresented: $appsOpen) { AppDrawer(client: client, drawerOpen: $appsOpen) }
        .background(.black).foregroundStyle(.white)
        .background(WindowSessionObserver(client: client))
        .onAppear {
            scenes.onRetire(owner: owner) { [weak client] in client?.closeSecondaryScene() }
            let proxy = overlay
            client.onCaretMayMove = { [weak proxy] in proxy?.caretMayHaveMoved() }
            client.onInputAdmissionChanged = { [weak proxy] in proxy?.inputAdmissionChanged() }
            updateInput()
            if let target = scenes.takeExplicitOpen() { connect(target) }
        }
        .onDisappear { client.closeSecondaryScene() }
        .onChange(of: phase) { _, _ in updateInput() }
        .onChange(of: appsOpen) { _, open in
            if open { client.cancelVisionInputs() }
            updateInput()
        }
        .onChange(of: client.active) { _, _ in overlay.caretMayHaveMoved(); sendViewport() }
        .onChange(of: client.connected) { _, _ in sendViewport() }
        .onReceive(HardwareKeyboardMonitor.shared.$attached) { overlay.update(attached: $0) }
    }

    private func connect(_ target: IPadInteractiveTarget) {
        guard scenes.permitsNewConnection(target) else { return }
        client.connectSecondaryScene(target, current: { [weak scenes] in scenes?.permits(target) == true })
    }

    private func updateInput() {
        client.setSecondarySceneForeground(phase == .active)
        var takers: Set<HardwareKeyboardPolicy.Taker> = phase == .active ? [] : [.inactive]
        if appsOpen { takers.insert(.workspace) }
        overlay.update(takers: takers)
        if phase != .active { overlay.inputAdmissionChanged() }
    }
    private func sendViewport() {
        guard client.connected, panel.width > 0, panel.height > 0 else { return }
        client.sendViewport(Viewport(width: Double(panel.width), height: Double(panel.height),
            scale: nil, fps: StreamClient.wantedFPS(remote: client.awayCapsFrameRate)))
    }
}
#endif
