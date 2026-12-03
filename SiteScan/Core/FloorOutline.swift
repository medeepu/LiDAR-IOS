import Foundation

// Stitches a floor's rooms and walls into one building outline, and checks the
// scan for gaps. Works on a raster: rooms and walls are painted into a grid,
// small gaps are closed (morphological closing), holes are filled, and the outer
// boundary is traced and simplified. Foundation only.
//
// GUESS: the 0.35 m closing radius bridges the gap between rooms scanned
// separately (wall thickness plus scan drift) without merging separate buildings.

struct FloorOutline: Hashable {
    /// Outer boundary in plan metres, counter-clockwise. Empty when nothing was scanned.
    var polygon: [Vec2]
    var areaM2: Double
    var perimeterM: Double
    /// Wall ends that touch no other wall: likely gaps in the scan.
    var openEnds: [Vec2]
    /// Walls lying on the outline (facade walls).
    var exteriorWallIds: Set<String>
    /// Separate scanned areas that did not join up (1 when the floor is one piece).
    var components: Int

    var isClosed: Bool { openEnds.isEmpty && components <= 1 && polygon.count >= 3 }
}

enum FloorOutlineBuilder {
    struct Options {
        var closingRadiusM = 0.35
        var maxCells = 400_000
        var minCellM = 0.08
        var endpointToleranceM = 0.30
        var simplifyToleranceM = 0.12
    }

    static func build(floor: Floor, options: Options = .init()) -> FloorOutline {
        let empty = FloorOutline(polygon: [], areaM2: 0, perimeterM: 0, openEnds: [], exteriorWallIds: [], components: 0)
        let pts = floor.walls.flatMap { [$0.start, $0.end] } + floor.rooms.flatMap { $0.polygon }
        guard let b = Bounds2D(points: pts), b.width > 0.2 || b.height > 0.2 else { return empty }

        // Grid
        let margin = options.closingRadiusM * 2 + 0.5
        let minX = b.min.x - margin, minY = b.min.y - margin
        let spanX = b.width + 2 * margin, spanY = b.height + 2 * margin
        let cell = max(options.minCellM, (spanX * spanY / Double(options.maxCells)).squareRoot())
        let w = Int(ceil(spanX / cell)), h = Int(ceil(spanY / cell))
        var grid = [UInt8](repeating: 0, count: w * h)

        func center(_ i: Int, _ j: Int) -> Vec2 { Vec2(minX + (Double(i) + 0.5) * cell, minY + (Double(j) + 0.5) * cell) }
        func cellRange(_ lo: Double, _ hi: Double, origin: Double, count: Int) -> ClosedRange<Int> {
            let a = max(0, Int(((lo - origin) / cell).rounded(.down)))
            let z = min(count - 1, Int(((hi - origin) / cell).rounded(.down)))
            return a...max(a, z)
        }

        // Rooms
        for room in floor.rooms where room.polygon.count >= 3 {
            guard let rb = Bounds2D(points: room.polygon) else { continue }
            for j in cellRange(rb.min.y, rb.max.y, origin: minY, count: h) {
                for i in cellRange(rb.min.x, rb.max.x, origin: minX, count: w) where pointInPolygon(center(i, j), room.polygon) {
                    grid[j * w + i] = 1
                }
            }
        }
        // Walls, painted at their thickness (at least one cell)
        for wall in floor.walls {
            let half = max(wall.thicknessM / 2, cell * 0.75)
            let seg = wall.segment
            let lo = Vec2(min(seg.a.x, seg.b.x) - half, min(seg.a.y, seg.b.y) - half)
            let hi = Vec2(max(seg.a.x, seg.b.x) + half, max(seg.a.y, seg.b.y) + half)
            for j in cellRange(lo.y, hi.y, origin: minY, count: h) {
                for i in cellRange(lo.x, hi.x, origin: minX, count: w) where seg.distance(to: center(i, j)) <= half {
                    grid[j * w + i] = 1
                }
            }
        }

        // Close small gaps, then fill holes.
        let r = max(1, Int(ceil(options.closingRadiusM / cell)))
        grid = dilate(grid, w: w, h: h, r: r)
        grid = erode(grid, w: w, h: h, r: r)
        grid = fillHoles(grid, w: w, h: h)

        // Components: keep the largest for the outline, count the rest.
        let (labels, sizes) = label(grid, w: w, h: h)
        guard let biggest = sizes.indices.max(by: { sizes[$0] < sizes[$1] }), sizes[biggest] > 0 else { return empty }
        let significant = sizes.filter { Double($0) * cell * cell >= 2.0 }.count   // ignore specks under 2 m²
        let mask = labels.map { $0 == Int32(biggest + 1) }

        let contour = traceBoundary(mask, w: w, h: h)
        var poly = contour.map { center($0.0, $0.1) }
        poly = simplifyClosed(poly, tolerance: max(options.simplifyToleranceM, cell * 1.5))
        if polygonArea(poly) < 0 { poly.reverse() }

        var perimeter = 0.0
        for k in poly.indices { perimeter += poly[k].distance(to: poly[(k + 1) % poly.count]) }

        // Gaps: wall ends that touch no other wall.
        var openEnds: [Vec2] = []
        for wall in floor.walls {
            for end in [wall.start, wall.end] {
                let touches = floor.walls.contains { o in
                    guard o.id != wall.id else { return false }
                    if let g = o.pairGroup, g == wall.pairGroup { return false }   // other face of the same wall
                    return o.segment.distance(to: end) <= options.endpointToleranceM + o.thicknessM / 2
                }
                if !touches { openEnds.append(end) }
            }
        }

        // Exterior walls: midpoint close to the outline, and roughly parallel to it.
        var exterior: Set<String> = []
        if poly.count >= 3 {
            let edges = poly.indices.map { Segment(a: poly[$0], b: poly[($0 + 1) % poly.count]) }
            for wall in floor.walls {
                let mid = wall.segment.midpoint
                let tol = max(0.45, wall.thicknessM + 0.25)
                if let e = edges.min(by: { $0.distance(to: mid) < $1.distance(to: mid) }),
                   e.distance(to: mid) <= tol,
                   abs(e.direction.dot(wall.segment.direction)) > 0.9 {
                    exterior.insert(wall.id)
                }
            }
        }

        return FloorOutline(polygon: poly, areaM2: abs(polygonArea(poly)), perimeterM: perimeter,
                            openEnds: openEnds, exteriorWallIds: exterior, components: max(1, significant))
    }

