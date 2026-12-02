import XCTest
@testable import SiteScanCore

final class GeometryTests: XCTestCase {
    func testSegmentIntersection() {
        let a = Segment(a: Vec2(0, 0), b: Vec2(10, 0))
        let b = Segment(a: Vec2(5, -1), b: Vec2(5, 1))
        let hit = a.intersection(with: b)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.t, 0.5, accuracy: 1e-9)
        XCTAssertEqual(hit!.u, 0.5, accuracy: 1e-9)
        XCTAssertNil(a.intersection(with: Segment(a: Vec2(0, 1), b: Vec2(10, 1)))) // parallel
        XCTAssertNil(a.intersection(with: Segment(a: Vec2(11, -1), b: Vec2(11, 1)))) // misses
    }

    func testPlanFrameFlipsZ() {
        XCTAssertEqual(Vec3(1, 2, 3).plan, Vec2(1, -3))
    }

    func testVec2EncodesAsArray() throws {
        let data = try JSONEncoder().encode(Vec2(1.23456, -2))
        XCTAssertEqual(String(data: data, encoding: .utf8), "[1.235,-2]")
    }
}

final class WallThicknessTests: XCTestCase {
    private func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> Wall {
        Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: 0.12, thicknessSource: .materialDefault,
             thicknessConfidence: 0.1, materialId: MaterialLibrary.unknownId, materialSource: .none,
             materialConfidence: 0, detectionConfidence: "high", sourceIds: [id])
    }

    func testPairsTwoFacesIntoOneWall() {
        // Two faces of a 20 cm wall, scanned from two rooms.
        let faces = [wall("w1", Vec2(0, 0), Vec2(5, 0)), wall("w2", Vec2(5, 0.2), Vec2(0.5, 0.2))]
        let r = WallThicknessEstimator.pairFaces(faces)
        XCTAssertEqual(r.pairsFound, 1)
        XCTAssertEqual(r.walls.count, 1)
        let w = r.walls[0]
        XCTAssertEqual(w.thicknessM, 0.2, accuracy: 1e-6)
        XCTAssertEqual(w.thicknessSource, .twoSided)
        XCTAssertEqual(w.start.y, 0.1, accuracy: 1e-6, "moved to the centreline")
        XCTAssertEqual(Set(w.sourceIds), ["w1", "w2"])
    }

    func testDoesNotPairFarOrPerpendicularWalls() {
        let walls = [wall("w1", Vec2(0, 0), Vec2(5, 0)),
                     wall("w2", Vec2(0, 3), Vec2(5, 3)),       // 3 m away: a different wall
                     wall("w3", Vec2(0, 0.1), Vec2(0, 4))]     // perpendicular
        let r = WallThicknessEstimator.pairFaces(walls)
        XCTAssertEqual(r.pairsFound, 0)
        XCTAssertEqual(r.walls.count, 3)
    }

    func testPartialOverlapKeepsFaceInPairGroup() {
        // A long corridor face and a short room face covering only part of it... reversed:
        // the short face extends well past the long one's end, so it is kept and grouped.
        let walls = [wall("w1", Vec2(0, 0), Vec2(6, 0)), wall("w2", Vec2(4, 0.15), Vec2(9, 0.15))]
        let r = WallThicknessEstimator.pairFaces(walls)
        XCTAssertEqual(r.walls.count, 2)
        XCTAssertNotNil(r.walls[0].pairGroup)
        XCTAssertEqual(r.walls[0].pairGroup, r.walls[1].pairGroup)
    }

    func testRevealMeasurement() {
        let walls = [wall("w1", Vec2(0, 0), Vec2(5, 0))]
        let r = RevealMeasurement.measure(p1: Vec2(2, -0.1), p2: Vec2(2.02, 0.13), walls: walls)
        XCTAssertNotNil(r)
        XCTAssertEqual(r!.wallId, "w1")
        XCTAssertEqual(r!.thicknessM, 0.23, accuracy: 1e-6)
        XCTAssertLessThan(r!.angleErrorDegrees, 10)
    }
}

