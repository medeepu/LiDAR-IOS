import Foundation
import SwiftUI

/// The AP catalogue on this phone: the built-in starter set, plus models added, imported or
/// updated by file (saved in Documents/Catalog/ap-catalog.json). App-wide, like the settings.
final class APCatalogStore: ObservableObject {
    static let shared = APCatalogStore()

    /// Models changed or added on this phone. Merged over the starter set by id.
    @Published private(set) var local: [APModelSpec] = []
    @Published var lastError: String?

    private let fileURL: URL?

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        fileURL = docs?.appendingPathComponent("Catalog", isDirectory: true).appendingPathComponent("ap-catalog.json")
        if let url = fileURL, let data = try? Data(contentsOf: url), let models = try? APCatalog.decode(data) {
            local = models
        }
    }

    /// For previews and tests: an in-memory catalogue.
    init(models: [APModelSpec]) {
        fileURL = nil
        local = models
    }

    /// Every model: the starter set with local changes merged in.
    var models: [APModelSpec] { APCatalog.merge(local, into: APCatalog.starter).list }

    func model(_ id: String?) -> APModelSpec? {
        guard let id else { return nil }
        return local.first { $0.id == id } ?? APCatalog.starter.first { $0.id == id }
    }

    func isBuiltIn(_ id: String) -> Bool { APCatalog.starter.contains { $0.id == id } }
    func isChanged(_ id: String) -> Bool { local.contains { $0.id == id } && isBuiltIn(id) }

    /// Adds or replaces a model.
    func save(_ m: APModelSpec) {
        if let i = local.firstIndex(where: { $0.id == m.id }) { local[i] = m } else { local.append(m) }
        persist()
    }

    /// Removes a custom model, or puts a changed built-in one back to the starter values.
    func revert(_ id: String) {
        local.removeAll { $0.id == id }
        persist()
    }

    /// Attaches an imported pattern to a model for one band.
    func attach(_ pattern: AntennaPattern, band: WiFiBand, to id: String) {
        guard var m = model(id) else { return }
        var p = m.patterns ?? [:]
        var pat = pattern
        // A pattern file without a gain keeps the model's gain for that band.
        if pat.peakGainDbi == 0 { pat.peakGainDbi = m.peakGainDbi[band: band] } else { m.peakGainDbi[band: band] = pat.peakGainDbi }
        p[band.rawValue] = pat
        m.patterns = p
        if !m.bands.contains(band) { m.bands.append(band) }
        save(m)
    }

    func removePattern(band: WiFiBand, from id: String) {
        guard var m = model(id) else { return }
        m.patterns?[band.rawValue] = nil
        save(m)
    }

    /// Merges a catalogue file. Returns what changed.
    @discardableResult
    func importFile(_ data: Data, name: String) throws -> APCatalog.MergeResult {
        let incoming = try APCatalog.decode(data).map { m -> APModelSpec in
            var x = m
            if x.source == "starter" { x.source = "file: \(name)" }
            return x
        }
        // Merge against the full list so unchanged built-in models don't become local copies.
        let current = models
        let (_, result) = APCatalog.merge(incoming, into: current)
        for m in incoming where current.first(where: { $0.id == m.id }) != m { save(m) }
        return result
    }

    /// The whole catalogue (or just the local models) as a file to share.
    func exportFile(localOnly: Bool) throws -> URL {
        let data = try APCatalog.encode(localOnly ? local : models)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(localOnly ? "SiteScan_custom_APs.json" : "SiteScan_AP_catalogue.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func persist() {
        objectWillChange.send()
        guard let url = fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try APCatalog.encode(local).write(to: url, options: .atomic)
        } catch {
            lastError = "Could not save the AP catalogue: \(error.localizedDescription)"
        }
    }
}
