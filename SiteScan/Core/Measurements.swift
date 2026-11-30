import Foundation

// Everything the scan lets us measure, per wall, opening, room, AP and floor,
// each value with a confidence (0...1) and the source it came from. Computed on
// demand from the floor model, so it always matches the current data.
//
// Confidence rules (GUESS, hand-set):
//  - RoomPlan detection confidence high / medium / low -> 0.9 / 0.7 / 0.45 for geometry.
//  - Measured thickness keeps the wall's own thicknessConfidence.
//  - Areas and volumes take the lowest confidence of their inputs.
//  - Values derived from defaults (material thickness, typed ceiling) get <= 0.4.

enum MeasureUnit: String, Codable {
    case m, m2, m3, deg, dB, count, percent, ratio

    var symbol: String {
        switch self {
        case .m: return "m"
        case .m2: return "m²"
        case .m3: return "m³"
        case .deg: return "°"
        case .dB: return "dB"
        case .count: return ""
        case .percent: return "%"
        case .ratio: return ""
        }
    }
}

/// One measured or derived value.
struct Measure: Hashable, Codable {
    var value: Double
    var unit: MeasureUnit
    var confidence: Double
    var source: String

    init(_ value: Double, _ unit: MeasureUnit, confidence: Double, source: String) {
        self.value = value
        self.unit = unit
        self.confidence = min(1, max(0, confidence))
        self.source = source
    }

    var formatted: String {
        switch unit {
        case .m: return value < 1 ? "\(Int((value * 100).rounded())) cm" : String(format: "%.2f m", value)
        case .m2: return String(format: value < 100 ? "%.1f m²" : "%.0f m²", value)
        case .m3: return String(format: "%.0f m³", value)
        case .deg: return String(format: "%.0f°", value)
        case .dB: return String(format: "%.1f dB", value)
        case .count: return "\(Int(value.rounded()))"
        case .percent: return "\(Int(value.rounded()))%"
        case .ratio: return String(format: "%.2f", value)
        }
    }

    var confidenceLabel: String {
        confidence >= 0.8 ? "High" : (confidence >= 0.55 ? "Medium" : "Low")
    }
}

enum MeasureConfidence {
    static func detection(_ s: String) -> Double {
        switch s.lowercased() {
        case "high": return 0.9
        case "medium": return 0.7
        case "low": return 0.45
        case "manual": return 1.0
        case "simulated": return 0.8
        default: return 0.5
        }
    }
}

// MARK: Per-object metrics

struct WallMetrics: Hashable {
    var wallId: String
    var length: Measure
    var height: Measure
    var thickness: Measure
    var grossArea: Measure
    var openingArea: Measure
    var netArea: Measure
    var glazedArea: Measure
    var volume: Measure
    /// Direction of the wall on the plan, 0...180° from the plan's +x axis.
    var planAngleDeg: Double
    /// Which way the room-facing normal points on the plan ("N", "NE", ... with plan +y as N).
    var facing: String
    var isExterior: Bool
    var adjacentRoomIds: [String]
    var doorCount: Int
    var windowCount: Int
    var lossDb: BandValues
}

struct OpeningMetrics: Hashable {
    var openingId: String
    var width: Measure
    var height: Measure
    var area: Measure
    var sill: Measure
    var head: Measure
    /// Depth of the reveal (= wall thickness at the opening).
    var revealDepth: Measure
    var connectsRoomIds: [String]
    var lossDb: BandValues
}

struct RoomMetrics: Hashable {
    var roomId: String
    var area: Measure
    var perimeter: Measure
    /// Sides of the smallest rotated rectangle around the room.
    var length: Measure
    var width: Measure
    var ceilingHeight: Measure
    var volume: Measure
    var wallArea: Measure
    var windowArea: Measure
    /// Window area / wall area of the room.
    var glazingRatio: Measure
    var wallIds: [String]
    var doorIds: [String]
    var windowIds: [String]
    var apIds: [String]
    var objectIds: [String]
    var centroid: Vec2
}

