import Foundation
import ARKit

/// Each floor's ARKit map of the space, saved when a scan finishes, so a re-scan or AR marking on
/// another day lines up with the floor's coordinates instead of starting a new frame.
///
/// Stored as <site>/maps/<floorId>.arworldmap plus a small JSON record. Only the latest map per
/// floor is kept (typically 2 to 30 MB). It goes into site backups with the rest of the site
/// folder and counts as raw scan data in the storage manager.
///
/// A map is only used while the floor still has the coordinates it was saved with: the record
/// holds the floor's `scanFrameId`, which changes when a scan replaces the plan in a new frame
/// (and comes back with a version rollback, since versions store it).
///
/// Heat and battery: the map is written once per finished scan, on a background queue, and read
/// once when a re-scan or AR marking starts. Lining up is ARKit's normal tracking.
@MainActor
enum FloorMapStore {
    struct Record: Codable, Hashable {
        var savedAt: Date
        /// The floor's scanFrameId when the map was saved.
        var frameId: String
        /// ARKit's mapping status when saved: "mapped", "extending", "limited".
        var mapStatus: String
        var bytes: Int
    }

    static func folder(projectId: String, store: ProjectStore) -> URL {
        store.folder(for: projectId).appendingPathComponent("maps", isDirectory: true)
    }

    static func mapURL(projectId: String, floorId: String, store: ProjectStore) -> URL {
        folder(projectId: projectId, store: store).appendingPathComponent("\(floorId).arworldmap")
    }

    static func recordURL(projectId: String, floorId: String, store: ProjectStore) -> URL {
        folder(projectId: projectId, store: store).appendingPathComponent("\(floorId).json")
    }

    /// The saved map's record, if there is one and it still matches the floor's coordinates.
    static func usableRecord(for floor: Floor, projectId: String, store: ProjectStore) -> Record? {
        guard ScanSupport.isSupported, let frame = floor.scanFrameId,
              let data = try? Data(contentsOf: recordURL(projectId: projectId, floorId: floor.id, store: store)),
              let r = try? JSONDecoder().decode(Record.self, from: data), r.frameId == frame,
              FileManager.default.fileExists(atPath: mapURL(projectId: projectId, floorId: floor.id, store: store).path)
        else { return nil }
        return r
    }

    /// Reads the floor's map off the main thread. Nil when there is none or it no longer matches.
    static func load(for floor: Floor, projectId: String, store: ProjectStore) async -> ARWorldMap? {
        guard usableRecord(for: floor, projectId: projectId, store: store) != nil else { return nil }
        let url = mapURL(projectId: projectId, floorId: floor.id, store: store)
        return await Task.detached(priority: .userInitiated) { readMap(url) }.value
    }

    /// Saves the map for the floor (replacing any older one) on a background queue.
    static func save(_ map: ARWorldMap, mapStatus: String, frameId: String, projectId: String, floorId: String, store: ProjectStore) {
        let mapURL = mapURL(projectId: projectId, floorId: floorId, store: store)
        let recordURL = recordURL(projectId: projectId, floorId: floorId, store: store)
        Task.detached(priority: .utility) {
            writeMap(map, mapStatus: mapStatus, frameId: frameId, mapURL: mapURL, recordURL: recordURL)
        }
    }

    static func remove(projectId: String, floorId: String, store: ProjectStore) {
        try? FileManager.default.removeItem(at: areaFolder(projectId: projectId, floorId: floorId, store: store))
        try? FileManager.default.removeItem(at: mapURL(projectId: projectId, floorId: floorId, store: store))
        try? FileManager.default.removeItem(at: recordURL(projectId: projectId, floorId: floorId, store: store))
    }

    // MARK: Area maps (a floor scanned in several sessions)
    //
    // Each Add rooms session saves its own map for the area it covered, with the move from its
    // AR coordinates onto the floor's plan. The next session lines up with the map of the area it
    // starts in, instead of one map of the whole floor: smaller maps load faster and relocalise
    // more reliably. Stored as <site>/maps/<floorId>_areas/<name>.arworldmap + <name>.json.
    // At most `maxAreaMaps` are kept per floor (oldest dropped), typically 2 to 20 MB each.

    struct AreaRecord: Codable, Hashable {
        var name: String
        var savedAt: Date
        var frameId: String
        var mapStatus: String
        var bytes: Int
        /// Move from the map's AR coordinates onto the floor's plan (identity: the floor's own frame).
        var transform: PlanTransform
        var areaMin: Vec2
        var areaMax: Vec2
        var session: Int

        func covers(_ p: Vec2, margin: Double = 3) -> Bool {
            p.x >= areaMin.x - margin && p.x <= areaMax.x + margin && p.y >= areaMin.y - margin && p.y <= areaMax.y + margin
        }
        var centre: Vec2 { (areaMin + areaMax) * 0.5 }
    }

