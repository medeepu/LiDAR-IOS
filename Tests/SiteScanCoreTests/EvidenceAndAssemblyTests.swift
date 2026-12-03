import XCTest
@testable import SiteScanCore

/// AP detection evidence, marker IDs, mounting estimates and composite wall assemblies.
final class EvidenceAndAssemblyTests: XCTestCase {

    // MARK: Sightings and spread

    func testSightingsSetPositionalUncertainty() {
        var tight = DeviceFusion(), loose = DeviceFusion()
        for i in 0..<8 {
            let e = Double(i % 2 == 0 ? 1 : -1)
            tight.add(DeviceObservation(category: .accessPoint, confidence: 0.7, source: .model, world: Vec3(2 + e * 0.02, 2.7, -3), at: Double(i)))
            loose.add(DeviceObservation(category: .accessPoint, confidence: 0.7, source: .model, world: Vec3(2 + e * 0.3, 2.7, -3), at: Double(i)))
        }
        let t = tight.devices(floorY: 0, minConfidence: 0.3)[0]
        let l = loose.devices(floorY: 0, minConfidence: 0.3)[0]
        XCTAssertEqual(t.sightings?.count, 8)
        XCTAssertLessThan(t.positionUncertaintyM!, l.positionUncertaintyM!)
        XCTAssertLessThan(t.positionUncertaintyM!, 0.2)
    }

    func testSightingsAreCapped() {
        var f = DeviceFusion()
        for i in 0..<40 {
            f.add(DeviceObservation(category: .accessPoint, confidence: 0.6, source: .model, world: Vec3(1, 2.6, 1), at: Double(i)))
        }
        let s = f.tracks[0].sightings
        XCTAssertEqual(s.count, DeviceFusion.Track.maxSightings)
        XCTAssertEqual(s.first?.at, 0, "the first sighting is kept")
        XCTAssertEqual(s.last?.at, 39)
    }

    // MARK: Marker IDs

    func testMarkerIDsAreReadableAndParse() {
        var n: UInt64 = 12345
        let id = MarkerID.make(existing: []) { n &+= 977; return n &* 6364136223846793005 }
        XCTAssertTrue(MarkerID.isValid(id), id)
        XCTAssertFalse(id.contains("I") || id.contains("O") || id.contains("L") || id.contains("U"))
        XCTAssertEqual(MarkerID.parse(MarkerID.qrPayload(id)), id)
        XCTAssertEqual(MarkerID.parse(id.lowercased()), id)
        XCTAssertNil(MarkerID.parse("SSAP:hello"))
        XCTAssertNotEqual(MarkerID.make(existing: [id]) { 0 }, id)
    }

    func testMarkerReadInScanNamesTheTrack() {
        var f = DeviceFusion()
        f.add(DeviceObservation(category: .accessPoint, confidence: 0.8, source: .model, world: Vec3(1, 2.6, 1)))
        f.add(DeviceObservation(category: nil, confidence: 0, source: .barcode, world: Vec3(1.2, 2.5, 1), text: "SSAP:AP-7K3M-Q9TD"))
        XCTAssertEqual(f.devices(floorY: 0, minConfidence: 0.3)[0].markerId, "AP-7K3M-Q9TD")
    }

    func testPromotionMatchesAnAPByMarkerWhereverItIs() {
        var p = DemoSite.project()
        var floor = p.floors[0]
        floor.accessPoints[0].markerId = "AP-7K3M-Q9TD"
        let far = floor.accessPoints[0].position + Vec2(5, 5)
        var d = DetectedDevice(id: "dev1", category: .accessPoint, name: nil, confidence: 0.9, sources: [.model, .barcode],
                               position: far, heightM: 2.7)
        d.status = .confirmed
        d.markerId = "AP-7K3M-Q9TD"
        d.positionUncertaintyM = 0.12
        floor.devices = [d]
        let before = floor.accessPoints.count
        let r = DevicePromotion.apply(to: &floor, project: p, settings: AppSettings())
        XCTAssertEqual(r.linkedAPs, 1)
        XCTAssertEqual(floor.accessPoints.count, before)
        XCTAssertEqual(floor.devices?[0].linkedAPId, floor.accessPoints[0].id)
        XCTAssertEqual(floor.accessPoints[0].evidence?.positionUncertaintyM, 0.12)
        p.floors[0] = floor
    }

    func testNewAPFromDetectionGetsAMarkerAndEvidence() {
        let p = DemoSite.project()
        var floor = p.floors[0]
        var d = DetectedDevice(id: "dev9", category: .accessPoint, name: nil, confidence: 0.9, sources: [.model],
                               position: Vec2(-50, -50), heightM: 2.7)
        d.status = .confirmed
        d.positionUncertaintyM = 0.2
        d.mountingGuess = .wall
        d.facingDeg = 90
        floor.devices = [d]
        DevicePromotion.apply(to: &floor, project: p, settings: AppSettings())
        let ap = floor.accessPoints.last!
        XCTAssertTrue(MarkerID.isValid(ap.markerId ?? ""))
        XCTAssertEqual(ap.mounting, .wall)
        XCTAssertEqual(ap.azimuthDeg, 90)
        XCTAssertEqual(Uncertainty.apPosition(ap).range?.high, 0.2)
    }

