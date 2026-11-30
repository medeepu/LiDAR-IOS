import Foundation

// Sample data for the new scan flows in the Simulator: objects with traced (non-box) shapes,
// a blueprint drawn from the demo layout with a known placement, coverage that fills room by
// room, and evidence records. Nothing here comes from a camera or LiDAR.

extension Similarity2D {
    /// The pixel -> plan transform of an image drawn with this mapping (PlanDrawing / PNGRenderer).
    static func from(mapping m: ImageMapping) -> Similarity2D {
        Similarity2D(scale: 1 / m.pxPerM, rotation: 0, tx: -m.originPx.x / m.pxPerM, ty: m.originPx.y / m.pxPerM)
    }
}

extension DemoSite {
    /// Adds the objects whose LiDAR outline isn't a box (L-shaped desk, oval table, corner sofa,
    /// U-shaped cubicles) and a glass partition, and marks every object's shape source.
    static func addShapedObjects(_ f: inout Floor) {
        func obj(_ id: String, _ cat: String, _ mat: String, _ box: [Vec2], _ h: Double, _ fp: [Vec2]?) -> Obstacle {
            var o = Obstacle(id: id, category: cat, materialId: mat, materialSource: .suggested,
                             polygon: box, heightM: h, baseM: 0, detectionConfidence: "medium")
            o.footprint = fp
            o.shapeSource = fp == nil ? "roomplan_box" : "lidar_mesh"
            o.measuredHeightM = fp == nil ? nil : h - 0.02
            return o
        }
        for i in f.obstacles.indices where f.obstacles[i].shapeSource == nil {
            f.obstacles[i].shapeSource = "roomplan_box"
        }
        let base = f.obstacles.count
        func next(_ n: Int) -> String { "o\(base + n)" }
        if f.level == 0 {
            // Meeting table: RoomPlan's box, but the mesh shows an oval. Placed towards the back
            // wall so the ceiling AP above the room's centre doesn't sit on it.
            if let i = f.obstacles.firstIndex(where: { $0.category == "table" }) {
                f.obstacles[i].polygon = rect(6.6, 10.35, 9.4, 11.45)
                f.obstacles[i].footprint = ellipse(center: Vec2(8, 10.9), rx: 1.4, ry: 0.55, n: 16)
                f.obstacles[i].shapeSource = "lidar_mesh"
                f.obstacles[i].measuredHeightM = 0.74
            }
            // L-shaped desk in the outer corner of Office A, clear of the corridor wall's dimension.
            let desk = obj(next(1), "table", "furniture_light", rect(0.4, 0.4, 2.6, 1.8), 0.75,
                           [Vec2(0.4, 0.4), Vec2(2.6, 0.4), Vec2(2.6, 1.05), Vec2(1.1, 1.05), Vec2(1.1, 1.8), Vec2(0.4, 1.8)])
            let sofa = obj(next(2), "sofa", "furniture_light", rect(17.4, 0.4, 19.6, 2.4), 0.85,
                           [Vec2(17.4, 0.4), Vec2(19.6, 0.4), Vec2(19.6, 2.4), Vec2(18.75, 2.4), Vec2(18.75, 1.25), Vec2(17.4, 1.25)])
            let partition = obj(next(3), "glass_partition", "glass", rect(12.6, 2.6, 15.4, 2.68), 1.6, nil)
            let chairs = obj(next(4), "chair", "furniture_light", rect(9.9, 2.0, 10.6, 2.7), 0.9, nil)
            f.obstacles += [desk, sofa, partition, chairs]
        } else {
            for i in f.obstacles.indices where f.obstacles[i].category == "cubicle" {
                guard let b = Bounds2D(points: f.obstacles[i].polygon) else { continue }
                let x0 = b.min.x, x1 = b.max.x, y0 = b.min.y, y1 = b.max.y, t = 0.06
                f.obstacles[i].footprint = [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x1 - t, y1), Vec2(x1 - t, y0 + t),
                                            Vec2(x0 + t, y0 + t), Vec2(x0 + t, y1), Vec2(x0, y1)]
                f.obstacles[i].shapeSource = "lidar_mesh"
                f.obstacles[i].measuredHeightM = 1.38
            }
        }
    }

    static func ellipse(center c: Vec2, rx: Double, ry: Double, n: Int) -> [Vec2] {
        (0..<n).map { k in
            let a = Double(k) / Double(n) * 2 * Double.pi
            return Vec2((c.x + rx * cos(a)).rounded(toPlaces: 3), (c.y + ry * sin(a)).rounded(toPlaces: 3))
        }
    }

    /// The "as designed" drawing used as the demo blueprint: walls, doors, windows and room names,
    /// without objects, APs or scan data.
    static func blueprintFloor(level: Int) -> Floor {
        var f = floor(level: level, name: level == 0 ? "Ground floor (drawing)" : "1st floor (drawing)")
        f.obstacles = []
        f.accessPoints = []
        f.dimensions = nil
        for i in f.walls.indices {
            f.walls[i].materialId = MaterialLibrary.unknownId
            f.walls[i].materialSource = .none
        }
        return f
    }

    /// Coverage after `progress` (0...1) of a simulated walk: rooms fill one after another, walls and
    /// corners last, so the map shows the same red -> amber -> green build-up as a real scan.
    static func simulatedCoverage(level: Int, progress: Double) -> CoverageGrid {
        let rooms = layout(level: level).rooms
        var g = CoverageGrid()
        g.ensure(Vec2(-0.5, -0.5)); g.ensure(Vec2(20.5, 12.5))
        let p = max(0, min(1, progress)) * Double(rooms.count)
        for (k, r) in rooms.enumerated() {
            let share = max(0, min(1, p - Double(k)))
            guard share > 0, let b = Bounds2D(points: r.1) else { continue }
            var y = b.min.y + g.cellM / 2
            while y < b.max.y {
                var x = b.min.x + g.cellM / 2
                while x < b.max.x {
                    // Distance to the room edge: the middle fills first, edges and corners need the full pass.
                    let edge = min(x - b.min.x, b.max.x - x, y - b.min.y, b.max.y - y)
                    let need = edge < 0.3 ? 0.85 : (edge < 0.8 ? 0.55 : 0.25)
                    let noise = Double((Int(x * 7) * 31 + Int(y * 11) * 17) % 10) / 40
                    if share >= need - noise {
                        let hits = share >= 0.95 ? 18 : (share >= 0.6 ? 8 : 2)
                        g.add(Vec2(x, y), weight: UInt16(hits))
                    }
                    x += g.cellM
                }
                y += g.cellM
            }
        }
        return g
    }

    /// Evidence a finished simulated scan would have: one photo per wall and per object, the mesh,
    /// and measurement records for thickness and object shapes. No files: these are records only.
    static func simulatedEvidence(for f: Floor) -> [EvidenceItem] {
        var out: [EvidenceItem] = []
        let now = Date()
        for (i, w) in f.walls.enumerated() {
            let mid = w.segment.midpoint
            let n = w.segment.direction.perpendicular
            let cam = mid + n * 1.8
            let toWall = mid - cam
            out.append(EvidenceItem(id: "ev\(out.count + 1)", kind: .photo, file: nil, objectType: "wall", objectId: w.id,
                                    at: now.addingTimeInterval(Double(i) * 6), cameraPosition: cam,
                                    cameraHeadingRad: atan2(toWall.y, toWall.x),
                                    detail: "Wall \(w.id), \(String(format: "%.1f", w.length)) m (simulated photo)", source: "demo"))
        }
        for o in f.obstacles {
            let c = polygonCentroid(o.outline)
            out.append(EvidenceItem(id: "ev\(out.count + 1)", kind: .photo, file: nil, objectType: "obstacle", objectId: o.id,
                                    at: now, cameraPosition: c + Vec2(0, -1.5), cameraHeadingRad: Double.pi / 2,
                                    detail: "\(o.category) (simulated photo)", source: "demo"))
            if o.shapeSource == "lidar_mesh" {
                out.append(EvidenceItem(id: "ev\(out.count + 1)", kind: .measurement, file: nil, objectType: "obstacle",
                                        objectId: o.id, at: now, cameraPosition: nil, cameraHeadingRad: nil,
                                        detail: String(format: "Traced outline %.2f m², height %.2f m (box was %.2f m²)",
                                                       abs(polygonArea(o.outline)), o.measuredHeightM ?? o.heightM,
                                                       abs(polygonArea(o.polygon))), source: "demo"))
            }
        }
        for w in f.walls where w.thicknessSource == .twoSided || w.thicknessSource == .reveal {
            out.append(EvidenceItem(id: "ev\(out.count + 1)", kind: .measurement, file: nil, objectType: "wall", objectId: w.id,
                                    at: now, cameraPosition: nil, cameraHeadingRad: nil,
                                    detail: String(format: "Thickness %.0f cm", w.thicknessM * 100) + " (\(w.thicknessSource.label))",
                                    source: "demo"))
        }
        out.append(EvidenceItem(id: "ev\(out.count + 1)", kind: .mesh, file: nil, objectType: "floor", objectId: f.id, at: now,
                                cameraPosition: nil, cameraHeadingRad: nil, detail: "LiDAR mesh of the floor (simulated)", source: "demo"))
        return out
    }
}
