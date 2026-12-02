import XCTest
@testable import SiteScanCore

/// Pausing a scan, the materials-scanned list, and keeping devices on the blueprint.
final class PauseMaterialsPlanTests: XCTestCase {

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2, material: String, source: MaterialSource = .suggested,
                      thickness: Double = 0.1, height: Double = 2.5) -> Wall {
        Wall(id: id, start: a, end: b, heightM: height, thicknessM: thickness, thicknessSource: .materialDefault, thicknessConfidence: 0.1,
             materialId: material, materialSource: source, materialConfidence: 0.5, detectionConfidence: "high")
    }

    // MARK: Pause and continue later

    func testMeshSamplesRoundTrip() {
        let s = [MeshSample(p: Vec3(1.25, -0.5, 3), cls: .wall), MeshSample(p: Vec3(0, 2.6, -1), cls: .ceiling),
                 MeshSample(p: Vec3(-4, 0, 7.5), cls: .unclassified)]
        let data = MeshSampleCodec.encode(s)
        XCTAssertEqual(data.count, 3 * MeshSampleCodec.bytesPerSample)
        let back = MeshSampleCodec.decode(data)
        XCTAssertEqual(back.count, 3)
        for (a, b) in zip(s, back) {
            XCTAssertEqual(a.cls, b.cls)
            XCTAssertEqual(a.p.x, b.p.x, accuracy: 1e-5)
            XCTAssertEqual(a.p.y, b.p.y, accuracy: 1e-5)
            XCTAssertEqual(a.p.z, b.p.z, accuracy: 1e-5)
        }
        XCTAssertTrue(MeshSampleCodec.decode(Data([1, 2, 3])).isEmpty, "a cut-off file gives nothing, not a crash")
    }

    func testMeshMergeStaysBounded() {
        let a = (0..<700).map { MeshSample(p: Vec3(Double($0), 0, 0), cls: .wall) }
        let b = (0..<500).map { MeshSample(p: Vec3(Double($0), 1, 0), cls: .floor) }
        XCTAssertEqual(MeshSampleCodec.merge(a, b, max: 2000).count, 1200)
        let thin = MeshSampleCodec.merge(a, b, max: 600)
        XCTAssertEqual(thin.count, 600)
        XCTAssertTrue(thin.contains { $0.cls == .wall } && thin.contains { $0.cls == .floor }, "both parts survive thinning")
    }

    func testPauseRecordRoundTripAndAdvice() throws {
        let photo = EvidenceItem(id: "e1", kind: .photo, file: "ev_001.jpg", objectType: "wall", objectId: "w1", at: Date(), detail: "")
        var r = ScanPauseRecord(pausedAt: Date(timeIntervalSince1970: 1_800_000_000), setup: ScanSetup.defaults(for: .blueprintAssisted),
                                rooms: 3, hasWorldMap: true, mapStatus: "mapped", photos: [photo], meshSamples: 1200,
                                meshFiles: ["mesh_part1.obj"], parts: 1, scanSeconds: 420)
        let back = try JSONDecoder().decode(ScanPauseRecord.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        XCTAssertEqual(back.setup.mode, .blueprintAssisted)
        XCTAssertTrue(r.resumeAdvice.contains("lines the new rooms up"))
        r.mapStatus = "limited"
        XCTAssertTrue(r.resumeAdvice.contains("thin"))
        r.hasWorldMap = false
        XCTAssertTrue(r.resumeAdvice.contains("own coordinates"))
    }

    // MARK: Materials scanned

    func testScannedMaterialsSummary() {
        var g = Floor(id: "g", name: "Ground", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        g.walls = [wall("w1", Vec2(0, 0), Vec2(4, 0), material: "brick", source: .confirmed, thickness: 0.2),
                   wall("w2", Vec2(4, 0), Vec2(4, 3), material: "brick", thickness: 0.25),
                   wall("w3", Vec2(0, 3), Vec2(4, 3), material: MaterialLibrary.unknownId)]
        g.openings = [Opening(id: "d1", wallId: "w1", kind: .door, offsetM: 2, widthM: 0.9, heightM: 2.1, sillM: 0,
                              materialId: "door_wood", materialSource: .suggested, isOpen: true, detectionConfidence: "high", center: Vec2(2, 0)),
                      Opening(id: "o1", wallId: "w2", kind: .opening, offsetM: 1, widthM: 0.9, heightM: 2.1, sillM: 0,
                              materialId: "air", materialSource: .suggested, isOpen: true, detectionConfidence: "high", center: Vec2(4, 1))]
        var one = Floor(id: "f1", name: "First", level: 1, elevationM: 3.5, ceilingHeightM: 2.7)
        one.walls = [wall("w9", Vec2(0, 0), Vec2(2, 0), material: "brick", source: .confirmed)]

        let rows = ScannedMaterials.summary(floors: [g, one], library: .defaults)
        XCTAssertEqual(rows.first?.materialId, "brick", "most wall area first")
        XCTAssertEqual(rows.last?.materialId, MaterialLibrary.unknownId, "not identified goes last")
        XCTAssertFalse(rows.contains { $0.materialId == "air" })
        let brick = rows[0]
        XCTAssertEqual(brick.walls, 3)
        XCTAssertEqual(brick.confirmedWalls, 2)
        XCTAssertEqual(brick.lengthM, 9, accuracy: 1e-9)
        XCTAssertEqual(brick.areaM2, 9 * 2.5, accuracy: 1e-9)
        XCTAssertEqual(brick.thicknessMinM ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(brick.thicknessMaxM ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(brick.floors.map { $0.floorName }, ["Ground", "First"])
        XCTAssertEqual(rows.first { $0.materialId == "door_wood" }?.doors, 1)

        // Per building: only that building's floors.
        let firstOnly = ScannedMaterials.summary(floors: [one], library: .defaults)
        XCTAssertEqual(firstOnly.map { $0.materialId }, ["brick"])

        let confirmed = ScannedMaterials.summary(floors: [g, one], library: .defaults, scope: .confirmed)
        XCTAssertEqual(confirmed.map { $0.materialId }, ["brick"])
        XCTAssertEqual(confirmed[0].walls, 2)

        let table = ScannedMaterials.schedule(rows, title: "t")
        for r in table.rows { XCTAssertEqual(r.count, table.columns.count) }
    }

    // MARK: Devices on the blueprint

    private func floorWithDevices() -> Floor {
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        f.walls = [wall("w1", Vec2(0, 0), Vec2(6, 0), material: "brick")]
        f.devices = [
            DetectedDevice(id: "cam", category: .camera, confidence: 0.9, sources: [.labelText], status: .confirmed, position: Vec2(1, 1), heightM: 2.5),
            DetectedDevice(id: "smoke", category: .smokeDetector, confidence: 0.5, sources: [.lidarShape], position: Vec2(2, 1), heightM: 2.6),
            DetectedDevice(id: "gone", category: .printer, confidence: 0.6, sources: [.labelText], status: .rejected, position: Vec2(3, 1), heightM: 1),
        ]
        return f
    }

    func testDefaultsKeepConfirmedOnly() {
        let f = floorWithDevices()
        XCTAssertEqual(f.planDevices.map { $0.id }, ["cam"])
        XCTAssertTrue(f.devices![1].isShown(includeUnconfirmed: true), "suggestions still show dimmed in the app")
        XCTAssertFalse(f.devices![1].isShown(includeUnconfirmed: false))
        XCTAssertFalse(f.devices![2].isShown(includeUnconfirmed: true))
    }

    func testKeepAndLeaveOffOneAndInBulk() {
        var f = floorWithDevices()
        f.devices![0].onPlan = false
        f.devices![1].onPlan = true
        XCTAssertEqual(f.planDevices.map { $0.id }, ["smoke"], "a choice beats the default either way")
        XCTAssertFalse(f.devices![0].isShown(includeUnconfirmed: true), "left off means off in the app too")

        var list = f.devices!
        let changed = DevicePlanMarking.set(true, in: &list) { _ in true }
        XCTAssertEqual(changed, 1)
        XCTAssertNil(list[2].onPlan, "rejected devices are left alone")
        XCTAssertEqual(list.filter { $0.isOnPlan }.count, 2)
        DevicePlanMarking.set(false, in: &list) { $0.family == .security }
        XCTAssertFalse(list[0].isOnPlan)
    }

    func testConfirmFollowsFamilySetting() {
        var d = DetectedDevice(id: "x", category: .smokeDetector, confidence: 0.5, sources: [.lidarShape], position: Vec2(0, 0), heightM: 2.6)
        DevicePlanMarking.confirm(&d, planFamilies: [.network])
        XCTAssertEqual(d.status, .confirmed)
        XCTAssertEqual(d.onPlan, false, "\(d.family) isn't drawn when confirmed")
        var ap = DetectedDevice(id: "y", category: .accessPoint, confidence: 0.5, sources: [.labelText], position: Vec2(0, 0), heightM: 2.6)
        ap.onPlan = false
        DevicePlanMarking.confirm(&ap, planFamilies: Set(DeviceFamily.allCases))
        XCTAssertEqual(ap.onPlan, false, "an earlier choice stays")
        ap.linkedAPId = "ap1"
        ap.onPlan = true
        XCTAssertFalse(ap.isOnPlan, "a device that became an AP is drawn as the AP")
    }

    func testExportsCarryOnlyKeptDevices() {
        var f = floorWithDevices()
        f.devices![1].onPlan = true
        let drawing = PlanDrawing.build(floor: f, library: .defaults)
        let labels = drawing.primitives.compactMap { p -> String? in if case .text(_, let t, _, _, _, _) = p { return t } else { return nil } }
        XCTAssertTrue(labels.contains(f.devices![0].displayName))
        XCTAssertTrue(labels.contains(f.devices![1].displayName))
        XCTAssertFalse(labels.contains(f.devices![2].displayName))
        var none = PlanStyle()
        none.showDevices = false
        let bare = PlanDrawing.build(floor: f, library: .defaults, style: none)
        XCTAssertLessThan(bare.primitives.count, drawing.primitives.count)

        let dxf = DXFExporter.dxf(floor: f, library: .defaults)
        XCTAssertTrue(dxf.contains("\nDEVICE\n"))
        XCTAssertEqual(dxf.components(separatedBy: "\nDEVICE_LABEL\n").count - 1, 2 + 1, "two labels plus the layer table entry")

        let sch = ScheduleBuilder.devices([f])
        let col = sch.columns.firstIndex(of: "on_plan")!
        XCTAssertEqual(sch.rows.map { $0[col] }, [.text("yes"), .text("yes")])
        for r in sch.rows { XCTAssertEqual(r.count, sch.columns.count) }
    }

    func testPlanChoiceIsAnEdit() {
        var f = floorWithDevices()
        let before = FloorVersioning.fingerprint(f)
        f.devices![1].onPlan = false
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), before, "leaving a suggestion off the plan is a decision worth versioning")
    }

    func testSettingsDecodeWithoutPlanFamilies() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(s.devicePlanFamilies, Set(DeviceFamily.allCases))
        var t = AppSettings()
        t.devicePlanFamilies = [.network, .security]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.devicePlanFamilies, [.network, .security])
    }

    // MARK: Network icons

    func testEveryDeviceTypeHasANetworkIconInsideItsBadge() {
        var glyphs = Set<[DeviceIcon.Shape]>()
        for c in DeviceCategory.allCases {
            let icon = DeviceIcon.icon(for: c)
            XCTAssertFalse(icon.shapes.isEmpty, "\(c) has a glyph")
            XCTAssertGreaterThan(icon.badge.count, 8)
            XCTAssertEqual(icon.squareBadge, c.family == .network || c.family == .power, "\(c) badge shape")
            for s in icon.shapes {
                let pts: [Vec2]
                switch s {
                case .path(let p, _, _): pts = p
                case .circle(let c, let r, _): pts = [c + Vec2(r, r), c - Vec2(r, r)]
                }
                for p in pts {
                    XCTAssertTrue((0.5...23.5).contains(p.x) && (0.5...23.5).contains(p.y), "\(c) stays inside the badge: \(p)")
                }
            }
            glyphs.insert(icon.shapes)
        }
        XCTAssertEqual(glyphs.count, DeviceCategory.allCases.count, "each type has its own icon")
    }

    func testIconsInPlanLegendAndDXF() {
        var f = floorWithDevices()
        f.devices![1].onPlan = true
        let drawing = PlanDrawing.build(floor: f, library: .defaults)
        let labels = drawing.primitives.compactMap { p -> String? in if case .text(_, let t, _, _, _, _) = p { return t } else { return nil } }
        XCTAssertTrue(labels.contains(DeviceCategory.camera.title), "legend lists the device types drawn")
        XCTAssertTrue(labels.contains(DeviceCategory.smokeDetector.title))
        XCTAssertFalse(labels.contains(DeviceCategory.printer.title), "a rejected printer isn't in the legend")
        let badges = drawing.primitives.filter { p in
            if case .polygon(_, let fill, _, _, _) = p { return fill == DeviceFamily.security.colorHex } else { return false }
        }
        XCTAssertEqual(badges.count, 2, "camera on the plan and in the legend")
        let dxf = DXFExporter.dxf(floor: f, library: .defaults)
        XCTAssertGreaterThan(dxf.components(separatedBy: "\n8\nDEVICE\n").count - 1, 10, "icon outlines on the DEVICE layer")
    }

    func testIconMapsToPlanWithYUp() {
        let top = DeviceIcon.toPlan(Vec2(12, 0), center: Vec2(5, 5), size: 0.24)
        XCTAssertEqual(top.x, 5, accuracy: 1e-9)
        XCTAssertEqual(top.y, 5.12, accuracy: 1e-9, "grid top is plan north")
    }
}
