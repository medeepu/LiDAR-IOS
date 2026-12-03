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
        try? FileManager.default.removeItem(at: mapURL(projectId: projectId, floorId: floorId, store: store))
        try? FileManager.default.removeItem(at: recordURL(projectId: projectId, floorId: floorId, store: store))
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
