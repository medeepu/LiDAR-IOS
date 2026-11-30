import Foundation

// AP-to-AP geometry: distances, the walls a straight line between two APs
// passes through, and a rough loss estimate. The phone does not measure Wi-Fi;
// these numbers describe the building so an NMS or planner can model coverage.

struct WallCrossing: Codable, Hashable {
    enum Through: String, Codable { case wall, door, window, opening }

    var wallId: String
    var openingId: String?
    var through: Through
    var materialId: String
    var point: Vec2
    var attenuationDb: BandValues
}

struct APPair: Codable, Hashable {
    var apA: String
    var apB: String
    var floorA: String
    var floorB: String
    var distance2dM: Double
    var distance3dM: Double
    /// Walls crossed on the straight line (same floor only).
    var crossings: [WallCrossing]
    /// Floor slabs between the two APs (different floors only).
    var slabsCrossed: Int
    /// Sum of wall/slab attenuation along the line.
    var obstructionDb: BandValues
    /// Free-space path loss over distance3dM at each band's centre frequency.
    var freeSpaceLossDb: BandValues
    /// obstructionDb + freeSpaceLossDb. A planning estimate, not a measurement.
    var estimatedPathLossDb: BandValues
}

enum APAnalysis {

    /// Free-space path loss in dB: 20 log10(d_m) + 20 log10(f_MHz) - 27.55.
    static func freeSpaceLoss(distanceM: Double, mhz: Double) -> Double {
        let d = max(distanceM, 0.1)
        return 20 * log10(d) + 20 * log10(mhz) - 27.55
    }

    static func freeSpaceLoss(distanceM: Double) -> BandValues {
        BandValues(freeSpaceLoss(distanceM: distanceM, mhz: WiFiBand.ghz2_4.centreMHz),
                   freeSpaceLoss(distanceM: distanceM, mhz: WiFiBand.ghz5.centreMHz),
                   freeSpaceLoss(distanceM: distanceM, mhz: WiFiBand.ghz6.centreMHz))
    }

    /// Walls (and doors/windows in them) that the segment from a to b passes through.
    /// Limits: 2D only. Height is ignored, so a line that would pass over a low window
    /// sill or under a soffit is still counted as crossing the wall.
    static func crossings(from a: Vec2, to b: Vec2, floor: Floor, library: MaterialLibrary) -> [WallCrossing] {
        let path = Segment(a: a, b: b)
        var hits: [(t: Double, crossing: WallCrossing, group: String?)] = []

        for wall in floor.walls {
            guard let hit = path.intersection(with: wall.segment) else { continue }
            let t = hit.t, u = hit.u
            let along = u * wall.length
            let point = a + (b - a) * t

            let opening = floor.openings.first { o in
                o.wallId == wall.id && abs(along - o.offsetM) <= o.widthM / 2
            }

            let crossing: WallCrossing
            if let o = opening {
                let m = library.material(o.materialId)
                let through: WallCrossing.Through = {
                    switch o.kind {
                    case .door: return .door
                    case .window: return .window
                    case .opening: return .opening
                    }
                }()
                crossing = WallCrossing(wallId: wall.id, openingId: o.id, through: through,
                                        materialId: o.materialId, point: point,
                                        attenuationDb: m.attenuation(thicknessM: nil))
            } else {
                let m = library.material(wall.materialId)
                crossing = WallCrossing(wallId: wall.id, openingId: nil, through: .wall,
                                        materialId: wall.materialId, point: point,
                                        attenuationDb: m.attenuation(thicknessM: wall.thicknessM))
            }
            hits.append((t, crossing, wall.pairGroup))
        }

        hits.sort { $0.t < $1.t }
        // Two faces of the same physical wall that were not merged: count once.
        var seenGroups = Set<String>()
        var result: [WallCrossing] = []
        for h in hits {
            if let g = h.group {
                if seenGroups.contains(g) { continue }
                seenGroups.insert(g)
            }
            result.append(h.crossing)
        }
        return result
    }

    static func pairs(project: SiteProject) -> [APPair] {
        var aps: [(ap: AccessPoint, floor: Floor)] = []
        for f in project.floors { for ap in f.accessPoints { aps.append((ap, f)) } }

        let slab = project.materials.material("slab")
        var result: [APPair] = []
        for i in aps.indices {
            for j in aps.indices where j > i {
                let (a, fa) = aps[i]
                let (b, fb) = aps[j]
                let d2 = a.position.distance(to: b.position)
                let za = fa.elevationM + a.mountHeightM
                let zb = fb.elevationM + b.mountHeightM
                let d3 = (d2 * d2 + (za - zb) * (za - zb)).squareRoot()

                var crossings: [WallCrossing] = []
                var slabs = 0
                var obstruction = BandValues.zero
                if fa.id == fb.id {
                    crossings = APAnalysis.crossings(from: a.position, to: b.position, floor: fa, library: project.materials)
                    obstruction = crossings.reduce(BandValues.zero) { $0 + $1.attenuationDb }
                } else {
                    // GUESS: floors on different levels are separated by |level difference| slabs.
                    // Walls on each floor are ignored for cross-floor pairs in this version.
                    slabs = abs(fa.level - fb.level)
                    obstruction = slab.attenuation(thicknessM: nil).scaled(Double(slabs))
                }
                let fspl = freeSpaceLoss(distanceM: d3)
                result.append(APPair(apA: a.id, apB: b.id, floorA: fa.id, floorB: fb.id,
                                     distance2dM: d2.rounded(toPlaces: 3), distance3dM: d3.rounded(toPlaces: 3),
                                     crossings: crossings, slabsCrossed: slabs,
                                     obstructionDb: obstruction, freeSpaceLossDb: fspl,
                                     estimatedPathLossDb: obstruction + fspl))
            }
        }
        return result
    }
}
