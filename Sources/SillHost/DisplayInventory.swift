import Foundation
import StreamProtocol

struct DisplayInventory {
    static func uniqueStableIdentities(_ infos: [DisplayInfo]) -> [DisplayInfo] {
        let counts = Dictionary(grouping: infos.compactMap(\.stableIdentity), by: { $0 }).mapValues(\.count)
        return infos.map { info in
            var info = info
            if let identity = info.stableIdentity, identity.isEmpty || counts[identity] != 1 { info.stableIdentity = nil }
            return info
        }
    }

    private(set) var infos: [DisplayInfo] = []
    private(set) var revision: UUID?
    private(set) var selectedID: UInt32?
    private(set) var requiresSelection = false
    private var signatures: [String] = []

    func visibleToPeer(virtualDesktop: Bool) -> Self {
        guard !virtualDesktop else { return self }
        let kept = infos.indices.filter { infos[$0].role != "sillVirtualDesktop" }
        guard kept.count != infos.count else { return self }
        var filtered = self
        filtered.infos = kept.map { infos[$0] }
        filtered.signatures = kept.map { signatures.indices.contains($0) ? signatures[$0] : "" }
        if let selectedID, !filtered.infos.contains(where: { $0.id == selectedID }) {
            filtered.selectedID = nil
            filtered.requiresSelection = true
        }
        return filtered
    }

    mutating func invalidate() {
        revision = nil
        selectedID = nil
        requiresSelection = true
    }

    @discardableResult
    mutating func update(_ infos: [DisplayInfo], signatures: [String]) -> Bool {
        guard revision == nil || self.infos != infos || self.signatures != signatures else { return false }
        if revision != nil { invalidate() }
        self.infos = infos
        self.signatures = signatures
        revision = UUID()
        return true
    }

    var current: DisplaySelection? {
        guard let revision, !requiresSelection,
              let id = selectedID ?? infos.first(where: \.isMain)?.id ?? infos.first?.id else { return nil }
        return DisplaySelection(displayID: id, inventoryID: revision)
    }

    func contains(_ selection: DisplaySelection) -> Bool {
        selection.inventoryID == revision && infos.contains { $0.id == selection.displayID }
    }

    @discardableResult
    mutating func select(_ selection: DisplaySelection) -> Bool {
        guard contains(selection) else { return false }
        selectedID = selection.displayID
        requiresSelection = false
        return true
    }

    func identity(of displayID: UInt32) -> String? {
        guard revision != nil, let index = infos.firstIndex(where: { $0.id == displayID }),
              signatures.indices.contains(index),
              let physical = signatures[index].split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first,
              !physical.isEmpty else { return nil }
        return "\(displayID)/\(physical)"
    }

    static func scope(_ selection: DisplaySelection?) -> String? {
        selection.map { "\($0.inventoryID.uuidString)/\($0.displayID)" }
    }
}