struct APMetrics: Hashable {
    var apId: String
    var mountHeight: Measure
    var ceilingClearance: Measure?
    var roomId: String?
    var nearestWallId: String?
    var nearestWallDistance: Measure?
    var nearestAPId: String?
    var nearestAPDistance: Measure?
    var wallsToNearestAP: Int?
    var lossToNearestAP: BandValues?
}

struct FloorMetrics: Hashable {
    var grossArea: Measure
    var netRoomArea: Measure
    var outlinePerimeter: Measure
    var footprintLength: Measure
    var footprintWidth: Measure
    var wallLength: Measure
    var exteriorWallLength: Measure
    var interiorWallLength: Measure
    var wallArea: Measure
    var windowArea: Measure
    var doorCount: Int
    var windowCount: Int
    var openingCount: Int
    var glazingRatio: Measure
    var averageCeilingHeight: Measure
    var volume: Measure
    var apCount: Int
    var areaPerAP: Measure?
    var thicknessMeasuredShare: Measure
    var materialConfirmedShare: Measure
    var averageThicknessConfidence: Measure
    var wallAreaByMaterial: [(materialId: String, areaM2: Double)]
    var scanGaps: Int
    var components: Int

    static func == (a: FloorMetrics, b: FloorMetrics) -> Bool {
        a.grossArea == b.grossArea && a.wallLength == b.wallLength && a.apCount == b.apCount
    }
    func hash(into h: inout Hasher) { h.combine(grossArea); h.combine(wallLength); h.combine(apCount) }
}

// MARK: Calculator

struct FloorMeasurements {
    let floor: Floor
    let library: MaterialLibrary
    let outline: FloorOutline

    var walls: [String: WallMetrics] = [:]
    var openings: [String: OpeningMetrics] = [:]
    var rooms: [String: RoomMetrics] = [:]
    var aps: [String: APMetrics] = [:]
    var summary: FloorMetrics!

    init(floor: Floor, library: MaterialLibrary) {
        self.floor = floor
        self.library = library
        self.outline = FloorOutlineBuilder.build(floor: floor)
        computeRooms()      // room ceilings feed APs; rooms first
        computeWalls()
        computeOpenings()
        computeAPs()
        computeSummary()
    }

    // MARK: Lookups

    func room(containing p: Vec2) -> Room? {
        floor.rooms.first { $0.polygon.count >= 3 && pointInPolygon(p, $0.polygon) }
    }

    /// Ceiling height for a point: the room's measured ceiling, else the room's wall heights, else the floor's.
    func ceiling(at p: Vec2) -> Measure {
        if let r = room(containing: p), let m = rooms[r.id] { return m.ceilingHeight }
        return floorCeiling
    }

    private var floorCeiling: Measure {
        let hs = floor.walls.map { $0.baseM + $0.heightM }.sorted()
        if !hs.isEmpty {
            return Measure(hs[hs.count / 2], .m, confidence: 0.6, source: "median scanned wall height")
        }
        if let c = floor.ceilingHeightM { return Measure(c, .m, confidence: 0.4, source: "floor setting") }
        return Measure(2.7, .m, confidence: 0.1, source: "default 2.7 m")
    }

    // MARK: Rooms

