import Foundation

/// Space used on the phone, per site and per kind, for Home and the storage manager.
@MainActor
enum StorageUsage {
    enum Kind: String, CaseIterable, Identifiable {
        case photos, meshes, rawScans, blueprints, versions, siteData, backups
        var id: String { rawValue }
        var label: String {
            switch self {
            case .photos: return "Photos"
            case .meshes: return "LiDAR meshes"
            case .rawScans: return "Raw RoomPlan files"
            case .blueprints: return "Blueprints"
            case .versions: return "Version history"
            case .siteData: return "Plans and settings"
            case .backups: return "Backups"
            }
        }
        var symbol: String {
            switch self {
            case .photos: return "photo.on.rectangle"
            case .meshes: return "cube.transparent"
            case .rawScans: return "doc.text"
            case .blueprints: return "map"
            case .versions: return "clock.arrow.circlepath"
            case .siteData: return "building.2"
            case .backups: return "externaldrive"
            }
        }
    }

    struct SiteUsage: Identifiable {
        var id: String { projectId }
        var projectId: String
        var name: String
        var byKind: [Kind: Int]
        var total: Int { byKind.values.reduce(0, +) }
    }

    static func kind(forAsset name: String) -> Kind {
        let ext = (name as NSString).pathExtension.lowercased()
        if name.hasPrefix("blueprint_") { return .blueprints }
        switch ext {
        case "jpg", "jpeg", "heic", "png": return .photos
        case "obj", "mtl": return .meshes
        case "usdz", "json": return .rawScans
        default: return .siteData
        }
    }

    static func usage(store: ProjectStore) -> [SiteUsage] {
        let backups = BackupService.backups()
        return store.projects.map { p in
            var by: [Kind: Int] = [:]
            let folder = store.folder(for: p.id)
            for (rel, size) in files(in: folder) {
                let k: Kind
                if rel.hasPrefix("assets/") { k = kind(forAsset: String(rel.dropFirst("assets/".count))) }
                else if rel.hasPrefix("versions/") { k = .versions }
                else { k = .siteData }
                by[k, default: 0] += size
            }
            by[.backups] = backups.filter { $0.siteId == p.id }.reduce(0) { $0 + $1.bytes }
            return SiteUsage(projectId: p.id, name: p.name, byKind: by)
        }.sorted { $0.total > $1.total }
    }

    static func totalBytes(store: ProjectStore) -> Int {
        usage(store: store).reduce(0) { $0 + $1.total } + BackupService.backups().filter { $0.siteId == nil }.reduce(0) { $0 + $1.bytes }
    }

    /// Total size of the files under these folders. Safe to call off the main thread.
    nonisolated static func bytes(in folders: [URL]) -> Int {
        var total = 0
        for folder in folders {
            guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { continue }
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true else { continue }
                total += v.fileSize ?? 0
            }
        }
        return total
    }

    /// Free space on the phone, if the system reports it.
    static var freeBytes: Int? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let v = try? docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage.map { Int($0) }
    }

    private static func files(in folder: URL) -> [(String, Int)] {
        let base = folder.standardizedFileURL.path
        var out: [(String, Int)] = []
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return [] }
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true else { continue }
            var rel = url.standardizedFileURL.path
            if rel.hasPrefix(base) { rel.removeFirst(base.count) }
            while rel.hasPrefix("/") { rel.removeFirst() }
            out.append((rel, v.fileSize ?? 0))
        }
        return out
    }

    // MARK: Clean-up

    /// Deletes the raw RoomPlan files of a site. The plan itself is unaffected; only a re-import of the raw scan is lost.
    static func removeRawScans(projectId: String, store: ProjectStore) -> Int {
        guard let p = store.project(projectId) else { return 0 }
        var freed = 0
        let assets = store.assetsFolder(for: projectId)
        for f in p.floors.flatMap({ $0.scanFiles }) where kind(forAsset: f) == .rawScans {
            let url = assets.appendingPathComponent(f)
            freed += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: url)
        }
        store.update(projectId) { p in for i in p.floors.indices { p.floors[i].scanFiles.removeAll { StorageUsage.kind(forAsset: $0) == .rawScans } } }
        return freed
    }

    /// Deletes the saved LiDAR meshes (OBJ). Measurements taken from them are kept.
    static func removeMeshes(projectId: String, store: ProjectStore) -> Int {
        guard store.project(projectId) != nil else { return 0 }
        var freed = 0
        let assets = store.assetsFolder(for: projectId)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
        for n in names where kind(forAsset: n) == .meshes {
            let url = assets.appendingPathComponent(n)
            freed += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: url)
        }
        store.update(projectId) { p in
            for i in p.floors.indices {
                p.floors[i].evidence?.removeAll { $0.kind == .mesh }
                p.floors[i].scanFiles.removeAll { StorageUsage.kind(forAsset: $0) == .meshes }
            }
        }
        return freed
    }

    static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
