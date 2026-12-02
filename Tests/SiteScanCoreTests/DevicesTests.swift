import XCTest
@testable import SiteScanCore

/// IT and IoT device detection, what a scan keeps, and 2D/3D view choices.
final class DevicesTests: XCTestCase {

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    private func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> Wall {
        Wall(id: id, start: a, end: b, heightM: 2.7, thicknessM: 0.1, thicknessSource: .materialDefault, thicknessConfidence: 0.1,
             materialId: MaterialLibrary.unknownId, materialSource: .none, materialConfidence: 0, detectionConfidence: "high")
    }

    // MARK: Label text

    func testKeywordsFindVendorAndCategory() {
        XCTAssertEqual(DeviceKeywords.match("Aruba AP-515 MAC 20:4C:03:11:22:33")?.category, .accessPoint)
        XCTAssertEqual(DeviceKeywords.match("Aruba AP-515")?.vendor, "Aruba")
        XCTAssertEqual(DeviceKeywords.match("Cisco Meraki MR46")?.category, .accessPoint)
        XCTAssertEqual(DeviceKeywords.match("Cisco Catalyst C9300-48P")?.category, .networkSwitch)
        XCTAssertEqual(DeviceKeywords.match("FortiGate 60F")?.category, .firewall)
        XCTAssertEqual(DeviceKeywords.match("HP LaserJet Pro M404")?.category, .printer)
        XCTAssertEqual(DeviceKeywords.match("APC Smart-UPS 1500")?.category, .ups)
        XCTAssertEqual(DeviceKeywords.match("HIKVISION DS-2CD2143")?.category, .camera)
        XCTAssertEqual(DeviceKeywords.match("HID iCLASS SE")?.category, .accessReader)
        XCTAssertNil(DeviceKeywords.match("Meeting room 3"))
        // Whole words only: "mist" inside "chemistry" is not Juniper Mist.
        XCTAssertNil(DeviceKeywords.match("chemistry lab"))
    }

    func testModelNumber() {
        XCTAssertEqual(DeviceKeywords.modelNumber(in: "Aruba AP-515"), "AP-515")
        XCTAssertEqual(DeviceKeywords.modelNumber(in: "Cisco Meraki MR46"), "MR46")
        XCTAssertNil(DeviceKeywords.modelNumber(in: "Aruba access point"))
    }

    func testModelLabels() {
        XCTAssertEqual(DeviceCategory.fromModelLabel("access_point"), .accessPoint)
        XCTAssertEqual(DeviceCategory.fromModelLabel("Dome Camera"), .camera)
        XCTAssertEqual(DeviceCategory.fromModelLabel("tv"), .television)
        XCTAssertEqual(DeviceCategory.fromModelLabel("RJ45"), .networkJack)
        XCTAssertNil(DeviceCategory.fromModelLabel("banana"))
    }

    // MARK: Fusion

    func testFusionMergesNearbySightingsAndCapsShapeOnly() {
        var f = DeviceFusion()
        let p = Vec3(3, 2.6, -2)
        for i in 0..<10 {
            f.add(DeviceObservation(category: .ceilingDevice, confidence: 0.35, source: .lidarShape,
                                    world: Vec3(p.x + Double(i % 2) * 0.05, p.y, p.z), at: Double(i)))
        }
        XCTAssertEqual(f.tracks.count, 1)
        XCTAssertLessThanOrEqual(f.tracks[0].confidence, 0.55, "shape alone can't reach high confidence")

        // A label read 0.8 m away names it and fills in vendor, model and MAC.
        f.add(DeviceObservation(category: .accessPoint, confidence: 0.8, source: .labelText, world: Vec3(3.4, 2.2, -2.4),
                                text: "Aruba AP-515 MAC 20:4c:03:aa:bb:cc", at: 11))
        XCTAssertEqual(f.tracks.count, 1)
        let t = f.tracks[0]
        XCTAssertEqual(t.category, .accessPoint)
        XCTAssertEqual(t.vendor, "Aruba")
        XCTAssertEqual(t.model, "AP-515")
        XCTAssertEqual(t.mac, "20:4c:03:aa:bb:cc")
        XCTAssertGreaterThan(t.confidence, 0.6)
        // Text doesn't drag the position towards where the label was read.
        XCTAssertEqual(t.world.y, 2.6, accuracy: 0.01)
    }

