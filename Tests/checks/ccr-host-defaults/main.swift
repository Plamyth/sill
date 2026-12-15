import Foundation
import Darwin
import SillHostCore

@main struct CCRHostDefaultsCheck {
    @MainActor static func main() {
        let scenario = CommandLine.arguments[1]
        let name = "ccr-host-defaults-fixture-" + UUID().uuidString
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        let isCCR = scenario != "upstream"
        if scenario == "existing" {
            prefs.set(true, forKey: HostSettings.Key.sendAudio)
            prefs.set(true, forKey: HostSettings.Key.shareFiles)
            prefs.set(false, forKey: HostSettings.Key.shareClipboard)
            prefs.set(false, forKey: HostSettings.Key.shareClipboardImages)
        }
        let settings = HostSettings(defaults: prefs,
            bundleIdentifier: isCCR ? "com.ambrion.sillcanvas.mac" : "example.upstream")
        let config = settings.config
        func check(_ condition: Bool, _ label: String) {
            guard condition else {
                print("FAIL \(scenario): \(label)")
                exit(1)
            }
        }
        check(!config.remoteAccess && !config.internetAccess && config.requirePairing, "formal pairing and no remote/internet defaults")
        check(!settings.showPairingWindowToScreenSharing, "pairing screen is private")
        check(settings.updateCheck == !isCCR, "automatic update default is unchanged")
        if scenario == "fresh" {
            check(!config.sendAudio && !config.shareClipboard && !config.shareClipboardImages && !config.shareFiles,
                  "new sharing requires CCR opt-in")
        } else if scenario == "existing" {
            check(config.sendAudio && config.shareFiles && !config.shareClipboard && !config.shareClipboardImages,
                  "saved choices override registered defaults")
            settings.config.bitrate = 8_000_000
            check(prefs.bool(forKey: HostSettings.Key.sendAudio) && prefs.bool(forKey: HostSettings.Key.shareFiles),
                  "an unrelated change retains saved opt-ins")
            check(!prefs.bool(forKey: HostSettings.Key.shareClipboard) && !prefs.bool(forKey: HostSettings.Key.shareClipboardImages),
                  "an unrelated change retains saved refusals")
        } else {
            check(scenario == "upstream", "known fixture scenario")
            check(config.sendAudio && config.shareFiles && config.shareClipboard, "upstream defaults are unchanged")
        }
        print("PASS CCR Host settings \(scenario); isolated preferences, no app, listener, or real devices")
    }
}
