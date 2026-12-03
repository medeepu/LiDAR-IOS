import Foundation

// Composite walls: a wall built from layers (gypsum, insulation and metal studs, gypsum), each
// losing signal in its own way. LiDAR sees only the faces, so an assembly is a construction
// profile the surveyor confirms, and a wall with one is treated as a confirmed material.
//
// The loss of an assembly is the sum of its layers' losses per band: a per-centimetre part
// for bulk materials and a fixed part for things whose loss doesn't grow with thickness (a stud
// grid, a foil barrier, a metal coating on glass).
//
// GUESS: the layer values are typical planning numbers drawn from the same sources as the
// material catalogue (ITU-R P.2040 where it has a class, published measurements otherwise).
// They are a starting point, not a measurement of this building.
//
// Cost: a sum over a handful of layers, where a wall's loss is read.

struct LayerKind: Hashable, Identifiable {
    var id: String
    var name: String
    /// dB per centimetre of thickness.
    var perCmDb: BandValues
    /// dB regardless of thickness.
    var fixedDb: BandValues
    var colorHex: String
    /// Drawing hint for the cross-section: "solid", "zigzag" (insulation), "studs", "hatch".
    var pattern: String
    /// Typical thickness, metres.
    var typicalM: Double

    func loss(thicknessM t: Double) -> BandValues {
        let cm = max(0, t) * 100
        return BandValues(perCmDb.ghz2_4 * cm + fixedDb.ghz2_4, perCmDb.ghz5 * cm + fixedDb.ghz5, perCmDb.ghz6 * cm + fixedDb.ghz6)
    }

    static let all: [LayerKind] = [
        LayerKind(id: "gypsum", name: "Gypsum board", perCmDb: BandValues(0.3, 0.45, 0.5), fixedDb: .zero,
                  colorHex: "#CDD5E0", pattern: "solid", typicalM: 0.0125),
        LayerKind(id: "mineral_wool", name: "Mineral wool insulation", perCmDb: BandValues(0.02, 0.04, 0.05), fixedDb: .zero,
                  colorHex: "#8A6F2A", pattern: "zigzag", typicalM: 0.075),
        LayerKind(id: "metal_studs", name: "Metal stud frame", perCmDb: .zero, fixedDb: BandValues(1.0, 2.0, 2.5),
                  colorHex: "#6B7A90", pattern: "studs", typicalM: 0.0),
        LayerKind(id: "timber_studs", name: "Timber stud frame", perCmDb: .zero, fixedDb: BandValues(0.3, 0.6, 0.7),
                  colorHex: "#9C7A54", pattern: "studs", typicalM: 0.0),
        LayerKind(id: "air_gap", name: "Air gap or cavity", perCmDb: .zero, fixedDb: .zero,
                  colorHex: "#2A3340", pattern: "solid", typicalM: 0.05),
        LayerKind(id: "plaster", name: "Plaster or render", perCmDb: BandValues(0.3, 0.5, 0.6), fixedDb: .zero,
                  colorHex: "#D9CBB4", pattern: "solid", typicalM: 0.015),
        LayerKind(id: "brick", name: "Clay brick", perCmDb: BandValues(0.35, 0.6, 0.7), fixedDb: .zero,
                  colorHex: "#B5553C", pattern: "hatch", typicalM: 0.1),
        LayerKind(id: "concrete_block", name: "Concrete block (hollow)", perCmDb: BandValues(0.4, 0.7, 0.85), fixedDb: .zero,
                  colorHex: "#8F959C", pattern: "hatch", typicalM: 0.14),
        LayerKind(id: "concrete", name: "Concrete (reinforced)", perCmDb: BandValues(0.6, 1.1, 1.3), fixedDb: BandValues(1, 2, 2.5),
                  colorHex: "#7D8288", pattern: "hatch", typicalM: 0.2),
        LayerKind(id: "timber", name: "Timber or wood panel", perCmDb: BandValues(0.25, 0.45, 0.55), fixedDb: .zero,
                  colorHex: "#A47B4F", pattern: "solid", typicalM: 0.02),
        LayerKind(id: "glass", name: "Glass (clear)", perCmDb: BandValues(2.5, 4, 4.5), fixedDb: .zero,
                  colorHex: "#9FD3E6", pattern: "solid", typicalM: 0.006),
        LayerKind(id: "low_e_coating", name: "Low-E or metallised coating", perCmDb: .zero, fixedDb: BandValues(12, 22, 24),
                  colorHex: "#5BA3B8", pattern: "solid", typicalM: 0.0),
        LayerKind(id: "foil_barrier", name: "Foil vapour barrier", perCmDb: .zero, fixedDb: BandValues(15, 20, 22),
                  colorHex: "#B8C0C8", pattern: "solid", typicalM: 0.0),
        LayerKind(id: "lead_lining", name: "Lead lining (radiation shielding)", perCmDb: .zero, fixedDb: BandValues(40, 40, 40),
                  colorHex: "#4A4F57", pattern: "solid", typicalM: 0.002),
        LayerKind(id: "sheet_metal", name: "Sheet metal", perCmDb: .zero, fixedDb: BandValues(25, 30, 32),
                  colorHex: "#7A8796", pattern: "solid", typicalM: 0.001),
    ]