    func testFusionKeepsDifferentDevicesApart() {
        var f = DeviceFusion()
        f.add(DeviceObservation(category: .accessPoint, confidence: 0.6, source: .model, world: Vec3(0, 2.6, 0)))
        f.add(DeviceObservation(category: .camera, confidence: 0.6, source: .model, world: Vec3(0.3, 2.6, 0)))
        f.add(DeviceObservation(category: .accessPoint, confidence: 0.6, source: .model, world: Vec3(5, 2.6, 0)))
        XCTAssertEqual(f.tracks.count, 3)
        // Text without a category or a device near it starts nothing.
        XCTAssertNil(f.add(DeviceObservation(category: nil, confidence: 0.5, source: .barcode, world: Vec3(20, 1, 0), text: "SN ABC12345")))
        XCTAssertEqual(f.tracks.count, 3)
    }

    func testOneModelFlickerIsNotReported() {
        var f = DeviceFusion()
        f.add(DeviceObservation(category: .camera, confidence: 0.6, source: .model, world: Vec3(0, 2.5, 0)))
        XCTAssertTrue(f.devices(floorY: 0, minConfidence: 0.3).isEmpty)
        f.add(DeviceObservation(category: .camera, confidence: 0.6, source: .model, world: Vec3(0.05, 2.5, 0)))
        let d = f.devices(floorY: 0, minConfidence: 0.3)
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d[0].heightM, 2.5, accuracy: 0.01)
        XCTAssertEqual(d[0].position.y, 0, accuracy: 0.05)
    }

    func testFusionIsBounded() {
        var f = DeviceFusion()
        f.maxTracks = 5
        for i in 0..<20 {
            f.add(DeviceObservation(category: .printer, confidence: 0.3 + Double(i) * 0.02, source: .labelText, world: Vec3(Double(i) * 3, 1, 0)))
        }
        XCTAssertEqual(f.tracks.count, 5)
    }

    // MARK: LiDAR and RoomPlan

    func testCeilingDevicesFromMesh() {
        var samples: [MeshSample] = []
        // Ceiling at 2.7 m over a 6 x 6 m room.
        var x = 0.0
        while x < 6 { var z = 0.0; while z < 6 { samples.append(MeshSample(p: Vec3(x, 2.7, -z), cls: .ceiling)); z += 0.1 }; x += 0.1 }
        // A 24 cm AP hanging 4 cm below it at (3, 3), and a 10 cm detector at (1.5, 4.5).
        for dx in stride(from: -0.12, through: 0.12, by: 0.03) {
            for dy in stride(from: -0.12, through: 0.12, by: 0.03) { samples.append(MeshSample(p: Vec3(3 + dx, 2.66, -(3 + dy)), cls: .unclassified)) }
        }
        for dx in stride(from: -0.03, through: 0.03, by: 0.015) {
            for dy in stride(from: -0.03, through: 0.03, by: 0.015) { samples.append(MeshSample(p: Vec3(1.5 + dx, 2.65, -(4.5 + dy)), cls: .unclassified)) }
        }
        // A lamp hanging 0.8 m down is not a ceiling device.
        for dx in stride(from: -0.1, through: 0.1, by: 0.03) { samples.append(MeshSample(p: Vec3(4.5 + dx, 1.9, -1.5), cls: .unclassified)) }
        let walls = [wall("w1", Vec2(0, 0), Vec2(6, 0)), wall("w2", Vec2(6, 0), Vec2(6, 6))]
        let found = CeilingDevices.find(samples: samples, floorY: 0, walls: walls, ceilingAt: { _ in 2.7 })
        XCTAssertEqual(found.count, 2)
        let ap = found.min { $0.center.distance(to: Vec2(3, 3)) < $1.center.distance(to: Vec2(3, 3)) }!
        XCTAssertEqual(ap.center.x, 3, accuracy: 0.05)
        XCTAssertEqual(ap.center.y, 3, accuracy: 0.05)
        XCTAssertEqual(ap.category, .accessPoint)
        let det = found.first { $0.center.distance(to: Vec2(1.5, 4.5)) < 0.2 }
        XCTAssertEqual(det?.category, .ceilingDevice)
    }

    func testRackSizedStorageIsARackCandidate() {
        let rack = Obstacle(id: "o1", category: "storage", materialId: "metal", materialSource: .suggested,
                            polygon: rect(0, 0, 0.6, 1.0), heightM: 2.0, baseM: 0, detectionConfidence: "high")
        let shelf = Obstacle(id: "o2", category: "storage", materialId: "metal", materialSource: .suggested,
                             polygon: rect(2, 0, 4, 0.4), heightM: 2.0, baseM: 0, detectionConfidence: "high")
        let tv = Obstacle(id: "o3", category: "television", materialId: "metal", materialSource: .suggested,
                          polygon: rect(5, 0, 6.2, 0.1), heightM: 0.7, baseM: 1.0, detectionConfidence: "high")
        let obs = RoomPlanDevices.observations(from: [rack, shelf, tv], floorY: 0)
        XCTAssertEqual(obs.map { $0.0.category }, [.rack, .television])
        XCTAssertEqual(obs.map { $0.obstacleId }, ["o1", "o3"])
        XCTAssertLessThan(obs[0].0.confidence, obs[1].0.confidence, "a storage box is only a possible rack")
    }

    func testVisionGeometry() {
        // Portrait centre is the sensor centre.
        let c = VisionGeometry.sensorPoint(fromPortraitVision: (0.5, 0.5))
        XCTAssertEqual(c.x, 0.5, accuracy: 1e-9); XCTAssertEqual(c.y, 0.5, accuracy: 1e-9)
        // Top of the portrait image (Vision y = 1) is the sensor's left edge (x = 0).
        let top = VisionGeometry.sensorPoint(fromPortraitVision: (0.5, 1))
        XCTAssertEqual(top.x, 0, accuracy: 1e-9)
        // Portrait left edge is the sensor's bottom (y = 1).
        let left = VisionGeometry.sensorPoint(fromPortraitVision: (0, 0.5))
        XCTAssertEqual(left.y, 1, accuracy: 1e-9)
        // The principal point looks straight ahead.
        let ray = VisionGeometry.cameraRay(sensorPoint: (0.5, 0.5), fx: 1500, fy: 1500, cx: 960, cy: 720, width: 1920, height: 1440)
        XCTAssertEqual(ray.z, -1, accuracy: 1e-9)
    }

    // MARK: Into the plan

    func testConfirmedAPBecomesAnAPOrLinksToOne() {
        var p = SiteProject.new(name: "Site")
        var f = Floor(id: "f", name: "Ground", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        f.accessPoints = [AccessPoint(id: "ap1", name: "AP-L0-01", position: Vec2(10, 10), mountHeightM: 2.7, mounting: .ceiling, placement: .planTap)]
        var near = DetectedDevice(id: "d1", category: .accessPoint, confidence: 0.8, sources: [.labelText], status: .confirmed,
                                  position: Vec2(10.5, 10), heightM: 2.65)
        near.mac = "aa:bb:cc:dd:ee:ff"
        var far = DetectedDevice(id: "d2", category: .accessPoint, confidence: 0.7, sources: [.lidarShape, .labelText], status: .confirmed,
                                 position: Vec2(3, 3), heightM: 2.66)
        far.vendor = "Aruba"; far.model = "AP-515"
        let pending = DetectedDevice(id: "d3", category: .accessPoint, confidence: 0.4, sources: [.lidarShape], position: Vec2(6, 6), heightM: 2.6)
        f.devices = [near, far, pending]
        p.floors = [f]
        let r = DevicePromotion.apply(to: &f, project: p, settings: AppSettings())
        XCTAssertEqual(r.linkedAPs, 1)
        XCTAssertEqual(r.addedAPs, 1)
        XCTAssertEqual(f.accessPoints.count, 2)
        XCTAssertEqual(f.accessPoints[0].mac, "aa:bb:cc:dd:ee:ff")
        let added = f.accessPoints[1]
        XCTAssertEqual(added.placement, .detected)
        XCTAssertTrue(added.placement.isLiDAR)
        XCTAssertEqual(added.mounting, .ceiling)
        XCTAssertEqual(added.vendor, "Aruba")
        XCTAssertEqual(added.name, "AP-L0-02")
        XCTAssertEqual(f.devices?[1].linkedAPId, added.id)
        XCTAssertNil(f.devices?[2].linkedAPId, "only confirmed APs become APs")
        // Running again adds nothing.
        XCTAssertEqual(DevicePromotion.apply(to: &f, project: p, settings: AppSettings()), DevicePromotion.Result())
    }

    func testDetectedPlacementDecodes() throws {
        let p = try JSONDecoder().decode([APPlacement].self, from: Data("[\"auto_detected\",\"ar_tap\"]".utf8))
        XCTAssertEqual(p, [.detected, .arTap])
    }

    func testRescanKeepsDecisions() {
        var oldRejected = DetectedDevice(id: "dev3", category: .ceilingDevice, confidence: 0.3, sources: [.lidarShape], status: .rejected,
                                         position: Vec2(5, 5), heightM: 2.6)
        oldRejected.notes = "Light fitting"
        let oldConfirmed = DetectedDevice(id: "dev1", category: .printer, confidence: 0.8, sources: [.labelText], status: .confirmed,
                                          position: Vec2(1, 1), heightM: 1)
        let new = [DetectedDevice(id: "dev_t1", category: .ceilingDevice, confidence: 0.35, sources: [.lidarShape], position: Vec2(5.2, 5), heightM: 2.6)]
        var out = DevicePromotion.carryOver(old: [oldRejected, oldConfirmed], new: new)
        DevicePromotion.renumber(&out, existing: out.map { $0.id })
        XCTAssertEqual(out.count, 2, "the confirmed printer is kept though this scan didn't see it")
        XCTAssertEqual(out[0].status, .rejected, "a rejected spot isn't suggested again")
        XCTAssertEqual(out[0].id, "dev3")
        XCTAssertEqual(out[0].notes, "Light fitting")
    }

    // MARK: What a scan keeps

    private func scannedFloor() -> Floor {
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 2.7)
        var w = wall("w1", Vec2(0, 0), Vec2(5, 0))
        w.photoFiles = ["ev_s_1.jpg", "old_wall.jpg"]
        f.walls = [w]
        f.obstacles = [
            Obstacle(id: "o1", category: "sofa", materialId: "x", materialSource: .suggested, polygon: rect(1, 1, 2, 2), heightM: 0.8, baseM: 0, detectionConfidence: "high"),
            Obstacle(id: "o2", category: "server_rack", materialId: "x", materialSource: .suggested, polygon: rect(3, 1, 3.6, 2), heightM: 2, baseM: 0, detectionConfidence: "high"),
        ]
        f.scanFiles = ["scan_s_room1.json", "scan_s_room1.usdz", "scan_s_mesh.obj", "scan_old_room1.json"]
        f.evidence = [
            EvidenceItem(id: "e1", kind: .photo, file: "ev_s_1.jpg", objectType: "wall", objectId: "w1", at: Date(), detail: ""),
            EvidenceItem(id: "e2", kind: .mesh, file: "scan_s_mesh.obj", objectType: "floor", objectId: "f", at: Date(), detail: ""),
            EvidenceItem(id: "e3", kind: .measurement, file: nil, objectType: "obstacle", objectId: "o1", at: Date(), detail: ""),
            EvidenceItem(id: "e4", kind: .photo, file: "ev_s_dev.jpg", objectType: "device", objectId: "d1", at: Date(), detail: ""),
        ]
        var d1 = DetectedDevice(id: "d1", category: .printer, confidence: 0.8, sources: [.labelText], status: .confirmed, position: Vec2(1, 1), heightM: 1)
        d1.photoFile = "ev_s_dev.jpg"
        let d2 = DetectedDevice(id: "d2", category: .ceilingDevice, confidence: 0.3, sources: [.lidarShape], position: Vec2(2, 2), heightM: 2.6)
        let d3 = DetectedDevice(id: "d3", category: .camera, confidence: 0.6, sources: [.labelText], status: .rejected, position: Vec2(4, 2), heightM: 2.5)
        f.devices = [d1, d2, d3]
        f.coverage = CoverageGrid()
        return f
    }

    func testKeepingEverythingChangesNothing() {
        var f = scannedFloor()
        let before = f
        let deletable: Set<String> = ["scan_s_room1.json", "scan_s_room1.usdz", "scan_s_mesh.obj", "ev_s_1.jpg", "ev_s_dev.jpg"]
        let r = RetentionPlanner.apply(ScanRetention(), to: &f, deletable: deletable)
        XCTAssertEqual(f, before)
        XCTAssertTrue(r.filesToDelete.isEmpty)
        XCTAssertEqual(r.summary, "Everything kept.")
    }

    func testLeanRetentionDropsOnlyThisScansFiles() {
        var f = scannedFloor()
        // A wall photo record whose file was never saved goes with the scan photos.
        f.evidence?.append(EvidenceItem(id: "e9", kind: .photo, file: nil, objectType: "wall", objectId: "w1", at: Date(), detail: ""))
        var keep = ScanRetention()
        keep.keep = [.devicePhotos]
        keep.keepObjectGroups.remove(.furniture)
        keep.keepUnconfirmedDevices = false
        keep.keepRejectedDevices = false
        let deletable: Set<String> = ["scan_s_room1.json", "scan_s_room1.usdz", "scan_s_mesh.obj", "ev_s_1.jpg", "ev_s_dev.jpg"]
        let r = RetentionPlanner.apply(keep, to: &f, deletable: deletable)
        XCTAssertEqual(Set(r.filesToDelete), ["scan_s_room1.json", "scan_s_room1.usdz", "scan_s_mesh.obj", "ev_s_1.jpg"])
        XCTAssertEqual(f.scanFiles, ["scan_old_room1.json"], "an older scan's file is never touched")
        XCTAssertEqual(f.walls[0].photoFiles ?? [], ["old_wall.jpg"])
        XCTAssertEqual(f.obstacles.map { $0.id }, ["o2"], "furniture dropped, the rack stays")
        XCTAssertEqual(f.devices?.map { $0.id }, ["d1"])
        XCTAssertEqual(f.devices?.first?.photoFile, "ev_s_dev.jpg")
        XCTAssertEqual(f.evidence?.map { $0.id }, ["e4"])
        XCTAssertNil(f.coverage)
        XCTAssertEqual(r.objectsRemoved, 1)
        XCTAssertEqual(r.devicesRemoved, 2)
    }

    func testRetentionKeepsDevicesThatBecameAPs() {
        var f = scannedFloor()
        f.devices?[1].linkedAPId = "ap9"
        var keep = ScanRetention()
        keep.keepDeviceFamilies = []
        _ = RetentionPlanner.apply(keep, to: &f, deletable: [])
        XCTAssertEqual(f.devices?.map { $0.id }, ["d2"])
    }

    func testOldSettingsDecodeWithNewDefaults() throws {
        let data = Data("{\"surveyorName\":\"Sam\",\"units\":\"imperial\"}".utf8)
        let s = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(s.surveyorName, "Sam")
        XCTAssertEqual(s.detectionMode, .live)
        XCTAssertTrue(s.reviewAfterScan)
        XCTAssertTrue(s.retention.keepsEverything)
        XCTAssertEqual(s.views.plan, ViewPrefs.defaultPlan)
        // And they round-trip.
        var t = s
        t.retention = .lean
        t.views.defaultMode = .model3D
        t.views.model.insert(.cutaway)
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.retention, .lean)
        XCTAssertEqual(back.views, t.views)
    }

    // MARK: Views

    func testLayersBelongToTheirViews() {
        XCTAssertFalse(ViewLayer.cutaway.in2D)
        XCTAssertTrue(ViewLayer.cutaway.in3D)
        XCTAssertFalse(ViewLayer.dimensions.in3D)
        XCTAssertTrue(ViewLayer.devices.in2D && ViewLayer.devices.in3D)
        XCTAssertTrue(ViewPrefs.defaultModel.allSatisfy { $0.in3D })
        XCTAssertTrue(ViewPrefs.defaultPlan.allSatisfy { $0.in2D })
    }

    func testModelOptionsFollowLayers() {
        let p = DemoSite.project()
        let ground = p.floors[0]
        var prefs = ViewPrefs()
        let full = Mesh3D.build(project: p, options: prefs.meshOptions(floorId: ground.id))
        XCTAssertTrue(full.groups.allSatisfy { $0.name.hasPrefix("L0_") }, "this floor only")
        XCTAssertTrue(full.groups.contains { $0.name.contains("_device_") })
        XCTAssertFalse(full.groups.contains { $0.name.contains("_device_dev3") }, "the AP it became is drawn, not the device")
        XCTAssertFalse(full.groups.contains { $0.name.contains("_device_dev14") }, "rejected devices are not drawn")

        prefs.model.insert(.cutaway)
        prefs.model.insert(.allFloors)
        prefs.model.remove(.devices)
        prefs.hiddenGroups = [.furniture]
        let cut = Mesh3D.build(project: p, options: prefs.meshOptions(floorId: ground.id))
        XCTAssertTrue(cut.groups.contains { $0.name.hasPrefix("L1_") })
        XCTAssertFalse(cut.groups.contains { $0.name.contains("_device_") })
        let wallTops = cut.groups.filter { $0.name.hasPrefix("L0_wall_") }.flatMap { $0.vertices.map { $0.y } }
        XCTAssertLessThanOrEqual(wallTops.max() ?? 0, 1.2 + 1e-9)
        let sofa = ground.obstacles.first { $0.category == "sofa" }!
        XCTAssertFalse(cut.groups.contains { $0.name == "L0_object_\(sofa.id)" })

        // Exports are unchanged: no devices, full walls.
        let export = Mesh3D.build(project: p)
        XCTAssertFalse(export.groups.contains { $0.name.contains("_device_") })
        XCTAssertGreaterThan(export.groups.filter { $0.name.hasPrefix("L0_wall_") }.flatMap { $0.vertices.map { $0.y } }.max() ?? 0, 2.6)
    }

    func testDevicesAreExported() throws {
        let p = DemoSite.project()
        let s = ScheduleBuilder.all(project: p).first { $0.id == "devices" }
        XCTAssertNotNil(s)
        XCTAssertEqual(s?.rows.count, p.floors.reduce(0) { $0 + $1.activeDevices.count })
        let doc = SiteModelExporter.document(project: p, mappings: [:])
        let devices = doc.floors[0].devices ?? []
        XCTAssertFalse(devices.contains { $0.status == "rejected" })
        XCTAssertEqual(devices.first { $0.id == "dev3" }?.accessPoint, "ap2")
    }

    func testReviewedDevicesArePartOfTheVersion() {
        var f = DemoSite.floor(level: 0, name: "G")
        let before = FloorVersioning.fingerprint(f)
        f.devices?.append(DetectedDevice(id: "x", category: .printer, confidence: 0.5, sources: [.labelText], position: Vec2(1, 1), heightM: 1))
        XCTAssertEqual(FloorVersioning.fingerprint(f), before, "a new suggestion isn't an edit")
        let last = f.devices!.count - 1
        f.devices?[last].status = .confirmed
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), before)
    }

    // MARK: Heat

    func testLiveDetectionPausesWhenHot() {
        XCTAssertTrue(PowerTier.full.budget.detectionAllowed)
        XCTAssertLessThan(PowerTier.full.budget.detectionS, PowerTier.reduced.budget.detectionS)
        XCTAssertFalse(PowerTier.minimal.budget.detectionAllowed)
        XCTAssertFalse(PowerTier.choose(mode: .auto, thermal: .serious, lowPowerMode: false).budget.detectionAllowed)
        XCTAssertFalse(PowerTier.choose(mode: .batterySaver, thermal: .fair, lowPowerMode: false).budget.detectionAllowed)
    }

    func testSimulatedScanCarriesDecisions() {
        let old = DemoSite.demoDevices(level: 0)
        let found = DemoSite.simulatedDetections(level: 0, previous: old)
        XCTAssertEqual(found.first { $0.id == "dev14" }?.status, .rejected)
        XCTAssertEqual(found.first { $0.id == "dev11" }?.status, .confirmed)
        XCTAssertFalse(found.contains { $0.id.hasPrefix("dev_t") })
        let fresh = DemoSite.simulatedDetections(level: 0, previous: nil)
        XCTAssertTrue(fresh.allSatisfy { $0.status == .suggested })
    }
}
