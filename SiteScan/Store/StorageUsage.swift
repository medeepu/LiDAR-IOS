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
                else if rel.hasPrefix("maps/") { k = .rawScans }   // floors' saved maps of the space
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

    /// Photos and meshes that only versions older than the newest `keep` of their floor use.
    /// The current plan and the newest `keep` versions of every floor keep all their files.
    static func oldVersionMedia(projectId: String, store: ProjectStore, keep: Int) -> [String] {
        guard keep > 0, let p = store.project(projectId) else { return [] }
        let assets = store.assetsFolder(for: projectId)
        let names = Set(((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? [])
            .filter { let k = kind(forAsset: $0); return k == .photos || k == .meshes })
        guard !names.isEmpty else { return [] }
        var kept = Set<String>(), old = Set<String>()
        for f in p.floors {
            kept.formUnion(strings(in: f).intersection(names))
            let versions = (f.versions ?? []).sorted { $0.number > $1.number }
            for (i, v) in versions.enumerated() {
                guard let snap = store.snapshot(projectId: projectId, floorId: f.id, number: v.number) else { continue }
                let refs = strings(in: snap).intersection(names)
                if i < keep { kept.formUnion(refs) } else { old.formUnion(refs) }
            }
        }
        return old.subtracting(kept).sorted()
    }

    /// Deletes the files oldVersionMedia finds. The versions keep their plan data.
    @discardableResult
    static func pruneOldVersionMedia(projectId: String, store: ProjectStore, keep: Int) -> Int {
        let assets = store.assetsFolder(for: projectId)
        var freed = 0
        for n in oldVersionMedia(projectId: projectId, store: store, keep: keep) {
            let url = assets.appendingPathComponent(n)
            freed += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: url)
        }
        return freed
    }

    /// Every string value in a floor's JSON, which includes every asset file name it refers to.
    private static func strings(in floor: Floor) -> Set<String> {
        guard let data = try? JSONEncoder().encode(floor), let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var out = Set<String>()
        func walk(_ o: Any) {
            if let s = o as? String { out.insert(s); if s.contains("/") { out.insert((s as NSString).lastPathComponent) } }
            else if let a = o as? [Any] { a.forEach(walk) }
            else if let d = o as? [String: Any] { d.values.forEach(walk) }
        }
        walk(obj)
        return out
    }

    static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