    private mutating func computeRooms() {
        for r in floor.rooms where r.polygon.count >= 3 {
            let area = abs(polygonArea(r.polygon))
            var perimeter = 0.0
            for k in r.polygon.indices { perimeter += r.polygon[k].distance(to: r.polygon[(k + 1) % r.polygon.count]) }
            let rect = Self.minAreaRect(r.polygon)

            // Walls bounding this room: close to an edge of the room polygon and parallel to it.
            let edges = r.polygon.indices.map { Segment(a: r.polygon[$0], b: r.polygon[($0 + 1) % r.polygon.count]) }
            let wallIds = floor.walls.filter { w in
                edges.contains { e in
                    abs(e.direction.dot(w.segment.direction)) > 0.94
                        && e.distance(to: w.segment.midpoint) < max(0.35, w.thicknessM + 0.15)
                }
            }.map { $0.id }
            let roomWalls = floor.walls.filter { wallIds.contains($0.id) }
            let geomConf = roomWalls.isEmpty ? 0.5
                : roomWalls.map { MeasureConfidence.detection($0.detectionConfidence) }.reduce(0, +) / Double(roomWalls.count)

            let ceiling: Measure
            if let c = r.ceilingHeightM {
                let lidar = r.ceilingSource == "lidar_mesh"
                ceiling = Measure(c, .m, confidence: lidar ? 0.85 : 0.7, source: lidar ? "LiDAR mesh ceiling" : "entered by surveyor")
            } else if !roomWalls.isEmpty {
                let hs = roomWalls.map { $0.baseM + $0.heightM }.sorted()
                ceiling = Measure(hs[hs.count / 2], .m, confidence: geomConf * 0.85, source: "median height of the room's walls")
            } else {
                ceiling = floorCeiling
            }

            let doors = floor.openings.filter { $0.kind == .door && Self.opening($0, touches: r.polygon) }
            let windows = floor.openings.filter { $0.kind == .window && Self.opening($0, touches: r.polygon) }
            let windowArea = windows.reduce(0) { $0 + $1.widthM * $1.heightM }
            let wallArea = perimeter * ceiling.value
            let aps = floor.accessPoints.filter { pointInPolygon($0.position, r.polygon) }.map { $0.id }
            let objects = floor.obstacles.filter { pointInPolygon(polygonCentroid($0.polygon), r.polygon) }.map { $0.id }

            rooms[r.id] = RoomMetrics(
                roomId: r.id,
                area: Measure(area, .m2, confidence: geomConf, source: "floor polygon from scan"),
                perimeter: Measure(perimeter, .m, confidence: geomConf, source: "floor polygon from scan"),
                length: Measure(rect.length, .m, confidence: geomConf, source: "smallest bounding rectangle"),
                width: Measure(rect.width, .m, confidence: geomConf, source: "smallest bounding rectangle"),
                ceilingHeight: ceiling,
                volume: Measure(area * ceiling.value, .m3, confidence: min(geomConf, ceiling.confidence), source: "area × ceiling height"),
                wallArea: Measure(wallArea, .m2, confidence: min(geomConf, ceiling.confidence), source: "perimeter × ceiling height"),
                windowArea: Measure(windowArea, .m2, confidence: windows.isEmpty ? 0.6 : geomConf, source: "detected windows"),
                glazingRatio: Measure(wallArea > 0 ? windowArea / wallArea * 100 : 0, .percent,
                                      confidence: min(geomConf, ceiling.confidence), source: "window area / wall area"),
                wallIds: wallIds, doorIds: doors.map { $0.id }, windowIds: windows.map { $0.id },
                apIds: aps, objectIds: objects, centroid: polygonCentroid(r.polygon))
        }
    }

    private static func opening(_ o: Opening, touches poly: [Vec2]) -> Bool {
        if pointInPolygon(o.center, poly) { return true }
        let edges = poly.indices.map { Segment(a: poly[$0], b: poly[($0 + 1) % poly.count]) }
        return edges.contains { $0.distance(to: o.center) < 0.4 }
    }

    // MARK: Walls

