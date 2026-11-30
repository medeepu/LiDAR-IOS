import Foundation

// Live scan coverage on the floor plan. The app feeds it LiDAR mesh samples as the scan goes;
// each 25 cm cell counts the samples that landed in it. Counts become a quality level
// (none, low, fair, good) used to colour the live map, the blueprint overlay and the
// mesh points in the camera view, and to work out "% covered" of a target area
// (the blueprint outline, or the outline scanned so far).
//
// GUESS: the hit thresholds are hand-set for a 600k-sample mesh read about once a second.
// [Verify] on device how fast cells turn green when walking at a normal pace.

struct CoverageGrid: Codable, Hashable {
    enum Quality: Int, Codable, Comparable {
        case none = 0, low, fair, good
        static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
    }

    var cellM: Double = 0.25
    /// Plan position of the corner of cell (0, 0).
    var origin = Vec2(0, 0)
    var cols = 0
    var rows = 0
    var hits: [UInt16] = []

    var fairHits: UInt16 = 4
    var goodHits: UInt16 = 14

    init(cellM: Double = 0.25) { self.cellM = cellM }

    func quality(hits h: UInt16) -> Quality {
        h == 0 ? .none : (h < fairHits ? .low : (h < goodHits ? .fair : .good))
    }

    func cellIndex(_ p: Vec2) -> (Int, Int)? {
        guard cols > 0 else { return nil }
        let i = Int(((p.x - origin.x) / cellM).rounded(.down)), j = Int(((p.y - origin.y) / cellM).rounded(.down))
        return (i >= 0 && j >= 0 && i < cols && j < rows) ? (i, j) : nil
    }

    func center(_ i: Int, _ j: Int) -> Vec2 {
        Vec2(origin.x + (Double(i) + 0.5) * cellM, origin.y + (Double(j) + 0.5) * cellM)
    }

    func quality(at p: Vec2) -> Quality {
        guard let (i, j) = cellIndex(p) else { return .none }
        return quality(hits: hits[j * cols + i])
    }

    /// Grows the grid (in 2 m steps) so it covers p.
    mutating func ensure(_ p: Vec2) {
        if cols == 0 {
            let pad = 4.0
            origin = Vec2(((p.x - pad) / cellM).rounded(.down) * cellM, ((p.y - pad) / cellM).rounded(.down) * cellM)
            cols = Int(2 * pad / cellM); rows = cols
            hits = Array(repeating: 0, count: cols * rows)
        }
        guard cellIndex(p) == nil else { return }
        let step = Int(2.0 / cellM)
        var addL = 0, addR = 0, addB = 0, addT = 0
        let i = Int(((p.x - origin.x) / cellM).rounded(.down)), j = Int(((p.y - origin.y) / cellM).rounded(.down))
        if i < 0 { addL = ((-i + step - 1) / step) * step }
        if i >= cols { addR = ((i - cols + step) / step) * step }
        if j < 0 { addB = ((-j + step - 1) / step) * step }
        if j >= rows { addT = ((j - rows + step) / step) * step }
        let nc = cols + addL + addR, nr = rows + addB + addT
        var n = Array(repeating: UInt16(0), count: nc * nr)
        for jj in 0..<rows { for ii in 0..<cols { n[(jj + addB) * nc + ii + addL] = hits[jj * cols + ii] } }
        origin = Vec2(origin.x - Double(addL) * cellM, origin.y - Double(addB) * cellM)
        cols = nc; rows = nr; hits = n
    }

    /// Counts one sample at plan point p.
    mutating func add(_ p: Vec2, weight: UInt16 = 1) {
        ensure(p)
        guard let (i, j) = cellIndex(p) else { return }
        let k = j * cols + i
        hits[k] = hits[k] > UInt16.max - weight ? UInt16.max : hits[k] + weight
    }

    mutating func add(_ points: [Vec2]) { for p in points { add(p) } }

    /// Share of the cells inside `polygon` at or above `minQuality` (0...1).
    func fraction(inside polygon: [Vec2], minQuality: Quality = .fair) -> Double {
        guard polygon.count >= 3, let b = Bounds2D(points: polygon) else { return 0 }
        var total = 0, covered = 0
        var y = (b.min.y / cellM).rounded(.down) * cellM + cellM / 2
        while y < b.max.y {
            var x = (b.min.x / cellM).rounded(.down) * cellM + cellM / 2
            while x < b.max.x {
                let p = Vec2(x, y)
                if pointInPolygon(p, polygon) {
                    total += 1
                    if quality(at: p) >= minQuality { covered += 1 }
                }
                x += cellM
            }
            y += cellM
        }
        return total == 0 ? 0 : Double(covered) / Double(total)
    }

    /// Cells at or above a quality, for drawing.
    func cells(minQuality: Quality = .low) -> [(center: Vec2, quality: Quality)] {
        var out: [(center: Vec2, quality: Quality)] = []
        for j in 0..<rows {
            for i in 0..<cols {
                let q = quality(hits: hits[j * cols + i])
                if q >= minQuality && q != .none { out.append((center: center(i, j), quality: q)) }
            }
        }
        return out
    }

    /// Hex colour for a quality level (shared by the plan, live map and camera overlay).
    static func hex(_ q: Quality) -> String {
        switch q {
        case .none: return "#5E5E66"
        case .low: return "#FF6B6B"
        case .fair: return "#F2B04A"
        case .good: return "#47D6A0"
        }
    }
}

/// What the scan HUD shows as progress: coverage of the target area blended with the checklist.
enum ScanProgress {
    static func overall(coverage: Double, checklist: Double, mode: ScanMode) -> Double {
        switch mode {
        case .fromScratch: return 0.5 * coverage + 0.5 * checklist
        case .blueprintAssisted: return 0.7 * coverage + 0.3 * checklist
        }
    }
}
