import Foundation

// Furniture drawn like furniture.
//
// RoomPlan reports a sofa, bed or table as a category plus an oriented box, so before 0.15 every
// sofa, bed and dining table was a plain rectangle on the plan and a solid block in 3D. The LiDAR
// trace (ObjectShapes.swift) only made that a lumpy blob: a sofa's footprint from above *is* a
// rectangle, and what makes it read as a sofa is its back, arms and cushions.
//
// So each sofa, bed, table and chair gets a FurnitureShape: its box frame, which side is the back
// (sofa, chair) or the head (bed), and whether it is L-shaped or round. Those come from RoomPlan's
// iOS 17 object attributes when it fills them in (SofaType.lShaped, TableShapeType.circularElliptic,
// TableType.dining, ChairType.swivel), from the traced LiDAR outline (an empty corner quadrant means
// L-shaped; corners missing all round means round), and from the walls (a sofa's back and a bed's
// head are usually against a wall). The plan draws the parts (back, arms, cushions, pillows) and
// the 3D view builds them as blocks of the right heights.
//
// Cost: a few vector operations per object, once at scan finish; drawing adds a handful of lines
// per object.

struct FurnitureShape: Codable, Hashable {
    enum Kind: String, Codable { case sofa, bed, table, chair }
    enum Outline: String, Codable { case rect, round, lShaped }

    var kind: Kind
    var outline: Outline
    /// Box frame on the plan. Local x runs along `u` across `width`; local y along `v` (u's left
    /// perpendicular, flipped so the back or head is at +y) across `depth`.
    var center: Vec2
    var u: Vec2
    var width: Double
    var depth: Double
    /// +1 or -1: which way local +y points relative to u.perpendicular.
    var backSign: Double
    /// L-shaped: the end (+1 or -1 along local x) the chaise or return is at.
    var lEnd: Double?
    var dining: Bool = false
    var singleSeat: Bool = false

    var v: Vec2 { u.perpendicular * backSign }
    func world(_ x: Double, _ y: Double) -> Vec2 { center + u * x + v * y }
}

enum FurnitureShapes {

    static func kind(of category: String) -> FurnitureShape.Kind? {
        switch category.lowercased() {
        case "sofa": return .sofa
        case "bed": return .bed
        case "table", "desk": return .table
        case "chair": return .chair
        default: return nil
        }
    }

