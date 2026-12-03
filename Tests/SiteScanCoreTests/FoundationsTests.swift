import XCTest
@testable import SiteScanCore

/// Phase 1: Site > Building > Floor, floor versions, backups, AP naming and labels, search and issues.
final class FoundationsTests: XCTestCase {

    // MARK: Hierarchy

    func testOldProjectMigratesToOneBuildingNamedFromTheFreeTextField() {
        var p = DemoSite.project()
        p.buildings = nil
        for i in p.floors.indices { p.floors[i].buildingId = nil }
        XCTAssertTrue(SiteHierarchy.migrate(&p))
        XCTAssertEqual(p.buildings?.count, 1)
        XCTAssertEqual(p.buildings?.first?.name, "Sample Tower")
        XCTAssertTrue(p.floors.allSatisfy { $0.buildingId == p.buildings?.first?.id })
        XCTAssertEqual(p.schema, SiteHierarchy.currentSchema)
        XCTAssertFalse(SiteHierarchy.migrate(&p), "a second migration changes nothing")
    }

    func testMigrationDecodesAV01ProjectFile() throws {
        // A project.json from before buildings and versions existed.
        var old = DemoSite.project()
        old.buildings = nil
        old.schema = nil
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        var json = try JSONSerialization.jsonObject(with: enc.encode(old)) as! [String: Any]
        json.removeValue(forKey: "buildings")
        json.removeValue(forKey: "schema")
        let data = try JSONSerialization.data(withJSONObject: json)
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var p = try dec.decode(SiteProject.self, from: data)
        XCTAssertNil(p.buildings)
        SiteHierarchy.migrate(&p)
        XCTAssertEqual(SiteHierarchy.floors(p, building: p.buildings![0].id).count, p.floors.count)
    }

    func testFloorsWithAnUnknownBuildingMoveToTheFirstBuilding() {
        var p = DemoSite.project()
        SiteHierarchy.migrate(&p)
        let b2 = Building.new(name: "Block B")
        p.buildings?.append(b2)
        p.floors[0].buildingId = b2.id
        p.floors[1].buildingId = "gone"
        SiteHierarchy.migrate(&p)
        XCTAssertEqual(p.floors[0].buildingId, b2.id)
        XCTAssertEqual(p.floors[1].buildingId, p.buildings?.first?.id)
        XCTAssertEqual(SiteHierarchy.floorLabel(p.floors[0], in: p), "Block B · \(p.floors[0].name)")
    }

