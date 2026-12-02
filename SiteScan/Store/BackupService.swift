import Foundation

/// Backs up a site to one .sitescan file and restores it. Backups are written to
/// Documents/Backups, which the Files app shows under On My iPhone › SiteScan › Backups,
/// so they can be copied to iCloud Drive, a USB drive or another phone.
@MainActor
enum BackupService {
    enum RestoreMode: String, CaseIterable, Identifiable {
        /// Same site already here: add the backup's floors and versions without overwriting anything.
        case merge
        /// Restore as a separate site.
        case newCopy
        var id: String { rawValue }
    }

    struct Preview: Identifiable {
        var id: String { url.path }
        var url: URL
        var manifest: BackupManifest
        var project: SiteProject
        /// True when a site with the same id is already on this phone.
        var existsLocally: Bool
        var bytes: Int
    }

    struct RestoreResult {
        var projectId: String
        var summary: String
    }

    enum BackupError: Error, LocalizedError {
        case notABackup, newerFormat(Int), missingProject
        var errorDescription: String? {
            switch self {
            case .notABackup: return "This file isn't a SiteScan backup."
            case .newerFormat(let v): return "This backup was made by a newer version of SiteScan (format \(v)). Update the app, then try again."
            case .missingProject: return "The backup has no site data in it."
            }
        }
    }

    // MARK: Folders

