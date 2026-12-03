import XCTest
@testable import SiteScanCore

/// A floor scanned in several sessions: gaps to scan, adding rooms without touching the old
/// ones (RoomAppend), lining a session up with part of the plan (WallFit.fitPartial,
/// AppendAlignment), doorframe labels and session records.
final class AddRoomsTests: XCTestCase {

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2, material: String = "drywall") -> Wall {
        Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault, thicknessConfidence: 0.3,
             materialId: material, materialSource: .confirmed, materialConfidence: 1, detectionConfidence: "high")
    }

    private func rect(_ id: String, _ name: String, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Room {
        Room(id: id, name: name, polygon: [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)])
    }

    private func door(_ id: String, wall: String, offset: Double, center: Vec2) -> Opening {
        Opening(id: id, wallId: wall, kind: .door, offsetM: offset, widthM: 0.9, heightM: 2.1, sillM: 0, materialId: "wood_door",
                materialSource: .confirmed, detectionConfidence: "high", center: center)
    }

    /// Session 1: room A (0..5 × 0..6) and room B (5..10 × 0..4), with a door in B's east wall
    /// leading to space nobody has scanned yet.
    private func sessionOne() -> Floor {
        var f = Floor(id: "f1", name: "Level 1", level: 1, elevationM: 0, ceilingHeightM: 2.7)
        f.floorWorldY = 0
        f.walls = [
            wall("w_s_a", Vec2(0, 0), Vec2(5, 0)), wall("w_s_b", Vec2(5, 0), Vec2(10, 0)),
            wall("w_n_a", Vec2(0, 6), Vec2(5, 6)), wall("w_n_b", Vec2(5, 4), Vec2(10, 4)),
            wall("w_w_a", Vec2(0, 0), Vec2(0, 6)), wall("w_ab", Vec2(5, 0), Vec2(5, 6)),
            wall("w_e_b", Vec2(10, 0), Vec2(10, 4), material: "brick"),
        ]
        f.openings = [door("d_e_b", wall: "w_e_b", offset: 2, center: Vec2(10, 2))]
        f.rooms = [rect("r_a", "Office", 0, 0, 5, 6), rect("r_b", "Meeting", 5, 0, 10, 4)]
        f.scanFrameId = "frame1"
        return f
    }

    /// Session 2 in the floor's coordinates: a bit of B (seen while lining up), then rooms C and D.
    private func sessionTwoWalls(includeB: Bool = true) -> [Wall] {
        var w: [Wall] = []
        if includeB {
            w += [wall("n_bn", Vec2(8, 4), Vec2(10, 4)), wall("n_bs", Vec2(8, 0), Vec2(10, 0)), wall("n_be", Vec2(10, 0), Vec2(10, 4))]
        }
        w += [
            wall("n_cw", Vec2(10, 0), Vec2(10, 6)), wall("n_cs", Vec2(10, 0), Vec2(16, 0)), wall("n_ce", Vec2(16, 0), Vec2(16, 6)),
            wall("n_cd", Vec2(10, 6), Vec2(16, 6)), wall("n_de", Vec2(16, 6), Vec2(16, 9)), wall("n_dn", Vec2(10, 9), Vec2(16, 9)),
            wall("n_dw", Vec2(10, 6), Vec2(10, 9)),
        ]
        return w
    }

    private func sessionTwo() -> Floor {
        var f = Floor(id: "f1", name: "Level 1", level: 1, elevationM: 0, ceilingHeightM: 2.7)
        f.walls = sessionTwoWalls()
        f.openings = [door("d_cw", wall: "n_cw", offset: 2, center: Vec2(10, 2))]
        f.rooms = [rect("r1", "Meeting", 8, 0, 10, 4), rect("r2", "Office", 10, 0, 16, 6), rect("r3", "Store", 10, 6, 16, 9)]
        return f
    }

    private func moved(_ walls: [Wall], by t: PlanTransform) -> [Wall] {
        walls.map { w in var w = w; w.start = t.apply(w.start); w.end = t.apply(w.end); return w }
    }

    // MARK: Gaps

    func testDoorIntoUnscannedSpaceIsAGap() {
        let gaps = FloorGaps.find(sessionOne())
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.id, "d_e_b")
        XCTAssertEqual(gaps.first?.fromRoom, "Meeting")
        XCTAssertEqual(gaps.first?.outward.x ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(gaps.first?.heading, "east")
    }

    // MARK: RoomAppend

    func testAppendAddsNewRoomsAndKeepsOldOnes() {
        let old = sessionOne()
        let r = RoomAppend.apply(new: sessionTwo(), onto: old)
        let f = r.floor
        // Old rooms and walls untouched.
        for w in old.walls { XCTAssertEqual(f.wall(w.id), w) }
        XCTAssertEqual(f.rooms.filter { ["r_a", "r_b"].contains($0.id) }, old.rooms)
        // The bit of B seen again is skipped; C and D are added with unique names.
        XCTAssertEqual(r.report.roomsSkipped, 1)
        XCTAssertEqual(r.report.roomsAdded, 2)
        XCTAssertEqual(Set(f.rooms.map { $0.name }).count, f.rooms.count)
        XCTAssertTrue(f.rooms.contains { $0.name == "Office 2" })
        // B's walls seen again and B's east wall are shared; C's west wall keeps only its new part.
        XCTAssertEqual(r.report.wallsShared, 3)
        XCTAssertNil(f.wall("n_bn")); XCTAssertNil(f.wall("n_be"))
        let cw = f.wall("n_cw")
        XCTAssertNotNil(cw)
        XCTAssertEqual(cw?.segment.length ?? 0, 2, accuracy: 0.01)
        XCTAssertEqual(min(cw?.start.y ?? 0, cw?.end.y ?? 0), 4, accuracy: 0.01)
        // The door seen from C is the same door: not added twice.
        XCTAssertEqual(f.openings.filter { $0.kind == .door }.count, 1)
        XCTAssertEqual(r.report.openingsMerged, 1)
        // The shared wall keeps its material.
        XCTAssertEqual(f.wall("w_e_b")?.materialId, "brick")
        XCTAssertEqual(Set(r.added.roomIds), Set(["r2", "r3"]))
        XCTAssertTrue(r.added.wallIds.contains("n_cw"))
        XCTAssertFalse(FloorGaps.find(f).contains { $0.id == "d_e_b" })
    }

    func testCoverageGridsMerge() {
        var a = CoverageGrid(); a.add(Vec2(1, 1), weight: 5)
        var b = CoverageGrid(); b.add(Vec2(1, 1), weight: 10); b.add(Vec2(12, 3), weight: 20)
        let m = a.merging(b)
        XCTAssertEqual(m.quality(at: Vec2(1, 1)), .good)
        XCTAssertEqual(m.quality(at: Vec2(12, 3)), .good)
    }

    // MARK: Lining up

    func testPartialFitFindsTheSessionFromTheWallsAroundTheDoor() {
        let old = sessionOne()
        let truth = PlanTransform(rotationRad: -52 * .pi / 180, offset: Vec2(-3, 7))
        let newFrame = moved(sessionTwoWalls(), by: truth.inverse)
        // The surveyor started in the doorway from B, a step inside C.
        let start = truth.inverse.apply(Vec2(10.6, 2.2))
        let s2 = sessionTwo()
        let back = truth.inverse
        let rooms = s2.rooms.map { $0.polygon.map(back.apply) }
        var openings = s2.openings
        for i in openings.indices { openings[i].center = back.apply(openings[i].center) }
        let a = AppendAlignment.decide(newWalls: newFrame, newFloorY: -1.2, old: old, near: Vec2(10, 2), inFloorFrame: false,
                                       areaTransform: nil, seen: AnchorSightings(), startInSession: start,
                                       newRooms: rooms, newOpenings: openings)
        guard case .sharedWalls(let t, let m) = a else { return XCTFail("expected shared walls, got \(a)") }
        XCTAssertGreaterThan(m, 5)
        XCTAssertEqual(WallFit.normalise(t.rotationRad - truth.rotationRad), 0, accuracy: 0.01)
        XCTAssertLessThan(t.apply(truth.inverse.apply(Vec2(16, 9))).distance(to: Vec2(16, 9)), 0.1)
        XCTAssertEqual(t.dy, 1.2, accuracy: 1e-9)
    }

    func testWallsInOneDirectionOnlyNeedPlacingByHand() {
        let old = sessionOne()
        let truth = PlanTransform(rotationRad: 0.4, offset: Vec2(2, 2))
        let newFrame = moved(sessionTwoWalls(includeB: false), by: truth.inverse)
        let a = AppendAlignment.decide(newWalls: newFrame, newFloorY: 0, old: old, near: Vec2(10, 2), inFloorFrame: false,
                                       areaTransform: nil, seen: AnchorSightings())
        guard case .needsPlacement = a else { return XCTFail("expected placement by hand, got \(a)") }
        XCTAssertNil(a.transform)
    }

    func testTwoDoorframeLabelsLineUpOnTheirOwn() {
        var old = sessionOne()
        old.anchors = [FloorAnchor(id: "AN-0000-0001", position: Vec2(10, 1)), FloorAnchor(id: "AN-0000-0002", position: Vec2(10, 3.5))]
        let truth = PlanTransform(rotationRad: 1.1, offset: Vec2(-4, 1))
        let back = truth.inverse
        var seen = AnchorSightings()
        for (id, p) in [("AN-0000-0001", Vec2(10, 1)), ("AN-0000-0002", Vec2(10, 3.5))] {
            let q = back.apply(p)
            seen.add(id, world: Vec3(q.x, 1.4, -q.y))
        }
        let newFrame = moved(sessionTwoWalls(includeB: false), by: back)
        let a = AppendAlignment.decide(newWalls: newFrame, newFloorY: 0, old: old, near: nil, inFloorFrame: false,
                                       areaTransform: nil, seen: seen)
        guard case .marker(let t, let n) = a else { return XCTFail("expected labels, got \(a)") }
        XCTAssertEqual(n, 2)
        XCTAssertLessThan(t.apply(back.apply(Vec2(16, 9))).distance(to: Vec2(16, 9)), 0.1)
    }

    func testSavedMapNeedsNoFitting() {
        let area = PlanTransform(rotationRad: 0.2, offset: Vec2(1, 1))
        XCTAssertEqual(AppendAlignment.decide(newWalls: [], newFloorY: 0, old: sessionOne(), near: nil, inFloorFrame: true,
                                              areaTransform: nil, seen: AnchorSightings()), .savedMap(nil))
        XCTAssertEqual(AppendAlignment.decide(newWalls: [], newFloorY: 0, old: sessionOne(), near: nil, inFloorFrame: true,
                                              areaTransform: area, seen: AnchorSightings()).transform, area)
    }

    func testSnapNudgesAHandPlacementOntoTheWalls() {
        let old = sessionOne()
        let newWalls = sessionTwoWalls()
        let rough = PlanTransform(rotationRad: 3 * .pi / 180, offset: Vec2(0.35, -0.25))
        let snapped = WallFit.snap(new: newWalls, old: old.walls, from: rough)
        XCTAssertLessThan(snapped.apply(Vec2(10, 4)).distance(to: Vec2(10, 4)), 0.08)
        XCTAssertEqual(snapped.rotationRad, 0, accuracy: 0.01)
        // Far off: left alone.
        let far = PlanTransform(rotationRad: 0, offset: Vec2(30, 30))
        XCTAssertEqual(WallFit.snap(new: newWalls, old: old.walls, from: far), far)
    }

    // MARK: Labels and sessions

    func testAnchorMarkers() {
        let id = AnchorMarker.make(existing: [])
        XCTAssertEqual(AnchorMarker.parse(AnchorMarker.qrPayload(id)), id)
        XCTAssertNil(AnchorMarker.parse("SSAP:AP-0000-0001"))
        XCTAssertNil(MarkerID.parse("SSAN:AN-0000-0001"))
        var fusion = DeviceFusion()
        XCTAssertNil(fusion.add(DeviceObservation(category: nil, confidence: 0.3, source: .barcode, world: Vec3(1, 1, -2), text: "SSAN:AN-0000-0001")))
        XCTAssertEqual(fusion.anchors.count, 1)
        XCTAssertTrue(fusion.tracks.isEmpty)
        let recorded = FloorAnchor.record(fusion.anchors, into: [], floorY: 0, session: 2)
        XCTAssertEqual(recorded.first?.position, Vec2(1, 2))
        XCTAssertEqual(recorded.first?.heightM, 1)
    }

    func testSessionsCanBeListedAndRemoved() {
        var base = sessionOne()
        FloorSessions.ensureBaseline(&base)
        XCTAssertEqual(base.scanSessions?.count, 1)
        XCTAssertEqual(FloorSessions.nextIndex(base), 2)
        let r = RoomAppend.apply(new: sessionTwo(), onto: base)
        var f = r.floor
        var rec = ScanSessionRecord(index: 2, at: Date(), lineUp: .sharedWalls)
        rec.roomIds = r.added.roomIds; rec.wallIds = r.added.wallIds; rec.openingIds = r.added.openingIds
        f.scanSessions = (base.scanSessions ?? []) + [rec]
        XCTAssertEqual(FloorSessions.session(ofRoom: "r2", in: f)?.index, 2)
        XCTAssertEqual(FloorSessions.session(ofRoom: "r_a", in: f)?.index, 1)
        let back = FloorSessions.removing(session: 2, from: f)
        XCTAssertEqual(back.rooms, base.rooms)
        XCTAssertEqual(back.walls, base.walls)
        XCTAssertEqual(back.openings, base.openings)
        XCTAssertEqual(back.scanSessions?.count, 1)
    }

    func testOldFloorFilesStillLoad() throws {
        let f = sessionOne()
        let data = try JSONEncoder().encode(f)
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "scanSessions"); json.removeValue(forKey: "anchors")
        let back = try JSONDecoder().decode(Floor.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.scanSessions)
        XCTAssertNil(back.anchors)
    }
}