    // MARK: Raster helpers

    static func dilate(_ g: [UInt8], w: Int, h: Int, r: Int) -> [UInt8] {
        // Separable square structuring element: rows then columns. Each pass keeps a running
        // count of set cells in the window, so the cost is one add and one subtract per cell
        // whatever the radius (the old loop rescanned 2r+1 cells for every cell).
        var tmp = [UInt8](repeating: 0, count: g.count)
        g.withUnsafeBufferPointer { src in
            tmp.withUnsafeMutableBufferPointer { dst in
                for j in 0..<h {
                    let row = j * w
                    var count = 0
                    for k in 0..<min(w, r + 1) where src[row + k] != 0 { count += 1 }
                    for i in 0..<w {
                        if count > 0 { dst[row + i] = 1 }
                        let add = i + r + 1, drop = i - r
                        if add < w, src[row + add] != 0 { count += 1 }
                        if drop >= 0, src[row + drop] != 0 { count -= 1 }
                    }
                }
            }
        }
        var out = [UInt8](repeating: 0, count: g.count)
        tmp.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for i in 0..<w {
                    var count = 0
                    for k in 0..<min(h, r + 1) where src[k * w + i] != 0 { count += 1 }
                    for j in 0..<h {
                        if count > 0 { dst[j * w + i] = 1 }
                        let add = j + r + 1, drop = j - r
                        if add < h, src[add * w + i] != 0 { count += 1 }
                        if drop >= 0, src[drop * w + i] != 0 { count -= 1 }
                    }
                }
            }
        }
        return out
    }

    static func erode(_ g: [UInt8], w: Int, h: Int, r: Int) -> [UInt8] {
        let inv = g.map { $0 == 0 ? UInt8(1) : 0 }
        return dilate(inv, w: w, h: h, r: r).map { $0 == 0 ? UInt8(1) : 0 }
    }

    /// Marks every empty cell not reachable from the border as filled.
    static func fillHoles(_ g: [UInt8], w: Int, h: Int) -> [UInt8] {
        var outside = [Bool](repeating: false, count: g.count)
        var stack: [Int] = []
        for i in 0..<w { stack.append(i); stack.append((h - 1) * w + i) }
        for j in 0..<h { stack.append(j * w); stack.append(j * w + w - 1) }
        while let idx = stack.popLast() {
            if outside[idx] || g[idx] != 0 { continue }
            outside[idx] = true
            let i = idx % w, j = idx / w
            if i > 0 { stack.append(idx - 1) }
            if i < w - 1 { stack.append(idx + 1) }
            if j > 0 { stack.append(idx - w) }
            if j < h - 1 { stack.append(idx + w) }
        }
        return outside.map { $0 ? UInt8(0) : 1 }
    }

    /// 8-connected component labels (1-based) and component sizes (index = label - 1).
    static func label(_ g: [UInt8], w: Int, h: Int) -> ([Int32], [Int]) {
        var labels = [Int32](repeating: 0, count: g.count)
        var sizes: [Int] = []
        for start in g.indices where g[start] != 0 && labels[start] == 0 {
            let l = Int32(sizes.count + 1)
            var count = 0
            var stack = [start]
            labels[start] = l
            while let idx = stack.popLast() {
                count += 1
                let i = idx % w, j = idx / w
                for dj in -1...1 {
                    for di in -1...1 where di != 0 || dj != 0 {
                        let ni = i + di, nj = j + dj
                        guard ni >= 0, nj >= 0, ni < w, nj < h else { continue }
                        let n = nj * w + ni
                        if g[n] != 0 && labels[n] == 0 { labels[n] = l; stack.append(n) }
                    }
                }
            }
            sizes.append(count)
        }
        return (labels, sizes)
    }

    /// Moore-neighbour tracing of the outer boundary of the region in `mask`.
    static func traceBoundary(_ mask: [Bool], w: Int, h: Int) -> [(Int, Int)] {
        func inside(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < w && j < h && mask[j * w + i] }
        // Clockwise ring (j grows upwards): W, NW, N, NE, E, SE, S, SW.
        let ring: [(Int, Int)] = [(-1, 0), (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1)]
        func ringIndex(_ di: Int, _ dj: Int) -> Int { ring.firstIndex { $0.0 == di && $0.1 == dj } ?? 0 }

        var start: (Int, Int)?
        outer: for j in 0..<h {
            for i in 0..<w where mask[j * w + i] { start = (i, j); break outer }
        }
        guard let s = start else { return [] }

        var contour = [s]
        var p = s
        var bIdx = 0                 // backtrack cell is west of the start (outside by scan order)
        let limit = 4 * w * h
        for _ in 0..<limit {
            var moved = false
            for k in 1...8 {
                let idx = (bIdx + k) % 8
                let c = (p.0 + ring[idx].0, p.1 + ring[idx].1)
                if inside(c.0, c.1) {
                    let prevOff = ring[(idx + 7) % 8]
                    let prev = (p.0 + prevOff.0, p.1 + prevOff.1)
                    p = c
                    bIdx = ringIndex(prev.0 - c.0, prev.1 - c.1)
                    moved = true
                    break
                }
            }
            if !moved { break }                       // single isolated cell
            // Back at the start: the outer boundary is closed. (Stopping on the first return can
            // cut off a one-cell pinch at the start cell; the closing step makes those rare.)
            if p == s { break }
            contour.append(p)
        }
        return contour
    }

    /// Douglas-Peucker for a closed ring.
    static func simplifyClosed(_ pts: [Vec2], tolerance: Double) -> [Vec2] {
        guard pts.count > 4 else { return pts }
        // Split at the point farthest from pts[0].
        let far = pts.indices.max { pts[$0].distance(to: pts[0]) < pts[$1].distance(to: pts[0]) } ?? pts.count / 2
        let a = Array(pts[0...far])
        let b = Array(pts[far...]) + [pts[0]]
        let sa = douglasPeucker(a, tolerance)
        let sb = douglasPeucker(b, tolerance)
        var out = Array(sa.dropLast()) + Array(sb.dropLast())
        // Drop nearly collinear vertices.
        var changed = true
        while changed && out.count > 3 {
            changed = false
            for k in out.indices {
                let p = out[(k + out.count - 1) % out.count], q = out[k], r = out[(k + 1) % out.count]
                if Segment(a: p, b: r).distance(to: q) < tolerance * 0.5 {
                    out.remove(at: k); changed = true; break
                }
            }
        }
        return out
    }

    static func douglasPeucker(_ pts: [Vec2], _ tol: Double) -> [Vec2] {
        guard pts.count > 2 else { return pts }
        let seg = Segment(a: pts[0], b: pts[pts.count - 1])
        var maxD = 0.0, idx = 0
        for k in 1..<(pts.count - 1) {
            let d = seg.distance(to: pts[k])
            if d > maxD { maxD = d; idx = k }
        }
        if maxD <= tol { return [pts[0], pts[pts.count - 1]] }
        let left = douglasPeucker(Array(pts[0...idx]), tol)
        let right = douglasPeucker(Array(pts[idx...]), tol)
        return Array(left.dropLast()) + right
    }
}

/// Even-odd point in polygon test.
func pointInPolygon(_ p: Vec2, _ poly: [Vec2]) -> Bool {
    guard poly.count >= 3 else { return false }
    var inside = false
    var j = poly.count - 1
    for i in poly.indices {
        let a = poly[i], b = poly[j]
        if (a.y > p.y) != (b.y > p.y) {
            let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
            if p.x < x { inside.toggle() }
        }
        j = i
    }
    return inside
}

/// Convex hull (Andrew's monotone chain), counter-clockwise.
func convexHull(_ points: [Vec2]) -> [Vec2] {
    let pts = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    guard pts.count >= 3 else { return pts }
    func cross(_ o: Vec2, _ a: Vec2, _ b: Vec2) -> Double { (a - o).cross(b - o) }
    var lower: [Vec2] = []
    for p in pts {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
        lower.append(p)
    }
    var upper: [Vec2] = []
    for p in pts.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
        upper.append(p)
    }
    return Array(lower.dropLast()) + Array(upper.dropLast())
}