    func testRemoveBuildingTakesItsFloorsButNeverTheLastBuilding() {
        var p = DemoSite.project()
        SiteHierarchy.migrate(&p)
        let first = p.buildings![0].id
        XCTAssertFalse(SiteHierarchy.removeBuilding(first, from: &p))
        var b2 = Building.new(name: "Annex"); b2.isOutdoor = true
        p.buildings?.append(b2)
        var f = Floor(id: "annex0", name: "Ground", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.buildingId = b2.id
        p.floors.append(f)
        let before = p.floors.count
        XCTAssertTrue(SiteHierarchy.removeBuilding(b2.id, from: &p))
        XCTAssertEqual(p.floors.count, before - 1)
    }

    func testDuplicateFloorKeepsPlanDropsAPsPhotosAndHistory() {
        var f = DemoSite.project().floors[0]
        f.versions = [FloorVersioning.makeVersion(of: f, previous: nil, kind: .scan, author: "A")]
        f.walls[0].photoFiles = ["w.jpg"]
        let c = SiteHierarchy.duplicateFloor(f, level: 5, elevationM: 17.5, name: "Level 5")
        XCTAssertNotEqual(c.id, f.id)
        XCTAssertEqual(c.walls.count, f.walls.count)
        XCTAssertTrue(c.accessPoints.isEmpty)
        XCTAssertNil(c.versions)
        XCTAssertNil(c.walls[0].photoFiles)
        XCTAssertEqual(c.level, 5)
    }

    // MARK: Versions

    func testFingerprintIgnoresIdentityAndEvidenceButSeesPlanEdits() {
        let f = DemoSite.project().floors[0]
        var renamed = f
        renamed.name = "Renamed"
        renamed.evidence = []
        XCTAssertEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(renamed))
        var edited = f
        edited.walls[0].thicknessM += 0.05
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(edited))
        var noted = f
        noted.notes = "Riser cupboard locked"
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), FloorVersioning.fingerprint(noted), "floor notes are an edit")
        XCTAssertTrue(FloorVersioning.changes(from: f, to: noted).contains("Floor notes edited"))
    }

    func testDraftStateFollowsTheLatestVersion() {
        var f = DemoSite.project().floors[0]
        XCTAssertTrue(FloorVersioning.hasDraft(f), "a scanned floor with no version is a draft")
        f.versions = [FloorVersioning.makeVersion(of: f, previous: nil, kind: .scan, author: "A")]
        XCTAssertFalse(FloorVersioning.hasDraft(f))
        f.accessPoints[0].position = Vec2(1, 1)
        XCTAssertTrue(FloorVersioning.hasDraft(f))
        XCTAssertEqual(FloorVersioning.nextNumber(f), 2)
    }

    func testChangeListNamesWhatHappened() {
        let old = DemoSite.project().floors[0]
        var new = old
        let unconfirmed = new.walls.indices.filter { new.walls[$0].materialSource != .confirmed }
        XCTAssertFalse(unconfirmed.isEmpty)
        new.walls[unconfirmed[0]].materialSource = .confirmed
        new.walls.remove(at: unconfirmed[0] == new.walls.count - 1 ? 0 : new.walls.count - 1)
        new.accessPoints[0].position = Vec2(new.accessPoints[0].position.x + 2, new.accessPoints[0].position.y)
        new.accessPoints[1].mac = "aa:bb:cc:dd:ee:ff"
        let c = FloorVersioning.changes(from: old, to: new)
        XCTAssertTrue(c.contains("1 wall removed"), "\(c)")
        XCTAssertTrue(c.contains("1 material confirmed"), "\(c)")
        XCTAssertTrue(c.contains("1 AP moved"), "\(c)")
        XCTAssertTrue(c.contains("1 AP edited"), "\(c)")
        XCTAssertEqual(FloorVersioning.changes(from: old, to: old), ["No plan changes"])
    }

    func testSnapshotRoundTripsAndRestoreKeepsFloorIdentity() throws {
        var f = DemoSite.project().floors[1]
        f.buildingId = "b1"
        let v1 = FloorVersioning.makeVersion(of: f, previous: nil, kind: .scan, author: "A")
        f.versions = [v1]
        let data = try FloorVersioning.encode(f)
        let snap = try FloorVersioning.decode(data)
        XCTAssertNil(snap.versions, "snapshots don't carry history")
        XCTAssertEqual(FloorVersioning.fingerprint(snap), v1.fingerprint)

        var current = f
        current.name = "Level 1 (renamed)"
        current.walls = []
        current.versions = [v1, FloorVersioning.makeVersion(of: current, previous: f, kind: .edit, author: "B")]
        let restored = FloorVersioning.restore(snap, onto: current)
        XCTAssertEqual(restored.walls.count, f.walls.count)
        XCTAssertEqual(restored.name, "Level 1 (renamed)")
        XCTAssertEqual(restored.buildingId, "b1")
        XCTAssertEqual(restored.versions?.count, 2)
    }

    func testMergePlanSkipsKnownVersionsAndAddsTheRestInOrder() {
        func v(_ n: Int, _ fp: String) -> ScanVersion {
            ScanVersion(id: "\(n)", number: n, kind: .scan, label: "", notes: nil, author: "x", createdAt: Date(),
                        fingerprint: fp, counts: VersionCounts(), changes: [])
        }
        // Both phones share v1; the other phone went on to v2 and v3, then edited without saving.
        let local = [v(1, "a"), v(2, "local-b")]
        let incoming = [v(1, "a"), v(2, "c"), v(3, "d")]
        let steps = FloorVersioning.mergePlan(local: local, localCurrentFingerprint: "local-b",
                                              incoming: incoming, incomingCurrentFingerprint: "e")
        XCTAssertEqual(steps, [.init(incomingNumber: 2, newNumber: 3), .init(incomingNumber: 3, newNumber: 4),
                               .init(incomingNumber: nil, newNumber: 5)])
        // Restoring the same backup twice adds nothing.
        let after = local + [v(3, "c"), v(4, "d"), v(5, "e")]
        XCTAssertTrue(FloorVersioning.mergePlan(local: after, localCurrentFingerprint: "local-b",
                                                incoming: incoming, incomingCurrentFingerprint: "e").isEmpty)
    }

    // MARK: Backups

    func testZipReaderReadsWhatZipWriterWrites() throws {
        var z = ZipWriter()
        z.add("manifest.json", "{\"a\":1}")
        z.add("assets/photo.jpg", Data((0..<5000).map { UInt8($0 % 251) }))
        z.add("versions/f1/v1.json", "{}")
        let r = try BackupZipReader(data: z.finish())
        XCTAssertEqual(r.paths, ["manifest.json", "assets/photo.jpg", "versions/f1/v1.json"])
        XCTAssertEqual(try r.read("assets/photo.jpg").count, 5000)
        XCTAssertEqual(String(decoding: try r.read("manifest.json"), as: UTF8.self), "{\"a\":1}")
    }

    func testZipReaderRejectsCorruptData() {
        XCTAssertThrowsError(try BackupZipReader(data: Data("not a zip at all, just text".utf8)))
        var z = ZipWriter()
        z.add("a.txt", "hello")
        var bytes = z.finish()
        bytes[30 + 5] ^= 0xFF   // flip a byte of the file data
        XCTAssertThrowsError(try BackupZipReader(data: bytes).read("a.txt"))
    }

    func testBackupPathsRejectEscapes() {
        XCTAssertTrue(BackupPaths.isSafe("assets/x.jpg"))
        XCTAssertFalse(BackupPaths.isSafe("../x"))
        XCTAssertFalse(BackupPaths.isSafe("assets/../../x"))
        XCTAssertFalse(BackupPaths.isSafe("/etc/passwd"))
        XCTAssertTrue(BackupPaths.fileName(siteName: "HQ: North/South", date: Date(timeIntervalSince1970: 0)).hasSuffix(".sitescan"))
        XCTAssertFalse(BackupPaths.fileName(siteName: "HQ: North/South", date: Date()).contains("/"))
    }

    // MARK: AP names and labels

    func testNamePatternTokens() {
        XCTAssertEqual(APNaming.name(pattern: "AP-L{level}-{nn}", site: "HQ", building: "B", floor: "F", level: 2, index: 7), "AP-L2-07")
        XCTAssertEqual(APNaming.name(pattern: "{building}-{floor}-AP{nnn}", site: "HQ", building: "Block B", floor: "Level 3", level: 3, index: 12),
                       "BlockB-Level3-AP012")
        XCTAssertEqual(APNaming.name(pattern: "", site: "", building: "", floor: "", level: 0, index: 1), "AP-L0-01")
    }

    func testNextNameSkipsNamesInUse() {
        var p = DemoSite.project()
        SiteHierarchy.migrate(&p)
        let f = p.floors.first { $0.level == 0 }!
        // The demo's ground floor has AP-L0-01…03.
        XCTAssertEqual(APNaming.next(pattern: "AP-L{level}-{nn}", project: p, floor: f), "AP-L0-04")
        var g = f
        g.accessPoints.removeFirst()   // count is 2 now, but AP-L0-03 is still taken
        let i = p.floors.firstIndex { $0.id == f.id }!
        p.floors[i] = g
        XCTAssertEqual(APNaming.next(pattern: "AP-L{level}-{nn}", project: p, floor: g), "AP-L0-04")
    }

    func testLabelParserReadsCommonLabelFormats() {
        let a = APLabelParser.parse("SN: FTX2233A1BC\nMAC: 70:1F:53:AA:BB:CC\nPID: C9120AXI-E")
        XCTAssertEqual(a.serial, "FTX2233A1BC")
        XCTAssertEqual(a.mac, "70:1f:53:aa:bb:cc")

        let b = APLabelParser.parse("https://example.com/setup?sn=Q2XX-ABCD-1234&mac=0c8ddb112233")
        XCTAssertEqual(b.serial, "Q2XX-ABCD-1234")
        XCTAssertEqual(b.mac, "0c:8d:db:11:22:33")

        let c = APLabelParser.parse("ETH MAC 001A.2B3C.4D5E")
        XCTAssertEqual(c.mac, "00:1a:2b:3c:4d:5e")

        // A bare 1D barcode payload: just the serial.
        let d = APLabelParser.parse("CNKJ9XY12Z")
        XCTAssertEqual(d.serial, "CNKJ9XY12Z")
        XCTAssertNil(d.mac)

        // A bare MAC isn't mistaken for a serial.
        let e = APLabelParser.parse("AABBCCDDEEFF")
        XCTAssertEqual(e.mac, "aa:bb:cc:dd:ee:ff")
        XCTAssertNil(e.serial)
    }

    // MARK: Issues and search

    func testDuplicateMACsAndMissingIDsBecomeIssues() {
        var p = DemoSite.project()
        SiteHierarchy.migrate(&p)
        p.floors[0].accessPoints[0].mac = "AA-BB-CC-DD-EE-01"
        p.floors[1].accessPoints[0].mac = "aa:bb:cc:dd:ee:01"
        p.floors[1].accessPoints[1].mac = ""
        p.floors[1].accessPoints[1].serial = ""
        let issues = SiteInsights.issues(p)
        XCTAssertTrue(issues.contains { $0.kind == .duplicateMAC })
        XCTAssertTrue(issues.contains { $0.kind == .apMissingID && $0.objectId == p.floors[1].accessPoints[1].id })
        XCTAssertEqual(issues.first?.kind.severity, 3, "duplicates sort first")
        XCTAssertEqual(SiteInsights.conflicts(for: p.floors[0].accessPoints[0], in: p).count, 1)
    }

    func testSearchFindsAPsByPartialMACWithoutSeparators() {
        var p = DemoSite.project()
        SiteHierarchy.migrate(&p)
        p.floors[0].accessPoints[0].mac = "70:1f:53:aa:bb:cc"
        let hits = SiteSearch.search([p], query: "53aabb")
        XCTAssertEqual(hits.filter { $0.kind == .accessPoint }.count, 1)
        XCTAssertTrue(SiteSearch.search([p], query: "x").isEmpty, "one letter is too short")
        XCTAssertFalse(SiteSearch.search([p], query: p.floors[0].name).filter { $0.kind == .floor }.isEmpty)
    }

    // MARK: Settings and units

    func testSettingsDecodeWithMissingFieldsUsesDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{\"surveyorName\":\"Asha\",\"units\":\"imperial\"}".utf8))
        XCTAssertEqual(s.surveyorName, "Asha")
        XCTAssertEqual(s.units, .imperial)
        XCTAssertEqual(s.apNamePattern, AppSettings().apNamePattern)
        XCTAssertEqual(s.autoBackup, .afterEachVersion)
    }

    func testImperialFormatting() {
        let saved = DisplayUnits.system
        defer { DisplayUnits.system = saved }
        DisplayUnits.system = .imperial
        XCTAssertEqual(DisplayUnits.length(2.4384), "8′ 0″")
        XCTAssertEqual(DisplayUnits.area(10), "107.6 ft²")
        DisplayUnits.system = .metric
        XCTAssertEqual(DisplayUnits.length(2.4384), "2.44 m")
        XCTAssertEqual(Measure(0.25, .m, confidence: 1, source: "t").formatted, "25 cm")
    }
}
