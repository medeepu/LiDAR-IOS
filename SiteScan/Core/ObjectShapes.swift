import Foundation

// Objects with their real shape, and category groups for filtering.
//
// RoomPlan reports each object as a category plus an oriented box. An L-shaped desk, a round
// table or a run of shelving all come back as rectangles. The LiDAR mesh has the true surface,
// so after the scan the app collects the mesh points inside each object's box (grown a little)
// and traces the occupied cells into a footprint polygon, and takes the height from the
// mesh too. RoomPlan's box is kept as `polygon`; the traced shape goes in `footprint`.

/// Category groups the plan and the scan can show or hide.
enum ObjectGroup: String, Codable, CaseIterable, Identifiable, Hashable {
    case furniture, storage, appliances, partitions, fixtures, it, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .furniture: return "Furniture"
        case .storage: return "Storage"
        case .appliances: return "Appliances"
        case .partitions: return "Partitions"
        case .fixtures: return "Fixtures"
        case .it: return "IT & racks"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .furniture: return "sofa"
        case .storage: return "cabinet"
        case .appliances: return "refrigerator"
        case .partitions: return "rectangle.split.3x1"
        case .fixtures: return "sink"
        case .it: return "server.rack"
        case .other: return "cube"
        }
    }

    /// RoomPlan object categories (String(describing:) of CapturedRoom.Object.Category) and our manual tags.
    static func of(category: String) -> ObjectGroup {
        switch category.lowercased() {
        case "table", "sofa", "chair", "bed", "desk": return .furniture
        case "storage", "shelving", "cabinet", "locker": return .storage
        case "refrigerator", "stove", "oven", "dishwasher", "washerdryer", "washer_dryer", "television", "microwave": return .appliances
        case "cubicle", "partition", "glass_partition", "screen": return .partitions
        case "sink", "toilet", "bathtub", "fireplace", "stairs", "column", "pillar": return .fixtures
        case "server_rack", "rack", "ups", "network_cabinet": return .it
        default: return .other
        }
    }

    /// ARKit mesh classifications that belong to this group, for the camera overlay filter.
    var meshClasses: [MeshClass] {
        switch self {
        case .furniture: return [.table, .seat]
        default: return []
        }
    }
}

extension Obstacle {
    var group: ObjectGroup { ObjectGroup.of(category: category) }
    /// The shape to draw and export: the traced LiDAR footprint when there is one, else RoomPlan's box.
    var outline: [Vec2] { (footprint?.count ?? 0) >= 3 ? footprint! : polygon }
}

/// Which object groups are hidden. Shared by the plan and the scan HUD.
struct ObjectFilter: Codable, Hashable {
    var hidden: Set<ObjectGroup> = []
    func shows(_ o: Obstacle) -> Bool { !hidden.contains(o.group) }
    func shows(_ g: ObjectGroup) -> Bool { !hidden.contains(g) }
    mutating func toggle(_ g: ObjectGroup) { if hidden.contains(g) { hidden.remove(g) } else { hidden.insert(g) } }
    var hiddenMeshClasses: Set<MeshClass> { Set(hidden.flatMap { $0.meshClasses }) }
}

enum ObjectShape {
    struct Options {
        var cellM = 0.04
        var growM = 0.08
        var minPoints = 25
        var simplifyM = 0.03
    }

