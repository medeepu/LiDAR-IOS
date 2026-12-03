import Foundation

// A made-up two-floor office (20 m x 12 m) for trying the app in the iOS Simulator,
// which has no LiDAR, camera or RoomPlan. Nothing here is real scan data.

enum DemoSite {

    // MARK: Layout description

    struct WallSpec {
        var a: Vec2
        var b: Vec2
        var material: String
        var thickness: Double
        var exterior: Bool
    }

    struct OpeningSpec {
        var kind: OpeningKind
        var center: Vec2
        var width: Double
        var height: Double
        var sill: Double
        var material: String
    }

    struct Layout {
        var walls: [WallSpec]
        var openings: [OpeningSpec]
        var rooms: [(String, [Vec2])]
        var obstacles: [(String, String, [Vec2], Double)]   // category, material, polygon, height
        var aps: [(String, Vec2)]
    }

    static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    /// Ground floor: offices to the south, server room / glass meeting room / kitchen to the north,
    /// a corridor between. Level 1 swaps the south offices for an open plan with cubicles.
    static func layout(level: Int) -> Layout {
        var walls: [WallSpec] = [
            // Exterior (reinforced concrete)
            WallSpec(a: Vec2(0, 0), b: Vec2(20, 0), material: "concrete", thickness: 0.25, exterior: true),
            WallSpec(a: Vec2(20, 0), b: Vec2(20, 12), material: "concrete", thickness: 0.25, exterior: true),
            WallSpec(a: Vec2(20, 12), b: Vec2(0, 12), material: "concrete", thickness: 0.25, exterior: true),
            WallSpec(a: Vec2(0, 12), b: Vec2(0, 0), material: "concrete", thickness: 0.25, exterior: true),
            // Corridor north side
            WallSpec(a: Vec2(0, 7), b: Vec2(5, 7), material: "block", thickness: 0.20, exterior: false),
            WallSpec(a: Vec2(5, 7), b: Vec2(11, 7), material: "glass", thickness: 0.012, exterior: false),
            WallSpec(a: Vec2(11, 7), b: Vec2(20, 7), material: "drywall", thickness: 0.12, exterior: false),
            // North partitions
            WallSpec(a: Vec2(5, 7), b: Vec2(5, 12), material: "block", thickness: 0.20, exterior: false),
            WallSpec(a: Vec2(11, 7), b: Vec2(11, 12), material: "glass", thickness: 0.012, exterior: false),
        ]
        var openings: [OpeningSpec] = [
            OpeningSpec(kind: .door, center: Vec2(2.5, 7), width: 0.9, height: 2.1, sill: 0, material: "door_metal"),
            OpeningSpec(kind: .door, center: Vec2(8, 7), width: 1.0, height: 2.1, sill: 0, material: "door_glass"),
            OpeningSpec(kind: .door, center: Vec2(15.5, 7), width: 0.9, height: 2.1, sill: 0, material: "door_wood"),
            OpeningSpec(kind: .window, center: Vec2(14, 12), width: 1.8, height: 1.2, sill: 0.9, material: "window_glass"),
            OpeningSpec(kind: .window, center: Vec2(17.5, 12), width: 1.8, height: 1.2, sill: 0.9, material: "window_glass"),
            OpeningSpec(kind: .window, center: Vec2(8, 12), width: 2.4, height: 1.4, sill: 0.8, material: "window_coated"),
            OpeningSpec(kind: .opening, center: Vec2(0, 6), width: 1.6, height: 2.2, sill: 0, material: "air"),
        ]
        var rooms: [(String, [Vec2])] = [
            ("Corridor", rect(0, 5, 20, 7)),
            ("Server room", rect(0, 7, 5, 12)),
            ("Meeting (glass)", rect(5, 7, 11, 12)),
            ("Kitchen", rect(11, 7, 20, 12)),
        ]
        var obstacles: [(String, String, [Vec2], Double)] = [
            ("server_rack", "server_rack", rect(0.6, 10.6, 1.2, 11.6), 2.0),
            ("server_rack", "server_rack", rect(1.4, 10.6, 2.0, 11.6), 2.0),
            ("refrigerator", "refrigerator", rect(18.9, 11.1, 19.7, 11.8), 1.8),
            ("table", "furniture_light", rect(6.5, 8.8, 9.5, 10.2), 0.75),
        ]
        var aps: [(String, Vec2)]

        if level == 0 {
            walls += [
                WallSpec(a: Vec2(0, 5), b: Vec2(6, 5), material: "drywall", thickness: 0.12, exterior: false),
                WallSpec(a: Vec2(6, 5), b: Vec2(12, 5), material: "drywall", thickness: 0.12, exterior: false),
                WallSpec(a: Vec2(12, 5), b: Vec2(20, 5), material: "brick", thickness: 0.23, exterior: false),
                WallSpec(a: Vec2(6, 0), b: Vec2(6, 5), material: "brick", thickness: 0.23, exterior: false),
                WallSpec(a: Vec2(12, 0), b: Vec2(12, 5), material: "drywall", thickness: 0.12, exterior: false),
            ]
            openings += [
                OpeningSpec(kind: .door, center: Vec2(3, 5), width: 0.9, height: 2.1, sill: 0, material: "door_wood"),
                OpeningSpec(kind: .door, center: Vec2(9, 5), width: 0.9, height: 2.1, sill: 0, material: "door_wood"),
                OpeningSpec(kind: .door, center: Vec2(16, 5), width: 1.6, height: 2.1, sill: 0, material: "door_glass"),
                OpeningSpec(kind: .window, center: Vec2(3, 0), width: 1.5, height: 1.2, sill: 0.9, material: "window_glass"),
                OpeningSpec(kind: .window, center: Vec2(9, 0), width: 1.5, height: 1.2, sill: 0.9, material: "window_glass"),
                OpeningSpec(kind: .window, center: Vec2(16, 0), width: 3.0, height: 1.4, sill: 0.8, material: "window_coated"),
            ]
            rooms += [("Office A", rect(0, 0, 6, 5)), ("Office B", rect(6, 0, 12, 5)), ("Open plan", rect(12, 0, 20, 5))]
            obstacles += [("storage", "metal_furniture", rect(10.8, 0.4, 11.6, 1.4), 1.9)]
            aps = [("AP-L0-01", Vec2(5, 6)), ("AP-L0-02", Vec2(16, 2.5)), ("AP-L0-03", Vec2(8, 9.5))]
        } else {
            walls += [
                WallSpec(a: Vec2(0, 5), b: Vec2(20, 5), material: "glass", thickness: 0.012, exterior: false),
            ]
            openings += [
                OpeningSpec(kind: .door, center: Vec2(10, 5), width: 1.8, height: 2.1, sill: 0, material: "door_glass"),
                OpeningSpec(kind: .window, center: Vec2(5, 0), width: 4.0, height: 1.4, sill: 0.8, material: "window_coated"),
                OpeningSpec(kind: .window, center: Vec2(15, 0), width: 4.0, height: 1.4, sill: 0.8, material: "window_coated"),
            ]
            rooms += [("Open plan", rect(0, 0, 20, 5))]
            for i in 0..<4 {
                let x = 2.0 + Double(i) * 4.5
                obstacles.append(("cubicle", "furniture_light", rect(x, 1.5, x + 3, 3.0), 1.4))
            }
            aps = [("AP-L1-01", Vec2(4, 2.5)), ("AP-L1-02", Vec2(15, 2.5)), ("AP-L1-03", Vec2(15, 9.5))]
        }
        return Layout(walls: walls, openings: openings, rooms: rooms, obstacles: obstacles, aps: aps)
    }

