import Foundation

// What a room is and what is in it, beyond what RoomPlan reports.
//
// RoomPlan's room labels are trained on homes (bedroom, living room, dining room, kitchen,
// bathroom), so an open office full of desks comes back as "Dining". And RoomPlan drops objects it
// isn't sure of: in a large open office most of the long bench desks and many chairs never make
// it into the result, although the LiDAR mesh has them (ARKit classifies mesh faces as table and
// seat). This file fixes both after the scan:
//   - RoomNaming names rooms from the scanning mode and what is in them ("Open office",
//     "Meeting room", "Parking"), keeping RoomPlan's kitchen and bathroom.
//   - MeshFurniture finds table and seat surfaces in the mesh that no RoomPlan object covers and
//     adds them as desks and chairs, each as an oriented rectangle.
//
// Cost: one pass over the mesh samples already read at scan finish, plus a grid flood fill.
// Runs once, on the background finish thread.

enum RoomNaming {
    /// RoomPlan labels that only make sense in a home.
    static let homeLabels: Set<String> = ["bedroom", "livingroom", "diningroom", "living", "dining", "unidentified"]

    /// Renames rooms that RoomPlan gave a home label, unless the scan was in Home mode. Returns how
    /// many were renamed.
    @discardableResult
    static func apply(_ rooms: inout [Room], obstacles: [Obstacle], environment: SurveyEnvironment?) -> Int {
        guard environment != .home else { return 0 }
        var renamed = 0
        var used: [String: Int] = [:]
        for i in rooms.indices {
            let r = rooms[i]
            let label = (r.category ?? "").lowercased()
            guard homeLabels.contains(label), r.polygon.count >= 3 else { continue }
            let inside = obstacles.filter { pointInPolygon(polygonCentroid($0.outline), r.polygon) }
            let tables = inside.filter { ["table", "desk"].contains($0.category.lowercased()) }.count
            let chairs = inside.filter { $0.category.lowercased() == "chair" }.count
            let area = abs(polygonArea(r.polygon))
            let (name, category): (String, String?)
            switch environment {
            case .parking?: (name, category) = ("Parking", "parking")
            case .warehouse? where area >= 80: (name, category) = ("Warehouse", "warehouse")
            default:
                if area >= 30 && tables + chairs >= 4 {
                    (name, category) = ("Open office", "open_plan")
                } else if area < 30 && tables >= 1 && chairs >= 3 {
                    (name, category) = ("Meeting room", "meeting")
                } else if tables >= 1 {
                    (name, category) = ("Office", "office")
                } else if environment == nil && label != "unidentified" {
                    continue    // no mode and nothing to go on: keep RoomPlan's guess
                } else {
                    (name, category) = ("Room", nil)
                }
            }
            used[name, default: 0] += 1
            rooms[i].name = used[name]! > 1 ? "\(name) \(used[name]!)" : name
            rooms[i].category = category
            renamed += 1
        }
        return renamed
    }
}

enum MeshFurniture {
    struct Options {
        var cellM = 0.1
        /// Table tops sit between these heights above the floor; seats between the second pair.
        var tableLo = 0.55, tableHi = 1.15
        var seatLo = 0.3, seatHi = 0.75
        /// Mesh samples a cell needs to count.
        var minPerCell = 2
        var minTableAreaM2 = 0.3
        var minChairAreaM2 = 0.08, maxChairAreaM2 = 0.8
        /// Share of a cluster already under a RoomPlan object above which it is skipped.
        var maxCovered = 0.3
    }

