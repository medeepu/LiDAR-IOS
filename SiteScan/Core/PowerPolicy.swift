import Foundation

// How much work the live scan screens do, chosen from the phone's heat, Low Power Mode and the
// user's setting. Only the live look (mesh glow, coverage dots, plan sketch, coaching refresh)
// is scaled. RoomPlan, ARKit tracking, the LiDAR mesh and everything saved at the end of a scan
// are never touched, so scan accuracy is the same on every tier.

/// User setting: how the app trades live effects for heat and battery.
enum PowerMode: String, Codable, CaseIterable, Identifiable {
    /// Full effects while the phone is cool, then steps down as it warms.
    case auto
    /// Always lean: fewer redraws, no animations, mesh glow updated slowly.
    case batterySaver
    /// Full effects until the phone is hot. Still steps down when hot, to protect the phone.
    case fullEffects

    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automatic"
        case .batterySaver: return "Battery saver"
        case .fullEffects: return "Full effects"
        }
    }
}

/// User setting: when the screen is kept from auto-locking.
enum KeepAwake: String, Codable, CaseIterable, Identifiable {
    case whileOpen, duringScans, never
    var id: String { rawValue }
    var label: String {
        switch self {
        case .whileOpen: return "While SiteScan is open"
        case .duringScans: return "During scans only"
        case .never: return "Follow iPhone Auto-Lock"
        }
    }
}

/// The phone's heat, as ProcessInfo.ThermalState reports it (kept Foundation-only for tests).
enum ThermalLevel: Int, Comparable, CaseIterable {
    case nominal = 0, fair, serious, critical
    static func < (a: ThermalLevel, b: ThermalLevel) -> Bool { a.rawValue < b.rawValue }
    var label: String {
        switch self {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Very hot"
        }
    }
}

/// How much live work the scan screens do.
enum PowerTier: Int, Comparable {
    case full = 0, reduced, minimal
    static func < (a: PowerTier, b: PowerTier) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .full: return "Full effects"
        case .reduced: return "Reduced effects"
        case .minimal: return "Minimal effects"
        }
    }

    /// The tier for a mode, the phone's heat and Low Power Mode.
    static func choose(mode: PowerMode, thermal: ThermalLevel, lowPowerMode: Bool) -> PowerTier {
        var tier: PowerTier
        switch mode {
        case .auto:
            switch thermal {
            case .nominal: tier = .full
            case .fair: tier = .reduced
            case .serious, .critical: tier = .minimal
            }
        case .batterySaver:
            tier = thermal >= .fair ? .minimal : .reduced
        case .fullEffects:
            switch thermal {
            case .nominal, .fair: tier = .full
            case .serious: tier = .reduced
            case .critical: tier = .minimal
            }
        }
        if lowPowerMode { tier = max(tier, .reduced) }
        return tier
    }

    var budget: PowerBudget {
        switch self {
        case .full:
            return PowerBudget(meshFPS: 30, meshRebuildS: 0.4, meshAnchorsPerRebuild: 6, meshAntialias: true,
                               coverageS: 1.0, coverageSamples: 40_000, overlayPoints: 4_000, overlayFPS: 12,
                               coachTickS: 0.25, liveUpdateS: 0.25, animations: true, glowAllowed: true,
                               detectionS: 1.0, detectionAllowed: true)
        case .reduced:
            return PowerBudget(meshFPS: 20, meshRebuildS: 0.8, meshAnchorsPerRebuild: 4, meshAntialias: false,
                               coverageS: 1.6, coverageSamples: 25_000, overlayPoints: 2_500, overlayFPS: 8,
                               coachTickS: 0.33, liveUpdateS: 0.5, animations: false, glowAllowed: true,
                               detectionS: 2.5, detectionAllowed: true)
        case .minimal:
            return PowerBudget(meshFPS: 12, meshRebuildS: 1.5, meshAnchorsPerRebuild: 3, meshAntialias: false,
                               coverageS: 2.5, coverageSamples: 15_000, overlayPoints: 1_500, overlayFPS: 5,
                               coachTickS: 0.5, liveUpdateS: 1.0, animations: false, glowAllowed: false,
                               detectionS: 0, detectionAllowed: false)
        }
    }
}

