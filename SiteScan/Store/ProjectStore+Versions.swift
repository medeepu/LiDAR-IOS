import Foundation

// Floor versions on disk: Projects/<siteId>/versions/<floorId>/v<n>.json.
// See Core/Versioning.swift for the model.

extension ProjectStore {
    func versionsFolder(projectId: String, floorId: String) -> URL {
        folder(for: projectId).appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(floorId, isDirectory: true)
    }

    func snapshotURL(projectId: String, floorId: String, number: Int) -> URL {
        versionsFolder(projectId: projectId, floorId: floorId).appendingPathComponent("v\(number).json")
    }

    /// The floor as it was saved in version `number`.
    func snapshot(projectId: String, floorId: String, number: Int) -> Floor? {
        let key = snapshotKey(projectId, floorId, number)
        if !isPersistent { return previewSnapshots[key] }
        if let c = snapshotCache[key] { return c }
        guard let data = try? Data(contentsOf: snapshotURL(projectId: projectId, floorId: floorId, number: number)),
              let f = try? FloorVersioning.decode(data) else { return nil }
        if snapshotCache.count > 24 { snapshotCache.removeAll() }
        snapshotCache[key] = f
        return f
    }

    private func writeSnapshot(_ floor: Floor, projectId: String, number: Int) throws {
        if !isPersistent { previewSnapshots[snapshotKey(projectId, floor.id, number)] = FloorVersioning.snapshot(of: floor); return }
        let dir = versionsFolder(projectId: projectId, floorId: floor.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FloorVersioning.encode(floor).write(to: dir.appendingPathComponent("v\(number).json"), options: .atomic)
    }

    /// Saves the floor's current plan as its next version. Returns nil if writing failed.
    @discardableResult
    func saveVersion(projectId: String, floorId: String, kind: VersionKind, label: String? = nil, notes: String? = nil,
                     restoredFrom: Int? = nil, importedFrom: String? = nil) -> ScanVersion? {
        guard let floor = project(projectId)?.floors.first(where: { $0.id == floorId }) else { return nil }
        let previous = FloorVersioning.latest(floor).flatMap { snapshot(projectId: projectId, floorId: floorId, number: $0.number) }
        let v = FloorVersioning.makeVersion(of: floor, previous: previous, kind: kind, label: label, notes: notes,
                                            author: userName, restoredFrom: restoredFrom, importedFrom: importedFrom)
        do {
            try writeSnapshot(floor, projectId: projectId, number: v.number)
        } catch {
            lastError = "Could not save version: \(error.localizedDescription)"
            return nil
        }
        updateFloor(projectId: projectId, floorId: floorId) { f in f.versions = (f.versions ?? []) + [v] }
        let keep = AppSettingsStore.shared.settings.keepMediaVersions
        if keep > 0 { StorageUsage.pruneOldVersionMedia(projectId: projectId, store: self, keep: keep) }
        if AppSettingsStore.shared.settings.autoBackup == .afterEachVersion {
            BackupService.scheduleAutoBackup(projectId: projectId, store: self)
        }
        return v
    }

    /// Rewrites the newest version with the floor as it is now. Used only for the version a scan
    /// saved a moment ago, once its review (devices, what to keep) is done, so the review's
    /// changes land in that version instead of showing up as unsaved changes.
    func amendLatestVersion(projectId: String, floorId: String, number: Int) {
        guard let floor = project(projectId)?.floors.first(where: { $0.id == floorId }),
              var list = floor.versions, let i = list.firstIndex(where: { $0.number == number }),
              FloorVersioning.latest(floor)?.number == number, hasDraft(floor) else { return }
        do {
            try writeSnapshot(floor, projectId: projectId, number: number)
        } catch {
            lastError = "Could not update version: \(error.localizedDescription)"
            return
        }
        snapshotCache[snapshotKey(projectId, floorId, number)] = nil
        list[i].fingerprint = FloorVersioning.fingerprint(floor)
        list[i].counts = FloorVersioning.counts(floor)
        updateFloor(projectId: projectId, floorId: floorId) { f in f.versions = list }
    }

    /// Restores version `number` as the floor's newest version. Unsaved changes are saved first
    /// as their own version, so nothing is lost.
    @discardableResult
    func rollback(projectId: String, floorId: String, to number: Int) -> ScanVersion? {
        guard let current = project(projectId)?.floors.first(where: { $0.id == floorId }),
              let snap = snapshot(projectId: projectId, floorId: floorId, number: number) else {
            lastError = "Version v\(number) could not be read."
            return nil
        }
        if hasDraft(current) {
            saveVersion(projectId: projectId, floorId: floorId, kind: .edit, label: "Before rollback to v\(number)")
        }
        guard let fresh = project(projectId)?.floors.first(where: { $0.id == floorId }) else { return nil }
        let restored = FloorVersioning.restore(snap, onto: fresh)
        updateFloor(projectId: projectId, floorId: floorId) { f in f = restored }
        return saveVersion(projectId: projectId, floorId: floorId, kind: .rollback, label: "Restored v\(number)", restoredFrom: number)
    }

    /// Renames a version or edits its notes. The snapshot itself never changes.
    func editVersion(projectId: String, floorId: String, number: Int, label: String, notes: String?) {
        updateFloor(projectId: projectId, floorId: floorId) { f in
            guard var list = f.versions, let i = list.firstIndex(where: { $0.number == number }) else { return }
            list[i].label = label.isEmpty ? list[i].kind.label : label
            list[i].notes = (notes?.isEmpty ?? true) ? nil : notes
            f.versions = list
        }
    }

    /// Puts the plan of the latest version back, dropping unsaved changes.
    func discardDraft(projectId: String, floorId: String) {
        guard let current = project(projectId)?.floors.first(where: { $0.id == floorId }),
              let latest = FloorVersioning.latest(current),
              let snap = snapshot(projectId: projectId, floorId: floorId, number: latest.number) else { return }
        let restored = FloorVersioning.restore(snap, onto: current)
        updateFloor(projectId: projectId, floorId: floorId) { f in f = restored }
    }

    /// v1 "Baseline" for every floor that has a plan but no history (projects from before versioning).
    func createBaselineVersions(projectId: String) {
        guard let p = project(projectId) else { return }
        for f in p.floors where (f.versions ?? []).isEmpty && (f.hasGeometry || !f.accessPoints.isEmpty) {
            let v = FloorVersioning.makeVersion(of: f, previous: nil, kind: .baseline, label: "Baseline",
                                                notes: "Saved automatically when version history was added.",
                                                author: userName, at: f.scannedAt ?? p.updatedAt)
            guard (try? writeSnapshot(f, projectId: projectId, number: v.number)) != nil else { continue }
            guard var pp = project(projectId), let i = pp.floors.firstIndex(where: { $0.id == f.id }) else { continue }
            pp.floors[i].versions = [v]
            // Not an edit by the surveyor: write directly so it doesn't show in the audit log.
            replaceInMemory(pp)
            write(pp)
        }
    }

    /// Returns the demo site's id, creating it only if this phone doesn't have one yet
    /// (it used to make a new copy on every tap).
    func openDemoSite() -> String {
        if let existing = projects.first(where: { $0.name == DemoSite.siteName }) {
            // A demo made before device detection existed gets the sample devices once.
            for f in existing.floors where f.devices == nil && (f.level == 0 || f.level == 1) {
                updateFloor(projectId: existing.id, floorId: f.id) { $0.devices = DemoSite.demoDevices(level: f.level) }
            }
            return existing.id
        }
        let p = DemoSite.project()
        save(p)
        createBaselineVersions(projectId: p.id)
        Haptics.success()
        return p.id
    }

    /// The demo site on this phone, if one has been added (Settings › App › Demo site).
    var demoSite: SiteProject? { projects.first { $0.name == DemoSite.siteName } }

    /// Removes the demo site and adds a fresh copy (undoes any changes made to it).
    @discardableResult
    func resetDemoSite() -> String {
        if let d = demoSite { delete(d.id) }
        return openDemoSite()
    }

    /// Deletes a floor with its version history and recents entry.
    func deleteFloor(projectId: String, floorId: String) {
        update(projectId) { p in p.floors.removeAll { $0.id == floorId } }
        try? FileManager.default.removeItem(at: versionsFolder(projectId: projectId, floorId: floorId))
        FloorMapStore.remove(projectId: projectId, floorId: floorId, store: self)
        snapshotCache = snapshotCache.filter { !$0.key.hasPrefix("\(projectId)/\(floorId)/") }
        fingerprintCache[floorId] = nil
        RecentFloors.shared.forget(projectId: projectId, floorId: floorId)
    }

    // MARK: Preview support (in-memory snapshots for SwiftUI previews)

    private func snapshotKey(_ p: String, _ f: String, _ n: Int) -> String { "\(p)/\(f)/\(n)" }
}
