import Foundation

// The built-in material catalog.
//
// Method (see docs/materials.md for the full write-up and sources):
//  1. Each material has a 5 GHz planning value per pass, anchored where possible on what
//     planning tools ship as defaults (Hamina's documented 5 GHz defaults, Ekahau defaults as
//     reported by practitioners) and on the 3GPP TR 38.901 penetration-loss models; otherwise
//     on the range commonly used across vendor design guides (marked IND).
//  2. 2.4 GHz and 6 GHz are derived from the 5 GHz value with the frequency curve of the
//     material's ITU-R P.2040 class at its typical thickness (the approach Hamina documents).
//     Materials without an ITU class use a stated generic curve.
//  3. Each material also shows the raw ITU-R P.2040 slab-model loss (ituReferenceDb) and,
//     where one exists, a published measurement (NIST IR 6055), so the spread is visible.
// Planning values are deliberately below the solid-slab physics for real walls (studs, voids,
// cavities); that is how planning tools tune them too.

enum MaterialCategory: String, CaseIterable, Codable, Identifiable {
    case gypsum, concrete, masonry, wood, glass, metal, door, window, opening, floorCeiling = "floor_ceiling",
         industrial, healthcare, transport, object, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .gypsum: return "Gypsum & boards"
        case .concrete: return "Concrete"
        case .masonry: return "Brick & stone"
        case .wood: return "Wood"
        case .glass: return "Glass"
        case .metal: return "Metal & shielding"
        case .door: return "Doors"
        case .window: return "Windows"
        case .opening: return "Openings"
        case .floorCeiling: return "Floors, ceilings & roofs"
        case .industrial: return "Industrial & warehouse"
        case .healthcare: return "Healthcare & labs"
        case .transport: return "Lifts, stairs & shafts"
        case .object: return "Objects & clutter"
        case .other: return "Other"
        }
    }

    var symbol: String {
        switch self {
        case .gypsum: return "square.split.1x2"
        case .concrete: return "square.stack.3d.down.forward.fill"
        case .masonry: return "square.grid.3x3.fill"
        case .wood: return "tree"
        case .glass: return "square.on.square.dashed"
        case .metal: return "shield.lefthalf.filled"
        case .door: return "door.left.hand.closed"
        case .window: return "window.casement"
        case .opening: return "rectangle.portrait.arrowtriangle.2.outward"
        case .floorCeiling: return "square.3.layers.3d.down.right"
        case .industrial: return "shippingbox.fill"
        case .healthcare: return "cross.case.fill"
        case .transport: return "arrow.up.arrow.down.square"
        case .object: return "cabinet"
        case .other: return "questionmark.square.dashed"
        }
    }
}

enum MaterialReferences {
    static let all: [String: String] = [
        "ITU": "ITU-R P.2040-3 (08/2023), Effects of building materials and structures on radiowave propagation above about 100 MHz. Table 3 material properties; single-slab transmission model.",
        "3GPP": "3GPP TR 38.901 v17, Table 7.4.3-1, O2I building penetration loss: standard glass 2+0.2f, IRR glass 23+0.3f, concrete 5+4f, wood 4.85+0.12f dB (f in GHz).",
        "NIST": "NIST IR 6055 (W. Stone, 1997), Electromagnetic Signal Attenuation in Construction Materials. Lab measurements, as tabulated per Wi-Fi channel by Wi-Fi Vitae (2021).",
        "HAM": "Hamina Network Planner documentation, Walls: default 5 GHz values (drywall 3 dB, drywall heavy 5 dB, brick 5 dB, concrete 15 dB, wooden door 5 dB); other bands scaled by an ITU-based material curve.",
        "EKA": "Ekahau AI Pro defaults as reported in practitioner write-ups (e.g. Ahfibit, Wall Calibration, 2023): dry wall about 3 dB, interior glass 1 dB on all bands.",
        "IND": "Industry-typical planning value: within the range commonly used across vendor design guides and planning-tool libraries. Not tied to a single published source; calibrate on site.",
    ]
}

enum MaterialCatalog {

