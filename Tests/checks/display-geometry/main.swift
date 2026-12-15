import Foundation
import CoreFoundation
import CoreGraphics

typealias CGDirectDisplayID = UInt32
typealias NSDeviceDescriptionKey = String

struct SCDisplay {
    var displayID: UInt32
    var width = 3840
    var height = 2160
    var frame = CGRect(x: 900, y: 900, width: 99, height: 99)
}

struct NSScreen {
    static var screens: [NSScreen] = []
    var deviceDescription: [String: Any]
    var localizedName: String
}

enum VirtualStage { static let vendorID = DesktopDisplays.sillVendor }
enum ExtendedDesktop { static let name = "iPad 확장 화면" }

enum OS {
    static var physical: [UInt32] = [1, 2]
    static var rects: [UInt32: CGRect] = [:]
    static var uuids: [UInt32: String] = [:]
    static var vendors: [UInt32: UInt32] = [:]
    static var products: [UInt32: UInt32] = [:]
    static var inactive: Set<UInt32> = []
    static var boundsReads: [UInt32] = []
}

func fakeCGDisplayIsActive(_ id: UInt32) -> UInt32 { OS.inactive.contains(id) ? 0 : 1 }
func fakeCGDisplayVendorNumber(_ id: UInt32) -> UInt32 { OS.vendors[id] ?? 0 }
func fakeCGDisplayModelNumber(_ id: UInt32) -> UInt32 { OS.products[id] ?? 0 }
func fakeCGMainDisplayID() -> UInt32 { 1 }
func fakeCGDisplayBounds(_ id: UInt32) -> CGRect {
    OS.boundsReads.append(id)
    return OS.rects[id] ?? .zero
}
func fakeCGDisplayCreateUUIDFromDisplayID(_ id: UInt32) -> Unmanaged<CFUUID>? {
    guard let text = OS.uuids[id], let uuid = CFUUIDCreateFromString(nil, text as CFString) else { return nil }
    return .passRetained(uuid)
}

final class Catalog {
    struct Topology { var version: UInt64? = 1 }
    var topology = Topology()
    var inventoryTopologyVersion: UInt64? = 1
    var resolvedDesktopDisplay: SCDisplay?
    var displays: [SCDisplay] = []
    var extendedDesktopID: UInt32?
    var ownedDesktopID: () -> CGDirectDisplayID? = { nil }
    var sillsAsVirtualDesktop = false
    var stageDisplayIDs: Set<UInt32> = []
    var displayInventory = DisplayInventory()
    var changes = 0
    var onDisplaysChanged: (() -> Void)?
    static func physicalDisplayIDs() -> [UInt32] { OS.physical }
    // PRODUCT_GETTER
}

struct OldDisplayInfo: Codable, Equatable {
    var id: UInt32
    var name: String
    var width: Int
    var height: Int
    var isMain: Bool
    var role: String?
}

