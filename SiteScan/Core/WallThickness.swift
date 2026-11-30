import Foundation

// Wall thickness estimation.
//
// RoomPlan reports every wall as a zero-thickness plane, one per room face.
// When two rooms are scanned in the same session, a shared wall shows up as two
// parallel faces a few centimetres apart. Pairing those faces gives a measured
// thickness. Where only one face was seen, the surveyor can measure a door or
// window reveal in AR (see RevealMeasurement), or the material default is used.

struct ThicknessPairingOptions {
    /// Max angle between faces to count as parallel.
    var maxAngleDegrees: Double = 4
    /// Plausible wall thickness range.
    var minThicknessM: Double = 0.04
    var maxThicknessM: Double = 0.60
    /// Faces must overlap along their length by at least this much...
    var minOverlapM: Double = 0.30
    /// ...and by this fraction of the shorter face.
    var minOverlapFraction: Double = 0.30
    /// A partner face covered by at least this fraction is merged away; otherwise it is kept and grouped.
    var absorbFraction: Double = 0.70
}

struct ThicknessPairingResult {
    var walls: [Wall]
    var pairsFound: Int
    var removedFaceIds: [String]
}

enum WallThicknessEstimator {

    /// Finds pairs of parallel faces and turns each pair into one wall with a measured thickness.
    /// The longer face of each pair is moved to the wall's centreline. Shorter faces that are
    /// mostly covered are removed; partly covered ones are kept and tagged with a shared
    /// `pairGroup` so the AP analysis does not count the same wall twice.
    static func pairFaces(_ input: [Wall], options: ThicknessPairingOptions = .init()) -> ThicknessPairingResult {
        let maxSin = sin(options.maxAngleDegrees * .pi / 180)

        struct Candidate {
            var long: Int
            var short: Int
            var separation: Double      // signed, from long face toward short face (left positive)
            var overlap: Double
        }

        var candidates: [Candidate] = []
        for i in input.indices {
            for j in input.indices where j > i {
                let wi = input[i], wj = input[j]
                guard wi.length > 0.05, wj.length > 0.05 else { continue }
                let di = wi.segment.direction, dj = wj.segment.direction
                guard abs(di.cross(dj)) <= maxSin else { continue }

                let (li, si) = wi.length >= wj.length ? (i, j) : (j, i)
                let long = input[li].segment, short = input[si].segment

                // Separation: distance of the short face's midpoint from the long face's line.
                let sep = long.signedLineDistance(to: short.midpoint)
                guard abs(sep) >= options.minThicknessM, abs(sep) <= options.maxThicknessM else { continue }

                // Overlap of the short face's projection onto the long face.
                let d = long.direction
                let la = 0.0, lb = long.length
                var sa = (short.a - long.a).dot(d), sb = (short.b - long.a).dot(d)
                if sa > sb { swap(&sa, &sb) }
                let overlap = min(lb, sb) - max(la, sa)
                let shorter = min(long.length, short.length)
                guard overlap >= options.minOverlapM, overlap >= options.minOverlapFraction * shorter else { continue }

                candidates.append(Candidate(long: li, short: si, separation: sep, overlap: overlap))
            }
        }

        // Each face may be the "short" partner only once (keep its best overlap). A face that is
        // somebody's short partner cannot also absorb others.
        candidates.sort { $0.overlap > $1.overlap }
        var shortTaken = Set<Int>()
        var accepted: [Int: [Candidate]] = [:]   // long index -> partners
        for c in candidates {
            if shortTaken.contains(c.short) || shortTaken.contains(c.long) { continue }
            if accepted[c.short] != nil { continue }
            // Partners of one long face must all sit on the same side, otherwise the
            // "long face" is really a thin wall between two others; skip the ambiguity.
            if let existing = accepted[c.long], let first = existing.first, (first.separation > 0) != (c.separation > 0) {
                continue
            }
            shortTaken.insert(c.short)
            accepted[c.long, default: []].append(c)
        }

        var walls = input
        var removed = Set<Int>()
        for (longIdx, partners) in accepted {
            let totalOverlap = partners.reduce(0) { $0 + $1.overlap }
            let thickness = partners.reduce(0) { $0 + abs($1.separation) * $1.overlap } / totalOverlap
            let mean = partners.reduce(0) { $0 + $1.separation * $1.overlap } / totalOverlap
            let spread = (partners.reduce(0) { $0 + pow(abs($1.separation) - thickness, 2) * $1.overlap } / totalOverlap).squareRoot()

            var w = walls[longIdx]
            // Shift the long face half the thickness toward its partners: that is the centreline.
            let shift = w.segment.direction.perpendicular * (mean / 2)
            w.start = w.start + shift
            w.end = w.end + shift
            w.thicknessM = thickness
            w.thicknessSource = .twoSided
            w.thicknessConfidence = spread < 0.03 ? 0.8 : 0.6
            let group = w.pairGroup ?? "pg-\(w.id)"

            for p in partners {
                let partner = walls[p.short]
                w.sourceIds.append(contentsOf: partner.sourceIds)
                if p.overlap >= options.absorbFraction * partner.length {
                    removed.insert(p.short)
                } else {
                    var kept = partner
                    kept.thicknessM = thickness
                    kept.thicknessSource = .twoSided
                    kept.thicknessConfidence = w.thicknessConfidence - 0.1
                    kept.pairGroup = group
                    walls[p.short] = kept
                    w.pairGroup = group
                }
            }
            walls[longIdx] = w
        }

        let removedIds = removed.map { walls[$0].id }
        let result = walls.enumerated().filter { !removed.contains($0.offset) }.map { $0.element }
        return ThicknessPairingResult(walls: result, pairsFound: accepted.values.reduce(0) { $0 + $1.count }, removedFaceIds: removedIds)
    }

