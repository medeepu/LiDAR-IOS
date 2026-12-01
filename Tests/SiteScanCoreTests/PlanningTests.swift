import XCTest
@testable import SiteScanCore

/// Phase 2: AP catalogue and patterns, RF settings, requirement targets, version diff,
/// closets and cabling, export presets, scope and history, and sitemodel/0.2.
final class PlanningTests: XCTestCase {

    private func ap(_ id: String, _ x: Double, _ y: Double, name: String? = nil) -> AccessPoint {
        AccessPoint(id: id, name: name ?? id.uppercased(), position: Vec2(x, y), mountHeightM: 2.7, mounting: .ceiling, placement: .planTap)
    }

    private func floor(_ id: String, level: Int = 0, elevation: Double = 0, ceiling: Double? = 3) -> Floor {
        Floor(id: id, name: "Level \(level)", level: level, elevationM: elevation, ceilingHeightM: ceiling)
    }

    // MARK: Catalogue

    func testStarterCatalogueHasUniqueIdsAndCoversTheVendors() {
        let ids = APCatalog.starter.map { $0.id }
        XCTAssertGreaterThanOrEqual(ids.count, 60)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate catalogue ids")
        for v in APCatalog.vendors {
            XCTAssertTrue(APCatalog.starter.contains { $0.vendor == v }, "no models for \(v)")
        }
        XCTAssertTrue(APCatalog.starter.allSatisfy { !$0.verified }, "starter values are typical, not verified")
        XCTAssertTrue(APCatalog.starter.allSatisfy { $0.supports(.ghz5) })
    }

    func testCatalogueRoundTripsAndMergeKeepsLocalPatterns() throws {
        var local = Array(APCatalog.starter.prefix(3))
        let pattern = AntennaPattern.genericOmni(gainDbi: 5, frequencyMHz: 5500, name: "Imported")
        local[0].patterns = [WiFiBand.ghz5.rawValue: pattern]

        let data = try APCatalog.encode(local)
        let back = try APCatalog.decode(data)
        XCTAssertEqual(back, local)

        // An update without patterns keeps the imported one; a new model is added.
        var incoming = APCatalog.starter[0]
        incoming.patterns = nil
        incoming.notes = "Checked against the datasheet"
        incoming.verified = true
        var extra = APCatalog.starter[0]
        extra.id = "custom-test"
        extra.model = "Test AP"
        let (merged, result) = APCatalog.merge([incoming, extra], into: local)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(merged[0].notes, "Checked against the datasheet")
        XCTAssertNotNil(merged[0].patterns?[WiFiBand.ghz5.rawValue])
    }

    func testCatalogueRejectsOtherFiles() {
        XCTAssertThrowsError(try APCatalog.decode(Data("{\"hello\":1}".utf8)))
    }

    func testSearchMatchAndFavourites() {
        let all = APCatalog.starter
        let cisco = APCatalog.search(all, text: "cisco")
        XCTAssertFalse(cisco.isEmpty)
        XCTAssertTrue(cisco.allSatisfy { $0.vendor.lowercased().contains("cisco") })
        let outdoor = APCatalog.search(all, text: "", environment: .outdoor)
        XCTAssertFalse(outdoor.isEmpty)
        XCTAssertTrue(outdoor.allSatisfy { $0.environment == .outdoor })
        let six = APCatalog.search(all, text: "", band: .ghz6)
        XCTAssertTrue(six.allSatisfy { $0.supports(.ghz6) })
        // Favourites come first.
        let fav = all.last!
        XCTAssertEqual(APCatalog.search(all, text: "", favourites: [fav.id]).first?.id, fav.id)
        // Free text typed before the catalogue existed still finds the model.
        XCTAssertEqual(APCatalog.match(vendor: "Cisco", model: "C9120AXI-B", in: all)?.model, "C9120AXI")
        XCTAssertNil(APCatalog.match(vendor: nil, model: "X", in: all))
    }

