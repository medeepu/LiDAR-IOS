import Foundation

// Vendor AP catalogue (Phase 2). A starter set of current indoor and outdoor models,
// a generic antenna pattern per model and band, import of vendor pattern files
// (Planet / MSI format, .msi .pln .ant) and catalogue updates by file.
//
// Starter values are typical for each class of AP (generation, indoor or outdoor,
// internal omni, directional or external antennas). They are planning defaults, not
// datasheet copies: every starter model has `verified == false` until someone checks
// its gain and power against the vendor datasheet or imports the vendor's pattern file.

enum WiFiGeneration: String, Codable, CaseIterable, Identifiable {
    case wifi5, wifi6, wifi6e, wifi7
    var id: String { rawValue }
    var label: String {
        switch self {
        case .wifi5: return "Wi-Fi 5"
        case .wifi6: return "Wi-Fi 6"
        case .wifi6e: return "Wi-Fi 6E"
        case .wifi7: return "Wi-Fi 7"
        }
    }
}

enum APEnvironment: String, Codable, CaseIterable, Identifiable {
    case indoor, outdoor
    var id: String { rawValue }
    var label: String { self == .indoor ? "Indoor" : "Outdoor" }
}

enum AntennaKind: String, Codable, CaseIterable, Identifiable {
    case internalOmni = "internal_omni"
    case internalDirectional = "internal_directional"
    case external

    var id: String { rawValue }
    var label: String {
        switch self {
        case .internalOmni: return "Internal omni"
        case .internalDirectional: return "Internal directional"
        case .external: return "External antennas"
        }
    }
}

/// Gain pattern of one antenna (one band), relative to its peak.
///
/// `horizontal[i]` is the gain in dB (0 at the peak, negative elsewhere) at azimuth
/// `i * stepDeg`, measured clockwise from boresight seen from above.
/// `vertical[i]` is the gain at elevation angle `i * stepDeg` in the Planet/MSI convention:
/// 0 = horizon at boresight, 90 = straight down, 180 = horizon behind, 270 = straight up.
/// For a ceiling AP "boresight" is the AP's front edge; its main lobe points down.
struct AntennaPattern: Codable, Hashable {
    var name: String
    var frequencyMHz: Double?
    var peakGainDbi: Double
    var stepDeg: Double
    var horizontal: [Double]
    var vertical: [Double]
    /// "generic", or "imported: <file name>".
    var source: String

    /// Gain in dBi toward a direction. `azimuthDeg` is relative to boresight (clockwise),
    /// `elevationDeg` in the MSI convention above. Patterns are combined by adding the two
    /// cuts, the usual planning approximation.
    func gain(azimuthDeg: Double, elevationDeg: Double) -> Double {
        peakGainDbi + AntennaPattern.sample(horizontal, step: stepDeg, at: azimuthDeg)
            + AntennaPattern.sample(vertical, step: stepDeg, at: elevationDeg)
    }

    /// Half-power (−3 dB) beamwidth of the horizontal cut, degrees. 360 for an omni.
    var horizontalBeamwidthDeg: Double { AntennaPattern.beamwidth(horizontal, step: stepDeg) }
    var verticalBeamwidthDeg: Double { AntennaPattern.beamwidth(vertical, step: stepDeg) }

    static func sample(_ cut: [Double], step: Double, at angle: Double) -> Double {
        guard !cut.isEmpty, step > 0 else { return 0 }
        var a = angle.truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        let pos = a / step
        let i = Int(pos.rounded(.down)) % cut.count
        let j = (i + 1) % cut.count
        let t = pos - pos.rounded(.down)
        return cut[i] * (1 - t) + cut[j] * t
    }

    /// Width of the arc around the peak that stays within 3 dB of it.
    static func beamwidth(_ cut: [Double], step: Double) -> Double {
        guard let peak = cut.max(), let pi = cut.firstIndex(of: peak) else { return 0 }
        if cut.allSatisfy({ $0 >= peak - 3 }) { return 360 }
        var n = 1
        var k = 1
        while k < cut.count, cut[(pi + k) % cut.count] >= peak - 3 { n += 1; k += 1 }
        k = 1
        while k < cut.count, cut[(pi - k + cut.count * 2) % cut.count] >= peak - 3 { n += 1; k += 1 }
        return min(360, Double(n - 1) * step)
    }

