import Foundation

// Lines up a new scan's walls with a floor's existing walls, in 2D.
//
// Used when a re-scan couldn't relocalise into the floor's saved ARKit map (no map yet, the
// lights or furniture changed, or the surveyor skipped lining up). Without it, the new scan sits
// in its own coordinates and anything matched "by position" between the two scans (materials,
// measured thickness, devices) is matched against the wrong place.
//
// Method: candidate moves from pairs of long walls (one new, one old; two directions each),
// refined by iterative closest point on points sampled along the walls, scored by the share of
// new wall length that lies on a parallel old wall. A floor that looks the same turned around
// (a plain rectangle, say) gives two equally good answers; that is reported as ambiguous and the
// scan is not moved, because a confident wrong answer is worse than none.
//
// Cost: a few hundred candidate scores over at most ~600 sample points, then a short refinement
// of the best few. Tens of milliseconds on a phone, run once per scan, in the background.

enum WallFit {
    struct Options {
        /// Spacing of the points sampled along the new walls.
        var stepM = 0.25
        /// Most sample points used (the step grows on very large floors).
        var maxPoints = 600
        /// A point counts as matched within this distance of a parallel old wall.
        var inlierM = 0.15
        /// Walls within this angle count as parallel.
        var angleTolDeg = 10.0
        /// Long walls used to make candidate moves, per side.
        var candidateWalls = 14
        /// Accept when at least this share of the new wall length matches...
        var minScore = 0.5
        /// ...and at least this much wall length matches.
        var minMatchedM = 6.0
        /// Ambiguous when a clearly different move scores at least this share of the best.
        var ambiguity = 0.85
    }

    struct Result: Hashable {
        var transform: PlanTransform
        /// Share of new wall length on a parallel old wall (0...1).
        var score: Double
        /// Wall length matched, metres.
        var matchedM: Double
    }

    enum Outcome: Hashable {
        case fitted(Result)
        /// Two clearly different moves fit about as well (a symmetric floor).
        case ambiguous(best: Result, runnerUp: Result)
        /// Nothing fits well enough (a different floor, or too little was re-scanned).
        case poor(best: Result?)
    }

    private struct Sample { var p: Vec2; var dir: Vec2 }
    private struct Line { var a: Vec2; var b: Vec2; var dir: Vec2; var len: Double }

    static func fit(new: [Wall], old: [Wall], options o: Options = .init()) -> Outcome {
        let newLines = lines(new), oldLines = lines(old)
        guard !newLines.isEmpty, !oldLines.isEmpty else { return .poor(best: nil) }
        let total = newLines.reduce(0) { $0 + $1.len }
        let step = max(o.stepM, total / Double(o.maxPoints))
        let samples = sample(newLines, step: step)
        let cosTol = cos(o.angleTolDeg * .pi / 180)

        // Candidates: identity, plus each pairing of long walls in both directions.
        var cands: [PlanTransform] = [.identity]
        let longNew = newLines.sorted { $0.len > $1.len }.prefix(o.candidateWalls)
        let longOld = oldLines.sorted { $0.len > $1.len }.prefix(o.candidateWalls)
        for n in longNew {
            for w in longOld {
                let ratio = n.len / w.len
                guard ratio > 0.4, ratio < 2.5 else { continue }
                let base = atan2(w.dir.y, w.dir.x) - atan2(n.dir.y, n.dir.x)
                for flip in [0.0, Double.pi] {
                    var t = PlanTransform(rotationRad: normalise(base + flip))
                    let mid = t.apply((n.a + n.b) * 0.5)
                    t.offset = (w.a + w.b) * 0.5 - mid
                    cands.append(t)
                }
            }
        }

        // Quick score for every candidate, then refine the best few.
        let quick = cands.map { (t: $0, s: score($0, samples, oldLines, step: step, inlier: o.inlierM * 3, cosTol: cosTol)) }
            .sorted { $0.s.score > $1.s.score }
        var refined: [Result] = []
        for c in quick.prefix(8) where c.s.score > 0.1 {
            let t = refine(c.t, samples, oldLines, cosTol: cosTol)
            let s = score(t, samples, oldLines, step: step, inlier: o.inlierM, cosTol: cosTol)
            refined.append(Result(transform: t, score: s.score, matchedM: s.matched))
        }
        refined.sort { $0.score > $1.score }
        guard let best = refined.first else { return .poor(best: nil) }
        guard best.score >= o.minScore, best.matchedM >= o.minMatchedM else { return .poor(best: best) }
        if let other = refined.dropFirst().first(where: { distinct($0.transform, best.transform) }),
           other.score >= best.score * o.ambiguity {
            return .ambiguous(best: best, runnerUp: other)
        }
        return .fitted(best)
    }

    // MARK: Pieces

    private static func lines(_ walls: [Wall]) -> [Line] {
        walls.compactMap { w in
            let d = w.end - w.start
            let len = d.length
            guard len >= 0.5 else { return nil }
            return Line(a: w.start, b: w.end, dir: d * (1 / len), len: len)
        }
    }

    private static func sample(_ lines: [Line], step: Double) -> [Sample] {
        var out: [Sample] = []
        for l in lines {
            let n = max(1, Int((l.len / step).rounded()))
            for k in 0..<n {
                let f = (Double(k) + 0.5) / Double(n)
                out.append(Sample(p: l.a + (l.b - l.a) * f, dir: l.dir))
            }
        }
        return out
    }