    func testEIRPAndDirectionalPatterns() {
        let m = APCatalog.starter.first { $0.isDirectional }
        XCTAssertNotNil(m, "the starter set should include a directional model")
        if let m {
            let p = m.pattern(for: .ghz5)
            XCTAssertEqual(p.gain(azimuthDeg: 0, elevationDeg: 0), p.peakGainDbi, accuracy: 0.6)
            XCTAssertLessThan(p.gain(azimuthDeg: 180, elevationDeg: 0), p.peakGainDbi - 10, "a patch antenna is weak behind")
            XCTAssertLessThan(p.horizontalBeamwidthDeg, 180)
        }
        let omni = APCatalog.starter.first { !$0.isDirectional }!
        XCTAssertEqual(omni.maxEIRP(.ghz5), omni.maxTxDbm[band: .ghz5] + omni.peakGainDbi[band: .ghz5], accuracy: 0.001)
        XCTAssertEqual(omni.pattern(for: .ghz5).horizontalBeamwidthDeg, 360, accuracy: 1)
    }

    func testMSIPatternFileIsReadAndNormalised() throws {
        var text = "NAME Test patch\nFREQUENCY 5500\nGAIN 8 dBi\nHORIZONTAL 4\n"
        text += "0 0\n90 6\n180 25\n270 6\n"
        text += "VERTICAL 4\n0 0\n90 20\n180 25\n270 20\n"
        let p = try PatternFileReader.read(text, fileName: "patch.msi")
        XCTAssertEqual(p.name, "Test patch")
        XCTAssertEqual(p.frequencyMHz, 5500)
        XCTAssertEqual(p.peakGainDbi, 8)
        XCTAssertEqual(p.horizontal.count, 360)
        XCTAssertEqual(p.horizontal[0], 0, accuracy: 0.001)
        XCTAssertEqual(p.horizontal[90], -6, accuracy: 0.001)
        XCTAssertEqual(p.horizontal[45], -3, accuracy: 0.001, "linear between samples")
        XCTAssertEqual(p.horizontal[180], -25, accuracy: 0.001)
        XCTAssertEqual(p.vertical[90], -20, accuracy: 0.001)
    }

    func testMSIGainInDBdConvertsToDBi() throws {
        let text = "GAIN 3 dBd\nHORIZONTAL 2\n0 0\n180 3\nVERTICAL 2\n0 0\n180 3\n"
        XCTAssertEqual(try PatternFileReader.read(text, fileName: "a.ant").peakGainDbi, 5.15, accuracy: 0.001)
    }

    func testPatternFileWithoutAVerticalCutFails() {
        XCTAssertThrowsError(try PatternFileReader.read("HORIZONTAL 2\n0 0\n180 3\n", fileName: "bad.msi"))
    }

    func testCSVPatternFile() throws {
        let rows = stride(from: 0, to: 360, by: 10).map { "\($0),\(Double($0 % 180) / 10),\(Double($0 % 90) / 10)" }
        let p = try PatternFileReader.read(rows.joined(separator: "\n"), fileName: "cut.csv")
        XCTAssertEqual(p.horizontal.count, 360)
        XCTAssertEqual(p.horizontal.max()!, 0, accuracy: 0.001)
    }

    // MARK: RF settings

    func testUSFiveGigChannelsWithAndWithoutDFS() {
        var rf = RFSettings.defaults(country: "US")
        rf.band5.channels = []
        rf.band5.widthMHz = 20
        rf.allowDFS = true
        XCTAssertEqual(rf.usableChannels(.ghz5).count, 25)
        rf.allowDFS = false
        XCTAssertEqual(rf.usableChannels(.ghz5), [36, 40, 44, 48, 149, 153, 157, 161, 165])
        XCTAssertFalse(rf.usableChannels(.ghz5).contains { Regulatory.isDFS($0, band: .ghz5) })
    }

    func testChannelBlocksAt80MHz() {
        let us = Regulatory.domain("US")
        let blocks = ChannelPlan.blocks(.ghz5, width: 80, domain: us, allowDFS: true)
        XCTAssertEqual(blocks.map { $0.channels.first! }, [36, 52, 100, 116, 132, 149])
        XCTAssertEqual(blocks.first?.centre, 42)
        XCTAssertEqual(blocks.first { $0.channels.first == 149 }?.centre, 155)
        XCTAssertEqual(ChannelPlan.blocks(.ghz5, width: 80, domain: us, allowDFS: false).count, 2)
    }