    // MARK: Generic patterns

    /// cos^n beam: −3 dB at half the beamwidth, floored at the front-to-back ratio.
    private static func beam(_ angle: Double, beamwidth: Double, floor: Double) -> Double {
        var a = abs(angle.truncatingRemainder(dividingBy: 360))
        if a > 180 { a = 360 - a }
        let half = max(1, beamwidth / 2)
        // -3 dB at `half`: 12 * (a/beamwidth)^2 is the usual parabolic approximation (3GPP style).
        let loss = -12 * pow(a / (half * 2), 2)
        return max(loss, -floor)
    }

    /// A ceiling or wall omni AP: flat around, main lobe below the AP, weaker toward the ceiling.
    static func genericOmni(gainDbi: Double, frequencyMHz: Double?, name: String) -> AntennaPattern {
        let step = 5.0
        let h = (0..<72).map { i -> Double in
            // A little ripple, as real omni APs have (about ±1 dB).
            (cos(Double(i) * step * .pi / 60) - 1) * 0.5
        }
        let v = (0..<72).map { i -> Double in
            let a = Double(i) * step       // 0 horizon, 90 down, 180 horizon behind, 270 up
            let below = a <= 180
            if below {
                // Strongest 30-70 degrees below the horizon; about -3 dB at the horizon and straight down.
                let off = abs(a <= 90 ? a - 50 : (180 - a) - 50)
                return max(-3 * pow(off / 50, 2), -6)
            }
            // Above the AP (into the ceiling): 8 to 15 dB down.
            let up = abs(a - 270)          // 0 straight up, 90 at the horizon
            return -15 + 7 * (up / 90)
        }
        return AntennaPattern(name: name, frequencyMHz: frequencyMHz, peakGainDbi: gainDbi, stepDeg: step,
                              horizontal: h, vertical: v, source: "generic")
    }

    /// A directional or sector antenna aimed at boresight.
    static func genericDirectional(gainDbi: Double, beamwidthH: Double, beamwidthV: Double, frontToBackDb: Double = 20,
                                   frequencyMHz: Double?, name: String) -> AntennaPattern {
        let step = 5.0
        let h = (0..<72).map { beam(Double($0) * step, beamwidth: beamwidthH, floor: frontToBackDb) }
        let v = (0..<72).map { beam(Double($0) * step, beamwidth: beamwidthV, floor: frontToBackDb) }
        return AntennaPattern(name: name, frequencyMHz: frequencyMHz, peakGainDbi: gainDbi, stepDeg: step,
                              horizontal: h, vertical: v, source: "generic")
    }
}

/// One AP model in the catalogue.
/// PoE the AP needs for full function (all radios, USB off). Values are the PSE (switch port) power.
enum PoEClass: String, Codable, CaseIterable, Identifiable {
    case af = "802.3af", at = "802.3at", bt3 = "802.3bt-3", bt4 = "802.3bt-4"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .af: return "802.3af (15.4 W)"
        case .at: return "802.3at (30 W)"
        case .bt3: return "802.3bt type 3 (60 W)"
        case .bt4: return "802.3bt type 4 (90 W)"
        }
    }
    var watts: Double {
        switch self {
        case .af: return 15.4
        case .at: return 30
        case .bt3: return 60
        case .bt4: return 90
        }
    }
}

