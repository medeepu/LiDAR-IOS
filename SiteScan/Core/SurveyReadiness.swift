import Foundation

// RF survey readiness: is this floor's data good enough for a reliable RF prediction?
//
// Kept separate from scan completeness on purpose. A floor can be fully scanned, with a closed
// outline and clean walls, and still be a poor RF model because its materials are guesses, its
// ceilings weren't measured or its APs sit at typed-in heights. Completeness answers "did we
// capture the space?"; readiness answers "can OpManager trust the RF numbers?".
//
// The score is a weighted mean of nine categories (weights from the 2 Dec review), each 0-100,
// leaving out categories that don't apply (no APs marked, no floor below). Every room gets a
// state (ready, needs verification, incomplete) and the floor gets a list of required actions,
// each pointing at the walls, room, AP or setting to fix. The scanning mode (SurveyEnvironment)
// adds its own rules.
//
// GUESS: weights, thresholds and the per-source credits are hand-set and should be tuned against
// field surveys (R4).
//
// Cost: one pass over walls, rooms, openings, obstacles and APs, plus the floor outline. A few
// milliseconds for a large floor; computed when the readiness screen or export opens, never
// during a scan.

enum ReadinessState: String, Codable, Hashable, Comparable, CaseIterable {
    case ready
    case verify
    case incomplete

    private var rank: Int { switch self { case .ready: return 0; case .verify: return 1; case .incomplete: return 2 } }
    static func < (a: ReadinessState, b: ReadinessState) -> Bool { a.rank < b.rank }

    var label: String {
        switch self {
        case .ready: return "Ready"
        case .verify: return "Needs verification"
        case .incomplete: return "Incomplete"
        }
    }

    /// Badge text for a whole floor.
    var floorBadge: String {
        switch self {
        case .ready: return "RF ready"
        case .verify: return "Review required"
        case .incomplete: return "Incomplete"
        }
    }

    var colorHex: String {
        switch self {
        case .ready: return "#2E9E6A"
        case .verify: return "#D9922E"
        case .incomplete: return "#D9534F"
        }
    }
}

enum ReadinessCategory: String, Codable, CaseIterable, Hashable, Identifiable {
    case geometry
    case wallMaterials = "wall_materials"
    case thickness
    case openings
    case ceilings
    case accessPoints = "access_points"
    case slab
    case obstacles
    case scanIntegrity = "scan_integrity"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .geometry: return "Geometry"
        case .wallMaterials: return "Wall materials"
        case .thickness: return "Wall thickness"
        case .openings: return "Doors and windows"
        case .ceilings: return "Ceilings"
        case .accessPoints: return "AP positioning"
        case .slab: return "Slab and floors"
        case .obstacles: return "RF obstacles"
        case .scanIntegrity: return "Scan coverage"
        }
    }

    /// Share of the score, out of 100.
    var weight: Double {
        switch self {
        case .geometry: return 15
        case .wallMaterials: return 20
        case .thickness: return 10
        case .openings: return 5
        case .ceilings: return 10
        case .accessPoints: return 20
        case .slab: return 10
        case .obstacles: return 5
        case .scanIntegrity: return 5
        }
    }
}

/// What an action opens in the app.
enum ReadinessTarget: Hashable {
    case walls([String])
    case openings([String])
    case obstacles([String])
    case room(String)
    case aps([String])
    case slab
    case alignment
    /// Scan again (a room, or the floor).
    case rescan(room: String?)

    var kind: String {
        switch self {
        case .walls: return "walls"
        case .openings: return "openings"
        case .obstacles: return "obstacles"
        case .room: return "room"
        case .aps: return "access_points"
        case .slab: return "slab"
        case .alignment: return "alignment"
        case .rescan: return "rescan"
        }
    }

    var ids: [String] {
        switch self {
        case .walls(let a), .openings(let a), .obstacles(let a), .aps(let a): return a
        case .room(let r): return [r]
        case .rescan(let r): return r.map { [$0] } ?? []
        case .slab, .alignment: return []
        }
    }
}

struct ReadinessAction: Identifiable, Hashable {
    var id: String
    var title: String
    var detail: String
    var severity: ReadinessState
    var category: ReadinessCategory
    var target: ReadinessTarget
    var roomId: String?
}

struct CategoryScore: Identifiable, Hashable {
    var category: ReadinessCategory
    /// 0...100.
    var score: Double
    /// False when the category doesn't apply to this floor (left out of the total).
    var applies: Bool
    var note: String
    var id: String { category.rawValue }
}

