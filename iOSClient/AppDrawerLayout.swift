import Foundation

struct AppDrawerLayout: Codable, Equatable {
    struct Folder: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        var apps: [String]
    }

    var folders: [Folder] = []
    private var root: [String] = []

    var isCustomized: Bool { !folders.isEmpty || !root.isEmpty }

    func apps(in folderID: UUID?, available: [String]) -> [String] {
        let availableIDs = Set(available)
        if let folderID {
            return folders.first { $0.id == folderID }?.apps.filter { availableIDs.contains($0) } ?? []
        }
        let filed = Set(folders.flatMap(\.apps))
        return (root + available).filter { !filed.contains($0) && availableIDs.contains($0) }.uniqued()
    }

    @discardableResult
    mutating func createFolder(named name: String) -> UUID? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let id = UUID()
        folders.append(Folder(id: id, name: title, apps: []))
        return id
    }

    mutating func renameFolder(_ id: UUID, to name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = title
    }

    mutating func removeFolder(_ id: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        root.append(contentsOf: folders.remove(at: index).apps)
    }

    mutating func moveApp(_ app: String, to folderID: UUID?) {
        let destination = folders.firstIndex { $0.id == folderID }
        guard folderID == nil || destination != nil else { return }
        root.removeAll { $0 == app }
        for index in folders.indices { folders[index].apps.removeAll { $0 == app } }
        if let destination { folders[destination].apps.append(app) }
        else { root.append(app) }
    }

    mutating func reorderApps(_ visibleOrder: [String], in folderID: UUID?) {
        let visible = Set(visibleOrder)
        if let folderID, let index = folders.firstIndex(where: { $0.id == folderID }) {
            let unavailable = folders[index].apps.filter { !visible.contains($0) }
            folders[index].apps = visibleOrder + unavailable
        } else if folderID == nil {
            root = visibleOrder + root.filter { !visible.contains($0) }
        }
    }
}

private extension Array where Element == String {
    func uniqued() -> [String] {
        var seen: Set<String> = []
        return filter { seen.insert($0).inserted }
    }
}
