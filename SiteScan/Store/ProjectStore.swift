import Foundation
import SwiftUI

/// Keeps projects on disk under Documents/Projects/<id>/project.json, with an
/// assets folder per project for photos and raw RoomPlan files.
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [SiteProject] = []
    @Published var lastError: String?
    /// Version snapshots kept in memory by the preview store (which never writes to disk).
    var previewSnapshots: [String: Floor] = [:]

    private let root: URL
    private let persists: Bool

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Projects", isDirectory: true)
        persists = true
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    /// In-memory store for SwiftUI previews: holds the demo site, never touches disk.
    init(preview projects: [SiteProject]) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PreviewProjects", isDirectory: true)
        persists = false
        self.projects = projects.map { p in var p = p; SiteHierarchy.migrate(&p); return p }
    }

    static var preview: ProjectStore { ProjectStore(preview: [DemoSite.project()]) }

    // MARK: Paths

    func folder(for projectId: String) -> URL {
        root.appendingPathComponent(projectId, isDirectory: true)
    }

    func assetsFolder(for projectId: String) -> URL {
        let url = folder(for: projectId).appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func assetURL(projectId: String, file: String) -> URL {
        assetsFolder(for: projectId).appendingPathComponent(file)
    }

    // MARK: CRUD

    func project(_ id: String) -> SiteProject? { projects.first { $0.id == id } }

    @discardableResult
    func create(name: String, buildingName: String = SiteHierarchy.defaultBuildingName) -> SiteProject {
        var p = SiteProject.new(name: name.isEmpty ? "New site" : name)
        let b = Building.new(name: buildingName.isEmpty ? SiteHierarchy.defaultBuildingName : buildingName)
        p.buildings = [b]
        var ground = Floor(id: UUID().uuidString, name: "Ground floor", level: 0, elevationM: 0, ceilingHeightM: nil)
        ground.buildingId = b.id
        p.floors = [ground]
        p.schema = SiteHierarchy.currentSchema
        save(p)
        return p
    }

    /// Name recorded in the audit trail. Set in Site details ("Surveyor").
    var userName: String {
        let n = UserDefaults.standard.string(forKey: "surveyorName") ?? ""
        return n.isEmpty ? "Surveyor" : n
    }

    func save(_ project: SiteProject) {
        var p = project
        p.updatedAt = Date()
        if let old = self.project(p.id) {
            AuditLog.append(AuditLog.diff(old: old, new: p, user: userName, at: p.updatedAt), to: &p)
        } else if (p.audit ?? []).isEmpty {
            AuditLog.append([AuditEntry(id: UUID().uuidString, at: p.updatedAt, user: userName, floorId: nil,
                                        objectType: "site", objectId: p.id, action: "created", detail: p.name)], to: &p)
        }
        SiteHierarchy.migrate(&p)   // new floors land in the first building until moved
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.append(p) }
        projects.sort { $0.updatedAt > $1.updatedAt }
        write(p)
    }

    /// Writes project.json without touching the audit log or the in-memory list.
    func write(_ p: SiteProject) {
        guard persists else { return }
        do {
            let dir = folder(for: p.id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            try enc.encode(p).write(to: dir.appendingPathComponent("project.json"), options: .atomic)
        } catch {
            lastError = "Could not save project: \(error.localizedDescription)"
        }
    }

    /// Convenience: mutate one project in place and save.
    func update(_ id: String, _ change: (inout SiteProject) -> Void) {
        guard var p = project(id) else { return }
        change(&p)
        save(p)
    }

    func updateFloor(projectId: String, floorId: String, _ change: (inout Floor) -> Void) {
        update(projectId) { p in
            guard let i = p.floors.firstIndex(where: { $0.id == floorId }) else { return }
            change(&p.floors[i])
        }
    }

    func delete(_ id: String) {
        projects.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: folder(for: id))
        RecentFloors.shared.forget(projectId: id)
    }

    /// Puts a project that came from outside (a restored backup) into the list as it is.
    func adopt(_ p: SiteProject) {
        var p = p
        SiteHierarchy.migrate(&p)
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.append(p) }
        projects.sort { $0.updatedAt > $1.updatedAt }
        write(p)
    }

    /// Replaces a project in the list without saving or auditing it.
    func replaceInMemory(_ p: SiteProject) {
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
    }

    var rootFolder: URL { root }
    var isPersistent: Bool { persists }

    private func load() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")) else { return nil }
            guard var p = try? dec.decode(SiteProject.self, from: data) else { return nil }
            p.materials.mergeMissingDefaults()   // older projects get the full catalog
            // v0.1 projects become Site > Building > Floor on first launch of this build.
            if SiteHierarchy.migrate(&p) { write(p) }
            return p
        }.sorted { $0.updatedAt > $1.updatedAt }
        // Floors that already had a plan get a v1 baseline so later edits show up as drafts.
        for p in projects { createBaselineVersions(projectId: p.id) }
    }
}
