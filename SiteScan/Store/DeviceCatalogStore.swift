import Foundation

/// The device and appliance catalogue on this phone: the starter set with models added or
/// changed here merged over it. Shared by every site. Saved in Documents/Catalog.
@MainActor
final class DeviceCatalogStore: ObservableObject {
    static let shared = DeviceCatalogStore()

    /// Models changed or added on this phone.
    @Published private(set) var local: [DeviceModelSpec] = [] { didSet { merged = nil } }
    @Published var lastError: String?

    private let fileURL: URL?
    /// The merged list, built once per change (screens read it on every redraw).
    private var merged: [DeviceModelSpec]?

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        fileURL = docs?.appendingPathComponent("Catalog", isDirectory: true).appendingPathComponent("device-catalog.json")
        if let url = fileURL, let data = try? Data(contentsOf: url), let models = try? DeviceCatalog.decode(data) {
            local = models
        }
    }

    var models: [DeviceModelSpec] {
        if let merged { return merged }
        let list = DeviceCatalog.merge(local, into: DeviceCatalog.starter).list
        merged = list
        return list
    }

    func model(_ id: String?) -> DeviceModelSpec? {
        guard let id else { return nil }
        return local.first { $0.id == id } ?? DeviceCatalog.starter.first { $0.id == id }
    }

    func isBuiltIn(_ id: String) -> Bool { DeviceCatalog.starter.contains { $0.id == id } }
    func isChanged(_ id: String) -> Bool { isBuiltIn(id) && local.contains { $0.id == id } }

    func save(_ m: DeviceModelSpec) {
        if let i = local.firstIndex(where: { $0.id == m.id }) { local[i] = m } else { local.append(m) }
        persist()
    }

    /// Removes a custom model, or puts a changed built-in one back.
    func revert(_ id: String) {
        local.removeAll { $0.id == id }
        persist()
    }

    @discardableResult
    func importFile(_ data: Data, name: String) throws -> DeviceCatalog.MergeResult {
        let incoming = try DeviceCatalog.decode(data).map { m -> DeviceModelSpec in
            var x = m
            if x.source == "starter" { x.source = "file: \(name)" }
            return x
        }
        let current = models
        let (_, result) = DeviceCatalog.merge(incoming, into: current)
        var changed = local
        for m in incoming where current.first(where: { $0.id == m.id }) != m {
            if let i = changed.firstIndex(where: { $0.id == m.id }) { changed[i] = m } else { changed.append(m) }
        }
        local = changed
        persist()
        return result
    }

    func exportFile(localOnly: Bool) throws -> URL {
        let data = try DeviceCatalog.encode(localOnly ? local : models)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(localOnly ? "SiteScan_custom_devices.json" : "SiteScan_device_catalogue.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func persist() {
        guard let url = fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DeviceCatalog.encode(local).write(to: url, options: .atomic)
        } catch {
            lastError = "Could not save the device catalogue: \(error.localizedDescription)"
        }
    }
}

/// The app-wide ("house") material library: the built-in catalogue plus the organisation's own
/// materials and edits. Always there, even with no sites. New sites start from a copy of it, and
/// materials added here are copied into existing sites that don't have them yet (a site's own
/// edits are never overwritten). Saved in Documents/Catalog/materials.json.
@MainActor
final class MaterialLibraryStore: ObservableObject {
    static let shared = MaterialLibraryStore()

    @Published private(set) var library: MaterialLibrary = .defaults
    @Published var lastError: String?
    private let fileURL: URL?

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        fileURL = docs?.appendingPathComponent("Catalog", isDirectory: true).appendingPathComponent("materials.json")
        if let url = fileURL, let data = try? Data(contentsOf: url), var saved = try? JSONDecoder().decode(MaterialLibrary.self, from: data) {
            saved.mergeMissingDefaults()   // materials added to the built-in catalogue by app updates
            library = saved
        }
    }

    /// Materials the organisation added (not in the built-in catalogue).
    var custom: [Material] { library.materials.filter { $0.custom == true } }

    func update(_ change: (inout MaterialLibrary) -> Void) {
        var lib = library
        change(&lib)
        library = lib
        persist()
    }

    func reset() {
        library = .defaults
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }

    private func persist() {
        guard let url = fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: url, options: .atomic)
        } catch {
            lastError = "Could not save the material library: \(error.localizedDescription)"
        }
    }
}
