import XCTest
@testable import SiteScanCore

/// Settings completion: date format, appearance, photo size, cable limits, 6 GHz PSC and EIRP limits.
final class SettingsTests: XCTestCase {

    func testOlderSettingsDecodeWithNewDefaults() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{\"surveyorName\":\"A\",\"units\":\"imperial\"}".utf8))
        XCTAssertEqual(old.surveyorName, "A")
        XCTAssertEqual(old.units, .imperial)
        XCTAssertEqual(old.dateFormat, .system)
        XCTAssertEqual(old.appearance, .system)   // the enterprise theme follows the phone by default
        XCTAssertEqual(old.photoSize, .medium)
        XCTAssertEqual(old.cableLinkLimitM, 90)

        var s = AppSettings()
        s.dateFormat = .iso; s.appearance = .light; s.photoSize = .small; s.photoQuality = 0.6
        s.cableWarnM = 70; s.cableLinkLimitM = 85; s.cableChannelLimitM = 95
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testDateFormats() {
        let saved = DisplayDates.choice
        defer { DisplayDates.choice = saved }
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 3; c.hour = 16; c.minute = 5
        let d = Calendar.current.date(from: c)!
        DisplayDates.choice = .iso
        XCTAssertEqual(DisplayDates.dateTime(d), "2026-12-03 16:05")
        DisplayDates.choice = .dayMonthYear
        XCTAssertEqual(DisplayDates.date(d), "03/12/2026")
        DisplayDates.choice = .monthDayYear
        XCTAssertEqual(DisplayDates.date(d), "12/03/2026")
        DisplayDates.choice = .system
        XCTAssertFalse(DisplayDates.dateTime(d).isEmpty)
    }

    func testPhotoSizeFits() {
        XCTAssertNil(PhotoSize.original.fitted(width: 4032, height: 3024))
        XCTAssertNil(PhotoSize.medium.fitted(width: 1600, height: 1200), "smaller photos are left alone")
        let m = PhotoSize.medium.fitted(width: 4032, height: 3024)
        XCTAssertEqual(m?.0, 2048)
        XCTAssertEqual(m?.1, 1536)
        let portrait = PhotoSize.small.fitted(width: 3024, height: 4032)
        XCTAssertEqual(portrait?.1, 1280)
    }

    func testCableLimitsAreConfigurableAndOrdered() {
        defer { CablePlanner.setLimits(warnM: 80, linkM: 90, channelM: 100) }
        CablePlanner.setLimits(warnM: 40, linkM: 50, channelM: 60)
        XCTAssertEqual(CablePlanner.nearLimitM, 40)
        XCTAssertEqual(CablePlanner.permanentLinkLimitM, 50)
        XCTAssertEqual(CablePlanner.channelLimitM, 60)
        // Out of order values are pulled into warn ≤ link ≤ channel.
        CablePlanner.setLimits(warnM: 120, linkM: 110, channelM: 100)
        XCTAssertEqual(CablePlanner.permanentLinkLimitM, 100)
        XCTAssertEqual(CablePlanner.nearLimitM, 100)
        var s = AppSettings()
        s.cableWarnM = 60; s.cableLinkLimitM = 70; s.cableChannelLimitM = 80
        s.applyGlobals()
        XCTAssertEqual(CablePlanner.permanentLinkLimitM, 70)
    }

    func testPSCOnlyKeepsPSCPrimaries() {
        var rf = RFSettings.defaults(country: "US")
        rf.band6.enabled = true
        rf.band6.widthMHz = 20
        let all20 = rf.usableBlocks(.ghz6).count
        rf.pscOnly6 = true
        let psc20 = rf.usableBlocks(.ghz6)
        XCTAssertLessThan(psc20.count, all20)
        XCTAssertTrue(psc20.allSatisfy { Regulatory.psc6.contains($0.primaryChannel) })
        rf.band6.widthMHz = 80
        let psc80 = rf.usableBlocks(.ghz6)
        XCTAssertFalse(psc80.isEmpty)
        XCTAssertTrue(psc80.allSatisfy { Regulatory.psc6.contains($0.primaryChannel) && $0.channels.contains($0.primaryChannel) })
        // A non-PSC 20 MHz channel is flagged on a radio.
        rf.band6.widthMHz = 20
        var ap = AccessPoint(id: "a", name: "A", position: Vec2(0, 0), mountHeightM: 3, mounting: .ceiling, placement: .planTap)
        var r = APRadio(band: .ghz6, enabled: true); r.channel = 1
        ap.radios = [r]
        XCTAssertTrue(RFPlanning.radioWarnings(ap, rf: rf, model: nil).contains { $0.contains("PSC") })
    }

    func testEIRPLimits() {
        XCTAssertEqual(Regulatory.maxEIRP(country: "EU", band: .ghz5, widthMHz: 20), 23)
        XCTAssertEqual(Regulatory.maxEIRP(country: "US", band: .ghz6, widthMHz: 20)!, 18.01, accuracy: 0.01)
        XCTAssertEqual(Regulatory.maxEIRP(country: "US", band: .ghz6, widthMHz: 320)!, 30, accuracy: 0.01)
        XCTAssertNil(Regulatory.maxEIRP(country: "IN", band: .ghz6, widthMHz: 80))
        let eu = RFSettings.defaults(country: "EU")
        XCTAssertEqual(eu.allowedTxDbm(.ghz5, gainDbi: 4), 19, accuracy: 0.01)

        // Radio warnings and the planner both respect the limit.
        var ap = AccessPoint(id: "a", name: "A", position: Vec2(5, 5), mountHeightM: 3, mounting: .ceiling, placement: .planTap)
        var r = APRadio(band: .ghz5, enabled: true); r.txPowerDbm = 20
        ap.radios = [r]
        XCTAssertTrue(RFPlanning.radioWarnings(ap, rf: eu, model: nil).contains { $0.contains("EIRP") })
        var p = SiteProject.new(name: "EIRP")
        var f = Floor(id: "f", name: "G", level: 0, elevationM: 0, ceilingHeightM: 3)
        f.accessPoints = [ap]
        p.floors = [f]
        p.rf = eu
        let s = CoverageModel(project: p).source(ap, floor: f, band: .ghz5)
        XCTAssertNotNil(s)
        XCTAssertLessThanOrEqual((s?.txDbm ?? 99) + (s?.pattern.peakGainDbi ?? 0), 23.01)
    }
}