    /// Builds a material from a 5 GHz anchor, scaling to 2.4/6 GHz with the ITU curve (or a generic curve).
    static func make(_ id: String, _ name: String, _ use: MaterialUse, _ cat: MaterialCategory,
                             at5 a5: Double, thickness t: Double, itu: ITUMaterialClass?,
                             scales: Bool = false, color: String, refs: [String],
                             generic: (Double, Double)? = nil, measured: String? = nil) -> Material {
        let ratios: (Double, Double)
        let curve: String
        if let g = generic {
            ratios = g
            curve = "generic curve (2.4 GHz x\(String(format: "%.2f", g.0)), 6 GHz x\(String(format: "%.2f", g.1)))"
        } else if let c = itu {
            ratios = ITUP2040.bandRatios(c, thicknessM: t)
            curve = "ITU-R P.2040 \(c.label.lowercased()) curve at \(Int((t * 100).rounded())) cm"
        } else {
            ratios = (1, 1)
            curve = "flat across bands"
        }
        func r(_ v: Double) -> Double { (v * 2).rounded() / 2 }   // nearest 0.5 dB
        let source = "5 GHz: \(refs.joined(separator: ", ")). 2.4 and 6 GHz: \(curve)."
        return Material(id: id, name: name, use: use,
                        attenuationDb: BandValues(r(a5 * ratios.0), r(a5), r(a5 * ratios.1)),
                        referenceThicknessM: t, typicalThicknessM: t, scalesWithThickness: scales,
                        colorHex: color, source: source, category: cat.rawValue, ituClass: itu,
                        references: refs + (itu != nil && generic == nil ? ["ITU"] : []), measuredNote: measured)
    }

    // Generic curves for materials ITU-R P.2040 doesn't cover. GUESS, stated in each entry.
    private static let waterLike = (0.65, 1.1)   // water-bearing (people, plants, tanks): loss rises with frequency
    private static let flat = (1.0, 1.0)         // metal and shielding: opaque at all Wi-Fi bands

