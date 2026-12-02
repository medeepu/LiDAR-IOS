import XCTest
@testable import SiteScanCore

/// Heat and battery: the live-effects tier and its limits.
final class PowerPolicyTests: XCTestCase {

    func testAutomaticStepsDownAsThePhoneWarms() {
        XCTAssertEqual(PowerTier.choose(mode: .auto, thermal: .nominal, lowPowerMode: false), .full)
        XCTAssertEqual(PowerTier.choose(mode: .auto, thermal: .fair, lowPowerMode: false), .reduced)
        XCTAssertEqual(PowerTier.choose(mode: .auto, thermal: .serious, lowPowerMode: false), .minimal)
        XCTAssertEqual(PowerTier.choose(mode: .auto, thermal: .critical, lowPowerMode: false), .minimal)
    }

    func testLowPowerModeAndBatterySaverNeverRunFullEffects() {
        XCTAssertEqual(PowerTier.choose(mode: .auto, thermal: .nominal, lowPowerMode: true), .reduced)
        XCTAssertEqual(PowerTier.choose(mode: .fullEffects, thermal: .nominal, lowPowerMode: true), .reduced)
        for t in ThermalLevel.allCases {
            XCTAssertGreaterThanOrEqual(PowerTier.choose(mode: .batterySaver, thermal: t, lowPowerMode: false), .reduced)
        }
    }

    func testFullEffectsStillProtectsAHotPhone() {
        XCTAssertEqual(PowerTier.choose(mode: .fullEffects, thermal: .fair, lowPowerMode: false), .full)
        XCTAssertEqual(PowerTier.choose(mode: .fullEffects, thermal: .serious, lowPowerMode: false), .reduced)
        XCTAssertEqual(PowerTier.choose(mode: .fullEffects, thermal: .critical, lowPowerMode: false), .minimal)
    }

    func testBudgetsGetLeanerTierByTier() {
        let f = PowerTier.full.budget, r = PowerTier.reduced.budget, m = PowerTier.minimal.budget
        XCTAssertGreaterThan(f.meshFPS, r.meshFPS); XCTAssertGreaterThan(r.meshFPS, m.meshFPS)
        XCTAssertLessThan(f.coverageS, r.coverageS); XCTAssertLessThan(r.coverageS, m.coverageS)
        XCTAssertLessThan(f.liveUpdateS, r.liveUpdateS); XCTAssertLessThan(r.liveUpdateS, m.liveUpdateS)
        XCTAssertGreaterThan(f.coverageSamples, m.coverageSamples)
        XCTAssertTrue(f.animations); XCTAssertFalse(r.animations)
        XCTAssertTrue(r.glowAllowed); XCTAssertFalse(m.glowAllowed)
        // Never faster than the camera, and the coaching timer never spins faster than 4 times a second.
        for b in [f, r, m] { XCTAssertLessThanOrEqual(b.meshFPS, 30); XCTAssertGreaterThanOrEqual(b.coachTickS, 0.25) }
    }

    func testThrottle() {
        var t = Throttle()
        XCTAssertTrue(t.ready(at: 0, every: 1))
        XCTAssertFalse(t.ready(at: 0.5, every: 1))
        XCTAssertTrue(t.ready(at: 1.0, every: 1))
        t.reset()
        XCTAssertTrue(t.ready(at: 1.1, every: 1))
    }

    func testPowerSettingsDecodeAndDefault() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{\"surveyorName\":\"A\"}".utf8))
        XCTAssertEqual(old.powerMode, .auto)
        XCTAssertEqual(old.keepAwake, .whileOpen)
        var s = AppSettings()
        s.powerMode = .batterySaver; s.keepAwake = .duringScans
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.powerMode, .batterySaver)
        XCTAssertEqual(back.keepAwake, .duringScans)
    }
}