    // MARK: Mounting and facing

    func testMountingEstimate() {
        var f = Floor(id: "f", name: "", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        f.walls = [Wall(id: "w", start: Vec2(0, 0), end: Vec2(10, 0), heightM: 2.7, thicknessM: 0.1, thicknessSource: .twoSided,
                        thicknessConfidence: 0.9, materialId: "drywall", materialSource: .confirmed, materialConfidence: 1,
                        detectionConfidence: "high")]
        XCTAssertEqual(DeviceMountingEstimate.estimate(position: Vec2(5, 3), heightM: 2.6, floor: f).mounting, .ceiling)
        let wall = DeviceMountingEstimate.estimate(position: Vec2(5, 0.15), heightM: 2.0, floor: f)
        XCTAssertEqual(wall.mounting, .wall)
        XCTAssertEqual(wall.facingDeg, 0, "faces away from the wall, up the plan")
        let below = DeviceMountingEstimate.estimate(position: Vec2(5, -0.15), heightM: 2.0, floor: f)
        XCTAssertEqual(below.facingDeg, 180)
        XCTAssertEqual(DeviceMountingEstimate.estimate(position: Vec2(5, 3), heightM: 0.8, floor: f).mounting, .desk)
    }

    // MARK: Assemblies

    func testAssemblyLossIsTheSumOfItsLayers() {
        let a = WallAssembly.builtIns.first { $0.id == "asm_metal_stud_insulated" }!
        let sum = a.layers.reduce(0.0) { $0 + a.layerLoss($1).ghz5 }
        XCTAssertEqual(a.attenuation.ghz5, sum, accuracy: 0.11)
        XCTAssertEqual(a.totalThicknessM, 0.1, accuracy: 1e-9)
        // Studs and insulation add little; gypsum faces a little; well under a concrete wall.
        XCTAssertGreaterThan(a.attenuation.ghz5, 2)
        XCTAssertLessThan(a.attenuation.ghz5, 8)
        let shielded = WallAssembly.builtIns.first { $0.id == "asm_shielded" }!
        XCTAssertGreaterThan(shielded.attenuation.ghz5, 40)
        XCTAssertTrue(WallAssembly.builtIns.allSatisfy { $0.layers.allSatisfy { LayerKind.kind($0.kind) != nil } })
    }

    func testApplyingAnAssemblyConfirmsTheWallAndSetsItsLoss() {
        var p = DemoSite.project()
        var w = p.floors[0].walls[0]
        w.thicknessSource = .materialDefault
        w.materialSource = .suggested
        let a = WallAssembly.builtIns[0]
        WallAssemblies.apply(a, to: &w)
        XCTAssertEqual(w.materialSource, .confirmed)
        XCTAssertEqual(w.thicknessM, a.totalThicknessM, accuracy: 1e-9)
        XCTAssertEqual(p.materials.wallLoss(w), a.attenuation)
        XCTAssertEqual(Uncertainty.material(w, library: p.materials).basis, .confirmed)
        let r = Uncertainty.attenuation(w, library: p.materials).range(.ghz5)
        XCTAssertEqual(r.low, a.attenuation.ghz5 * 0.9, accuracy: 0.01)

        // A site assembly with the same id overrides the built-in.
        var own = a; own.name = "Ours"; own.layers = [WallLayer(kind: "concrete", thicknessM: 0.2)]
        p.materials.assemblies = [own]
        XCTAssertEqual(p.materials.assembly(a.id)?.name, "Ours")
        XCTAssertGreaterThan(p.materials.wallLoss(w).ghz5, 20)

        // A measured wall that disagrees with the assembly is flagged.
        w.thicknessSource = .twoSided; w.thicknessM = 0.25
        XCTAssertNotNil(WallAssemblies.mismatch(w, a))
    }

    func testExportCarriesAssemblyMarkerAndEvidence() throws {
        var p = DemoSite.project()
        WallAssemblies.apply(WallAssembly.builtIns[0], to: &p.floors[0].walls[0])
        p.floors[0].accessPoints[0].markerId = "AP-7K3M-Q9TD"
        var d = DetectedDevice(id: "dev1", category: .accessPoint, name: nil, confidence: 0.9, sources: [.model], position: Vec2(0, 0), heightM: 2.7)
        d.cropFile = "crop.jpg"; d.observations = 5
        p.floors[0].accessPoints[0].evidence = APEvidence(d)
        let doc = SiteModelExporter.document(project: p, mappings: [:])
        let json = try JSONSerialization.jsonObject(with: SiteModelExporter.jsonData(doc)) as! [String: Any]
        let f = (json["floors"] as! [[String: Any]]).first { $0["id"] as? String == p.floors[0].id }!
        let wall = (f["walls"] as! [[String: Any]])[0]
        let asm = wall["assembly"] as! [String: Any]
        XCTAssertEqual((asm["layers"] as! [Any]).count, WallAssembly.builtIns[0].layers.count)
        let ap = (f["access_points"] as! [[String: Any]])[0]
        XCTAssertEqual(ap["marker_id"] as? String, "AP-7K3M-Q9TD")
        XCTAssertEqual((ap["evidence"] as! [String: Any])["crop"] as? String, "crop.jpg")
        XCTAssertEqual(OpManagerExport.header.last, "Photo")
    }
}