struct APModelSpec: Codable, Hashable, Identifiable {
    var id: String
    var vendor: String
    var model: String
    var family: String?
    var generation: WiFiGeneration
    var environment: APEnvironment
    var antenna: AntennaKind
    var bands: [WiFiBand]
    /// Maximum conducted transmit power per radio, dBm (0 where the band isn't supported).
    var maxTxDbm: BandValues
    /// Peak antenna gain per band, dBi.
    var peakGainDbi: BandValues
    var spatialStreams: Int?
    var defaultMounting: Mounting
    /// Horizontal and vertical half-power beamwidths for directional models.
    var beamwidthH: Double?
    var beamwidthV: Double?
    /// Imported patterns by band raw value ("2.4", "5", "6"). Bands without one use the generic pattern.
    var patterns: [String: AntennaPattern]?
    var notes: String?
    /// "starter", "custom" or "file: <name>".
    var source: String
    /// True once gain and power were checked against the vendor's own data.
    var verified: Bool
    /// PoE needed for full function. Nil: unknown (older catalogue files).
    var poeClass: PoEClass? = nil
    /// Mounts the vendor supports (brackets and kits). Nil: unknown.
    var mounts: [Mounting]? = nil

    var displayName: String { "\(vendor) \(model)" }

    func supports(_ band: WiFiBand) -> Bool { bands.contains(band) }

    /// Maximum EIRP the radio can reach in this band, dBm.
    func maxEIRP(_ band: WiFiBand) -> Double { maxTxDbm[band] + peakGainDbi[band] }

    /// The pattern for a band: imported if there is one, generic otherwise.
    func pattern(for band: WiFiBand) -> AntennaPattern {
        if let p = patterns?[band.rawValue] { return p }
        let name = "\(model) \(band.label)"
        switch antenna {
        case .internalDirectional:
            return .genericDirectional(gainDbi: peakGainDbi[band], beamwidthH: beamwidthH ?? 70, beamwidthV: beamwidthV ?? 30,
                                       frequencyMHz: band.centreMHz, name: name)
        case .internalOmni, .external:
            return .genericOmni(gainDbi: peakGainDbi[band], frequencyMHz: band.centreMHz, name: name)
        }
    }

    /// True when the model's beam points one way, so its azimuth matters on the plan.
    var isDirectional: Bool { antenna == .internalDirectional || (beamwidthH ?? 360) < 180 }
}

enum APCatalog {
    static let schema = "sitescan-ap-catalog/1"

    /// What a catalogue file holds (export, import and updates).
    struct File: Codable {
        var schema: String
        var exportedAt: Date?
        var models: [APModelSpec]
    }

    struct MergeResult: Hashable { var added = 0; var updated = 0; var unchanged = 0 }

    /// Merges models into a list by id. An incoming model replaces one with the same id, but
    /// keeps the local imported patterns when the incoming one has none.
    static func merge(_ incoming: [APModelSpec], into list: [APModelSpec]) -> (list: [APModelSpec], result: MergeResult) {
        var out = list
        var r = MergeResult()
        for m in incoming {
            if let i = out.firstIndex(where: { $0.id == m.id }) {
                var n = m
                if (n.patterns ?? [:]).isEmpty, let local = out[i].patterns, !local.isEmpty { n.patterns = local }
                if out[i] == n { r.unchanged += 1 } else { out[i] = n; r.updated += 1 }
            } else {
                out.append(m); r.added += 1
            }
        }
        return (out, r)
    }

