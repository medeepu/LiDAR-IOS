import XCTest
@testable import SiteScanCore

/// Finishing the partly built features: cable issues, archive, site defaults, mounts, PoE, capacity,
/// shared trays, rotated floor alignment, and rack rows.
final class PartialsTests: XCTestCase {

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    private func ap(_ id: String, _ x: Double, _ y: Double) -> AccessPoint {
        AccessPoint(id: id, name: id.uppercased(), position: Vec2(x, y), mountHeightM: 3, mounting: .ceiling, placement: .planTap)
    }

    func testNewMountsDecode() throws {
        let m = try JSONDecoder().decode([Mounting].self, from: Data("[\"pole\",\"drop_rod\",\"ceiling\"]".utf8))
        XCTAssertEqual(m, [.pole, .dropRod, .ceiling])
    }

    func testLongCableRunsShowInNeedsAttention() {
        var p = SiteProject.new(name: "Cables")
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        f.accessPoints = [ap("a", 120, 0), ap("b", 10, 0)]
        f.closets = [Closet(id: "c", name: "IDF", kind: .idf, position: Vec2(0, 0))]
        f.cableRuns = [CableRun(id: "r1", apId: "a", closetId: "c"), CableRun(id: "r2", apId: "b", closetId: "c")]
        p.floors = [f]
        let issues = SiteInsights.issues(p).filter { $0.kind == .cableOverLimit }
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.objectId, "r1")
    }

    func testArchiveAndSiteDefaults() throws {
        var p = SiteProject.new(name: "Old")
        XCTAssertFalse(p.isArchived)
        p.archivedAt = Date()
        XCTAssertTrue(p.isArchived)

        var app = AppSettings()
        app.units = .metric
        app.apMountHeightM = 2.7
        app.apNamePattern = "AP-{nn}"
        XCTAssertEqual(app.effective(for: p).apMountHeightM, 2.7)
        p.siteDefaults = SiteDefaults(units: .imperial, apMountHeightM: 4.5, apMounting: .dropRod, apNamePattern: "  ")
        let e = app.effective(for: p)
        XCTAssertEqual(e.units, .imperial)
        XCTAssertEqual(e.apMountHeightM, 4.5)
        XCTAssertEqual(e.apMounting, .dropRod)
        XCTAssertEqual(e.apNamePattern, "AP-{nn}", "a blank pattern falls back to the app's")
        XCTAssertTrue(SiteDefaults().isEmpty)
        // Round trip with the new fields.
        let back = try JSONDecoder().decode(SiteProject.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.siteDefaults, p.siteDefaults)
        XCTAssertNotNil(back.archivedAt)
    }

    func testCatalogueHasPoEAndMountsAndPoEChecksUseThem() {
        XCTAssertTrue(APCatalog.starter.allSatisfy { $0.poeClass != nil && !($0.mounts ?? []).isEmpty })
        XCTAssertTrue(APCatalog.starter.filter { $0.generation == .wifi7 }.allSatisfy { $0.poeClass == .bt3 })
        XCTAssertTrue(APCatalog.starter.filter { $0.environment == .outdoor }.allSatisfy { $0.mounts!.contains(.pole) })

        guard let w7 = APCatalog.starter.first(where: { $0.generation == .wifi7 }) else { return XCTFail("no Wi-Fi 7 model") }
        var p = SiteProject.new(name: "PoE")
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        var a = ap("a", 5, 0); a.catalogId = w7.id
        f.accessPoints = [a, ap("b", 8, 0)]
        var sw = ClosetSwitch(id: "sw", name: "SW1")
        sw.poeBudgetW = 100
        var c = Closet(id: "c", name: "IDF", kind: .idf, position: Vec2(0, 0))
        c.switches = [sw]
        f.closets = [c]
        var r1 = CableRun(id: "r1", apId: "a", closetId: "c"); r1.switchId = "sw"
        var r2 = CableRun(id: "r2", apId: "b", closetId: "c"); r2.switchId = "sw"
        f.cableRuns = [r1, r2]
        p.floors = [f]
        let check = CablePlanner.poeChecks(p).first
        XCTAssertEqual(check?.drawW, 90, "60 W for the Wi-Fi 7 AP from the catalogue, 30 W default for the other")
    }

    func testCapacityCountsDevicesAndPlannerAddsAPs() {
        var p = SiteProject.new(name: "Capacity")
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        // Meeting area type: 3 m² per person, 2 devices each; voice profile: 40 devices per AP.
        var room = Room(id: "conf", name: "Conference", polygon: rect(0, 0, 20, 10))
        room.category = "meeting"
        f.rooms = [room]
        f.accessPoints = [ap("a", 10, 5)]
        p.floors = [f]
        var rf = RFSettings.defaults(country: "US")
        var prop = PropagationSettings(); prop.gridStepM = 2
        rf.propagation = prop
        p.rf = rf
        let c = CoverageModel(project: p).coverage(floor: f, bands: [.ghz5])
        let r = c.rooms.first { $0.roomId == "conf" }
        XCTAssertEqual(r?.devices ?? 0, 133, accuracy: 1)
        XCTAssertEqual(r?.apsForCapacity, 4)
        XCTAssertEqual(r?.servingAPs, 1)
        XCTAssertEqual(r?.capacityOK, false)
        XCTAssertNotNil(c.busiestAPDevices)

        var s = PlannerSettings()
        s.bands = [.ghz5]; s.candidateStepM = 2; s.minSpacingM = 3; s.maxAPs = 10
        s.capacity = false
        let without = AutoPlanner.plan(floorId: "f", project: p, settings: s)
        s.capacity = true
        let with = AutoPlanner.plan(floorId: "f", project: p, settings: s)
        XCTAssertGreaterThan(with?.suggested.count ?? 0, without?.suggested.count ?? 0)
        XCTAssertEqual(with?.result.rooms.first?.capacityOK, true)
    }

    func testCablesFollowSharedTrays() {
        let tray = CableTray(id: "t", name: "Main", points: [Vec2(0, 5), Vec2(50, 5)])
        let path = TrayRouting.route(from: Vec2(0, 0), to: Vec2(50, 0), trays: [tray])
        XCTAssertNotNil(path)
        XCTAssertEqual(CablePlanner.polylineLength(path ?? []), 60, accuracy: 1e-6)

        var p = SiteProject.new(name: "Trays")
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        f.accessPoints = [ap("a", 50, 0)]
        f.closets = [Closet(id: "c", name: "IDF", kind: .idf, position: Vec2(0, 0))]
        f.trays = [tray]
        p.floors = [f]
        let auto = CablePlanner.autoAssign(floor: f, in: p)
        XCTAssertEqual(auto.first?.routing, .tray, "new runs follow the floor's trays")
        f.cableRuns = auto
        p.floors = [f]
        let e = CablePlanner.estimate(auto[0], floor: f, in: p)
        XCTAssertEqual(e?.horizontalM ?? 0, 60, accuracy: 1e-6)
        // Slicing in reverse travels back along the tray.
        XCTAssertEqual(TrayRouting.slice([Vec2(0, 0), Vec2(10, 0), Vec2(10, 10)], from: 15, to: 5), [Vec2(10, 5), Vec2(10, 0), Vec2(5, 0)])
    }

    func testRotatedAlignmentAndAnchorFit() {
        var f = Floor(id: "f", name: "1", level: 1, elevationM: 3.5, ceilingHeightM: 3)
        f.alignRotationDeg = 90
        f.alignOffset = Vec2(10, 0)
        // 90° clockwise: +y goes to +x.
        let b = f.toBuilding(Vec2(0, 1))
        XCTAssertEqual(b.x, 11, accuracy: 1e-9)
        XCTAssertEqual(b.y, 0, accuracy: 1e-9)
        let back = f.fromBuilding(b)
        XCTAssertEqual(back.x, 0, accuracy: 1e-9)
        XCTAssertEqual(back.y, 1, accuracy: 1e-9)

        // Two anchor pairs recover that transform.
        let a = [Vec2(0, 0), Vec2(5, 2)]
        let t = a.map(f.toBuilding)
        let fit = FloorAlignment.fit(planPoints: a, targets: t)
        XCTAssertEqual(fit?.rotationDeg ?? 0, 90, accuracy: 1e-6)
        XCTAssertEqual(fit?.offset.x ?? 0, 10, accuracy: 1e-6)
        XCTAssertEqual(fit?.offset.y ?? 0, 0, accuracy: 1e-6)
        // One pair shifts only.
        let one = FloorAlignment.fit(planPoints: [Vec2(1, 1)], targets: [Vec2(4, 5)])
        XCTAssertEqual(one?.rotationDeg, 0)
        XCTAssertEqual(one?.offset, Vec2(3, 4))

        // Ghosts and signal use the rotation.
        var below = Floor(id: "g", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        below.accessPoints = [ap("x", 11, 0)]
        let ghost = FloorStacking.moved(below, into: f)
        XCTAssertEqual(ghost.accessPoints[0].position.x, 0, accuracy: 1e-9)
        XCTAssertEqual(ghost.accessPoints[0].position.y, 1, accuracy: 1e-9)
    }

    func testRackRowOutlineAndFingerprints() {
        let o = RackRows.outline(from: Vec2(0, 0), to: Vec2(10, 0), depthM: 1.2)
        XCTAssertEqual(abs(polygonArea(o)), 12, accuracy: 1e-9)
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        let before = FloorVersioning.fingerprint(f)
        f.trays = []
        XCTAssertEqual(FloorVersioning.fingerprint(f), before)
        f.trays = [CableTray(id: "t", name: "T", points: [Vec2(0, 0), Vec2(1, 0)])]
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), before)
        f.trays = nil
        f.alignRotationDeg = 0
        XCTAssertEqual(FloorVersioning.fingerprint(f), before)
    }

    func testSiteUnitsSurviveSettingsChanges() {
        let saved = (DisplayUnits.system, DisplayUnits.siteOverride)
        defer { DisplayUnits.system = saved.0; DisplayUnits.siteOverride = saved.1 }
        var app = AppSettings()
        app.units = .metric
        DisplayUnits.siteOverride = .imperial
        app.applyGlobals()
        XCTAssertEqual(DisplayUnits.system, .imperial, "a settings change inside a site keeps the site's units")
        DisplayUnits.siteOverride = nil
        app.applyGlobals()
        XCTAssertEqual(DisplayUnits.system, .metric)
    }

    func testImperialLengthsUseOneFormat() {
        let saved = DisplayUnits.system
        defer { DisplayUnits.system = saved }
        DisplayUnits.system = .imperial
        XCTAssertEqual(DisplayUnits.length(3.5052), "11′ 6″")
        XCTAssertEqual(DisplayUnits.length(0), "0′ 0″")
        XCTAssertEqual(DisplayUnits.length(100), "328 ft")
    }
}
