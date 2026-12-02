import Foundation

// Phase 3: predicted coverage, room pass/fail and the auto-planner.
//
// The prediction is a multi-wall model: free-space loss over the first metre, then a
// distance exponent beyond it, plus the loss of every wall, door, window and rack row the
// straight line crosses, plus floor slabs to other floors, with the AP's antenna pattern
// toward the point. It is a planning estimate. The phone does not measure Wi-Fi, and the
// heatmap itself stays in the NMS; the app shows only whether each room meets its target.

// MARK: Model

enum RackFill: String, Codable, CaseIterable, Identifiable {
    case empty, half, full
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Loss of one rack row at 5 GHz, dB. GUESS: typical planning values for mixed stock.
    var lossDb5: Double {
        switch self {
        case .empty: return 3
        case .half: return 8
        case .full: return 15
        }
    }
    func loss(_ band: WiFiBand) -> Double {
        switch band {
        case .ghz2_4: return lossDb5 * 0.75
        case .ghz5: return lossDb5
        case .ghz6: return lossDb5 * 1.15
        }
    }
}

enum ZoneKind: String, Codable, CaseIterable, Identifiable {
    /// APs can't go here (glass atrium, clean room, over machinery).
    case noAP = "no_ap"
    /// APs may only go in these areas when any are drawn (ceiling grid, beams, cable trays).
    case mountOnly = "mount_only"
    var id: String { rawValue }
    var label: String { self == .noAP ? "No APs here" : "Mount APs here only" }
}

struct PlanZone: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var kind: ZoneKind
    var polygon: [Vec2]
}

/// Propagation and pass rules for the planner. Lives in the site's RF settings.
struct PropagationSettings: Codable, Hashable {
    /// Height of the client device above the floor.
    var clientHeightM: Double = 1.0
    var clientGainDbi: Double = 0
    var noiseFloorDbm: Double = -95
    /// Subtracted from every prediction (people, furniture, body loss).
    var fadeMarginDb: Double = 5
    /// Distance exponent beyond 1 m, indoors. Walls are counted separately, so this stays near 2.5.
    var indoorExponent: Double = 2.5
    var outdoorExponent: Double = 2.1
    /// Per area type id, when it differs (open warehouse, long corridor).
    var exponentByAreaType: [String: Double] = ["corridor": 2.2, "warehouse": 2.3, "auditorium": 2.2, "outdoor": 2.1]
    /// Spacing of the points tested in each room.
    var gridStepM: Double = 1.0
    /// A room passes when at least this share of its points meets the target.
    var passShare: Double = 0.95
    /// Slab used when a floor has none set.
    var slabMaterialId: String = "slab"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PropagationSettings()
        clientHeightM = (try? c.decode(Double.self, forKey: .clientHeightM)) ?? d.clientHeightM
        clientGainDbi = (try? c.decode(Double.self, forKey: .clientGainDbi)) ?? d.clientGainDbi
        noiseFloorDbm = (try? c.decode(Double.self, forKey: .noiseFloorDbm)) ?? d.noiseFloorDbm
        fadeMarginDb = (try? c.decode(Double.self, forKey: .fadeMarginDb)) ?? d.fadeMarginDb
        indoorExponent = (try? c.decode(Double.self, forKey: .indoorExponent)) ?? d.indoorExponent
        outdoorExponent = (try? c.decode(Double.self, forKey: .outdoorExponent)) ?? d.outdoorExponent
        exponentByAreaType = (try? c.decode([String: Double].self, forKey: .exponentByAreaType)) ?? d.exponentByAreaType
        gridStepM = (try? c.decode(Double.self, forKey: .gridStepM)) ?? d.gridStepM
        passShare = (try? c.decode(Double.self, forKey: .passShare)) ?? d.passShare
        slabMaterialId = (try? c.decode(String.self, forKey: .slabMaterialId)) ?? d.slabMaterialId
    }
}

/// One transmitting radio, placed in the building frame.
struct RadioSource: Hashable {
    var apId: String
    var floorId: String
    var level: Int
    /// Position in the building frame (the floor's plan plus its alignment offset).
    var position: Vec2
    /// Height above the site datum (floor elevation plus mount height).
    var z: Double
    var txDbm: Double
    var pattern: AntennaPattern
    var azimuthDeg: Double
    var tiltDeg: Double
}

/// A point the planner tests, with the target it must meet.
struct TestPoint: Hashable {
    var position: Vec2      // plan coordinates of its floor
    var roomId: String
    var minSignalDbm: Double
    var minSecondaryDbm: Double?
    var minSNRDb: Double
    var exponent: Double
}

/// Fast loss lookups for one floor: wall and rack segments with their loss per band.
struct FloorRF {
    struct Blocker { var seg: Segment; var loss: BandValues; var group: String? }
    var floor: Floor
    var offset: Vec2
    var blockers: [Blocker]
    /// Loss of the slab under this floor.
    var slabLoss: BandValues
    var isOutdoor: Bool

