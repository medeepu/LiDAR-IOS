import Foundation

// Where each RF-relevant number came from and how far off it may be.
//
// A floor plan can look perfect and still be a poor RF model: a wall drawn exactly where it is
// but with a guessed material, or an AP mounted at a typed-in height. Each value here gets a
// basis (measured, entered, confirmed, estimated, assumed), a short source label for the app,
// and a range, so an NMS can tell measured geometry from assumptions.
//
// GUESS: the ranges are engineering judgement, not a calibrated error model. They are kept in
// one place so field data (R4) can replace them.
//
// Cost: plain arithmetic per wall, room and AP; computed on demand (readiness screen, export).

enum Basis: String, Codable, Hashable, CaseIterable {
    /// Measured by LiDAR (both faces, a reveal, the mesh, an AR tap).
    case measured
    /// Typed in by the surveyor.
    case entered
    /// Picked or confirmed by the surveyor (materials).
    case confirmed
    /// Suggested by the app (camera, thickness heuristic), not confirmed.
    case estimated
    /// Not known: a default was used.
    case assumed

    var label: String {
        switch self {
        case .measured: return "Measured"
        case .entered: return "Entered"
        case .confirmed: return "Confirmed"
        case .estimated: return "Estimated"
        case .assumed: return "Assumed"
        }
    }

    /// Can be relied on without a second look.
    var isFirm: Bool { self == .measured || self == .entered || self == .confirmed }
}

struct ValueRange: Codable, Hashable {
    var low: Double
    var high: Double
    init(_ low: Double, _ high: Double) { self.low = min(low, high); self.high = max(low, high) }
    var width: Double { high - low }
    func rounded(_ places: Int) -> ValueRange { ValueRange(low.rounded(toPlaces: places), high.rounded(toPlaces: places)) }

    // Encoded as [low, high].
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        let a = try c.decode(Double.self), b = try c.decode(Double.self)
        self.init(a, b)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(low); try c.encode(high)
    }
}

/// A value with where it came from and how far off it may be.
struct Provenance: Hashable {
    var basis: Basis
    /// Short, human: "LiDAR, both faces", "Material's typical thickness".
    var source: String
    var range: ValueRange?
}

/// Per-band loss range, dB.
struct BandRange: Hashable {
    var low: BandValues
    var high: BandValues
    func range(_ b: WiFiBand) -> ValueRange { ValueRange(low[b], high[b]) }
}

enum Uncertainty {
    // MARK: Walls

    static func thickness(_ w: Wall) -> Provenance {
        let t = w.thicknessM
        switch w.thicknessSource {
        case .twoSided:
            // Pairing error grows as the pairing confidence drops.
            let e = 0.01 + 0.04 * (1 - min(1, max(0, w.thicknessConfidence)))
            return Provenance(basis: .measured, source: "LiDAR, both faces", range: ValueRange(t - e, t + e))
        case .reveal:
            return Provenance(basis: .measured, source: "LiDAR, door or window reveal", range: ValueRange(t - 0.015, t + 0.015))
        case .manual:
            return Provenance(basis: .entered, source: "Entered by surveyor", range: ValueRange(t - 0.005, t + 0.005))
        case .materialDefault:
            return Provenance(basis: .assumed, source: "Material's typical thickness", range: ValueRange(t * 0.6, t * 1.6))
        }
    }

    static func material(_ w: Wall, library: MaterialLibrary? = nil) -> Provenance {
        if let a = library?.assembly(w.assemblyId) {
            return Provenance(basis: .confirmed, source: "Assembly confirmed: \(a.name)", range: nil)
        }
        switch w.materialSource {
        case .confirmed:
            return Provenance(basis: .confirmed, source: "Confirmed by surveyor", range: nil)
        case .suggested:
            let pct = Int((w.materialConfidence * 100).rounded())
            return Provenance(basis: .estimated, source: "Suggested by the app (\(pct)%)", range: nil)
        case .none:
            return Provenance(basis: .assumed, source: "Not identified, default used", range: nil)
        }
    }

    /// Materials the wall could be, for the loss range: the chosen one when confirmed; the
    /// suggestion and its alternatives when suggested; the library's walls when unknown.
    static func candidates(_ w: Wall, library: MaterialLibrary) -> [Material] {
        let chosen = library.material(w.materialId)
        switch w.materialSource {
        case .confirmed:
            return [chosen]
        case .suggested:
            let alt = w.materialGuesses.filter { $0.score >= 0.15 }.map { library.material($0.materialId) }
            return [chosen] + alt
        case .none:
            // Middle 80% of the library's wall materials by 5 GHz loss, so one extreme entry
            // (lead lining, say) doesn't set the range.
            let walls = library.materials.filter { $0.use == .wall }.sorted { $0.attenuationDb.ghz5 < $1.attenuationDb.ghz5 }
            guard walls.count >= 5 else { return walls.isEmpty ? [chosen] : walls }
            let cut = walls.count / 10
            return Array(walls[cut..<(walls.count - cut)]) + [chosen]
        }
    }