    /// Traces the outline of plan points into a polygon (raster, close small gaps, keep the
    /// largest piece, follow its edge, simplify). Concave shapes stay concave.
    static func footprint(of points: [Vec2], options: Options = .init()) -> [Vec2]? {
        guard points.count >= options.minPoints, let b = Bounds2D(points: points) else { return nil }
        let cell = options.cellM
        let pad = 2
        let w = Int((b.width / cell).rounded(.up)) + 1 + 2 * pad
        let h = Int((b.height / cell).rounded(.up)) + 1 + 2 * pad
        guard w > 2, h > 2, w * h < 4_000_000 else { return nil }
        var g = [UInt8](repeating: 0, count: w * h)
        for p in points {
            let i = Int(((p.x - b.min.x) / cell).rounded(.down)) + pad
            let j = Int(((p.y - b.min.y) / cell).rounded(.down)) + pad
            if i >= 0, j >= 0, i < w, j < h { g[j * w + i] = 1 }
        }
        // Close gaps between sparse mesh points, then fill holes.
        g = FloorOutlineBuilder.erode(FloorOutlineBuilder.dilate(g, w: w, h: h, r: 2), w: w, h: h, r: 2)
        g = FloorOutlineBuilder.fillHoles(g, w: w, h: h)
        let (labels, sizes) = FloorOutlineBuilder.label(g, w: w, h: h)
        guard let biggest = sizes.indices.max(by: { sizes[$0] < sizes[$1] }), sizes[biggest] > 0 else { return nil }
        let mask = labels.map { Int($0) == biggest + 1 }
        let ring = FloorOutlineBuilder.traceBoundary(mask, w: w, h: h)
        guard ring.count >= 3 else { return nil }
        let pts = ring.map { Vec2(b.min.x + (Double($0.0 - pad) + 0.5) * cell, b.min.y + (Double($0.1 - pad) + 0.5) * cell) }
        var simple = FloorOutlineBuilder.simplifyClosed(pts, tolerance: options.simplifyM)
        if polygonArea(simple) < 0 { simple.reverse() }
        return simple.count >= 3 ? simple : nil
    }

    /// Refines each obstacle from mesh samples: true footprint and measured height.
    /// Returns how many objects got a traced shape.
    @discardableResult
    static func refine(_ obstacles: inout [Obstacle], samples: [MeshSample], floorY: Double, walls: [Wall] = [],
                       options: Options = .init()) -> Int {
        var refined = 0
        // Mesh vertices carry no class, so a sofa or bed pushed against a wall used to pick up the
        // wall's own vertices inside its grown box and trace as a lumpy blob. Points within 5 cm of
        // a nearby wall's face are dropped (only walls near the box are checked, to keep it cheap).
        for k in obstacles.indices {
            let o = obstacles[k]
            guard o.polygon.count >= 3 else { continue }
            let box = grow(o.polygon, by: options.growM)
            let lo = o.baseM + 0.03, hi = o.baseM + o.heightM + 0.15
            var pts: [Vec2] = []
            var tops: [Double] = []
            let near = walls.filter { w in box.contains { w.segment.distance(to: $0) < 0.6 } || pointInPolygon(w.segment.midpoint, box) }
            for s in samples where s.cls != .floor && s.cls != .ceiling && s.cls != .wall && s.cls != .door && s.cls != .window {
                let h = s.p.y - floorY
                guard h >= lo, h <= hi else { continue }
                let p = s.p.plan
                guard pointInPolygon(p, box) else { continue }
                if !near.isEmpty && near.contains(where: { $0.segment.distance(to: p) < $0.thicknessM / 2 + 0.05 }) { continue }
                pts.append(p); tops.append(h)
            }
            guard let fp = footprint(of: pts, options: options) else { continue }
            // Keep the traced shape only if it is plausible next to RoomPlan's box.
            let boxArea = abs(polygonArea(o.polygon)), fpArea = abs(polygonArea(fp))
            guard fpArea > 0.08 * boxArea, fpArea < 1.6 * boxArea else { continue }   // thin U-shaped cubicles are ~10%
            obstacles[k].footprint = fp
            obstacles[k].shapeSource = "lidar_mesh"
            tops.sort()
            obstacles[k].measuredHeightM = (MeshAnalysis.percentile(tops, 0.97) - o.baseM).rounded(toPlaces: 3)
            refined += 1
        }
        return refined
    }

    /// Polygon pushed out from its centroid by d metres (fine for the convex boxes RoomPlan gives).
    static func grow(_ poly: [Vec2], by d: Double) -> [Vec2] {
        let c = polygonCentroid(poly)
        return poly.map { p in let v = p - c; return p + v.normalized * d }
    }
}