    func testCountryChangeKeepsOnlyAllowedChannels() {
        var rf = RFSettings.defaults(country: "US")
        XCTAssertEqual(rf.band24.channels, [1, 6, 11])
        rf.setCountry("GB")
        XCTAssertEqual(rf.band24.channels, [1, 5, 9, 13])
        XCTAssertEqual(rf.domain.code, "GB")
        XCTAssertFalse(rf.usableChannels(.ghz5).contains(144), "channel 144 isn't in the UK list")
    }

    func testRFWarnings() {
        var rf = RFSettings.defaults(country: "US")
        rf.band24.widthMHz = 40
        XCTAssertTrue(rf.warnings().contains { $0.contains("40 MHz in 2.4 GHz") })
        rf = RFSettings.defaults(country: "US")
        rf.band5.widthMHz = 160
        rf.allowDFS = false
        XCTAssertFalse(rf.warnings().isEmpty, "160 MHz without DFS leaves at most one channel")
    }

    func testRFSettingsDecodeFromAnOlderFile() throws {
        let rf = try JSONDecoder().decode(RFSettings.self, from: Data("{\"country\":\"IN\"}".utf8))
        XCTAssertEqual(rf.country, "IN")
        XCTAssertTrue(rf.band5.enabled)
    }

    func testRoomRequirementComesFromRoomThenAreaTypeThenSite() {
        let rf = RFSettings.defaults(country: "US")
        var room = DemoSite.floor(level: 0, name: "G").rooms[0]
        room.areaTypeId = nil
        room.requirementId = nil
        room.category = nil
        XCTAssertEqual(RFPlanning.requirement(for: room, rf: rf).source, .siteDefault)
        room.areaTypeId = AreaType.builtIn[0].id
        XCTAssertEqual(RFPlanning.requirement(for: room, rf: rf).source, .areaType)
        XCTAssertEqual(RFPlanning.requirement(for: room, rf: rf).profile.id, AreaType.builtIn[0].profileId)
        room.requirementId = "voice"
        let r = RFPlanning.requirement(for: room, rf: rf)
        XCTAssertEqual(r.source, .room)
        XCTAssertEqual(r.profile.id, "voice")
    }

    func testBuiltInProfilesAndAreaTypesAreConsistent() {
        let profileIds = Set(RequirementProfile.builtIn.map { $0.id })
        XCTAssertEqual(profileIds.count, RequirementProfile.builtIn.count)
        for a in AreaType.builtIn { XCTAssertTrue(profileIds.contains(a.profileId), "\(a.id) -> \(a.profileId)") }
    }

    func testRadioWarnings() {
        let rf = RFSettings.defaults(country: "US")
        let model = APCatalog.starter.first { !$0.supports(.ghz6) }!
        var a = ap("ap1", 1, 1)
        a.radios = [APRadio(band: .ghz6, enabled: true),
                    APRadio(band: .ghz5, enabled: true, channel: 7),
                    APRadio(band: .ghz2_4, enabled: true, txPowerDbm: 40)]
        let w = RFPlanning.radioWarnings(a, rf: rf, model: model)
        XCTAssertTrue(w.contains { $0.contains("no 6 GHz") || $0.contains("6 GHz radio") })
        XCTAssertTrue(w.contains { $0.contains("Channel 7") })
        XCTAssertTrue(w.contains { $0.contains("outside the site") })
        XCTAssertTrue(RFPlanning.radioWarnings(ap("ap2", 0, 0), rf: rf, model: model).isEmpty)
    }

