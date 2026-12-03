import Foundation

// Export presets, scope and history (Phase 2, plus the Phase 1 scope and pinned-version items).
// Formats are ExportFormat raw values ("json", "png", ...), kept as strings so this file
// stays Foundation-only.

struct ExportPreset: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var detail: String
    var formats: [String]
    var pxPerM: Double
    var includePhotos: Bool
    var includeRawScans: Bool
    /// Planned APs (status "planned") go into the export.
    var includePlannedAPs: Bool = true
    var symbol: String = "shippingbox"
    var builtIn: Bool = false

    static let opManager = ExportPreset(
        id: "opmanager", name: "ManageEngine OpManager",
        detail: "Floor plan PNG at a known scale, AP positions in pixels with MAC and serial, and the site model. Upload the PNG as the floor map and place each AP at its pixel position.",
        formats: ["png", "opmanager", "json", "csv"], pxPerM: 50, includePhotos: false, includeRawScans: false,
        includePlannedAPs: false, symbol: "map", builtIn: true)

    static let builtIn: [ExportPreset] = [
        opManager,
        ExportPreset(id: "survey_pack", name: "Survey pack",
                     detail: "Report, plans and schedules for the customer or reviewer.",
                     formats: ["pdf", "png", "svg", "csv", "xlsx"], pxPerM: 50, includePhotos: true, includeRawScans: false,
                     symbol: "doc.richtext", builtIn: true),
        ExportPreset(id: "cad_bim", name: "CAD and BIM",
                     detail: "DXF plans and an IFC4 model for AutoCAD, Revit and ArchiCAD, plus the site model.",
                     formats: ["dxf", "ifc", "svg", "json"], pxPerM: 50, includePhotos: false, includeRawScans: false,
                     symbol: "square.and.pencil", builtIn: true),
        ExportPreset(id: "full", name: "Everything",
                     detail: "Every format, photos and the raw RoomPlan scans.",
                     formats: [], pxPerM: 50, includePhotos: true, includeRawScans: true, symbol: "shippingbox", builtIn: true),
    ]
}

/// What part of the site an export covers, and which version of each floor.
struct ExportScope: Hashable {
    /// Floors to export. Empty means every floor.
    var floorIds: Set<String> = []
    /// Version number to export per floor. A floor not listed exports its current plan (with any unsaved changes).
    var versions: [String: Int] = [:]
    var includePlannedAPs = true

    /// The project as it should be exported: chosen floors only, each at its chosen version.
    /// `snapshot` loads a floor's saved version.
    func apply(to project: SiteProject, snapshot: (String, Int) -> Floor?) -> SiteProject {
        var p = project
        p.floors = project.floors.compactMap { f in
            guard floorIds.isEmpty || floorIds.contains(f.id) else { return nil }
            var out = f
            if let n = versions[f.id], let snap = snapshot(f.id, n) {
                out = FloorVersioning.restore(snap, onto: f)
            }
            if !includePlannedAPs {
                let planned = Set(out.accessPoints.filter { $0.status == .planned }.map { $0.id })
                out.accessPoints.removeAll { planned.contains($0.id) }
                out.cableRuns?.removeAll { planned.contains($0.apId) }
            }
            return out
        }
        return p
    }

    /// Scope for all floors of one building.
    static func building(_ id: String, in project: SiteProject) -> ExportScope {
        ExportScope(floorIds: Set(SiteHierarchy.floors(project, building: id).map { $0.id }))
    }
}

/// One export made from a site.
struct ExportRecord: Codable, Hashable, Identifiable {
    var id: String
    var at: Date
    var author: String
    var presetName: String?
    var formats: [String]
    var fileName: String
    var bytes: Int
    var files: Int
    var allValid: Bool
    /// Per exported floor: version number, or 0 for the current plan with unsaved changes.
    var floorVersions: [String: Int]
    /// Floor names at the time, for the history list.
    var floorNames: [String: String]

