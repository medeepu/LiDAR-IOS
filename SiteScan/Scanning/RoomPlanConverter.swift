import Foundation
import RoomPlan
import simd

/// Converts RoomPlan output (a merged CapturedStructure, or rooms) into the plan-frame floor model.
enum RoomPlanConverter {

    struct Output {
        var walls: [Wall]
        var openings: [Opening]
        var obstacles: [Obstacle]
        var rooms: [Room]
        var floorWorldY: Double
        var ceilingHeightM: Double?
        var pairsFound: Int
    }

    static func convert(walls wallSurfaces: [CapturedRoom.Surface],
                        doors: [CapturedRoom.Surface],
                        windows: [CapturedRoom.Surface],
                        openings openingSurfaces: [CapturedRoom.Surface],
                        floors floorSurfaces: [CapturedRoom.Surface],
                        objects: [CapturedRoom.Object],
                        capturedRooms: [CapturedRoom],
                        library: MaterialLibrary) -> Output {

        // Floor plane height: lowest floor surface, else lowest wall bottom.
        let floorY: Double = {
            let fromFloors = floorSurfaces.map { Double($0.transform.columns.3.y) }
            if let y = fromFloors.min() { return y }
            let bottoms = wallSurfaces.map { Double($0.transform.columns.3.y - $0.dimensions.y / 2) }
            return bottoms.min() ?? 0
        }()

        // Walls
        var walls: [Wall] = []
        for (i, s) in wallSurfaces.enumerated() {
            let (a, b) = endpoints(of: s)
            let bottom = Double(s.transform.columns.3.y - s.dimensions.y / 2) - floorY
            walls.append(Wall(
                id: "w\(i + 1)", start: a, end: b,
                heightM: Double(s.dimensions.y), baseM: max(0, bottom),
                thicknessM: library.material(MaterialLibrary.unknownId).typicalThicknessM,
                thicknessSource: .materialDefault, thicknessConfidence: 0.1,
                materialId: MaterialLibrary.unknownId, materialSource: .none, materialConfidence: 0,
                detectionConfidence: confidenceString(s.confidence),
                sourceIds: [s.identifier.uuidString]))
        }

        // Pair the two faces of shared walls into one wall with a measured thickness.
        let paired = WallThicknessEstimator.pairFaces(walls)
        walls = paired.walls

        // Openings (doors, windows, open passages)
        var openings: [Opening] = []
        func addOpenings(_ list: [CapturedRoom.Surface], kind: OpeningKind) {
            for s in list {
                let center = vec3(s.transform.columns.3)
                let c2 = center.plan
                let wall = parentWall(for: s, center: c2, walls: walls)
                var offset = 0.0
                if let w = wall {
                    offset = (c2 - w.start).dot(w.segment.direction)
                }
                var isOpen: Bool? = nil
                if case .door(let open) = s.category { isOpen = open }
                let materialId: String
                switch kind {
                case .door: materialId = "door_wood"     // GUESS until confirmed
                case .window: materialId = "window_glass"
                case .opening: materialId = "air"
                }
                let sill = Double(s.transform.columns.3.y - s.dimensions.y / 2) - floorY
                openings.append(Opening(
                    id: IDMaker.next(prefix: kind == .door ? "d" : (kind == .window ? "win" : "op"),
                                     existing: openings.filter { $0.kind == kind }.map { $0.id }),
                    wallId: wall?.id, kind: kind, offsetM: offset,
                    widthM: Double(s.dimensions.x), heightM: Double(s.dimensions.y),
                    sillM: max(0, sill), materialId: materialId,
                    materialSource: kind == .opening ? .confirmed : .suggested,
                    isOpen: isOpen, detectionConfidence: confidenceString(s.confidence), center: c2))
            }
        }
        addOpenings(doors, kind: .door)
        addOpenings(windows, kind: .window)
        addOpenings(openingSurfaces, kind: .opening)

        // Objects -> obstacles (footprint rectangle)
        var obstacles: [Obstacle] = []
        for (i, o) in objects.enumerated() {
            let c = vec3(o.transform.columns.3)
            let poly = boxPolygon(of: o)
            let category = categoryName(o.category)
            obstacles.append(Obstacle(
                id: "o\(i + 1)", category: category,
                materialId: MaterialSuggester.obstacleMaterial(forCategory: category),
                materialSource: .suggested, polygon: poly,
                heightM: Double(o.dimensions.y), baseM: max(0, c.y - Double(o.dimensions.y) / 2 - floorY),
                detectionConfidence: confidenceString(o.confidence),
                shapeSource: "roomplan_box",
                attributes: attributeStrings(o)))
        }

        // Rooms: each captured room's floor polygon, else the bounding box of its walls.
        var rooms: [Room] = []
        for (i, r) in capturedRooms.enumerated() {
            var poly: [Vec2] = []
            if let f = r.floors.first, !f.polygonCorners.isEmpty {
                poly = f.polygonCorners.map { corner in
                    let w = f.transform * SIMD4<Float>(corner.x, corner.y, corner.z, 1)
                    return Vec3(Double(w.x), Double(w.y), Double(w.z)).plan
                }
            } else {
                let pts = r.walls.flatMap { s -> [Vec2] in let e = endpoints(of: s); return [e.0, e.1] }
                if let b = Bounds2D(points: pts) {
                    poly = [b.min, Vec2(b.max.x, b.min.y), b.max, Vec2(b.min.x, b.max.y)]
                }
            }
            let name = r.sections.first.map { sectionName($0.label) } ?? "Room \(i + 1)"
            rooms.append(Room(id: "r\(i + 1)", name: name, polygon: poly,
                              category: r.sections.first.map { String(describing: $0.label) }))
        }

        let ceiling = wallSurfaces.map { Double($0.dimensions.y) }.max()
        return Output(walls: walls, openings: openings, obstacles: obstacles, rooms: rooms,
                      floorWorldY: floorY, ceilingHeightM: ceiling, pairsFound: paired.pairsFound)
    }