    init(floor: Floor, library: MaterialLibrary, slabDefault: String, isOutdoor: Bool = false) {
        self.floor = floor
        offset = floor.alignOffset ?? .zero
        self.isOutdoor = isOutdoor
        var list: [Blocker] = []
        var mats: [String: Material] = [:]
        func mat(_ id: String) -> Material {
            if let m = mats[id] { return m }
            let m = library.material(id); mats[id] = m; return m
        }
        for w in floor.walls {
            let openings = floor.openings.filter { $0.wallId == w.id }.sorted { $0.offsetM < $1.offsetM }
            let wallLoss = w.assemblyId == nil ? mat(w.materialId).attenuation(thicknessM: w.thicknessM) : library.wallLoss(w)
            if openings.isEmpty {
                list.append(Blocker(seg: w.segment, loss: wallLoss, group: w.pairGroup))
                continue
            }
            // Split the wall at its openings, so a line through a door takes the door's loss.
            let len = max(w.length, 1e-6)
            let dir = (w.end - w.start) / len
            var cursor = 0.0
            for o in openings {
                let a = max(cursor, o.offsetM - o.widthM / 2), b = min(len, o.offsetM + o.widthM / 2)
                if a > cursor { list.append(Blocker(seg: Segment(a: w.start + dir * cursor, b: w.start + dir * a), loss: wallLoss, group: w.pairGroup)) }
                if b > a { list.append(Blocker(seg: Segment(a: w.start + dir * a, b: w.start + dir * b), loss: mat(o.materialId).attenuation(thicknessM: nil), group: w.pairGroup.map { $0 + "/" + o.id })) }
                cursor = max(cursor, b)
            }
            if cursor < len { list.append(Blocker(seg: Segment(a: w.start + dir * cursor, b: w.end), loss: wallLoss, group: w.pairGroup)) }
        }
        // Rack rows: the long centre line of each modelled rack.
        for o in floor.obstacles {
            guard let fill = o.rackFill, o.outline.count >= 3, let b = Bounds2D(points: o.outline) else { continue }
            let c = Vec2((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2)
            let seg = b.width >= b.height ? Segment(a: Vec2(b.min.x, c.y), b: Vec2(b.max.x, c.y))
                                          : Segment(a: Vec2(c.x, b.min.y), b: Vec2(c.x, b.max.y))
            list.append(Blocker(seg: seg, loss: BandValues(fill.loss(.ghz2_4), fill.loss(.ghz5), fill.loss(.ghz6)), group: nil))
        }
        blockers = list
        slabLoss = mat(floor.slabMaterialId ?? slabDefault).attenuation(thicknessM: floor.slabThicknessM)
    }

    /// Loss of everything the straight line from a to b (plan coordinates of this floor) crosses.
    func obstruction(from a: Vec2, to b: Vec2, band: WiFiBand) -> Double {
        let path = Segment(a: a, b: b)
        var total = 0.0
        var groups = Set<String>()
        for k in blockers {
            // Quick reject on bounding boxes.
            if max(k.seg.a.x, k.seg.b.x) < min(a.x, b.x) || min(k.seg.a.x, k.seg.b.x) > max(a.x, b.x)
                || max(k.seg.a.y, k.seg.b.y) < min(a.y, b.y) || min(k.seg.a.y, k.seg.b.y) > max(a.y, b.y) { continue }
            guard path.intersection(with: k.seg) != nil else { continue }
            if let g = k.group { if groups.contains(g) { continue }; groups.insert(g) }
            total += k.loss[band]
        }
        return total
    }
}

enum Propagation {
    /// Free-space loss at 1 m for a band, dB.
    static func referenceLoss(_ band: WiFiBand) -> Double { APAnalysis.freeSpaceLoss(distanceM: 1, mhz: band.centreMHz) }

    /// Path loss over a 3D distance with a distance exponent beyond 1 m.
    static func pathLoss(distanceM: Double, band: WiFiBand, exponent: Double) -> Double {
        referenceLoss(band) + 10 * exponent * log10(max(distanceM, 1))
    }

    /// Received signal at a point on `target`'s floor from `source`.
    static func signal(from s: RadioSource, band: WiFiBand, to point: Vec2, on target: FloorRF, exponent: Double,
                       settings: PropagationSettings, sourceFloor: FloorRF?) -> Double {
        let pw = target.floor.toBuilding(point)              // building frame
        let d2 = s.position.distance(to: pw)
        let zClient = target.floor.elevationM + settings.clientHeightM
        let dz = s.z - zClient
        let d3 = (d2 * d2 + dz * dz).squareRoot()
        // Pattern: bearing relative to where the AP faces; elevation below the horizon (MSI: 90 = down).
        let bearing = d2 < 0.01 ? 0 : APOrientation.azimuth(from: s.position, to: pw)
        let elev = atan2(dz, max(d2, 0.01)) * 180 / .pi - s.tiltDeg
        let gain = s.pattern.gain(azimuthDeg: bearing - s.azimuthDeg, elevationDeg: elev)
        var loss = pathLoss(distanceM: d3, band: band, exponent: exponent)
        if s.floorId == target.floor.id {
            loss += target.obstruction(from: target.floor.fromBuilding(s.position), to: point, band: band)
        } else {
            // Through the slabs between the two floors (each floor's own slab sits under it).
            let lower = min(s.level, target.floor.level), upper = max(s.level, target.floor.level)
            let slabs = max(1, upper - lower)
            let upperSlab = s.level > target.floor.level ? (sourceFloor?.slabLoss[band] ?? target.slabLoss[band]) : target.slabLoss[band]
            loss += upperSlab * Double(slabs)
        }
        return s.txDbm + gain + settings.clientGainDbi - loss - settings.fadeMarginDb
    }
}

// MARK: Coverage

struct RoomCoverage: Codable, Hashable, Identifiable {
    var id: String { roomId }
    var roomId: String
    var roomName: String
    var profileId: String
    var targetDbm: Double
    var points: Int
    var passing: Int
    /// Share of the room's points that meet the target (0...1).
    var share: Double { points == 0 ? 1 : Double(passing) / Double(points) }
    var pass: Bool
    /// Weakest points: where they are and how far short (negative margin, dB).
    var weakest: [WeakSpot]
    /// Best and median predicted signal in the room, dBm.
    var medianDbm: Double
    /// What most often fails: "signal", "second AP" or "SNR".
    var mainShortfall: String?
    /// Capacity (when the room's area type gives people per m² and the profile a devices-per-AP limit).
    var devices: Double? = nil
    /// APs that are the strongest somewhere in the room.
    var servingAPs: Int? = nil
    /// APs the room needs for its devices.
    var apsForCapacity: Int? = nil
    var capacityOK: Bool { (apsForCapacity ?? 0) <= (servingAPs ?? 0) || apsForCapacity == nil }
}

struct WeakSpot: Codable, Hashable {
    var position: Vec2
    var signalDbm: Double
    var marginDb: Double
    var band: String
}

struct CoverageResult: Codable, Hashable {
    var rooms: [RoomCoverage]
    var bands: [String]
    var apCount: Int
    var areaM2: Double

    var passingRooms: Int { rooms.filter { $0.pass }.count }
    var allPass: Bool { rooms.allSatisfy { $0.pass } }
    var pointShare: Double {
        let p = rooms.reduce(0) { $0 + $1.points }
        return p == 0 ? 1 : Double(rooms.reduce(0) { $0 + $1.passing }) / Double(p)
    }
    var areaPerAPM2: Double { apCount == 0 ? 0 : areaM2 / Double(apCount) }
    /// Devices on the busiest AP (each test point's devices go to its strongest AP). Nil: no capacity data.
    var busiestAPDevices: Double? = nil
    var capacityShortRooms: Int { rooms.filter { !$0.capacityOK }.count }
}

/// Builds the planner's view of a site: floors with their losses, radios and test points.
struct CoverageModel {
    var project: SiteProject
    var settings: PropagationSettings
    var rf: RFSettings
    var catalog: [APModelSpec]
    var floors: [String: FloorRF] = [:]

