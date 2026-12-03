import Foundation
import RoomPlan

/// Rooms of a floor scan saved as they finish, so a scan cut short (app closed, crash, phone
/// call, battery) can be finished or continued later. Lives in <site>/inprogress/<floorId>/ as
/// one RoomPlan JSON per room, and is removed when the floor scan finishes or is discarded.
@MainActor
enum ScanCheckpoint {
    struct Info: Hashable {
        var rooms: Int
        var savedAt: Date
    }

    static func folder(projectId: String, floorId: String, store: ProjectStore) -> URL {
        store.folder(for: projectId).appendingPathComponent("inprogress", isDirectory: true)
            .appendingPathComponent(floorId, isDirectory: true)
    }

    /// Saves room number `index` (from 1).
    static func save(_ room: CapturedRoom, index: Int, in folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(room)
            try data.write(to: folder.appendingPathComponent(String(format: "room_%03d.json", index)), options: .atomic)
        } catch {
            // A failed checkpoint must never stop the scan itself.
        }
    }

    private static func files(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("room_") && $0.hasSuffix(".json") }.sorted().map { folder.appendingPathComponent($0) }
    }

    /// What an interrupted scan of this floor left behind, if anything.
    static func info(projectId: String, floorId: String, store: ProjectStore) -> Info? {
        let list = files(in: folder(projectId: projectId, floorId: floorId, store: store))
        guard !list.isEmpty else { return nil }
        let dates = list.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return Info(rooms: list.count, savedAt: dates.max() ?? Date())
    }

    /// The saved rooms, oldest first. Rooms that can't be read (another iOS version) are skipped.
    static func load(projectId: String, floorId: String, store: ProjectStore) -> [CapturedRoom] {
        files(in: folder(projectId: projectId, floorId: floorId, store: store)).compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(CapturedRoom.self, from: data)
        }
    }

    static func clear(projectId: String, floorId: String, store: ProjectStore) {
        try? FileManager.default.removeItem(at: folder(projectId: projectId, floorId: floorId, store: store))
    }
}