    static func encode(_ models: [APModelSpec], now: Date = Date()) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(File(schema: schema, exportedAt: now, models: models))
    }

    enum FileError: LocalizedError {
        case notACatalogue, unknownSchema(String)
        var errorDescription: String? {
            switch self {
            case .notACatalogue: return "This file isn't a SiteScan AP catalogue."
            case .unknownSchema(let s): return "This catalogue uses \(s), which this version of SiteScan can't read."
            }
        }
    }

    static func decode(_ data: Data) throws -> [APModelSpec] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let f = try? dec.decode(File.self, from: data) else { throw FileError.notACatalogue }
        guard f.schema.hasPrefix("sitescan-ap-catalog/") else { throw FileError.unknownSchema(f.schema) }
        return f.models
    }

    /// Models whose vendor, model or family contains the text, and that pass the filters.
    static func search(_ models: [APModelSpec], text: String, environment: APEnvironment? = nil, band: WiFiBand? = nil,
                       favourites: Set<String> = []) -> [APModelSpec] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        return models.filter { m in
            (q.isEmpty || m.vendor.lowercased().contains(q) || m.model.lowercased().contains(q)
                || (m.family ?? "").lowercased().contains(q) || m.generation.label.lowercased().contains(q))
                && (environment == nil || m.environment == environment)
                && (band == nil || m.bands.contains(band!))
        }
        .sorted { a, b in
            let fa = favourites.contains(a.id), fb = favourites.contains(b.id)
            if fa != fb { return fa }
            return a.vendor == b.vendor ? a.model.localizedStandardCompare(b.model) == .orderedAscending : a.vendor < b.vendor
        }
    }

    /// Best catalogue match for free text on an AP ("Cisco", "C9120AXI-B"), for APs entered before the catalogue.
    static func match(vendor: String?, model: String, in models: [APModelSpec]) -> APModelSpec? {
        let m = model.uppercased().filter { $0.isLetter || $0.isNumber }
        guard m.count >= 3 else { return nil }
        let v = (vendor ?? "").lowercased()
        let candidates = models.filter { spec in
            let key = spec.model.uppercased().filter { $0.isLetter || $0.isNumber }
            return m == key || m.hasPrefix(key) || key.hasPrefix(m)
        }
        return candidates.first { v.isEmpty || $0.vendor.lowercased().contains(v) || v.contains($0.vendor.lowercased()) } ?? candidates.first
    }

    // MARK: Starter set

    private static func tri(_ a: Double, _ b: Double, _ c: Double) -> BandValues { BandValues(a, b, c) }

    private static func spec(_ vendor: String, _ model: String, family: String? = nil, _ gen: WiFiGeneration,
                             _ env: APEnvironment = .indoor, antenna: AntennaKind = .internalOmni,
                             bands: [WiFiBand]? = nil, mounting: Mounting? = nil,
                             beam: (Double, Double)? = nil) -> APModelSpec {
        let b = bands ?? (gen == .wifi6e || gen == .wifi7 ? [.ghz2_4, .ghz5, .ghz6] : [.ghz2_4, .ghz5])
        // Typical class values. Outdoor radios run hotter; external antennas depend on the antenna fitted.
        var tx = env == .outdoor ? tri(26, 26, 24) : tri(21, 23, 23)
        var gain: BandValues
        switch antenna {
        case .internalOmni: gain = env == .outdoor ? tri(5, 6, 6) : tri(4, 5, 5)
        case .internalDirectional: gain = tri(8, 9, 9)
        case .external: gain = tri(4, 5, 5)
        }
        if !b.contains(.ghz6) { tx.ghz6 = 0; gain.ghz6 = 0 }
        if !b.contains(.ghz2_4) { tx.ghz2_4 = 0; gain.ghz2_4 = 0 }
        let id = (vendor + "-" + model).lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let note = antenna == .external
            ? "External antennas: gain depends on the antenna fitted. Typical values shown; check the vendor datasheet."
            : "Typical values for this class of AP. Check gain and power against the vendor datasheet, or import the vendor's pattern file."
        return APModelSpec(id: String(id), vendor: vendor, model: model, family: family, generation: gen, environment: env,
                           antenna: antenna, bands: b, maxTxDbm: tx, peakGainDbi: gain, spatialStreams: nil,
                           defaultMounting: mounting ?? (env == .outdoor ? .wall : .ceiling),
                           beamwidthH: beam?.0, beamwidthV: beam?.1, patterns: nil, notes: note,
                           source: "starter", verified: false,
                           poeClass: typicalPoE(gen, env), mounts: typicalMounts(env, antenna: antenna))
    }

    /// GUESS: typical PoE for the class of AP. Tri-band Wi-Fi 7 and 4x4 outdoor units usually need 802.3bt.
    static func typicalPoE(_ gen: WiFiGeneration, _ env: APEnvironment) -> PoEClass {
        switch gen {
        case .wifi5: return .at
        case .wifi6: return .at
        case .wifi6e: return env == .outdoor ? .bt3 : .at
        case .wifi7: return .bt3
        }
    }

    static func typicalMounts(_ env: APEnvironment, antenna: AntennaKind) -> [Mounting] {
        if env == .outdoor { return [.wall, .pole] }
        if antenna == .internalDirectional { return [.wall, .ceiling, .pole] }
        return [.ceiling, .wall, .aboveCeiling, .dropRod]
    }

    static let vendors = ["Cisco", "Cisco Meraki", "HPE Aruba", "Juniper Mist", "Ruckus", "Extreme", "Ubiquiti", "Fortinet"]

    static let starter: [APModelSpec] = [
        // Cisco Catalyst
        spec("Cisco", "C9105AXI", family: "Catalyst 9100", .wifi6),
        spec("Cisco", "C9115AXI", family: "Catalyst 9100", .wifi6),
        spec("Cisco", "C9120AXI", family: "Catalyst 9100", .wifi6),
        spec("Cisco", "C9120AXE", family: "Catalyst 9100", .wifi6, antenna: .external),
        spec("Cisco", "C9130AXI", family: "Catalyst 9100", .wifi6),
        spec("Cisco", "C9136I", family: "Catalyst 9100", .wifi6e),
        spec("Cisco", "CW9162I", family: "Catalyst Wireless", .wifi6e),
        spec("Cisco", "CW9164I", family: "Catalyst Wireless", .wifi6e),
        spec("Cisco", "CW9166I", family: "Catalyst Wireless", .wifi6e),
        spec("Cisco", "CW9172I", family: "Catalyst Wireless", .wifi7),
        spec("Cisco", "CW9176I", family: "Catalyst Wireless", .wifi7),
        spec("Cisco", "C9124AXI", family: "Catalyst 9100 outdoor", .wifi6, .outdoor),
        spec("Cisco", "C9124AXD", family: "Catalyst 9100 outdoor", .wifi6, .outdoor, antenna: .internalDirectional, beam: (70, 30)),
        // Cisco Meraki
        spec("Cisco Meraki", "MR28", family: "MR", .wifi6),
        spec("Cisco Meraki", "MR36", family: "MR", .wifi6),
        spec("Cisco Meraki", "MR44", family: "MR", .wifi6),
        spec("Cisco Meraki", "MR46", family: "MR", .wifi6),
        spec("Cisco Meraki", "MR46E", family: "MR", .wifi6, antenna: .external),
        spec("Cisco Meraki", "MR56", family: "MR", .wifi6),
        spec("Cisco Meraki", "MR57", family: "MR", .wifi6e),
        spec("Cisco Meraki", "MR78", family: "MR outdoor", .wifi6, .outdoor),
        spec("Cisco Meraki", "MR86", family: "MR outdoor", .wifi6, .outdoor, antenna: .external),
        // HPE Aruba
        spec("HPE Aruba", "AP-505", family: "500 Series", .wifi6),
        spec("HPE Aruba", "AP-515", family: "510 Series", .wifi6),
        spec("HPE Aruba", "AP-535", family: "530 Series", .wifi6),
        spec("HPE Aruba", "AP-555", family: "550 Series", .wifi6),
        spec("HPE Aruba", "AP-635", family: "630 Series", .wifi6e),
        spec("HPE Aruba", "AP-655", family: "650 Series", .wifi6e),
        spec("HPE Aruba", "AP-735", family: "730 Series", .wifi7),
        spec("HPE Aruba", "AP-565", family: "560 Series outdoor", .wifi6, .outdoor),
        spec("HPE Aruba", "AP-575", family: "570 Series outdoor", .wifi6, .outdoor),
        spec("HPE Aruba", "AP-577", family: "570 Series outdoor", .wifi6, .outdoor, antenna: .external),
        // Juniper Mist
        spec("Juniper Mist", "AP12", family: "Mist", .wifi6, mounting: .wall),
        spec("Juniper Mist", "AP32", family: "Mist", .wifi6),
        spec("Juniper Mist", "AP33", family: "Mist", .wifi6),
        spec("Juniper Mist", "AP34", family: "Mist", .wifi6e),
        spec("Juniper Mist", "AP43", family: "Mist", .wifi6),
        spec("Juniper Mist", "AP45", family: "Mist", .wifi6e),
        spec("Juniper Mist", "AP47", family: "Mist", .wifi7),
        spec("Juniper Mist", "AP63", family: "Mist outdoor", .wifi6, .outdoor),
        spec("Juniper Mist", "AP64", family: "Mist outdoor", .wifi6, .outdoor),
        // Ruckus
        spec("Ruckus", "R350", family: "R Series", .wifi6),
        spec("Ruckus", "R550", family: "R Series", .wifi6),
        spec("Ruckus", "R650", family: "R Series", .wifi6),
        spec("Ruckus", "R750", family: "R Series", .wifi6),
        spec("Ruckus", "R850", family: "R Series", .wifi6),
        spec("Ruckus", "R560", family: "R Series", .wifi6e),
        spec("Ruckus", "R760", family: "R Series", .wifi6e),
        spec("Ruckus", "T350c", family: "T Series outdoor", .wifi6, .outdoor),
        spec("Ruckus", "T750", family: "T Series outdoor", .wifi6, .outdoor),
        spec("Ruckus", "T750SE", family: "T Series outdoor", .wifi6, .outdoor, antenna: .internalDirectional, beam: (120, 30)),
        // Extreme
        spec("Extreme", "AP305C", family: "Universal", .wifi6),
        spec("Extreme", "AP410C", family: "Universal", .wifi6),
        spec("Extreme", "AP3000", family: "Universal", .wifi6e),
        spec("Extreme", "AP4000", family: "Universal", .wifi6e),
        spec("Extreme", "AP5010", family: "Universal", .wifi7),
        spec("Extreme", "AP460C", family: "Universal outdoor", .wifi6, .outdoor),
        // Ubiquiti
        spec("Ubiquiti", "U6-Lite", family: "UniFi", .wifi6),
        spec("Ubiquiti", "U6-Pro", family: "UniFi", .wifi6),
        spec("Ubiquiti", "U6-LR", family: "UniFi", .wifi6),
        spec("Ubiquiti", "U6-Enterprise", family: "UniFi", .wifi6e),
        spec("Ubiquiti", "U7-Pro", family: "UniFi", .wifi7),
        spec("Ubiquiti", "U6-Mesh", family: "UniFi outdoor", .wifi6, .outdoor),
        spec("Ubiquiti", "U7-Outdoor", family: "UniFi outdoor", .wifi7, .outdoor, bands: [.ghz2_4, .ghz5]),
        // Fortinet
        spec("Fortinet", "FAP-231F", family: "FortiAP", .wifi6),
        spec("Fortinet", "FAP-431F", family: "FortiAP", .wifi6),
        spec("Fortinet", "FAP-231G", family: "FortiAP", .wifi6e),
        spec("Fortinet", "FAP-431G", family: "FortiAP", .wifi6e),
        spec("Fortinet", "FAP-234F", family: "FortiAP outdoor", .wifi6, .outdoor),
        spec("Fortinet", "FAP-432F", family: "FortiAP outdoor", .wifi6, .outdoor),
    ]
}

