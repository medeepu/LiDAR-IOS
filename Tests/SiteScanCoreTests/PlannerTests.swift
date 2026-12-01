import XCTest
@testable import SiteScanCore

/// Phase 3: prediction model, per-room coverage, auto-planner, channel plan, floor stacking.
final class PlannerTests: XCTestCase {

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2, material: String = "concrete_100", thickness: Double = 0.1) -> Wall {
        Wall(id: id, start: a, end: b, heightM: 3, thicknessM: thickness, thicknessSource: .materialDefault,
             thicknessConfidence: 0.5, materialId: material, materialSource: .confirmed,
             materialConfidence: 1, detectionConfidence: "high", sourceIds: [id])
    }

    private func ap(_ id: String, _ x: Double, _ y: Double) -> AccessPoint {
        AccessPoint(id: id, name: id.uppercased(), position: Vec2(x, y), mountHeightM: 3, mounting: .ceiling, placement: .planTap)
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    /// One floor with a single large open room; coarse grid so the planner runs fast.
    private func project(width: Double = 60, depth: Double = 16, grid: Double = 2) -> SiteProject {
        var p = SiteProject.new(name: "Planner test")
        var f = Floor(id: "f0", name: "Ground", level: 0, elevationM: 0, ceilingHeightM: 3.2)
        f.rooms = [Room(id: "hall", name: "Hall", polygon: rect(0, 0, width, depth))]
        p.floors = [f]
        var rf = RFSettings.defaults(country: "US")
        var prop = PropagationSettings()
        prop.gridStepM = grid
        rf.propagation = prop
        p.rf = rf
        return p
    }

    private func fiveOnly() -> PlannerSettings {
        var s = PlannerSettings()
        s.bands = [.ghz5]
        s.candidateStepM = 3
        s.maxAPs = 12
        return s
    }

    // MARK: Prediction

    func testSignalFallsWithDistanceAndWalls() {
        var p = project()
        p.floors[0].walls = [wall("w", Vec2(10, -1), Vec2(10, 20))]
        p.floors[0].accessPoints = [ap("a", 5, 8)]
        let model = CoverageModel(project: p)
        let f = p.floors[0]
        guard let s = model.source(f.accessPoints[0], floor: f, band: .ghz5), let frf = model.floors[f.id] else {
            return XCTFail("no source")
        }
        let set = model.settings
        let near = Propagation.signal(from: s, band: .ghz5, to: Vec2(7, 8), on: frf, exponent: 2.5, settings: set, sourceFloor: frf)
        let mid = Propagation.signal(from: s, band: .ghz5, to: Vec2(9.5, 8), on: frf, exponent: 2.5, settings: set, sourceFloor: frf)
        let behind = Propagation.signal(from: s, band: .ghz5, to: Vec2(10.5, 8), on: frf, exponent: 2.5, settings: set, sourceFloor: frf)
        XCTAssertGreaterThan(near, mid)
        // Crossing a 10 cm concrete wall costs about its material loss on top of the small extra distance.
        XCTAssertGreaterThan(mid - behind, 8)
        XCTAssertEqual(frf.obstruction(from: Vec2(5, 8), to: Vec2(15, 8), band: .ghz5), 10, accuracy: 0.5)
        XCTAssertEqual(frf.obstruction(from: Vec2(5, 8), to: Vec2(9, 8), band: .ghz5), 0)
    }

    func testRackRowsAddLossByFill() {
        var p = project()
        var rack = Obstacle(id: "r1", category: "storage", materialId: "metal", materialSource: .none,
                            polygon: rect(20, 2, 21, 14), heightM: 2.4, baseM: 0, detectionConfidence: "high")
        rack.rackFill = .full
        p.floors[0].obstacles = [rack]
        var frf = FloorRF(floor: p.floors[0], library: p.materials, slabDefault: "slab")
        XCTAssertEqual(frf.obstruction(from: Vec2(10, 8), to: Vec2(30, 8), band: .ghz5), 15, accuracy: 0.01)
        XCTAssertEqual(frf.obstruction(from: Vec2(10, 8), to: Vec2(30, 8), band: .ghz2_4), 11.25, accuracy: 0.01)
        // Not modelled without a fill.
        p.floors[0].obstacles[0].rackFill = nil
        frf = FloorRF(floor: p.floors[0], library: p.materials, slabDefault: "slab")
        XCTAssertEqual(frf.obstruction(from: Vec2(10, 8), to: Vec2(30, 8), band: .ghz5), 0)
        XCTAssertLessThan(RackFill.empty.lossDb5, RackFill.half.lossDb5)
        XCTAssertLessThan(RackFill.half.lossDb5, RackFill.full.lossDb5)
    }

    func testSlabLossBetweenFloors() {
        var p = project()
        var upper = Floor(id: "f1", name: "Level 1", level: 1, elevationM: 3.5, ceilingHeightM: 3)
        upper.rooms = p.floors[0].rooms
        upper.accessPoints = [ap("up", 20, 8)]
        p.floors.append(upper)
        let model = CoverageModel(project: p)
        guard let s = model.source(upper.accessPoints[0], floor: upper, band: .ghz5),
              let lowRF = model.floors["f0"], let upRF = model.floors["f1"] else { return XCTFail("setup") }
        let same = Propagation.signal(from: s, band: .ghz5, to: Vec2(25, 8), on: upRF, exponent: 2.5, settings: model.settings, sourceFloor: upRF)
        let below = Propagation.signal(from: s, band: .ghz5, to: Vec2(25, 8), on: lowRF, exponent: 2.5, settings: model.settings, sourceFloor: upRF)
        XCTAssertGreaterThan(same - below, 20, "a concrete slab should cost about 25 dB at 5 GHz")
        // The AP upstairs counts as a fixed source downstairs (bleed).
        XCTAssertEqual(model.fixedSources(for: p.floors[0], band: .ghz5).count, 1)
        // A lighter slab lets more through.
        p.floors[1].slabMaterialId = "slab_timber"
        let timber = CoverageModel(project: p)
        let belowTimber = Propagation.signal(from: s, band: .ghz5, to: Vec2(25, 8), on: timber.floors["f0"]!, exponent: 2.5,
                                             settings: timber.settings, sourceFloor: timber.floors["f1"]!)
        XCTAssertGreaterThan(belowTimber, below)
    }

    func testTestPointsSkipNoCoverageRooms() {
        var p = project()
        p.floors[0].rooms.append(Room(id: "void", name: "Riser", polygon: rect(60, 0, 62, 2)))
        let model = CoverageModel(project: p)
        let pts = model.testPoints(floor: p.floors[0])
        XCTAssertTrue(pts.contains { $0.roomId == "hall" })
        XCTAssertTrue(pts.contains { $0.roomId == "void" }, "a small room still gets its centre point")
        if let none = RequirementProfile.builtIn.first(where: { $0.noCoverage }) {
            p.floors[0].rooms[1].requirementId = none.id
            let skip = CoverageModel(project: p).testPoints(floor: p.floors[0])
            XCTAssertFalse(skip.contains { $0.roomId == "void" })
        }
    }

    // MARK: Coverage and planner

    func testEmptyFloorFailsAndOneAPHelps() {
        var p = project(width: 12, depth: 10)
        let empty = CoverageModel(project: p).coverage(floor: p.floors[0], bands: [.ghz5])
        XCTAssertFalse(empty.allPass)
        p.floors[0].accessPoints = [ap("a", 6, 5)]
        let one = CoverageModel(project: p).coverage(floor: p.floors[0], bands: [.ghz5])
        XCTAssertGreaterThan(one.rooms[0].medianDbm, empty.rooms[0].medianDbm)
        XCTAssertEqual(one.apCount, 1)
        // The default profile (office data) also needs a second AP at -75 dBm, so one AP can't pass; two can.
        XCTAssertEqual(one.rooms[0].mainShortfall, "second AP")
        p.floors[0].accessPoints = [ap("a", 3, 5), ap("b", 9, 5)]
        let two = CoverageModel(project: p).coverage(floor: p.floors[0], bands: [.ghz5])
        XCTAssertGreaterThan(two.pointShare, 0.9)
        // The planner's shortfall still drops with the first AP.
        let pt = TestPoint(position: Vec2(0, 0), roomId: "r", minSignalDbm: -70, minSecondaryDbm: -75, minSNRDb: 20, exponent: 2.5)
        XCTAssertLessThan(CoverageEvaluator.shortfall(pt, best: -60, second: -200, noise: -95),
                          CoverageEvaluator.shortfall(pt, best: -200, second: -200, noise: -95))
    }

    func testPlannerCoversALongHallAndRespectsLimits() {
        let p = project()
        guard let plan = AutoPlanner.plan(floorId: "f0", project: p, settings: fiveOnly()) else { return XCTFail("no plan") }
        XCTAssertGreaterThanOrEqual(plan.suggested.count, 2, "a 60 m hall needs more than one AP")
        XCTAssertLessThanOrEqual(plan.suggested.count, 12)
        XCTAssertGreaterThan(plan.result.pointShare, plan.before?.pointShare ?? 0)
        XCTAssertTrue(plan.suggested.allSatisfy { $0.status == .planned && $0.planId == plan.id })
        // Minimum spacing holds.
        for (i, a) in plan.suggested.enumerated() {
            for b in plan.suggested.dropFirst(i + 1) { XCTAssertGreaterThanOrEqual(a.position.distance(to: b.position), 4 - 1e-6) }
        }
        var capped = fiveOnly(); capped.maxAPs = 1
        let one = AutoPlanner.plan(floorId: "f0", project: p, settings: capped)
        XCTAssertEqual(one?.suggested.count, 1)
    }

    func testPlannerAvoidsNoAPZones() {
        var p = project()
        p.floors[0].zones = [PlanZone(id: "z", name: "Clean room", kind: .noAP, polygon: rect(0, 0, 30, 16))]
        guard let plan = AutoPlanner.plan(floorId: "f0", project: p, settings: fiveOnly()) else { return XCTFail("no plan") }
        XCTAssertFalse(plan.suggested.isEmpty)
        XCTAssertTrue(plan.suggested.allSatisfy { $0.position.x >= 29.99 }, "no AP inside the no-AP zone")
        // Mount-only zones restrict every candidate to them.
        p.floors[0].zones = [PlanZone(id: "m", name: "Rail", kind: .mountOnly, polygon: rect(0, 6, 60, 10))]
        let cands = AutoPlanner.candidates(floor: p.floors[0], step: 2)
        XCTAssertFalse(cands.isEmpty)
        XCTAssertTrue(cands.allSatisfy { $0.y >= 6 && $0.y <= 10 })
    }

    func testAcceptAddsPlannedAPsAndMarksThePlan() {
        let p = project()
        guard let plan = AutoPlanner.plan(floorId: "f0", project: p, settings: fiveOnly()) else { return XCTFail("no plan") }
        let f = AutoPlanner.accept(plan, into: p.floors[0])
        XCTAssertEqual(f.accessPoints.count, plan.suggested.count)
        XCTAssertEqual(f.plans?.first?.accepted, true)
        // Accepting twice doesn't duplicate.
        let again = AutoPlanner.accept(plan, into: f)
        XCTAssertEqual(again.accessPoints.count, plan.suggested.count)
        XCTAssertEqual(again.plans?.count, 1)
    }

    // MARK: Channels

    func testChannelPlanSeparatesNeighbours() {
        var p = project(width: 20, depth: 10)
        p.floors[0].accessPoints = [ap("a", 5, 5), ap("b", 9, 5), ap("c", 13, 5)]
        let list = ChannelPlanner.plan(project: p)
        let two = list.filter { $0.band == .ghz2_4 }
        XCTAssertEqual(two.count, 3)
        XCTAssertEqual(Set(two.map { $0.channel }).count, 3, "three close APs get the three 2.4 GHz channels")
        let five = list.filter { $0.band == .ghz5 }
        XCTAssertEqual(Set(five.map { $0.channel }).count, five.count)
        let applied = ChannelPlanner.apply(list, to: p)
        let r = applied.floors[0].accessPoints[0].radios?.first { $0.band == .ghz2_4 }
        XCTAssertEqual(r?.channel, two.first { $0.apId == "a" }?.channel)
    }

    // MARK: Settings, stacking, fingerprints

    func testPropagationSettingsDecodeTolerantly() throws {
        let partial = try JSONDecoder().decode(PropagationSettings.self, from: Data("{\"fadeMarginDb\": 8}".utf8))
        XCTAssertEqual(partial.fadeMarginDb, 8)
        XCTAssertEqual(partial.indoorExponent, PropagationSettings().indoorExponent)
        var rf = RFSettings.defaults(country: "US")
        XCTAssertNil(rf.propagation)
        rf.propagation = partial
        let back = try JSONDecoder().decode(RFSettings.self, from: JSONEncoder().encode(rf))
        XCTAssertEqual(back.propagation?.fadeMarginDb, 8)
    }

    func testFloorStackingAndHighCeilings() {
        var p = project()
        var upper = Floor(id: "f1", name: "Level 1", level: 1, elevationM: 3.5, ceilingHeightM: 3)
        upper.alignOffset = Vec2(2, 0)
        upper.accessPoints = [ap("up", 10, 5)]
        p.floors.append(upper)
        XCTAssertEqual(FloorStacking.above(p.floors[0], in: p)?.id, "f1")
        XCTAssertEqual(FloorStacking.below(upper, in: p)?.id, "f0")
        let ghost = FloorStacking.ghosts(for: p.floors[0], in: p)
        XCTAssertEqual(ghost.first?.accessPoints.first?.position.x ?? 0, 12, accuracy: 1e-9)
        XCTAssertFalse(FloorStacking.isHighCeiling(p.floors[0]))
        p.floors[0].ceilingHeightM = 9
        XCTAssertTrue(FloorStacking.isHighCeiling(p.floors[0]))
    }

    func testPlansDoNotChangeTheFingerprintButZonesDo() {
        let f = project().floors[0]
        var withPlan = f
        withPlan.plans = []
        XCTAssertEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(withPlan))
        var emptyZones = f
        emptyZones.zones = []
        XCTAssertEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(emptyZones))
        var zoned = f
        zoned.zones = [PlanZone(id: "z", name: "Z", kind: .noAP, polygon: rect(0, 0, 1, 1))]
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(zoned))
    }
}
