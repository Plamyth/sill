#if os(iOS)
import SwiftUI
import UIKit
import Combine
import AVFAudio
import StreamProtocol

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
private struct WorkspaceControlWindowKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct WorkspaceWindowAvailableKey: EnvironmentKey { static let defaultValue = false }
private struct WorkspaceForegroundKey: EnvironmentKey {
    static let defaultValue: ((StreamClient, Bool, Bool) -> Void)? = nil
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
    var workspaceControlWindow: (() -> Void)? {
        get { self[WorkspaceControlWindowKey.self] }
        set { self[WorkspaceControlWindowKey.self] = newValue }
    }
    var canOpenWorkspaceWindow: Bool {
        get { self[WorkspaceWindowAvailableKey.self] }
        set { self[WorkspaceWindowAvailableKey.self] = newValue }
    }
    var reportWorkspaceForeground: ((StreamClient, Bool, Bool) -> Void)? {
        get { self[WorkspaceForegroundKey.self] }
        set { self[WorkspaceForegroundKey.self] = newValue }
    }
}

/// Each UI identity owns a client. Only the control client owns shared Mac/device facilities.
final class IPadInteractiveScenes: ObservableObject {
    @Published private(set) var slots = IPadSceneSlots()
    @Published private(set) var target: IPadInteractiveTarget?
    @Published private(set) var authenticatedTarget: IPadInteractiveTarget?
    private var primary: StreamClient?
    private var primaryObservation: AnyCancellable?
    private var clients: [IPadSceneSlot: StreamClient] = [:]
    private var pendingOpen: [IPadSceneSlot: IPadInteractiveTarget] = [:]
    private var stops: [UUID: () -> Void] = [:]
    private var foreground: [IPadSceneSlot: (active: Bool, visible: Bool)] = [:]
    private var audioFront: (active: Bool, visible: Bool)?
    private var audioObservers: [AnyCancellable] = []

    init() { observeAudioEvents() }

    var canOpenWindow: Bool { slots.canReserve && authenticatedTarget != nil }
    func client(for slot: IPadSceneSlot) -> StreamClient? { clients[slot] }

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
        for slot in Array(pendingOpen.keys) { cancelOpen(slot) }
        for (slot, owner) in slots.owners where slot != slots.control { stops[owner]?() }
        target = next
    }
    func permits(_ candidate: IPadInteractiveTarget) -> Bool {
        slots.control != nil &&
            (primary?.interactivePrimaryTarget == candidate ||
             (target == candidate && primary?.permitsInteractiveContinuation(candidate) == true))
    }
    func permitsNewConnection(_ candidate: IPadInteractiveTarget) -> Bool {
        slots.control != nil && primary?.interactivePrimaryTarget == candidate
    }
    func prepareOpen(from client: StreamClient) -> IPadSceneSlot? {
        guard slots.owners.keys.contains(where: { clients[$0] === client }), client.connected,
              let candidate = primary?.interactivePrimaryTarget, permitsNewConnection(candidate) else { return nil }
        let slot = IPadSceneSlot.workspace(UUID())
        guard slots.reserve(slot) else { return nil }
        pendingOpen[slot] = candidate
        // openWindow has no success callback. A missing OS attach must not consume capacity forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.cancelOpen(slot) }
        return slot
    }
    func takeExplicitOpen(_ slot: IPadSceneSlot) -> IPadInteractiveTarget? {
        guard let candidate = pendingOpen.removeValue(forKey: slot), permitsNewConnection(candidate) else { return nil }
        return candidate
    }
    private func cancelOpen(_ slot: IPadSceneSlot) {
        pendingOpen[slot] = nil
        slots.cancelReservation(slot)
        finishIfEmpty()
    }
    func openRequested(_ slot: IPadSceneSlot, owner: UUID) {
        guard slots.owners[slot] == owner, let client = clients[slot],
              let candidate = takeExplicitOpen(slot) else { return }
        connect(client, to: candidate)
    }
    func reconnect(_ slot: IPadSceneSlot, owner: UUID) {
        guard slots.owners[slot] == owner, let client = clients[slot], let candidate = authenticatedTarget,
              permitsNewConnection(candidate) else { return }
        connect(client, to: candidate)
    }
    private func connect(_ client: StreamClient, to candidate: IPadInteractiveTarget) {
        client.connectSecondaryScene(candidate, current: { [weak self] in self?.permits(candidate) == true })
    }
    func claim(_ slot: IPadSceneSlot, owner: UUID) {
        guard slots.claim(slot, owner: owner) else { return }
        guard clients[slot] == nil else { return }
        let client: StreamClient
        if slot == slots.control, let primary { client = primary }
        else { client = StreamClient(secondaryScene: slot != slots.control) }
        client.workspaceWindowsManaged = true
        clients[slot] = client
        if slot == slots.control { bindPrimary(client) }
        else { stops[owner] = { [weak client] in client?.closeSecondaryScene() } }
    }
    func retire(_ slot: IPadSceneSlot, owner: UUID) {
        guard slots.release(slot, owner: owner) else { return }
        stops.removeValue(forKey: owner)?()
        foreground[slot] = nil
        if clients[slot] !== primary { clients[slot] = nil }
        else { primary?.retireWorkspacePresentation() }
        updateAudioForeground()
        finishIfEmpty()
    }
    func onRetire(owner: UUID, stop: @escaping () -> Void) { stops[owner] = stop }
    private func finishIfEmpty() {
        guard slots.control == nil else { return }
        primaryObservation = nil
        primary?.closeWorkspaceOwner()
        primary = nil
        clients.removeAll()
        target = nil; authenticatedTarget = nil
        audioFront = nil
    }
    func reportForeground(_ slot: IPadSceneSlot, owner: UUID, active: Bool, visible: Bool) {
        guard slots.owners[slot] == owner else { return }
        foreground[slot] = (active, visible)
        updateAudioForeground()
    }
    private func updateAudioForeground() {
        let active = foreground.values.contains { $0.active }
        let visible = foreground.values.contains { $0.visible }
        guard audioFront?.active != active || audioFront?.visible != visible else { return }
        audioFront = (active, visible)
        primary?.sound.setSceneForeground(visible)
        if !active {
            primary?.remoteAudioControl.backgrounded()
            if visible { primary?.microphoneBecameInactive() }
            else { primary?.microphoneBackgrounded() }
        }
    }
    private func observeAudioEvents() {
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main).sink { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            if kind == AVAudioSession.InterruptionType.began.rawValue { self?.primary?.audioSessionChanged(.interruptionBegan) }
            else if kind == AVAudioSession.InterruptionType.ended.rawValue {
                let raw = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
                self?.primary?.audioSessionChanged(.interruptionEnded(shouldResume: AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume)))
            }
        }.store(in: &audioObservers)
        center.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main).sink { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            guard reason != AVAudioSession.RouteChangeReason.categoryChange.rawValue else { return }
            let unavailable = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue || reason == AVAudioSession.RouteChangeReason.noSuitableRouteForCategory.rawValue
            self?.primary?.audioSessionChanged(unavailable ? .outputUnavailable : .routeChanged)
        }.store(in: &audioObservers)
        center.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.primary?.audioSessionChanged(.mediaReset)
        }.store(in: &audioObservers)
    }
}