    func testOrientation() {
        XCTAssertEqual(APOrientation.azimuth(from: Vec2(0, 0), to: Vec2(0, 5)), 0, accuracy: 0.001)
        XCTAssertEqual(APOrientation.azimuth(from: Vec2(0, 0), to: Vec2(5, 0)), 90, accuracy: 0.001)
        XCTAssertEqual(APOrientation.normalized(-90), 270, accuracy: 0.001)
        XCTAssertEqual(APOrientation.compass(90), "E")
        let d = APOrientation.direction(azimuthDeg: 180)
        XCTAssertEqual(d.y, -1, accuracy: 0.001)
    }

    // MARK: Version diff

    func testDiffOfTheSamePlanIsEmpty() {
        let f = DemoSite.floor(level: 0, name: "G")
        let d = PlanDiffer.diff(old: f, new: f)
        XCTAssertTrue(d.isEmpty)
        XCTAssertGreaterThan(d.count(.unchanged), 0)
    }

    func testDiffFindsAddedRemovedMovedAndChanged() {
        let old = DemoSite.floor(level: 0, name: "G")
        var new = old
        new.walls.removeFirst()
        new.walls[0].start = new.walls[0].start + Vec2(0.5, 0)
        new.walls[1].materialId = new.walls[1].materialId == "concrete" ? "drywall" : "concrete"
        new.accessPoints.append(ap("ap_new", 3, 3))
        new.accessPoints[0].position = new.accessPoints[0].position + Vec2(2, 0)
        let d = PlanDiffer.diff(old: old, new: new)
        XCTAssertEqual(d.count(.removed, .wall), 1)
        XCTAssertGreaterThanOrEqual(d.count(.moved, .wall) + d.count(.changed, .wall), 2)
        XCTAssertEqual(d.count(.added, .ap), 1)
        XCTAssertEqual(d.count(.moved, .ap), 1)
        XCTAssertEqual(d.statusOfNew(.ap, "ap_new"), .added)
        XCTAssertEqual(d.removedOld(.wall), [old.walls[0].id])
        XCTAssertFalse(d.summary.isEmpty)
    }

    func testRescannedWallsMatchByGeometry() {
        let old = DemoSite.floor(level: 0, name: "G")
        var new = old
        // A re-scan gives every wall a new id but (nearly) the same position.
        for i in new.walls.indices {
            new.walls[i].id = "rescan_\(i)"
            new.walls[i].end = new.walls[i].end + Vec2(0.02, 0)
        }
        let d = PlanDiffer.diff(old: old, new: new)
        XCTAssertEqual(d.count(.added, .wall), 0)
        XCTAssertEqual(d.count(.removed, .wall), 0)
    }

    func testAPsMatchByMACWhenIdsDiffer() {
        var old = floor("f")
        var a = ap("a", 1, 1); a.mac = "AA:BB:CC:00:11:22"
        old.accessPoints = [a]
        var new = floor("f")
        var b = ap("b", 1, 1.02); b.mac = "aa:bb:cc:00:11:22"
        new.accessPoints = [b]
        let d = PlanDiffer.diff(old: old, new: new)
        XCTAssertEqual(d.count(.added, .ap), 0)
        XCTAssertEqual(d.count(.removed, .ap), 0)
    }

    // MARK: Cabling

    private func cabledProject(apAt: Vec2, closetAt: Vec2 = Vec2(0, 0)) -> SiteProject {
        var p = SiteProject.new(name: "Cable test")
        var f = floor("f0")
        f.closets = [Closet(id: "idf1", name: "IDF 1", kind: .idf, position: closetAt)]
        f.accessPoints = [ap("ap1", apAt.x, apAt.y)]
        f.cableRuns = [CableRun(id: "cab1", apId: "ap1", closetId: "idf1")]
        p.floors = [f]
        return p
    }

    func testCableLengthAddsRouteVerticalsAndSlack() {
        let p = cabledProject(apAt: Vec2(30, 20))
        let f = p.floors[0]
        let e = CablePlanner.estimate(f.cableRuns![0], floor: f, in: p)!
        XCTAssertEqual(e.path.count, 3, "right-angle route")
        XCTAssertEqual(e.horizontalM, 50, accuracy: 0.001)
        // Rack 1.5 m up to the 3 m tray, then 0.3 m down to the AP.
        XCTAssertEqual(e.verticalM, 1.8, accuracy: 0.001)
        XCTAssertEqual(e.permanentLinkM, 50 + 1.8 + 5, accuracy: 0.001)
        XCTAssertEqual(e.channelM, e.permanentLinkM + 10, accuracy: 0.001)
        XCTAssertEqual(e.status, .ok)
        XCTAssertNil(e.warning)
    }

