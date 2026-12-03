import Foundation

// Turns camera classifier labels plus geometry hints into a ranked list of wall
// materials. The output is a SUGGESTION for the surveyor to confirm; the camera
// alone cannot tell painted concrete from painted drywall, so thickness is the
// tie-breaker. All weights here are hand-tuned guesses, not trained.

struct ClassifierLabel: Hashable {
    var identifier: String
    var confidence: Double
}

struct MaterialHints {
    /// Measured (not default) thickness, if any.
    var measuredThicknessM: Double?
    /// The tapped point lies on a RoomPlan window, or LiDAR returned little depth (likely glass).
    var looksLikeGlass: Bool = false
}

enum MaterialSuggester {

    /// Keyword -> material id. Matched against lowercase classifier identifiers.
    /// Covers Apple's built-in Vision taxonomy loosely and the MINC material labels
    /// (brick, glass, metal, painted, stone, tile, wood, wallpaper, mirror, ...) for a custom model.
    static let keywordMap: [(keyword: String, materialId: String, weight: Double)] = [
        ("brick", "brick", 1.0),
        ("concrete", "concrete", 1.0),
        ("cement", "concrete", 0.8),
        ("stone", "concrete", 0.6),
        ("polishedstone", "concrete", 0.6),
        ("cinder", "block", 0.9),
        ("block", "block", 0.5),
        ("glass", "glass", 1.0),
        ("window", "glass", 0.6),
        ("mirror", "glass", 0.5),
        ("metal", "metal", 1.0),
        ("steel", "metal", 0.9),
        ("aluminum", "metal", 0.8),
        ("iron", "metal", 0.7),
        ("elevator", "metal", 0.8),
        ("wood", "wood_wall", 1.0),
        ("plank", "wood_wall", 0.8),
        ("timber", "wood_wall", 0.8),
        ("plywood", "wood_wall", 0.8),
        ("drywall", "drywall", 1.0),
        ("plaster", "drywall", 0.6),
        ("painted", "drywall", 0.4),
        ("wallpaper", "drywall", 0.4),
        ("wall", "drywall", 0.2),
        ("partition", "cubicle", 0.6),
        ("cubicle", "cubicle", 1.0),
        ("fabric", "cubicle", 0.4),
    ]

    /// `prior` adds starting weights (material id, weight, reason), e.g. the building's typical construction.
    static func suggest(labels: [ClassifierLabel], hints: MaterialHints, library: MaterialLibrary,
                        prior: [(String, Double, String)] = []) -> [MaterialGuess] {
        var score: [String: Double] = [:]
        var reasons: [String: [String]] = [:]

        func add(_ id: String, _ s: Double, _ why: String) {
            guard library.contains(id), s > 0 else { return }
            score[id, default: 0] += s
            reasons[id, default: []].append(why)
        }

        // 0. Starting weights.
        for (id, w, why) in prior { add(id, w, why) }

        // 1. Camera labels.
        for label in labels where label.confidence >= 0.05 {
            let ident = label.identifier.lowercased()
            for entry in keywordMap where ident.contains(entry.keyword) {
                add(entry.materialId, label.confidence * entry.weight,
                    "camera: \(label.identifier) \(Int(label.confidence * 100))%")
                break // one material per label
            }
        }

        // 2. Glass hint from geometry / depth.
        if hints.looksLikeGlass {
            add("glass", 0.5, "window surface or weak LiDAR return")
        }

        // 3. Thickness tie-breaker.
        if let t = hints.measuredThicknessM {
            let tcm = Int((t * 100).rounded())
            if t >= 0.18 {
                add("concrete", 0.35, "thick wall (\(tcm) cm)")
                add("brick_double", 0.3, "thick wall (\(tcm) cm)")
                add("block", 0.25, "thick wall (\(tcm) cm)")
                // Painted thick walls are rarely drywall.
                if score["drywall"] != nil { score["drywall"]! *= 0.4 }
            } else if t <= 0.14 {
                add("drywall", 0.35, "thin wall (\(tcm) cm)")
                if t <= 0.07 { add("cubicle", 0.2, "very thin (\(tcm) cm)") }
                if score["concrete"] != nil { score["concrete"]! *= 0.5 }
            } else {
                add("block", 0.15, "medium wall (\(tcm) cm)")
                add("brick", 0.15, "medium wall (\(tcm) cm)")
            }
        }

        let total = score.values.reduce(0, +)
        guard total > 0 else { return [] }
        return score
            .map { MaterialGuess(materialId: $0.key, score: ($0.value / total).rounded(toPlaces: 2),
                                 reason: (reasons[$0.key] ?? []).joined(separator: "; ")) }
            .sorted { $0.score > $1.score }
            .prefix(4)
            .map { $0 }
    }

    /// Material guess for a RoomPlan object category. GUESS: appliances are mostly metal.
    static func obstacleMaterial(forCategory category: String) -> String {
        switch category.lowercased() {
        case "server_rack": return "server_rack"
        case "refrigerator": return "refrigerator"
        case "stove", "oven", "dishwasher", "washerdryer", "television", "metal_cabinet":
            return "metal_furniture"
        case "bookshelf", "storage": return "bookshelf"
        default:
            return "furniture_light"
        }
    }
}
