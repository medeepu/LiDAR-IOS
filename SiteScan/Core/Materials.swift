import Foundation

/// Wi-Fi bands the model stores attenuation for.
enum WiFiBand: String, CaseIterable, Codable, Identifiable {
    case ghz2_4 = "2.4"
    case ghz5 = "5"
    case ghz6 = "6"

    var id: String { rawValue }
    var label: String { "\(rawValue) GHz" }
    /// Representative centre frequency used for free-space path loss.
    var centreMHz: Double {
        switch self {
        case .ghz2_4: return 2437
        case .ghz5: return 5500
        case .ghz6: return 6500
        }
    }
}

/// One value per band. Encodes as {"2.4": x, "5": y, "6": z} to match the schema.
struct BandValues: Codable, Hashable {
    var ghz2_4: Double
    var ghz5: Double
    var ghz6: Double

    init(_ b24: Double, _ b5: Double, _ b6: Double) {
        ghz2_4 = b24; ghz5 = b5; ghz6 = b6
    }

    static let zero = BandValues(0, 0, 0)

    subscript(band: WiFiBand) -> Double {
        get {
            switch band {
            case .ghz2_4: return ghz2_4
            case .ghz5: return ghz5
            case .ghz6: return ghz6
            }
        }
        set {
            switch band {
            case .ghz2_4: ghz2_4 = newValue
            case .ghz5: ghz5 = newValue
            case .ghz6: ghz6 = newValue
            }
        }
    }

    static func + (a: BandValues, b: BandValues) -> BandValues {
        BandValues(a.ghz2_4 + b.ghz2_4, a.ghz5 + b.ghz5, a.ghz6 + b.ghz6)
    }

    func scaled(_ s: Double) -> BandValues { BandValues(ghz2_4 * s, ghz5 * s, ghz6 * s) }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        ghz2_4 = try c.decode(Double.self, forKey: Key(stringValue: "2.4"))
        ghz5 = try c.decode(Double.self, forKey: Key(stringValue: "5"))
        ghz6 = try c.decode(Double.self, forKey: Key(stringValue: "6"))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(ghz2_4.rounded(toPlaces: 1), forKey: Key(stringValue: "2.4"))
        try c.encode(ghz5.rounded(toPlaces: 1), forKey: Key(stringValue: "5"))
        try c.encode(ghz6.rounded(toPlaces: 1), forKey: Key(stringValue: "6"))
    }
}

enum MaterialUse: String, Codable {
    case wall, door, window, opening, obstacle, slab
}

/// A building material with per-band attenuation for one pass through it.
struct Material: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var use: MaterialUse
    /// dB lost passing once through `referenceThicknessM` of this material.
    var attenuationDb: BandValues
    var referenceThicknessM: Double
    /// Typical thickness, used when a wall's thickness could not be measured.
    var typicalThicknessM: Double
    /// If true, attenuation scales with the wall's measured thickness (clamped 0.5x to 2x).
    var scalesWithThickness: Bool
    /// Plan drawing colour, "#RRGGBB".
    var colorHex: String
    /// Where the numbers came from. Shown in the app and exported.
    var source: String

    /// Effective attenuation for a wall of the given thickness.
    /// GUESS: linear scaling with thickness is a planning simplification, not physics.
    func attenuation(thicknessM: Double?) -> BandValues {
        guard scalesWithThickness, let t = thicknessM, t > 0, referenceThicknessM > 0 else {
            return attenuationDb
        }
        let ratio = min(2.0, max(0.5, t / referenceThicknessM))
        return attenuationDb.scaled(ratio)
    }
}

/// The site's material table. Ships with defaults; the surveyor can edit values per project.
struct MaterialLibrary: Codable, Hashable {
    var materials: [Material]

    func material(_ id: String) -> Material {
        materials.first { $0.id == id } ?? MaterialLibrary.unknown
    }

    func contains(_ id: String) -> Bool { materials.contains { $0.id == id } }

    func materials(for use: MaterialUse) -> [Material] {
        materials.filter { $0.use == use }
    }

    mutating func upsert(_ m: Material) {
        if let i = materials.firstIndex(where: { $0.id == m.id }) { materials[i] = m } else { materials.append(m) }
    }

    static let unknownId = "unknown"

    static let unknown = Material(
        id: unknownId, name: "Unknown (unconfirmed)", use: .wall,
        attenuationDb: BandValues(6, 8, 10), referenceThicknessM: 0.12, typicalThicknessM: 0.12,
        scalesWithThickness: false, colorHex: "#9E9E9E", source: placeholder)

    /// IMPORTANT: these are rough planning values in the range commonly quoted by Wi-Fi
    /// planning tools and vendor design guides. They are NOT lab-measured or sourced per
    /// product. Real loss varies a lot (rebar, moisture, coatings). The calibration walk on
    /// the roadmap exists to replace them with measured values.
    static let placeholder = "Typical planning value (approximate, not lab-verified). Calibrate on site."

