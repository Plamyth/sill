import SwiftUI

@main
struct SillApp: App {
    /// Only `buildMenu(with:)`: the Mac's menus in the iPad's menu bar on iPadOS 26 (SillAppDelegate).
    @UIApplicationDelegateAdaptor(SillAppDelegate.self) var appDelegate
    #if DEBUG
    @State private var runtimeReceiptError: String?
    #endif

    private var isOfficialApp: Bool {
        ["com.ambrion.sillcanvas.ipad", "com.ambrion.sillcanvas.iphone"]
            .contains(Bundle.main.bundleIdentifier ?? "")
    }

    #if os(iOS)
    @StateObject private var interactiveScenes = IPadInteractiveScenes()
    #endif

    #if os(iOS)
    private var interactiveEntryAllowed: Bool {
        guard isOfficialApp, IPadInteractiveSceneFeature.enabled else { return false }
        #if DEBUG
        guard case .normal = CanvasRuntime.launch else { return false }
        #endif
        return true
    }
    #endif

    @State private var legacyRelayWarning = false
    init() {
        guard isOfficialApp else { return }
        #if DEBUG
        guard case .normal = CanvasRuntime.launch else { return }
        #endif
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true)
            try SillDocuments.isolateLegacyRelay(in: SillDocuments.documents, support: support)
        } catch {
            _legacyRelayWarning = State(initialValue: true)
        }
        // What a quit left of the files waiting to go to a Mac (Sill's own copies: DeviceFiles.outbox), and of
        // files from a Mac that never came whole (SillDocuments.incoming).
        Task { @MainActor in await CanvasLaunch.checkSaveWhenAsked() }
        DeviceFiles.cleanOutbox()
        DeviceFiles.cleanIncoming()
    }

    var body: some Scene {
        #if os(iOS)
        WindowGroup("CCR Sill", id: "ipad-interactive", for: IPadSceneSlot.self) { $slot in
            Group {
                if interactiveEntryAllowed {
                    IPadInteractiveSceneRoot(slot: slot, scenes: interactiveScenes)
                } else { primaryContent }
            }
            .alert("이전 그림판 연결 파일을 보호하지 못했습니다", isPresented: $legacyRelayWarning) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("파일 앱의 CCR Sill 폴더에 canvas-relay.json이 남아 있다면 공유하지 마세요. 저장 공간을 확인하고 앱을 다시 열어 주세요.")
            }
        } defaultValue: { .workspace(UUID()) }
        #else
        WindowGroup { primaryContent }
        #endif
    }

    @ViewBuilder private var primaryContent: some View {
            #if DEBUG
            switch CanvasRuntime.launch {
            case .isolated:
                CanvasWorkspace()
                    .onAppear {
                        do {
                            try CanvasRuntime.writeRuntimeReceipt()
                            runtimeReceiptError = nil
                        } catch {
                            runtimeReceiptError = "격리 테스트 실행 영수증을 저장하지 못했습니다. 테스트 설정을 확인하세요."
                        }
                    }
                    .overlay(alignment:.top) {
                        if let runtimeReceiptError {
                            Text(runtimeReceiptError)
                                .padding()
                                .accessibilityIdentifier("canvasTestRuntimeReceiptError")
                        }
                    }
            case .invalid:
                Text(CanvasRuntime.TestError.invalid.localizedDescription)
                    .padding()
                    .accessibilityIdentifier("canvasTestRuntimeError")
            case .normal:
                if isOfficialApp {
                    ContentView()
                        .readsDuoPosture()
                } else {
                    Text("이 앱에서는 Mac에 연결할 수 없습니다. 기존 정식 CCR Sill 앱을 열어 주세요.")
                        .padding()
                        .accessibilityIdentifier("sillAppIdentityError")
                }
            }
            #else
            // iOS 27.1 on the iPhone Duo: the hinge for the layouts (DuoPostureReader); nothing
            // before iOS 27.1 or on a device without a hinge.
            if isOfficialApp {
                ContentView()
                    .readsDuoPosture()
            } else {
                Text("이 앱에서는 Mac에 연결할 수 없습니다. 기존 정식 CCR Sill 앱을 열어 주세요.")
                    .padding()
                    .accessibilityIdentifier("sillAppIdentityError")
            }
            #endif
    }
}