@main struct Checks {
    static var checks = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
        checks += 1
        precondition(condition(), name)
    }

    static func main() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let old = OldDisplayInfo(id: 1, name: "원래 화면", width: 3840, height: 2160, isMain: true)
        let legacy = try decoder.decode(DisplayInfo.self, from: encoder.encode(old))
        expect(legacy.bounds == nil && legacy.stableIdentity == nil && legacy.role == nil, "old JSON optional defaults")
        let legacyJSON = try JSONSerialization.jsonObject(with: encoder.encode(legacy)) as! [String: Any]
        expect(Set(legacyJSON.keys).isDisjoint(with: ["bounds", "stableIdentity"]), "nil fields absent on wire")
        let negative = DisplayBounds(x: -1920, y: -1080, width: 1920, height: 1080)
        expect(negative.isValid, "negative monitor origin allowed")
        expect(DisplayBounds(x: 1, y: 1, width: 32768, height: 32768).isValid, "upper size boundary")
        expect(DisplayBounds(x: -1e100, y: 1e100, width: 1, height: 1).isValid, "no arbitrary origin limit")
        for value in [Double.nan, .infinity, -.infinity] {
            for bounds in [DisplayBounds(x: value, y: 0, width: 10, height: 10),
                           DisplayBounds(x: 0, y: value, width: 10, height: 10),
                           DisplayBounds(x: 0, y: 0, width: value, height: 10),
                           DisplayBounds(x: 0, y: 0, width: 10, height: value)] {
                expect(!bounds.isValid, "all components finite")
            }
        }
        for size in [0.0, -1, 32768.01, Double.greatestFiniteMagnitude] {
            expect(!DisplayBounds(x: 0, y: 0, width: size, height: 1).isValid, "invalid width")
            expect(!DisplayBounds(x: 0, y: 0, width: 1, height: size).isValid, "invalid height")
        }
        expect(Set([negative, negative]).count == 1, "bounds Hashable")
        let uuid1 = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let uuid2 = "11111111-2222-3333-4444-555555555555"
        OS.uuids = [1: uuid1, 2: uuid2]
        OS.rects = [1: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                    2: CGRect(x: -1080, y: -320, width: 1080, height: 1920)]
        NSScreen.screens = [.init(deviceDescription: ["NSScreenNumber": NSNumber(value: 1)], localizedName: "같은 이름"),
                            .init(deviceDescription: ["NSScreenNumber": NSNumber(value: 2)], localizedName: "같은 이름")]
        let catalog = Catalog()
        catalog.onDisplaysChanged = { catalog.changes += 1 }
        let displays = [SCDisplay(displayID: 2, width: 2160, height: 3840), SCDisplay(displayID: 1)]
        catalog.updateDisplays(displays)
        catalog.resolvedDesktopDisplay = SCDisplay(displayID: 1)
        expect(catalog.display(id: 2)?.displayID == 2, "Dock lookup follows the requesting scene, not the global desktop")
        expect(catalog.display(id: 303) == nil, "unknown display cannot borrow global desktop")
        catalog.topology.version = 2
        expect(catalog.display(id: 1) == nil, "stale topology cannot fall back to global desktop")
        catalog.topology.version = 1
        let infos = catalog.displayInventory.infos
        expect(infos.map(\.id) == [1, 2] && OS.boundsReads == [1, 2], "actual getter sorts and reads CG bounds per admitted display")
        expect(infos[0].width == 3840 && infos[0].bounds?.width == 1920, "HiDPI pixels separate from layout")
        expect(infos[1].height == 3840 && infos[1].bounds == DisplayBounds(x: -1080, y: -320, width: 1080, height: 1920), "portrait and negative placement use CG not SC frame")
        expect(infos[0].stableIdentity == "cgdisplay:" + uuid1.lowercased(), "OS UUID normalized")
        expect(infos[0].name == infos[1].name && infos[0].stableIdentity != infos[1].stableIdentity, "names do not infer identity")
        let wire = try encoder.encode(infos[1])
        let roundtrip = try decoder.decode(DisplayInfo.self, from: wire)
        let oldReader = try decoder.decode(OldDisplayInfo.self, from: wire)
        expect(roundtrip == infos[1], "new geometry roundtrip")
        expect(oldReader.id == 2, "old reader ignores new fields")
        let list = WindowList(macName: "격리", windows: [], active: .none, displays: infos, displayInventoryID: catalog.displayInventory.revision)
        let decodedList = try decoder.decode(WindowList.self, from: encoder.encode(list))
        expect(decodedList.displays == infos && decodedList.displayInventoryID == catalog.displayInventory.revision, "geometry coupled to same list inventory revision")
        let initial = catalog.displayInventory.revision
        catalog.updateDisplays(displays.reversed())
        expect(catalog.displayInventory.revision == initial && catalog.changes == 1, "candidate reorder invariant")
        for change in 0..<3 {
            let previous = DisplaySelection(displayID: 1, inventoryID: catalog.displayInventory.revision!)
            expect(catalog.displayInventory.select(previous), "current CAS accepted")
            if change == 0 { OS.rects[1]!.origin.x = 20 }
            if change == 1 { OS.rects[1]!.size.width = 1700 }
            if change == 2 { OS.uuids[1] = "99999999-2222-3333-4444-555555555555" }
            catalog.updateDisplays(displays)
            expect(catalog.displayInventory.revision != previous.inventoryID, "origin size identity rotate revision")
            expect(!catalog.displayInventory.select(previous) && catalog.displayInventory.current == nil, "stale CAS rejected and explicit reselection required")
        }
        var inventory = DisplayInventory()
        inventory.update(infos, signatures: ["constant", "constant"])
        for field in 0..<3 {
            var next = inventory.infos
            if field == 0 { next[0].bounds!.x += 1 }
            if field == 1 { next[0].bounds!.height += 1 }
            if field == 2 { next[0].stableIdentity = "changed" }
            let oldRevision = inventory.revision
            expect(inventory.update(next, signatures: ["constant", "constant"]) && oldRevision != inventory.revision, "Equatable infos alone rotates geometry identity")
        }
        let oldSelection = DisplaySelection(displayID: 2, inventoryID: catalog.displayInventory.revision!)
        let stable = catalog.displayInventory.infos[1].stableIdentity
        catalog.updateDisplays([SCDisplay(displayID: 1)])
        expect(!catalog.displayInventory.contains(oldSelection), "disconnect retires selection")
        OS.uuids[9] = uuid2
        OS.rects[9] = OS.rects[2]
        OS.physical = [1, 9]
        catalog.updateDisplays([SCDisplay(displayID: 1), SCDisplay(displayID: 9)])
        expect(catalog.displayInventory.infos[1].stableIdentity == stable && !catalog.displayInventory.select(oldSelection), "reconnect changed numeric ID retains identity not old CAS")
        OS.physical = [1, 2]
        OS.uuids = [1: uuid1, 2: uuid1]
        catalog.updateDisplays(displays)
        expect(catalog.displayInventory.infos.allSatisfy { $0.stableIdentity == nil }, "duplicate OS UUID cleared for all")
        OS.uuids = [:]
        catalog.updateDisplays(displays)
        expect(catalog.displayInventory.infos.allSatisfy { $0.stableIdentity == nil }, "unknown UUID nil")
        var empty = legacy
        empty.stableIdentity = ""
        expect(DisplayInventory.uniqueStableIdentities([empty])[0].stableIdentity == nil, "empty identity nil")
        catalog.extendedDesktopID = 7
        OS.uuids[7] = uuid2
        OS.vendors[7] = VirtualStage.vendorID
        OS.rects[7] = CGRect(x: 1920, y: 0, width: 1280, height: 720)
        catalog.updateDisplays([SCDisplay(displayID: 7), SCDisplay(displayID: 8), SCDisplay(displayID: 1)])
        expect(catalog.displayInventory.infos.map(\.id) == [1, 7], "unowned nonphysical display excluded")
        let virtual = catalog.displayInventory.infos[1]
        expect(virtual.stableIdentity == nil && virtual.role == "ipadExtendedDesktop" && virtual.bounds?.x == 1920, "owned virtual role geometry preserved without stable identity")
        let desktop = SCDisplay(displayID: 9, width: 2880, height: 1800)
        let candidates = [SCDisplay(displayID: 1), SCDisplay(displayID: 7), SCDisplay(displayID: 8), desktop]
        for id: UInt32 in [0, 7, 8, 9] {
            OS.vendors[id] = DesktopDisplays.sillVendor
            OS.products[id] = DesktopDisplays.desktopProduct
        }
        OS.uuids[9] = uuid2
        OS.rects[9] = CGRect(x: -1440, y: 30, width: 1440, height: 900)
        catalog.updateDisplays(candidates)
        expect(catalog.displayInventory.infos.map(\.id) == [1, 7], "matching vendor and product alone never confer ownership")
        catalog.ownedDesktopID = { 9 }
        catalog.updateDisplays(candidates)
        expect(catalog.displayInventory.infos.map(\.id) == [1, 7, 9], "only the owned Sill desktop joins the inventory")
        let headless = catalog.displayInventory.infos[2]
        expect(headless.role == "sillHeadless" && headless.stableIdentity == nil && catalog.displayInventory.identity(of: 9) != nil,
               "headless has a capture identity but no persistent hardware identity")
        expect(headless.bounds == DisplayBounds(x: -1440, y: 30, width: 1440, height: 900) &&
               catalog.display(id: 9)?.width == 2880 && catalog.display(id: 8) == nil, "CG layout and exact SC lookup")
        let selection = DisplaySelection(displayID: 9, inventoryID: catalog.displayInventory.revision!)
        catalog.sillsAsVirtualDesktop = true
        catalog.updateDisplays(candidates)
        expect(!catalog.displayInventory.contains(selection), "role change alone expires the old selection")
        catalog.updateDisplays([desktop])
        expect(catalog.displayInventory.infos.first?.role == "sillVirtualDesktop" &&
               catalog.displayInventory.infos.first?.stableIdentity == nil, "owned virtual desktop without a physical screen")
        catalog.ownedDesktopID = { nil }
        catalog.updateDisplays([desktop])
        expect(catalog.displayInventory.infos.isEmpty && catalog.display(id: 9) == nil, "retired desktop disappears even if still listed by SC")
        catalog.ownedDesktopID = { 9 }
        OS.inactive = [9]
        catalog.updateDisplays([desktop])
        expect(catalog.displayInventory.infos.isEmpty && catalog.display(id: 9) == nil, "inactive owned desktop excluded")
        OS.inactive = []
        OS.products[9] = DesktopDisplays.stageProduct
        catalog.updateDisplays([desktop])
        expect(catalog.displayInventory.infos.isEmpty, "stage rejected even at the owned ID")
        OS.products[9] = DesktopDisplays.desktopProduct
        OS.vendors[9] = 12345
        catalog.updateDisplays([desktop])
        expect(catalog.displayInventory.infos.isEmpty, "other vendor rejected even at the owned ID")
        catalog.ownedDesktopID = { 0 }
        catalog.updateDisplays([SCDisplay(displayID: 0)])
        expect(catalog.displayInventory.infos.isEmpty, "zero desktop ID rejected")
        catalog.ownedDesktopID = { 7 }
        catalog.updateDisplays(candidates)
        expect(catalog.displayInventory.infos.map(\.id) == [1, 7] && catalog.displayInventory.infos[1] == virtual,
               "extension ownership wins when IDs overlap")
        for rect in [CGRect.zero, CGRect(x: 0, y: 0, width: 32769, height: 10),
                     CGRect(x: 0, y: 0, width: -1, height: 10),
                     CGRect(x: CGFloat.infinity, y: 0, width: 1, height: 1),
                     CGRect(x: 0, y: CGFloat.nan, width: 1, height: 1)] {
            OS.rects[1] = rect
            catalog.updateDisplays([SCDisplay(displayID: 1)])
            expect(catalog.displayInventory.infos[0].bounds == nil, "invalid OS bounds suppressed")
        }
        OS.inactive = [1]
        catalog.updateDisplays([SCDisplay(displayID: 1)])
        expect(catalog.displayInventory.infos.isEmpty, "inactive display remains excluded")
        print("display geometry checks passed=\(checks); real monitor API calls=0; installed=false; uiAccepted=false")
    }
}