    static var backupsFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Which backup file belongs to which site (file names follow the site name, which can change).
    private struct Index: Codable { var files: [String: String] = [:] }   // file name -> site id
    private static var indexURL: URL { backupsFolder.appendingPathComponent(".index.json") }
    private static func loadIndex() -> Index {
        (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) } ?? Index()
    }
    private static func saveIndex(_ i: Index) {
        if let d = try? JSONEncoder().encode(i) { try? d.write(to: indexURL, options: .atomic) }
    }

    struct BackupFile: Identifiable, Hashable {
        var id: String { url.path }
        var url: URL
        var siteId: String?
        var date: Date
        var bytes: Int
    }

    /// The folder listing, kept until a backup is written or deleted, or the app comes back to the
    /// foreground (files may have been added in the Files app). Screens ask for it on every redraw.
    private static var listing: [BackupFile]?

    static func invalidateListing() { listing = nil }

    /// Backups in the Backups folder, newest first. `siteId` filters to one site.
    static func backups(siteId: String? = nil) -> [BackupFile] {
        let all = listing ?? scanFolder()
        listing = all
        return siteId == nil ? all : all.filter { $0.siteId == siteId }
    }

    private static func scanFolder() -> [BackupFile] {
        let index = loadIndex()
        let urls = (try? FileManager.default.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.filter { $0.pathExtension == BackupManifest.fileExtension }.map { u in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return BackupFile(url: u, siteId: index.files[u.lastPathComponent], date: v?.contentModificationDate ?? .distantPast, bytes: v?.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
    }

    static func lastBackup(siteId: String) -> Date? { backups(siteId: siteId).first?.date }

    // MARK: Backup

    /// Writes a backup of the site and returns its URL.
    @discardableResult
    static func makeBackup(projectId: String, store: ProjectStore) throws -> URL {
        guard let p = store.project(projectId) else { throw BackupError.missingProject }
        store.write(p)   // make sure project.json on disk is the latest
        let folder = store.folder(for: projectId)
        let fm = FileManager.default

        var files: [(String, URL)] = []
        let base = folder.standardizedFileURL.path
        if let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in e {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                var rel = url.standardizedFileURL.path
                if rel.hasPrefix(base) { rel.removeFirst(base.count) }
                while rel.hasPrefix("/") { rel.removeFirst() }
                files.append((rel, url))
            }
        }
        let manifest = BackupManifest(siteId: p.id, siteName: p.name, createdAt: Date(), createdBy: store.userName,
                                      appVersion: AppSettingsStore.shared.appVersion, floors: p.floors.count,
                                      versions: p.floors.reduce(0) { $0 + ($1.versions?.count ?? 0) }, files: files.count)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601

        var zip = ZipWriter()
        zip.add("manifest.json", try enc.encode(manifest))
        for (rel, url) in files.sorted(by: { $0.0 < $1.0 }) {
            zip.add(rel, try Data(contentsOf: url, options: .mappedIfSafe))
        }
        let name = BackupPaths.fileName(siteName: p.name, date: manifest.createdAt)
        let out = backupsFolder.appendingPathComponent(name)
        try zip.finish().write(to: out, options: .atomic)

        var index = loadIndex()
        index.files[name] = p.id
        saveIndex(index)
        listing = nil
        prune(siteId: p.id)
        return out
    }

    /// Keeps the newest N backups of a site (Settings › Storage and backup).
    static func prune(siteId: String) {
        let keep = max(1, AppSettingsStore.shared.settings.keepBackupsPerSite)
        var index = loadIndex()
        for old in backups(siteId: siteId).dropFirst(keep) {
            try? FileManager.default.removeItem(at: old.url)
            index.files[old.url.lastPathComponent] = nil
        }
        saveIndex(index)
        listing = nil
    }

    static func delete(_ file: BackupFile) {
        try? FileManager.default.removeItem(at: file.url)
        var index = loadIndex()
        index.files[file.url.lastPathComponent] = nil
        saveIndex(index)
        listing = nil
    }

    private static var pending: [String: Task<Void, Never>] = [:]

    /// Backs up a site a few seconds after the last change, so a burst of saves makes one file.
    static func scheduleAutoBackup(projectId: String, store: ProjectStore) {
        guard store.isPersistent else { return }
        pending[projectId]?.cancel()
        pending[projectId] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            _ = try? makeBackup(projectId: projectId, store: store)
            pending[projectId] = nil
        }
    }

    /// For "Once a day": backs up each site changed since its last backup, at most daily. Run at launch and on return to the app.
    static func runDailyBackups(store: ProjectStore) {
        listing = nil
        guard store.isPersistent, AppSettingsStore.shared.settings.autoBackup == .daily else { return }
        for p in store.projects {
            let last = lastBackup(siteId: p.id)
            if let last, Date().timeIntervalSince(last) < 24 * 3600 { continue }
            if let last, p.updatedAt <= last { continue }
            _ = try? makeBackup(projectId: p.id, store: store)
        }
    }

    // MARK: Restore

    static func inspect(_ url: URL, store: ProjectStore) throws -> Preview {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let zip = try BackupZipReader(data: data)
        let (manifest, project) = try readHeader(zip)
        return Preview(url: url, manifest: manifest, project: project,
                       existsLocally: store.project(project.id) != nil, bytes: data.count)
    }

    private static func readHeader(_ zip: BackupZipReader) throws -> (BackupManifest, SiteProject) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard zip.contains("manifest.json"),
              let manifest = try? dec.decode(BackupManifest.self, from: zip.read("manifest.json")),
              manifest.format == BackupManifest.formatName else { throw BackupError.notABackup }
        guard manifest.version <= BackupManifest.currentVersion else { throw BackupError.newerFormat(manifest.version) }
        guard zip.contains("project.json") else { throw BackupError.missingProject }
        var project = try dec.decode(SiteProject.self, from: zip.read("project.json"))
        project.materials.mergeMissingDefaults()
        SiteHierarchy.migrate(&project)
        return (manifest, project)
    }

    static func restore(_ url: URL, mode: RestoreMode, store: ProjectStore) throws -> RestoreResult {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let zip = try BackupZipReader(data: try Data(contentsOf: url, options: .mappedIfSafe))
        let (manifest, incoming) = try readHeader(zip)

        if mode == .merge, store.project(incoming.id) != nil {
            return try merge(zip: zip, manifest: manifest, incoming: incoming, store: store)
        }

        // New site (or a separate copy of one that's already here).
        var p = incoming
        if store.project(p.id) != nil {
            p.id = UUID().uuidString
            p.name += " (restored)"
        }
        // Floor maps (FloorMapStore) come too: the restored plans keep their coordinates.
        try copyFiles(zip: zip, prefixes: ["assets/", "versions/", "maps/"], to: store.folder(for: p.id))
        p.updatedAt = Date()
        store.adopt(p)
        let versions = p.floors.reduce(0) { $0 + ($1.versions?.count ?? 0) }
        return RestoreResult(projectId: p.id,
                             summary: "Restored \(p.name): \(FloorVersioning.plural(p.floors.count, "floor")), \(FloorVersioning.plural(versions, "version")). Backup made \(DisplayDates.dateTime(manifest.createdAt)) by \(manifest.createdBy).")
    }

    /// Adds what the backup has and this phone doesn't. The local plan of every floor stays as it is.
    private static func merge(zip: BackupZipReader, manifest: BackupManifest, incoming: SiteProject, store: ProjectStore) throws -> RestoreResult {
        guard var local = store.project(incoming.id) else { throw BackupError.missingProject }
        let folder = store.folder(for: local.id)
        var addedFloors = 0, addedVersions = 0, addedBuildings = 0

        for inFloor in incoming.floors {
            if let li = local.floors.firstIndex(where: { $0.id == inFloor.id }) {
                let lf = local.floors[li]
                let steps = FloorVersioning.mergePlan(local: lf.versions ?? [], localCurrentFingerprint: FloorVersioning.fingerprint(lf),
                                                      incoming: inFloor.versions ?? [], incomingCurrentFingerprint: FloorVersioning.fingerprint(inFloor))
                var newVersions: [ScanVersion] = []
                for step in steps {
                    let snapData: Data
                    var meta: ScanVersion
                    if let n = step.incomingNumber, let v = inFloor.versions?.first(where: { $0.number == n }) {
                        snapData = try zip.read(BackupPaths.snapshotPath(floorId: inFloor.id, number: n))
                        meta = v
                        meta.importedFrom = "v\(n) by \(v.author), \(DisplayDates.dateTime(v.createdAt))"
                    } else {
                        snapData = try FloorVersioning.encode(inFloor)
                        meta = FloorVersioning.makeVersion(of: inFloor, previous: nil, kind: .imported, label: "Unsaved changes from backup",
                                                           author: manifest.createdBy, at: manifest.createdAt)
                        meta.importedFrom = "Unsaved changes on \(manifest.createdBy)'s phone"
                    }
                    meta.id = UUID().uuidString
                    meta.number = step.newNumber
                    meta.kind = .imported
                    meta.restoredFrom = nil
                    let dir = folder.appendingPathComponent("versions/\(inFloor.id)", isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try snapData.write(to: dir.appendingPathComponent("v\(step.newNumber).json"), options: .atomic)
                    newVersions.append(meta)
                }
                local.floors[li].versions = (lf.versions ?? []) + newVersions
                addedVersions += newVersions.count
            } else {
                var f = inFloor
                if let bid = f.buildingId, !(local.buildings ?? []).contains(where: { $0.id == bid }),
                   let b = incoming.buildings?.first(where: { $0.id == bid }) {
                    local.buildings = (local.buildings ?? []) + [b]
                    addedBuildings += 1
                } else if f.buildingId == nil {
                    f.buildingId = local.buildings?.first?.id
                }
                local.floors.append(f)
                try copyFiles(zip: zip, prefixes: ["versions/\(f.id)/"], to: folder)
                addedFloors += 1
                addedVersions += f.versions?.count ?? 0
            }
        }
        let copiedAssets = try copyFiles(zip: zip, prefixes: ["assets/"], to: folder, skipExisting: true)
        store.save(local)

        var parts: [String] = []
        if addedBuildings > 0 { parts.append(FloorVersioning.plural(addedBuildings, "building")) }
        if addedFloors > 0 { parts.append(FloorVersioning.plural(addedFloors, "floor")) }
        if addedVersions > 0 { parts.append(FloorVersioning.plural(addedVersions, "version")) }
        if copiedAssets > 0 { parts.append(FloorVersioning.plural(copiedAssets, "file")) }
        let what = parts.isEmpty ? "Nothing new: this phone already has everything in the backup." : "Added \(parts.joined(separator: ", ")). Your current plans were not changed; the backup's work is in each floor's history."
        return RestoreResult(projectId: local.id, summary: "\(local.name): \(what)")
    }

    /// Copies archive entries under the given prefixes into `folder`. Returns how many files were written.
    @discardableResult
    private static func copyFiles(zip: BackupZipReader, prefixes: [String], to folder: URL, skipExisting: Bool = false) throws -> Int {
        let fm = FileManager.default
        var n = 0
        for e in zip.entries where prefixes.contains(where: { e.path.hasPrefix($0) }) {
            guard BackupPaths.isSafe(e.path) else { continue }
            let dest = folder.appendingPathComponent(e.path)
            if skipExisting && fm.fileExists(atPath: dest.path) { continue }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try zip.read(e).write(to: dest, options: .atomic)
            n += 1
        }
        return n
    }
}