    func testCableLimits() {
        let near = cabledProject(apAt: Vec2(50, 25))
        XCTAssertEqual(CablePlanner.statuses(project: near, floorId: "f0")["cab1"], .near)
        let over = cabledProject(apAt: Vec2(60, 30))
        let e = CablePlanner.estimate(over.floors[0].cableRuns![0], floor: over.floors[0], in: over)!
        XCTAssertEqual(e.status, .over)
        XCTAssertNotNil(e.warning)
        XCTAssertTrue(e.permanentLinkM > CablePlanner.permanentLinkLimitM)
    }

    func testDrawnRouteUsesWaypoints() {
        var p = cabledProject(apAt: Vec2(10, 0))
        p.floors[0].cableRuns![0].routing = .drawn
        p.floors[0].cableRuns![0].waypoints = [Vec2(0, 5), Vec2(10, 5)]
        let e = CablePlanner.estimate(p.floors[0].cableRuns![0], floor: p.floors[0], in: p)!
        XCTAssertEqual(e.horizontalM, 20, accuracy: 0.001)
    }

    func testRiserToAClosetOnAnotherFloor() {
        var p = SiteProject.new(name: "Riser")
        var ground = floor("g", level: 0, elevation: 0)
        ground.closets = [Closet(id: "mdf", name: "MDF", kind: .mdf, position: Vec2(0, 0))]
        var first = floor("f1", level: 1, elevation: 4)
        first.accessPoints = [ap("ap1", 10, 0)]
        p.floors = [ground, first]
        let runs = CablePlanner.autoAssign(floor: first, in: p)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].closetFloorId, "g")
        first.cableRuns = runs
        p.floors[1] = first
        let e = CablePlanner.estimate(runs[0], floor: first, in: p)!
        XCTAssertEqual(e.riserM, 4, accuracy: 0.001, "tray to tray, one floor up")
        XCTAssertEqual(e.horizontalM, 10, accuracy: 0.001)
    }

    func testAutoAssignPicksTheNearestClosetAndSkipsWiredAPs() {
        var p = SiteProject.new(name: "Two closets")
        var f = floor("f")
        f.closets = [Closet(id: "west", name: "West", kind: .idf, position: Vec2(0, 0)),
                     Closet(id: "east", name: "East", kind: .idf, position: Vec2(40, 0))]
        f.accessPoints = [ap("a", 35, 2), ap("b", 3, 2), ap("c", 20, 0)]
        f.cableRuns = [CableRun(id: "cab_existing", apId: "c", closetId: "west")]
        p.floors = [f]
        let runs = CablePlanner.autoAssign(floor: f, in: p, defaults: CableRun(id: "", apId: "", closetId: "", slackM: 3))
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs.first { $0.apId == "a" }?.closetId, "east")
        XCTAssertEqual(runs.first { $0.apId == "b" }?.closetId, "west")
        XCTAssertTrue(runs.allSatisfy { $0.slackM == 3 })
        XCTAssertEqual(Set(runs.map { $0.id }).count, 2)
        XCTAssertFalse(runs.contains { $0.id == "cab_existing" })
    }

    func testPoEBudgetAndPorts() {
        var p = cabledProject(apAt: Vec2(5, 5))
        p.floors[0].closets![0].switches = [ClosetSwitch(id: "sw1", name: "SW1", ports: 1, poeBudgetW: 40)]
        p.floors[0].accessPoints.append(ap("ap2", 6, 6))
        p.floors[0].cableRuns = [CableRun(id: "c1", apId: "ap1", closetId: "idf1", switchId: "sw1", poeW: 30),
                                 CableRun(id: "c2", apId: "ap2", closetId: "idf1", switchId: "sw1", poeW: 30)]
        let check = CablePlanner.poeChecks(p).first { $0.switchName == "SW1" }
        XCTAssertNotNil(check)
        XCTAssertEqual(check?.drawW ?? 0, 60, accuracy: 0.001)
        XCTAssertTrue(check?.overBudget == true)
        XCTAssertTrue(check?.overPorts == true)
    }

    func testCableScheduleAndOrphans() {
        var p = cabledProject(apAt: Vec2(5, 5))
        XCTAssertEqual(CablePlanner.schedule(p).count, 1)
        XCTAssertTrue(CablePlanner.orphanedRuns(floor: p.floors[0], in: p).isEmpty)
        p.floors[0].accessPoints = []
        XCTAssertEqual(CablePlanner.orphanedRuns(floor: p.floors[0], in: p).count, 1)
        let cables = ScheduleBuilder.all(project: cabledProject(apAt: Vec2(5, 5))).first { $0.id == "cables" }
        XCTAssertEqual(cables?.rows.count, 1)
    }

    func testClosetsAndCablesAreVersioned() {
        let p = cabledProject(apAt: Vec2(5, 5))
        var f = p.floors[0]
        let before = FloorVersioning.fingerprint(f)
        f.cableRuns![0].slackM = 8
        XCTAssertNotEqual(FloorVersioning.fingerprint(f), before)
        // Empty lists fingerprint the same as missing ones, so old floors don't show a draft.
        var a = floor("x"); a.closets = []; a.cableRuns = []
        XCTAssertEqual(FloorVersioning.fingerprint(a), FloorVersioning.fingerprint(floor("x")))
    }

    // MARK: Export presets, scope and history

    func testPresetsAndScope() {
        XCTAssertEqual(ExportPreset.builtIn.first?.id, "opmanager")
        XCTAssertTrue(ExportPreset.builtIn[0].formats.contains("opmanager"))
        XCTAssertEqual(Set(ExportPreset.builtIn.map { $0.id }).count, ExportPreset.builtIn.count)

        var p = DemoSite.project()
        var planned = ap("planned1", 2, 2)
        planned.status = .planned
        p.floors[0].accessPoints.append(planned)
        var scope = ExportScope(floorIds: [p.floors[0].id])
        scope.includePlannedAPs = false
        let out = scope.apply(to: p) { _, _ in nil }
        XCTAssertEqual(out.floors.count, 1)
        XCTAssertFalse(out.floors[0].accessPoints.contains { $0.id == "planned1" })
        XCTAssertEqual(ExportScope().apply(to: p) { _, _ in nil }.floors.count, p.floors.count)
    }

    func testPinnedVersionIsExported() {
        let p = DemoSite.project()
        var pinnedFloor = p.floors[0]
        pinnedFloor.walls = Array(pinnedFloor.walls.prefix(2))
        let scope = ExportScope(versions: [p.floors[0].id: 1])
        let out = scope.apply(to: p) { fid, n in fid == p.floors[0].id && n == 1 ? FloorVersioning.snapshot(of: pinnedFloor) : nil }
        XCTAssertEqual(out.floors[0].walls.count, 2)
        XCTAssertEqual(out.floors[0].id, p.floors[0].id)
    }

    func testExportHistoryChangedSince() {
        var p = DemoSite.project()
        let f = p.floors[0]
        let v = FloorVersioning.makeVersion(of: f, previous: nil, kind: .baseline, author: "Test")
        p.floors[0].versions = [v]
        let rec = ExportRecord(id: "e1", at: Date(), author: "Test", presetName: "OpManager", formats: ["png"], fileName: "x.zip",
                               bytes: 1, files: 1, allValid: true, floorVersions: [f.id: v.number], floorNames: [f.id: f.name])
        XCTAssertEqual(ExportHistory.exportedVersion(p.floors[0], scope: ExportScope(), hasDraft: false), v.number)
        XCTAssertEqual(ExportHistory.exportedVersion(p.floors[0], scope: ExportScope(), hasDraft: true), 0)
        let unchanged = ExportHistory.changedSince(rec, project: p) { _ in false }
        XCTAssertFalse(unchanged.contains { $0.hasPrefix(f.name) })
        let edited = ExportHistory.changedSince(rec, project: p) { $0.id == f.id }
        XCTAssertTrue(edited.contains { $0.contains("unsaved") })
        XCTAssertEqual(ExportHistory.trimmed(Array(repeating: rec, count: 60)).count, 50)
    }

    func testOpManagerCSVHasPixelPositions() {
        var p = cabledProject(apAt: Vec2(10, 4))
        p.floors[0].walls = DemoSite.floor(level: 0, name: "G").walls
        let mapping = ImageMapping(pxPerM: 50, originPx: Vec2(100, 900), widthPx: 1200, heightPx: 1000)
        let rows = OpManagerExport.rows(project: p, mappings: ["f0": mapping])
        XCTAssertEqual(rows.count, 1)
        let header = OpManagerExport.header
        XCTAssertEqual(rows[0][header.firstIndex(of: "X (px)")!], "600")
        XCTAssertEqual(rows[0][header.firstIndex(of: "Y (px)")!], "700")
        XCTAssertEqual(rows[0][header.firstIndex(of: "Closet")!], "IDF 1")
        let csv = OpManagerExport.csv(project: p, mappings: ["f0": mapping])
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}Floor,"))
        XCTAssertTrue(csv.contains("\r\n"))
    }

    // MARK: sitemodel/0.2

    func testSiteModelCarriesRFModelsClosetsAndCables() throws {
        var p = cabledProject(apAt: Vec2(10, 4))
        p.rf = RFSettings.defaults(country: "GB")
        let model = APCatalog.starter[0]
        p.floors[0].accessPoints[0].catalogId = model.id
        p.floors[0].accessPoints[0].azimuthDeg = 90
        p.floors[0].accessPoints[0].radios = [APRadio(band: .ghz5, enabled: true, channel: 36)]
        let data = try SiteModelExporter.jsonData(SiteModelExporter.document(project: p, mappings: [:]))
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["schema"] as? String, "sitemodel/0.2")
        let rf = json["rf"] as? [String: Any]
        XCTAssertEqual(rf?["country"] as? String, "GB")
        let models = json["ap_models"] as? [String: Any]
        XCTAssertNotNil(models?[model.id])
        XCTAssertNotNil(json["requirement_profiles"])
        let floor = (json["floors"] as? [[String: Any]])?.first
        let apJSON = (floor?["access_points"] as? [[String: Any]])?.first
        XCTAssertEqual(apJSON?["catalog_model"] as? String, model.id)
        XCTAssertEqual((floor?["closets"] as? [[String: Any]])?.count, 1)
        let cable = (floor?["cable_runs"] as? [[String: Any]])?.first
        XCTAssertEqual(cable?["ap"] as? String, "ap1")
        XCTAssertEqual(cable?["status"] as? String, "ok")
    }

    func testProjectWithoutRFStillLoadsAndExports() throws {
        var p = DemoSite.project()
        p.rf = nil
        XCTAssertEqual(p.rfSettings.country, "US")
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(SiteProject.self, from: data)
        XCTAssertNil(back.rf)
        XCTAssertNoThrow(try SiteModelExporter.jsonData(SiteModelExporter.document(project: back, mappings: [:])))
    }

    // MARK: Settings

    func testOlderSettingsSkipOnboardingAndGetPhase2Defaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{\"surveyorName\":\"Asha\"}".utf8))
        XCTAssertTrue(s.onboardingDone)
        XCTAssertEqual(s.defaultCountry, "US")
        XCTAssertEqual(s.cableSlackM, 5)
        XCTAssertEqual(s.exportPresets.count, ExportPreset.builtIn.count)
        XCTAssertFalse(AppSettings().onboardingDone)
        let run = s.cableDefaults()
        XCTAssertEqual(run.patchAllowanceM, 10)
        XCTAssertEqual(run.cableType, "Cat6A")
    }
}
