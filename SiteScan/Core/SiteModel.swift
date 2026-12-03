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

    // Enterprise fields (optional so older project files still load).
    var notes: String?
    var photoFiles: [String]?
    /// Free-form tags, e.g. "fire-rated", "exterior".
    var tags: [String]?
    /// Composite construction (WallAssembly id), confirmed by the surveyor. Its layers set the loss.
    var assemblyId: String?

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
    var notes: String?
    var photoFiles: [String]?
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
    var notes: String?
    /// True outline traced from the LiDAR mesh (RoomPlan's box stays in `polygon`). See ObjectShapes.swift.
    var footprint: [Vec2]?
    /// "roomplan_box" or "lidar_mesh".
    var shapeSource: String?
    /// Top of the object above its base, from the mesh.
    var measuredHeightM: Double?
    var photoFiles: [String]?

    // Phase 3 (optional so older project files still load).
    /// For racking and shelving: how full it is, which sets its RF loss in the planner. Nil: not modelled.
    var rackFill: RackFill?

    // 0.15 (optional so older project files still load).
    /// RoomPlan's iOS 17 object attributes, as "sofa:lshaped", "table:circularelliptic", "table:dining".
    var attributes: [String]?
    /// How a sofa, bed, table or chair is drawn: back or head side, L-shaped or round. See FurnitureShapes.swift.
    var furniture: FurnitureShape?
}

struct Room: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var polygon: [Vec2]
    /// RoomPlan section label or a surveyor-chosen use ("office", "meeting", "corridor", ...).
    var category: String?
    /// Ceiling height measured for this room (LiDAR mesh ceiling, or typed in).
    var ceilingHeightM: Double?
    /// How ceilingHeightM was obtained: "lidar_mesh", "manual".
    var ceilingSource: String?
    var notes: String?
    var photoFiles: [String]?

    // Phase 2 (optional so older project files still load).
    /// AreaType id. Nil derives it from `category`.
    var areaTypeId: String?
    /// RequirementProfile id that overrides the area type's.
    var requirementId: String?

    // R3
    /// What the ceiling is made of. Nil: not recorded.
    var ceilingType: CeilingType?
    /// Space between the ceiling and the slab above, metres (where APs above the ceiling sit).
    var plenumDepthM: Double?
}

/// Ceiling construction, for signal from APs above the ceiling and for the room's readiness.
enum CeilingType: String, Codable, CaseIterable, Identifiable {
    case suspendedTile = "suspended_tile"
    case plasterboard
    case exposedSlab = "exposed_slab"
    case openDeck = "open_deck"
    case metalPanel = "metal_panel"
    case timber

    var id: String { rawValue }

    var label: String {
        switch self {
        case .suspendedTile: return "Suspended tile"
        case .plasterboard: return "Plasterboard"
        case .exposedSlab: return "Exposed slab (no ceiling)"
        case .openDeck: return "Open deck or roof"
        case .metalPanel: return "Metal panel"
        case .timber: return "Timber"
        }
    }

    /// Loss for one pass through the ceiling, dB, per band. GUESS: typical planning values.
    var lossDb: BandValues {
        switch self {
        case .suspendedTile: return BandValues(0.5, 1, 1.2)
        case .plasterboard: return BandValues(1.5, 2.5, 3)
        case .exposedSlab, .openDeck: return .zero
        case .metalPanel: return BandValues(15, 20, 22)
        case .timber: return BandValues(2, 3, 3.5)
        }
    }

    /// There is a void above it where APs or cabling can sit.
    var hasPlenum: Bool { self == .suspendedTile || self == .plasterboard || self == .metalPanel || self == .timber }
}

/// A point-to-point measurement taken in AR (or on the plan).
struct DimensionLine: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var a: Vec2
    var b: Vec2
    /// Heights above the floor at each end.
    var heightA: Double
    var heightB: Double
    /// "ar_tap" (LiDAR raycast) or "plan".
    var source: String
    var createdAt: Date?

    var distance2dM: Double { a.distance(to: b) }
    var distance3dM: Double {
        let d = a.distance(to: b), h = heightB - heightA
        return (d * d + h * h).squareRoot()
    }
}

/// Lifecycle of an access point in the survey.
enum APStatus: String, Codable, CaseIterable {
    case existing, planned, toInstall = "to_install", toRemove = "to_remove"
    var label: String {
        switch self {
        case .existing: return "Existing"
        case .planned: return "Planned"
        case .toInstall: return "To install"
        case .toRemove: return "To remove"
        }
    }
}