    /// Nearest point on a parallel old wall to `p` with direction `d`, and its distance.
    private static func nearest(_ p: Vec2, _ d: Vec2, _ lines: [Line], cosTol: Double) -> (q: Vec2, dist: Double)? {
        var best: (Vec2, Double)?
        for l in lines {
            guard abs(l.dir.dot(d)) >= cosTol else { continue }
            let t = max(0, min(l.len, (p - l.a).dot(l.dir)))
            let q = l.a + l.dir * t
            let dist = p.distance(to: q)
            if best == nil || dist < best!.1 { best = (q, dist) }
        }
        return best
    }

    private static func score(_ t: PlanTransform, _ samples: [Sample], _ lines: [Line], step: Double, inlier: Double,
                              cosTol: Double) -> (score: Double, matched: Double) {
        guard !samples.isEmpty else { return (0, 0) }
        var hit = 0
        for s in samples {
            if let n = nearest(t.apply(s.p), t.rotate(s.dir), lines, cosTol: cosTol), n.dist <= inlier { hit += 1 }
        }
        return (Double(hit) / Double(samples.count), Double(hit) * step)
    }

    /// Iterative closest point with a shrinking match radius; each step is a least-squares rigid fit.
    private static func refine(_ start: PlanTransform, _ samples: [Sample], _ lines: [Line], cosTol: Double) -> PlanTransform {
        var t = start
        for radius in [0.8, 0.6, 0.45, 0.35, 0.3, 0.25, 0.2, 0.2, 0.15, 0.15] {
            var src: [Vec2] = [], dst: [Vec2] = []
            for s in samples {
                let p = t.apply(s.p)
                guard let n = nearest(p, t.rotate(s.dir), lines, cosTol: cosTol), n.dist <= radius else { continue }
                src.append(p); dst.append(n.q)
            }
            guard src.count >= 6, let step = rigidFit(src, dst) else { break }
            t = t.then(step)
            if abs(step.rotationRad) < 1e-5 && step.offset.length < 1e-4 { break }
        }
        return t
    }

    /// Least-squares rotation and shift taking `a` onto `b` (2D Kabsch).
    static func rigidFit(_ a: [Vec2], _ b: [Vec2]) -> PlanTransform? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        let n = Double(a.count)
        let ca = a.reduce(Vec2(0, 0), +) * (1 / n), cb = b.reduce(Vec2(0, 0), +) * (1 / n)
        var sxx = 0.0, sxy = 0.0
        for i in a.indices {
            let p = a[i] - ca, q = b[i] - cb
            sxx += p.x * q.x + p.y * q.y
            sxy += p.x * q.y - p.y * q.x
        }
        let theta = atan2(sxy, sxx)
        var t = PlanTransform(rotationRad: theta)
        t.offset = cb - t.apply(ca)
        return t
    }

    private static func distinct(_ a: PlanTransform, _ b: PlanTransform) -> Bool {
        abs(normalise(a.rotationRad - b.rotationRad)) > 3 * .pi / 180 || a.offset.distance(to: b.offset) > 0.3
    }

    static func normalise(_ r: Double) -> Double {
        var x = r
        while x > .pi { x -= 2 * .pi }
        while x <= -.pi { x += 2 * .pi }
        return x
    }
}

/// How a finished scan relates to the floor's existing plan, decided before anything is carried
/// over from the old scan.
enum ScanAlignment: Hashable {
    /// The floor had no plan yet: this scan sets its coordinates.
    case firstScan
    /// The scan lined up with the floor's saved map, so it is already in the floor's coordinates.
    case sameFrame
    /// Lined up by fitting its walls onto the old ones; the scan was moved by this transform.
    case wallFit(PlanTransform, score: Double)
    /// Couldn't be lined up: the scan replaces the plan in its own coordinates and nothing is
    /// matched by position.
    case notAligned(reason: String)

    /// Old materials, thickness and device decisions can be matched by position.
    var carriesOver: Bool {
        if case .notAligned = self { return false }
        return true
    }

    /// The transform to apply to the new scan, if any.
    var transform: PlanTransform? {
        if case .wallFit(let t, _) = self { return t }
        return nil
    }

    /// The scan's own map describes the floor's coordinates afterwards (so it should replace
    /// the floor's saved map). After a wall fit the old map still does, so it is kept.
    var newMapMatchesFloor: Bool {
        if case .wallFit = self { return false }
        return true
    }

    /// Decides from the new walls, the floor as it was, and whether the session lined up with
    /// the floor's saved map.
    static func decide(newWalls: [Wall], old: Floor, inFloorFrame: Bool, options: WallFit.Options = .init()) -> ScanAlignment {
        guard old.hasGeometry else { return .firstScan }
        if inFloorFrame { return .sameFrame }
        switch WallFit.fit(new: newWalls, old: old.walls, options: options) {
        case .fitted(let r):
            return .wallFit(r.transform, score: r.score)
        case .ambiguous:
            return .notAligned(reason: "the floor looks the same in more than one position (a symmetric layout)")
        case .poor(let best):
            if let best {
                return .notAligned(reason: "only \(Int((best.score * 100).rounded()))% of the new walls matched the old plan")
            }
            return .notAligned(reason: "too few walls to compare")
        }
    }

    /// One sentence for the scan summary.
    var summary: String {
        switch self {
        case .firstScan:
            return ""
        case .sameFrame:
            return " Lined up with the floor's saved map, so materials, thickness and device decisions carried over."
        case .wallFit(let t, let score):
            return " Lined up with the previous plan by matching walls (\(Int((score * 100).rounded()))% matched, \(t.summary)), so materials, thickness and device decisions carried over."
        case .notAligned(let reason):
            return " Couldn't line this scan up with the previous plan (\(reason)), so nothing was carried over by position. APs placed before may not line up: check them on the plan."
        }
    }
}