    init(project: SiteProject, catalog: [APModelSpec] = APCatalog.starter) {
        self.project = project
        rf = project.rfSettings
        settings = rf.propagation ?? PropagationSettings()
        self.catalog = catalog
        let outdoor = Set((project.buildings ?? []).filter { $0.isOutdoor == true }.map { $0.id })
        for f in project.floors {
            floors[f.id] = FloorRF(floor: f, library: project.materials, slabDefault: settings.slabMaterialId,
                                   isOutdoor: f.buildingId.map { outdoor.contains($0) } ?? false)
        }
    }

    func model(_ id: String?) -> APModelSpec? {
        guard let id else { return nil }
        return catalog.first { $0.id == id }
    }

    /// Floors whose signal reaches `floor`: the same building, one level up or down.
    func neighbours(of floor: Floor) -> [Floor] {
        project.floors.filter { $0.id != floor.id && $0.buildingId == floor.buildingId && abs($0.level - floor.level) == 1 }
    }

    /// The radio an AP has on a band, or nil when that band is off for it.
    func source(_ ap: AccessPoint, floor: Floor, band: WiFiBand, modelOverride: APModelSpec? = nil) -> RadioSource? {
        guard (ap.status ?? .existing) != .toRemove else { return nil }
        let m = modelOverride ?? model(ap.catalogId)
        if let m, !m.supports(band) { return nil }
        if let r = ap.radios?.first(where: { $0.band == band }), !r.enabled { return nil }
        let plan = rf[band]
        guard plan.enabled else { return nil }
        let modelMax = m.map { $0.maxTxDbm[band] } ?? plan.maxTxDbm
        let pattern = m?.pattern(for: band) ?? AntennaPattern.genericOmni(gainDbi: band == .ghz2_4 ? 3 : 4, frequencyMHz: band.centreMHz, name: "Generic")
        let radio = ap.radios?.first(where: { $0.band == band })
        // Within the country's EIRP limit for the radio's width.
        let eirpCap = rf.allowedTxDbm(band, gainDbi: pattern.peakGainDbi, widthMHz: radio?.widthMHz)
        let tx = min(radio?.txPowerDbm ?? min(plan.maxTxDbm, modelMax > 0 ? modelMax : plan.maxTxDbm),
                     max(eirpCap, plan.minTxDbm))
        return RadioSource(apId: ap.id, floorId: floor.id, level: floor.level, position: floor.toBuilding(ap.position),
                           z: floor.elevationM + ap.mountHeightM, txDbm: tx, pattern: pattern,
                           azimuthDeg: ap.azimuthDeg ?? 0, tiltDeg: ap.tiltDeg ?? 0)
    }

    /// Distance exponent for a room.
    func exponent(room: Room?, floorRF: FloorRF) -> Double {
        if let r = room, let a = RFPlanning.areaType(of: r, rf: rf), let n = settings.exponentByAreaType[a.id] { return n }
        return floorRF.isOutdoor ? settings.outdoorExponent : settings.indoorExponent
    }

    /// Grid points in every room that needs coverage (or in the floor outline when there are no rooms).
    func testPoints(floor: Floor, step: Double? = nil) -> [TestPoint] {
        let g = max(0.5, step ?? settings.gridStepM)
        guard let frf = floors[floor.id] else { return [] }
        var regions: [(Room?, [Vec2], RequirementProfile)] = []
        let named = floor.rooms.filter { $0.polygon.count >= 3 }
        if named.isEmpty {
            let o = FloorOutlineBuilder.build(floor: floor)
            if o.polygon.count >= 3 {
                regions.append((nil, o.polygon, rf.profile(rf.defaultProfileId) ?? RequirementProfile.builtIn[1]))
            }
        } else {
            for r in named { regions.append((r, r.polygon, RFPlanning.requirement(for: r, rf: rf).profile)) }
        }
        var out: [TestPoint] = []
        for (room, poly, profile) in regions where !profile.noCoverage {
            guard let b = Bounds2D(points: poly) else { continue }
            let n = exponent(room: room, floorRF: frf)
            var y = b.min.y + g / 2
            while y < b.max.y {
                var x = b.min.x + g / 2
                while x < b.max.x {
                    let p = Vec2(x, y)
                    if pointInPolygon(p, poly) {
                        out.append(TestPoint(position: p, roomId: room?.id ?? "floor", minSignalDbm: profile.minSignalDbm,
                                             minSecondaryDbm: profile.minSecondarySignalDbm, minSNRDb: profile.minSNRDb, exponent: n))
                    }
                    x += g
                }
                y += g
            }
            // Small rooms still get one point at their centre.
            if !out.contains(where: { $0.roomId == (room?.id ?? "floor") }) {
                out.append(TestPoint(position: polygonCentroid(poly), roomId: room?.id ?? "floor", minSignalDbm: profile.minSignalDbm,
                                     minSecondaryDbm: profile.minSecondarySignalDbm, minSNRDb: profile.minSNRDb, exponent: n))
            }
        }
        return out
    }

    /// Bands the coverage is checked on: those enabled for the site, limited to `bands` when given.
    func bands(_ only: [WiFiBand]?) -> [WiFiBand] {
        WiFiBand.allCases.filter { rf[$0].enabled && (only == nil || only!.contains($0)) }
    }

    /// Fixed radios that reach a floor: its own APs and those one level up and down.
    func fixedSources(for floor: Floor, band: WiFiBand, excluding: Set<String> = []) -> [(RadioSource, FloorRF?)] {
        var out: [(RadioSource, FloorRF?)] = []
        for f in [floor] + neighbours(of: floor) {
            for ap in f.accessPoints where !excluding.contains(ap.id) {
                if let s = source(ap, floor: f, band: band) { out.append((s, floors[f.id])) }
            }
        }
        return out
    }

    /// Signal at every test point from one radio.
    func signals(_ s: RadioSource, sourceFloor: FloorRF?, band: WiFiBand, points: [TestPoint], floor: Floor) -> [Double] {
        guard let frf = floors[floor.id] else { return [] }
        return points.map { Propagation.signal(from: s, band: band, to: $0.position, on: frf, exponent: $0.exponent,
                                               settings: settings, sourceFloor: sourceFloor) }
    }

