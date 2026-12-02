import Foundation

// Scanning modes: what kind of place is being surveyed. The mode changes the scan itself (what
// the coach asks for, which flows are on) and what the floor needs before it is RF ready, not
// only the RF calculation afterwards. It is stored on the floor, so readiness keeps using the
// mode the floor was scanned in.
//
// Cost: none at scan time beyond the prompts the coach already shows.

enum SurveyEnvironment: String, Codable, CaseIterable, Identifiable, Hashable {
    case office
    case warehouse
    case dataCenter = "data_center"
    case hospital
    case campus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .office: return "Office"
        case .warehouse: return "Warehouse"
        case .dataCenter: return "Data center"
        case .hospital: return "Hospital"
        case .campus: return "Campus"
        }
    }

    var subtitle: String {
        switch self {
        case .office: return "Partitions, meeting rooms, ceiling APs and glass walls."
        case .warehouse: return "High ceilings, rack rows, stock levels and large open spaces."
        case .dataCenter: return "Metal racks, containment walls, equipment and restricted areas."
        case .hospital: return "Specialized walls, medical equipment and critical coverage zones."
        case .campus: return "Multiple buildings, repeated layouts and distributed surveyors."
        }
    }

    /// SF Symbol.
    var symbol: String {
        switch self {
        case .office: return "building.2"
        case .warehouse: return "shippingbox"
        case .dataCenter: return "server.rack"
        case .hospital: return "cross.case"
        case .campus: return "graduationcap"
        }
    }

    /// Scan flows to turn on for this mode.
    var focus: Set<ScanFocus> {
        switch self {
        case .office, .campus, .hospital: return Set(ScanFocus.allCases)
        case .warehouse: return [.geometry, .obstacles, .materials, .evidence]
        case .dataCenter: return [.geometry, .obstacles, .materials, .thickness, .evidence]
        }
    }

    /// Extra prompts for the scan coach, shown before the general ones.
    var prompts: [String] {
        switch self {
        case .office:
            return ["Pass glass walls and meeting-room partitions slowly so their edges are seen.",
                    "Look up at each ceiling AP for a moment."]
        case .warehouse:
            return ["In each bay, tilt up to the roof deck so the ceiling height is measured.",
                    "Walk each rack aisle end to end, then set how full the racks are."]
        case .dataCenter:
            return ["Scan along each rack row and the containment walls.",
                    "Mark metal containment and cages as metal."]
        case .hospital:
            return ["Tap a door reveal in imaging and treatment rooms to measure the wall thickness.",
                    "Confirm shielded and lead-lined walls; they block most of the signal."]
        case .campus:
            return ["Check the building and floor before each scan.",
                    "Line up repeated floors with the floor below."]
        }
    }

    var rules: ReadinessRules {
        var r = ReadinessRules()
        switch self {
        case .office:
            break
        case .warehouse:
            r.requireRoomCeilings = true
            r.requireRackFill = true
            r.minRoomCoverage = 0.6
            r.defaultAreaType = "warehouse"
        case .dataCenter:
            r.requireRackFill = true
            r.requireConfirmedObstacles = true
            r.criticalAreaTypes = ["server_room"]
            r.defaultAreaType = "server_room"
        case .hospital:
            r.criticalAreaTypes = ["ward", "clean_room"]
            r.requireMeasuredHeavyWalls = true
        case .campus:
            r.requireBuildingAlignment = true
        }
        return r
    }
}

/// What a scanning mode requires before a floor is RF ready.
struct ReadinessRules: Hashable {
    /// Every room needs its own ceiling height (not the floor's wall height).
    var requireRoomCeilings = false
    /// Racking and shelving need a fill level (it sets their loss).
    var requireRackFill = false
    /// Obstacles need confirmed materials.
    var requireConfirmedObstacles = false
    /// Walls of rooms of these area types need confirmed materials (a suggestion isn't enough).
    var criticalAreaTypes: Set<String> = []
    /// Walls losing 10 dB or more at 5 GHz need a measured thickness.
    var requireMeasuredHeavyWalls = false
    /// The floor must be lined up with its building's other floors.
    var requireBuildingAlignment = false
    /// Below this share of a room scanned at fair quality, the room is incomplete.
    var minRoomCoverage = 0.7
    /// Area type for rooms that have none.
    var defaultAreaType: String?
}
