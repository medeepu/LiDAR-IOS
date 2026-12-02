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
    /// Catalog grouping (MaterialCategory raw value). Optional so older saved projects still load.
    var category: String? = nil
    /// ITU-R P.2040 material class used for band scaling and the physics reference value.
    var ituClass: ITUMaterialClass? = nil
    /// Keys into MaterialReferences.all.
    var references: [String]? = nil
    /// A published measurement to compare against, if one exists.
    var measuredNote: String? = nil
    /// True for materials the surveyor or their organisation added (not in the built-in catalog).
    var custom: Bool? = nil

    var categoryValue: MaterialCategory { category.flatMap(MaterialCategory.init(rawValue:)) ?? .other }

    /// ITU-R P.2040 slab-model loss at the typical thickness (a physics reference, not the planning value).
    var ituReferenceDb: BandValues? {
        guard let c = ituClass, typicalThicknessM > 0 else { return nil }
        return ITUP2040.slabLoss(c, thicknessM: typicalThicknessM)
    }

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
    /// The site's own composite wall assemblies (WallAssembly). Optional so older files still load.
    var assemblies: [WallAssembly]? = nil

    func material(_ id: String) -> Material {
        materials.first { $0.id == id } ?? MaterialLibrary.unknown
    }

    func contains(_ id: String) -> Bool { materials.contains { $0.id == id } }

    func materials(for use: MaterialUse) -> [Material] {
        materials.filter { $0.use == use }
    }

    mutating func remove(_ id: String) { materials.removeAll { $0.id == id } }

    mutating func upsert(_ m: Material) {
        if let i = materials.firstIndex(where: { $0.id == m.id }) { materials[i] = m } else { materials.append(m) }
    }

    static let unknownId = "unknown"

    static let unknown = Material(
        id: unknownId, name: "Unknown (unconfirmed)", use: .wall,
        attenuationDb: BandValues(6, 8, 10), referenceThicknessM: 0.12, typicalThicknessM: 0.12,
        scalesWithThickness: false, colorHex: "#8A8A8E",
        source: "Neutral guess for an unidentified interior wall, between drywall and block.",
        category: MaterialCategory.other.rawValue, references: ["IND"])

    static let placeholder = "Planning value. Calibrate on site for best accuracy."

    /// The built-in catalog (see MaterialCatalog.swift and docs/materials.md).
    static let defaults = MaterialLibrary(materials: [unknown] + MaterialCatalog.all + MaterialCatalog.extended)

    /// Adds catalog materials a saved project doesn't have yet (older projects had a short list).
    mutating func mergeMissingDefaults() {
        let have = Set(materials.map { $0.id })
        for m in MaterialLibrary.defaults.materials where !have.contains(m.id) { materials.append(m) }
        // Fill catalog metadata on old copies of built-in materials, keeping the user's dB values.
        for i in materials.indices where materials[i].category == nil {
            if let d = MaterialLibrary.defaults.materials.first(where: { $0.id == materials[i].id }) {
                materials[i].category = d.category
                materials[i].ituClass = d.ituClass
                materials[i].references = d.references
                materials[i].measuredNote = d.measuredNote
            }
        }
    }
}