final class MaterialTests: XCTestCase {
    func testBandValuesJSONKeys() throws {
        let data = try JSONEncoder().encode(BandValues(8, 12, 14))
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Double]
        XCTAssertEqual(obj["2.4"], 8)
        XCTAssertEqual(obj["5"], 12)
        XCTAssertEqual(obj["6"], 14)
        XCTAssertEqual(try JSONDecoder().decode(BandValues.self, from: data), BandValues(8, 12, 14))
    }

    func testThicknessScaling() {
        let brick = MaterialLibrary.defaults.material("brick")
        let ref = brick.referenceThicknessM
        XCTAssertEqual(brick.attenuation(thicknessM: ref).ghz5, brick.attenuationDb.ghz5, accuracy: 1e-9)
        XCTAssertEqual(brick.attenuation(thicknessM: ref * 2).ghz5, brick.attenuationDb.ghz5 * 2, accuracy: 1e-9)
        XCTAssertEqual(brick.attenuation(thicknessM: 2.0).ghz5, brick.attenuationDb.ghz5 * 2, accuracy: 1e-9, "capped at 2x")
        let drywall = MaterialLibrary.defaults.material("drywall")
        XCTAssertEqual(drywall.attenuation(thicknessM: 0.3).ghz2_4, drywall.attenuationDb.ghz2_4, "drywall does not scale")
    }

    func testCatalogIsLargeAndConsistent() {
        let lib = MaterialLibrary.defaults
        XCTAssertGreaterThan(lib.materials.count, 60)
        XCTAssertEqual(Set(lib.materials.map { $0.id }).count, lib.materials.count, "ids are unique")
        for m in lib.materials where m.use != .opening {  // open passages have no loss
            XCTAssertNotNil(m.category, m.id)
            XCTAssertFalse(m.references?.isEmpty ?? true, m.id)
            XCTAssertGreaterThan(m.attenuationDb.ghz5, 0, m.id)
        }
        // Anchors from tool documentation.
        XCTAssertEqual(lib.material("drywall").attenuationDb.ghz5, 3)
        XCTAssertEqual(lib.material("concrete").attenuationDb.ghz5, 15)
    }

    func testITUModelBehaves() {
        // Loss grows with frequency and thickness for concrete; metal is opaque.
        let c10 = ITUP2040.slabLoss(.concrete, thicknessM: 0.10)
        let c20 = ITUP2040.slabLoss(.concrete, thicknessM: 0.20)
        XCTAssertLessThan(c10.ghz2_4, c10.ghz5)
        XCTAssertLessThan(c10.ghz5, c20.ghz5)
        XCTAssertEqual(c20.ghz5, 26.5, accuracy: 1.0) // matches an independent Python check of the same model
        XCTAssertEqual(ITUP2040.slabLossDb(.metal, thicknessM: 0.001, ghz: 5), 80)
        // Thin glass loss is dominated by reflection, so it is nearly flat across bands.
        let g = ITUP2040.slabLoss(.glass, thicknessM: 0.006)
        XCTAssertEqual(g.ghz2_4, g.ghz6, accuracy: 0.5)
    }

    func testSuggesterUsesThicknessAsTieBreaker() {
        let lib = MaterialLibrary.defaults
        let labels = [ClassifierLabel(identifier: "wall", confidence: 0.6)]
        let thin = MaterialSuggester.suggest(labels: labels, hints: MaterialHints(measuredThicknessM: 0.10), library: lib)
        XCTAssertEqual(thin.first?.materialId, "drywall")
        let thick = MaterialSuggester.suggest(labels: labels, hints: MaterialHints(measuredThicknessM: 0.25), library: lib)
        XCTAssertNotEqual(thick.first?.materialId, "drywall")
        let brick = MaterialSuggester.suggest(labels: [ClassifierLabel(identifier: "brick", confidence: 0.8)],
                                              hints: MaterialHints(), library: lib)
        XCTAssertEqual(brick.first?.materialId, "brick")
    }
}

