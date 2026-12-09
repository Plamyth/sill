#if ENTRY_PROBE
import EntryProbeUI
final class SillAppDelegate {}
#else
import SwiftUI
import UIKit
final class SillAppDelegate: NSObject, UIApplicationDelegate {}
#endif

struct ContentView: View {
    init() {
        #if ENTRY_PROBE
        EntryProbe.content += 1
        #endif
    }
    #if !ENTRY_PROBE
    var body: some View { EmptyView() }
    #endif
}

struct CanvasWorkspace: View {
    init() {
        #if ENTRY_PROBE
        EntryProbe.workspace += 1
        #endif
    }
    #if !ENTRY_PROBE
    var body: some View { EmptyView() }
    #endif
}

extension View {
    func readsDuoPosture() -> some View { self }
}

#if os(iOS) || ENTRY_PROBE
#if ENTRY_PROBE
final class IPadInteractiveScenes {}
#else
final class IPadInteractiveScenes: ObservableObject {}
#endif
enum IPadInteractiveSceneFeature {
    static var enabled: Bool { ProcessInfo.processInfo.environment["ENTRY_INTERACTIVE"] == "1" }
}
struct IPadInteractiveSceneRoot<Primary: View>: View {
    #if !ENTRY_PROBE
    let primary: () -> Primary
    var body: some View { primary() }
    #endif
    init(slot: IPadSceneSlot, scenes: IPadInteractiveScenes, @ViewBuilder primary: @escaping () -> Primary) {
        #if ENTRY_PROBE
        if slot == .secondary { EntryProbe.secondary += 1 }
        else { _ = primary() }
        #else
        self.primary = primary
        #endif
    }
}
#endif