// MARK: Pattern files

/// Reads antenna pattern files in the Planet / MSI text format (.msi, .pln, .ant), which most
/// vendors publish. Values in the file are losses in dB below the peak (positive numbers).
///
///     NAME CW9166I_5GHz
///     FREQUENCY 5500
///     GAIN 6 dBi
///     HORIZONTAL 360
///     0 0.0
///     1 0.1
///     …
///     VERTICAL 360
///     0 2.5
///     …
///
/// Also accepts a simple CSV: angle, horizontal loss, vertical loss (one row per degree).
enum PatternFileReader {
    enum ReadError: LocalizedError {
        case noData, missingCut(String)
        var errorDescription: String? {
            switch self {
            case .noData: return "No pattern data found in this file."
            case .missingCut(let c): return "The file has no \(c) pattern."
            }
        }
    }

    static func read(_ text: String, fileName: String) throws -> AntennaPattern {
        let lines = text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.contains(where: { $0.uppercased().hasPrefix("HORIZONTAL") }) {
            return try readMSI(lines, fileName: fileName)
        }
        return try readCSV(lines, fileName: fileName)
    }

    private static func numbers(_ line: String) -> [Double] {
        line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," || $0 == ";" }).compactMap { Double($0) }
    }

    private static func readMSI(_ lines: [String], fileName: String) throws -> AntennaPattern {
        var name = (fileName as NSString).deletingPathExtension
        var freq: Double?
        var gain = 0.0
        var h: [(Double, Double)] = [], v: [(Double, Double)] = []
        var mode = 0   // 1 horizontal, 2 vertical
        for line in lines where !line.isEmpty {
            let up = line.uppercased()
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if up.hasPrefix("NAME") { name = words.dropFirst().joined(separator: " "); mode = 0; continue }
            if up.hasPrefix("FREQUENCY") { freq = words.count > 1 ? Double(words[1]) : nil; mode = 0; continue }
            if up.hasPrefix("GAIN") {
                if words.count > 1, let g = Double(words[1]) {
                    // dBd is 2.15 dB below dBi.
                    gain = up.contains("DBD") ? g + 2.15 : g
                }
                mode = 0; continue
            }
            if up.hasPrefix("HORIZONTAL") { mode = 1; continue }
            if up.hasPrefix("VERTICAL") { mode = 2; continue }
            let n = numbers(line)
            guard n.count >= 2 else { if !(up.first?.isNumber ?? false) { mode = mode == 0 ? 0 : mode }; continue }
            if mode == 1 { h.append((n[0], n[1])) } else if mode == 2 { v.append((n[0], n[1])) }
        }
        guard !h.isEmpty else { throw ReadError.missingCut("horizontal") }
        guard !v.isEmpty else { throw ReadError.missingCut("vertical") }
        return AntennaPattern(name: name, frequencyMHz: freq, peakGainDbi: gain, stepDeg: 1,
                              horizontal: resample(h), vertical: resample(v), source: "imported: \(fileName)")
    }