    // MARK: Finished demo project

    /// A fully worked example: walls with materials (some still unconfirmed), measured and
    /// default thicknesses, doors/windows, objects and APs on two floors.
    /// The demo site's name; the phone keeps at most one site with it.
    static let siteName = "Demo office (sample data)"

    static func project() -> SiteProject {
        var p = SiteProject.new(name: siteName)
        p.building = "Sample Tower"
        p.notes = "Made-up data for trying the app in the Simulator."
        p.client = "Example Ltd (sample)"
        p.address = "1 Sample Street"
        p.surveyor = "Demo surveyor"
        p.floors = [floor(level: 0, name: "Ground floor"), floor(level: 1, name: "1st floor")]
        // One AR-style measurement on the ground floor: the corridor length.
        p.floors[0].dimensions = [DimensionLine(id: "dim1", label: "Corridor", a: Vec2(0.2, 6), b: Vec2(19.8, 6),
                                                heightA: 1.2, heightB: 1.2, source: "ar_tap", createdAt: nil)]
        return p
    }

    static func floor(level: Int, name: String) -> Floor {
        let l = layout(level: level)
        var f = Floor(id: UUID().uuidString, name: name, level: level, elevationM: Double(level) * 3.5,
                      ceilingHeightM: 2.7, floorWorldY: 0)
        f.scannedAt = Date()

        f.walls = l.walls.enumerated().map { i, s in
            // Mix of states, so the inspector and export checks have something to show:
            // exterior walls only had one face scanned (default thickness); glass is unconfirmed.
            let measured = !s.exterior
            let confirmed = !(s.material == "glass" || (level == 1 && s.material == "drywall"))
            let lib = MaterialLibrary.defaults
            return Wall(
                id: "w\(i + 1)", start: s.a, end: s.b, heightM: 2.7,
                thicknessM: measured ? s.thickness : lib.material(s.material).typicalThicknessM,
                thicknessSource: measured ? (i % 3 == 0 ? .reveal : .twoSided) : .materialDefault,
                thicknessConfidence: measured ? 0.8 : 0.3,
                materialId: s.material, materialSource: confirmed ? .confirmed : .suggested,
                materialConfidence: confirmed ? 1 : 0.55,
                materialGuesses: confirmed ? [] : demoGuesses(for: s.material),
                detectionConfidence: s.exterior ? "high" : "medium",
                sourceIds: ["demo-\(level)-\(i + 1)"])
        }
        f.openings = attachOpenings(l.openings, to: f.walls)
        f.rooms = l.rooms.enumerated().map { i, r in
            // First room's ceiling "measured from the LiDAR mesh", to show the difference in confidence.
            Room(id: "r\(i + 1)", name: r.0, polygon: r.1, category: demoUse(r.0),
                 ceilingHeightM: i == 0 ? 2.74 : nil, ceilingSource: i == 0 ? "lidar_mesh" : nil)
        }
        f.obstacles = l.obstacles.enumerated().map { i, o in
            Obstacle(id: "o\(i + 1)", category: o.0, materialId: o.1, materialSource: .suggested,
                     polygon: o.2, heightM: o.3, baseM: 0, detectionConfidence: "medium")
        }
        f.accessPoints = l.aps.enumerated().map { i, a in
            var ap = AccessPoint(id: "ap\(level * 10 + i + 1)", name: a.0,
                                 mac: String(format: "02:00:00:00:%02x:%02x", level, i + 1),
                                 model: "Demo AP", position: a.1, mountHeightM: 2.7, mounting: .ceiling,
                                 placement: .planTap, notes: "Sample AP")
            ap.vendor = "Example Networks"
            ap.assetTag = String(format: "IT-%d%03d", level, i + 1)
            ap.status = i == 0 && level == 1 ? .planned : .existing
            return ap
        }
        addShapedObjects(&f)
        f.devices = demoDevices(level: level)
        return f
    }