    private mutating func computeWalls() {
        for w in floor.walls {
            let geom = MeasureConfidence.detection(w.detectionConfidence)
            let wallOpenings = floor.openings.filter { $0.wallId == w.id }
            let openingArea = wallOpenings.reduce(0) { $0 + min($1.widthM, w.length) * min($1.heightM, w.heightM) }
            let glazed = wallOpenings.filter { $0.kind == .window }.reduce(0) { $0 + $1.widthM * $1.heightM }
            let gross = w.length * w.heightM
            let measuredThickness = w.thicknessSource != .materialDefault
            let thickness = Measure(w.thicknessM, .m, confidence: w.thicknessConfidence, source: w.thicknessSource.label)

            let d = w.segment.direction
            var angle = atan2(d.y, d.x) * 180 / .pi
            if angle < 0 { angle += 180 }
            if angle >= 180 { angle -= 180 }

            // Facing: the side of the wall where the nearest room centroid lies.
            let normal = d.perpendicular
            let mid = w.segment.midpoint
            var facingNormal = normal
            if let r = floor.rooms.filter({ $0.polygon.count >= 3 })
                .min(by: { polygonCentroid($0.polygon).distance(to: mid) < polygonCentroid($1.polygon).distance(to: mid) }) {
                if (polygonCentroid(r.polygon) - mid).dot(normal) < 0 { facingNormal = normal * -1 }
            }

            let adjacent = rooms.values.filter { $0.wallIds.contains(w.id) }.map { $0.roomId }.sorted()
            walls[w.id] = WallMetrics(
                wallId: w.id,
                length: Measure(w.length, .m, confidence: geom, source: "RoomPlan wall surface"),
                height: Measure(w.heightM, .m, confidence: geom, source: "RoomPlan wall surface"),
                thickness: thickness,
                grossArea: Measure(gross, .m2, confidence: geom, source: "length × height"),
                openingArea: Measure(openingArea, .m2, confidence: geom, source: "doors, windows and openings in the wall"),
                netArea: Measure(max(0, gross - openingArea), .m2, confidence: geom, source: "gross − openings"),
                glazedArea: Measure(glazed, .m2, confidence: geom, source: "windows in the wall"),
                volume: Measure(max(0, gross - openingArea) * w.thicknessM, .m3,
                                confidence: min(geom, measuredThickness ? w.thicknessConfidence : 0.3),
                                source: "net area × thickness"),
                planAngleDeg: angle,
                facing: Self.compass(facingNormal),
                isExterior: outline.exteriorWallIds.contains(w.id),
                adjacentRoomIds: adjacent,
                doorCount: wallOpenings.filter { $0.kind == .door }.count,
                windowCount: wallOpenings.filter { $0.kind == .window }.count,
                lossDb: library.material(w.materialId).attenuation(thicknessM: w.thicknessM))
        }
    }