    /// Works out the shape of one object. Nil for categories without a furniture drawing, or when
    /// the object has no 4-corner box.
    static func infer(_ o: Obstacle, walls: [Wall], rooms: [Room] = [], others: [Obstacle] = []) -> FurnitureShape? {
        guard let kind = kind(of: o.category), o.polygon.count == 4 else { return nil }
        let p = o.polygon
        let ex = p[1] - p[0], ez = p[3] - p[0]
        let lx = ex.length, lz = ez.length
        guard lx > 0.1, lz > 0.1 else { return nil }
        let c = polygonCentroid(p)
        let attrs = Set((o.attributes ?? []).map { $0.lowercased() })

        // Frame: for a sofa, table or chair, x along the long side (back along a long side).
        // For a bed, x across its width so the head is at one short end (+y).
        let longOnX = lx >= lz
        var u: Vec2, width: Double, depth: Double
        if kind == .bed {
            u = longOnX ? ez.normalized : ex.normalized
            width = longOnX ? lz : lx
            depth = longOnX ? lx : lz
        } else {
            u = longOnX ? ex.normalized : ez.normalized
            width = longOnX ? lx : lz
            depth = longOnX ? lz : lx
        }
        var s = FurnitureShape(kind: kind, outline: .rect, center: c, u: u, width: width, depth: depth, backSign: 1)

        // RoomPlan's attributes, when present.
        if attrs.contains("sofa:lshaped") || attrs.contains("sofa:lshapedextension") || attrs.contains("table:lshaped") {
            s.outline = .lShaped
        }
        if attrs.contains("table:circularelliptic") { s.outline = .round }
        if attrs.contains("table:dining") || attrs.contains("chair:dining") { s.dining = true }
        if attrs.contains("sofa:singleseat") { s.singleSeat = true }
        if attrs.contains("chair:swivel") || attrs.contains("chair:stool") { s.outline = .round }
        if kind == .table && !attrs.contains("table:coffee") && (o.measuredHeightM ?? o.heightM) >= 0.6 { s.dining = true }

        // The traced LiDAR outline: round, or an L with one empty quadrant.
        var backFromTrace = false
        if let fp = o.footprint, fp.count >= 3 {
            func inside(_ x: Double, _ y: Double) -> Bool { pointInPolygon(s.world(x, y), fp) }
            let qx = width / 4, qy = depth / 4
            let quads: [(Double, Double)] = [(qx, qy), (-qx, qy), (qx, -qy), (-qx, -qy)]
            let empty = quads.filter { !inside($0.0, $0.1) }
            let fill = abs(polygonArea(fp)) / max(1e-6, width * depth)
            let cornersOut = [(1.0, 1.0), (-1.0, 1.0), (1.0, -1.0), (-1.0, -1.0)]
                .filter { !inside($0.0 * width * 0.45, $0.1 * depth * 0.45) }.count
            if (kind == .sofa || kind == .table), empty.count == 1, fill < 0.85, depth > 1.1 || kind == .table {
                s.outline = .lShaped
                // The empty quadrant is in front, away from the chaise: back on the other side.
                let q = empty[0]
                s.lEnd = q.0 > 0 ? -1 : 1
                if q.1 > 0 { s.backSign = -1 }
                backFromTrace = true
            } else if kind == .table, s.outline == .rect, cornersOut >= 3, fill > 0.6, fill < 0.88 {
                s.outline = .round
            }
        }

        // A chair faces the desk or table it is at: its back away from it.
        var facedTable = false
        if kind == .chair {
            var best: (d: Double, p: Vec2)?
            for t in others where t.id != o.id && ["table", "desk"].contains(t.category.lowercased()) && t.outline.count >= 3 {
                let q = closestPoint(on: t.outline, to: c)
                let d = pointInPolygon(c, t.outline) ? 0 : q.distance(to: c)
                if d < 1.0 && (best == nil || d < best!.d) { best = (d, q) }
            }
            if let b = best, b.p.distance(to: c) > 0.05 {
                let dir = (b.p - c).normalized
                let nu = dir.perpendicular
                let pu = p.map { ($0 - c).dot(nu) }, pv = p.map { ($0 - c).dot(dir) }
                s.u = nu
                s.width = (pu.max() ?? 0) - (pu.min() ?? 0)
                s.depth = (pv.max() ?? 0) - (pv.min() ?? 0)
                s.backSign = 1     // v = nu.perpendicular = -dir: the back points away from the table
                facedTable = true
            }
        }

        // Back (sofa, chair) or head (bed): against the nearest wall, else facing into the room.
        if !backFromTrace && !facedTable && kind != .table {
            let plus = s.world(0, depth / 2), minus = s.world(0, -depth / 2)
            let dPlus = nearestParallelWall(plus, along: u, walls: walls)
            let dMinus = nearestParallelWall(minus, along: u, walls: walls)
            if min(dPlus, dMinus) < 0.6 {
                s.backSign = dPlus <= dMinus ? 1 : -1
            } else if let room = rooms.first(where: { $0.polygon.count >= 3 && pointInPolygon(c, $0.polygon) }) {
                let rc = polygonCentroid(room.polygon)
                s.backSign = plus.distance(to: rc) >= minus.distance(to: rc) ? 1 : -1
            }
        }
        if s.outline == .lShaped && s.lEnd == nil {
            // RoomPlan said L-shaped but not which way: the end nearer a side wall gets the chaise
            // less often; GUESS: put it at the end farther from walls (open side of the room).
            let right = nearestWall(s.world(width / 2, 0), walls: walls)
            let left = nearestWall(s.world(-width / 2, 0), walls: walls)
            s.lEnd = right >= left ? 1 : -1
        }
        return s
    }