    // MARK: Helpers

    /// An object's footprint rectangle on the plan (RoomPlan only gives an oriented box).
    static func boxPolygon(of o: CapturedRoom.Object) -> [Vec2] {
        let t = o.transform
        let p = vec3(t.columns.3).plan
        let xAxis = vec3(t.columns.0).plan.normalized
        let zAxis = vec3(t.columns.2).plan.normalized
        let hx = Double(o.dimensions.x) / 2, hz = Double(o.dimensions.z) / 2
        return [p - xAxis * hx - zAxis * hz, p + xAxis * hx - zAxis * hz,
                p + xAxis * hx + zAxis * hz, p - xAxis * hx + zAxis * hz]
    }

    /// RoomPlan's object attributes (iOS 17) as "sofa:lshaped", "table:circularelliptic",
    /// "table:dining", "chair:swivel". RoomPlan often leaves them empty; nil then.
    static func attributeStrings(_ o: CapturedRoom.Object) -> [String]? {
        let out: [String] = o.attributes.map { a in
            let typeName = String(describing: Swift.type(of: a)).split(separator: ".").last.map(String.init) ?? ""
            let kind = typeName.replacingOccurrences(of: "ShapeType", with: "").replacingOccurrences(of: "Type", with: "")
            return (kind + ":" + String(describing: a)).lowercased()
        }
        return out.isEmpty ? nil : out
    }

    static func vec3(_ c: SIMD4<Float>) -> Vec3 { Vec3(Double(c.x), Double(c.y), Double(c.z)) }

    /// A wall surface's local x axis runs along the wall; dimensions.x is its length.
    static func endpoints(of s: CapturedRoom.Surface) -> (Vec2, Vec2) {
        let c = vec3(s.transform.columns.3).plan
        let x = vec3(s.transform.columns.0).plan.normalized
        let half = Double(s.dimensions.x) / 2
        return (c - x * half, c + x * half)
    }

    static func parentWall(for s: CapturedRoom.Surface, center: Vec2, walls: [Wall]) -> Wall? {
        if let pid = s.parentIdentifier?.uuidString,
           let w = walls.first(where: { $0.sourceIds.contains(pid) }) {
            return w
        }
        // Fallback: nearest wall within 0.5 m.
        return walls
            .filter { $0.segment.distance(to: center) < 0.5 }
            .min { $0.segment.distance(to: center) < $1.segment.distance(to: center) }
    }

    static func confidenceString(_ c: CapturedRoom.Confidence) -> String {
        switch c {
        case .high: return "high"
        case .medium: return "medium"
        case .low: return "low"
        @unknown default: return "unknown"
        }
    }

    static func categoryName(_ c: CapturedRoom.Object.Category) -> String {
        // e.g. "storage", "refrigerator", "table". String(describing:) gives the case name.
        String(describing: c)
    }

    static func sectionName(_ label: CapturedRoom.Section.Label) -> String {
        switch label {
        case .bathroom: return "Bathroom"
        case .bedroom: return "Bedroom"
        case .diningRoom: return "Dining"
        case .kitchen: return "Kitchen"
        case .livingRoom: return "Living"
        case .unidentified: return "Room"
        @unknown default: return "Room"
        }
    }
}