    static func compass(_ v: Vec2) -> String {
        var a = atan2(v.x, v.y) * 180 / .pi     // 0 = plan +y ("north" on the drawing), clockwise
        if a < 0 { a += 360 }
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int(((a + 22.5) / 45).rounded(.down)) % 8]
    }

    // MARK: Openings

    private mutating func computeOpenings() {
        for o in floor.openings {
            let geom = MeasureConfidence.detection(o.detectionConfidence)
            let wall = floor.wall(o.wallId)
            let reveal = wall.map { Measure($0.thicknessM, .m, confidence: $0.thicknessConfidence, source: $0.thicknessSource.label) }
                ?? Measure(0, .m, confidence: 0, source: "no parent wall")
            var connects: [String] = []
            if let w = wall {
                let n = w.segment.direction.perpendicular
                for side in [1.0, -1.0] {
                    let probe = o.center + n * (side * (w.thicknessM / 2 + 0.4))
                    if let r = room(containing: probe), !connects.contains(r.id) { connects.append(r.id) }
                }
            }
            openings[o.id] = OpeningMetrics(
                openingId: o.id,
                width: Measure(o.widthM, .m, confidence: geom, source: "RoomPlan \(o.kind.rawValue)"),
                height: Measure(o.heightM, .m, confidence: geom, source: "RoomPlan \(o.kind.rawValue)"),
                area: Measure(o.widthM * o.heightM, .m2, confidence: geom, source: "width × height"),
                sill: Measure(o.sillM, .m, confidence: geom * 0.95, source: "bottom above floor plane"),
                head: Measure(o.sillM + o.heightM, .m, confidence: geom * 0.95, source: "sill + height"),
                revealDepth: reveal,
                connectsRoomIds: connects,
                lossDb: library.material(o.materialId).attenuation(thicknessM: nil))
        }
    }

    // MARK: Access points

    private mutating func computeAPs() {
        for ap in floor.accessPoints {
            let heightConf = ap.placement == .arTap ? 0.85 : 0.4
            let mount = Measure(ap.mountHeightM, .m, confidence: heightConf,
                                source: ap.placement == .arTap ? "LiDAR raycast to the AP" : "typed in (plan tap)")
            let c = ceiling(at: ap.position)
            let clearance = Measure(c.value - ap.mountHeightM, .m, confidence: min(heightConf, c.confidence),
                                    source: "ceiling (\(c.source)) − mount height")

            let nearestWall = floor.walls.min { $0.segment.distance(to: ap.position) < $1.segment.distance(to: ap.position) }
            let others = floor.accessPoints.filter { $0.id != ap.id }
            func d3(_ o: AccessPoint) -> Double {
                let d = o.position.distance(to: ap.position), h = o.mountHeightM - ap.mountHeightM
                return (d * d + h * h).squareRoot()
            }
            let nearestAP = others.min { d3($0) < d3($1) }
            var crossings: [WallCrossing] = []
            if let n = nearestAP { crossings = APAnalysis.crossings(from: ap.position, to: n.position, floor: floor, library: library) }
            let planConf = ap.placement == .arTap ? 0.85 : 0.5

            aps[ap.id] = APMetrics(
                apId: ap.id, mountHeight: mount,
                ceilingClearance: c.confidence > 0.15 ? clearance : nil,
                roomId: room(containing: ap.position)?.id,
                nearestWallId: nearestWall?.id,
                nearestWallDistance: nearestWall.map {
                    Measure($0.segment.distance(to: ap.position), .m, confidence: planConf, source: "plan distance to wall centreline")
                },
                nearestAPId: nearestAP?.id,
                nearestAPDistance: nearestAP.map { Measure(d3($0), .m, confidence: planConf, source: "3D distance, same floor") },
                wallsToNearestAP: nearestAP == nil ? nil : crossings.count,
                lossToNearestAP: nearestAP == nil ? nil : crossings.reduce(BandValues.zero) { $0 + $1.attenuationDb })
        }
    }

    // MARK: Floor summary

    private mutating func computeSummary() {
        let wallLen = floor.walls.reduce(0) { $0 + $1.length }
        let extLen = floor.walls.filter { outline.exteriorWallIds.contains($0.id) }.reduce(0) { $0 + $1.length }
        let wallArea = walls.values.reduce(0) { $0 + $1.netArea.value }
        let windows = floor.openings.filter { $0.kind == .window }
        let windowArea = windows.reduce(0) { $0 + $1.widthM * $1.heightM }
        let extGross = walls.values.filter { $0.isExterior }.reduce(0) { $0 + $1.grossArea.value }
        let netRooms = rooms.values.reduce(0) { $0 + $1.area.value }
        let roomConf = rooms.isEmpty ? 0.3 : rooms.values.map { $0.area.confidence }.reduce(0, +) / Double(rooms.count)
        let geomConf = floor.walls.isEmpty ? 0
            : floor.walls.map { MeasureConfidence.detection($0.detectionConfidence) }.reduce(0, +) / Double(floor.walls.count)

        // Ceiling: area-weighted room ceilings, else the floor's.
        let ceiling: Measure
        if netRooms > 0 {
            let h = rooms.values.reduce(0) { $0 + $1.area.value * $1.ceilingHeight.value } / netRooms
            let c = rooms.values.reduce(0) { $0 + $1.area.value * $1.ceilingHeight.confidence } / netRooms
            ceiling = Measure(h, .m, confidence: c, source: "area-weighted room ceilings")
        } else {
            ceiling = floorCeiling
        }

        let rect = Self.minAreaRect(outline.polygon)
        var byMaterial: [String: Double] = [:]
        for w in floor.walls { byMaterial[w.materialId, default: 0] += walls[w.id]?.netArea.value ?? 0 }
        let n = Double(max(1, floor.walls.count))
        let outlineConf = outline.isClosed ? geomConf : geomConf * 0.6
        let gross = outline.areaM2

        summary = FloorMetrics(
            grossArea: Measure(gross, .m2, confidence: outlineConf,
                               source: outline.isClosed ? "stitched outline (closed)" : "stitched outline (has gaps)"),
            netRoomArea: Measure(netRooms, .m2, confidence: roomConf, source: "sum of room floor polygons"),
            outlinePerimeter: Measure(outline.perimeterM, .m, confidence: outlineConf, source: "stitched outline"),
            footprintLength: Measure(rect.length, .m, confidence: outlineConf, source: "smallest rectangle around the outline"),
            footprintWidth: Measure(rect.width, .m, confidence: outlineConf, source: "smallest rectangle around the outline"),
            wallLength: Measure(wallLen, .m, confidence: geomConf, source: "sum of wall lengths"),
            exteriorWallLength: Measure(extLen, .m, confidence: outlineConf, source: "walls on the outline"),
            interiorWallLength: Measure(wallLen - extLen, .m, confidence: outlineConf, source: "walls inside the outline"),
            wallArea: Measure(wallArea, .m2, confidence: geomConf, source: "net wall area (openings removed)"),
            windowArea: Measure(windowArea, .m2, confidence: geomConf, source: "detected windows"),
            doorCount: floor.openings.filter { $0.kind == .door }.count,
            windowCount: windows.count,
            openingCount: floor.openings.filter { $0.kind == .opening }.count,
            glazingRatio: Measure(extGross > 0 ? windowArea / extGross * 100 : 0, .percent, confidence: outlineConf * 0.9,
                                  source: "window area / exterior wall area"),
            averageCeilingHeight: ceiling,
            volume: Measure((netRooms > 0 ? netRooms : gross) * ceiling.value, .m3, confidence: min(roomConf, ceiling.confidence),
                            source: "floor area × ceiling height"),
            apCount: floor.accessPoints.count,
            areaPerAP: floor.accessPoints.isEmpty ? nil
                : Measure((gross > 0 ? gross : netRooms) / Double(floor.accessPoints.count), .m2, confidence: outlineConf,
                          source: "floor area / APs"),
            thicknessMeasuredShare: Measure(Double(floor.walls.filter { $0.thicknessSource != .materialDefault }.count) / n * 100,
                                            .percent, confidence: 1, source: "walls with measured thickness"),
            materialConfirmedShare: Measure(Double(floor.walls.filter { $0.materialSource == .confirmed }.count) / n * 100,
                                            .percent, confidence: 1, source: "walls with confirmed material"),
            averageThicknessConfidence: Measure(floor.walls.reduce(0) { $0 + $1.thicknessConfidence } / n * 100, .percent,
                                                confidence: 1, source: "mean thickness confidence"),
            wallAreaByMaterial: byMaterial.map { (materialId: $0.key, areaM2: $0.value) }.sorted { $0.areaM2 > $1.areaM2 },
            scanGaps: outline.openEnds.count,
            components: outline.components)
    }

    // MARK: Geometry helpers

    /// Smallest-area rectangle around a polygon (tests each hull edge direction). length >= width.
    static func minAreaRect(_ poly: [Vec2]) -> (length: Double, width: Double) {
        let hull = convexHull(poly)
        guard hull.count >= 3 else {
            if let b = Bounds2D(points: poly) { return (max(b.width, b.height), min(b.width, b.height)) }
            return (0, 0)
        }
        var best: (area: Double, l: Double, w: Double) = (.infinity, 0, 0)
        for k in hull.indices {
            let d = (hull[(k + 1) % hull.count] - hull[k]).normalized
            guard d.length > 0 else { continue }
            let n = d.perpendicular
            let us = hull.map { $0.dot(d) }, vs = hull.map { $0.dot(n) }
            let a = (us.max()! - us.min()!), b = (vs.max()! - vs.min()!)
            if a * b < best.area { best = (a * b, max(a, b), min(a, b)) }
        }
        return (best.l, best.w)
    }
}