struct RoomReadiness: Identifiable, Hashable {
    var id: String
    var name: String
    var state: ReadinessState
    /// Short labels for the map, worst first ("Material unknown", "Ceiling not scanned").
    var issues: [String]
    /// Share of the room scanned at fair quality or better, when the scan recorded coverage.
    var coverage: Double?
}

struct FloorReadiness: Hashable {
    /// 0...100, RF readiness.
    var score: Int
    var state: ReadinessState
    /// 0...100, scan completeness (outline, coverage, scan quality). Not the same as readiness.
    var completeness: Int
    var categories: [CategoryScore]
    var rooms: [RoomReadiness]
    /// Most severe first.
    var actions: [ReadinessAction]
    var environment: SurveyEnvironment

    func room(_ id: String) -> RoomReadiness? { rooms.first { $0.id == id } }
    var incompleteCount: Int { actions.filter { $0.severity == .incomplete }.count }
}

enum SurveyReadiness {
    /// Export warns below this score (and still lets the surveyor continue).
    static let exportWarnBelow = 70
    static let readyAt = 85

    static func evaluate(floor f: Floor, project p: SiteProject, requireMountPhoto: Bool = true) -> FloorReadiness {
        let env = f.surveyEnvironment ?? .office
        let rules = env.rules
        let lib = p.materials
        let rf = p.rfSettings

        guard f.hasGeometry else {
            let cats = ReadinessCategory.allCases.map { CategoryScore(category: $0, score: 0, applies: true, note: "Not scanned yet") }
            return FloorReadiness(score: 0, state: .incomplete, completeness: 0, categories: cats, rooms: [],
                                  actions: [ReadinessAction(id: "scan", title: "Scan this floor", detail: "There is no plan yet.",
                                                            severity: .incomplete, category: .geometry, target: .rescan(room: nil))],
                                  environment: env)
        }

        var actions: [ReadinessAction] = []
        var roomIssues: [String: [(ReadinessState, String)]] = [:]
        func flag(_ room: String?, _ s: ReadinessState, _ text: String) {
            guard let room else { return }
            roomIssues[room, default: []].append((s, text))
        }
        let roomName: [String: String] = Dictionary(f.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        func named(_ id: String?) -> String {
            guard let id, let n = roomName[id], !n.trimmingCharacters(in: .whitespaces).isEmpty else { return "unnamed room" }
            return n
        }
        let areaTypeOf: [String: String] = Dictionary(f.rooms.map { r in
            (r.id, RFPlanning.areaType(of: r, rf: rf)?.id ?? rules.defaultAreaType ?? "")
        }, uniquingKeysWith: { a, _ in a })
        let isCritical: (String) -> Bool = { rules.criticalAreaTypes.contains(areaTypeOf[$0] ?? "") }

        // Which rooms each wall bounds; a wall's actions go to its most important room.
        let wallRooms = roomsOfWalls(f)
        func primaryRoom(_ w: Wall) -> String? {
            let rs = wallRooms[w.id] ?? []
            return rs.first(where: isCritical) ?? rs.first
        }

        var cats: [ReadinessCategory: CategoryScore] = [:]

        // Geometry: a closed outline and walls RoomPlan was sure of.
        let outline = FloorOutlineBuilder.build(floor: f)
        let gaps = outline.openEnds.count
        let outlineScore = outline.isClosed ? 100 : max(40, 100 - 15 * Double(max(1, gaps)))
        let lowWalls = f.walls.filter { $0.detectionConfidence == "low" }
        let firmShare = f.walls.isEmpty ? 0 : Double(f.walls.filter { $0.detectionConfidence == "high" || $0.detectionConfidence == "manual" }.count) / Double(f.walls.count)
        var geometry = 0.6 * outlineScore + 0.4 * firmShare * 100
        var geoNote = outline.isClosed ? "Closed outline" : "\(gaps) gap(s) in the outline"
        if !outline.isClosed {
            actions.append(ReadinessAction(id: "outline", title: "Close \(gaps) gap(s) in the floor outline",
                                           detail: "Scan the missing corners so the outline closes.", severity: .verify,
                                           category: .geometry, target: .rescan(room: nil), roomId: nil))
        }
        if !lowWalls.isEmpty {
            actions.append(ReadinessAction(id: "low_walls", title: "Re-scan \(lowWalls.count) low-confidence wall(s)",
                                           detail: "RoomPlan wasn't sure of these walls' position.", severity: .verify,
                                           category: .geometry, target: .walls(lowWalls.map { $0.id }), roomId: nil))
            for w in lowWalls { for r in wallRooms[w.id] ?? [] { flag(r, .verify, "Low-confidence wall") } }
        }
        if rules.requireBuildingAlignment, let b = f.buildingId,
           p.floors.contains(where: { $0.id != f.id && $0.buildingId == b }), !f.isAligned {
            geometry = min(geometry, 60)
            geoNote += ", not lined up with the building"
            actions.append(ReadinessAction(id: "align", title: "Line this floor up with its building",
                                           detail: "Stacked floors need a shared position for signal through the slab.",
                                           severity: .incomplete, category: .geometry, target: .alignment, roomId: nil))
        }
        cats[.geometry] = CategoryScore(category: .geometry, score: geometry, applies: true, note: geoNote)

        // Wall materials, weighted by length.
        var matSum = 0.0, lenSum = 0.0
        var unknownByRoom: [String?: [String]] = [:], weakByRoom: [String?: [String]] = [:]
        for w in f.walls {
            let len = max(0.1, w.length)
            lenSum += len
            let room = primaryRoom(w)
            let critical = (wallRooms[w.id] ?? []).contains(where: isCritical)
            switch w.materialSource {
            case .confirmed:
                matSum += len
            case .suggested:
                matSum += len * (w.materialConfidence >= 0.7 ? 0.75 : 0.5)
                if critical || w.materialConfidence < 0.6 { weakByRoom[room, default: []].append(w.id) }
            case .none:
                unknownByRoom[room, default: []].append(w.id)
            }
        }
        for (room, ids) in unknownByRoom.sorted(by: { ($0.key ?? "") < ($1.key ?? "") }) {
            actions.append(ReadinessAction(id: "mat_unknown_\(room ?? "floor")",
                                           title: room == nil ? "Confirm the material of \(ids.count) wall(s)" : "Confirm \(named(room)) wall material",
                                           detail: "\(ids.count) wall(s) with no identified material; the loss through them is a wide guess.",
                                           severity: .incomplete, category: .wallMaterials, target: .walls(ids), roomId: room))
            for id in ids { for r in wallRooms[id] ?? [] { flag(r, .incomplete, "Material unknown") } }
        }
        for (room, ids) in weakByRoom.sorted(by: { ($0.key ?? "") < ($1.key ?? "") }) {
            let critical = room.map(isCritical) ?? false
            actions.append(ReadinessAction(id: "mat_check_\(room ?? "floor")",
                                           title: room == nil ? "Check the material of \(ids.count) wall(s)" : "Check \(named(room)) wall material",
                                           detail: critical ? "Critical coverage area: suggested materials must be confirmed."
                                                            : "The app's suggestion is unsure. Confirm or change it.",
                                           severity: critical ? .incomplete : .verify, category: .wallMaterials,
                                           target: .walls(ids), roomId: room))
            for id in ids { for r in wallRooms[id] ?? [] { flag(r, critical ? .incomplete : .verify, "Material not confirmed") } }
        }
        let confirmedShare = lenSum > 0 ? f.walls.filter { $0.materialSource == .confirmed }.reduce(0) { $0 + max(0.1, $1.length) } / lenSum : 0
        cats[.wallMaterials] = CategoryScore(category: .wallMaterials, score: lenSum > 0 ? 100 * matSum / lenSum : 0, applies: true,
                                             note: "\(Int((confirmedShare * 100).rounded()))% of wall length confirmed")

        // Thickness, weighted by length. An unmeasured thin, light wall barely matters.
        var thSum = 0.0, heavy: [String] = []
        for w in f.walls {
            let len = max(0.1, w.length)
            if w.thicknessSource != .materialDefault || lib.assembly(w.assemblyId) != nil { thSum += len; continue }
            let m = lib.material(w.materialId)
            let loss5 = m.attenuation(thicknessM: w.thicknessM).ghz5
            if !m.scalesWithThickness { thSum += len * 0.8 }
            else if loss5 < 6 { thSum += len * 0.7 }
            else { thSum += len * 0.3 }
            if loss5 >= 10 { heavy.append(w.id) }
        }
        if !heavy.isEmpty {
            let sev: ReadinessState = rules.requireMeasuredHeavyWalls ? .incomplete : .verify
            actions.append(ReadinessAction(id: "thickness_heavy", title: "Measure the thickness of \(heavy.count) heavy wall(s)",
                                           detail: "These walls lose 10 dB or more at 5 GHz and use the material's typical thickness. Tap both faces of a door reveal in AR.",
                                           severity: sev, category: .thickness, target: .walls(heavy), roomId: nil))
            for id in heavy { for r in wallRooms[id] ?? [] { flag(r, sev, "Thickness assumed") } }
        }
        let measured = f.walls.filter { $0.thicknessSource != .materialDefault }.count
        cats[.thickness] = CategoryScore(category: .thickness, score: lenSum > 0 ? 100 * thSum / lenSum : 0, applies: true,
                                         note: "\(measured) of \(f.walls.count) wall(s) measured")

        // Doors and windows.
        if f.openings.isEmpty {
            cats[.openings] = CategoryScore(category: .openings, score: 100, applies: false, note: "None found")
        } else {
            let s = f.openings.reduce(0.0) { acc, o in
                acc + (o.materialSource == .confirmed ? 1 : (o.materialSource == .suggested ? 0.7 : 0.4))
            } / Double(f.openings.count)
            let unknown = f.openings.filter { $0.materialSource == .none }
            if !unknown.isEmpty {
                actions.append(ReadinessAction(id: "openings", title: "Confirm \(unknown.count) door or window material(s)",
                                               detail: "Glass, metal and fire doors lose very different amounts.", severity: .verify,
                                               category: .openings, target: .openings(unknown.map { $0.id }), roomId: nil))
            }
            cats[.openings] = CategoryScore(category: .openings, score: 100 * s, applies: true,
                                            note: "\(f.openings.count - unknown.count) of \(f.openings.count) identified")
        }

        // Ceilings, weighted by room area.
        if f.rooms.isEmpty {
            let s: Double = f.ceilingHeightM == nil ? 0 : 60
            cats[.ceilings] = CategoryScore(category: .ceilings, score: s, applies: true,
                                            note: f.ceilingHeightM == nil ? "Not measured" : "Floor wall height only")
        } else {
            var cSum = 0.0, aSum = 0.0, measuredRooms = 0
            for r in f.rooms {
                let a = max(1, abs(polygonArea(r.polygon)))
                aSum += a
                let c = Uncertainty.ceiling(r, floor: f)
                switch c.provenance.basis {
                case .measured, .entered, .confirmed:
                    cSum += a; measuredRooms += 1
                case .estimated:
                    let high = (c.heightM ?? 0) > 4
                    let sev: ReadinessState = rules.requireRoomCeilings || high ? .incomplete : .verify
                    cSum += a * (sev == .incomplete ? 0.2 : 0.6)
                    flag(r.id, sev, "Ceiling not scanned")
                    actions.append(ReadinessAction(id: "ceiling_\(r.id)", title: "Scan \(named(r.id)) ceiling",
                                                   detail: high ? "High ceiling: AP height and coverage depend on it."
                                                                : "The height comes from the walls. Tilt up at the ceiling in this room.",
                                                   severity: sev, category: .ceilings, target: .rescan(room: r.id), roomId: r.id))
                case .assumed:
                    flag(r.id, .incomplete, "Ceiling not scanned")
                    actions.append(ReadinessAction(id: "ceiling_\(r.id)", title: "Scan \(named(r.id)) ceiling",
                                                   detail: "No ceiling height for this room.", severity: .incomplete,
                                                   category: .ceilings, target: .rescan(room: r.id), roomId: r.id))
                }
            }
            cats[.ceilings] = CategoryScore(category: .ceilings, score: aSum > 0 ? 100 * cSum / aSum : 0, applies: true,
                                            note: "\(measuredRooms) of \(f.rooms.count) room(s) measured")
        }

        // Access points (surveyed ones; the planner's proposals don't count).
        let aps = f.accessPoints.filter { $0.planId == nil && $0.status != .toRemove }
        if aps.isEmpty {
            cats[.accessPoints] = CategoryScore(category: .accessPoints, score: 100, applies: false, note: "No APs marked on this floor")
        } else {
            var s = 0.0
            var typed: [String] = [], noModel: [String] = [], noPhoto: [String] = []
            for a in aps {
                let pos = Uncertainty.apPosition(a).basis == .measured ? 1.0 : 0.5
                let h = Uncertainty.apHeight(a).basis == .measured ? 1.0 : 0.4
                let model = (a.catalogId != nil || !a.model.isEmpty) ? 1.0 : 0
                let photo = (!requireMountPhoto || a.mountPhotoFile != nil || a.photoFile != nil) ? 1.0 : 0
                s += 0.3 * pos + 0.35 * h + 0.2 * model + 0.15 * photo
                if a.placement == .planTap { typed.append(a.id) }
                if model == 0 { noModel.append(a.id) }
                if photo == 0 { noPhoto.append(a.id) }
                let room = f.rooms.first { $0.polygon.count >= 3 && pointInPolygon(a.position, $0.polygon) }?.id
                if a.placement == .planTap { flag(room, .verify, "AP height typed") }
            }
            func apTitle(_ ids: [String], one: String, many: String) -> String {
                if ids.count == 1, let a = aps.first(where: { $0.id == ids[0] }) { return one.replacingOccurrences(of: "{ap}", with: a.name) }
                return many.replacingOccurrences(of: "{n}", with: "\(ids.count)")
            }
            if !typed.isEmpty {
                actions.append(ReadinessAction(id: "ap_height", title: apTitle(typed, one: "Verify {ap} mounting height", many: "Verify {n} AP mounting heights"),
                                               detail: "Placed on the plan with a typed-in height. Tap the AP in AR to measure it.",
                                               severity: .verify, category: .accessPoints, target: .aps(typed), roomId: nil))
            }
            if !noModel.isEmpty {
                actions.append(ReadinessAction(id: "ap_model", title: apTitle(noModel, one: "Set the model of {ap}", many: "Set the model of {n} APs"),
                                               detail: "The model sets the antenna pattern and power.", severity: .verify,
                                               category: .accessPoints, target: .aps(noModel), roomId: nil))
            }
            if !noPhoto.isEmpty {
                actions.append(ReadinessAction(id: "ap_photo", title: apTitle(noPhoto, one: "Photograph {ap} as mounted", many: "Photograph {n} APs as mounted"),
                                               detail: "Lets someone in OpManager identify the device without a site visit.",
                                               severity: .verify, category: .accessPoints, target: .aps(noPhoto), roomId: nil))
            }
            let measuredAPs = aps.filter { $0.placement != .planTap }.count
            cats[.accessPoints] = CategoryScore(category: .accessPoints, score: 100 * s / Double(aps.count), applies: true,
                                                note: "\(measuredAPs) of \(aps.count) AP(s) measured with LiDAR")
        }

        // The slab, when there is a floor below in the same building.
        let below = p.floors.contains { $0.id != f.id && $0.level == f.level - 1 && $0.buildingId == f.buildingId && $0.hasGeometry }
        if below {
            let set = f.slabMaterialId != nil
            if !set {
                actions.append(ReadinessAction(id: "slab", title: "Set the slab material under \(f.name.isEmpty ? "this floor" : f.name)",
                                               detail: "Signal from the floor below passes through it. The site default is used for now.",
                                               severity: .verify, category: .slab, target: .slab, roomId: nil))
            }
            let measured = f.slabThicknessM != nil
            cats[.slab] = CategoryScore(category: .slab, score: set ? (measured ? 100 : 90) : 50, applies: true,
                                        note: set ? (measured ? "Set for this floor, thickness measured" : "Set for this floor, typical thickness")
                                                  : "Site default")
        } else {
            cats[.slab] = CategoryScore(category: .slab, score: 100, applies: false, note: "No floor below")
        }

        // Obstacles: materials, and how full the racks are.
        if f.obstacles.isEmpty {
            cats[.obstacles] = CategoryScore(category: .obstacles, score: 100, applies: false, note: "None found")
        } else {
            var s = 0.0
            var noFill: [String] = [], unconfirmed: [String] = []
            for o in f.obstacles {
                var v = o.materialSource == .confirmed ? 1.0 : (o.materialSource == .suggested ? 0.7 : 0.4)
                if rules.requireRackFill && isRack(o) && o.rackFill == nil { v = min(v, 0.2); noFill.append(o.id) }
                if rules.requireConfirmedObstacles && o.materialSource != .confirmed { unconfirmed.append(o.id) }
                s += v
            }
            if !noFill.isEmpty {
                actions.append(ReadinessAction(id: "rack_fill", title: "Set how full \(noFill.count) rack(s) are",
                                               detail: "Stock in the racks sets most of the loss in a warehouse.", severity: .incomplete,
                                               category: .obstacles, target: .obstacles(noFill), roomId: nil))
            }
            if !unconfirmed.isEmpty {
                actions.append(ReadinessAction(id: "obstacle_material", title: "Confirm the material of \(unconfirmed.count) object(s)",
                                               detail: "Racks, cages and cabinets: metal blocks far more than wood.", severity: .verify,
                                               category: .obstacles, target: .obstacles(unconfirmed), roomId: nil))
            }
            cats[.obstacles] = CategoryScore(category: .obstacles, score: 100 * s / Double(f.obstacles.count), applies: true,
                                             note: "\(f.obstacles.count) object(s)")
        }

        // Scan coverage, per room when the scan recorded it.
        var roomCoverage: [String: Double] = [:]
        if let grid = f.coverage {
            for r in f.rooms where r.polygon.count >= 3 {
                let c = grid.fraction(inside: r.polygon)
                roomCoverage[r.id] = c
                if c < rules.minRoomCoverage {
                    flag(r.id, .incomplete, "Partly scanned")
                    actions.append(ReadinessAction(id: "coverage_\(r.id)", title: "Re-scan \(named(r.id))",
                                                   detail: "Only \(Int((c * 100).rounded()))% of the room was scanned well.",
                                                   severity: .incomplete, category: .scanIntegrity, target: .rescan(room: r.id), roomId: r.id))
                } else if c < rules.minRoomCoverage + 0.15 {
                    flag(r.id, .verify, "Partly scanned")
                }
            }
        }
        let coverage = f.scanStats?.coverage
            ?? (roomCoverage.isEmpty ? nil : roomCoverage.values.reduce(0, +) / Double(roomCoverage.count))
        cats[.scanIntegrity] = CategoryScore(category: .scanIntegrity, score: 100 * (coverage ?? firmShare), applies: true,
                                             note: coverage.map { "\(Int(($0 * 100).rounded()))% covered" } ?? "Coverage not recorded")

        // Totals.
        let ordered = ReadinessCategory.allCases.compactMap { cats[$0] }.map { c -> CategoryScore in
            var c = c; c.score = min(100, max(0, c.score)).rounded(); return c
        }
        let applied = ordered.filter { $0.applies }
        let wsum = applied.reduce(0) { $0 + $1.category.weight }
        let score = wsum > 0 ? Int((applied.reduce(0) { $0 + $1.score * $1.category.weight } / wsum).rounded()) : 0
        var state: ReadinessState = score >= readyAt ? .ready : (score >= exportWarnBelow ? .verify : .incomplete)
        if state == .ready && actions.contains(where: { $0.severity == .incomplete }) { state = .verify }

        let completeness = Int((0.4 * outlineScore + 0.3 * firmShare * 100 + 0.3 * 100 * (coverage ?? firmShare)).rounded())

        let rooms = f.rooms.map { r -> RoomReadiness in
            let list = (roomIssues[r.id] ?? []).sorted { $0.0 > $1.0 }
            var seen = Set<String>(), labels: [String] = []
            for (_, t) in list where seen.insert(t).inserted { labels.append(t) }
            return RoomReadiness(id: r.id, name: r.name, state: list.first?.0 ?? .ready, issues: labels, coverage: roomCoverage[r.id])
        }
        let sorted = actions.enumerated().sorted { a, b in
            a.element.severity != b.element.severity ? a.element.severity > b.element.severity : a.offset < b.offset
        }.map { $0.element }
        return FloorReadiness(score: score, state: state, completeness: min(100, max(0, completeness)), categories: ordered,
                              rooms: rooms, actions: sorted, environment: env)
    }

    /// Racking, shelving and IT racks: their fill sets their loss.
    static func isRack(_ o: Obstacle) -> Bool {
        let c = o.category.lowercased()
        return c.contains("rack") || c == "shelving" || (c == "storage" && o.heightM >= 1.5)
    }

    /// For each wall, the rooms whose outline runs along it.
    static func roomsOfWalls(_ f: Floor) -> [String: [String]] {
        var out: [String: [String]] = [:]
        let cosTol = cos(15 * Double.pi / 180)
        for w in f.walls {
            let len = w.length
            guard len > 0.05 else { continue }
            let dir = (w.end - w.start) * (1 / len)
            let mid = (w.start + w.end) * 0.5
            let tol = 0.35 + w.thicknessM / 2
            for r in f.rooms where r.polygon.count >= 3 {
                for i in r.polygon.indices {
                    let s = Segment(a: r.polygon[i], b: r.polygon[(i + 1) % r.polygon.count])
                    guard s.length > 0.05, abs(s.direction.dot(dir)) >= cosTol, s.distance(to: mid) <= tol else { continue }
                    out[w.id, default: []].append(r.id)
                    break
                }
            }
        }
        return out
    }
}
