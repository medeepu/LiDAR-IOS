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

    // MARK: Ambient motion (0.18 look)

    func testAmbientMotionOnlyRunsWhenCoolIdleAndAllowed() {
        func ok(_ setting: AmbientMotion = .brief, tier: PowerTier = .full, thermal: ThermalLevel = .nominal,
                lpm: Bool = false, scans: Int = 0, reduce: Bool = false) -> Bool {
            AmbientMotion.allowed(setting: setting, tier: tier, thermal: thermal, lowPowerMode: lpm, activeScans: scans, reduceMotion: reduce)
        }
        XCTAssertTrue(ok())
        XCTAssertTrue(ok(.always))
        XCTAssertFalse(ok(.off))
        XCTAssertFalse(ok(scans: 1), "never during a scan or AR screen")
        XCTAssertFalse(ok(lpm: true), "never in Low Power Mode")
        XCTAssertFalse(ok(thermal: .fair), "stops once the phone is warm, even with Full effects")
        XCTAssertFalse(ok(tier: .reduced))
        XCTAssertFalse(ok(reduce: true), "respects Reduce Motion")
        // Full effects keeps the tier at full when warm; ambient motion still stops.
        let warmTier = PowerTier.choose(mode: .fullEffects, thermal: .fair, lowPowerMode: false)
        XCTAssertFalse(ok(.always, tier: warmTier, thermal: .fair))
    }

    func testBriefMotionEasesToAStopWithoutJumping() {
        let m = AmbientMotion.brief
        let run = AmbientMotion.briefRunS, ease = AmbientMotion.briefEaseS
        XCTAssertEqual(m.animationTime(elapsed: 5), 5, accuracy: 1e-9)
        XCTAssertEqual(m.animationTime(elapsed: run), run, accuracy: 1e-9)
        // Continuous and slowing: the last stretch advances less than real time, then stops.
        let end = m.animationTime(elapsed: run + ease)
        XCTAssertEqual(end, run + ease / 2, accuracy: 1e-9)
        XCTAssertEqual(m.animationTime(elapsed: run + ease + 60), end, accuracy: 1e-9)
        XCTAssertLessThan(m.animationTime(elapsed: run + ease) - m.animationTime(elapsed: run + ease - 0.1), 0.01)
        XCTAssertTrue(m.finished(elapsed: run + ease))
        XCTAssertFalse(m.finished(elapsed: run))
        XCTAssertFalse(AmbientMotion.always.finished(elapsed: 1_000))
        XCTAssertEqual(AmbientMotion.always.animationTime(elapsed: 100), 100)
        XCTAssertLessThanOrEqual(AmbientMotion.maxFPS, 30)
    }

    func testAmbientMotionSettingSurvivesOldSettingsFiles() throws {
        var s = AppSettings()
        XCTAssertEqual(s.ambientMotion, .brief)
        s.ambientMotion = .off
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.ambientMotion, .off)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.ambientMotion, .brief)
    }
}
