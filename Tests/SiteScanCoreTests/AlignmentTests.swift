import XCTest
@testable import SiteScanCore

/// Re-scans in a new coordinate frame: moving scan results (PlanTransform, ScanContent),
/// lining walls up with the old plan (WallFit) and deciding what may carry over (ScanAlignment).
final class AlignmentTests: XCTestCase {

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> Wall {
        Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault, thicknessConfidence: 0.3,
             materialId: "drywall", materialSource: .confirmed, materialConfidence: 1, detectionConfidence: "high")
    }

    private func moved(_ walls: [Wall], by t: PlanTransform) -> [Wall] {
        walls.map { w in var w = w; w.start = t.apply(w.start); w.end = t.apply(w.end); return w }
    }

    private func close(_ a: Vec2, _ b: Vec2, _ tol: Double = 0.05, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(a.distance(to: b), tol, "\(a) vs \(b)", file: file, line: line)
    }

    // MARK: PlanTransform

    func testInverseAndComposition() {
        let t = PlanTransform(rotationRad: 0.7, offset: Vec2(3, -2), dy: 0.4)
        let u = PlanTransform(rotationRad: -1.9, offset: Vec2(-1, 5), dy: -0.1)
        let p = Vec2(4.2, 1.3)
        close(t.inverse.apply(t.apply(p)), p, 1e-9)
        close(t.then(u).apply(p), u.apply(t.apply(p)), 1e-9)
        let w = Vec3(1, 1.5, -2)
        let moved = t.apply(w)
        close(moved.plan, t.apply(w.plan), 1e-9)
        XCTAssertEqual(moved.y, 1.9, accuracy: 1e-9)
    }

    func testRigidFitRecoversAMove() {
        let t = PlanTransform(rotationRad: 0.3, offset: Vec2(2, 1))
        let a = [Vec2(0, 0), Vec2(5, 0), Vec2(5, 3), Vec2(1, 4)]
        let fit = WallFit.rigidFit(a, a.map(t.apply))!
        XCTAssertEqual(fit.rotationRad, 0.3, accuracy: 1e-9)
        close(fit.offset, Vec2(2, 1), 1e-9)
    }

    // MARK: WallFit

    func testFitRecoversARescanOfTheDemoFloor() {
        let old = DemoSite.project().floors[0].walls
        XCTAssertGreaterThan(old.count, 8)
        // The re-scan: a new frame, a few walls missing, a little noise.
        let truth = PlanTransform(rotationRad: 37 * .pi / 180, offset: Vec2(5, -3))
        var rescan = Array(old.enumerated().filter { $0.offset % 5 != 2 }.map { $0.element })
        rescan = rescan.enumerated().map { i, w in
            var w = w
            let n = Vec2(Double(i % 3) * 0.01 - 0.01, Double(i % 2) * 0.01)
            w.start = w.start + n; w.end = w.end + n
            return w
        }
        let newFrame = moved(rescan, by: truth.inverse)

        guard case .fitted(let r) = WallFit.fit(new: newFrame, old: old) else {
            return XCTFail("expected a fit, got \(WallFit.fit(new: newFrame, old: old))")
        }
        XCTAssertGreaterThan(r.score, 0.8)
        XCTAssertEqual(WallFit.normalise(r.transform.rotationRad - truth.rotationRad), 0, accuracy: 0.01)
        for w in newFrame.prefix(5) {
            close(r.transform.apply(w.start), truth.apply(w.start), 0.06)
        }
    }

    func testFitIsIdentityWhenAlreadyLinedUp() {
        let old = DemoSite.project().floors[0].walls
        guard case .fitted(let r) = WallFit.fit(new: old, old: old) else { return XCTFail() }
        XCTAssertEqual(r.transform.rotationRad, 0, accuracy: 0.002)
        XCTAssertLessThan(r.transform.offset.length, 0.02)
    }

    func testSymmetricRoomIsAmbiguous() {
        // A plain 10 x 6 m room looks the same turned half way round.
        let c = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 6), Vec2(0, 6)]
        let old = (0..<4).map { wall("w\($0)", c[$0], c[($0 + 1) % 4]) }
        let rescan = moved(old, by: PlanTransform(rotationRad: 1.1, offset: Vec2(-4, 7)))
        guard case .ambiguous = WallFit.fit(new: rescan, old: old) else {
            return XCTFail("a symmetric room must not be lined up automatically")
        }
    }

    func testTooLittleToCompareIsPoor() {
        let old = DemoSite.project().floors[0].walls
        let one = [wall("x", Vec2(0, 0), Vec2(2, 0))]
        guard case .poor = WallFit.fit(new: one, old: old) else { return XCTFail() }
    }

    // MARK: ScanAlignment

    func testAlignmentDecisions() {
        let demo = DemoSite.project().floors[0]
        let empty = Floor(id: "e", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        XCTAssertEqual(ScanAlignment.decide(newWalls: demo.walls, old: empty, inFloorFrame: false), .firstScan)
        XCTAssertEqual(ScanAlignment.decide(newWalls: [], old: demo, inFloorFrame: true), .sameFrame)

        let shifted = moved(demo.walls, by: PlanTransform(rotationRad: -0.4, offset: Vec2(8, 2)))
        let a = ScanAlignment.decide(newWalls: shifted, old: demo, inFloorFrame: false)
        XCTAssertTrue(a.carriesOver)
        XCTAssertFalse(a.newMapMatchesFloor)
        XCTAssertNotNil(a.transform)

        let n = ScanAlignment.decide(newWalls: [wall("x", Vec2(0, 0), Vec2(1, 0))], old: demo, inFloorFrame: false)
        XCTAssertFalse(n.carriesOver)
        XCTAssertTrue(n.newMapMatchesFloor)
        XCTAssertTrue(n.summary.contains("Couldn't line"))
    }

    // MARK: ScanContent

    func testScanContentMovesEverythingTogether() {
        let t = PlanTransform(rotationRad: .pi / 2, offset: Vec2(1, 2), dy: 0.25)
        var c = ScanContent()
        c.walls = [wall("w", Vec2(0, 0), Vec2(4, 0))]
        c.rooms = [Room(id: "r", name: "R", polygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3)])]
        c.floorWorldY = -1.2
        c.evidence = [EvidenceItem(id: "e", kind: .photo, file: nil, objectType: "wall", objectId: "w", at: Date(),
                                   cameraPosition: Vec2(2, 1), cameraHeadingRad: 0, detail: "")]
        c.devices = [DetectedDevice(id: "d", category: .accessPoint, name: nil, confidence: 0.9, sources: [.labelText],
                                    position: Vec2(3, 0), heightM: 2.8, worldPosition: Vec3(3, 1.6, 0))]
        var grid = CoverageGrid()
        for _ in 0..<20 { grid.add(Vec2(2.1, 0.1)) }
        c.coverage = grid
        var u = BlueprintUnderlay(imageFile: "b.png", widthPx: 100, heightPx: 100, source: "image")
        u.alignment = Similarity2D(scale: 0.05, rotation: 0.2, tx: 1, ty: -1)
        c.underlay = u

        c.move(by: t)
        close(c.walls[0].start, Vec2(1, 2), 1e-9)
        close(c.walls[0].end, Vec2(1, 6), 1e-9)
        close(c.rooms[0].polygon[2], t.apply(Vec2(4, 3)), 1e-9)
        XCTAssertEqual(c.floorWorldY, -0.95, accuracy: 1e-9)
        close(c.evidence[0].cameraPosition!, t.apply(Vec2(2, 1)), 1e-9)
        XCTAssertEqual(c.evidence[0].cameraHeadingRad!, .pi / 2, accuracy: 1e-9)
        close(c.devices[0].position, t.apply(Vec2(3, 0)), 1e-9)
        close(c.devices[0].worldPosition!.plan, c.devices[0].position, 1e-9)
        XCTAssertEqual(c.devices[0].worldPosition!.y, 1.85, accuracy: 1e-9)
        // Coverage stays where the samples were.
        XCTAssertEqual(c.coverage!.quality(at: t.apply(Vec2(2.1, 0.1))), .good)
        XCTAssertEqual(c.coverage!.quality(at: Vec2(2.1, 0.1)), .none)
        // The blueprint still lands on the same physical spot.
        let px = Vec2(40, 60)
        close(c.underlay!.alignment!.apply(px), t.apply(u.alignment!.apply(px)), 1e-9)
    }
}
