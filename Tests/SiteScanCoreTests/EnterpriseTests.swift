import XCTest
@testable import SiteScanCore
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Measurements, outline, mesh analysis, audit trail and the enterprise export formats.
/// Set SITESCAN_EXPORT_DIR to also write the demo site's exports there, for
/// tools/validate_exports.py:
///
///   SITESCAN_EXPORT_DIR=/tmp/sitescan-out swift test --filter EnterpriseTests
///   python3 tools/validate_exports.py /tmp/sitescan-out
final class EnterpriseTests: XCTestCase {

    // MARK: Outline and measurements

    func testOutlineOfDemoFloorIsOnePieceOfTheRightSize() {
        let f = DemoSite.floor(level: 0, name: "Ground")
        let o = FloorOutlineBuilder.build(floor: f)
        XCTAssertGreaterThanOrEqual(o.polygon.count, 4)
        XCTAssertEqual(o.components, 1)
        // Demo office is 20 x 12 m.
        XCTAssertEqual(o.areaM2, 240, accuracy: 25)
        XCTAssertEqual(o.perimeterM, 64, accuracy: 6)
        XCTAssertFalse(o.exteriorWallIds.isEmpty)
    }

    func testOutlineReportsGapsForAnOpenWallEnd() {
        var f = Floor(id: "f", name: "F", level: 0, elevationM: 0, ceilingHeightM: nil)
        func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> Wall {
            Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: 0.12, thicknessSource: .materialDefault,
                 thicknessConfidence: 0.1, materialId: "drywall", materialSource: .none, materialConfidence: 0,
                 detectionConfidence: "high")
        }
        // A U shape: three walls, the fourth side missing.
        f.walls = [wall("a", Vec2(0, 0), Vec2(5, 0)), wall("b", Vec2(5, 0), Vec2(5, 4)), wall("c", Vec2(5, 4), Vec2(0, 4))]
        let o = FloorOutlineBuilder.build(floor: f)
        XCTAssertEqual(o.openEnds.count, 2)
        XCTAssertFalse(o.isClosed)
    }

    func testMinAreaRectOfRotatedRectangle() {
        let a = 0.5
        let d = Vec2(cos(a), sin(a)), n = d.perpendicular
        let poly = [Vec2.zero, d * 6, d * 6 + n * 2, n * 2]
        let r = FloorMeasurements.minAreaRect(poly)
        XCTAssertEqual(r.length, 6, accuracy: 1e-6)
        XCTAssertEqual(r.width, 2, accuracy: 1e-6)
    }

    func testFloorMeasurementsAreConsistent() {
        let p = DemoSite.project()
        for f in p.floors {
            let m = FloorMeasurements(floor: f, library: p.materials)
            XCTAssertEqual(m.walls.count, f.walls.count)
            XCTAssertEqual(m.rooms.count, f.rooms.filter { $0.polygon.count >= 3 }.count)
            XCTAssertEqual(m.aps.count, f.accessPoints.count)
            for w in m.walls.values {
                XCTAssertLessThanOrEqual(w.netArea.value, w.grossArea.value + 1e-9)
                XCTAssert((0...1).contains(w.thickness.confidence))
            }
            for r in m.rooms.values {
                XCTAssertGreaterThan(r.area.value, 0)
                XCTAssertGreaterThanOrEqual(r.length.value + 1e-9, r.width.value)
                XCTAssertEqual(r.volume.value, r.area.value * r.ceilingHeight.value, accuracy: 1e-6)
            }
            let s = m.summary!
            XCTAssertGreaterThan(s.grossArea.value, 0)
            XCTAssertLessThanOrEqual(s.netRoomArea.value, s.grossArea.value * 1.05)
            XCTAssertEqual(s.exteriorWallLength.value + s.interiorWallLength.value, s.wallLength.value, accuracy: 1e-6)
        }
    }

    func testCompassNames() {
        XCTAssertEqual(FloorMeasurements.compass(Vec2(0, 1)), "N")
        XCTAssertEqual(FloorMeasurements.compass(Vec2(1, 0)), "E")
        XCTAssertEqual(FloorMeasurements.compass(Vec2(0, -1)), "S")
        XCTAssertEqual(FloorMeasurements.compass(Vec2(-1, 1)), "NW")
    }

    // MARK: Mesh analysis

    private func doorFloor() -> Floor {
        var f = Floor(id: "f", name: "F", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.floorWorldY = -1.4
        f.walls = [Wall(id: "w1", start: Vec2(0, 0), end: Vec2(4, 0), heightM: 2.7, thicknessM: 0.1,
                        thicknessSource: .materialDefault, thicknessConfidence: 0.1, materialId: "unknown",
                        materialSource: .none, materialConfidence: 0, detectionConfidence: "high")]
        f.openings = [Opening(id: "d1", wallId: "w1", kind: .door, offsetM: 2, widthM: 0.9, heightM: 2.1, sillM: 0,
                              materialId: "door_wood", materialSource: .suggested, isOpen: true,
                              detectionConfidence: "high", center: Vec2(2, 0))]
        f.rooms = [Room(id: "r1", name: "A", polygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)])]
        return f
    }

    func testMeshThicknessFromDoorJambs() {
        let f = doorFloor()
        let floorY = f.floorWorldY!
        var samples: [MeshSample] = []
        // Wall faces at plan y = 0 and y = -0.24 (a 24 cm wall), jamb surfaces at x = 1.55 and 2.45.
        var seed: UInt64 = 42
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        for jamb in [1.55, 2.45] {
            for _ in 0..<60 {
                let depth = -0.24 * rnd(), h = 0.3 + 1.5 * rnd()
                samples.append(MeshSample(p: Vec3(jamb + (rnd() - 0.5) * 0.02, floorY + h, -depth), cls: .door))
            }
        }
        for _ in 0..<200 {   // face points along the wall, both faces
            let x = 4 * rnd(), face = rnd() < 0.5 ? 0.0 : -0.24
            samples.append(MeshSample(p: Vec3(x, floorY + 0.3 + 1.5 * rnd(), -face), cls: .wall))
        }
        let r = MeshAnalysis.thicknessAtOpenings(samples: samples, floor: f)
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].thicknessM, 0.24, accuracy: 0.03)
        XCTAssertGreaterThanOrEqual(r[0].confidence, 0.8)

        var g = f
        let applied = MeshAnalysis.apply(thickness: r, ceilings: [], to: &g)
        XCTAssertEqual(applied.walls, 1)
        XCTAssertEqual(g.walls[0].thicknessSource, .reveal)
    }

    func testMeshCeilingHeight() {
        let f = doorFloor()
        let floorY = f.floorWorldY!
        var samples: [MeshSample] = []
        for i in 0..<50 {
            let x = 0.2 + Double(i % 10) * 0.35, y = 0.2 + Double(i / 10) * 0.5
            samples.append(MeshSample(p: Vec3(x, floorY + 2.85 + (i % 2 == 0 ? 0.01 : -0.01), -y), cls: .ceiling))
        }
        let c = MeshAnalysis.ceilingHeights(samples: samples, floor: f)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].heightM, 2.85, accuracy: 0.02)
        var g = f
        _ = MeshAnalysis.apply(thickness: [], ceilings: c, to: &g)
        XCTAssertEqual(g.rooms[0].ceilingSource, "lidar_mesh")
        let m = FloorMeasurements(floor: g, library: .defaults)
        XCTAssertEqual(m.rooms["r1"]!.ceilingHeight.value, 2.85, accuracy: 0.02)
        XCTAssertGreaterThanOrEqual(m.rooms["r1"]!.ceilingHeight.confidence, 0.8)
    }

    // MARK: Audit

    func testAuditRecordsMaterialAndAPChanges() {
        let old = DemoSite.project()
        var new = old
        // Pick a material the demo wall doesn't already have, so the diff sees a change.
        new.floors[0].walls[0].materialId = old.floors[0].walls[0].materialId == "brick" ? "concrete" : "brick"
        new.floors[0].walls[0].materialSource = .confirmed
        new.floors[0].accessPoints[0].mac = "AA:BB:CC:DD:EE:FF"
        let entries = AuditLog.diff(old: old, new: new, user: "tester")
        XCTAssertTrue(entries.contains { $0.objectType == "wall" && $0.action == "material confirmed" })
        XCTAssertTrue(entries.contains { $0.objectType == "ap" && $0.detail.contains("AA:BB:CC:DD:EE:FF") })
        XCTAssertTrue(entries.allSatisfy { $0.user == "tester" })

        var p = new
        AuditLog.append(entries, to: &p)
        XCTAssertEqual(p.audit?.count, entries.count)
        // Typing more into the same field moments later updates the last entry instead of adding one.
        if let last = entries.last {
            AuditLog.append([last], to: &p)
            XCTAssertEqual(p.audit?.count, entries.count)
        }
    }

    func testOldProjectFilesStillDecode() throws {
        // A wall and AP as written by v0.1 (no enterprise fields).
        let json = """
        {"id":"w1","start":[0,0],"end":[1,0],"heightM":2.5,"baseM":0,"thicknessM":0.1,"thicknessSource":"material_default",
         "thicknessConfidence":0.1,"materialId":"drywall","materialSource":"none","materialConfidence":0,"materialGuesses":[],
         "detectionConfidence":"high","sourceIds":[]}
        """
        let w = try JSONDecoder().decode(Wall.self, from: Data(json.utf8))
        XCTAssertNil(w.notes)
        XCTAssertNil(w.photoFiles)
    }

    // MARK: Formats

    func testCRC32KnownValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
    }

    func testZipRoundTripNamesAndAlignment() {
        var z = ZipWriter(alignment: 64)
        z.add("a.usda", "#usda 1.0\n")
        z.add("textures/b.txt", "hello")
        let data = z.finish()
        XCTAssertEqual(ZipReader.entryNames(data), ["a.usda", "textures/b.txt"])
        // Data of the first entry starts on a 64-byte boundary.
        let bytes = [UInt8](data)
        let nameLen = Int(bytes[26]) | Int(bytes[27]) << 8, extraLen = Int(bytes[28]) | Int(bytes[29]) << 8
        XCTAssertEqual((30 + nameLen + extraLen) % 64, 0)
    }

    func testCSVEscaping() {
        XCTAssertEqual(CSVExporter.escape("plain"), "plain")
        XCTAssertEqual(CSVExporter.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(CSVExporter.escape("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CSVExporter.escape("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("-3.5"), "-3.5")
    }

    func testXLSXColumnsAndParts() {
        XCTAssertEqual(XLSXExporter.column(0), "A")
        XCTAssertEqual(XLSXExporter.column(25), "Z")
        XCTAssertEqual(XLSXExporter.column(26), "AA")
        XCTAssertEqual(XLSXExporter.column(701), "ZZ")
        let p = DemoSite.project()
        let data = XLSXExporter.workbook(ScheduleBuilder.all(project: p), title: p.name)
        let names = ZipReader.entryNames(data)
        XCTAssertTrue(names.contains("[Content_Types].xml"))
        XCTAssertTrue(names.contains("xl/workbook.xml"))
        XCTAssertEqual(names.filter { $0.hasPrefix("xl/worksheets/") }.count, ScheduleBuilder.all(project: p).count)
    }

    func testSchedulesHaveOneRowPerObject() {
        let p = DemoSite.project()
        let s = Dictionary(uniqueKeysWithValues: ScheduleBuilder.all(project: p).map { ($0.id, $0) })
        XCTAssertEqual(s["walls"]?.rows.count, p.floors.reduce(0) { $0 + $1.walls.count })
        XCTAssertEqual(s["access_points"]?.rows.count, p.floors.reduce(0) { $0 + $1.accessPoints.count })
        XCTAssertEqual(s["rooms"]?.rows.count, p.floors.reduce(0) { $0 + $1.rooms.count })
        for sch in s.values {
            for r in sch.rows { XCTAssertEqual(r.count, sch.columns.count, "\(sch.id) row width") }
        }
    }

    func testIFCIsWellFormed() {
        let p = DemoSite.project()
        let ifc = IFCExporter.ifc(project: p)
        XCTAssertTrue(ifc.hasPrefix("ISO-10303-21;"))
        XCTAssertTrue(ifc.hasSuffix("END-ISO-10303-21;\n"))
        XCTAssertEqual(IFCRefCheck.unresolved(ifc), [])
        let walls = ifc.components(separatedBy: "=IFCWALL(").count - 1
        XCTAssertEqual(walls, p.floors.reduce(0) { $0 + $1.walls.count })
        XCTAssertEqual(ifc.components(separatedBy: "=IFCBUILDINGSTOREY(").count - 1, p.floors.count)
        // GlobalIds: 22 chars, unique.
        let ids = ifc.split(separator: "\n").compactMap { line -> String? in
            guard let r = line.range(of: "('"), line.contains("=IFC") else { return nil }
            let rest = line[r.upperBound...]
            guard let end = rest.firstIndex(of: "'") else { return nil }
            let id = String(rest[..<end])
            let alphabet = Set("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$")
            guard id.count == 22, id.allSatisfy({ alphabet.contains($0) }), "0123".contains(id.first!) else { return nil }
            return id
        }
        XCTAssertGreaterThan(ids.count, 50)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(IFCWriter.str("it's"), "'it''s'")
        XCTAssertEqual(IFCWriter.str("m²"), "'m\\X2\\00B2\\X0\\'")
        XCTAssertEqual(IFCWriter.real(2), "2.")
        XCTAssertEqual(IFCWriter.real(1.25), "1.25")
    }

    func testOBJFaceIndicesInRange() {
        let mesh = Mesh3D.build(project: DemoSite.project())
        XCTAssertGreaterThan(mesh.triangleCount, 100)
        let obj = OBJExporter.obj(mesh, mtlName: "x.mtl", title: "t")
        var v = 0
        for line in obj.split(separator: "\n") {
            if line.hasPrefix("v ") { v += 1 }
            if line.hasPrefix("f ") {
                for idx in line.split(separator: " ").dropFirst() {
                    let i = Int(idx)!
                    XCTAssert(i >= 1 && i <= v)
                }
            }
        }
        XCTAssertEqual(v, mesh.vertexCount)
        let mtl = OBJExporter.mtl(mesh)
        for g in mesh.groups { XCTAssertTrue(mtl.contains("newmtl \(OBJExporter.safe(OBJExporter.materialName(g)))")) }
    }

    func testEarClipCoversLShape() {
        let L = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 1), Vec2(1, 1), Vec2(1, 3), Vec2(0, 3)]
        let tris = Mesh3D.earClip(L)
        XCTAssertEqual(tris.count, L.count - 2)
        let area = tris.reduce(0.0) { $0 + abs(polygonArea([L[$1.0], L[$1.1], L[$1.2]])) }
        XCTAssertEqual(area, abs(polygonArea(L)), accuracy: 1e-9)
    }

    func testDXFStillTerminates() {
        let p = DemoSite.project()
        let dxf = DXFExporter.dxf(floor: p.floors[0], library: p.materials)
        XCTAssertTrue(dxf.hasSuffix("0\nEOF\n"))
        XCTAssertTrue(dxf.contains("OUTLINE"))
        XCTAssertTrue(dxf.contains("\nARC\n"))
        XCTAssertEqual(DXFWriter.ascii("m²"), "m\\U+00B2")
    }

    func testSVGIsWellFormed() {
        let p = DemoSite.project()
        let svg = SVGExporter.svg(PlanDrawing.build(floor: p.floors[0], library: p.materials))
        XCTAssertTrue(XMLWellFormed.check(Data(svg.utf8)))
    }

    // MARK: Write everything for the external validator

    func testWriteDemoExportsForValidator() throws {
        guard let dir = ProcessInfo.processInfo.environment["SITESCAN_EXPORT_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set SITESCAN_EXPORT_DIR to write the demo exports.")
        }
        let root = URL(fileURLWithPath: dir, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("schedules"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("3d"), withIntermediateDirectories: true)
        var p = DemoSite.project()
        p.floors[0].dimensions = [DimensionLine(id: "dim1", label: "Corridor", a: Vec2(0, 6), b: Vec2(20, 6),
                                                heightA: 1, heightB: 1, source: "plan", createdAt: nil)]
        AuditLog.append([AuditEntry(id: "e1", at: Date(), user: "test", floorId: nil, objectType: "site",
                                    objectId: p.id, action: "created", detail: p.name)], to: &p)

        var mappings: [String: ImageMapping] = [:]
        for f in p.floors {
            let names = FloorExportFiles(floor: f)
            let drawing = PlanDrawing.build(floor: f, library: p.materials)
            mappings[f.id] = drawing.mapping
            try SVGExporter.svg(drawing).write(to: root.appendingPathComponent(names.svg), atomically: true, encoding: .utf8)
            try DXFExporter.dxf(floor: f, library: p.materials).write(to: root.appendingPathComponent(names.dxf), atomically: true, encoding: .utf8)
        }
        try SiteModelExporter.jsonData(SiteModelExporter.document(project: p, mappings: mappings))
            .write(to: root.appendingPathComponent("sitemodel.json"))
        let schedules = ScheduleBuilder.all(project: p)
        for s in schedules {
            try CSVExporter.csv(s).write(to: root.appendingPathComponent("schedules/\(s.id).csv"), atomically: true, encoding: .utf8)
        }
        try XLSXExporter.workbook(schedules, title: p.name).write(to: root.appendingPathComponent("schedules/demo_schedules.xlsx"))
        let mesh = Mesh3D.build(project: p)
        try OBJExporter.obj(mesh, mtlName: "demo.mtl", title: p.name).write(to: root.appendingPathComponent("3d/demo.obj"), atomically: true, encoding: .utf8)
        try OBJExporter.mtl(mesh).write(to: root.appendingPathComponent("3d/demo.mtl"), atomically: true, encoding: .utf8)
        try IFCExporter.ifc(project: p).write(to: root.appendingPathComponent("3d/demo.ifc"), atomically: true, encoding: .utf8)
        try ZipWriter.zip(folder: root).write(to: root.deletingLastPathComponent().appendingPathComponent("sitescan-demo-export.zip"))
    }
}
