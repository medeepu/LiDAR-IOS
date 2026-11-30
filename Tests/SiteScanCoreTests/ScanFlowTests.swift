import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import SiteScanCore

/// Blueprint alignment, coverage, traced object shapes, filters and evidence for the new scan flows.
final class ScanFlowTests: XCTestCase {

    // MARK: Blueprint alignment

    func testTwoPointAlignmentMapsBothPointsAndRoundTrips() throws {
        let a = Vec2(100, 400), b = Vec2(900, 380)
        let pa = Vec2(2, 3), pb = Vec2(9.5, 7.1)
        let t = try XCTUnwrap(Similarity2D.fromPairs(imageA: a, imageB: b, planA: pa, planB: pb))
        XCTAssertEqual(t.apply(a).distance(to: pa), 0, accuracy: 1e-9)
        XCTAssertEqual(t.apply(b).distance(to: pb), 0, accuracy: 1e-9)
        let q = Vec2(512, 77)
        XCTAssertEqual(t.inverse(t.apply(q)).distance(to: q), 0, accuracy: 1e-6)
    }

    func testScaleStepAndAlignmentAgreeOnADrawnPlan() throws {
        // An image drawn at 50 px/m: two points 10 m apart are 500 px apart.
        var u = BlueprintUnderlay(imageFile: "bp.png", widthPx: 1200, heightPx: 800, source: "image")
        u.setScale(a: Vec2(100, 700), b: Vec2(600, 700), distanceM: 10)
        XCTAssertEqual(try XCTUnwrap(u.metresPerPixel), 0.02, accuracy: 1e-12)
        // Rotated 90 degrees in the room.
        let mismatch = u.align(imageA: Vec2(100, 700), imageB: Vec2(600, 700), planA: Vec2(0, 0), planB: Vec2(0, 10))
        XCTAssertEqual(try XCTUnwrap(mismatch), 0, accuracy: 1e-9)
        XCTAssertTrue(u.isAligned)
        XCTAssertEqual(u.targetPolygon.count, 4)
    }

    func testDemoBlueprintMappingMatchesPlanDrawing() {
        let f = DemoSite.blueprintFloor(level: 0)
        let d = PlanDrawing.build(floor: f, library: .defaults)
        let t = Similarity2D.from(mapping: d.mapping)
        let p = Vec2(12.5, 4.25)
        let px = d.mapping.toPixels(p)
        XCTAssertEqual(t.apply(Vec2(px.x, px.y)).distance(to: p), 0, accuracy: 1e-9)
    }

    // MARK: Coverage