    static func demoUse(_ roomName: String) -> String {
        let n = roomName.lowercased()
        if n.contains("meeting") || n.contains("board") { return "meeting" }
        if n.contains("corridor") || n.contains("hall") { return "corridor" }
        if n.contains("kitchen") { return "kitchen" }
        if n.contains("server") { return "server_room" }
        if n.contains("open") { return "open_plan" }
        if n.contains("lobby") || n.contains("reception") { return "lobby" }
        return "office"
    }

    static func demoGuesses(for material: String) -> [MaterialGuess] {
        switch material {
        case "glass":
            return [MaterialGuess(materialId: "glass", score: 0.55, reason: "camera: window 41%; weak LiDAR return (simulated)"),
                    MaterialGuess(materialId: "glass_coated", score: 0.3, reason: "camera: glass 22% (simulated)"),
                    MaterialGuess(materialId: "drywall", score: 0.15, reason: "camera: wall 12% (simulated)")]
        default:
            return [MaterialGuess(materialId: "drywall", score: 0.6, reason: "thin wall (12 cm); camera: wall 30% (simulated)"),
                    MaterialGuess(materialId: "cubicle", score: 0.25, reason: "camera: partition 18% (simulated)"),
                    MaterialGuess(materialId: "block", score: 0.15, reason: "medium wall (simulated)")]
        }
    }

