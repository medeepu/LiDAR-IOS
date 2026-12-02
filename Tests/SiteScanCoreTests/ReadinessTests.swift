import XCTest
@testable import SiteScanCore

/// RF survey readiness, provenance and uncertainty, scanning modes.
final class ReadinessTests: XCTestCase {

    /// The demo floor with everything a surveyor can firm up done.
    private func polished() -> SiteProject {
        var p = DemoSite.project()
        var f = p.floors[0]
        for i in f.walls.indices {
            f.walls[i].materialSource = .confirmed
            f.walls[i].detectionConfidence = "high"
            if f.walls[i].thicknessSource == .materialDefault { f.walls[i].thicknessSource = .manual }
            if f.walls[i].materialId == MaterialLibrary.unknownId { f.walls[i].materialId = "drywall" }
        }
        for i in f.openings.indices { f.openings[i].materialSource = .confirmed }
        for i in f.obstacles.indices { f.obstacles[i].materialSource = .confirmed }
        for i in f.rooms.indices { f.rooms[i].ceilingHeightM = 2.7; f.rooms[i].ceilingSource = "lidar_mesh" }
        for i in f.accessPoints.indices {
            f.accessPoints[i].placement = .arTap
            f.accessPoints[i].model = "AP-1"
            f.accessPoints[i].mountPhotoFile = "m.jpg"
        }
        f.slabMaterialId = "concrete"
        f.coverage = nil
        f.scanStats = nil
        p.floors[0] = f
        return p
    }

    func testUnscannedFloorIsIncomplete() {
        let p = DemoSite.project()
        let empty = Floor(id: "e", name: "Empty", level: 5, elevationM: 15, ceilingHeightM: nil)
        let r = SurveyReadiness.evaluate(floor: empty, project: p)
        XCTAssertEqual(r.state, .incomplete)
        XCTAssertEqual(r.score, 0)
        XCTAssertEqual(r.actions.first?.target, .rescan(room: nil))
    }

    func testPolishedFloorIsReady() {
        let p = polished()
        let r = SurveyReadiness.evaluate(floor: p.floors[0], project: p)
        XCTAssertGreaterThanOrEqual(r.score, 85, "\(r.categories.map { "\($0.category.rawValue) \($0.score)" })")
        XCTAssertFalse(r.actions.contains { $0.severity == .incomplete }, "\(r.actions.map { $0.title })")
        XCTAssertTrue(r.rooms.allSatisfy { $0.state == .ready }, "\(r.rooms.map { "\($0.name): \($0.issues)" })")
    }

    func testUnknownWallMaterialMakesItsRoomIncomplete() throws {
        var p = polished()
        var f = p.floors[0]
        let room = f.rooms[1]
        let walls = SurveyReadiness.roomsOfWalls(f).filter { $0.value.contains(room.id) }.map { $0.key }
        XCTAssertFalse(walls.isEmpty, "every demo room has walls along it")
        for i in f.walls.indices where walls.contains(f.walls[i].id) { f.walls[i].materialSource = .none }
        p.floors[0] = f
        let r = SurveyReadiness.evaluate(floor: f, project: p)
        XCTAssertEqual(r.room(room.id)?.state, .incomplete)
        XCTAssertTrue(r.room(room.id)?.issues.contains("Material unknown") ?? false)
        let a = try XCTUnwrap(r.actions.first { $0.category == .wallMaterials })
        XCTAssertEqual(a.severity, .incomplete)
        XCTAssertEqual(a.actions_firstIsMostSevere(in: r), true)
        guard case .walls(let ids) = a.target else { return XCTFail() }
        XCTAssertFalse(ids.isEmpty)
        XCTAssertNotEqual(r.state, .ready)
    }

    func testCompletenessIsNotReadiness() {
        // A clean, closed scan with every material unknown: complete, but not RF ready.
        var p = polished()
        for i in p.floors[0].walls.indices { p.floors[0].walls[i].materialSource = .none; p.floors[0].walls[i].thicknessSource = .materialDefault }
        let r = SurveyReadiness.evaluate(floor: p.floors[0], project: p)
        XCTAssertGreaterThan(r.completeness, r.score)
        XCTAssertLessThan(r.score, SurveyReadiness.readyAt)
    }