    func testCoverageGrowsAndCountsInsideTarget() {
        var g = CoverageGrid()
        let room = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)]
        XCTAssertEqual(g.fraction(inside: room), 0)
        // Cover the left half well.
        var y = 0.125
        while y < 3 { var x = 0.125; while x < 2 { g.add(Vec2(x, y), weight: 20); x += 0.25 }; y += 0.25 }
        XCTAssertEqual(g.fraction(inside: room), 0.5, accuracy: 0.05)
        // A point far away grows the grid without losing earlier hits.
        g.add(Vec2(-9, 14))
        XCTAssertEqual(g.fraction(inside: room), 0.5, accuracy: 0.05)
        XCTAssertEqual(g.quality(at: Vec2(1, 1)), .good)
        XCTAssertEqual(g.quality(at: Vec2(3, 1)), .none)
    }

    func testSimulatedCoverageFillsTheDemoFloor() {
        let outline = [Vec2(0, 0), Vec2(20, 0), Vec2(20, 12), Vec2(0, 12)]
        let half = DemoSite.simulatedCoverage(level: 0, progress: 0.5).fraction(inside: outline)
        let full = DemoSite.simulatedCoverage(level: 0, progress: 1).fraction(inside: outline)
        XCTAssertLessThan(half, full)
        XCTAssertGreaterThan(full, 0.9)
    }

    // MARK: Object shapes

    func testFootprintOfLShapedPointsStaysConcave() throws {
        // Dense points over an L: 2 x 1.4 m with a 1.5 x 0.65 m notch.
        var pts: [Vec2] = []
        var y = 0.0
        while y <= 1.4 {
            var x = 0.0
            while x <= 2.0 {
                if !(x > 0.7 && y < 0.75) { pts.append(Vec2(x, y)) }
                x += 0.03
            }
            y += 0.03
        }
        let fp = try XCTUnwrap(ObjectShape.footprint(of: pts))
        let area = abs(polygonArea(fp))
        // L area = 2*1.4 - 1.3*0.75 = 1.825; the convex hull would be ~2.4.
        XCTAssertEqual(area, 1.825, accuracy: 0.2)
        XCTAssertFalse(pointInPolygon(Vec2(1.6, 0.3), fp), "notch must stay outside")
        XCTAssertTrue(pointInPolygon(Vec2(0.3, 0.3), fp))
    }

    func testRefineUsesMeshInsideTheBoxOnly() {
        let box = [Vec2(0, 0), Vec2(2, 0), Vec2(2, 1), Vec2(0, 1)]
        var obstacles = [Obstacle(id: "o1", category: "table", materialId: "furniture_light", materialSource: .suggested,
                                  polygon: box, heightM: 0.8, baseM: 0, detectionConfidence: "high")]
        var samples: [MeshSample] = []
        var x = 0.0
        while x <= 2 {
            var z = 0.0
            while z <= 1 {
                // Plan y = -z, so place the table at world z in [-1, 0].
                samples.append(MeshSample(p: Vec3(x, 0.74, -z), cls: .table))
                z += 0.03
            }
            x += 0.03
        }
        samples.append(MeshSample(p: Vec3(5, 0.7, -5), cls: .table))       // another object, outside the box
        samples.append(MeshSample(p: Vec3(1, 1.2, -0.5), cls: .wall))      // wall points are ignored
        let n = ObjectShape.refine(&obstacles, samples: samples, floorY: 0)
        XCTAssertEqual(n, 1)
        XCTAssertEqual(obstacles[0].shapeSource, "lidar_mesh")
        XCTAssertEqual(abs(polygonArea(obstacles[0].outline)), 2, accuracy: 0.35)
        XCTAssertEqual(obstacles[0].measuredHeightM ?? 0, 0.74, accuracy: 0.02)
    }

    func testGroupsAndFilter() {
        XCTAssertEqual(ObjectGroup.of(category: "sofa"), .furniture)
        XCTAssertEqual(ObjectGroup.of(category: "refrigerator"), .appliances)
        XCTAssertEqual(ObjectGroup.of(category: "server_rack"), .it)
        XCTAssertEqual(ObjectGroup.of(category: "cubicle"), .partitions)
        XCTAssertEqual(ObjectGroup.of(category: "something_new"), .other)
        var f = ObjectFilter()
        f.toggle(.furniture)
        let demo = DemoSite.floor(level: 0, name: "G")
        let shown = demo.obstacles.filter { f.shows($0) }
        XCTAssertFalse(shown.contains { $0.group == .furniture })
        XCTAssertTrue(shown.contains { $0.group == .it })
        XCTAssertEqual(f.hiddenMeshClasses, [.table, .seat])
    }

    func testDemoHasTracedShapesThatExport() throws {
        let p = DemoSite.project()
        let traced = p.floors.flatMap { $0.obstacles }.filter { $0.shapeSource == "lidar_mesh" }
        XCTAssertGreaterThanOrEqual(traced.count, 4)
        for o in traced { XCTAssertNotEqual(abs(polygonArea(o.outline)), abs(polygonArea(o.polygon)), accuracy: 0.01) }
        let json = try SiteModelExporter.jsonData(SiteModelExporter.document(project: p, mappings: [:]))
        let text = String(decoding: json, as: UTF8.self)
        XCTAssertTrue(text.contains("\"footprint\""))
        XCTAssertTrue(text.contains("\"lidar_mesh\""))
    }

    func testMeetingTableIsOvalInsideMeetingRoomAfterScan() throws {
        for setupFloor in [DemoSite.floor(level: 0, name: "G"), DemoSite.blueprintFloor(level: 0)] {
            var f = setupFloor
            let before = f.walls
            DemoSite.applySimulatedScan(to: &f, faces: DemoSite.simulatedScanFaces(level: 0).flatMap { $0 })
            ScanMerge.carryOver(from: before, into: &f.walls, library: .defaults)
            let meeting = try XCTUnwrap(f.rooms.first { $0.name.hasPrefix("Meeting") })
            let table = try XCTUnwrap(f.obstacles.first { $0.category == "table" && pointInPolygon(polygonCentroid($0.outline), meeting.polygon) })
            XCTAssertEqual(table.id, "o4")
            XCTAssertEqual(table.shapeSource, "lidar_mesh")
            XCTAssertEqual(table.outline.count, 16, "oval footprint, not the box")
            for p in table.outline { XCTAssertTrue(pointInPolygon(p, meeting.polygon), "\(p) outside the meeting room") }
            XCTAssertEqual(abs(polygonArea(table.outline)), Double.pi * 1.4 * 0.55, accuracy: 0.1)
            // o6 is the L-shaped desk in Office A, not the meeting table.
            let office = try XCTUnwrap(f.rooms.first { $0.name == "Office A" })
            let desk = try XCTUnwrap(f.obstacles.first { $0.id == "o6" })
            for p in desk.outline { XCTAssertTrue(pointInPolygon(p, office.polygon)) }
        }
    }

    func testAPBadgeKeepsOffTheTableWhenNearSpotsAreTaken() {
        // The meeting-room AP on a large phone: dimension tags block below, left and right; the
        // oval table sits just above the dot. The badge must not land on the table.
        let c = CGPoint(x: 0, y: 0)
        let hard = [CGRect(x: -22, y: 22, width: 44, height: 16), CGRect(x: -75, y: -22, width: 16, height: 44),
                    CGRect(x: 59, y: -22, width: 16, height: 44)]
        let table = CGRect(x: -24.6, y: -28.7, width: 49.2, height: 16.2)
        let pill = BadgePlacement.pick(around: c, width: 60, height: 18, hard: hard, soft: [table])
        XCTAssertFalse(pill.intersects(table))
        XCTAssertFalse(hard.contains { $0.intersects(pill) })
        XCTAssertFalse(pill.intersects(CGRect(x: -11, y: -11, width: 22, height: 22)))
        XCTAssertTrue(BadgePlacement.needsLeader(pill, dot: c))
        // With room to spare it stays right under the dot.
        let free = BadgePlacement.pick(around: c, width: 60, height: 18, hard: [], soft: [table])
        XCTAssertEqual(free, CGRect(x: -30, y: 13, width: 60, height: 18))
        XCTAssertFalse(BadgePlacement.needsLeader(free, dot: c))
    }

    // MARK: Evidence

    func testWallInViewAndReattach() {
        let walls = [
            Wall(id: "near", start: Vec2(2, -1), end: Vec2(2, 1), heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault,
                 thicknessConfidence: 0, materialId: "drywall", materialSource: .none, materialConfidence: 0, detectionConfidence: "high"),
            Wall(id: "far", start: Vec2(5, -1), end: Vec2(5, 1), heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault,
                 thicknessConfidence: 0, materialId: "drywall", materialSource: .none, materialConfidence: 0, detectionConfidence: "high"),
        ]
        XCTAssertEqual(EvidencePlanner.wallInView(position: .zero, heading: 0, walls: walls), 0)
        XCTAssertNil(EvidencePlanner.wallInView(position: .zero, heading: Double.pi, walls: walls))
        let item = EvidenceItem(id: "e1", kind: .photo, file: "x.jpg", objectType: "wall", objectId: "live3", at: Date(),
                                cameraPosition: Vec2(3, 0), cameraHeadingRad: 0, detail: "")
        let attached = EvidencePlanner.attach([item], walls: walls, obstacles: [])
        XCTAssertEqual(attached[0].objectId, "far")
        XCTAssertEqual(EvidencePlanner.wallsMissingPhotos(walls: walls, evidence: attached).map { $0.id }, ["near"])
    }

    func testSimulatedEvidenceCoversEveryWallAndObject() {
        let f = DemoSite.floor(level: 0, name: "G")
        let ev = DemoSite.simulatedEvidence(for: f)
        XCTAssertTrue(EvidencePlanner.wallsMissingPhotos(walls: f.walls, evidence: ev).isEmpty)
        XCTAssertEqual(ev.filter { $0.kind == .photo && $0.objectType == "obstacle" }.count, f.obstacles.count)
        XCTAssertEqual(ev.filter { $0.kind == .mesh }.count, 1)
    }

    func testRescanKeepsMaterialsAndMeasuredThickness() {
        // The demo floor has confirmed materials; a simulated re-scan produces unknown-material faces.
        let before = DemoSite.floor(level: 0, name: "G")
        var after = before
        DemoSite.applySimulatedScan(to: &after, faces: DemoSite.simulatedScanFaces(level: 0).flatMap { $0 })
        XCTAssertTrue(after.walls.allSatisfy { $0.materialId == MaterialLibrary.unknownId })
        let r = ScanMerge.carryOver(from: before.walls, into: &after.walls, library: .defaults)
        XCTAssertGreaterThanOrEqual(r.matched, after.walls.count - 1)
        XCTAssertLessThanOrEqual(after.walls.filter { $0.materialId == MaterialLibrary.unknownId }.count, 1)
        // Exterior concrete walls get concrete's typical thickness, not the unknown 12 cm default.
        let exterior = after.walls.filter { $0.length > 19 && $0.materialId == "concrete" }
        XCTAssertFalse(exterior.isEmpty)
        for w in exterior { XCTAssertGreaterThan(w.thicknessM, 0.15) }
        // A wall measured from both faces keeps its own measurement.
        XCTAssertTrue(after.walls.contains { $0.thicknessSource == .twoSided })
    }

    func testNewFloorFieldsRoundTrip() throws {
        var f = DemoSite.floor(level: 0, name: "G")
        var u = BlueprintUnderlay(imageFile: "bp.png", widthPx: 100, heightPx: 50, source: "pdf")
        u.setScale(a: Vec2(0, 0), b: Vec2(100, 0), distanceM: 20)
        f.underlay = u
        f.coverage = DemoSite.simulatedCoverage(level: 0, progress: 0.3)
        f.evidence = DemoSite.simulatedEvidence(for: f)
        let back = try JSONDecoder().decode(Floor.self, from: JSONEncoder().encode(f))
        XCTAssertEqual(back.underlay, f.underlay)
        XCTAssertEqual(back.coverage?.hits.count, f.coverage?.hits.count)
        XCTAssertEqual(back.evidence?.count, f.evidence?.count)
    }
}