    /// Coverage of a floor with its current APs (or with `extra` APs added).
    func coverage(floor: Floor, extra: [AccessPoint] = [], bands only: [WiFiBand]? = nil, step: Double? = nil) -> CoverageResult {
        let points = testPoints(floor: floor, step: step)
        let bandList = bands(only)
        var perBand: [WiFiBand: [[Double]]] = [:]
        for band in bandList {
            var rows = fixedSources(for: floor, band: band).map { signals($0.0, sourceFloor: $0.1, band: band, points: points, floor: floor) }
            for ap in extra { if let s = source(ap, floor: floor, band: band) { rows.append(signals(s, sourceFloor: floors[floor.id], band: band, points: points, floor: floor)) } }
            perBand[band] = rows
        }
        let apCount = floor.accessPoints.filter { ($0.status ?? .existing) != .toRemove }.count + extra.count
        return CoverageEvaluator.evaluate(points: points, perBand: perBand, floor: floor, rf: rf, settings: settings, apCount: apCount)
    }
}

enum CoverageEvaluator {
    /// Best and second-best value per point across sources.
    static func bestTwo(_ rows: [[Double]], count: Int) -> ([Double], [Double]) {
        var best = [Double](repeating: -200, count: count), second = [Double](repeating: -200, count: count)
        for r in rows {
            for i in 0..<min(count, r.count) {
                let v = r[i]
                if v > best[i] { second[i] = best[i]; best[i] = v } else if v > second[i] { second[i] = v }
            }
        }
        return (best, second)
    }

    /// How far a point is from meeting its target on one band (positive: met with room to spare).
    static func margin(_ p: TestPoint, best: Double, second: Double, noise: Double) -> (Double, String) {
        var m = best - p.minSignalDbm, why = "signal"
        let snr = (best - noise) - p.minSNRDb
        if snr < m { m = snr; why = "SNR" }
        if let s = p.minSecondaryDbm, second - s < m { m = second - s; why = "second AP" }
        return (m, why)
    }

    /// Shortfall that the planner minimises: the primary rules (signal, SNR) and the second-AP rule
    /// counted separately and each capped, so the first AP in an empty area still shows a gain
    /// even when the second-AP rule can't be met yet.
    static func shortfall(_ p: TestPoint, best: Double, second: Double, noise: Double) -> Double {
        let primary = min(best - p.minSignalDbm, (best - noise) - p.minSNRDb)
        var total = min(max(0, -primary), 30)
        if let s = p.minSecondaryDbm { total += min(max(0, s - second), 30) }
        return total
    }

    static func evaluate(points: [TestPoint], perBand: [WiFiBand: [[Double]]], floor: Floor, rf: RFSettings,
                         settings: PropagationSettings, apCount: Int) -> CoverageResult {
        var pointMargin = [Double](repeating: .greatestFiniteMagnitude, count: points.count)
        var pointWhy = [String](repeating: "", count: points.count)
        var pointBand = [String](repeating: "", count: points.count)
        var pointBest = [Double](repeating: 0, count: points.count)
        for (band, rows) in perBand {
            let (best, second) = bestTwo(rows, count: points.count)
            for i in points.indices {
                let (m, why) = margin(points[i], best: best[i], second: second[i], noise: settings.noiseFloorDbm)
                if m < pointMargin[i] { pointMargin[i] = m; pointWhy[i] = why; pointBand[i] = band.rawValue; pointBest[i] = best[i] }
            }
        }
        if perBand.isEmpty { for i in points.indices { pointMargin[i] = -100; pointWhy[i] = "signal"; pointBest[i] = -200 } }
        // Capacity: each point's share of its room's devices goes to the strongest AP there (5 GHz when planned).
        let capBand = perBand.keys.contains(.ghz5) ? WiFiBand.ghz5 : perBand.keys.sorted { $0.centreMHz < $1.centreMHz }.first
        let capRows = capBand.flatMap { perBand[$0] } ?? []
        var server = [Int](repeating: -1, count: points.count)
        for i in points.indices {
            var best = -100.0
            for (r, row) in capRows.enumerated() where i < row.count && row[i] > best { best = row[i]; server[i] = r }
        }
        var load = [Double](repeating: 0, count: capRows.count)
        var anyCapacity = false
        var rooms: [RoomCoverage] = []
        let groups = Dictionary(grouping: points.indices, by: { points[$0].roomId })
        for (roomId, idx) in groups {
            let room = floor.rooms.first { $0.id == roomId }
            let passing = idx.filter { pointMargin[$0] >= 0 }.count
            let share = idx.isEmpty ? 1 : Double(passing) / Double(idx.count)
            let weakest = idx.sorted { pointMargin[$0] < pointMargin[$1] }.prefix(3).filter { pointMargin[$0] < 0 }
                .map { WeakSpot(position: points[$0].position, signalDbm: pointBest[$0].rounded(toPlaces: 1),
                                marginDb: pointMargin[$0].rounded(toPlaces: 1), band: pointBand[$0]) }
            let sorted = idx.map { pointBest[$0] }.sorted()
            let failing = idx.filter { pointMargin[$0] < 0 }.map { pointWhy[$0] }
            let main = Dictionary(grouping: failing, by: { $0 }).max { $0.value.count < $1.value.count }?.key
            let profile = room.map { RFPlanning.requirement(for: $0, rf: rf).profile } ?? (rf.profile(rf.defaultProfileId) ?? RequirementProfile.builtIn[1])
            var devices: Double?
            if let room, let a = RFPlanning.areaType(of: room, rf: rf), let m2 = a.m2PerPerson, m2 > 0 {
                let people = abs(polygonArea(room.polygon)) / m2
                devices = people * (a.devicesPerPerson ?? 1)
            }
            let serving = Set(idx.compactMap { server[$0] >= 0 ? server[$0] : nil })
            var needed: Int?
            if let d = devices {
                anyCapacity = true
                for k in idx where server[k] >= 0 { load[server[k]] += d / Double(idx.count) }
                if let per = profile.maxDevicesPerAP, per > 0 { needed = max(1, Int((d / Double(per)).rounded(.up))) }
            }
            rooms.append(RoomCoverage(roomId: roomId, roomName: room?.name ?? "Whole floor", profileId: profile.id,
                                      targetDbm: profile.minSignalDbm, points: idx.count, passing: passing,
                                      pass: share >= settings.passShare, weakest: weakest,
                                      medianDbm: sorted.isEmpty ? -200 : sorted[sorted.count / 2].rounded(toPlaces: 1),
                                      mainShortfall: main, devices: devices.map { $0.rounded() },
                                      servingAPs: serving.count, apsForCapacity: needed))
        }
        rooms.sort { ($0.pass ? 1 : 0, $0.share) < ($1.pass ? 1 : 0, $1.share) }
        let area = floor.rooms.isEmpty ? abs(polygonArea(FloorOutlineBuilder.build(floor: floor).polygon))
                                       : floor.rooms.reduce(0) { $0 + abs(polygonArea($1.polygon)) }
        return CoverageResult(rooms: rooms, bands: perBand.keys.map { $0.rawValue }.sorted(), apCount: apCount, areaM2: area.rounded(toPlaces: 1),
                              busiestAPDevices: anyCapacity ? (load.max() ?? 0).rounded() : nil)
    }
}

// MARK: Auto-planner

struct PlannerSettings: Codable, Hashable {
    var catalogId: String?
    var mountHeightM: Double = 3.0
    var mounting: Mounting = .ceiling
    /// Bands to plan for; empty uses every band the site has on.
    var bands: [WiFiBand] = []
    var maxAPs: Int = 40
    /// Keep the floor's existing and planned APs and add to them; otherwise plan from scratch (existing APs still count).
    var keepPlannedAPs: Bool = true
    /// Add APs where a room has more devices than its APs can serve (area type and profile limits).
    var capacity: Bool? = nil
    var plansCapacity: Bool { capacity ?? true }
    /// Spots within cable reach (90 m) of a closet only.
    var cableAware: Bool = false
    /// Avoid putting an AP right above or below one on the next floor.
    var avoidStacking: Bool = true
    /// Closest two new APs may be.
    var minSpacingM: Double = 4
    /// Spacing of the candidate spots.
    var candidateStepM: Double = 2
}

struct CoveragePlan: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var createdAt: Date
    var author: String
    var settings: PlannerSettings
    /// The APs the planner suggests (status planned, planId set).
    var suggested: [AccessPoint]
    var result: CoverageResult
    /// Coverage with the floor's APs before the plan.
    var before: CoverageResult?
    var accepted: Bool = false
    var notes: String?
}

