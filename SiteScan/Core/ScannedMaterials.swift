import Foundation

/// The materials actually found on a site or building: what the walls, doors, windows and
/// objects are made of, how much of each there is, and how sure the scan is. The material library
/// lists every material the app knows; this lists only the ones a scan or the surveyor put on a floor.
///
/// Cheap: one pass over the walls, openings and objects of the floors in scope, run when the
/// screen opens. No scanning, camera or file work.
struct ScannedMaterial: Identifiable, Hashable {
    struct PerFloor: Hashable {
        var floorId: String
        var floorName: String
        var walls: Int
        var lengthM: Double
    }

    var materialId: String
    var name: String
    var colorHex: String
    var category: String
    var walls = 0
    var confirmedWalls = 0
    var lengthM = 0.0
    var areaM2 = 0.0
    var thicknessMinM: Double?
    var thicknessMaxM: Double?
    var doors = 0
    var windows = 0
    var objects = 0
    var loss: BandValues
    var floors: [PerFloor] = []

    var id: String { materialId }
    var isUnknown: Bool { materialId == MaterialLibrary.unknownId }
    /// Share of this material's walls that the surveyor confirmed.
    var confirmedFraction: Double { walls == 0 ? 0 : Double(confirmedWalls) / Double(walls) }
    var count: Int { walls + doors + windows + objects }
}

enum ScannedMaterials {
    /// Which items to count.
    enum Scope: String, CaseIterable, Identifiable {
        case all, confirmed
        var id: String { rawValue }
        var title: String { self == .all ? "All" : "Confirmed only" }
    }

    /// Materials on these floors, most wall area first, "Not identified" last. Air openings are left out.
    static func summary(floors: [Floor], library: MaterialLibrary, scope: Scope = .all,
                        floorName: (Floor) -> String = { $0.name }) -> [ScannedMaterial] {
        var rows: [String: ScannedMaterial] = [:]
        func row(_ id: String) -> ScannedMaterial {
            if let r = rows[id] { return r }
            let m = library.material(id)
            return ScannedMaterial(materialId: id, name: id == MaterialLibrary.unknownId ? "Not identified" : m.name,
                                   colorHex: m.colorHex, category: m.categoryValue.label, loss: m.attenuationDb)
        }
        for f in floors {
            var perFloor: [String: (Int, Double)] = [:]
            for w in f.walls where scope == .all || w.materialSource == .confirmed {
                var r = row(w.materialId)
                r.walls += 1
                if w.materialSource == .confirmed { r.confirmedWalls += 1 }
                r.lengthM += w.length
                r.areaM2 += w.length * w.heightM
                r.thicknessMinM = min(r.thicknessMinM ?? w.thicknessM, w.thicknessM)
                r.thicknessMaxM = max(r.thicknessMaxM ?? w.thicknessM, w.thicknessM)
                rows[w.materialId] = r
                let p = perFloor[w.materialId] ?? (0, 0)
                perFloor[w.materialId] = (p.0 + 1, p.1 + w.length)
            }
            if scope == .all {
                for o in f.openings where o.materialId != "air" {
                    var r = row(o.materialId)
                    switch o.kind {
                    case .door: r.doors += 1
                    case .window: r.windows += 1
                    case .opening: continue
                    }
                    rows[o.materialId] = r
                }
            }
            for o in f.obstacles where scope == .all || o.materialSource == .confirmed {
                var r = row(o.materialId)
                r.objects += 1
                rows[o.materialId] = r
            }
            for (id, p) in perFloor {
                rows[id]?.floors.append(.init(floorId: f.id, floorName: floorName(f), walls: p.0, lengthM: p.1))
            }
        }
        return rows.values.filter { $0.count > 0 && $0.materialId != "air" }.sorted { a, b in
            if a.isUnknown != b.isUnknown { return !a.isUnknown }
            if a.areaM2 != b.areaM2 { return a.areaM2 > b.areaM2 }
            return a.count > b.count
        }
    }

    /// The same list as a table (CSV and XLSX).
    static func schedule(_ rows: [ScannedMaterial], title: String) -> Schedule {
        let cells: [[Cell]] = rows.map { r in
            [.text(r.materialId), .text(r.name), .text(r.category), .int(r.walls), .int(r.confirmedWalls),
             .number(r.lengthM, decimals: 2), .number(r.areaM2, decimals: 1),
             r.thicknessMinM.map { .number($0, decimals: 3) } ?? .empty, r.thicknessMaxM.map { .number($0, decimals: 3) } ?? .empty,
             .int(r.doors), .int(r.windows), .int(r.objects),
             .number(r.loss.ghz2_4, decimals: 1), .number(r.loss.ghz5, decimals: 1), .number(r.loss.ghz6, decimals: 1),
             .text(r.floors.map { $0.floorName }.joined(separator: "; "))]
        }
        return Schedule(id: "materials_scanned", title: title,
                        columns: ["material_id", "name", "category", "walls", "walls_confirmed", "wall_length_m", "wall_area_m2",
                                  "thickness_min_m", "thickness_max_m", "doors", "windows", "objects",
                                  "loss_2_4ghz_db", "loss_5ghz_db", "loss_6ghz_db", "floors"],
                        rows: cells)
    }
}
