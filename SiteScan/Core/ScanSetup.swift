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
    /// Scanning mode (Office, Warehouse…). Optional so older saved setups still load; nil is Office.
    var environment: SurveyEnvironment?

    static func defaults(for mode: ScanMode) -> ScanSetup {
        switch mode {
        case .fromScratch: return ScanSetup(mode: mode, focus: Set(ScanFocus.allCases))
        case .blueprintAssisted: return ScanSetup(mode: mode, focus: [.materials, .thickness, .obstacles, .evidence])
        }
    }

    /// Prompts for the HUD, in the order they matter.
    var prompts: [String] {
        (environment?.prompts ?? []) + ScanFocus.allCases.filter { focus.contains($0) }.map { $0.hint }
    }

    /// The setup for a scanning mode: its flows, keeping the scan mode.
    func with(environment env: SurveyEnvironment) -> ScanSetup {
        var s = self
        s.environment = env
        s.focus = mode == .blueprintAssisted ? env.focus.subtracting([.geometry]) : env.focus
        return s
    }
}

/// Keeps what the surveyor already knew when a floor is scanned again (or scanned over a
/// blueprint after an earlier scan): each new wall that lies on an old wall takes the old
/// wall's confirmed material and measured thickness, unless the new scan measured better.
enum ScanMerge {
    struct Result: Hashable { var materials = 0; var thickness = 0; var matched = 0 }

    /// The old wall a new wall lies on: nearly parallel, close to its line and overlapping most of its length.
    static func match(_ n: Wall, in old: [Wall]) -> Wall? {
        var best: (Wall, Double)?
        for o in old {
            let od = o.segment.direction, nd = n.segment.direction
            guard abs(od.dot(nd)) > 0.97, o.length > 0.05, n.length > 0.05 else { continue }
            let off = abs(o.segment.signedLineDistance(to: n.segment.midpoint))
            guard off <= max(0.35, (o.thicknessM + n.thicknessM) / 2 + 0.1) else { continue }
            // Overlap of n projected onto o.
            let t0 = (n.start - o.start).dot(od), t1 = (n.end - o.start).dot(od)
            let lo = max(0, min(t0, t1)), hi = min(o.length, max(t0, t1))
            guard hi - lo >= 0.5 * min(o.length, n.length) else { continue }
            if best == nil || off < best!.1 { best = (o, off) }
        }
        return best?.0
    }

    @discardableResult
    static func carryOver(from old: [Wall], into walls: inout [Wall], library: MaterialLibrary) -> Result {
        var r = Result()
        guard !old.isEmpty else { return r }
        for i in walls.indices {
            guard let o = match(walls[i], in: old) else { continue }
            r.matched += 1
            let n = walls[i]
            let takeMaterial = o.materialId != MaterialLibrary.unknownId
                && (n.materialSource == .none || n.materialId == MaterialLibrary.unknownId
                    || (n.materialSource == .suggested && o.materialSource == .confirmed))
            if takeMaterial {
                walls[i].materialId = o.materialId
                walls[i].materialSource = o.materialSource
                walls[i].materialConfidence = o.materialConfidence
                walls[i].materialGuesses = o.materialGuesses
                r.materials += 1
            }
            if n.thicknessSource == .materialDefault {
                if o.thicknessSource != .materialDefault {
                    walls[i].thicknessM = o.thicknessM
                    walls[i].thicknessSource = o.thicknessSource
                    walls[i].thicknessConfidence = o.thicknessConfidence
                    r.thickness += 1
                } else if takeMaterial {
                    walls[i].thicknessM = library.material(walls[i].materialId).typicalThicknessM
                }
            }
            if walls[i].notes == nil { walls[i].notes = o.notes }
            if walls[i].tags == nil { walls[i].tags = o.tags }
        }
        return r
    }
}
