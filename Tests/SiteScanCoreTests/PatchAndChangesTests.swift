import XCTest
@testable import SiteScanCore

/// Patching one room, "changed since last survey", ceiling construction, slab thickness and the Home mode.
final class PatchAndChangesTests: XCTestCase {

    private func demoFloor() -> (SiteProject, Floor, Room) {
        let p = DemoSite.project()
        let f = p.floors[0]
        let room = f.rooms.max { abs(polygonArea($0.polygon)) < abs(polygonArea($1.polygon)) }!
        return (p, f, room)
    }

    func testPatchReplacesOnlyTheRoom() {
        let (_, old, room) = demoFloor()
        let poly = room.polygon
        let inside = old.walls.filter { RoomPatch.inRegion($0.segment.midpoint, poly) }
        let outside = old.walls.filter { !RoomPatch.inRegion($0.segment.midpoint, poly) }
        XCTAssertFalse(inside.isEmpty)
        XCTAssertFalse(outside.isEmpty)

        // The patch scan: the room's walls again (same ids, as a new scan would reuse them),
        // one new partition across the room, and a wall far away that must be ignored.
        var patch = old
        patch.walls = inside
        let c = RoomPatch.centre(poly)
        var partition = inside[0]
        partition.start = c + Vec2(-0.5, 0)
        partition.end = c + Vec2(0.5, 0)
        partition.id = outside[0].id  // an id the floor keeps: must be renamed
        var far = inside[0]
        far.id = "far"
        far.start = Vec2(500, 500); far.end = Vec2(501, 500)
        patch.walls += [partition, far]
        patch.rooms = [Room(id: "new_room", name: "Room 1", polygon: poly, ceilingHeightM: 3.1, ceilingSource: "lidar_mesh")]

        let r = RoomPatch.apply(patch: patch, onto: old, roomId: room.id)!
        let f = r.floor
        XCTAssertEqual(r.report.wallsRemoved, inside.count)
        XCTAssertEqual(r.report.wallsAdded, inside.count + 1)
        XCTAssertEqual(f.walls.count, old.walls.count + 1, "the rest of the floor is unchanged")
        XCTAssertFalse(f.walls.contains { $0.id == "far" })
        XCTAssertEqual(Set(f.walls.map { $0.id }).count, f.walls.count, "ids stay unique")
        for w in outside { XCTAssertTrue(f.walls.contains(w)) }
        // The room keeps its identity and takes the measured ceiling.
        let patched = f.rooms.first { $0.id == room.id }!
        XCTAssertEqual(patched.name, room.name)
        XCTAssertEqual(patched.ceilingHeightM, 3.1)
        XCTAssertEqual(f.rooms.count, old.rooms.count)
        XCTAssertEqual(f.accessPoints, old.accessPoints, "APs are never touched")
        XCTAssertTrue(r.report.summary.contains(room.name))
    }

    func testPatchNeighbourhoodIsAroundTheRoom() {
        let (_, old, room) = demoFloor()
        let n = RoomPatch.neighbourhood(of: old, roomId: room.id)!
        XCTAssertEqual(n.rooms.map { $0.id }, [room.id])
        XCTAssertLessThanOrEqual(n.walls.count, old.walls.count)
        XCTAssertNil(RoomPatch.neighbourhood(of: old, roomId: "nope"))
    }

    func testBaselineIsTheSurveyBeforeTheLatest() {
        var (_, f, _) = demoFloor()
        XCTAssertNil(SurveyChanges.baselineVersion(f))
        var v1 = FloorVersioning.makeVersion(of: f, previous: nil, kind: .scan, author: "t")
        v1.number = 1
        var e = FloorVersioning.makeVersion(of: f, previous: nil, kind: .edit, author: "t")
        e.number = 2
        var v3 = FloorVersioning.makeVersion(of: f, previous: nil, kind: .scan, author: "t")
        v3.number = 3
        f.versions = [v1, e]
        XCTAssertNil(SurveyChanges.baselineVersion(f), "one survey only")
        f.versions = [v1, e, v3]
        XCTAssertEqual(SurveyChanges.baselineVersion(f)?.number, 1)
        XCTAssertEqual(SurveyChanges.latestSurvey(f)?.number, 3)
    }

    func testExportCarriesChangesCeilingAndSlab() throws {
        var p = DemoSite.project()
        let old = p.floors[0]
        var new = old
        new.walls.removeLast()
        new.rooms[0].ceilingType = .suspendedTile
        new.rooms[0].plenumDepthM = 0.6
        new.slabMaterialId = "slab"
        new.slabThicknessM = 0.25
        p.floors[0] = new
        var v = FloorVersioning.makeVersion(of: old, previous: nil, kind: .scan, author: "t")
        v.number = 4
        let doc = SiteModelExporter.document(project: p, mappings: [:], baselines: [new.id: SurveyBaseline(version: v, floor: old)])
        let json = try JSONSerialization.jsonObject(with: SiteModelExporter.jsonData(doc)) as! [String: Any]
        let f = (json["floors"] as! [[String: Any]]).first { $0["id"] as? String == new.id }!
        let ch = f["changes_since_last_survey"] as! [String: Any]
        XCTAssertEqual(ch["baseline_version"] as? Int, 4)
        XCTAssertEqual(ch["removed"] as? Int, 1)
        XCTAssertFalse((ch["items"] as! [Any]).isEmpty)
        let room = (f["rooms"] as! [[String: Any]]).first { $0["id"] as? String == new.rooms[0].id }!
        XCTAssertEqual(room["ceiling_type"] as? String, "suspended_tile")
        XCTAssertEqual(room["plenum_depth_m"] as? Double, 0.6)
        let slab = f["slab"] as! [String: Any]
        XCTAssertEqual(slab["thickness_source"] as? String, "measured")
        XCTAssertEqual(slab["thickness_m"] as? Double, 0.25)
        // Other floors have no earlier survey.
        XCTAssertTrue((json["floors"] as! [[String: Any]]).filter { $0["id"] as? String != new.id }.allSatisfy { $0["changes_since_last_survey"] == nil })
    }

    func testHomeMode() {
        let e = SurveyEnvironment.home
        XCTAssertEqual(e.title, "Home")
        XCTAssertEqual(e.rules.defaultAreaType, "home")
        XCTAssertTrue(AreaType.builtIn.contains { $0.id == "home" })
        XCTAssertEqual(SurveyEnvironment(rawValue: "home"), .home)
    }
}