enum Mounting: String, Codable, CaseIterable {
    case ceiling, wall, desk, aboveCeiling = "above_ceiling", pole, dropRod = "drop_rod"

    var label: String {
        switch self {
        case .ceiling: return "Ceiling"
        case .wall: return "Wall"
        case .desk: return "Desk / shelf"
        case .aboveCeiling: return "Above false ceiling"
        case .pole: return "Pole / mast"
        case .dropRod: return "Drop rod (high ceilings)"
        }
    }
}

enum APPlacement: String, Codable {
    /// Tapped in AR; position from a LiDAR raycast in the scan's coordinate frame.
    case arTap = "ar_tap"
    /// Tapped on the 2D plan; less precise, mount height typed in.
    case planTap = "plan_tap"
    /// Found by device detection during a scan and confirmed by the surveyor (LiDAR position).
    case detected = "auto_detected"

    /// Position and height came from LiDAR (AR tap or a detection), not a plan tap.
    var isLiDAR: Bool { self != .planTap }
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

    // Enterprise fields (optional so older project files still load).
    var vendor: String?
    var assetTag: String?
    var ipAddress: String?
    var channels: String?
    var status: APStatus?
    /// Extra photos beyond photoFile (label close-up, mounting, cabling).
    var photoFiles: [String]?
    /// Photo of the AP as mounted (required by the survey checklist).
    var mountPhotoFile: String?
    /// Close-up of the AP's label (serial, MAC, QR).
    var labelPhotoFile: String?

    // Phase 2: catalogue model, orientation and radios (optional so older project files still load).
    /// APModelSpec id from the AP catalogue.
    var catalogId: String?
    /// Direction the AP's front (or a directional antenna's beam) faces: 0° = plan +y, clockwise.
    var azimuthDeg: Double?
    /// Downtilt of a directional antenna, degrees below horizontal.
    var tiltDeg: Double?
    var radios: [APRadio]?
    // Phase 3: the planner run that suggested this AP (nil for surveyed or hand-placed APs).
    var planId: String?
    // R3: identifying the AP remotely.
    /// Printed marker label ID (MarkerID): a QR label on or next to the AP, matched in OpManager.
    var markerId: String?
    /// What device detection saw, when the AP came from (or was matched by) a detection.
    var evidence: APEvidence?

    var allPhotos: [String] {
        [photoFile, mountPhotoFile, labelPhotoFile].compactMap { $0 } + (photoFiles ?? [])
    }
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

    // Enterprise fields (optional so older project files still load).
    var notes: String?
    var dimensions: [DimensionLine]?
    /// Scan statistics from the guided scan (rooms, duration, instructions shown).
    var scanStats: ScanStats?
    /// Imported blueprint used as an underlay (blueprint-assisted scan).
    var underlay: BlueprintUnderlay?
    /// Photos, mesh files and measurements captured as evidence during the scan.
    var evidence: [EvidenceItem]?
    /// LiDAR coverage recorded by the last scan.
    var coverage: CoverageGrid?

    // Phase 1: hierarchy and history (optional so older project files still load).
    /// The building this floor belongs to (Site > Building > Floor). Set by SiteHierarchy.migrate.
    var buildingId: String?
    /// Saved versions of this floor, oldest first. Snapshots live in versions/<floorId>/v<n>.json.
    var versions: [ScanVersion]?

    // Phase 2: wiring (optional so older project files still load).
    var closets: [Closet]?
    /// One run per AP on this floor, back to a closet on this or another floor.
    var cableRuns: [CableRun]?

    // Phase 3: planning (optional so older project files still load).
    /// No-AP zones and mounting areas drawn on the plan.
    var zones: [PlanZone]?
    /// Material of the slab under this floor, for signal from the floor below. Nil uses the site default.
    var slabMaterialId: String?
    /// Slab thickness measured on site (core, drawings, or stair-well reveal), metres. Nil: the material's typical thickness.
    var slabThicknessM: Double?
    /// Shift of this floor's plan into the building frame, so it lines up with the floors above and below.
    var alignOffset: Vec2?
    /// Coverage plans made by the auto-planner, newest last.
    var plans: [CoveragePlan]?
    /// Shared cable trays and conduits (Infrastructure). Nil: none.
    var trays: [CableTray]?
    /// Floor alignment rotation about the plan origin, degrees clockwise, applied before `alignOffset`.
    var alignRotationDeg: Double?
    /// How the ceiling height was set: nil (scan), "manual" or "ar_plane_estimate"; and a confidence note.
    var ceilingSource: String?
    var ceilingNote: String?

