import Foundation
import ARKit
import RoomPlan

/// A paused scan read back from disk (built off the main thread, so not actor-bound).
struct PausedScanData {
    var record: ScanPauseRecord
    var map: ARWorldMap?
    var samples: [MeshSample]
    var photos: [(item: EvidenceItem, jpeg: Data?)]
}

/// Rooms of a floor scan saved as they finish, so a scan cut short (app closed, crash, phone
/// call, battery) can be finished or continued later. Lives in <site>/inprogress/<floorId>/ as
/// one RoomPlan JSON per room, and is removed when the floor scan finishes or is discarded.
/// A scan paused on purpose adds a pause record, ARKit's world map, the mesh and photos so far
/// (see ScanPauseRecord), so it can be continued another day in the same coordinates.
@MainActor
enum ScanCheckpoint {
    struct Info: Hashable {
        var rooms: Int
        var savedAt: Date
        /// Set when the scan was paused on purpose (not cut short).
        var pause: ScanPauseRecord?
    }

    typealias Loaded = PausedScanData

    nonisolated static let recordFile = "pause.json"
    nonisolated static let mapFile = "worldmap.arworldmap"
    nonisolated static let samplesFile = "mesh_samples.bin"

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
        let dir = folder(projectId: projectId, floorId: floorId, store: store)
        let pause = (try? Data(contentsOf: dir.appendingPathComponent(recordFile)))
            .flatMap { try? JSONDecoder().decode(ScanPauseRecord.self, from: $0) }
        return Info(rooms: list.count, savedAt: pause?.pausedAt ?? dates.max() ?? Date(), pause: pause)
    }

    /// Every floor with a paused or interrupted scan, newest first. One folder listing per site,
    /// so it is cheap enough for the Home screen.
    static func openScans(store: ProjectStore) -> [(project: SiteProject, floor: Floor, info: Info)] {
        var out: [(project: SiteProject, floor: Floor, info: Info)] = []
        for p in store.projects {
            let base = store.folder(for: p.id).appendingPathComponent("inprogress", isDirectory: true)
            guard let ids = try? FileManager.default.contentsOfDirectory(atPath: base.path), !ids.isEmpty else { continue }
            for f in p.floors where ids.contains(f.id) {
                if let i = info(projectId: p.id, floorId: f.id, store: store) { out.append((p, f, i)) }
            }
        }
        return out.sorted { $0.info.savedAt > $1.info.savedAt }
    }

    /// Writes a pause (off the main thread: the world map and mesh can be several MB).
    /// Returns false if the record couldn't be written; the rooms are already saved either way.
    nonisolated static func writePause(_ record: ScanPauseRecord, map: ARWorldMap?, samples: [MeshSample],
                                       photos: [(name: String, jpeg: Data)], in folder: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for p in photos { try p.jpeg.write(to: folder.appendingPathComponent(p.name), options: .atomic) }
            try MeshSampleCodec.encode(samples).write(to: folder.appendingPathComponent(samplesFile), options: .atomic)
            let mapURL = folder.appendingPathComponent(mapFile)
            if let map, let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) {
                try data.write(to: mapURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: mapURL)
            }
            // The record goes last, so a pause that didn't finish writing isn't offered as one.
            try JSONEncoder().encode(record).write(to: folder.appendingPathComponent(recordFile), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Reads a paused scan's map, mesh and photos (off the main thread).
    nonisolated static func loadPause(in folder: URL) -> Loaded? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(recordFile)),
              let record = try? JSONDecoder().decode(ScanPauseRecord.self, from: data) else { return nil }
        var map: ARWorldMap?
        if record.hasWorldMap, let d = try? Data(contentsOf: folder.appendingPathComponent(mapFile)) {
            map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: d)
        }
        let samples = (try? Data(contentsOf: folder.appendingPathComponent(samplesFile))).map(MeshSampleCodec.decode) ?? []
        let photos: [(item: EvidenceItem, jpeg: Data?)] = record.photos.map { item in
            var item = item
            let jpeg = item.file.flatMap { try? Data(contentsOf: folder.appendingPathComponent($0)) }
            if jpeg == nil { item.file = nil }
            return (item, jpeg)
        }
        return Loaded(record: record, map: map, samples: samples, photos: photos)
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
