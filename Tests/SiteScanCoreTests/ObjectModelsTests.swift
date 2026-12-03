import XCTest
@testable import SiteScanCore

/// 0.16: objects in 3D in their real shape.
final class ObjectModelsTests: XCTestCase {

    private func obj(_ id: String, _ cat: String, _ c: Vec2, _ sx: Double, _ sz: Double, _ h: Double, base: Double = 0,
                     _ attrs: [String]? = nil) -> Obstacle {
        let hx = sx / 2, hz = sz / 2
        return Obstacle(id: id, category: cat, materialId: "furniture_light", materialSource: .suggested,
                        polygon: [c + Vec2(-hx, -hz), c + Vec2(hx, -hz), c + Vec2(hx, hz), c + Vec2(-hx, hz)],
                        heightM: h, baseM: base, detectionConfidence: "high", attributes: attrs)
    }

    private func floor(_ objects: [Obstacle]) -> SiteProject {
        var f = Floor(id: "f", name: "F", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.walls = [Wall(id: "w", start: Vec2(0, 0), end: Vec2(10, 0), heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault,
                        thicknessConfidence: 0.1, materialId: "drywall", materialSource: .confirmed, materialConfidence: 1,
                        detectionConfidence: "high")]
        f.surveyEnvironment = .office
        f.obstacles = objects
        var p = SiteProject.new(name: "t")
        p.floors = [f]
        return p
    }

    private func group(_ m: Mesh3D, _ id: String) -> Mesh3D.Group? { m.groups.first { $0.name.hasSuffix("_object_\(id)") } }

    func testEveryCategoryGetsAModelInsideItsBox() throws {
        let cats = ["chair", "table", "sofa", "bed", "storage", "refrigerator", "stove", "oven", "dishwasher", "washerDryer",
                    "television", "toilet", "sink", "bathtub", "stairs", "fireplace"]
        let objects = cats.enumerated().map { i, c in obj("o\(i)", c, Vec2(1 + Double(i % 4) * 2.2, 2 + Double(i / 4) * 2.5), 1.0, 0.8, 0.9) }
        let p = floor(objects)
        let m = Mesh3D.build(project: p)
        for o in objects {
            let g = try XCTUnwrap(group(m, o.id), o.category)
            // A real model has more parts than a 12-triangle box.
            XCTAssertGreaterThan(g.triangles.count, 12, o.category)
            // Every vertex stays within the object's box (plus a few cm for handles and rims), and on or above the floor.
            let c = polygonCentroid(o.polygon)
            for v in g.vertices {
                XCTAssertLessThan(abs(v.x - c.x), 0.6, o.category)
                XCTAssertLessThan(abs(-v.z - c.y), 0.6, o.category)
                XCTAssertGreaterThanOrEqual(v.y, -1e-9, o.category)
            }
        }
    }

    func testOfficeChairHasAFiveStarBaseAndFacesTheDesk() throws {
        let desk = obj("d", "table", Vec2(3, 3), 1.6, 0.8, 0.74)
        let chair = obj("c", "chair", Vec2(3, 3.75), 0.6, 0.6, 1.0, ["chair:swivel"])
        let p = floor([desk, chair])
        let m = Mesh3D.build(project: p)
        let g = try XCTUnwrap(group(m, "c"))
        // Backrest: the highest vertices are on the side away from the desk (plan y > chair centre).
        let top = g.vertices.filter { $0.y > 0.9 }
        XCTAssertFalse(top.isEmpty)
        XCTAssertTrue(top.allSatisfy { -$0.z > 3.75 })
        // Five legs near the floor reach out from the centre.
        let feet = g.vertices.filter { $0.y < 0.06 }
        XCTAssertGreaterThanOrEqual(Set(feet.map { "\(Int(($0.x * 10).rounded()))|\(Int(($0.z * 10).rounded()))" }).count, 5)
    }

    func testDeskHasLegsNotASolidBlock() throws {
        let p = floor([obj("d", "table", Vec2(3, 3), 3.2, 1.4, 0.74)])
        let g = try XCTUnwrap(group(Mesh3D.build(project: p), "d"))
        // Halfway up, only legs: nothing near the middle of the desk.
        let mid = g.vertices.filter { $0.y > 0.3 && $0.y < 0.4 }
        XCTAssertTrue(mid.allSatisfy { abs(-$0.z - 3) > 0.4 || abs($0.x - 3) > 0.1 })
    }

    func testSimpleBoxesStillAvailable() throws {
        let p = floor([obj("c", "chair", Vec2(3, 3), 0.6, 0.6, 1.0)])
        var o = Mesh3D.Options(); o.objectModels = false
        XCTAssertEqual(try XCTUnwrap(group(Mesh3D.build(project: p, options: o), "c")).triangles.count, 12)
    }
}
