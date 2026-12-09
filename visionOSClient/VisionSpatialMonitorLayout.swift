import Foundation
import StreamProtocol

/// Geometry belongs to one inventory. Never derives placement from names or IDs.
struct VisionSpatialMonitorLayout {
    enum Direction: String, CaseIterable { case left, right, above, below }
    struct Panel: Equatable {
        let target: VisionDisplaySelection.WindowTarget
        let bounds: DisplayBounds
        let normalizedRect: DisplayBounds
    }
    let inventoryID: UUID
    let panels: [Panel]

    init?(selection: VisionDisplaySelection, macID: String) {
        guard selection.independentWindowsAvailable, let catalog = selection.catalog,
              catalog.validInventory, let inventory = catalog.inventory,
              let displays = catalog.displays else { return nil }
        var entries: [(VisionDisplaySelection.WindowTarget, DisplayBounds)] = []
        for display in displays {
            guard let bounds = display.bounds, bounds.isValid,
                  let target = selection.windowTarget(macID: macID, displayID: display.id),
                  target.stableDisplayIdentity != nil else { return nil }
            // Floating point addition must preserve positive extent, even at extreme origins.
            guard bounds.x + bounds.width > bounds.x, bounds.y + bounds.height > bounds.y else { return nil }
            entries.append((target, bounds))
        }
        guard Set(entries.map { $0.0 }).count == entries.count else { return nil }
        for i in entries.indices {
            for j in entries.indices where j > i {
                let a = entries[i].1, b = entries[j].1
                if min(a.x + a.width, b.x + b.width) > max(a.x, b.x) &&
                   min(a.y + a.height, b.y + b.height) > max(a.y, b.y) { return nil }
            }
        }
        guard let minX = entries.map({ $0.1.x }).min(), let minY = entries.map({ $0.1.y }).min(),
              let maxX = entries.map({ $0.1.x + $0.1.width }).max(),
              let maxY = entries.map({ $0.1.y + $0.1.height }).max() else { return nil }
        let width = maxX - minX, height = maxY - minY
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        inventoryID = inventory
        panels = entries.map { target, b in
            Panel(target: target, bounds: b, normalizedRect: .init(x: (b.x - minX) / width,
                y: (b.y - minY) / height, width: b.width / width, height: b.height / height))
        }
    }

    func direction(of target: VisionDisplaySelection.WindowTarget,
                   relativeTo anchor: VisionDisplaySelection.WindowTarget) -> Direction? {
        guard target != anchor, let a = panels.first(where: { $0.target == anchor })?.bounds,
              let b = panels.first(where: { $0.target == target })?.bounds else { return nil }
        let horizontalOverlap = min(a.x + a.width, b.x + b.width) > max(a.x, b.x)
        let verticalOverlap = min(a.y + a.height, b.y + b.height) > max(a.y, b.y)
        if verticalOverlap {
            if b.x + b.width <= a.x { return .left }
            if b.x >= a.x + a.width { return .right }
        }
        if horizontalOverlap {
            if b.y + b.height <= a.y { return .above }
            if b.y >= a.y + a.height { return .below }
        }
        return nil // Diagonal/overlapping geometry has no unambiguous native relative position.
    }
}