enum AutoPlanner {
    struct Progress { var placed: Int; var passingRooms: Int; var rooms: Int; var message: String }

    /// Candidate AP spots on a floor: a grid over the rooms (or outline), outside no-AP zones and,
    /// when mounting areas are drawn, inside them.
    static func candidates(floor: Floor, step: Double) -> [Vec2] {
        let regions: [[Vec2]] = floor.rooms.isEmpty ? [FloorOutlineBuilder.build(floor: floor).polygon] : floor.rooms.map { $0.polygon }
        let zones = floor.zones ?? []
        let noAP = zones.filter { $0.kind == .noAP }.map { $0.polygon }
        let mount = zones.filter { $0.kind == .mountOnly }.map { $0.polygon }
        var out: [Vec2] = []
        let s = max(0.5, step)
        for poly in regions where poly.count >= 3 {
            guard let b = Bounds2D(points: poly) else { continue }
            var y = b.min.y + s / 2
            while y < b.max.y {
                var x = b.min.x + s / 2
                while x < b.max.x {
                    let p = Vec2(x, y)
                    if pointInPolygon(p, poly) && allowed(p, noAP: noAP, mount: mount) { out.append(p) }
                    x += s
                }
                y += s
            }
            let c = polygonCentroid(poly)
            if pointInPolygon(c, poly) && allowed(c, noAP: noAP, mount: mount) && !out.contains(where: { $0.distance(to: c) < s / 2 }) { out.append(c) }
        }
        // Mounting areas outside rooms (a beam line over a corridor) still offer spots.
        for poly in mount {
            guard let b = Bounds2D(points: poly) else { continue }
            var y = b.min.y + s / 2
            while y < b.max.y {
                var x = b.min.x + s / 2
                while x < b.max.x {
                    let p = Vec2(x, y)
                    if pointInPolygon(p, poly) && !out.contains(where: { $0.distance(to: p) < s / 2 }) && allowed(p, noAP: noAP, mount: mount) { out.append(p) }
                    x += s
                }
                y += s
            }
        }
        return out
    }

    static func allowed(_ p: Vec2, noAP: [[Vec2]], mount: [[Vec2]]) -> Bool {
        if noAP.contains(where: { pointInPolygon(p, $0) }) { return false }
        if !mount.isEmpty && !mount.contains(where: { pointInPolygon(p, $0) }) { return false }
        return true
    }

    /// Rough cable length from a spot to the nearest closet the floor can use (nil when none).
    static func cableLength(at p: Vec2, mountHeightM: Double, floor: Floor, project: SiteProject) -> Double? {
        let options = CablePlanner.candidateClosets(for: floor, in: project)
        guard !options.isEmpty else { return nil }
        return options.map { pair -> Double in
            let c = pair.0, cf = pair.1
            let tray = floor.ceilingHeightM ?? CablePlanner.defaultTrayHeightM
            let horiz = abs(p.x - c.position.x) + abs(p.y - c.position.y)
            let riser = cf.id == floor.id ? 0 : abs(floor.elevationM - cf.elevationM)
            return horiz + max(0, tray - c.rackHeightM) + abs(tray - mountHeightM) + riser + 5
        }.min()
    }