    static func kind(_ id: String) -> LayerKind? { all.first { $0.id == id } }
}

struct WallLayer: Codable, Hashable {
    /// LayerKind id.
    var kind: String
    var thicknessM: Double
}

struct WallAssembly: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// Outside face first.
    var layers: [WallLayer]
    /// The library material closest to it, for drawing colours and readers that know only materials.
    var materialId: String
    var builtIn: Bool? = nil

    var totalThicknessM: Double { layers.reduce(0) { $0 + $1.thicknessM } }

    func layerLoss(_ l: WallLayer) -> BandValues {
        LayerKind.kind(l.kind)?.loss(thicknessM: l.thicknessM) ?? .zero
    }

    var attenuation: BandValues {
        layers.reduce(BandValues.zero) { acc, l in
            let x = layerLoss(l)
            return BandValues((acc.ghz2_4 + x.ghz2_4).rounded(toPlaces: 1), (acc.ghz5 + x.ghz5).rounded(toPlaces: 1),
                              (acc.ghz6 + x.ghz6).rounded(toPlaces: 1))
        }
    }

    /// Readable list: "Gypsum board 12.5 mm · Mineral wool 75 mm · …".
    var summary: String {
        layers.map { l in
            let n = LayerKind.kind(l.kind)?.name ?? l.kind
            return l.thicknessM > 0 ? "\(n) \(Int((l.thicknessM * 1000).rounded())) mm" : n
        }.joined(separator: " · ")
    }

    static let builtIns: [WallAssembly] = [
        WallAssembly(id: "asm_metal_stud_insulated", name: "Metal-stud partition, insulated",
                     layers: [WallLayer(kind: "gypsum", thicknessM: 0.0125), WallLayer(kind: "mineral_wool", thicknessM: 0.0375),
                              WallLayer(kind: "metal_studs", thicknessM: 0.0), WallLayer(kind: "mineral_wool", thicknessM: 0.0375),
                              WallLayer(kind: "gypsum", thicknessM: 0.0125)],
                     materialId: "drywall_metal_stud", builtIn: true),
        WallAssembly(id: "asm_double_gypsum", name: "Double-layer gypsum partition (fire-rated)",
                     layers: [WallLayer(kind: "gypsum", thicknessM: 0.025), WallLayer(kind: "mineral_wool", thicknessM: 0.075),
                              WallLayer(kind: "metal_studs", thicknessM: 0.0), WallLayer(kind: "gypsum", thicknessM: 0.025)],
                     materialId: "drywall_stud_150", builtIn: true),
        WallAssembly(id: "asm_timber_stud", name: "Timber-stud partition",
                     layers: [WallLayer(kind: "gypsum", thicknessM: 0.0125), WallLayer(kind: "air_gap", thicknessM: 0.075),
                              WallLayer(kind: "timber_studs", thicknessM: 0.0), WallLayer(kind: "gypsum", thicknessM: 0.0125)],
                     materialId: "drywall_stud_100", builtIn: true),
        WallAssembly(id: "asm_brick_cavity", name: "Brick cavity wall, plastered",
                     layers: [WallLayer(kind: "brick", thicknessM: 0.1), WallLayer(kind: "air_gap", thicknessM: 0.05),
                              WallLayer(kind: "concrete_block", thicknessM: 0.1), WallLayer(kind: "plaster", thicknessM: 0.015)],
                     materialId: "brick_faced_block", builtIn: true),
        WallAssembly(id: "asm_block_plastered", name: "Concrete block, plastered both sides",
                     layers: [WallLayer(kind: "plaster", thicknessM: 0.015), WallLayer(kind: "concrete_block", thicknessM: 0.14),
                              WallLayer(kind: "plaster", thicknessM: 0.015)],
                     materialId: "block", builtIn: true),
        WallAssembly(id: "asm_shielded", name: "Shielded partition (lead-lined, imaging rooms)",
                     layers: [WallLayer(kind: "gypsum", thicknessM: 0.0125), WallLayer(kind: "lead_lining", thicknessM: 0.002),
                              WallLayer(kind: "metal_studs", thicknessM: 0.0), WallLayer(kind: "mineral_wool", thicknessM: 0.075),
                              WallLayer(kind: "gypsum", thicknessM: 0.0125)],
                     materialId: "metal", builtIn: true),
        WallAssembly(id: "asm_double_glazing_lowe", name: "Double glazing, low-E",
                     layers: [WallLayer(kind: "glass", thicknessM: 0.006), WallLayer(kind: "low_e_coating", thicknessM: 0.0),
                              WallLayer(kind: "air_gap", thicknessM: 0.016), WallLayer(kind: "glass", thicknessM: 0.006)],
                     materialId: "glass", builtIn: true),
    ]
}