    static let defaults = MaterialLibrary(materials: [
        unknown,
        Material(id: "drywall", name: "Drywall / gypsum partition", use: .wall,
                 attenuationDb: BandValues(3, 4, 5), referenceThicknessM: 0.10, typicalThicknessM: 0.10,
                 scalesWithThickness: false, colorHex: "#B0BEC5", source: placeholder),
        Material(id: "cubicle", name: "Cubicle / office partition", use: .wall,
                 attenuationDb: BandValues(1, 2, 2), referenceThicknessM: 0.05, typicalThicknessM: 0.05,
                 scalesWithThickness: false, colorHex: "#CFD8DC", source: placeholder),
        Material(id: "wood_wall", name: "Wooden wall", use: .wall,
                 attenuationDb: BandValues(4, 6, 7), referenceThicknessM: 0.10, typicalThicknessM: 0.10,
                 scalesWithThickness: true, colorHex: "#A1887F", source: placeholder),
        Material(id: "brick", name: "Brick", use: .wall,
                 attenuationDb: BandValues(8, 12, 14), referenceThicknessM: 0.23, typicalThicknessM: 0.23,
                 scalesWithThickness: true, colorHex: "#D84315", source: placeholder),
        Material(id: "block", name: "Concrete block (hollow)", use: .wall,
                 attenuationDb: BandValues(7, 10, 12), referenceThicknessM: 0.20, typicalThicknessM: 0.20,
                 scalesWithThickness: true, colorHex: "#8D6E63", source: placeholder),
        Material(id: "concrete", name: "Concrete (solid / reinforced)", use: .wall,
                 attenuationDb: BandValues(12, 17, 20), referenceThicknessM: 0.20, typicalThicknessM: 0.20,
                 scalesWithThickness: true, colorHex: "#546E7A", source: placeholder),
        Material(id: "glass", name: "Glass (plain)", use: .wall,
                 attenuationDb: BandValues(2, 3, 3), referenceThicknessM: 0.01, typicalThicknessM: 0.012,
                 scalesWithThickness: false, colorHex: "#4FC3F7", source: placeholder),
        Material(id: "glass_coated", name: "Glass (low-E / metal coated)", use: .wall,
                 attenuationDb: BandValues(15, 20, 22), referenceThicknessM: 0.02, typicalThicknessM: 0.024,
                 scalesWithThickness: false, colorHex: "#0277BD", source: placeholder),
        Material(id: "metal", name: "Metal wall / shaft / lift", use: .wall,
                 attenuationDb: BandValues(25, 30, 32), referenceThicknessM: 0.05, typicalThicknessM: 0.05,
                 scalesWithThickness: false, colorHex: "#37474F", source: placeholder),
        Material(id: "door_wood", name: "Wooden door", use: .door,
                 attenuationDb: BandValues(3, 4, 5), referenceThicknessM: 0.04, typicalThicknessM: 0.04,
                 scalesWithThickness: false, colorHex: "#8D6E63", source: placeholder),
        Material(id: "door_glass", name: "Glass door", use: .door,
                 attenuationDb: BandValues(2, 3, 3), referenceThicknessM: 0.01, typicalThicknessM: 0.012,
                 scalesWithThickness: false, colorHex: "#4FC3F7", source: placeholder),
        Material(id: "door_metal", name: "Metal / fire door", use: .door,
                 attenuationDb: BandValues(12, 16, 18), referenceThicknessM: 0.05, typicalThicknessM: 0.05,
                 scalesWithThickness: false, colorHex: "#455A64", source: placeholder),
        Material(id: "window_glass", name: "Window (plain glass)", use: .window,
                 attenuationDb: BandValues(2, 3, 3), referenceThicknessM: 0.01, typicalThicknessM: 0.012,
                 scalesWithThickness: false, colorHex: "#29B6F6", source: placeholder),
        Material(id: "window_coated", name: "Window (low-E / tinted)", use: .window,
                 attenuationDb: BandValues(15, 20, 22), referenceThicknessM: 0.02, typicalThicknessM: 0.024,
                 scalesWithThickness: false, colorHex: "#01579B", source: placeholder),
        Material(id: "air", name: "Open passage (no material)", use: .opening,
                 attenuationDb: .zero, referenceThicknessM: 0, typicalThicknessM: 0,
                 scalesWithThickness: false, colorHex: "#FFFFFF", source: "No material in the opening."),
        Material(id: "furniture_light", name: "Furniture (wood, fabric)", use: .obstacle,
                 attenuationDb: BandValues(2, 3, 3), referenceThicknessM: 0.5, typicalThicknessM: 0.5,
                 scalesWithThickness: false, colorHex: "#BCAAA4", source: placeholder),
        Material(id: "metal_furniture", name: "Metal cabinet / appliance / rack", use: .obstacle,
                 attenuationDb: BandValues(10, 15, 16), referenceThicknessM: 0.6, typicalThicknessM: 0.6,
                 scalesWithThickness: false, colorHex: "#607D8B", source: placeholder),
        Material(id: "slab", name: "Floor slab (concrete)", use: .slab,
                 attenuationDb: BandValues(15, 20, 23), referenceThicknessM: 0.20, typicalThicknessM: 0.20,
                 scalesWithThickness: true, colorHex: "#455A64", source: placeholder),
    ])
}
