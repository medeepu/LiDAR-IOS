import Foundation

/// The end of a scan: apply what to keep, turn confirmed APs into APs, save the version.
/// Used by the real scan, the simulated scan and the floor page.
@MainActor
enum ScanReview {
    /// Saves the scan as a version as soon as the floor is written, before any review. Before,
    /// the version was only saved when the review finished, so a scan whose review was never
    /// opened (app closed, a scan finished from saved rooms) left the history unchanged.
    /// Returns the version's number, to be amended by `complete` after the review.
    static func saveScanVersion(store: ProjectStore, projectId: String, floorId: String, label: String) -> ScanVersion? {
        guard AppSettingsStore.shared.settings.autoVersionOnScan else { return nil }
        return store.saveVersion(projectId: projectId, floorId: floorId, kind: .scan, label: label)
    }

    /// Returns a short summary for the scan screen.
    @discardableResult
    static func complete(store: ProjectStore, projectId: String, floorId: String, deletable: Set<String>,
                         retention: ScanRetention, versionLabel: String?, amending saved: Int? = nil) -> String {
        let text = apply(store: store, projectId: projectId, floorId: floorId, deletable: deletable, retention: retention)
        if let saved {
            // The scan's version already exists: fold the review's changes into it.
            store.amendLatestVersion(projectId: projectId, floorId: floorId, number: saved)
            return text
        }
        var versionText = ""
        if let versionLabel, AppSettingsStore.shared.settings.autoVersionOnScan,
           let v = store.saveVersion(projectId: projectId, floorId: floorId, kind: .scan, label: versionLabel) {
            versionText = " Saved as \(v.title)."
        }
        return text + versionText
    }

    /// Retention and AP promotion without saving a version.
    @discardableResult
    static func apply(store: ProjectStore, projectId: String, floorId: String, deletable: Set<String>,
                      retention: ScanRetention) -> String {
        guard let project = store.project(projectId) else { return "" }
        let settings = AppSettingsStore.shared.settings.effective(for: project)
        var result = RetentionPlanner.Result()
        var promoted = DevicePromotion.Result()
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            promoted = DevicePromotion.apply(to: &f, project: project, settings: settings)
            result = RetentionPlanner.apply(retention, to: &f, deletable: deletable)
        }
        for name in result.filesToDelete {
            try? FileManager.default.removeItem(at: store.assetURL(projectId: projectId, file: name))
        }
        var parts: [String] = []
        if promoted.addedAPs > 0 { parts.append("\(promoted.addedAPs) detected AP(s) added to the plan.") }
        if promoted.linkedAPs > 0 { parts.append("\(promoted.linkedAPs) detected AP(s) matched to APs already placed.") }
        if !retention.keepsEverything { parts.append("Kept what you chose: " + result.summary) }
        return parts.joined(separator: " ")
    }

    /// Bytes on disk per retention item for these files (for the Keep list).
    static func sizes(store: ProjectStore, projectId: String, floor: Floor, files: Set<String>) -> [RetentionItem: Int] {
        var out: [RetentionItem: Int] = [:]
        func size(_ name: String) -> Int {
            let url = store.assetURL(projectId: projectId, file: name)
            return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        for name in files {
            if let item = RetentionPlanner.item(forFile: name) { out[item, default: 0] += size(name); continue }
            let isDevice = (floor.devices ?? []).contains { $0.photoFile == name }
                || (floor.evidence ?? []).contains { $0.file == name && $0.objectType == "device" }
            if name.lowercased().hasSuffix(".jpg") || name.lowercased().hasSuffix(".jpeg") {
                out[isDevice ? .devicePhotos : .scanPhotos, default: 0] += size(name)
            }
        }
        return out
    }
}