    /// Places APs on a floor until every room meets its target, the AP limit is reached, or no spot helps.
    /// `shouldStop` is checked between steps.
    static func plan(floorId: String, project: SiteProject, settings: PlannerSettings, catalog: [APModelSpec] = APCatalog.starter,
                     name: String? = nil, author: String = "", progress: ((Progress) -> Void)? = nil,
                     shouldStop: (() -> Bool)? = nil) -> CoveragePlan? {
        guard let floor = project.floors.first(where: { $0.id == floorId }) else { return nil }
        let model = CoverageModel(project: project, catalog: catalog)
        let spec = model.model(settings.catalogId)
        let bands = model.bands(settings.bands.isEmpty ? nil : settings.bands)
        let points = model.testPoints(floor: floor)
        let planId = "plan_" + UUID().uuidString.prefix(8).lowercased()

        // APs the plan replaces: earlier planner suggestions that weren't kept.
        let replaced = Set(floor.accessPoints.filter { !settings.keepPlannedAPs && $0.planId != nil && $0.status == .planned }.map { $0.id })
        let before = model.coverage(floor: floor)
        let mount = min(settings.mountHeightM, max(2, (floor.ceilingHeightM ?? 30) - 0.1))

        // Fixed radios per band, and the signal of every candidate at every point (computed once).
        var cands = candidates(floor: floor, step: settings.candidateStepM)
        let existingAPs = floor.accessPoints.filter { !replaced.contains($0.id) && ($0.status ?? .existing) != .toRemove }
        cands.removeAll { c in existingAPs.contains { $0.position.distance(to: c) < settings.minSpacingM * 0.75 } }
        if settings.cableAware {
            cands.removeAll { c in
                guard let len = cableLength(at: c, mountHeightM: mount, floor: floor, project: project) else { return false }
                return len > CablePlanner.permanentLinkLimitM
            }
        }
        var stackPenalty = [Double](repeating: 1, count: cands.count)
        if settings.avoidStacking {
            let others = model.neighbours(of: floor).flatMap { f in f.accessPoints.map { f.toBuilding($0.position) } }
            for (i, c) in cands.enumerated() where others.contains(where: { $0.distance(to: floor.toBuilding(c)) < 2.5 }) { stackPenalty[i] = 0.6 }
        }

        func newAP(_ p: Vec2, _ n: Int) -> AccessPoint {
            var ap = AccessPoint(id: "\(planId)_\(n)", name: "Planned \(n)", position: p, mountHeightM: mount,
                                 mounting: settings.mounting, placement: .planTap)
            ap.status = .planned
            ap.planId = planId
            ap.catalogId = spec?.id
            ap.vendor = spec?.vendor
            ap.model = spec?.model ?? ""
            ap.radios = bands.map { APRadio(band: $0, enabled: true) }
            return ap
        }

        var fixed: [WiFiBand: [[Double]]] = [:]
        var candSignals: [WiFiBand: [[Double]]] = [:]
        for band in bands {
            fixed[band] = model.fixedSources(for: floor, band: band, excluding: replaced)
                .map { model.signals($0.0, sourceFloor: $0.1, band: band, points: points, floor: floor) }
            candSignals[band] = cands.enumerated().map { (i, c) -> [Double] in
                guard let s = model.source(newAP(c, i), floor: floor, band: band, modelOverride: spec) else { return [] }
                return model.signals(s, sourceFloor: model.floors[floor.id], band: band, points: points, floor: floor)
            }
            if shouldStop?() == true { return nil }
        }

        func evaluate(_ chosen: [Int]) -> CoverageResult {
            var perBand: [WiFiBand: [[Double]]] = [:]
            for band in bands { perBand[band] = (fixed[band] ?? []) + chosen.map { candSignals[band]![$0] } }
            return CoverageEvaluator.evaluate(points: points, perBand: perBand, floor: floor, rf: model.rf, settings: model.settings,
                                              apCount: existingAPs.count + chosen.count)
        }

        /// Per point: is it met on every band, and by how much it falls short (summed over bands).
        func pointState(_ chosen: [Int]) -> (met: [Bool], deficit: [Double]) {
            var met = [Bool](repeating: true, count: points.count)
            var deficit = [Double](repeating: 0, count: points.count)
            for band in bands {
                let rows = (fixed[band] ?? []) + chosen.map { candSignals[band]![$0] }
                let (best, second) = CoverageEvaluator.bestTwo(rows, count: points.count)
                for i in points.indices {
                    let d = CoverageEvaluator.shortfall(points[i], best: best[i], second: second[i], noise: model.settings.noiseFloorDbm)
                    if d > 0 { met[i] = false; deficit[i] += d }
                }
            }
            return (met, deficit)
        }

        /// Total shortfall with one more AP: lower is better. Rooms that fail weigh by how far they are from passing.
        func score(_ chosen: [Int]) -> Double {
            let (_, deficit) = pointState(chosen)
            return deficit.reduce(0, +)
        }

        var chosen: [Int] = []
        var current = evaluate(chosen)
        var currentScore = score(chosen)
        let rooms = current.rooms.count
        progress?(Progress(placed: 0, passingRooms: current.passingRooms, rooms: rooms, message: "Starting from \(existingAPs.count) APs"))
        while !current.allPass && chosen.count < settings.maxAPs {
            if shouldStop?() == true { break }
            var bestIdx: Int?
            var bestGain = 0.0
            for i in cands.indices where !chosen.contains(i) {
                if chosen.contains(where: { cands[$0].distance(to: cands[i]) < settings.minSpacingM }) { continue }
                if bands.contains(where: { (candSignals[$0]?[i] ?? []).isEmpty }) { continue }
                let gain = (currentScore - score(chosen + [i])) * stackPenalty[i]
                if gain > bestGain { bestGain = gain; bestIdx = i }
            }
            guard let pick = bestIdx, bestGain > 0.5 else { break }
            chosen.append(pick)
            currentScore = score(chosen)
            current = evaluate(chosen)
            progress?(Progress(placed: chosen.count, passingRooms: current.passingRooms, rooms: rooms,
                               message: "Placed \(chosen.count): \(current.passingRooms) of \(rooms) rooms pass"))
        }

        // Refine: try nudging each new AP to a nearby spot that lowers the shortfall.
        if !chosen.isEmpty && shouldStop?() != true {
            for k in chosen.indices {
                let here = cands[chosen[k]]
                var bestScore = currentScore
                var bestSpot = chosen[k]
                for j in cands.indices where j != chosen[k] && !chosen.contains(j) && cands[j].distance(to: here) <= settings.candidateStepM * 1.6 {
                    if bands.contains(where: { (candSignals[$0]?[j] ?? []).isEmpty }) { continue }
                    var trial = chosen; trial[k] = j
                    if trial.enumerated().contains(where: { a in trial.enumerated().contains { b in a.offset != b.offset && cands[a.element].distance(to: cands[b.element]) < settings.minSpacingM } }) { continue }
                    let sc = score(trial)
                    if sc < bestScore - 0.01 { bestScore = sc; bestSpot = j }
                }
                if bestSpot != chosen[k] { chosen[k] = bestSpot; currentScore = bestScore }
            }
            current = evaluate(chosen)
        }

        // Capacity: rooms with more devices than their serving APs can take get extra APs inside them,
        // spread as far as possible from the APs already there.
        if settings.plansCapacity && shouldStop?() != true {
            var guardCount = 0
            while chosen.count < settings.maxAPs, guardCount < settings.maxAPs, shouldStop?() != true,
                  let short = current.rooms.first(where: { !$0.capacityOK }),
                  let room = floor.rooms.first(where: { $0.id == short.roomId }) {
                guardCount += 1
                let taken = existingAPs.map { $0.position } + chosen.map { cands[$0] }
                let inside = cands.indices.filter { j in
                    !chosen.contains(j) && pointInPolygon(cands[j], room.polygon)
                        && !bands.contains(where: { (candSignals[$0]?[j] ?? []).isEmpty })
                        && !chosen.contains(where: { cands[$0].distance(to: cands[j]) < settings.minSpacingM })
                }
                let pick = inside.max { a, b in
                    (taken.map { $0.distance(to: cands[a]) }.min() ?? 99) < (taken.map { $0.distance(to: cands[b]) }.min() ?? 99)
                }
                guard let j = pick else { break }
                chosen.append(j)
                current = evaluate(chosen)
                progress?(Progress(placed: chosen.count, passingRooms: current.passingRooms, rooms: rooms,
                                   message: "Placed \(chosen.count): adding capacity in \(short.roomName)"))
            }
        }

        let suggested = chosen.enumerated().map { n, i in newAP(cands[i], n + 1) }
        let label = name ?? "\(spec?.model ?? "Generic AP") · \(bands.map { $0.label }.joined(separator: " + "))"
        return CoveragePlan(id: planId, name: label, createdAt: Date(), author: author, settings: settings,
                            suggested: suggested, result: current, before: before)
    }