    static func closestPoint(on poly: [Vec2], to p: Vec2) -> Vec2 {
        var best = poly[0], bd = Double.infinity
        for k in poly.indices {
            let seg = Segment(a: poly[k], b: poly[(k + 1) % poly.count])
            let q = seg.a + (seg.b - seg.a) * seg.closestParameter(to: p)
            let d = q.distance(to: p)
            if d < bd { bd = d; best = q }
        }
        return best
    }

    /// Distance from p to the nearest wall running roughly along `dir` (within 25 degrees).
    static func nearestParallelWall(_ p: Vec2, along dir: Vec2, walls: [Wall]) -> Double {
        var best = Double.infinity
        for w in walls where abs(w.segment.direction.dot(dir)) > 0.9 {
            best = min(best, max(0, w.segment.distance(to: p) - w.thicknessM / 2))
        }
        return best
    }

    static func nearestWall(_ p: Vec2, walls: [Wall]) -> Double {
        walls.map { $0.segment.distance(to: p) }.min() ?? .infinity
    }

    // MARK: Plan drawing

    /// The outer shape to fill on the plan.
    static func outline(_ s: FurnitureShape) -> [Vec2] {
        let w = s.width / 2, d = s.depth / 2
        switch s.outline {
        case .rect:
            return [s.world(-w, -d), s.world(w, -d), s.world(w, d), s.world(-w, d)]
        case .round:
            return (0..<28).map { k in
                let a = Double(k) / 28 * 2 * Double.pi
                return s.world(w * cos(a), d * sin(a))
            }
        case .lShaped:
            let e = s.lEnd ?? 1
            let seat = seatDepth(s)
            let cw = chaiseWidth(s)
            let pts: [(Double, Double)] = [(-w, d), (w, d), (w, -d), (w - cw, -d), (w - cw, d - seat), (-w, d - seat)]
            return pts.map { s.world($0.0 * e, $0.1) }
        }
    }

