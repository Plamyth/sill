@MainActor enum IntegrationEffects {
    static var resolve: (() -> Void)?, raise: (() -> Void)?, activate: (() -> Void)?
    static var raiseOK = true, activateOK = true
    static func reset() { resolve = nil; raise = nil; activate = nil; raiseOK = true; activateOK = true }
}

@main struct GlobalFocusIntegration {
    @MainActor static func main() async {
        var checks = 0, failures = 0
        func check(_ value: Bool, _ label: String) { checks += 1; if !value { failures += 1; print("FAIL " + label) } }
        let a = CGRect(x: -1000, y: 0, width: 1000, height: 800), b = CGRect(x: 0, y: 0, width: 1000, height: 800)
        for scenario in ["visible", "minimized", "not minimized", "resolve revoked", "raise revoked", "activate revoked", "raise failed", "activate failed", "focus failed", "PID replaced", "capture revoked", "inventory revoked"] {
            NativeState.reset(); IntegrationEffects.reset(); SessionLock.shared.allowed = true
            NativeState.window(1)
            let host = Coordinator(), connection = NWConnection(), lane = Lane(), id = ObjectIdentifier(connection)
            host.connections[id] = connection; host.routes[id] = Route(); host.peerStreams[id] = lane
            lane.displayID = 2; lane.state.display = DisplaySelection(displayID: 2, inventoryID: host.catalog.displayInventory.revision!)
            host.catalog.physicalFrames = [1: a, 2: b]
            let request = ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: lane.generation, videoEpoch: lane.epoch!.id, windowID: 1)
            let epoch = lane.epoch, source = lane.source, frames = NativeState.frames
            if scenario == "minimized" || scenario == "not minimized" {
                NativeState.windows[0].isOnScreen = false
                NativeState.minimized[1] = scenario == "minimized"
            }
            switch scenario {
            case "resolve revoked": IntegrationEffects.resolve = { SessionLock.shared.allowed = false }
            case "raise revoked": IntegrationEffects.raise = { SessionLock.shared.allowed = false }
            case "activate revoked": IntegrationEffects.activate = { SessionLock.shared.allowed = false }
            case "raise failed": IntegrationEffects.raiseOK = false
            case "activate failed": IntegrationEffects.activateOK = false
            case "focus failed": NativeState.focus = false
            case "PID replaced": IntegrationEffects.resolve = { NSRunningApplication.apps[0].instanceIdentity = UUID(); NSRunningApplication.apps[0].launchDate = Date(timeIntervalSince1970: 200) }
            case "capture revoked": IntegrationEffects.raise = { lane.epoch = nil }
            case "inventory revoked": IntegrationEffects.raise = { host.catalog.displayInventory.revision = UUID() }
            default: break
            }
            host.send(request, connection: connection)
            for _ in 0..<250 {
                if !host.server.sent.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            let success = scenario == "visible" || scenario == "minimized"
            check(!host.server.sent.isEmpty && (host.server.sent.last?.status == .activated) == success, "actual Coordinator/Native outcome " + scenario)
            let effects: [String]
            switch scenario {
            case "visible", "activate revoked", "activate failed", "focus failed": effects = ["raise", "key", "activate"]
            case "minimized": effects = ["restore", "raise", "key", "activate"]
            case "raise revoked", "raise failed", "capture revoked", "inventory revoked": effects = ["raise"]
            default: effects = []
            }
            check(NativeState.effects == effects, "current admission fences actual Native effects " + scenario)
            check(NativeState.frames == frames && NSWorkspace.shared.opens == 0, "existing exact window never moves or reopens " + scenario)
            check(lane.source == source && lane.displayID == 2 && (scenario == "capture revoked" || lane.epoch == epoch), "capture remains independent of focused display " + scenario)
        }
        for scenario in ["move", "exact", "nil", "false", "no epoch", "partial scope", "virtual", "none", "pending", "inventory", "peer", "after move epoch", "after move source geometry", "after move peer", "after move permission", "after move PID"] {
            NativeState.reset(); IntegrationEffects.reset(); SessionLock.shared.allowed = true
            NativeState.window(9); NativeState.axCount = 1
            let host = Coordinator(), connection = NWConnection(), lane = Lane(), id = ObjectIdentifier(connection)
            host.connections[id] = connection; host.routes[id] = Route(); host.peerStreams[id] = lane
            let target = CGRect(x: 0, y: 0, width: 640, height: 480)
            host.catalog.physicalFrames = [1: target, 2: a]
            lane.state.display = DisplaySelection(displayID: 1, inventoryID: host.catalog.displayInventory.revision!)
            var request = ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: lane.generation,
                videoEpoch: lane.epoch!.id, windowID: scenario == "exact" ? 9 : nil, displayID: 1,
                displayInventoryID: host.catalog.displayInventory.revision!, moveWindowToSelectedDisplay: true)
            if scenario == "nil" { request.moveWindowToSelectedDisplay = nil }
            if scenario == "false" { request.moveWindowToSelectedDisplay = false }
            if scenario == "virtual" { host.catalog.displayInventory.infos[0].role = "ipadExtendedDesktop" }
            if scenario == "none" { lane.source = .none; lane.epoch = nil }
            if scenario == "pending" { lane.state.pending = UUID() }
            if scenario == "inventory" { request.displayInventoryID = UUID() }
            if scenario == "peer" { connection.state = .cancelled }
            if scenario == "after move epoch" { NativeState.onMove = { lane.epoch = nil } }
            if scenario == "after move source geometry" { NativeState.onMove = { host.catalog.physicalFrames?[2]?.origin.x -= 1 } }
            if scenario == "after move peer" { NativeState.onMove = { lane.incarnation = UUID() } }
            if scenario == "after move permission" { NativeState.onMove = { NativeState.trusted = false } }
            if scenario == "after move PID" { NativeState.onMove = { NSRunningApplication.apps[0].instanceIdentity = UUID() } }
            let epoch = lane.epoch, source = lane.source
            if scenario == "no epoch" || scenario == "partial scope" {
                var object = try! JSONSerialization.jsonObject(with: Wire.encode(request)) as! [String: Any]
                object.removeValue(forKey: scenario == "no epoch" ? "videoEpoch" : "displayInventoryID")
                host.sendRaw(try! JSONSerialization.data(withJSONObject: object), connection: connection)
            } else { host.send(request, connection: connection) }
            for _ in 0..<100 {
                if !host.server.sent.isEmpty { break }
                await Task.yield()
            }
            let success = scenario == "move" || scenario == "exact"
            check((host.server.sent.last?.status == .activated) == success, "coupled move result " + scenario)
            if scenario.hasPrefix("after move") {
                check(NativeState.effects == ["move"], "cancel after first effect, no focus/reselection " + scenario)
            } else if success {
                check(NativeState.effects == ["move", "raise", "key", "activate"] && target.contains(NativeState.frames[9]!), "coupled placement and exact focus " + scenario)
            } else { check(NativeState.effects.isEmpty, "invalid or legacy remote scope effects zero " + scenario) }
            check(lane.source == source && lane.displayID == 1 && (scenario == "after move epoch" || lane.epoch == epoch), "move never selects capture " + scenario)
        }
        print("\(checks - failures) passed, \(failures) failed; actual Coordinator/controller/Native with inert OS and paired admission adapters")
        if failures > 0 { exit(1) }
    }
}