    /// The floor with a plan accepted: its APs join as planned APs, replacing earlier planner suggestions.
    static func accept(_ plan: CoveragePlan, into floor: Floor, namePattern: String? = nil, project: SiteProject? = nil) -> Floor {
        var f = floor
        if !plan.settings.keepPlannedAPs {
            f.accessPoints.removeAll { $0.planId != nil && $0.status == .planned }
        }
        let ids = Set(f.accessPoints.map { $0.id })
        for var ap in plan.suggested where !ids.contains(ap.id) {
            if let pattern = namePattern, let p = project {
                var tmp = p
                if let i = tmp.floors.firstIndex(where: { $0.id == f.id }) { tmp.floors[i] = f }
                ap.name = APNaming.next(pattern: pattern, project: tmp, floor: f)
            }
            f.accessPoints.append(ap)
        }
        var plans = f.plans ?? []
        if let i = plans.firstIndex(where: { $0.id == plan.id }) { plans[i].accepted = true } else { var p = plan; p.accepted = true; plans.append(p) }
        for i in plans.indices where plans[i].id != plan.id { plans[i].accepted = false }
        f.plans = plans
        return f
    }
}

// MARK: Channel and power plan

struct RadioAssignment: Codable, Hashable, Identifiable {
    var id: String { apId + "|" + band.rawValue }
    var apId: String
    var apName: String
    var band: WiFiBand
    /// Primary 20 MHz channel and the block it sits in.
    var channel: Int
    var widthMHz: Int
    var blockLabel: String
    var txPowerDbm: Double
    /// Other APs on an overlapping channel heard above −82 dBm here.
    var coChannelAPs: Int
    /// Strongest of those, dBm.
    var worstCoChannelDbm: Double?
}

enum ChannelPlanner {
    /// Signal one AP hears from another (AP to AP, at mount height), for the interference graph.
    static func apToAP(_ a: RadioSource, _ b: RadioSource, band: WiFiBand, model: CoverageModel) -> Double {
        guard let fb = model.floors[b.floorId] else { return -200 }
        var s = model.settings
        s.fadeMarginDb = 0
        s.clientHeightM = b.z - fb.floor.elevationM
        s.clientGainDbi = 0
        let n = fb.isOutdoor ? s.outdoorExponent : s.indoorExponent
        return Propagation.signal(from: a, band: band, to: fb.floor.fromBuilding(b.position), on: fb, exponent: n,
                                  settings: s, sourceFloor: model.floors[a.floorId])
    }

    /// Channels and power for every radio on the given floors (default: the whole site).
    /// Greedy colouring, most-constrained AP first; each AP takes the block its neighbours use least.
    static func plan(project: SiteProject, floorIds: Set<String>? = nil, catalog: [APModelSpec] = APCatalog.starter,
                     threshold: Double = -82) -> [RadioAssignment] {
        let model = CoverageModel(project: project, catalog: catalog)
        let rf = model.rf
        var out: [RadioAssignment] = []
        let floors = project.floors.filter { floorIds == nil || floorIds!.contains($0.id) }
        for band in WiFiBand.allCases where rf[band].enabled {
            var sources: [(RadioSource, String)] = []
            for f in floors { for ap in f.accessPoints { if let s = model.source(ap, floor: f, band: band) { sources.append((s, ap.name)) } } }
            guard !sources.isEmpty else { continue }
            let blocks: [ChannelBlock] = band == .ghz2_4
                ? ChannelPlan.nonOverlapping24(rf.domain).filter { rf.usableChannels(.ghz2_4).contains($0) }.map { ChannelBlock(band: band, widthMHz: 20, channels: [$0], dfs: false) }
                : rf.usableBlocks(band)
            guard !blocks.isEmpty else { continue }
            let n = sources.count
            var hear = [[Double]](repeating: [Double](repeating: -200, count: n), count: n)
            for i in 0..<n { for j in 0..<n where i != j { hear[i][j] = apToAP(sources[j].0, sources[i].0, band: band, model: model) } }
            let degree = (0..<n).map { i in hear[i].filter { $0 > threshold }.count }
            var assigned = [Int?](repeating: nil, count: n)
            func overlap(_ a: ChannelBlock, _ b: ChannelBlock) -> Bool {
                if band == .ghz2_4 { return abs(a.channels[0] - b.channels[0]) < 5 }
                return !Set(a.channels).isDisjoint(with: b.channels)
            }
            for _ in 0..<n {
                // Most neighbours already assigned first, then highest degree.
                let next = (0..<n).filter { assigned[$0] == nil }.max { a, b in
                    let sa = (0..<n).filter { hear[a][$0] > threshold && assigned[$0] != nil }.count
                    let sb = (0..<n).filter { hear[b][$0] > threshold && assigned[$0] != nil }.count
                    return sa != sb ? sa < sb : degree[a] < degree[b]
                }!
                var bestBlock = 0
                var bestCost = Double.greatestFiniteMagnitude
                for (k, blk) in blocks.enumerated() {
                    var cost = 0.0
                    for j in 0..<n where j != next {
                        guard let bj = assigned[j], overlap(blocks[bj], blk) else { continue }
                        let v = hear[next][j]
                        if v > -100 { cost += pow(10, (v + 100) / 10) }
                    }
                    // Prefer non-DFS blocks slightly, all else equal.
                    if blk.dfs { cost += 0.5 }
                    if cost < bestCost { bestCost = cost; bestBlock = k }
                }
                assigned[next] = bestBlock
            }
            for i in 0..<n {
                guard let b = assigned[i] else { continue }
                let blk = blocks[b]
                let co = (0..<n).filter { $0 != i && assigned[$0] != nil && overlap(blocks[assigned[$0]!], blk) && hear[i][$0] > threshold }
                let worst = co.map { hear[i][$0] }.max()
                // Power: start at the site maximum; step down where a co-channel neighbour is loud.
                let plan = rf[band]
                var power = min(plan.maxTxDbm, sources[i].0.txDbm,
                                rf.allowedTxDbm(band, gainDbi: sources[i].0.pattern.peakGainDbi, widthMHz: blk.widthMHz))
                if let w = worst, w > -72 { power = max(plan.minTxDbm, power - 6) } else if let w = worst, w > -78 { power = max(plan.minTxDbm, power - 3) }
                out.append(RadioAssignment(apId: sources[i].0.apId, apName: sources[i].1, band: band, channel: blk.primaryChannel,
                                           widthMHz: blk.widthMHz, blockLabel: blk.label, txPowerDbm: power,
                                           coChannelAPs: co.count, worstCoChannelDbm: worst?.rounded(toPlaces: 1)))
            }
        }
        return out.sorted { ($0.apName, $0.band.centreMHz) < ($1.apName, $1.band.centreMHz) }
    }