    var floorCount: Int { floorVersions.count }

    /// "v3", "v2 + unsaved changes" style summary per floor.
    func versionText(floorId: String) -> String? {
        guard let n = floorVersions[floorId] else { return nil }
        return n == 0 ? "unsaved plan" : "v\(n)"
    }
}

enum ExportHistory {
    /// The version an export takes for a floor: the pinned one, else the latest if the floor
    /// has no unsaved changes, else 0 (current plan with unsaved changes).
    static func exportedVersion(_ floor: Floor, scope: ExportScope, hasDraft: Bool) -> Int {
        if let n = scope.versions[floor.id] { return n }
        if !hasDraft, let v = FloorVersioning.latest(floor) { return v.number }
        return 0
    }

    /// Floors that changed since an export: a newer version, unsaved edits, or a floor added since.
    static func changedSince(_ record: ExportRecord, project: SiteProject, hasDraft: (Floor) -> Bool) -> [String] {
        var out: [String] = []
        for f in project.floors where f.hasGeometry || !f.accessPoints.isEmpty {
            guard let n = record.floorVersions[f.id] else { out.append("\(f.name) (not in that export)"); continue }
            let latest = FloorVersioning.latest(f)?.number ?? 0
            if hasDraft(f) { out.append("\(f.name) (unsaved changes)") }
            else if n != latest && n != 0 { out.append("\(f.name) (now v\(latest))") }
        }
        return out
    }

    /// Keeps the newest `limit` records.
    static func trimmed(_ list: [ExportRecord], limit: Int = 50) -> [ExportRecord] {
        list.count > limit ? Array(list.suffix(limit)) : list
    }
}

/// AP positions in pixels on the exported floor PNG, for placing devices on an NMS floor map.
enum OpManagerExport {
    static let header = ["Floor", "Floor image", "AP name", "MAC address", "Serial number", "IP address", "Vendor", "Model",
                         "Status", "X (px)", "Y (px)", "X (m)", "Y (m)", "Mount height (m)", "Closet", "Cable length (m)",
                         "Marker ID", "Position within (m)", "Photo"]

    static func rows(project: SiteProject, mappings: [String: ImageMapping]) -> [[String]] {
        var out: [[String]] = []
        for f in project.floors.sorted(by: { $0.level < $1.level }) {
            guard let m = mappings[f.id] else { continue }
            let image = FloorExportFiles(floor: f).png
            for a in f.accessPoints {
                let px = m.originPx.x + a.position.x * m.pxPerM
                let py = m.originPx.y - a.position.y * m.pxPerM
                let run = (f.cableRuns ?? []).first { $0.apId == a.id }
                let closet = run.flatMap { CablePlanner.closet(for: $0, floor: f, in: project)?.0.name } ?? ""
                let length = run.flatMap { CablePlanner.estimate($0, floor: f, in: project) }.map { String(format: "%.1f", $0.channelM) } ?? ""
                out.append([f.name, image, a.name, a.mac, a.serial, a.ipAddress ?? "", a.vendor ?? "", a.model,
                            (a.status ?? .existing).label, String(format: "%.0f", px), String(format: "%.0f", py),
                            String(format: "%.2f", a.position.x), String(format: "%.2f", a.position.y),
                            String(format: "%.2f", a.mountHeightM), closet, length,
                            a.markerId ?? "", String(format: "%.2f", Uncertainty.apPosition(a).range?.high ?? 0),
                            a.evidence?.cropFile ?? a.photoFile ?? ""])
            }
        }
        return out
    }

    /// CSV text (UTF-8 with BOM, CRLF), the same conventions as the schedules.
    static func csv(project: SiteProject, mappings: [String: ImageMapping]) -> String {
        func cell(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        let lines = ([header] + rows(project: project, mappings: mappings)).map { $0.map(cell).joined(separator: ",") }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
