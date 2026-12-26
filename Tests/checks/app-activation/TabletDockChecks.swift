import Foundation
import StreamProtocol

@main struct TabletDockChecks {
    static func main() {
        let epoch = VideoEpoch(generation: "scope", source: .desktop,
            geometry: .init(x: -640, y: 0, width: 640, height: 480), width: 640, height: 480)
        let selection = DisplaySelection(displayID: 1, inventoryID: UUID())
        let request = ActivateApplication(requestID: UUID(), bundleID: "test.app", generation: epoch.generation,
            videoEpoch: epoch.id, displayID: selection.displayID, displayInventoryID: selection.inventoryID,
            moveWindowToSelectedDisplay: true)
        let tile = TabletDock(request: request, point: CGPoint(x: -320, y: 450),
                              down: .pointer(.leftDown, x: 0.5, y: 0.9375))
        precondition(tile.tracks(CGPoint(x: -316, y: 448), epoch: epoch, selection: selection))
        precondition(!tile.tracks(CGPoint(x: -300, y: 450), epoch: epoch, selection: selection))
        precondition(!tile.tracks(tile.point, epoch: epoch, selection: .init(displayID: 2, inventoryID: selection.inventoryID)))
        precondition(!tile.tracks(tile.point, epoch: epoch, selection: .init(displayID: 1, inventoryID: UUID())))
        let next = VideoEpoch(generation: epoch.generation, source: .desktop, geometry: epoch.geometry, width: 640, height: 480)
        precondition(!tile.tracks(tile.point, epoch: next, selection: selection))
        print("PASS tablet Dock tap motion, display selection, inventory and capture epoch")
    }
}