    private static func readCSV(_ lines: [String], fileName: String) throws -> AntennaPattern {
        var h: [(Double, Double)] = [], v: [(Double, Double)] = []
        for line in lines {
            let n = numbers(line)
            guard n.count >= 3 else { continue }
            h.append((n[0], n[1])); v.append((n[0], n[2]))
        }
        guard h.count >= 8 else { throw ReadError.noData }
        return AntennaPattern(name: (fileName as NSString).deletingPathExtension, frequencyMHz: nil, peakGainDbi: 0, stepDeg: 1,
                              horizontal: resample(h), vertical: resample(v), source: "imported: \(fileName)")
    }

    /// Turns (angle, loss) pairs into 360 one-degree relative gains (0 at the peak, negative elsewhere).
    static func resample(_ pairs: [(Double, Double)]) -> [Double] {
        let sorted = pairs.map { (a: ($0.0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360), loss: $0.1) }
            .sorted { $0.a < $1.a }
        guard !sorted.isEmpty else { return Array(repeating: 0, count: 360) }
        // Some files give gain (negative numbers) instead of loss: treat the larger magnitude side as loss.
        let flip = sorted.map { $0.loss }.reduce(0, +) < 0
        var out = [Double](repeating: 0, count: 360)
        for deg in 0..<360 {
            let d = Double(deg)
            // Neighbours around d, wrapping.
            let after = sorted.first { $0.a >= d } ?? (a: sorted[0].a + 360, loss: sorted[0].loss)
            let before = sorted.last { $0.a <= d } ?? (a: sorted[sorted.count - 1].a - 360, loss: sorted[sorted.count - 1].loss)
            let span = after.a - before.a
            let t = span > 1e-9 ? (d - before.a) / span : 0
            let loss = before.loss * (1 - t) + after.loss * t
            out[deg] = flip ? loss : -loss
        }
        // Normalise so the peak is 0 dB.
        let peak = out.max() ?? 0
        return out.map { $0 - peak }
    }
}