    // Device detection (optional so older project files still load).
    /// IT and IoT equipment found by the scan or added by hand, with their review status.
    var devices: [DetectedDevice]?
    /// Identifies the coordinate frame the plan is in: it changes when a scan replaces the plan in
    /// a new frame, and stays when a scan lined up with the old plan. The floor's saved ARKit map
    /// (FloorMapStore) is used only while this matches. Nil for floors scanned before it existed.
    var scanFrameId: String?
    /// Scanning mode the floor was last scanned in (Office, Warehouse…). Sets what RF readiness requires.
    var surveyEnvironment: SurveyEnvironment?
    /// RF measurements imported from another survey tool, for calibration in the NMS. Passed through to the export.
    var rfMeasurements: [RFMeasurement]?

    // Scanning a floor in several sessions (FloorSessions; optional so older project files still load).
    /// Sessions that added rooms to this floor, oldest first. Nil: scanned in one go.
    var scanSessions: [ScanSessionRecord]?
    /// Printed doorframe QR labels seen on this floor, used to line later sessions up.
    var anchors: [FloorAnchor]?

    var hasGeometry: Bool { !walls.isEmpty }

    func wall(_ id: String?) -> Wall? {
        guard let id else { return nil }
        return walls.first { $0.id == id }
    }

    /// All plan points, for fitting drawings.
    var allPoints: [Vec2] {
        var out: [Vec2] = walls.flatMap { [$0.start, $0.end] }
        out += obstacles.flatMap { $0.polygon }
        out += rooms.flatMap { $0.polygon }
        out += accessPoints.map { $0.position }
        out += openings.map { $0.center }
        out += (closets ?? []).map { $0.position }
        return out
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

    // Enterprise fields (optional so older project files still load).
    var client: String?
    var address: String?
    var surveyor: String?
    var audit: [AuditEntry]?

    // Phase 1: Site > Building > Floor. `building` above is the pre-1.0 free-text field,
    // kept for older files; SiteHierarchy.migrate turns it into the first Building.
    var buildings: [Building]?
    var contact: String?
    /// Data layout version; see SiteHierarchy.currentSchema.
    var schema: Int?

    // Phase 2 (optional so older project files still load).
    /// Country, bands, channels, power and coverage targets. Nil until first opened; see `rfSettings`.
    var rf: RFSettings?
    /// Exports made from this site, newest last.
    var exportHistory: [ExportRecord]?
    /// Settings completion: archived sites leave the main lists and Needs attention. Nil: active.
    var archivedAt: Date?
    /// Site overrides of app defaults. Nil: use the app's setting.
    var siteDefaults: SiteDefaults?
    var isArchived: Bool { archivedAt != nil }

    /// Units this site shows in, when it overrides the app setting.
    var unitsOverride: UnitSystem? { siteDefaults?.units }

    /// RF settings with the app defaults filled in.
    var rfSettings: RFSettings { rf ?? RFSettings.defaults(country: "US") }

    static func new(name: String) -> SiteProject {
        let now = Date()
        return SiteProject(id: UUID().uuidString, name: name, createdAt: now, updatedAt: now)
    }
}

/// What the guided scan recorded for a floor.
struct ScanStats: Codable, Hashable {
    var rooms: Int
    var durationS: Double
    /// Coaching instructions RoomPlan gave, with counts ("slow_down": 3).
    var instructions: [String: Int]
    /// Share of wall surfaces RoomPlan reported with high confidence (0...1).
    var highConfidenceShare: Double
    /// ScanMode raw value.
    var mode: String? = nil
    /// Share of the target area covered at fair quality or better (0...1).
    var coverage: Double? = nil
    var photos: Int? = nil
}

/// One change to the project, for the audit trail.
struct AuditEntry: Codable, Hashable, Identifiable {
    var id: String
    var at: Date
    var user: String
    var floorId: String?
    /// "wall", "ap", "room", "opening", "floor", "site", "material".
    var objectType: String
    var objectId: String
    var action: String
    var detail: String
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


/// What a site overrides of the app's defaults (Settings). Each nil field falls back to the app.
struct SiteDefaults: Codable, Hashable {
    var units: UnitSystem?
    var apVendor: String?
    var apModel: String?
    var apMountHeightM: Double?
    var apMounting: Mounting?
    var apNamePattern: String?
    var cableType: String?
    /// What the walls are usually made of, confirmed on the Confirm materials screen. Later scans start from it.
    var construction: ConstructionProfile?

    var isEmpty: Bool { self == SiteDefaults() }
}
