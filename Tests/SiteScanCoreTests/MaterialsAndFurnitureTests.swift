import XCTest
@testable import SiteScanCore

/// 0.15: likely wall materials after a scan, grouped confirmation, and furniture shapes.
final class MaterialsAndFurnitureTests: XCTestCase {

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2, thickness: Double = 0.1, measured: Bool = false) -> Wall {
        Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: thickness,
             thicknessSource: measured ? .twoSided : .materialDefault, thicknessConfidence: 0.1,
             materialId: MaterialLibrary.unknownId, materialSource: .none, materialConfidence: 0, detectionConfidence: "high")
    }

    /// Two rooms side by side, 4 x 3 m each, sharing the wall at x = 4.
    private func twoRooms() -> Floor {
        var f = Floor(id: "f", name: "F", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.walls = [
            wall("s", Vec2(0, 0), Vec2(8, 0)), wall("e", Vec2(8, 0), Vec2(8, 3)),
            wall("n", Vec2(8, 3), Vec2(0, 3)), wall("w", Vec2(0, 3), Vec2(0, 0)),
            wall("mid", Vec2(4, 0), Vec2(4, 3)),
        ]
        f.rooms = [Room(id: "r1", name: "A", polygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)]),
                   Room(id: "r2", name: "B", polygon: [Vec2(4, 0), Vec2(8, 0), Vec2(8, 3), Vec2(4, 3)])]
        return f
    }

    func testOuterAndInnerWallsFromRooms() {
        let f = twoRooms()
        let p = WallMaterialPriors.positions(walls: f.walls, rooms: f.rooms)
        XCTAssertEqual(p["mid"], .interior)
        for id in ["s", "e", "n", "w"] { XCTAssertEqual(p[id], .exterior, id) }
    }

    func testEveryUnknownWallGetsASuggestion() {
        var f = twoRooms()
        let profile = ConstructionProfile.suggested(environment: .office, region: "US")
        let r = WallMaterialPriors.apply(to: &f, profile: profile, library: .defaults)
        XCTAssertEqual(r.suggested, 5)
        XCTAssertFalse(f.walls.contains { $0.materialId == MaterialLibrary.unknownId })
        XCTAssertTrue(f.walls.allSatisfy { $0.materialSource == .suggested })
        XCTAssertEqual(f.walls.first { $0.id == "mid" }?.materialId, "drywall")
        XCTAssertEqual(f.walls.first { $0.id == "s" }?.materialId, "concrete")
        // A prior alone stays below the "likely" bar, so readiness still asks for a check.
        XCTAssertTrue(f.walls.allSatisfy { $0.materialConfidence <= 0.45 })
        // Unmeasured walls take the material's typical thickness.
        XCTAssertEqual(f.walls.first { $0.id == "s" }?.thicknessM ?? 0, MaterialLibrary.defaults.material("concrete").typicalThicknessM, accuracy: 1e-9)
    }

    func testThickMeasuredInnerWallIsNotDrywall() {
        var f = twoRooms()
        f.walls[4] = wall("mid", Vec2(4, 0), Vec2(4, 3), thickness: 0.24, measured: true)
        WallMaterialPriors.apply(to: &f, profile: ConstructionProfile.suggested(environment: .office, region: "US"), library: .defaults)
        let mid = f.walls[4]
        XCTAssertNotEqual(mid.materialId, "drywall")
        XCTAssertEqual(mid.thicknessM, 0.24, accuracy: 1e-9)   // measured thickness kept
    }

    func testCameraLabelsMoveTheSuggestion() {
        var f = twoRooms()
        let labels = ["mid": [ClassifierLabel(identifier: "brick_wall", confidence: 0.9)]]
        WallMaterialPriors.apply(to: &f, profile: ConstructionProfile.suggested(environment: .office, region: "US"),
                                 library: .defaults, labels: labels)
        XCTAssertEqual(f.walls[4].materialId, "brick")
        XCTAssertTrue(f.walls[4].materialGuesses.contains { $0.materialId == "drywall" })
    }

    func testWindowWallSuggestsGlazing() {
        var f = twoRooms()
        f.openings = [Opening(id: "win1", wallId: "s", kind: .window, offsetM: 4, widthM: 6.5, heightM: 1.5, sillM: 0.9,
                              materialId: "window_glass", materialSource: .suggested, isOpen: nil, detectionConfidence: "high",
                              center: Vec2(4, 0))]
        WallMaterialPriors.apply(to: &f, profile: ConstructionProfile.suggested(environment: .office, region: "US"), library: .defaults)
        XCTAssertEqual(f.walls[0].materialId, "glass_double")
    }

    func testConfirmedAndSuggestedWallsAreLeftAlone() {
        var f = twoRooms()
        f.walls[0].materialId = "brick"; f.walls[0].materialSource = .confirmed
        f.walls[1].materialId = "block"; f.walls[1].materialSource = .suggested; f.walls[1].materialConfidence = 0.6
        let r = WallMaterialPriors.apply(to: &f, profile: ConstructionProfile.suggested(environment: .office, region: "US"), library: .defaults)
        XCTAssertEqual(r.suggested, 3)
        XCTAssertEqual(f.walls[0].materialId, "brick")
        XCTAssertEqual(f.walls[1].materialId, "block")
    }

    func testSiteConfirmedProfileIsTrustedMore() {
        var f = twoRooms()
        var p = ConstructionProfile(exteriorMaterialId: "brick_double", interiorMaterialId: "brick")
        p.confirmed = true
        WallMaterialPriors.apply(to: &f, profile: p, library: .defaults)
        XCTAssertEqual(f.walls[4].materialId, "brick")
        XCTAssertGreaterThanOrEqual(f.walls[4].materialConfidence, 0.6)
    }

    func testHomeProfileDependsOnRegion() {
        XCTAssertEqual(ConstructionProfile.suggested(environment: .home, region: "US").interiorMaterialId, "drywall")
        XCTAssertEqual(ConstructionProfile.suggested(environment: .home, region: "IN").interiorMaterialId, "brick")
    }

    func testGroupsAndGroupConfirm() {
        var f = twoRooms()
        WallMaterialPriors.apply(to: &f, profile: ConstructionProfile.suggested(environment: .office, region: "US"), library: .defaults)
        let g = MaterialConfirm.groups(floor: f)
        XCTAssertEqual(g.count, 2)
        XCTAssertEqual(g.first?.position, .exterior)
        XCTAssertEqual(g.first?.wallIds.count, 4)
        MaterialConfirm.set("brick_double", walls: Set(g[0].wallIds), in: &f, library: .defaults)
        XCTAssertEqual(f.walls.filter { $0.materialSource == .confirmed }.count, 4)
        let after = MaterialConfirm.groups(floor: f)
        XCTAssertEqual(after.last?.allConfirmed, true)
    }

    // MARK: Furniture

    private func object(_ category: String, center c: Vec2, sizeX: Double, sizeZ: Double, height: Double = 0.8,
                        attributes: [String]? = nil) -> Obstacle {
        let hx = sizeX / 2, hz = sizeZ / 2
        return Obstacle(id: "o1", category: category, materialId: "furniture_light", materialSource: .suggested,
                        polygon: [c + Vec2(-hx, -hz), c + Vec2(hx, -hz), c + Vec2(hx, hz), c + Vec2(-hx, hz)],
                        heightM: height, baseM: 0, detectionConfidence: "high", attributes: attributes)
    }

    func testSofaBackGoesAgainstTheWall() throws {
        let f = twoRooms()
        // 2.2 m sofa along the south wall, 0.3 m from it.
        let o = object("sofa", center: Vec2(2, 0.8), sizeX: 2.2, sizeZ: 0.9)
        let s = try XCTUnwrap(FurnitureShapes.infer(o, walls: f.walls, rooms: f.rooms))
        XCTAssertEqual(s.kind, .sofa)
        XCTAssertEqual(s.width, 2.2, accuracy: 1e-9)
        // The back (+y local) points at the wall (smaller plan y).
        XCTAssertLessThan(s.world(0, s.depth / 2).y, s.world(0, -s.depth / 2).y)
        XCTAssertGreaterThanOrEqual(FurnitureShapes.detailLines(s).count, 3)   // back + two arms (+ cushions)
    }

    func testBedHeadAtShortEndAgainstWall() throws {
        let f = twoRooms()
        // 1.6 x 2.0 m bed against the west wall (head at x = 0).
        let o = object("bed", center: Vec2(1.1, 1.5), sizeX: 2.0, sizeZ: 1.6, height: 0.55)
        let s = try XCTUnwrap(FurnitureShapes.infer(o, walls: f.walls, rooms: f.rooms))
        XCTAssertEqual(s.width, 1.6, accuracy: 1e-9)
        XCTAssertEqual(s.depth, 2.0, accuracy: 1e-9)
        XCTAssertLessThan(s.world(0, s.depth / 2).x, 0.2)
        XCTAssertEqual(FurnitureShapes.blocks(s, height: 0.55).count, 4)   // mattress, headboard, 2 pillows
    }

    func testRoundTableFromAttributeAndLSofaFromTrace() throws {
        let f = twoRooms()
        let t = object("table", center: Vec2(6, 1.5), sizeX: 1.2, sizeZ: 1.2, height: 0.75, attributes: ["table:circularelliptic"])
        let ts = try XCTUnwrap(FurnitureShapes.infer(t, walls: f.walls, rooms: f.rooms))
        XCTAssertEqual(ts.outline, .round)
        XCTAssertTrue(ts.dining)
        XCTAssertEqual(abs(polygonArea(FurnitureShapes.outline(ts))), Double.pi * 0.36, accuracy: 0.05)

        // L-shaped sofa 2.6 x 1.6 m; the trace leaves the front-left quadrant empty.
        var l = object("sofa", center: Vec2(2, 1.5), sizeX: 2.6, sizeZ: 1.6)
        l.footprint = [Vec2(0.7, 0.7), Vec2(3.3, 0.7), Vec2(3.3, 2.3), Vec2(2.4, 2.3), Vec2(2.4, 1.6), Vec2(0.7, 1.6)]
        let ls = try XCTUnwrap(FurnitureShapes.infer(l, walls: f.walls, rooms: f.rooms))
        XCTAssertEqual(ls.outline, .lShaped)
        let outline = FurnitureShapes.outline(ls)
        XCTAssertEqual(outline.count, 6)
        XCTAssertFalse(pointInPolygon(Vec2(1.3, 2.0), outline))   // the empty corner stays empty
        XCTAssertTrue(pointInPolygon(Vec2(2.9, 2.0), outline))    // the chaise
    }

    func testTraceIgnoresTheWallBehindASofa() {
        let f = twoRooms()
        var obstacles = [object("sofa", center: Vec2(2, 0.5), sizeX: 2.0, sizeZ: 0.8)]
        var samples: [MeshSample] = []
        // Sofa points, plus a dense line of wall vertices at y = 0 (inside the grown box).
        for i in 0..<40 { for j in 0..<16 { samples.append(MeshSample(p: Vec3(1.0 + Double(i) * 0.05, 0.4, -(0.15 + Double(j) * 0.045)), cls: .seat)) } }
        for i in 0..<60 { samples.append(MeshSample(p: Vec3(0.9 + Double(i) * 0.04, 0.5, 0.0), cls: .unclassified)) }
        ObjectShape.refine(&obstacles, samples: samples, floorY: 0, walls: f.walls)
        let fp = obstacles[0].footprint ?? []
        XCTAssertFalse(fp.isEmpty)
        XCTAssertGreaterThan(fp.map { $0.y }.min() ?? 0, 0.06)
    }

    func testOtherObjectsKeepTheirOutline() {
        let f = twoRooms()
        let o = object("storage", center: Vec2(6, 1), sizeX: 1, sizeZ: 0.4)
        XCTAssertNil(FurnitureShapes.infer(o, walls: f.walls))
        XCTAssertEqual(f.drawOutline(o), o.outline)
    }

    // MARK: 0.15.1: office scans

    func testOfficeRoomIsNotDining() {
        var rooms = [Room(id: "r1", name: "Dining", polygon: [Vec2(0, 0), Vec2(12, 0), Vec2(12, 10), Vec2(0, 10)], category: "diningRoom"),
                     Room(id: "r2", name: "Bathroom", polygon: [Vec2(12, 0), Vec2(14, 0), Vec2(14, 2), Vec2(12, 2)], category: "bathroom")]
        let objs = (0..<6).map { i in object(i % 2 == 0 ? "table" : "chair", center: Vec2(2 + Double(i), 5), sizeX: 0.5, sizeZ: 0.5) }
        XCTAssertEqual(RoomNaming.apply(&rooms, obstacles: objs, environment: .office), 1)
        XCTAssertEqual(rooms[0].name, "Open office")
        XCTAssertEqual(rooms[0].category, "open_plan")
        XCTAssertEqual(rooms[1].name, "Bathroom")
        var home = [Room(id: "r1", name: "Dining", polygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 4)], category: "diningRoom")]
        XCTAssertEqual(RoomNaming.apply(&home, obstacles: objs, environment: .home), 0)
    }

    func testMissedDesksAndChairsFoundInTheMesh() {
        let f = twoRooms()
        var samples: [MeshSample] = []
        // A 3 x 0.8 m desk top at 0.74 m, rotated 30 degrees, centred at (6, 1.5).
        let u = Vec2(cos(0.52), sin(0.52)), v = u.perpendicular
        for i in 0...60 { for j in 0...16 {
            let p = Vec2(6, 1.5) + u * (Double(i) * 0.05 - 1.5) + v * (Double(j) * 0.05 - 0.4)
            samples.append(MeshSample(p: Vec3(p.x, 0.74, -p.y), cls: .table))
        } }
        // A chair seat 0.5 x 0.5 at 0.48 m, and a second desk already found by RoomPlan.
        for i in 0...10 { for j in 0...10 {
            samples.append(MeshSample(p: Vec3(2 + Double(i) * 0.05, 0.48, -(1.2 + Double(j) * 0.05)), cls: .seat))
        } }
        let known = object("table", center: Vec2(2, 2.4), sizeX: 1.6, sizeZ: 0.8, height: 0.74)
        for i in 0...30 { for j in 0...14 {
            samples.append(MeshSample(p: Vec3(1.25 + Double(i) * 0.05, 0.74, -(2.05 + Double(j) * 0.05)), cls: .table))
        } }
        let found = MeshFurniture.missing(samples: samples, floorY: 0, existing: [known], walls: f.walls)
        XCTAssertEqual(found.filter { $0.category == "table" }.count, 1)
        XCTAssertEqual(found.filter { $0.category == "chair" }.count, 1)
        let desk = found.first { $0.category == "table" }!
        let dims = FloorMeasurements.minAreaRect(desk.polygon)
        XCTAssertEqual(max(dims.length, dims.width), 3.1, accuracy: 0.2)
        XCTAssertEqual(min(dims.length, dims.width), 0.9, accuracy: 0.2)
        XCTAssertEqual(desk.heightM, 0.74, accuracy: 0.02)
        XCTAssertNotEqual(desk.id, known.id)
    }

    func testChairFacesItsDesk() throws {
        let f = twoRooms()
        let desk = object("table", center: Vec2(2, 1.5), sizeX: 1.6, sizeZ: 0.8, height: 0.74)
        var chair = object("chair", center: Vec2(2, 2.3), sizeX: 0.55, sizeZ: 0.55, height: 1.0, attributes: ["chair:swivel"])
        chair.id = "c1"
        let s = try XCTUnwrap(FurnitureShapes.infer(chair, walls: f.walls, rooms: f.rooms, others: [desk, chair]))
        // Back (local +y) is on the far side from the desk (larger y).
        XCTAssertGreaterThan(s.world(0, s.depth / 2).y, s.world(0, -s.depth / 2).y)
        XCTAssertEqual(s.outline, .round)
    }

    func testApUnderCableTrayIsFound() {
        // Exposed slab at 4.5 m, a 0.4 m wide tray at 3.8 m along x, an AP (0.22 m) hanging under it.
        var samples: [MeshSample] = []
        var x = 0.0
        while x <= 6 {
            var y = 0.0
            while y <= 3 { samples.append(MeshSample(p: Vec3(x, 4.5, -y), cls: .ceiling)); y += 0.05 }
            var t = 1.3
            while t <= 1.7 { samples.append(MeshSample(p: Vec3(x, 3.8, -t), cls: .unclassified)); t += 0.04 }
            x += 0.04
        }
        var a = 2.9
        while a <= 3.12 {
            var b = 1.39
            while b <= 1.61 { samples.append(MeshSample(p: Vec3(a, 3.64, -b), cls: .unclassified)); b += 0.03 }
            a += 0.03
        }
        let found = CeilingDevices.findHanging(samples: samples, floorY: 0, walls: [])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.center.distance(to: Vec2(3.0, 1.5)) ?? 9, 0, accuracy: 0.1)
        XCTAssertEqual(found.first?.category, .accessPoint)
    }

    func testBeamsAndTraysAloneAreNotDevices() {
        var samples: [MeshSample] = []
        var x = 0.0
        while x <= 6 {
            var y = 0.0
            while y <= 3 { samples.append(MeshSample(p: Vec3(x, y > 1.3 && y < 1.7 ? 4.15 : 4.5, -y), cls: .ceiling)); y += 0.05 }
            x += 0.04
        }
        XCTAssertTrue(CeilingDevices.findHanging(samples: samples, floorY: 0, walls: []).isEmpty)
    }

    func testParkingMode() {
        XCTAssertEqual(SurveyEnvironment.parking.title, "Parking lot")
        XCTAssertEqual(ConstructionProfile.suggested(environment: .parking, region: "IN").interiorMaterialId, "concrete_reinforced")
        XCTAssertEqual(ConstructionProfile.suggested(environment: .office, region: "IN").exteriorMaterialId, "brick_double")
        XCTAssertEqual(AreaType.builtIn.contains { $0.id == "parking" }, true)
    }
}
