import Foundation

// Every wall gets a likely material straight after a scan.
//
// Before 0.15 a scanned wall stayed "Unknown" until someone tapped it in AR, because the LiDAR
// mesh only says "this is a wall", never what it is made of. Now each wall starts from the
// building's typical construction (outer walls and inner walls differ), and the evidence the scan
// already has moves it from there: measured thickness from two-sided walls, windows covering most
// of a wall, wet rooms, and the camera labels of the wall's own scan photo. The result is a
// SUGGESTION (materialSource .suggested) with honest confidence; the Confirm materials screen
// turns groups of them into confirmed materials in a tap or two.
//
// Cost: pure arithmetic over walls and rooms, once per scan, on the background finish thread.

/// Which side of the building a wall is on.
enum WallPosition: String, Codable, CaseIterable, Identifiable, Hashable {
    case exterior, interior
    var id: String { rawValue }
    var title: String { self == .exterior ? "Outer walls" : "Inner walls" }
    var singular: String { self == .exterior ? "outer wall" : "inner wall" }
}

/// What a building's walls are usually made of. Saved per site once the surveyor confirms it, so
/// later scans start from the right guess.
struct ConstructionProfile: Codable, Hashable {
    var exteriorMaterialId: String
    var interiorMaterialId: String
    /// True once the surveyor picked or confirmed it (raises the suggestion's confidence).
    var confirmed: Bool = false

    func material(for p: WallPosition) -> String { p == .exterior ? exteriorMaterialId : interiorMaterialId }

    /// A starting guess from the kind of space and the country. GUESS: common construction, not data.
    /// Homes in the US and Canada are mostly timber frame with drywall; elsewhere mostly masonry.
    /// Offices in the US and Canada: concrete shell, drywall inside; elsewhere brick shell, block inside.
    static func suggested(environment: SurveyEnvironment?, region: String?) -> ConstructionProfile {
        let timberFrame = ["US", "CA"].contains((region ?? "").uppercased())
        switch environment ?? .office {
        case .office:
            // Outside North America, office shells are mostly brick or block masonry, often plastered.
            return timberFrame ? ConstructionProfile(exteriorMaterialId: "concrete", interiorMaterialId: "drywall")
                               : ConstructionProfile(exteriorMaterialId: "brick_double", interiorMaterialId: "block")
        case .parking:
            // Concrete frame: barriers and core walls in concrete, columns reinforced.
            return ConstructionProfile(exteriorMaterialId: "concrete", interiorMaterialId: "concrete_reinforced")
        case .warehouse: return ConstructionProfile(exteriorMaterialId: "metal_cladding", interiorMaterialId: "block")
        case .dataCenter: return ConstructionProfile(exteriorMaterialId: "concrete", interiorMaterialId: "block")
        case .hospital: return ConstructionProfile(exteriorMaterialId: "concrete", interiorMaterialId: "drywall_heavy")
        case .campus: return ConstructionProfile(exteriorMaterialId: "brick_double", interiorMaterialId: "block")
        case .home:
            return timberFrame
                ? ConstructionProfile(exteriorMaterialId: "wood_wall", interiorMaterialId: "drywall")
                : ConstructionProfile(exteriorMaterialId: "brick_double", interiorMaterialId: "brick")
        }
    }
}

enum WallMaterialPriors {