extension MaterialLibrary {
    /// Built-in assemblies plus the site's own (same id: the site's wins).
    var allAssemblies: [WallAssembly] {
        let own = assemblies ?? []
        return own + WallAssembly.builtIns.filter { b in !own.contains { $0.id == b.id } }
    }

    func assembly(_ id: String?) -> WallAssembly? {
        guard let id else { return nil }
        return allAssemblies.first { $0.id == id }
    }

    /// A wall's loss per pass: its assembly's layers when it has one, else its material at its thickness.
    func wallLoss(_ w: Wall) -> BandValues {
        if let a = assembly(w.assemblyId) { return a.attenuation }
        return material(w.materialId).attenuation(thicknessM: w.thicknessM)
    }
}

enum WallAssemblies {
    /// Gives the wall an assembly: its material becomes confirmed (the surveyor chose the
    /// construction), and an unmeasured wall takes the assembly's thickness.
    static func apply(_ a: WallAssembly, to w: inout Wall) {
        w.assemblyId = a.id
        w.materialId = a.materialId
        w.materialSource = .confirmed
        w.materialConfidence = 1
        if w.thicknessSource == .materialDefault, a.totalThicknessM > 0 {
            w.thicknessM = a.totalThicknessM
            w.thicknessSource = .manual
            w.thicknessConfidence = 0.9
        }
    }

    static func clear(_ w: inout Wall) { w.assemblyId = nil }

    /// A warning when the measured thickness and the assembly disagree by more than a quarter.
    static func mismatch(_ w: Wall, _ a: WallAssembly) -> String? {
        guard w.thicknessSource == .twoSided || w.thicknessSource == .reveal, a.totalThicknessM > 0 else { return nil }
        let r = w.thicknessM / a.totalThicknessM
        guard r < 0.75 || r > 1.25 else { return nil }
        return "Measured \(Int((w.thicknessM * 1000).rounded())) mm, but this assembly is \(Int((a.totalThicknessM * 1000).rounded())) mm. Check the layers."
    }
}