    /// Lines drawn inside the outline: back and arms, cushions, pillows, the table's edge.
    static func detailLines(_ s: FurnitureShape) -> [[Vec2]] {
        let w = s.width / 2, d = s.depth / 2
        var out: [[Vec2]] = []
        func line(_ pts: [(Double, Double)], mirror: Double = 1) { out.append(pts.map { s.world($0.0 * mirror, $0.1) }) }
        switch s.kind {
        case .sofa:
            let back = min(0.22, s.depth * 0.24)
            let arm = s.singleSeat ? min(0.16, s.width * 0.18) : min(0.2, s.width * 0.1)
            let seat = s.outline == .lShaped ? seatDepth(s) : s.depth
            let e = s.lEnd ?? 1
            // Backrest along the back.
            line([(-w, d - back), (w, d - back)])
            if s.outline == .lShaped {
                // Arm at the plain end; the chaise runs to the front at the other end.
                line([(-w + arm, d - back), (-w + arm, d - seat)], mirror: e)
                let cw = chaiseWidth(s)
                line([(w - cw, d - seat), (w - cw, d - back)], mirror: e)          // chaise seam
                line([(w - cw, -d + 0.12), (w, -d + 0.12)], mirror: e)              // chaise end roll
                cushions(&out, s, from: -w + arm, to: w - cw, y0: d - seat, y1: d - back, mirror: e)
            } else {
                line([(-w + arm, d - back), (-w + arm, -d)])
                line([(w - arm, d - back), (w - arm, -d)])
                if !s.singleSeat { cushions(&out, s, from: -w + arm, to: w - arm, y0: -d, y1: d - back) }
            }
        case .bed:
            let head = min(0.1, s.depth * 0.06)
            line([(-w, d - head), (w, d - head)])                                   // headboard
            let n = s.width >= 1.2 ? 2 : 1
            let gap = 0.08, py1 = d - head - 0.08, py0 = py1 - min(0.38, s.depth * 0.18)
            let pw = (s.width - gap * Double(n + 1)) / Double(n)
            for k in 0..<n {
                let x0 = -w + gap + Double(k) * (pw + gap), x1 = x0 + pw
                line([(x0, py0), (x1, py0), (x1, py1), (x0, py1), (x0, py0)])        // pillow
            }
            let fold = d - s.depth * 0.36
            line([(-w, fold), (w, fold)])                                           // turned-down cover
            line([(w, fold - 0.32), (w - 0.32, fold)])                              // folded corner
        case .table:
            let inset = min(0.05, min(s.width, s.depth) * 0.08)
            if s.outline == .round {
                out.append((0..<28).map { k in
                    let a = Double(k) / 28 * 2 * Double.pi
                    return s.world((w - inset) * cos(a), (d - inset) * sin(a))
                } + [s.world(w - inset, 0)])
            } else if s.outline == .rect {
                line([(-w + inset, -d + inset), (w - inset, -d + inset), (w - inset, d - inset), (-w + inset, d - inset), (-w + inset, -d + inset)])
            }
        case .chair:
            let back = min(0.1, s.depth * 0.2)
            if s.outline == .round {
                // Office or swivel chair: round seat with the backrest as a bar at the back.
                out.append((0..<20).map { k in
                    let a = Double(k) / 20 * 2 * Double.pi
                    return s.world(w * 0.55 * cos(a), d * 0.55 * sin(a))
                } + [s.world(w * 0.55, 0)])
                line([(-w * 0.7, d - back), (w * 0.7, d - back)])
                line([(-w * 0.7, d - back * 0.3), (w * 0.7, d - back * 0.3)])
            } else {
                line([(-w, d - back), (w, d - back)])
            }
        }
        return out
    }

    private static func cushions(_ out: inout [[Vec2]], _ s: FurnitureShape, from x0: Double, to x1: Double, y0: Double, y1: Double,
                                 mirror: Double = 1) {
        let span = x1 - x0
        guard span > 0.5 else { return }
        let n = max(1, min(4, Int((span / 0.7).rounded())))
        guard n > 1 else { return }
        for k in 1..<n {
            let x = x0 + span * Double(k) / Double(n)
            out.append([s.world(x * mirror, y0), s.world(x * mirror, y1)])
        }
    }

    static func seatDepth(_ s: FurnitureShape) -> Double {
        s.kind == .sofa ? min(s.depth, max(0.75, min(1.0, s.depth * 0.55))) : min(s.depth, max(0.6, s.depth * 0.45))
    }

    static func chaiseWidth(_ s: FurnitureShape) -> Double {
        min(s.width * 0.45, max(0.7, seatDepth(s)))
    }

    // MARK: 3D parts