struct IPadInteractiveSceneRoot: View {
    let slot: IPadSceneSlot
    @ObservedObject var scenes: IPadInteractiveScenes
    @State private var owner = UUID()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        Group {
            if scenes.slots.owners[slot] == owner, let client = scenes.client(for: slot) {
                ContentView(client: client, reconnectWorkspace: { _ in scenes.reconnect(slot, owner: owner) })
                    .readsDuoPosture()
                    .environment(\.workspaceControlWindow, client.isSecondaryScene ? {
                        if let control = scenes.slots.control { openWindow(id: "ipad-interactive", value: control) }
                    } : nil)
                    .environment(\.canOpenWorkspaceWindow, supportsMultipleWindows && scenes.canOpenWindow)
                    .environment(\.requestIPadSecondaryScene, { source in
                        guard supportsMultipleWindows, let next = scenes.prepareOpen(from: source) else { return }
                        openWindow(id: "ipad-interactive", value: next)
                    })
                    .environment(\.reportWorkspaceForeground, { _, active, visible in
                        scenes.reportForeground(slot, owner: owner, active: active, visible: visible)
                    })
                    .onAppear { scenes.openRequested(slot, owner: owner) }
            } else {
                Text("원격 창을 열 수 없습니다. 기존 창이나 연결 한도를 확인해 주세요.")
            }
        }
        .background(SceneLifetimeObserver(attached: { scenes.claim(slot, owner: owner) },
                                          disconnected: { scenes.retire(slot, owner: owner) }))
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
        private var disconnectToken: NSObjectProtocol?
        private var activationToken: NSObjectProtocol?
        private var attachGeneration: UInt64 = 0
        private var attachedGeneration: UInt64?
        private var retired = false

        init(attached: @escaping () -> Void, disconnected: @escaping () -> Void) {
            self.attached = attached; self.disconnected = disconnected
            super.init(frame: .zero)
            isHidden = true; isUserInteractionEnabled = false
            disconnectToken = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification,
                object: nil, queue: .main) { [weak self] note in
                    guard let self, let scene = note.object as? UIWindowScene, scene === self.scene else { return }
                    self.retire()
                }
            activationToken = NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification,
                object: nil, queue: .main) { [weak self] note in
                    guard let self, let scene = note.object as? UIWindowScene, scene === self.scene else { return }
                    self.scheduleAttachment()
                }
        }
        required init?(coder: NSCoder) { fatalError() }
        private func retire() {
            guard !retired else { return }
            retired = true
            attachGeneration &+= 1
            disconnected()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachGeneration &+= 1
            guard let windowScene = window?.windowScene else { return }
            scene = windowScene
            scheduleAttachment()
        }
        private func scheduleAttachment() {
            guard !retired, let window, let scene, window.windowScene === scene else { return }
            let generation = attachGeneration
            DispatchQueue.main.async { [weak self, weak window, weak scene] in
                guard let self, let window, let scene, !self.retired,
                      self.attachGeneration == generation, self.attachedGeneration != generation,
                      self.window === window, window.windowScene === scene, self.scene === scene,
                      scene.activationState != .unattached else { return }
                self.attachedGeneration = generation
                self.attached()
            }
        }
        deinit {
            if let activationToken { NotificationCenter.default.removeObserver(activationToken) }
            if let disconnectToken { NotificationCenter.default.removeObserver(disconnectToken) }
        }
    }
}

#endif