    /// Loss through the wall per band, over its thickness range and the materials it could be.
    static func attenuation(_ w: Wall, library: MaterialLibrary) -> BandRange {
        // A confirmed assembly: its layer table, ±10%.
        if let a = library.assembly(w.assemblyId) {
            let n = a.attenuation
            return BandRange(low: n.scaled(0.9), high: n.scaled(1.1))
        }
        let tr = thickness(w).range ?? ValueRange(w.thicknessM, w.thicknessM)
        var lo = BandValues(.infinity, .infinity, .infinity), hi = BandValues(0, 0, 0)
        for m in candidates(w, library: library) {
            // An unmeasured wall's own material sets its thickness, so use its typical one.
            let thicknesses = w.thicknessSource == .materialDefault && w.materialSource != .confirmed
                ? [m.typicalThicknessM * 0.6, m.typicalThicknessM * 1.6]
                : [tr.low, tr.high]
            for t in thicknesses {
                let a = m.attenuation(thicknessM: t)
                for b in WiFiBand.allCases {
                    lo[b] = min(lo[b], a[b]); hi[b] = max(hi[b], a[b])
                }
            }
        }
        // The material table itself is typical values: keep at least ±10% around them.
        let nominal = library.wallLoss(w)
        for b in WiFiBand.allCases {
            if !lo[b].isFinite { lo[b] = nominal[b] }
            lo[b] = min(lo[b], nominal[b] * 0.9).rounded(toPlaces: 1)
            hi[b] = max(hi[b], nominal[b] * 1.1).rounded(toPlaces: 1)
        }
        return BandRange(low: lo, high: hi)
    }

    // MARK: Rooms

    /// The room's ceiling height: its own measurement, else the floor's, else nothing.
    static func ceiling(_ r: Room, floor: Floor) -> (heightM: Double?, provenance: Provenance) {
        if let h = r.ceilingHeightM {
            if r.ceilingSource == "manual" {
                return (h, Provenance(basis: .entered, source: "Entered by surveyor", range: ValueRange(h - 0.02, h + 0.02)))
            }
            return (h, Provenance(basis: .measured, source: "LiDAR ceiling scan", range: ValueRange(h - 0.05, h + 0.05)))
        }
        if let h = floor.ceilingHeightM {
            // RoomPlan's wall height: right for flat ceilings, wrong over bulkheads, voids and high bays.
            return (h, Provenance(basis: .estimated, source: "From the floor's wall height, ceiling not scanned",
                                  range: ValueRange(h - 0.3, h + 0.6)))
        }
        return (nil, Provenance(basis: .assumed, source: "Not measured", range: nil))
    }

    // MARK: Access points

    /// Horizontal position: radius of uncertainty in metres.
    static func apPosition(_ a: AccessPoint) -> Provenance {
        switch a.placement {
        case .arTap: return Provenance(basis: .measured, source: "AR tap on LiDAR", range: ValueRange(0, 0.1))
        case .detected:
            let r = a.evidence?.positionUncertaintyM ?? 0.3
            let n = a.evidence?.observations
            return Provenance(basis: .measured, source: n.map { "Detected in the scan, \($0) sighting(s)" } ?? "Detected in the scan, confirmed",
                              range: ValueRange(0, r))
        case .planTap: return Provenance(basis: .entered, source: "Tapped on the plan", range: ValueRange(0, 0.75))
        }
    }

    static func apHeight(_ a: AccessPoint) -> Provenance {
        let h = a.mountHeightM
        switch a.placement {
        case .arTap: return Provenance(basis: .measured, source: "AR tap on LiDAR", range: ValueRange(h - 0.05, h + 0.05))
        case .detected:
            let e = a.evidence?.heightUncertaintyM ?? 0.15
            return Provenance(basis: .measured, source: "LiDAR, from the detection", range: ValueRange(h - e, h + e))
        case .planTap: return Provenance(basis: .entered, source: "Typed in, not measured", range: ValueRange(h - 0.4, h + 0.4))
        }
    }
}

/// One RF reading taken with another tool (a Wi-Fi survey app on Android, a spectrum analyser),
/// placed on the plan. SiteScan doesn't measure RF itself (iOS has no API for it); these are
/// imported and exported so the NMS can calibrate its propagation model against real readings.
struct RFMeasurement: Codable, Hashable, Identifiable {
    var id: String
    /// Plan position, metres, in the floor's coordinates.
    var positionM: Vec2
    /// Height above the floor, metres.
    var heightM: Double?
    var band: String
    var channel: Int?
    /// The AP heard: its BSSID, and the plan AP it belongs to when known.
    var bssid: String?
    var accessPoint: String?
    var rssiDbm: Double
    var snrDb: Double?
    var noiseDbm: Double?
    /// The tool and file it came from.
    var tool: String
    var measuredAt: String?
}