/// Limits for the live scan screens on one tier.
struct PowerBudget: Equatable {
    /// Frame rate of the glowing mesh layer over the camera.
    var meshFPS: Int
    /// Seconds between rebuilding changed mesh pieces for the glow.
    var meshRebuildS: Double
    /// Mesh pieces rebuilt per pass.
    var meshAnchorsPerRebuild: Int
    var meshAntialias: Bool
    /// Seconds between coverage refreshes (the coverage % and the coloured map cells).
    var coverageS: Double
    /// LiDAR mesh samples read per coverage refresh.
    var coverageSamples: Int
    /// Dots drawn by the Coverage camera look.
    var overlayPoints: Int
    var overlayFPS: Int
    /// Seconds between coaching ticks (camera pose on the map, timer, auto photos).
    var coachTickS: Double
    /// Shortest gap between applying RoomPlan's live room updates to the screen.
    var liveUpdateS: Double
    /// Pen-sketch walls and pulsing gap markers.
    var animations: Bool
    /// False when the phone is hot: the camera pane switches from Mesh to Camera only.
    var glowAllowed: Bool
    /// Seconds between live device-detection passes on a camera frame (labels, QR, model).
    var detectionS: Double
    /// False when the phone is hot: live detection pauses (the after-scan LiDAR and RoomPlan
    /// detection still runs once, at the end).
    var detectionAllowed: Bool
}

/// Small helper: lets work through at most once per interval.
struct Throttle {
    private(set) var last: TimeInterval = -.infinity
    mutating func ready(at now: TimeInterval, every interval: TimeInterval) -> Bool {
        guard now - last >= interval else { return false }
        last = now
        return true
    }
    mutating func reset() { last = -.infinity }
}

/// User setting: the slow-moving background gradient and the liquid-metal logo (the 0.18 look).
/// Purely decorative, so it is the first thing to stop when the phone needs to save power.
enum AmbientMotion: String, Codable, CaseIterable, Identifiable {
    /// Everything holds still: the gradient and logo are drawn once and never redrawn.
    case off
    /// Moves for a few seconds after a screen opens, then eases to a stop.
    case brief
    /// Keeps moving while the screen is open and the phone is cool.
    case always

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .brief: return "Briefly when a screen opens"
        case .always: return "While the phone is cool"
        }
    }

    /// Highest frame rate the ambient effects ever ask for.
    static let maxFPS: Double = 30
    /// How long Brief runs at full speed, and how long it then takes to ease to a stop.
    static let briefRunS: Double = 12
    static let briefEaseS: Double = 3

    /// Whether ambient motion may run now. It never runs during a scan or AR screen, in Low Power
    /// Mode, once the phone is past Cool, when live effects are not at full, or with Reduce Motion.
    static func allowed(setting: AmbientMotion, tier: PowerTier, thermal: ThermalLevel,
                        lowPowerMode: Bool, activeScans: Int, reduceMotion: Bool) -> Bool {
        setting != .off && tier == .full && thermal == .nominal && !lowPowerMode && activeScans == 0 && !reduceMotion
    }

    /// Seconds of animation time after `elapsed` real seconds. Brief runs at full speed, then
    /// slows smoothly to a stop (speed falls linearly to zero), so it never jumps or snaps.
    func animationTime(elapsed: Double) -> Double {
        let e = max(0, elapsed)
        switch self {
        case .off: return 0
        case .always: return e
        case .brief:
            let run = Self.briefRunS, ease = Self.briefEaseS
            if e <= run { return e }
            let s = min(e - run, ease)
            return run + s - s * s / (2 * ease)
        }
    }

    /// True once Brief has eased to a stop (the clock can be paused).
    func finished(elapsed: Double) -> Bool {
        self == .brief && elapsed >= Self.briefRunS + Self.briefEaseS
    }
}