    /// Applies the material's typical thickness to walls whose thickness was never measured.
    static func applyMaterialDefaults(_ walls: inout [Wall], library: MaterialLibrary) {
        for i in walls.indices where walls[i].thicknessSource == .materialDefault {
            walls[i].thicknessM = library.material(walls[i].materialId).typicalThicknessM
            walls[i].thicknessConfidence = walls[i].materialSource == .confirmed ? 0.3 : 0.15
        }
    }
}

/// Thickness from two taps on opposite faces of a door or window reveal.
enum RevealMeasurement {
    struct Result {
        var wallId: String
        var thicknessM: Double
        var angleErrorDegrees: Double
    }

    /// Finds the wall the reveal belongs to and measures the gap along its normal.
    /// p1 and p2 are plan positions of the two taps.
    static func measure(p1: Vec2, p2: Vec2, walls: [Wall], maxDistanceM: Double = 0.6) -> Result? {
        let mid = (p1 + p2) / 2
        guard let wall = walls
            .filter({ $0.segment.distance(to: mid) <= maxDistanceM })
            .min(by: { $0.segment.distance(to: mid) < $1.segment.distance(to: mid) }) else { return nil }

        let n = wall.segment.direction.perpendicular
        let gap = p2 - p1
        let thickness = abs(gap.dot(n))
        guard thickness >= 0.03, thickness <= 0.8 else { return nil }
        // How far the tap pair is from perpendicular to the wall. Large values mean the
        // surveyor tapped along the wall rather than across the reveal.
        let cosAngle = gap.length > 0 ? min(1, thickness / gap.length) : 1
        let angle = acos(cosAngle) * 180 / .pi
        return Result(wallId: wall.id, thicknessM: thickness, angleErrorDegrees: angle)
    }

    /// Confidence for a reveal measurement. GUESS: tuned by reasoning, not field data.
    static func confidence(angleErrorDegrees: Double) -> Double {
        if angleErrorDegrees < 15 { return 0.85 }
        if angleErrorDegrees < 35 { return 0.65 }
        return 0.4
    }
}
