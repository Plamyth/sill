import Foundation

@main struct SecondaryReconnectChecks {
    @MainActor static func main() {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ name: String) {
            precondition(value(), name); checks += 1
        }
        let target = IPadInteractiveTarget(macID: "trusted-mac", pin: Data(repeating: 1, count: 32))
        let inventory = UUID()
        let physical = DisplayInfo(id: 7, name: "secondary fixture", width: 1920, height: 1080, isMain: false)
        let main = DisplayInfo(id: 14, name: "main fixture", width: 1512, height: 982, isMain: true)
        func list(active: StreamSource = .none, revision: String = "new-peer-idle", admission: UInt64 = 1, ready: Bool = true) -> WindowList {
            let value = WindowList(macName: "fixture", windows: [], active: active, launchID: "same-boot",
                selectionRevision: revision, automaticDisplaySelection: 1, inputGeneration: "new-peer-generation", presentationInput: 1,
                displaySelection: 1, displays: [main, physical], displayInventoryID: inventory,
                activeDisplayID: active == .desktop ? 7 : nil, desktopSelectionRequired: true)
            var raw = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
            raw["sourceSelectionAdmission"] = ["schemaVersion": 1,"generation":admission,"ready":ready]
            return try! JSONDecoder().decode(WindowList.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        func fresh() -> Client {
            let c = Client(); c.isSecondaryScene = true; c.secondaryTarget = target
            c.secondaryPeerAllowed = true; c.active = .none
            c.savedMacs = [.init(macID: target.macID, fingerprintData: target.pin)]
            c.session?.home = .saved(pin: target.pin)
            c.secondaryRecovery.remember(.init(target: target, launchID: "same-boot", inventory: inventory, display: 7))
            c.connection = NWConnection() // a new peer, never the old peer's presentation permit
            c.beginAutomaticConnectionOpportunity(peer: c.connection!)
            return c
        }
        func picks(_ c: Client) -> [DisplaySelection] {
            c.allSent.filter { $0.0 == .selectDisplay }.compactMap { Wire.decode(DisplaySelection.self, from: $0.1) }
        }
        func deliver(_ c: Client, _ value: WindowList) {
            c.prepareAutomaticTicketCatalog(value)
            c.requestInitialDisplay(value, peer: c.connection!)
        }
        let restored = fresh()
        deliver(restored, list()); deliver(restored, list())
        check(picks(restored).count == 1 && picks(restored)[0].displayID == 7, "restore saved physical target, not main/first display")
        check(picks(restored)[0].origin == .automatic && picks(restored)[0].selectionRevision == "new-peer-idle" && picks(restored)[0].inventoryID == inventory,
              "existing automatic kind211 preserves new-peer CAS and inventory")
        check(restored.remoteAudioControl.changes == 0 && restored.microphoneChanges == 0, "restore never switches primary-owned audio")
        check(restored.secondarySelection == nil, "request submission does not claim input readiness")
        var ack = list(active: .desktop, revision: "accepted", admission: 2)
        ack.videoEpoch = VideoEpoch(generation: "new-peer-generation", source: .desktop,
            geometry: .init(x: 1512, y: 0, width: 1920, height: 1080), width: 1920, height: 1080)
        deliver(restored, ack)
        check(restored.secondarySelection?.peer == ObjectIdentifier(restored.connection!) && restored.secondarySelection?.display == 7,
              "matching host ACK binds only the new peer")
        check(!restored.visionInputBinding.isConfirmed, "ACK is distinct from actual presentation proof")

        let physicalUUID = UUID()
        func identified(_ value: WindowList, id: UInt32 = 7, uuid: UUID? = nil) -> WindowList {
            var raw = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
            var screens = raw["displays"] as! [[String: Any]]
            for i in screens.indices where screens[i]["id"] as? UInt32 == id {
                screens[i]["stableIdentity"] = "cgdisplay:" + (uuid ?? physicalUUID).uuidString.lowercased()
            }
            raw["displays"] = screens
            return try! JSONDecoder().decode(WindowList.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        func acknowledged() -> Client {
            let c = fresh()
            deliver(c, identified(list()))
            deliver(c, identified(ack))
            check(c.pendingDisplaySelection == nil && c.secondarySelection?.display == 7, "old peer confirmed the physical choice")
            c.connection = NWConnection()
            c.secondaryRecovery.transportChanged()
            c.secondarySelection = nil
            c.beginAutomaticConnectionOpportunity(peer: c.connection!)
            return c
        }
        var restarted = identified(list())
        restarted.launchID = "restarted-host"
        restarted.displayInventoryID = UUID()
        restarted.displays![1].id = 71
        restarted.selectionRevision = "fresh-restarted-idle"
        let afterRestart = acknowledged()
        deliver(afterRestart, restarted); deliver(afterRestart, restarted)
        check(picks(afterRestart).count == 1 && picks(afterRestart)[0].displayID == 71,
              "trusted Host restart resolves the same physical UUID to its fresh display ID")
        check(picks(afterRestart)[0].inventoryID == restarted.displayInventoryID &&
              picks(afterRestart)[0].selectionRevision == restarted.selectionRevision && picks(afterRestart)[0].origin == .automatic,
              "recovery submits only fresh inventory and admission")
        check(afterRestart.secondarySelection == nil && !afterRestart.visionInputBinding.isConfirmed,
              "old peer ACK never grants new input authority")
        check(afterRestart.remoteAudioControl.changes == 0 && afterRestart.microphoneChanges == 0,
              "restart recovery preserves primary-owned audio")
        let starting = acknowledged()
        var notListedYet = restarted
        notListedYet.displayInventoryID = nil; notListedYet.displays = []
        deliver(starting, notListedYet)
        check(picks(starting).isEmpty && starting.secondaryRecovery.choice != nil,
              "Host startup before initial inventory waits without discarding the physical choice")
        deliver(starting, restarted)
        check(picks(starting).first?.displayID == 71,
              "first completed inventory can restore after an early startup catalog")
        let canceledDuringStart = acknowledged()
        deliver(canceledDuringStart, notListedYet)
        canceledDuringStart.cancelSecondaryDisplayRecovery()
        deliver(canceledDuringStart, restarted)
        check(picks(canceledDuringStart).isEmpty && canceledDuringStart.secondaryRecovery.choice == nil,
              "explicit cancellation clears recovery even while Host inventory is pending")
        for fault in 0..<12 {
            let c = acknowledged(); var v = restarted
            switch fault {
            case 0: v.displays = [main, physical]
            case 1: v.displays!.append(v.displays![1])
            case 2: v = identified(v, id: 71, uuid: UUID())
            case 3: v.displays![1].role = "ipadExtendedDesktop"
            case 4: c.secondaryTarget = .init(macID: "other-mac", pin: target.pin)
            case 5: c.secondaryTarget = .init(macID: target.macID, pin: Data(repeating: 2, count: 32))
            case 6: v.launchID = nil
            case 7: v.launchID = ""
            case 8: v.displays![1].stableIdentity = nil
            case 9: v.displays![1].stableIdentity = "unrecognized:" + physicalUUID.uuidString
            case 10: v.displays![1].stableIdentity = "cgdisplay:not-a-uuid"
            default: v.displays![0].id = 71
            }
            deliver(c, v)
            check(picks(c).isEmpty && c.secondaryRecovery.choice == nil,
                  "ambiguous, absent, virtual or differently trusted physical identity cannot restore \(fault)")
        }
        let renumbered = acknowledged()
        var sameLaunch = restarted; sameLaunch.launchID = "same-boot"
        deliver(renumbered, sameLaunch)
        check(picks(renumbered).first?.displayID == 71, "same launch inventory refresh resolves the physical UUID too")
        let recycled = acknowledged()
        deliver(recycled, identified(list(), uuid: UUID()))
        check(picks(recycled).isEmpty && recycled.secondaryRecovery.choice == nil,
              "recycled numeric ID never replaces a confirmed physical UUID")
        var freshAck = restarted
        freshAck.active = .desktop; freshAck.activeDisplayID = 71
        freshAck.selectionRevision = "restarted-accepted"
        freshAck.videoEpoch = VideoEpoch(generation: "new-peer-generation", source: .desktop,
            geometry: .init(x: 1512, y: 0, width: 1920, height: 1080), width: 1920, height: 1080)
        let wrongAck = acknowledged()
        deliver(wrongAck, restarted)
        deliver(wrongAck, identified(freshAck, id: 71, uuid: UUID()))
        check(wrongAck.secondarySelection == nil && wrongAck.secondaryRecovery.choice == nil,
              "automatic ACK must confirm the same physical UUID that authorized recovery")
        deliver(afterRestart, freshAck)
        check(afterRestart.secondarySelection?.display == 71 &&
              afterRestart.secondarySelection?.peer == ObjectIdentifier(afterRestart.connection!) &&
              !afterRestart.visionInputBinding.isConfirmed,
              "fresh ACK rebinds selection while presentation remains separately unconfirmed")
        struct LegacyDisplay: Decodable { let id: UInt32; let role: String? }
        let encoded = try! JSONEncoder().encode(restarted.displays![1])
        check((try! JSONDecoder().decode(LegacyDisplay.self, from: encoded)).id == 71,
              "legacy clients ignore optional physical identity")
        check(!(try! JSONSerialization.jsonObject(with: JSONEncoder().encode(physical)) as! [String: Any]).keys.contains("stableIdentity"),
              "unknown physical identity is omitted on the wire")

        for fault in 0..<11 {
            let c = fresh(); var v = list()
            switch fault {
            case 0: v.launchID = "restarted-host"
            case 1: v.displayInventoryID = UUID()
            case 2: v.displays = [main]
            case 3: v.displays = [physical, physical]
            case 4: v.launchID = nil
            case 5: v.displayInventoryID = nil
            case 6: v.automaticDisplaySelection = nil
            case 7: v.presentationInput = nil
            case 8: v.active = .window(11)
            case 9: v.selectionRevision = nil
            default: v.selectionRevision = ""
            }
            deliver(c, v)
            check(picks(c).isEmpty && c.secondaryRecovery.choice == nil, "changed/unconfirmed catalog requires explicit choice \(fault)")
        }
        let noAuthority = fresh(); noAuthority.secondaryRecovery.cancel()
        deliver(noAuthority, list())
        check(picks(noAuthority).isEmpty, "UIKit restoration or unacknowledged previous request cannot recover")
        let wrongTrust = fresh(); wrongTrust.secondaryPeerAllowed = false
        deliver(wrongTrust, list())
        check(picks(wrongTrust).isEmpty, "same-primary current trust required before automatic restore")
        let readyLater = fresh()
        deliver(readyLater, list(admission: 1, ready: false))
        check(picks(readyLater).isEmpty, "existing admission preparation remains closed")
        deliver(readyLater, list(admission: 2))
        check(picks(readyLater).count == 1, "new ready admission permits one restore")
        deliver(readyLater, list(admission: 3))
        check(picks(readyLater).count == 2, "new host admission generation may retry without pretending to be human")
        let background = fresh(); background.secondarySceneForeground = false
        deliver(background, list())
        check(picks(background).isEmpty && background.secondaryRecoveryCatalog != nil, "inactive secondary caches current catalog without selecting")
        background.setAppPresentationForeground(true)
        check(picks(background).isEmpty, "primary/app foreground cannot reactivate secondary restoration")
        background.setSecondarySceneForeground(true)
        check(picks(background).count == 1, "own scene return revalidates and restores through automatic admission")
        let appAway = fresh(); appAway.appInForeground = false
        deliver(appAway, list())
        check(picks(appAway).isEmpty, "whole app background does not select")
        appAway.appInForeground = true
        appAway.setSecondarySceneForeground(true)
        check(picks(appAway).count == 1, "whole app return uses fresh current catalog")
        let selected = fresh(); let selectedList = ack
        deliver(selected, selectedList)
        check(picks(selected).isEmpty && selected.secondarySelection == nil && selected.secondaryRecoveryCatalog != nil,
              "already-selected target needs confirmed presentation, never a fabricated ACK")
        selected.visionInputBinding.isConfirmed = true; selected.visionInputBinding.epoch = selectedList.videoEpoch
        selected.restoreSecondaryDisplay(selectedList, peer: selected.connection!)
        check(picks(selected).isEmpty && selected.secondarySelection?.display == 7, "matching current display and actual presentation can rebind without overwriting source")
        let held = fresh(), heldPeer = held.connection!
        _ = held.link.hold(heldPeer)
        deliver(held, list())
        check(heldPeer.packets.isEmpty, "automatic restore queued on this secondary peer only")
        held.cancelSecondaryDisplayRecovery(); _ = held.link.unhold(heldPeer)
        check(picks(held).isEmpty && held.secondaryRecovery.choice == nil, "close/detach cancellation removes queued restore")
        let manual = fresh(), manualPeer = manual.connection!
        _ = manual.link.hold(manualPeer); deliver(manual, list())
        manual.selectDisplay(main); _ = manual.link.unhold(manualPeer)
        check(picks(manual).count == 1 && picks(manual)[0].origin == nil && picks(manual)[0].displayID == main.id,
              "manual choice cancels queued restoration without automatic override")
        let stale = fresh(), stalePeer = stale.connection!
        deliver(stale, list()); let stalePackets = stalePeer.packets.count
        stale.connection = NWConnection(); stale.beginAutomaticConnectionOpportunity(peer: stale.connection!)
        stale.restoreSecondaryDisplay(list(), peer: stalePeer)
        check(stalePeer.packets.count == stalePackets && stale.secondarySelection == nil, "old peer callbacks cannot restore or bind input")
        print("PASS \(checks) actual secondary reconnect adapter checks")
    }
}