    static let maxAreaMaps = 12

    static func areaFolder(projectId: String, floorId: String, store: ProjectStore) -> URL {
        folder(projectId: projectId, store: store).appendingPathComponent("\(floorId)_areas", isDirectory: true)
    }

    /// Area maps that still match the floor's coordinates, newest first.
    static func areaRecords(for floor: Floor, projectId: String, store: ProjectStore) -> [AreaRecord] {
        guard ScanSupport.isSupported, let frame = floor.scanFrameId else { return [] }
        let dir = areaFolder(projectId: projectId, floorId: floor.id, store: store)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AreaRecord.self, from: $0) } }
            .filter { $0.frameId == frame && FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.name + ".arworldmap").path) }
            .sorted { $0.savedAt > $1.savedAt }
    }

    /// What an Add rooms session lines up with: the newest area map covering the start point,
    /// else the floor's own map, else the area map nearest the start point.
    struct LineUpMap {
        var map: ARWorldMap
        /// Nil: the floor's own map (no move needed).
        var area: AreaRecord?
    }

    static func loadForAddRooms(floor: Floor, near: Vec2?, projectId: String, store: ProjectStore) async -> LineUpMap? {
        let areas = areaRecords(for: floor, projectId: projectId, store: store)
        let dir = areaFolder(projectId: projectId, floorId: floor.id, store: store)
        var pick: AreaRecord?
        if let near { pick = areas.first { $0.covers(near) } }
        if pick == nil, usableRecord(for: floor, projectId: projectId, store: store) == nil {
            pick = near.flatMap { p in areas.min { $0.centre.distance(to: p) < $1.centre.distance(to: p) } } ?? areas.first
        }
        if let pick {
            let url = dir.appendingPathComponent(pick.name + ".arworldmap")
            if let map = await Task.detached(priority: .userInitiated, operation: { readMap(url) }).value { return LineUpMap(map: map, area: pick) }
        }
        if let map = await load(for: floor, projectId: projectId, store: store) { return LineUpMap(map: map, area: nil) }
        return nil
    }

    /// Saves a session's map for its area (replacing the area map it lined up with, if any) on a
    /// background queue, and drops the oldest beyond `maxAreaMaps`.
    static func saveArea(_ map: ARWorldMap, mapStatus: String, frameId: String, transform: PlanTransform, areaMin: Vec2, areaMax: Vec2,
                         session: Int, replacing: String?, projectId: String, floorId: String, store: ProjectStore) -> String {
        let dir = areaFolder(projectId: projectId, floorId: floorId, store: store)
        let name = replacing ?? "area_s\(session)_\(Int(Date().timeIntervalSince1970))"
        let keep = maxAreaMaps
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                try data.write(to: dir.appendingPathComponent(name + ".arworldmap"), options: .atomic)
                let r = AreaRecord(name: name, savedAt: Date(), frameId: frameId, mapStatus: mapStatus, bytes: data.count,
                                   transform: transform, areaMin: areaMin, areaMax: areaMax, session: session)
                try JSONEncoder().encode(r).write(to: dir.appendingPathComponent(name + ".json"), options: .atomic)
                // Keep the newest few.
                let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                let records = files.filter { $0.pathExtension == "json" }
                    .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(AreaRecord.self, from: $0) } }
                    .sorted { $0.savedAt > $1.savedAt }
                for old in records.dropFirst(keep) {
                    try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.name + ".arworldmap"))
                    try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.name + ".json"))
                }
            } catch {
                // The rooms are saved either way; the next session falls back to the floor's map or its walls.
            }
        }
        return name
    }

    nonisolated static func readMap(_ url: URL) -> ARWorldMap? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: d)
    }

    @discardableResult
    nonisolated static func writeMap(_ map: ARWorldMap, mapStatus: String, frameId: String, mapURL: URL, recordURL: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: mapURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
            try data.write(to: mapURL, options: .atomic)
            let record = Record(savedAt: Date(), frameId: frameId, mapStatus: mapStatus, bytes: data.count)
            // The record goes last, so a map that didn't finish writing is never offered.
            try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

extension ARSession {
    /// ARKit's current map of the space, or nil when there isn't enough of one yet.
    /// Not named currentWorldMap(): newer SDKs have their own async method by that name.
    @MainActor
    func floorWorldMap() async -> (map: ARWorldMap?, status: String) {
        let status = currentFrame.map { FloorScanSession.mapStatus($0.worldMappingStatus) } ?? "not_available"
        guard status != "not_available" else { return (nil, status) }
        let map: ARWorldMap? = await withCheckedContinuation { c in
            getCurrentWorldMap { map, _ in c.resume(returning: map) }
        }
        return (map, status)
    }
}
