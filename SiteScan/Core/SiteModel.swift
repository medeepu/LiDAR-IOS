import Foundation

// The in-app site model. Everything is in metres in the per-floor plan frame
// described on Vec2. The export schema (sitemodel/0.1) is produced from this
// in Export/SiteModelExport.swift.

enum ThicknessSource: String, Codable {
    /// Both faces of the wall were scanned (from two rooms) and paired.
    case twoSided = "measured_two_sided"
    /// Measured by tapping both faces of a door or window reveal in AR.
    case reveal = "measured_reveal"
    /// Typed in by the surveyor.
    case manual
    /// Not measured: the material's typical thickness.
    case materialDefault = "material_default"

    var label: String {
        switch self {
        case .twoSided: return "Measured (both faces scanned)"
        case .reveal: return "Measured (door/window reveal)"
        case .manual: return "Entered by surveyor"
        case .materialDefault: return "Not measured (material default)"
        }
    }
}

enum MaterialSource: String, Codable {
    case none            // nothing known
    case suggested       // camera/thickness heuristic, not yet confirmed
    case confirmed       // surveyor confirmed or picked
}

struct MaterialGuess: Codable, Hashable {
    var materialId: String
    var score: Double
    var reason: String
}

struct Wall: Codable, Hashable, Identifiable {
    var id: String
    var start: Vec2
    var end: Vec2
    var heightM: Double
    /// Bottom of the wall above the floor (usually 0).
    var baseM: Double = 0

    var thicknessM: Double
    var thicknessSource: ThicknessSource
    /// 0...1. Our own estimate of how much to trust the thickness.
    var thicknessConfidence: Double

    var materialId: String
    var materialSource: MaterialSource
    var materialConfidence: Double
    var materialGuesses: [MaterialGuess] = []

    /// RoomPlan's own confidence for the surface: "high", "medium", "low", or "manual".
    var detectionConfidence: String
    /// RoomPlan surface identifiers this wall came from (several after face pairing).
    var sourceIds: [String] = []
    /// Walls that are other faces of the same physical wall (kept when they could not be merged).
    /// The AP analysis counts a crossing of a pair group only once.
    var pairGroup: String?

    var segment: Segment { Segment(a: start, b: end) }
    var length: Double { start.distance(to: end) }
}

enum OpeningKind: String, Codable, CaseIterable {
    case door, window, opening
}

struct Opening: Codable, Hashable, Identifiable {
    var id: String
    var wallId: String?
    var kind: OpeningKind
    /// Distance from the wall's start point to the opening's centre, along the wall.
    var offsetM: Double
    var widthM: Double
    var heightM: Double
    /// Bottom of the opening above the floor (window sill height; 0 for doors).
    var sillM: Double
    var materialId: String
    var materialSource: MaterialSource
    var isOpen: Bool?
    var detectionConfidence: String
    /// Plan position of the centre (kept even when no parent wall was found).
    var center: Vec2
}

struct Obstacle: Codable, Hashable, Identifiable {
    var id: String
    /// RoomPlan object category ("storage", "refrigerator", ...) or a manual tag ("server_rack").
    var category: String
    var materialId: String
    var materialSource: MaterialSource
    var polygon: [Vec2]
    var heightM: Double
    var baseM: Double
    var detectionConfidence: String
}

struct Room: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var polygon: [Vec2]
}

enum Mounting: String, Codable, CaseIterable {
    case ceiling, wall, desk, aboveCeiling = "above_ceiling"

    var label: String {
        switch self {
        case .ceiling: return "Ceiling"
        case .wall: return "Wall"
        case .desk: return "Desk / shelf"
        case .aboveCeiling: return "Above false ceiling"
        }
    }
}

enum APPlacement: String, Codable {
    /// Tapped in AR; position from a LiDAR raycast in the scan's coordinate frame.
    case arTap = "ar_tap"
    /// Tapped on the 2D plan; less precise, mount height typed in.
    case planTap = "plan_tap"
}

struct AccessPoint: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var mac: String = ""
    var serial: String = ""
    var model: String = ""
    var position: Vec2
    var mountHeightM: Double
    var mounting: Mounting
    var placement: APPlacement
    /// ARKit world position at the time of tapping (only for AR taps).
    var worldPosition: Vec3?
    /// File name of the photo in the project's assets folder.
    var photoFile: String?
    var notes: String = ""
}

struct Floor: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var level: Int
    /// Floor elevation relative to the site's ground floor, metres. Entered by the surveyor
    /// (each floor is a separate scan, so the app cannot measure it).
    var elevationM: Double
    var ceilingHeightM: Double?
    /// ARKit world y of this floor's floor plane, from the scan session. Used to turn AR taps into mount heights.
    var floorWorldY: Double?

    var walls: [Wall] = []
    var openings: [Opening] = []
    var obstacles: [Obstacle] = []
    var rooms: [Room] = []
    var accessPoints: [AccessPoint] = []

    /// Raw RoomPlan outputs saved next to the project (JSON and USDZ per scanned room).
    var scanFiles: [String] = []
    var scannedAt: Date?

    var hasGeometry: Bool { !walls.isEmpty }

    func wall(_ id: String?) -> Wall? {
        guard let id else { return nil }
        return walls.first { $0.id == id }
    }

    /// All plan points, for fitting drawings.
    var allPoints: [Vec2] {
        walls.flatMap { [$0.start, $0.end] }
            + obstacles.flatMap { $0.polygon }
            + rooms.flatMap { $0.polygon }
            + accessPoints.map { $0.position }
            + openings.map { $0.center }
    }
}

struct SiteProject: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var building: String = ""
    var createdAt: Date
    var updatedAt: Date
    var floors: [Floor] = []
    var materials: MaterialLibrary = .defaults
    var notes: String = ""

    static func new(name: String) -> SiteProject {
        let now = Date()
        return SiteProject(id: UUID().uuidString, name: name, createdAt: now, updatedAt: now)
    }
}

/// Short, readable identifiers for exported objects ("w12", "ap3").
enum IDMaker {
    static func next(prefix: String, existing: [String]) -> String {
        let used = Set(existing)
        var n = existing.count + 1
        while used.contains("\(prefix)\(n)") { n += 1 }
        return "\(prefix)\(n)"
    }
}