    /// Outer or inner, from the room polygons: a wall with a room on both sides is inner; with a
    /// room on one side only, outer. Two-sided (paired) walls are inner. Without rooms, walls on
    /// the convex hull of the floor count as outer.
    static func positions(walls: [Wall], rooms: [Room]) -> [String: WallPosition] {
        var out: [String: WallPosition] = [:]
        let polys = rooms.map { $0.polygon }.filter { $0.count >= 3 }
        let hull = polys.isEmpty ? convexHull(walls.flatMap { [$0.start, $0.end] }) : []
        for w in walls {
            if w.thicknessSource == .twoSided || w.pairGroup != nil { out[w.id] = .interior; continue }
            let n = w.segment.direction.perpendicular
            let off = max(0.25, w.thicknessM / 2 + 0.2)
            if !polys.isEmpty {
                // Sample a few points along the wall so one notch in a room outline doesn't decide it.
                var both = 0, one = 0
                for t in [0.25, 0.5, 0.75] {
                    let p = w.start + (w.end - w.start) * t
                    let a = polys.contains { pointInPolygon(p + n * off, $0) }
                    let b = polys.contains { pointInPolygon(p - n * off, $0) }
                    if a && b { both += 1 } else if a || b { one += 1 }
                }
                out[w.id] = both > one ? .interior : (one > 0 ? .exterior : .interior)
            } else if hull.count >= 3 {
                let onHull = zip(hull, hull.dropFirst() + [hull[0]]).contains { a, b in
                    let s = Segment(a: a, b: b)
                    return s.distance(to: w.start) < 0.4 && s.distance(to: w.end) < 0.4
                }
                out[w.id] = onHull ? .exterior : .interior
            } else {
                out[w.id] = .interior
            }
        }
        return out
    }

