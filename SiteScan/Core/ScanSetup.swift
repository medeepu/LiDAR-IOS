import Foundation

// How a new scan is set up: from scratch, or over an imported blueprint.

enum ScanMode: String, Codable, CaseIterable, Identifiable {
    /// No drawing: the scan builds the floor plan (walls, doors, windows, rooms, objects).
    case fromScratch = "from_scratch"
    /// A blueprint is imported, scaled and aligned. The scan still captures geometry, but the
    /// guidance focuses on what the drawing doesn't have: materials, thickness and obstacles.
    case blueprintAssisted = "blueprint_assisted"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fromScratch: return "Scan from scratch"
        case .blueprintAssisted: return "Scan over a blueprint"
        }
    }
    var subtitle: String {
        switch self {
        case .fromScratch: return "No drawing. LiDAR builds the plan room by room: walls, doors, windows, rooms and objects."
        case .blueprintAssisted: return "Import a PDF or image, scale and align it, then scan for materials, wall thickness and obstacles while the drawing shows where you are."
        }
    }
}

/// What the surveyor wants out of the scan. Drives the checklist and the HUD prompts.
enum ScanFocus: String, Codable, CaseIterable, Identifiable, Hashable {
    case geometry, materials, thickness, obstacles, evidence
    var id: String { rawValue }
    var title: String {
        switch self {
        case .geometry: return "Walls & rooms"
        case .materials: return "Materials"
        case .thickness: return "Wall thickness"
        case .obstacles: return "Objects & obstacles"
        case .evidence: return "Photo evidence"
        }
    }
    var symbol: String {
        switch self {
        case .geometry: return "square.split.2x2"
        case .materials: return "square.stack.3d.up"
        case .thickness: return "ruler"
        case .obstacles: return "cabinet"
        case .evidence: return "camera"
        }
    }
    var hint: String {
        switch self {
        case .geometry: return "Sweep every wall top to bottom and close each room."
        case .materials: return "Hold the camera on each wall for a second so a photo is taken for its material."
        case .thickness: return "Look straight through each door frame from both sides; the jamb depth is the wall thickness."
        case .obstacles: return "Walk around large objects (racks, shelving, fridges) so their true shape is captured."
        case .evidence: return "Photos are taken automatically per wall and object. Tap the shutter for anything else."
        }
    }
}

struct ScanSetup: Codable, Hashable {
    var mode: ScanMode = .fromScratch
    var focus: Set<ScanFocus> = Set(ScanFocus.allCases)

    static func defaults(for mode: ScanMode) -> ScanSetup {
        switch mode {
        case .fromScratch: return ScanSetup(mode: mode, focus: Set(ScanFocus.allCases))
        case .blueprintAssisted: return ScanSetup(mode: mode, focus: [.materials, .thickness, .obstacles, .evidence])
        }
    }

    /// Prompts for the HUD, in the order they matter.
    var prompts: [String] { ScanFocus.allCases.filter { focus.contains($0) }.map { $0.hint } }
}