    static let all: [Material] = [
        // MARK: Gypsum & boards
        make("drywall", "Drywall, single layer on studs", .wall, .gypsum, at5: 3, thickness: 0.025, itu: .plasterboard,
             color: "#A7B4BE", refs: ["HAM", "EKA"], measured: "NIST: drywall panel about 1 dB at 2.4/5/6 GHz"),
        make("drywall_heavy", "Drywall, double layer / heavy", .wall, .gypsum, at5: 5, thickness: 0.05, itu: .plasterboard,
             color: "#8FA0AD", refs: ["HAM"]),
        make("drywall_insulated", "Drywall with insulation (acoustic)", .wall, .gypsum, at5: 6, thickness: 0.05, itu: .plasterboard,
             color: "#7F919F", refs: ["IND"]),
        make("drywall_foil", "Drywall with foil-backed insulation", .wall, .gypsum, at5: 20, thickness: 0.05, itu: nil,
             color: "#6C7A86", refs: ["IND"], generic: flat),
        make("gypsum_block", "Gypsum block wall", .wall, .gypsum, at5: 6, thickness: 0.08, itu: .plasterboard,
             scales: true, color: "#B9C3CB", refs: ["IND"]),
        make("plaster_lath", "Plaster on metal lath (older buildings)", .wall, .gypsum, at5: 12, thickness: 0.03, itu: nil,
             color: "#9AA3A9", refs: ["IND"], generic: flat),
        make("cubicle", "Cubicle / office partition (fabric)", .wall, .gypsum, at5: 2, thickness: 0.05, itu: .chipboard,
             color: "#C9CED3", refs: ["IND"]),

        // MARK: Concrete
        make("concrete_100", "Concrete, 10 cm", .wall, .concrete, at5: 10, thickness: 0.10, itu: .concrete, scales: true,
             color: "#6E7C86", refs: ["IND"], measured: "NIST: concrete 102 mm, 15 / 22 / 25 dB (2.4 / 5 / 6 GHz)"),
        make("concrete", "Concrete, 20 cm", .wall, .concrete, at5: 15, thickness: 0.20, itu: .concrete, scales: true,
             color: "#56646E", refs: ["HAM"], measured: "NIST: concrete 203 mm, 29 / 48 / 54 dB"),
        make("concrete_300", "Concrete, 30 cm or more", .wall, .concrete, at5: 22, thickness: 0.30, itu: .concrete, scales: true,
             color: "#46525B", refs: ["IND"]),
        make("concrete_reinforced", "Reinforced concrete, 20 cm", .wall, .concrete, at5: 20, thickness: 0.20, itu: .concrete,
             scales: true, color: "#3D4850", refs: ["IND", "3GPP"], measured: "NIST: reinforced concrete 203 mm, 31 / 55 / 63 dB"),
        make("concrete_precast", "Precast concrete panel", .wall, .concrete, at5: 15, thickness: 0.15, itu: .concrete, scales: true,
             color: "#5E6B74", refs: ["IND"]),
        make("block", "Concrete block (CMU, hollow)", .wall, .concrete, at5: 10, thickness: 0.20, itu: .concrete, scales: true,
             color: "#7D6A5E", refs: ["IND"], measured: "NIST: masonry block 11 / 15 / 16 dB"),
        make("block_filled", "Concrete block, grout-filled", .wall, .concrete, at5: 15, thickness: 0.20, itu: .concrete, scales: true,
             color: "#6B5A4F", refs: ["IND"]),
        make("aac_block", "Aerated concrete block (AAC)", .wall, .concrete, at5: 8, thickness: 0.20, itu: .concrete, scales: true,
             color: "#968A80", refs: ["IND"]),

        // MARK: Brick & stone
        make("brick", "Brick, single leaf (11 cm)", .wall, .masonry, at5: 5, thickness: 0.11, itu: .brick, scales: true,
             color: "#C0573E", refs: ["HAM"], measured: "NIST: brick 6 / 15 / 15 dB"),
        make("brick_double", "Brick, double leaf (23 cm)", .wall, .masonry, at5: 10, thickness: 0.23, itu: .brick, scales: true,
             color: "#A3442E", refs: ["IND"]),
        make("brick_faced_concrete", "Brick-faced concrete", .wall, .masonry, at5: 20, thickness: 0.30, itu: .concrete, scales: true,
             color: "#8C3B2A", refs: ["IND"], measured: "NIST: brick-faced concrete 18 / 41 / 48 dB"),
        make("brick_faced_block", "Brick-faced masonry block", .wall, .masonry, at5: 14, thickness: 0.30, itu: .brick, scales: true,
             color: "#94503D", refs: ["IND"], measured: "NIST: brick-faced masonry block 10 / 32 / 43 dB"),
        make("stone", "Natural stone wall", .wall, .masonry, at5: 18, thickness: 0.40, itu: .marble, scales: true,
             color: "#8B8378", refs: ["IND"]),
        make("marble", "Marble / stone cladding", .wall, .masonry, at5: 6, thickness: 0.03, itu: .marble,
             color: "#C8C2B8", refs: ["IND"]),
        make("tile_wall", "Tiled wall (bathroom, on block)", .wall, .masonry, at5: 10, thickness: 0.12, itu: .brick,
             color: "#B3A99A", refs: ["IND"]),

        // MARK: Wood
        make("wood_wall", "Wooden wall / stud partition", .wall, .wood, at5: 4, thickness: 0.10, itu: .wood, scales: true,
             color: "#A0785A", refs: ["IND", "3GPP"]),
        make("wood_solid", "Solid timber / log wall", .wall, .wood, at5: 8, thickness: 0.20, itu: .wood, scales: true,
             color: "#7E5A3F", refs: ["IND"], measured: "NIST: dry lumber 38 mm, 3 / 4 / 4 dB"),
        make("plywood", "Plywood panel", .wall, .wood, at5: 2, thickness: 0.012, itu: .plywood,
             color: "#C29A6B", refs: ["IND"], measured: "NIST: plywood 6 mm, about 1 dB"),
        make("chipboard", "Chipboard / MDF panel", .wall, .wood, at5: 3, thickness: 0.02, itu: .chipboard,
             color: "#B88F68", refs: ["IND"]),

        // MARK: Glass
        make("glass", "Glass, single pane (6 mm)", .wall, .glass, at5: 1.5, thickness: 0.006, itu: .glass,
             color: "#62C6F2", refs: ["EKA", "3GPP"], measured: "NIST: glass 6 mm, 1 dB"),
        make("glass_partition", "Glass partition, laminated (10-12 mm)", .wall, .glass, at5: 3, thickness: 0.012, itu: .glass,
             color: "#4BB3E6", refs: ["IND"]),
        make("glass_double", "Double glazing (insulated unit)", .wall, .glass, at5: 4, thickness: 0.024, itu: .glass,
             color: "#3A9FD6", refs: ["IND"]),
        make("glass_coated", "Low-E / metal-coated glazing", .wall, .glass, at5: 25, thickness: 0.024, itu: nil,
             color: "#1E6FA8", refs: ["3GPP", "IND"], generic: (0.95, 1.02)),
        make("glass_tinted", "Tinted / reflective glass", .wall, .glass, at5: 12, thickness: 0.012, itu: .glass,
             color: "#2C84BD", refs: ["IND"]),
        make("glass_wired", "Wired (mesh) glass", .wall, .glass, at5: 8, thickness: 0.008, itu: nil,
             color: "#5B9CC2", refs: ["IND"], generic: flat),
        make("glass_block", "Glass block wall", .wall, .glass, at5: 8, thickness: 0.08, itu: .glass,
             color: "#7FC4E0", refs: ["IND"]),
        make("glass_bulletproof", "Bullet-resistant glass", .wall, .glass, at5: 10, thickness: 0.04, itu: .glass,
             color: "#3C7FA6", refs: ["IND"]),

        // MARK: Metal & shielding
        make("metal", "Metal wall / sheet metal", .wall, .metal, at5: 30, thickness: 0.003, itu: nil,
             color: "#3A4148", refs: ["IND"], generic: flat),
        make("elevator", "Elevator shaft (steel / concrete)", .wall, .metal, at5: 30, thickness: 0.20, itu: nil,
             color: "#2E343A", refs: ["IND"], generic: flat),
        make("metal_cladding", "Metal sandwich panel / cladding", .wall, .metal, at5: 25, thickness: 0.10, itu: nil,
             color: "#444C54", refs: ["IND"], generic: flat),
        make("metal_mesh", "Metal mesh / chain-link fence", .wall, .metal, at5: 10, thickness: 0.005, itu: nil,
             color: "#5A636B", refs: ["IND"], generic: (0.8, 1.05)),
        make("rf_shield", "RF-shielded room (Faraday)", .wall, .metal, at5: 50, thickness: 0.01, itu: nil,
             color: "#1F2428", refs: ["IND"], generic: flat),

        // MARK: Doors
        make("door_wood", "Wooden door, hollow core", .door, .door, at5: 3, thickness: 0.04, itu: .wood,
             color: "#9A6B45", refs: ["IND"]),
        make("door_wood_solid", "Wooden door, solid / fire-rated", .door, .door, at5: 5, thickness: 0.05, itu: .wood,
             color: "#7C5233", refs: ["HAM"]),
        make("door_glass", "Glass door", .door, .door, at5: 2, thickness: 0.010, itu: .glass,
             color: "#5DC0EC", refs: ["IND"]),
        make("door_metal", "Metal door", .door, .door, at5: 12, thickness: 0.05, itu: nil,
             color: "#4A535B", refs: ["IND"], generic: flat),
        make("door_fire_steel", "Steel fire door", .door, .door, at5: 15, thickness: 0.06, itu: nil,
             color: "#3D454C", refs: ["IND"], generic: flat),
        make("door_roller", "Steel roller shutter", .door, .door, at5: 25, thickness: 0.01, itu: nil,
             color: "#30373D", refs: ["IND"], generic: flat),
        make("door_elevator", "Elevator door", .door, .door, at5: 25, thickness: 0.02, itu: nil,
             color: "#2A3036", refs: ["IND"], generic: flat),

        // MARK: Windows
        make("window_glass", "Window, single glazing", .window, .window, at5: 2, thickness: 0.006, itu: .glass,
             color: "#6FCBF4", refs: ["3GPP", "IND"]),
        make("window_double", "Window, double glazing", .window, .window, at5: 4, thickness: 0.024, itu: .glass,
             color: "#47AEE0", refs: ["IND"]),
        make("window_coated", "Window, low-E / tinted (IRR)", .window, .window, at5: 25, thickness: 0.024, itu: nil,
             color: "#1B5F92", refs: ["3GPP", "IND"], generic: (0.95, 1.02)),

        // MARK: Openings
        make("air", "Open passage (no material)", .opening, .opening, at5: 0, thickness: 0, itu: nil,
             color: "#FFFFFF", refs: ["IND"], generic: flat),

        // MARK: Floors & ceilings
        make("slab", "Floor slab, reinforced concrete", .slab, .floorCeiling, at5: 25, thickness: 0.20, itu: .concrete, scales: true,
             color: "#3D4850", refs: ["IND"]),
        make("slab_hollowcore", "Hollow-core concrete plank", .slab, .floorCeiling, at5: 18, thickness: 0.20, itu: .concrete,
             scales: true, color: "#4A565F", refs: ["IND"]),
        make("slab_metal_deck", "Steel deck with concrete topping", .slab, .floorCeiling, at5: 35, thickness: 0.15, itu: nil,
             color: "#2B3238", refs: ["IND"], generic: flat),
        make("slab_timber", "Timber floor / joists", .slab, .floorCeiling, at5: 8, thickness: 0.25, itu: .wood,
             color: "#8A6446", refs: ["IND"]),
        make("ceiling_tile", "Suspended ceiling tile", .slab, .floorCeiling, at5: 1, thickness: 0.02, itu: .ceilingBoard,
             color: "#D7D9DB", refs: ["IND"]),

        // MARK: Objects & clutter (loss for one pass through the object)
        make("furniture_light", "Furniture (wood, fabric)", .obstacle, .object, at5: 3, thickness: 0.5, itu: .wood,
             color: "#B49A84", refs: ["IND"]),
        make("bookshelf", "Bookshelf / filing (full)", .obstacle, .object, at5: 6, thickness: 0.4, itu: .chipboard,
             color: "#9C7F66", refs: ["IND"]),
        make("metal_furniture", "Metal cabinet / appliance", .obstacle, .object, at5: 15, thickness: 0.6, itu: nil,
             color: "#5E6A73", refs: ["IND"], generic: flat),
        make("server_rack", "Server rack (populated)", .obstacle, .object, at5: 20, thickness: 1.0, itu: nil,
             color: "#262C31", refs: ["IND", "HAM"], generic: flat),
        make("refrigerator", "Refrigerator / freezer", .obstacle, .object, at5: 15, thickness: 0.7, itu: nil,
             color: "#6B7780", refs: ["IND"], generic: flat),
        make("whiteboard", "Whiteboard (metal backed)", .obstacle, .object, at5: 6, thickness: 0.02, itu: nil,
             color: "#E2E5E8", refs: ["IND"], generic: flat),
        make("mirror", "Mirror (silvered)", .obstacle, .object, at5: 6, thickness: 0.006, itu: nil,
             color: "#A9B9C4", refs: ["IND"], generic: flat),
        make("water_tank", "Water tank / aquarium", .obstacle, .object, at5: 20, thickness: 0.5, itu: nil,
             color: "#2F7FA3", refs: ["IND"], generic: waterLike),
        make("people", "Crowd of people", .obstacle, .object, at5: 4, thickness: 0.3, itu: nil,
             color: "#C99B7B", refs: ["IND"], generic: waterLike),
        make("plants", "Indoor plants / foliage", .obstacle, .object, at5: 2, thickness: 0.5, itu: nil,
             color: "#5E9B63", refs: ["IND", "HAM"], generic: waterLike),
    ]
}