    func testWarehouseModeNeedsRackFillAndRoomCeilings() {
        var p = polished()
        var f = p.floors[0]
        f.surveyEnvironment = .warehouse
        f.obstacles.append(Obstacle(id: "rk", category: "shelving", materialId: "metal", materialSource: .confirmed,
                                    polygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 1), Vec2(0, 1)], heightM: 4, baseM: 0,
                                    detectionConfidence: "high"))
        f.rooms[0].ceilingHeightM = nil; f.rooms[0].ceilingSource = nil
        f.ceilingHeightM = 2.7
        p.floors[0] = f
        let r = SurveyReadiness.evaluate(floor: f, project: p)
        XCTAssertEqual(r.environment, .warehouse)
        XCTAssertEqual(r.actions.first { $0.id == "rack_fill" }?.severity, .incomplete)
        XCTAssertEqual(r.actions.first { $0.id == "ceiling_\(f.rooms[0].id)" }?.severity, .incomplete)

        // The same floor as an office: the ceiling from the walls is only worth a check.
        var o = p
        o.floors[0].surveyEnvironment = .office
        let ro = SurveyReadiness.evaluate(floor: o.floors[0], project: o)
        XCTAssertNil(ro.actions.first { $0.id == "rack_fill" })
        XCTAssertEqual(ro.actions.first { $0.id == "ceiling_\(f.rooms[0].id)" }?.severity, .verify)
    }

    func testScanningModeChangesTheScan() {
        let s = ScanSetup().with(environment: .warehouse)
        XCTAssertEqual(s.environment, .warehouse)
        XCTAssertFalse(s.focus.contains(.thickness))
        XCTAssertTrue(s.prompts.first?.contains("roof deck") ?? false)
        let b = ScanSetup.defaults(for: .blueprintAssisted).with(environment: .office)
        XCTAssertFalse(b.focus.contains(.geometry))
    }

    func testExportCarriesProvenanceUncertaintyAndReadiness() throws {
        var p = polished()
        p.floors[0].walls[0].materialSource = .none
        p.floors[0].rfMeasurements = [RFMeasurement(id: "m1", positionM: Vec2(1, 1), heightM: 1.2, band: "5", channel: 36,
                                                    bssid: "aa:bb", accessPoint: nil, rssiDbm: -61, snrDb: 30, noiseDbm: -91,
                                                    tool: "test", measuredAt: nil)]
        let doc = SiteModelExporter.document(project: p, mappings: [:])
        let json = try JSONSerialization.jsonObject(with: SiteModelExporter.jsonData(doc)) as! [String: Any]
        let f = (json["floors"] as! [[String: Any]]).first { $0["id"] as? String == p.floors[0].id }!
        let wall = (f["walls"] as! [[String: Any]])[0]
        let u = wall["uncertainty"] as! [String: Any]
        XCTAssertEqual(u["material_basis"] as? String, "assumed")
        let loss = u["attenuation_range_db"] as! [String: [Double]]
        XCTAssertEqual(loss["5"]?.count, 2)
        XCTAssertLessThan(loss["5"]![0], loss["5"]![1])
        let room = (f["rooms"] as! [[String: Any]])[0]
        XCTAssertEqual((room["ceiling"] as! [String: Any])["basis"] as? String, "measured")
        XCTAssertNotNil(room["readiness"] as? String)
        let ap = (f["access_points"] as! [[String: Any]])[0]
        XCTAssertEqual((ap["uncertainty"] as! [String: Any])["height_basis"] as? String, "measured")
        let r = f["readiness"] as! [String: Any]
        XCTAssertNotNil(r["score"] as? Int)
        XCTAssertEqual(r["environment"] as? String, "office")
        XCTAssertFalse((r["actions"] as! [Any]).isEmpty)
        XCTAssertEqual(((f["rf_measurements"] as! [[String: Any]])[0])["rssi_dbm"] as? Double, -61)
    }

    // MARK: Uncertainty

    func testThicknessRangesFollowTheSource() {
        var w = DemoSite.project().floors[0].walls[0]
        w.thicknessM = 0.2
        w.thicknessSource = .twoSided; w.thicknessConfidence = 0.9
        let measured = Uncertainty.thickness(w)
        w.thicknessSource = .materialDefault
        let assumed = Uncertainty.thickness(w)
        XCTAssertEqual(measured.basis, .measured)
        XCTAssertEqual(assumed.basis, .assumed)
        XCTAssertLessThan(measured.range!.width, 0.03)
        XCTAssertGreaterThan(assumed.range!.width, 0.1)
    }

    func testLossRangeWidensWithDoubt() {
        let lib = DemoSite.project().materials
        var w = DemoSite.project().floors[0].walls[0]
        w.materialId = "concrete"; w.thicknessM = 0.2; w.thicknessSource = .twoSided; w.thicknessConfidence = 1
        w.materialSource = .confirmed
        let sure = Uncertainty.attenuation(w, library: lib)
        let nominal = lib.material("concrete").attenuation(thicknessM: 0.2)
        for b in WiFiBand.allCases {
            XCTAssertLessThanOrEqual(sure.low[b], nominal[b] + 0.05)
            XCTAssertGreaterThanOrEqual(sure.high[b], nominal[b] - 0.05)
        }
        w.materialSource = .none
        let unsure = Uncertainty.attenuation(w, library: lib)
        XCTAssertGreaterThan(unsure.range(.ghz5).width, sure.range(.ghz5).width)
    }

    func testValueRangeEncodesAsAPair() throws {
        let data = try JSONEncoder().encode(ValueRange(0.3, 0.1))
        XCTAssertEqual(String(data: data, encoding: .utf8), "[0.1,0.3]")
        XCTAssertEqual(try JSONDecoder().decode(ValueRange.self, from: data), ValueRange(0.1, 0.3))
    }
}

private extension ReadinessAction {
    /// Incomplete actions come before the ones that only need a check.
    func actions_firstIsMostSevere(in r: FloorReadiness) -> Bool {
        r.actions.first?.severity == .incomplete
    }
}