    /// Desks and chairs the mesh shows that no existing object covers. Ids start after `existing`.
    static func missing(samples: [MeshSample], floorY: Double, existing: [Obstacle], walls: [Wall],
                        options: Options = .init()) -> [Obstacle] {
        let tables = clusters(samples: samples.filter { $0.cls == .table }, floorY: floorY, lo: options.tableLo, hi: options.tableHi,
                              walls: walls, options: options)
        let seats = clusters(samples: samples.filter { $0.cls == .seat }, floorY: floorY, lo: options.seatLo, hi: options.seatHi,
                             walls: walls, options: options)
        let covers = existing.map { ObjectShape.grow($0.outline, by: 0.1) }.filter { $0.count >= 3 }
        var out: [Obstacle] = []
        var n = existing.count
        func add(_ c: Cluster, category: String) {
            let covered = Double(c.points.filter { p in covers.contains { pointInPolygon(p, $0) } }.count) / Double(max(1, c.points.count))
            guard covered <= options.maxCovered, let r = orientedRect(c.points, pad: options.cellM / 2) else { return }
            n += 1
            let top = c.heights.sorted()[Int(Double(c.heights.count - 1) * 0.9)]
            out.append(Obstacle(id: "o\(n)", category: category, materialId: MaterialSuggester.obstacleMaterial(forCategory: category),
                                materialSource: .suggested, polygon: r, heightM: max(0.4, top.rounded(toPlaces: 2)), baseM: 0,
                                detectionConfidence: "medium", shapeSource: "lidar_mesh_found"))
        }
        for c in tables where c.areaM2 >= options.minTableAreaM2 { add(c, category: "table") }
        for c in seats where c.areaM2 >= options.minChairAreaM2 && c.areaM2 <= options.maxChairAreaM2 { add(c, category: "chair") }
        return out
    }

    struct Cluster {
        var points: [Vec2]
        var heights: [Double]
        var areaM2: Double
    }

    static func clusters(samples: [MeshSample], floorY: Double, lo: Double, hi: Double, walls: [Wall], options: Options) -> [Cluster] {
        let cell = options.cellM
        func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(j))) }
        var cells: [Int64: (n: Int, top: Double)] = [:]
        for s in samples {
            let h = s.p.y - floorY
            guard h >= lo, h <= hi else { continue }
            let p = s.p.plan
            let k = key(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down)))
            var c = cells[k] ?? (0, 0)
            c.n += 1; c.top = max(c.top, h)
            cells[k] = c
        }
        let solid = cells.filter { $0.value.n >= options.minPerCell }
        var seen = Set<Int64>()
        var out: [Cluster] = []
        for k0 in solid.keys where !seen.contains(k0) {
            var stack = [k0]; seen.insert(k0)
            var pts: [Vec2] = [], hs: [Double] = []
            while let k = stack.popLast() {
                let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
                pts.append(Vec2((Double(i) + 0.5) * cell, (Double(j) + 0.5) * cell))
                hs.append(solid[k]!.top)
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                    let nk = key(i + di, j + dj)
                    if solid[nk] != nil, !seen.contains(nk) { seen.insert(nk); stack.append(nk) }
                }
            }
            // A cluster hugging a wall is usually a window sill or shelf, not furniture.
            let c = polygonCentroid(pts)
            if walls.contains(where: { $0.segment.distance(to: c) < $0.thicknessM / 2 + 0.12 }) { continue }
            out.append(Cluster(points: pts, heights: hs, areaM2: Double(pts.count) * cell * cell))
        }
        return out
    }

    /// The smallest rectangle around the points (any rotation), grown by `pad`. Corners in order.
    static func orientedRect(_ points: [Vec2], pad: Double) -> [Vec2]? {
        let hull = convexHull(points)
        guard hull.count >= 2 else {
            guard let p = points.first else { return nil }
            return [p + Vec2(-pad, -pad), p + Vec2(pad, -pad), p + Vec2(pad, pad), p + Vec2(-pad, pad)]
        }
        var best: (area: Double, u: Vec2, x0: Double, x1: Double, y0: Double, y1: Double)?
        for k in hull.indices {
            let a = hull[k], b = hull[(k + 1) % hull.count]
            let u = (b - a).normalized
            guard u.length > 0.5 else { continue }
            let v = u.perpendicular
            var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
            for p in hull {
                let x = p.dot(u), y = p.dot(v)
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
            let area = (x1 - x0) * (y1 - y0)
            if best == nil || area < best!.area { best = (area, u, x0, x1, y0, y1) }
        }
        guard let b = best else { return nil }
        let v = b.u.perpendicular
        func pt(_ x: Double, _ y: Double) -> Vec2 { b.u * x + v * y }
        return [pt(b.x0 - pad, b.y0 - pad), pt(b.x1 + pad, b.y0 - pad), pt(b.x1 + pad, b.y1 + pad), pt(b.x0 - pad, b.y1 + pad)]
    }
}
