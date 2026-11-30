import Foundation

// Measurements taken from the LiDAR scene-reconstruction mesh (ARMeshAnchor),
// which RoomPlan's own output doesn't give us:
//  - wall thickness at doors and windows, from the mesh along the frame edges
//    (the jamb surfaces span the full depth of the wall);
//  - ceiling height per room, from mesh faces ARKit classifies as ceiling.
// The app samples the mesh (Annotate/MeshSampler.swift); this file is pure math.
//
// GUESS: strip widths, sample minimums and confidence values are hand-set.
// [Verify] on device: ARKit's mesh is smoothed at sharp corners, so jamb depth
// can read a little short. Check one wall against a tape measure.

/// ARMeshClassification raw values (ARKit): none 0, wall 1, floor 2, ceiling 3, table 4, seat 5, window 6, door 7.
enum MeshClass: UInt8 {
    case unclassified = 0, wall, floor, ceiling, table, seat, window, door
}

struct MeshSample: Hashable {
    /// ARKit world position (y up).
    var p: Vec3
    var cls: MeshClass
}

enum MeshAnalysis {
    struct Options {
        var stripHalfWidthM = 0.05
        var maxDepthM = 0.7
        var minSamplesPerEdge = 10
        var minThicknessM = 0.04
        var maxThicknessM = 0.65
        var edgeAgreementM = 0.03
        var minCeilingSamples = 20
    }

    struct ThicknessResult: Hashable {
        var wallId: String
        var openingId: String
        var thicknessM: Double
        var confidence: Double
        var samples: Int
        var note: String
    }

    struct CeilingResult: Hashable {
        var roomId: String
        var heightM: Double
        var confidence: Double
        var samples: Int
    }

    /// Wall thickness at every door, window and opening that has a parent wall.
    static func thicknessAtOpenings(samples: [MeshSample], floor: Floor, options: Options = .init()) -> [ThicknessResult] {
        let floorY = floor.floorWorldY ?? 0
        var out: [ThicknessResult] = []
        for o in floor.openings {
            guard let w = floor.wall(o.wallId) else { continue }
            let d = w.segment.direction
            let n = d.perpendicular
            let (lo, hi): (Double, Double) = o.kind == .window
                ? (o.sillM + 0.08, o.sillM + o.heightM - 0.08)
                : (0.25, min(o.sillM + o.heightM - 0.1, 1.9))
            guard hi > lo else { continue }

            var edges: [[Double]] = [[], []]
            let edgeAlong = [o.offsetM - o.widthM / 2, o.offsetM + o.widthM / 2]
            for s in samples where s.cls != .floor && s.cls != .ceiling {
                let h = s.p.y - floorY
                guard h >= lo, h <= hi else { continue }
                let rel = s.p.plan - w.start
                let depth = rel.dot(n)
                guard abs(depth) <= options.maxDepthM else { continue }
                let along = rel.dot(d)
                for k in 0..<2 where abs(along - edgeAlong[k]) <= options.stripHalfWidthM {
                    edges[k].append(depth)
                }
            }

            let spans: [Double?] = edges.map { e in
                guard e.count >= options.minSamplesPerEdge else { return nil }
                let sorted = e.sorted()
                // 2nd-98th percentile: trims stray points but keeps ~96% of the jamb's depth.
                let t = percentile(sorted, 0.98) - percentile(sorted, 0.02)
                return (t >= options.minThicknessM && t <= options.maxThicknessM) ? t : nil
            }
            let valid = spans.compactMap { $0 }
            guard !valid.isEmpty else { continue }
            let total = edges[0].count + edges[1].count
            var t: Double, conf: Double, note: String
            if valid.count == 2 {
                t = (valid[0] + valid[1]) / 2
                if abs(valid[0] - valid[1]) <= options.edgeAgreementM {
                    conf = 0.85; note = "both frame edges agree"
                } else {
                    conf = 0.55; note = "frame edges differ by \(Int((abs(valid[0] - valid[1]) * 100).rounded())) cm"
                }
            } else {
                t = valid[0]; conf = 0.6; note = "one frame edge"
            }
            if total < 3 * options.minSamplesPerEdge { conf -= 0.1 }
            out.append(ThicknessResult(wallId: w.id, openingId: o.id, thicknessM: t.rounded(toPlaces: 3),
                                       confidence: conf, samples: total, note: note))
        }
        return out
    }

    /// Best thickness per wall (highest confidence among its openings).
    static func bestPerWall(_ results: [ThicknessResult]) -> [String: ThicknessResult] {
        var best: [String: ThicknessResult] = [:]
        for r in results where (best[r.wallId]?.confidence ?? -1) < r.confidence { best[r.wallId] = r }
        return best
    }

    /// Ceiling height per room from mesh faces classified as ceiling.
    static func ceilingHeights(samples: [MeshSample], floor: Floor, options: Options = .init()) -> [CeilingResult] {
        let floorY = floor.floorWorldY ?? 0
        let ceilings = samples.filter { $0.cls == .ceiling }
        var out: [CeilingResult] = []
        for r in floor.rooms where r.polygon.count >= 3 {
            let hs = ceilings.compactMap { s -> Double? in
                let h = s.p.y - floorY
                return (h > 1.8 && h < 8 && pointInPolygon(s.p.plan, r.polygon)) ? h : nil
            }.sorted()
            guard hs.count >= options.minCeilingSamples else { continue }
            let med = percentile(hs, 0.5)
            let iqr = percentile(hs, 0.75) - percentile(hs, 0.25)
            out.append(CeilingResult(roomId: r.id, heightM: med.rounded(toPlaces: 3),
                                     confidence: iqr < 0.08 ? 0.85 : (iqr < 0.25 ? 0.65 : 0.45), samples: hs.count))
        }
        return out
    }

    /// Applies mesh results to a floor: thickness only where it beats what the wall has, ceilings per room.
    static func apply(thickness: [ThicknessResult], ceilings: [CeilingResult], to floor: inout Floor) -> (walls: Int, rooms: Int) {
        var walls = 0, rooms = 0
        for (wallId, r) in bestPerWall(thickness) {
            guard let i = floor.walls.firstIndex(where: { $0.id == wallId }) else { continue }
            let w = floor.walls[i]
            let better = w.thicknessSource == .materialDefault
                || (w.thicknessSource != .manual && r.confidence > w.thicknessConfidence)
            guard better else { continue }
            floor.walls[i].thicknessM = r.thicknessM
            floor.walls[i].thicknessSource = .reveal
            floor.walls[i].thicknessConfidence = r.confidence
            walls += 1
        }
        for c in ceilings {
            guard let i = floor.rooms.firstIndex(where: { $0.id == c.roomId }) else { continue }
            if floor.rooms[i].ceilingSource == "manual" { continue }
            floor.rooms[i].ceilingHeightM = c.heightM
            floor.rooms[i].ceilingSource = "lidar_mesh"
            rooms += 1
        }
        return (walls, rooms)
    }

    /// Linear-interpolated percentile of sorted values, q in 0...1.
    static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = q * Double(sorted.count - 1)
        let i = Int(pos.rounded(.down)), f = pos - Double(i)
        return i + 1 < sorted.count ? sorted[i] * (1 - f) + sorted[i + 1] * f : sorted[i]
    }
}
