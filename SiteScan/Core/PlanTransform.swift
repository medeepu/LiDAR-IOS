import Foundation

// Moving a scan's results from one coordinate frame into another.
//
// Every AR session starts with its own origin. A re-scan of a floor that couldn't line up with
// the floor's saved map (FloorMapStore) lands in a new frame, and WallFit works out the move that
// puts it back onto the floor's existing plan. PlanTransform is that move, and ScanContent is
// everything a scan produces that has to move with it.

/// A rigid move of the floor plan: rotate counter-clockwise about the plan origin by
/// `rotationRad`, then shift by `offset`. World points (ARKit, y up) move with it, using
/// plan = (x, -z), and their heights shift by `dy`.
struct PlanTransform: Codable, Hashable {
    var rotationRad: Double = 0
    var offset = Vec2(0, 0)
    var dy: Double = 0

    static let identity = PlanTransform()

    var rotationDeg: Double { rotationRad * 180 / .pi }
    var isIdentity: Bool { rotationRad == 0 && offset.x == 0 && offset.y == 0 && dy == 0 }

    func apply(_ p: Vec2) -> Vec2 {
        let c = cos(rotationRad), s = sin(rotationRad)
        return Vec2(c * p.x - s * p.y + offset.x, s * p.x + c * p.y + offset.y)
    }

    /// A direction (no shift).
    func rotate(_ v: Vec2) -> Vec2 {
        let c = cos(rotationRad), s = sin(rotationRad)
        return Vec2(c * v.x - s * v.y, s * v.x + c * v.y)
    }

    func apply(_ w: Vec3) -> Vec3 {
        let q = apply(w.plan)
        return Vec3(q.x, w.y + dy, -q.y)
    }

    /// A heading in plan radians (counter-clockwise from +x).
    func apply(headingRad h: Double) -> Double { h + rotationRad }

    /// This move followed by `next`.
    func then(_ next: PlanTransform) -> PlanTransform {
        PlanTransform(rotationRad: rotationRad + next.rotationRad, offset: next.apply(offset), dy: dy + next.dy)
    }

    var inverse: PlanTransform {
        let r = PlanTransform(rotationRad: -rotationRad)
        let o = r.apply(offset)
        return PlanTransform(rotationRad: -rotationRad, offset: Vec2(-o.x, -o.y), dy: -dy)
    }

    /// Short text for summaries and evidence records.
    var summary: String {
        String(format: "turned %.1f°, moved %.2f m", rotationDeg, offset.length)
    }
}

/// What one scan produced, in the scan session's coordinates, before it is merged into the floor.
struct ScanContent {
    var walls: [Wall] = []
    var openings: [Opening] = []
    var obstacles: [Obstacle] = []
    var rooms: [Room] = []
    var floorWorldY: Double = 0
    var evidence: [EvidenceItem] = []
    var devices: [DetectedDevice] = []
    var coverage: CoverageGrid?
    /// The blueprint, when this scan aligned it (its alignment is in the scan's coordinates).
    var underlay: BlueprintUnderlay?

    /// Moves everything by `t`.
    mutating func move(by t: PlanTransform) {
        guard !t.isIdentity else { return }
        for i in walls.indices {
            walls[i].start = t.apply(walls[i].start)
            walls[i].end = t.apply(walls[i].end)
        }
        // Openings keep their offset along their wall, which moves rigidly with them.
        for i in openings.indices { openings[i].center = t.apply(openings[i].center) }
        for i in obstacles.indices {
            obstacles[i].polygon = obstacles[i].polygon.map(t.apply)
            obstacles[i].footprint = obstacles[i].footprint?.map(t.apply)
        }
        for i in rooms.indices { rooms[i].polygon = rooms[i].polygon.map(t.apply) }
        floorWorldY += t.dy
        for i in evidence.indices {
            evidence[i].cameraPosition = evidence[i].cameraPosition.map(t.apply)
            evidence[i].cameraHeadingRad = evidence[i].cameraHeadingRad.map { t.apply(headingRad: $0) }
        }
        for i in devices.indices {
            devices[i].position = t.apply(devices[i].position)
            devices[i].worldPosition = devices[i].worldPosition.map(t.apply)
        }
        coverage = coverage.map { $0.moved(by: t) }
        if var u = underlay {
            u.alignment = u.alignment.map { $0.moved(by: t) }
            u.alignPlanPoints = u.alignPlanPoints?.map(t.apply)
            underlay = u
        }
    }
}

extension Similarity2D {
    /// The same image placement after the plan is moved by `t`.
    func moved(by t: PlanTransform) -> Similarity2D {
        let shifted = t.apply(Vec2(tx, ty))
        return Similarity2D(scale: scale, rotation: rotation + t.rotationRad, tx: shifted.x, ty: shifted.y)
    }
}

extension CoverageGrid {
    /// The grid resampled after moving it by `t`: each new cell takes the hits of the old cell
    /// under its centre.
    func moved(by t: PlanTransform) -> CoverageGrid {
        guard cols > 0, rows > 0, !t.isIdentity else { return self }
        var out = CoverageGrid(cellM: cellM)
        out.fairHits = fairHits
        out.goodHits = goodHits
        // Cover the moved corners, then pull each cell from where it came from.
        let corners = [Vec2(origin.x, origin.y), Vec2(origin.x + Double(cols) * cellM, origin.y),
                       Vec2(origin.x, origin.y + Double(rows) * cellM),
                       Vec2(origin.x + Double(cols) * cellM, origin.y + Double(rows) * cellM)].map(t.apply)
        for c in corners { out.ensure(c) }
        let back = t.inverse
        for j in 0..<out.rows {
            for i in 0..<out.cols {
                let src = back.apply(out.center(i, j))
                guard let (si, sj) = cellIndex(src) else { continue }
                out.hits[j * out.cols + i] = hits[sj * cols + si]
            }
        }
        return out
    }
}

extension MeshSample {
    func moved(by t: PlanTransform) -> MeshSample { MeshSample(p: t.apply(p), cls: cls) }
}