    /// The project with assignments written into each AP's radios.
    static func apply(_ list: [RadioAssignment], to project: SiteProject) -> SiteProject {
        var p = project
        for fi in p.floors.indices {
            for ai in p.floors[fi].accessPoints.indices {
                let ap = p.floors[fi].accessPoints[ai]
                let mine = list.filter { $0.apId == ap.id }
                guard !mine.isEmpty else { continue }
                var radios = ap.radios ?? []
                for a in mine {
                    var r = radios.first { $0.band == a.band } ?? APRadio(band: a.band, enabled: true)
                    r.channel = a.channel; r.widthMHz = a.widthMHz; r.txPowerDbm = a.txPowerDbm
                    if let i = radios.firstIndex(where: { $0.band == a.band }) { radios[i] = r } else { radios.append(r) }
                }
                radios.sort { $0.band.centreMHz < $1.band.centreMHz }
                p.floors[fi].accessPoints[ai].radios = radios
            }
        }
        return p
    }
}

// MARK: Floor stacking

enum FloorStacking {
    /// Space between the floor below's ceiling and this floor: the slab under this floor plus the
    /// void above the lower ceiling. Nil when the floors' heights don't give a sensible value.
    static func storeyGap(_ floor: Floor, in project: SiteProject?) -> Double? {
        guard let project, let b = below(floor, in: project), let c = b.ceilingHeightM else { return nil }
        let gap = floor.elevationM - (b.elevationM + c)
        return gap > 0.05 && gap < 3 ? gap : nil
    }

    /// The floor directly below in the same building (nearest lower level).
    static func below(_ floor: Floor, in project: SiteProject) -> Floor? {
        project.floors.filter { $0.buildingId == floor.buildingId && $0.level < floor.level }.max { $0.level < $1.level }
    }

    static func above(_ floor: Floor, in project: SiteProject) -> Floor? {
        project.floors.filter { $0.buildingId == floor.buildingId && $0.level > floor.level }.min { $0.level < $1.level }
    }

    /// `other` moved into `floor`'s plan frame using both floors' alignment offsets.
    static func moved(_ other: Floor, into floor: Floor) -> Floor {
        guard other.isAligned || floor.isAligned else { return other }
        func m(_ p: Vec2) -> Vec2 { floor.fromBuilding(other.toBuilding(p)) }
        var g = other
        for i in g.walls.indices { g.walls[i].start = m(g.walls[i].start); g.walls[i].end = m(g.walls[i].end) }
        for i in g.accessPoints.indices { g.accessPoints[i].position = m(g.accessPoints[i].position) }
        for i in g.rooms.indices { g.rooms[i].polygon = g.rooms[i].polygon.map(m) }
        return g
    }

    /// The floors below and above, in this floor's frame, for the ghost layer.
    static func ghosts(for floor: Floor, in project: SiteProject) -> [Floor] {
        [below(floor, in: project), above(floor, in: project)].compactMap { $0 }.map { moved($0, into: floor) }
    }

    /// Floors with a ceiling LiDAR can't reach (about 5 m), whose heights should be checked or typed in.
    static let lidarCeilingLimitM = 5.0
    static func isHighCeiling(_ floor: Floor) -> Bool {
        (floor.ceilingHeightM ?? 0) > lidarCeilingLimitM || floor.rooms.contains { ($0.ceilingHeightM ?? 0) > lidarCeilingLimitM }
    }
}


// MARK: Floor alignment transform

extension Floor {
    /// Plan point → building frame: rotate about the plan origin (clockwise degrees), then shift.
    func toBuilding(_ p: Vec2) -> Vec2 {
        let r = (alignRotationDeg ?? 0) * .pi / 180
        let q = r == 0 ? p : Vec2(p.x * cos(r) + p.y * sin(r), -p.x * sin(r) + p.y * cos(r))
        return q + (alignOffset ?? .zero)
    }

    /// Building frame → this floor's plan.
    func fromBuilding(_ q: Vec2) -> Vec2 {
        let p = q - (alignOffset ?? .zero)
        let r = -(alignRotationDeg ?? 0) * .pi / 180
        return r == 0 ? p : Vec2(p.x * cos(r) + p.y * sin(r), -p.x * sin(r) + p.y * cos(r))
    }

    var isAligned: Bool { (alignRotationDeg ?? 0) != 0 || (alignOffset.map { $0.x != 0 || $0.y != 0 } ?? false) }
}

enum FloorAlignment {
    /// Rotation (clockwise degrees) and offset that put plan points `a` onto building points `b`.
    /// One pair: shift only, keeping `rotationDeg`. Two pairs: rotation and shift (a rigid fit).
    static func fit(planPoints a: [Vec2], targets b: [Vec2], rotationDeg: Double = 0) -> (rotationDeg: Double, offset: Vec2)? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var rot = rotationDeg
        if a.count >= 2 {
            let da = a[1] - a[0], db = b[1] - b[0]
            guard da.length > 0.05, db.length > 0.05 else { return nil }
            // Clockwise angle from da to db.
            let angA = atan2(da.y, da.x), angB = atan2(db.y, db.x)
            rot = -(angB - angA) * 180 / .pi
            while rot > 180 { rot -= 360 }
            while rot <= -180 { rot += 360 }
        }
        var f = Floor(id: "_", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.alignRotationDeg = rot
        // Offset that lines the centroids up after rotating.
        let ca = a.reduce(Vec2(0, 0), +) / Double(a.count), cb = b.reduce(Vec2(0, 0), +) / Double(b.count)
        let off = cb - f.toBuilding(ca)
        return (rot, off)
    }
}


enum RackRows {
    /// Rectangle for a rack row: the tapped line is one long face, the row extends `depthM` to its left.
    static func outline(from a: Vec2, to b: Vec2, depthM: Double) -> [Vec2] {
        let d = b - a
        let len = max(d.length, 1e-6)
        let n = Vec2(-d.y / len, d.x / len) * depthM
        return [a, b, b + n, a + n]
    }
}