    /// Blocks for the 3D view: (plan polygon, bottom, top) above the object's base, in metres.
    static func blocks(_ s: FurnitureShape, height: Double) -> [(polygon: [Vec2], y0: Double, y1: Double)] {
        let w = s.width / 2, d = s.depth / 2
        func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
            [s.world(x0, y0), s.world(x1, y0), s.world(x1, y1), s.world(x0, y1)]
        }
        let h = max(0.3, height)
        switch s.kind {
        case .sofa:
            let seatH = min(0.45, h * 0.55), armH = min(0.65, h * 0.8)
            let back = min(0.22, s.depth * 0.24), arm = min(0.2, s.width * 0.1)
            var out: [(polygon: [Vec2], y0: Double, y1: Double)] = [(outline(s), 0, seatH)]
            if s.outline == .lShaped {
                let e = s.lEnd ?? 1
                out.append(([s.world(-w * e, d - back), s.world(w * e, d - back), s.world(w * e, d), s.world(-w * e, d)], seatH, h))
                let seat = seatDepth(s)
                let a = [s.world(-w * e, d - seat), s.world((-w + arm) * e, d - seat), s.world((-w + arm) * e, d - back), s.world(-w * e, d - back)]
                out.append((a, seatH, armH))
            } else {
                out.append((rect(-w, d - back, w, d), seatH, h))
                if !s.singleSeat || s.width > 0.7 {
                    out.append((rect(-w, -d, -w + arm, d - back), seatH, armH))
                    out.append((rect(w - arm, -d, w, d - back), seatH, armH))
                }
            }
            return out
        case .bed:
            let mattress = min(0.55, h * 0.6)
            let head = min(0.1, s.depth * 0.06)
            var out: [(polygon: [Vec2], y0: Double, y1: Double)] = [(rect(-w, -d, w, d - head), 0, mattress)]
            out.append((rect(-w, d - head, w, d), 0, max(mattress + 0.3, h)))
            let n = s.width >= 1.2 ? 2 : 1
            let gap = 0.08, py1 = d - head - 0.08, py0 = py1 - min(0.38, s.depth * 0.18)
            let pw = (s.width - gap * Double(n + 1)) / Double(n)
            for k in 0..<n {
                let x0 = -w + gap + Double(k) * (pw + gap)
                out.append((rect(x0, py0, x0 + pw, py1), mattress, mattress + 0.12))
            }
            return out
        case .table:
            let top = 0.04
            var out: [(polygon: [Vec2], y0: Double, y1: Double)] = [(outline(s), h - top, h)]
            if s.outline == .round {
                let r = 0.06
                out.append((rect(-r, -r, r, r), 0, h - top))
            } else {
                let leg = 0.05, i = 0.06
                for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                    let x = sx * (w - i), y = sy * (d - i)
                    out.append((rect(x - leg / 2, y - leg / 2, x + leg / 2, y + leg / 2), 0, h - top))
                }
            }
            return out
        case .chair:
            let seatH = min(0.47, h * 0.55), back = min(0.08, s.depth * 0.2)
            if s.outline == .round {
                return [(outline(s), seatH - 0.06, seatH), (rect(-0.04, -0.04, 0.04, 0.04), 0, seatH - 0.06),
                        (rect(-w * 0.7, d - back, w * 0.7, d), seatH, h)]
            }
            return [(rect(-w, -d, w, d - back), seatH - 0.06, seatH), (rect(-w, d - back, w, d), seatH - 0.06, h),
                    (rect(-0.03, -0.03, 0.03, 0.03), 0, seatH - 0.06)]
        }
    }

    /// Sets `furniture` on every sofa, bed, table and chair of a floor.
    @discardableResult
    static func apply(to obstacles: inout [Obstacle], walls: [Wall], rooms: [Room]) -> Int {
        var n = 0
        for i in obstacles.indices {
            obstacles[i].furniture = infer(obstacles[i], walls: walls, rooms: rooms, others: obstacles)
            if obstacles[i].furniture != nil { n += 1 }
        }
        return n
    }
}

extension Floor {
    /// A sofa, bed, table or chair's drawing shape: the one saved at scan finish, else worked out now
    /// (floors scanned before 0.15).
    func furnitureShape(_ o: Obstacle) -> FurnitureShape? {
        o.furniture ?? FurnitureShapes.infer(o, walls: walls, rooms: rooms, others: obstacles)
    }

    /// The shape drawn on the plan and built in 3D: the furniture outline for sofas, beds, tables
    /// and chairs, else the traced or RoomPlan outline. RF and measurements keep using `outline`.
    func drawOutline(_ o: Obstacle) -> [Vec2] {
        furnitureShape(o).map(FurnitureShapes.outline) ?? o.outline
    }
}