    /// Ranked guesses for one wall. `labels` are camera labels from the wall's scan photo, if any.
    static func guesses(for w: Wall, position: WallPosition, profile: ConstructionProfile, labels: [ClassifierLabel],
                        windowShare: Double, wetRoom: Bool, library: MaterialLibrary) -> [MaterialGuess] {
        var prior: [(String, Double, String)] = []
        let base = profile.material(for: position)
        prior.append((base, profile.confirmed ? 0.9 : 0.5,
                      "\(profile.confirmed ? "site's" : "typical") \(position.singular) construction"))
        if wetRoom && position == .interior { prior.append(("tile_wall", 0.3, "bathroom or kitchen wall")) }
        if windowShare >= 0.6 {
            prior.append((position == .exterior ? "glass_double" : "glass_partition", 0.6 + windowShare * 0.4,
                          "windows cover \(Int((windowShare * 100).rounded()))% of the wall"))
        }
        let measured: Double? = w.thicknessSource == .materialDefault ? nil : w.thicknessM
        return MaterialSuggester.suggest(labels: labels, hints: MaterialHints(measuredThicknessM: measured, looksLikeGlass: false),
                                         library: library, prior: prior)
    }

    struct Result {
        var suggested = 0
        var withPhoto = 0
        var withThickness = 0
    }

    /// Fills in a likely material for every wall that has none (materialSource .none). Walls already
    /// suggested or confirmed are left alone. Unmeasured walls take the new material's typical thickness.
    @discardableResult
    static func apply(to f: inout Floor, profile: ConstructionProfile, library: MaterialLibrary,
                      labels: [String: [ClassifierLabel]] = [:]) -> Result {
        var r = Result()
        let pos = positions(walls: f.walls, rooms: f.rooms)
        let wetRooms = f.rooms.filter { ["bathroom", "kitchen"].contains(($0.category ?? "").lowercased()) && $0.polygon.count >= 3 }
        for i in f.walls.indices where f.walls[i].materialSource == .none || f.walls[i].materialId == MaterialLibrary.unknownId {
            guard f.walls[i].materialSource != .confirmed else { continue }
            let w = f.walls[i]
            let windows = f.openings.filter { $0.wallId == w.id && $0.kind == .window }.reduce(0) { $0 + $1.widthM }
            let share = w.length > 0.3 ? min(1, windows / w.length) : 0
            let n = w.segment.direction.perpendicular
            let wet = wetRooms.contains { pointInPolygon(w.segment.midpoint + n * 0.3, $0.polygon)
                || pointInPolygon(w.segment.midpoint - n * 0.3, $0.polygon) }
            let l = labels[w.id] ?? []
            let g = guesses(for: w, position: pos[w.id] ?? .interior, profile: profile, labels: l,
                            windowShare: share, wetRoom: wet, library: library)
            guard let top = g.first else { continue }
            f.walls[i].materialId = top.materialId
            f.walls[i].materialSource = .suggested
            f.walls[i].materialGuesses = g
            // A prior alone is never "sure": cap the confidence so readiness still asks for a check,
            // unless the site's construction was confirmed or the camera and thickness agree.
            let evidence = (l.isEmpty ? 0 : 1) + (w.thicknessSource == .materialDefault ? 0 : 1) + (profile.confirmed ? 1 : 0)
            let cap = [0.45, 0.65, 0.8, 0.85][min(3, evidence)]
            f.walls[i].materialConfidence = min(cap, max(0.2, top.score)).rounded(toPlaces: 2)
            r.suggested += 1
            if !l.isEmpty { r.withPhoto += 1 }
            if w.thicknessSource != .materialDefault { r.withThickness += 1 }
        }
        WallThicknessEstimator.applyMaterialDefaults(&f.walls, library: library)
        return r
    }
}

// MARK: Confirm materials, grouped

/// Walls grouped for the Confirm materials screen: one group per position and current material,
/// so "12 inner walls · Drywall" is confirmed or changed in one tap.
struct MaterialConfirmGroup: Identifiable, Hashable {
    var position: WallPosition
    var materialId: String
    var wallIds: [String]
    var lengthM: Double
    var confirmed: Int
    /// Other likely materials for these walls, most likely first.
    var alternatives: [String]
    /// Lowest confidence among the unconfirmed walls (0 when unknown).
    var minConfidence: Double
    var id: String { position.rawValue + "|" + materialId }
    var allConfirmed: Bool { confirmed == wallIds.count }
}

enum MaterialConfirm {
    static func groups(floor f: Floor) -> [MaterialConfirmGroup] {
        let pos = WallMaterialPriors.positions(walls: f.walls, rooms: f.rooms)
        var byKey: [String: MaterialConfirmGroup] = [:]
        var altScore: [String: [String: Double]] = [:]
        for w in f.walls {
            let p = pos[w.id] ?? .interior
            let key = p.rawValue + "|" + w.materialId
            var g = byKey[key] ?? MaterialConfirmGroup(position: p, materialId: w.materialId, wallIds: [], lengthM: 0, confirmed: 0,
                                                       alternatives: [], minConfidence: 1)
            g.wallIds.append(w.id)
            g.lengthM += w.length
            if w.materialSource == .confirmed { g.confirmed += 1 } else {
                g.minConfidence = min(g.minConfidence, w.materialSource == .none ? 0 : w.materialConfidence)
            }
            for m in w.materialGuesses where m.materialId != w.materialId { altScore[key, default: [:]][m.materialId, default: 0] += m.score }
            byKey[key] = g
        }
        for k in byKey.keys {
            byKey[k]!.alternatives = (altScore[k] ?? [:]).sorted { $0.value > $1.value }.prefix(4).map { $0.key }
            if byKey[k]!.allConfirmed { byKey[k]!.minConfidence = 1 }
        }
        // Unconfirmed first, then outer before inner, then the longest.
        return byKey.values.sorted {
            if $0.allConfirmed != $1.allConfirmed { return !$0.allConfirmed }
            if $0.position != $1.position { return $0.position == .exterior }
            return $0.lengthM > $1.lengthM
        }
    }

    /// Sets (and confirms) a material on walls. Unmeasured walls take its typical thickness.
    static func set(_ materialId: String, walls ids: Set<String>, in f: inout Floor, library: MaterialLibrary) {
        for i in f.walls.indices where ids.contains(f.walls[i].id) {
            f.walls[i].materialId = materialId
            f.walls[i].materialSource = .confirmed
            f.walls[i].materialConfidence = 1
        }
        WallThicknessEstimator.applyMaterialDefaults(&f.walls, library: library)
    }
}