    static func attachOpenings(_ specs: [OpeningSpec], to walls: [Wall]) -> [Opening] {
        var out: [Opening] = []
        for s in specs {
            let wall = walls
                .filter { $0.segment.distance(to: s.center) < 0.4 }
                .min { $0.segment.distance(to: s.center) < $1.segment.distance(to: s.center) }
            let offset = wall.map { (s.center - $0.start).dot($0.segment.direction) } ?? 0
            let prefix = s.kind == .door ? "d" : (s.kind == .window ? "win" : "op")
            out.append(Opening(
                id: IDMaker.next(prefix: prefix, existing: out.filter { $0.kind == s.kind }.map { $0.id }),
                wallId: wall?.id, kind: s.kind, offsetM: offset, widthM: s.width, heightM: s.height,
                sillM: s.sill, materialId: s.material, materialSource: s.kind == .opening ? .confirmed : .suggested,
                isOpen: s.kind == .door ? false : nil, detectionConfidence: "high", center: s.center))
        }
        return out
    }

    // MARK: Simulated scan

    /// What a RoomPlan scan of the layout would roughly produce: each room reports its own
    /// wall faces (zero thickness), so interior walls appear twice, a thickness apart, and
    /// exterior walls once (inner face). Materials are unknown. Grouped by room, in scan order.
    static func simulatedScanFaces(level: Int) -> [[Wall]] {
        let l = layout(level: level)
        var faces: [Wall] = []
        for (i, s) in l.walls.enumerated() {
            let seg = Segment(a: s.a, b: s.b)
            let n = seg.direction.perpendicular
            // Small, deterministic "scan noise" of a few millimetres.
            let jitter = Double((i * 37) % 7 - 3) / 1000
            func face(_ id: String, _ off: Double, reversed: Bool) -> Wall {
                let a = s.a + n * off, b = s.b + n * off
                return Wall(id: id, start: reversed ? b : a, end: reversed ? a : b, heightM: 2.7,
                            thicknessM: MaterialLibrary.unknown.typicalThicknessM, thicknessSource: .materialDefault,
                            thicknessConfidence: 0.1, materialId: MaterialLibrary.unknownId, materialSource: .none,
                            materialConfidence: 0, detectionConfidence: "high", sourceIds: [id])
            }
            if s.exterior || s.thickness < 0.04 {
                // One face only: exterior walls (inner face) and glass (too thin to see two faces).
                // Inner face only. Exterior walls run counter-clockwise, so the inside is on the left.
                faces.append(face("f\(i + 1)a", s.thickness / 2 + jitter, reversed: false))
            } else {
                faces.append(face("f\(i + 1)a", s.thickness / 2 + jitter, reversed: false))
                faces.append(face("f\(i + 1)b", -s.thickness / 2, reversed: true))
            }
        }
        // Group into "rooms" of a few faces each, just for the progress animation.
        return stride(from: 0, to: faces.count, by: 4).map { Array(faces[$0..<min($0 + 4, faces.count)]) }
    }

    /// Turns simulated faces into a floor the same way the real scan does: pair faces, attach openings.
    @discardableResult
    static func applySimulatedScan(to floor: inout Floor, faces: [Wall]) -> Int {
        let l = layout(level: floor.level >= 1 ? 1 : 0)
        var numbered = faces
        for i in numbered.indices { numbered[i].id = "w\(i + 1)" }
        let paired = WallThicknessEstimator.pairFaces(numbered)
        floor.walls = paired.walls
        floor.openings = attachOpenings(l.openings, to: paired.walls)
        floor.rooms = l.rooms.enumerated().map { i, r in Room(id: "r\(i + 1)", name: r.0, polygon: r.1) }
        floor.obstacles = l.obstacles.enumerated().map { i, o in
            Obstacle(id: "o\(i + 1)", category: o.0, materialId: o.1, materialSource: .suggested,
                     polygon: o.2, heightM: o.3, baseM: 0, detectionConfidence: "medium")
        }
        addShapedObjects(&floor)
        floor.ceilingHeightM = 2.7
        floor.floorWorldY = 0
        floor.scannedAt = Date()
        floor.scanFiles = []
        return paired.pairsFound
    }
}