final class APAnalysisTests: XCTestCase {
    /// Two rooms split by a brick wall at x = 5 with a wooden door at y 1.0...1.9.
    private func project() -> SiteProject {
        var p = SiteProject.new(name: "Test")
        var f = Floor(id: "f0", name: "Ground", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        f.walls = [Wall(id: "w1", start: Vec2(5, 0), end: Vec2(5, 6), heightM: 2.7, thicknessM: 0.23,
                        thicknessSource: .twoSided, thicknessConfidence: 0.8, materialId: "brick",
                        materialSource: .confirmed, materialConfidence: 1, detectionConfidence: "high")]
        f.openings = [Opening(id: "d1", wallId: "w1", kind: .door, offsetM: 1.45, widthM: 0.9, heightM: 2.1, sillM: 0,
                              materialId: "door_wood", materialSource: .confirmed, isOpen: false,
                              detectionConfidence: "high", center: Vec2(5, 1.45))]
        f.accessPoints = [
            AccessPoint(id: "ap1", name: "A", position: Vec2(2, 4), mountHeightM: 2.7, mounting: .ceiling, placement: .arTap),
            AccessPoint(id: "ap2", name: "B", position: Vec2(8, 4), mountHeightM: 2.7, mounting: .ceiling, placement: .arTap),
            AccessPoint(id: "ap3", name: "C", position: Vec2(8, 1.45), mountHeightM: 2.7, mounting: .ceiling, placement: .arTap),
        ]
        var f1 = Floor(id: "f1", name: "First", level: 1, elevationM: 3.5, ceilingHeightM: 2.7)
        f1.accessPoints = [AccessPoint(id: "ap4", name: "D", position: Vec2(2, 4), mountHeightM: 2.7, mounting: .ceiling, placement: .arTap)]
        p.floors = [f, f1]
        return p
    }

    func testCrossingThroughWallAndDoor() {
        let p = project()
        let pairs = APAnalysis.pairs(project: p)
        let ab = pairs.first { $0.apA == "ap1" && $0.apB == "ap2" }!
        XCTAssertEqual(ab.distance2dM, 6, accuracy: 1e-9)
        XCTAssertEqual(ab.crossings.count, 1)
        XCTAssertEqual(ab.crossings[0].through, .wall)
        let brickLoss = p.materials.material("brick").attenuation(thicknessM: 0.23).ghz5
        XCTAssertEqual(ab.obstructionDb.ghz5, brickLoss, accuracy: 1e-9)

        // ap1 -> ap3 passes x = 5 at y = 4 - (2.55 * 3/6) = 2.725: wall, not the door.
        // ap3 is level with the door, so a line from (2, 1.45) would go through it:
        let f = p.floors[0]
        let viaDoor = APAnalysis.crossings(from: Vec2(2, 1.45), to: Vec2(8, 1.45), floor: f, library: p.materials)
        XCTAssertEqual(viaDoor.count, 1)
        XCTAssertEqual(viaDoor[0].through, .door)
        XCTAssertEqual(viaDoor[0].materialId, "door_wood")
    }

    func testCrossFloorPairUsesSlab() {
        let pairs = APAnalysis.pairs(project: project())
        let ad = pairs.first { $0.apA == "ap1" && $0.apB == "ap4" }!
        XCTAssertEqual(ad.slabsCrossed, 1)
        XCTAssertEqual(ad.distance3dM, 3.5, accuracy: 1e-9)
        XCTAssertTrue(ad.crossings.isEmpty)
    }

    func testFreeSpaceLoss() {
        // ~40 dB at 1 m, 2.4 GHz.
        XCTAssertEqual(APAnalysis.freeSpaceLoss(distanceM: 1, mhz: 2437), 40.2, accuracy: 0.1)
    }

    func testExportsContainExpectedPieces() throws {
        let p = project()
        let drawing = PlanDrawing.build(floor: p.floors[0], library: p.materials)
        let svg = SVGExporter.svg(drawing)
        XCTAssertTrue(svg.contains("<svg"))
        XCTAssertTrue(svg.contains(">A</text>"))

        let dxf = DXFExporter.dxf(floor: p.floors[0], library: p.materials)
        XCTAssertTrue(dxf.contains("WALL_BRICK"))
        XCTAssertTrue(dxf.hasSuffix("0\nEOF\n"))

        let doc = SiteModelExporter.document(project: p, mappings: [p.floors[0].id: drawing.mapping])
        let json = try JSONSerialization.jsonObject(with: SiteModelExporter.jsonData(doc)) as! [String: Any]
        XCTAssertEqual(json["schema"] as? String, "sitemodel/0.3")
        let floors = json["floors"] as! [[String: Any]]
        let wall = (floors[0]["walls"] as! [[String: Any]])[0]
        XCTAssertEqual(wall["thickness_m"] as? Double, 0.23)
        XCTAssertEqual(wall["material_confirmed"] as? Bool, true)
        XCTAssertNotNil(floors[0]["image"] as? [String: Any])
        XCTAssertEqual((json["ap_pairs"] as! [Any]).count, 6)
    }

    func testSiteModel03AddsBuildingsAlignmentSlabAndZones() throws {
        var p = project()
        p.buildings = [Building(id: "b1", name: "HQ", address: nil, notes: nil, createdAt: Date(), isOutdoor: false)]
        p.floors[0].buildingId = "b1"
        p.floors[0].alignRotationDeg = 90
        p.floors[0].alignOffset = Vec2(2, -1)
        p.floors[0].zones = [PlanZone(id: "z", name: "Atrium", kind: .noAP, polygon: [Vec2(0, 0), Vec2(2, 0), Vec2(2, 2)])]
        let doc = SiteModelExporter.document(project: p, mappings: [:])
        let json = try JSONSerialization.jsonObject(with: SiteModelExporter.jsonData(doc)) as! [String: Any]
        let b = (json["buildings"] as! [[String: Any]])[0]
        XCTAssertEqual(b["id"] as? String, "b1")
        XCTAssertEqual(b["floors"] as? [String], [p.floors[0].id])
        let f = (json["floors"] as! [[String: Any]]).first { $0["id"] as? String == p.floors[0].id }!
        XCTAssertEqual(f["building"] as? String, "b1")
        let a = f["alignment"] as! [String: Any]
        XCTAssertEqual(a["rotation_deg"] as? Double, 90)
        XCTAssertEqual(a["aligned"] as? Bool, true)
        let slab = f["slab"] as! [String: Any]
        XCTAssertEqual(slab["source"] as? String, "site_default")
        XCTAssertNotNil(slab["attenuation_db"] as? [String: Any])
        XCTAssertEqual(((f["zones"] as! [[String: Any]])[0])["kind"] as? String, "no_ap")
    }
}

final class DemoSiteTests: XCTestCase {
    func testSimulatedScanPairsInteriorWalls() {
        let faces = DemoSite.simulatedScanFaces(level: 0).flatMap { $0 }
        XCTAssertEqual(faces.count, 22) // 4 exterior + 2 glass (one face each) + 8 interior x 2
        var floor = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: nil)
        let pairs = DemoSite.applySimulatedScan(to: &floor, faces: faces)
        XCTAssertEqual(pairs, 8)
        XCTAssertEqual(floor.walls.count, 14)
        // Brick partition at x = 6 should come out about 23 cm thick.
        let brick = floor.walls.first { abs($0.start.x - 6) < 0.05 && abs($0.end.x - 6) < 0.05 }
        XCTAssertNotNil(brick)
        XCTAssertEqual(brick!.thicknessM, 0.23, accuracy: 0.01)
        XCTAssertTrue(floor.openings.allSatisfy { $0.wallId != nil })
    }

    func testDemoProjectExports() throws {
        let p = DemoSite.project()
        XCTAssertEqual(p.floors.count, 2)
        let doc = SiteModelExporter.document(project: p, mappings: [:])
        XCTAssertEqual(doc.apPairs.count, 15) // 6 APs
        XCTAssertNoThrow(try SiteModelExporter.jsonData(doc))
        XCTAssertTrue(DXFExporter.dxf(floor: p.floors[0], library: p.materials).contains("WALL_CONCRETE"))
    }
}
