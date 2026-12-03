import Foundation

// RF settings per site (Phase 2): country and its channels, bands in use, channel widths,
// transmit power, and the coverage targets rooms are planned against (requirement
// profiles, via area types). The auto-planner (Phase 3) reads all of this; Phase 2
// captures and validates it and exports it in sitemodel.json.

// MARK: Regulatory domains

/// Channels a country allows, per band. Indicative only: rules change and differ by
/// indoor/outdoor use and power class, so the screens say to check the local regulator
/// and the vendor's country code before deployment.
struct RegulatoryDomain: Hashable, Identifiable {
    var code: String
    var name: String
    var channels24: [Int]
    var channels5: [Int]
    var channels6: [Int]
    var note: String?

    var id: String { code }

    func channels(_ band: WiFiBand) -> [Int] {
        switch band {
        case .ghz2_4: return channels24
        case .ghz5: return channels5
        case .ghz6: return channels6
        }
    }

    func allows(_ band: WiFiBand) -> Bool { !channels(band).isEmpty }
}

enum Regulatory {
    /// 5 GHz channels that need radar detection (DFS): U-NII-2A and U-NII-2C.
    static func isDFS(_ channel: Int, band: WiFiBand) -> Bool { band == .ghz5 && (52...144).contains(channel) }

    private static let ch24_11 = Array(1...11)
    private static let ch24_13 = Array(1...13)
    private static let unii1 = [36, 40, 44, 48]
    private static let unii2a = [52, 56, 60, 64]
    private static let unii2cEU = [100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140]
    private static let unii2cFull = unii2cEU + [144]
    private static let unii3 = [149, 153, 157, 161, 165]
    private static let ch6Full = Array(stride(from: 1, through: 233, by: 4))
    private static let ch6Lower = Array(stride(from: 1, through: 93, by: 4))

    static let domains: [RegulatoryDomain] = [
        RegulatoryDomain(code: "US", name: "United States", channels24: ch24_11, channels5: unii1 + unii2a + unii2cFull + unii3, channels6: ch6Full),
        RegulatoryDomain(code: "CA", name: "Canada", channels24: ch24_11,
                         channels5: unii1 + unii2a + unii2cFull.filter { !(120...128).contains($0) } + unii3, channels6: ch6Full),
        RegulatoryDomain(code: "EU", name: "European Union (ETSI)", channels24: ch24_13, channels5: unii1 + unii2a + unii2cEU, channels6: ch6Lower,
                         note: "Most EU and EFTA countries. 149-165 is not for Wi-Fi in most of them."),
        RegulatoryDomain(code: "GB", name: "United Kingdom", channels24: ch24_13, channels5: unii1 + unii2a + unii2cEU + unii3, channels6: ch6Lower,
                         note: "149-165 indoor only."),
        RegulatoryDomain(code: "IN", name: "India", channels24: ch24_13, channels5: unii1 + unii2a + unii2cFull + unii3, channels6: [],
                         note: "6 GHz is left off here: check the current WPC rules before planning it."),
        RegulatoryDomain(code: "AU", name: "Australia", channels24: ch24_13,
                         channels5: unii1 + unii2a + unii2cFull.filter { !(120...128).contains($0) } + unii3, channels6: ch6Lower),
        RegulatoryDomain(code: "SG", name: "Singapore", channels24: ch24_13, channels5: unii1 + unii2a + unii2cFull + unii3, channels6: ch6Lower),
        RegulatoryDomain(code: "AE", name: "United Arab Emirates", channels24: ch24_13, channels5: unii1 + unii2a + unii2cEU, channels6: ch6Lower),
        RegulatoryDomain(code: "SA", name: "Saudi Arabia", channels24: ch24_13, channels5: unii1 + unii2a + unii2cEU + unii3, channels6: ch6Full),
        RegulatoryDomain(code: "JP", name: "Japan", channels24: ch24_13, channels5: unii1 + unii2a + unii2cFull, channels6: ch6Lower),
        RegulatoryDomain(code: "KR", name: "South Korea", channels24: ch24_13, channels5: unii1 + unii2a + unii2cFull + unii3, channels6: ch6Full),
        RegulatoryDomain(code: "BR", name: "Brazil", channels24: ch24_13, channels5: unii1 + unii2a + unii2cFull + unii3, channels6: ch6Full),
        RegulatoryDomain(code: "CN", name: "China", channels24: ch24_13, channels5: unii1 + unii2a + unii3, channels6: [],
                         note: "No 6 GHz Wi-Fi."),
    ]

    static func domain(_ code: String) -> RegulatoryDomain { domains.first { $0.code == code } ?? domains[0] }

    /// 6 GHz preferred scanning channels (PSC): every fourth 20 MHz channel, 5 to 229.
    static let psc6 = Array(stride(from: 5, through: 229, by: 16))

    /// Indoor EIRP limits per country. GUESS: typical indoor (low-power indoor for 6 GHz) values from
    /// the main rules, conservative where a band has sub-bands with different limits. Check the regulator.
    struct EIRPLimit: Hashable {
        /// Maximum EIRP, dBm.
        var band24: Double
        var band5: Double
        /// 6 GHz: power spectral density (dBm/MHz) and a cap on the total, dBm.
        var psd6: Double
        var cap6: Double
    }

    static let eirp: [String: EIRPLimit] = [
        "US": EIRPLimit(band24: 36, band5: 30, psd6: 5, cap6: 30),
        "CA": EIRPLimit(band24: 36, band5: 30, psd6: 5, cap6: 30),
        "EU": EIRPLimit(band24: 20, band5: 23, psd6: 10, cap6: 23),
        "GB": EIRPLimit(band24: 20, band5: 23, psd6: 10, cap6: 24),
        "IN": EIRPLimit(band24: 36, band5: 30, psd6: 0, cap6: 0),
        "AU": EIRPLimit(band24: 36, band5: 23, psd6: 11, cap6: 24),
        "SG": EIRPLimit(band24: 20, band5: 23, psd6: 10, cap6: 23),
        "AE": EIRPLimit(band24: 20, band5: 23, psd6: 10, cap6: 23),
        "SA": EIRPLimit(band24: 20, band5: 23, psd6: 5, cap6: 30),
        "JP": EIRPLimit(band24: 20, band5: 23, psd6: 10, cap6: 23),
        "KR": EIRPLimit(band24: 23, band5: 23, psd6: 2, cap6: 24),
        "BR": EIRPLimit(band24: 36, band5: 30, psd6: 5, cap6: 30),
        "CN": EIRPLimit(band24: 20, band5: 23, psd6: 0, cap6: 0),
    ]

    /// Maximum EIRP for a band and channel width in a country, dBm. Nil when the band isn't allowed or unknown.
    static func maxEIRP(country: String, band: WiFiBand, widthMHz: Int) -> Double? {
        guard let e = eirp[country] else { return nil }
        switch band {
        case .ghz2_4: return e.band24
        case .ghz5: return e.band5
        case .ghz6:
            guard e.cap6 > 0 else { return nil }
            return min(e.cap6, e.psd6 + 10 * log10(Double(max(20, widthMHz))))
        }
    }

    static let caveat = "Channel lists are a planning guide. Check the local regulator and your vendor's country code before deployment."
}

// MARK: Channels and widths

/// A bonded channel: the 20 MHz channels it covers.
struct ChannelBlock: Hashable, Identifiable {
    var band: WiFiBand
    var widthMHz: Int
    var channels: [Int]
    var dfs: Bool
    /// The channel radios are set to, when it isn't the first (6 GHz PSC).
    var primary: Int? = nil

    var id: String { "\(band.rawValue)-\(widthMHz)-\(channels.first ?? 0)" }
    var primaryChannel: Int { primary ?? channels.first ?? 0 }
    /// The centre channel number, as configured on most controllers for wide channels.
    var centre: Int { channels.isEmpty ? 0 : (channels.first! + channels.last!) / 2 }
    var label: String {
        widthMHz == 20 ? "\(channels.first ?? 0)" : "\(channels.first ?? 0)-\(channels.last ?? 0) (\(centre))"
    }
}

enum ChannelPlan {
    static func widths(for band: WiFiBand) -> [Int] {
        switch band {
        case .ghz2_4: return [20, 40]
        case .ghz5: return [20, 40, 80, 160]
        case .ghz6: return [20, 40, 80, 160, 320]
        }
    }

    /// The 20 MHz channels of each block of `width`, in the band's standard alignment.
    private static func alignedGroups(_ band: WiFiBand, width: Int) -> [[Int]] {
        let n = width / 20
        switch band {
        case .ghz2_4:
            // 2.4 GHz has overlapping channels; 40 MHz pairs a primary with the channel 4 above.
            if width == 20 { return (1...13).map { [$0] } }
            return (1...9).map { [$0, $0 + 4] }
        case .ghz5:
            // Blocks start at 36, 100 and 149, each a run of 20 MHz channels 4 apart.
            let runs: [[Int]] = [Array(stride(from: 36, through: 64, by: 4)), Array(stride(from: 100, through: 144, by: 4)),
                                 Array(stride(from: 149, through: 177, by: 4))]
            var out: [[Int]] = []
            for run in runs {
                var i = 0
                while i + n <= run.count { out.append(Array(run[i..<(i + n)])); i += n }
            }
            return out
        case .ghz6:
            let all = Array(stride(from: 1, through: 233, by: 4))
            var out: [[Int]] = []
            var i = 0
            while i + n <= all.count { out.append(Array(all[i..<(i + n)])); i += n }
            return out
        }
    }

    /// Every block of `width` whose 20 MHz channels the domain allows (DFS ones only if allowed).
    static func blocks(_ band: WiFiBand, width: Int, domain: RegulatoryDomain, allowDFS: Bool) -> [ChannelBlock] {
        let allowed = Set(domain.channels(band))
        return alignedGroups(band, width: width).compactMap { g in
            guard g.allSatisfy({ allowed.contains($0) }) else { return nil }
            let dfs = g.contains { Regulatory.isDFS($0, band: band) }
            if dfs && !allowDFS { return nil }
            return ChannelBlock(band: band, widthMHz: width, channels: g, dfs: dfs)
        }
    }

    /// Non-overlapping 2.4 GHz channels for the domain: 1/6/11, or 1/5/9/13 where 13 is allowed.
    static func nonOverlapping24(_ domain: RegulatoryDomain) -> [Int] {
        domain.channels24.contains(13) ? [1, 5, 9, 13] : [1, 6, 11]
    }
}

// MARK: Site RF settings

struct BandPlan: Codable, Hashable {
    var enabled: Bool
    var widthMHz: Int
    /// 20 MHz channels the plan may use. Empty means every channel the country allows.
    var channels: [Int]
    var minTxDbm: Double
    var maxTxDbm: Double
}

struct RFSettings: Codable, Hashable {
    var country: String = "US"
    var allowDFS: Bool = true
    var band24 = BandPlan(enabled: true, widthMHz: 20, channels: [1, 6, 11], minTxDbm: 5, maxTxDbm: 14)
    var band5 = BandPlan(enabled: true, widthMHz: 20, channels: [], minTxDbm: 8, maxTxDbm: 20)
    var band6 = BandPlan(enabled: true, widthMHz: 80, channels: [], minTxDbm: 8, maxTxDbm: 20)
    /// Requirement profile for rooms with no area type.
    var defaultProfileId: String = "office_data"
    /// The site's own profiles and area types. Empty uses the built-in ones; a site's copy can be edited.
    var profiles: [RequirementProfile] = []
    var areaTypes: [AreaType] = []
    var notes: String?
    /// Phase 3: propagation model and pass rules for the planner. Nil uses the defaults.
    var propagation: PropagationSettings?
    /// Settings: use only 6 GHz preferred scanning channels (PSC) as primaries. Nil means off.
    var pscOnly6: Bool?

    init() {}

    /// New site settings for a country, with channels that suit it.
    static func defaults(country: String) -> RFSettings {
        var s = RFSettings()
        s.setCountry(country)
        return s
    }

    subscript(band: WiFiBand) -> BandPlan {
        get {
            switch band {
            case .ghz2_4: return band24
            case .ghz5: return band5
            case .ghz6: return band6
            }
        }
        set {
            switch band {
            case .ghz2_4: band24 = newValue
            case .ghz5: band5 = newValue
            case .ghz6: band6 = newValue
            }
        }
    }

    var domain: RegulatoryDomain { Regulatory.domain(country) }

    /// Changes the country and drops channels it doesn't allow. 6 GHz turns off where it's not allowed.
    mutating func setCountry(_ code: String) {
        country = code
        let d = Regulatory.domain(code)
        if band24.channels.isEmpty || band24.channels == [1, 6, 11] || band24.channels == [1, 5, 9, 13] {
            band24.channels = ChannelPlan.nonOverlapping24(d)
        }
        for band in WiFiBand.allCases {
            var p = self[band]
            let allowed = Set(d.channels(band))
            p.channels = p.channels.filter { allowed.contains($0) }
            if allowed.isEmpty { p.enabled = false }
            // Start within the country's EIRP limit with a typical 4 dBi antenna.
            if let e = Regulatory.maxEIRP(country: code, band: band, widthMHz: p.widthMHz) {
                p.maxTxDbm = min(p.maxTxDbm, (e - 4).rounded(.down))
                p.minTxDbm = min(p.minTxDbm, p.maxTxDbm)
            }
            self[band] = p
        }
    }

    /// The 20 MHz channels the plan may use in a band, after country, DFS and the surveyor's picks.
    func usableChannels(_ band: WiFiBand) -> [Int] {
        let p = self[band]
        guard p.enabled else { return [] }
        let allowed = domain.channels(band).filter { allowDFS || !Regulatory.isDFS($0, band: band) }
        return p.channels.isEmpty ? allowed : p.channels.filter { allowed.contains($0) }
    }

    /// Wide-channel blocks the plan may use in a band.
    func usableBlocks(_ band: WiFiBand) -> [ChannelBlock] {
        let usable = Set(usableChannels(band))
        let psc = Set(Regulatory.psc6)
        return ChannelPlan.blocks(band, width: self[band].widthMHz, domain: domain, allowDFS: allowDFS)
            .filter { $0.channels.allSatisfy { usable.contains($0) } }
            .filter { band != .ghz6 || pscOnly6 != true || $0.channels.contains { psc.contains($0) } }
            .map { b -> ChannelBlock in
                // With PSC only, a wide 6 GHz block is configured on its PSC channel.
                guard band == .ghz6, pscOnly6 == true, let p = b.channels.first(where: { psc.contains($0) }) else { return b }
                var c = b; c.primary = p; return c
            }
    }

    /// Maximum EIRP for a band at the site's width, dBm (country rules, typical values).
    func maxEIRP(_ band: WiFiBand) -> Double? {
        Regulatory.maxEIRP(country: country, band: band, widthMHz: self[band].widthMHz)
    }

    /// Highest transmit power a radio may use with an antenna of `gainDbi`: the site's maximum,
    /// lowered so the EIRP stays within the country's limit.
    func allowedTxDbm(_ band: WiFiBand, gainDbi: Double, widthMHz: Int? = nil) -> Double {
        let plan = self[band]
        guard let limit = Regulatory.maxEIRP(country: country, band: band, widthMHz: widthMHz ?? plan.widthMHz) else { return plan.maxTxDbm }
        return min(plan.maxTxDbm, limit - gainDbi)
    }

    var allProfiles: [RequirementProfile] { profiles.isEmpty ? RequirementProfile.builtIn : profiles }
    var allAreaTypes: [AreaType] { areaTypes.isEmpty ? AreaType.builtIn : areaTypes }

    func profile(_ id: String?) -> RequirementProfile? {
        guard let id else { return nil }
        return allProfiles.first { $0.id == id } ?? RequirementProfile.builtIn.first { $0.id == id }
    }

    func areaType(_ id: String?) -> AreaType? {
        guard let id else { return nil }
        return allAreaTypes.first { $0.id == id } ?? AreaType.builtIn.first { $0.id == id }
    }

    /// Problems with the settings, in words.
    func warnings() -> [String] {
        var out: [String] = []
        let d = domain
        for band in WiFiBand.allCases {
            let p = self[band]
            guard p.enabled else { continue }
            if !d.allows(band) { out.append("\(band.label) isn't allowed in \(d.name).") ; continue }
            if !ChannelPlan.widths(for: band).contains(p.widthMHz) { out.append("\(p.widthMHz) MHz isn't a valid width for \(band.label).") }
            if usableBlocks(band).isEmpty { out.append("No \(p.widthMHz) MHz channels left in \(band.label) with these picks.") }
            if p.minTxDbm > p.maxTxDbm { out.append("\(band.label): minimum power is above maximum.") }
            let blocks = usableBlocks(band).count
            if band == .ghz5 && blocks > 0 && blocks < 4 {
                out.append("Only \(blocks) channels at \(p.widthMHz) MHz in 5 GHz. Busy floors will have co-channel interference; consider a narrower width.")
            }
        }
        if band24.enabled && band24.widthMHz == 40 { out.append("40 MHz in 2.4 GHz leaves no non-overlapping channels. Use 20 MHz.") }
        if band24.enabled {
            let usable = usableChannels(.ghz2_4)
            let overlapping = zip(usable.sorted(), usable.sorted().dropFirst()).contains { $1 - $0 < 4 }
            if overlapping { out.append("2.4 GHz channels overlap (they should be at least 4 apart, e.g. 1, 6, 11).") }
        }
        for band in WiFiBand.allCases where self[band].enabled {
            if let e = maxEIRP(band), self[band].maxTxDbm + 4 > e {
                out.append(String(format: "%@: %.0f dBm with a typical 4 dBi antenna is above %@'s %.0f dBm EIRP limit. Radios are capped to stay within it.",
                                  band.label, self[band].maxTxDbm, domain.name, e))
            }
        }
        if band6.enabled && pscOnly6 == true && usableBlocks(.ghz6).isEmpty { out.append("No 6 GHz PSC channels left with these picks.") }
        if !WiFiBand.allCases.contains(where: { self[$0].enabled }) { out.append("No band is turned on.") }
        if profile(defaultProfileId) == nil { out.append("The default requirement profile no longer exists.") }
        return out
    }

    // Decode field by field so later additions don't break saved sites.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RFSettings()
        country = (try? c.decode(String.self, forKey: .country)) ?? d.country
        allowDFS = (try? c.decode(Bool.self, forKey: .allowDFS)) ?? d.allowDFS
        band24 = (try? c.decode(BandPlan.self, forKey: .band24)) ?? d.band24
        band5 = (try? c.decode(BandPlan.self, forKey: .band5)) ?? d.band5
        band6 = (try? c.decode(BandPlan.self, forKey: .band6)) ?? d.band6
        defaultProfileId = (try? c.decode(String.self, forKey: .defaultProfileId)) ?? d.defaultProfileId
        profiles = (try? c.decode([RequirementProfile].self, forKey: .profiles)) ?? []
        areaTypes = (try? c.decode([AreaType].self, forKey: .areaTypes)) ?? []
        notes = try? c.decode(String.self, forKey: .notes)
        propagation = try? c.decode(PropagationSettings.self, forKey: .propagation)
        pscOnly6 = try? c.decode(Bool.self, forKey: .pscOnly6)
    }
}

// MARK: Requirement profiles

/// A coverage target: what every point of an area must receive.
struct RequirementProfile: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// Strongest AP at every point, dBm.
    var minSignalDbm: Double
    /// Second-strongest AP, for roaming (voice), dBm.
    var minSecondarySignalDbm: Double?
    var minSNRDb: Double
    var minDataRateMbps: Double?
    /// For location: at least this many APs heard at `audibleLevelDbm`.
    var minAudibleAPs: Int?
    var audibleLevelDbm: Double?
    /// Most APs on the same channel heard above −85 dBm at a point.
    var maxCoChannelAPs: Int?
    /// Bands the target applies to.
    var bands: [WiFiBand]
    /// True for "no coverage needed" (plant rooms, lift shafts).
    var noCoverage: Bool = false
    var builtIn: Bool = false
    var notes: String?
    /// Capacity: most people (users) and devices one AP should serve. Nil: no capacity check.
    var maxUsersPerAP: Int? = nil
    var maxDevicesPerAP: Int? = nil

    var summary: String {
        if noCoverage { return "No coverage needed" }
        var parts = ["\(Int(minSignalDbm)) dBm"]
        if let s = minSecondarySignalDbm { parts.append("2nd AP \(Int(s)) dBm") }
        parts.append("SNR \(Int(minSNRDb)) dB")
        if let r = minDataRateMbps { parts.append("\(Int(r)) Mbps") }
        if let n = minAudibleAPs, let l = audibleLevelDbm { parts.append("\(n) APs at \(Int(l)) dBm") }
        if let d = maxDevicesPerAP { parts.append("≤\(d) devices per AP") }
        return parts.joined(separator: " · ")
    }

    static let builtIn: [RequirementProfile] = [
        RequirementProfile(id: "basic", name: "Basic connectivity", minSignalDbm: -75, minSecondarySignalDbm: nil, minSNRDb: 15,
                           minDataRateMbps: nil, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: 3,
                           bands: [.ghz2_4, .ghz5], builtIn: true, notes: "Guest areas, low use.", maxUsersPerAP: 40, maxDevicesPerAP: 60),
        RequirementProfile(id: "office_data", name: "Office data", minSignalDbm: -70, minSecondarySignalDbm: -75, minSNRDb: 20,
                           minDataRateMbps: 24, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: 2,
                           bands: [.ghz5, .ghz6], builtIn: true, notes: "Laptops and phones, web and cloud apps.", maxUsersPerAP: 25, maxDevicesPerAP: 50),
        RequirementProfile(id: "voice", name: "Voice and video calls", minSignalDbm: -67, minSecondarySignalDbm: -67, minSNRDb: 25,
                           minDataRateMbps: 12, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: 1,
                           bands: [.ghz5, .ghz6], builtIn: true, notes: "Wi-Fi calling, Teams and Zoom, VoWLAN handsets. Needs a second AP for roaming.", maxUsersPerAP: 20, maxDevicesPerAP: 40),
        RequirementProfile(id: "high_density", name: "High density", minSignalDbm: -65, minSecondarySignalDbm: -70, minSNRDb: 25,
                           minDataRateMbps: 54, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: 1,
                           bands: [.ghz5, .ghz6], builtIn: true, notes: "Auditoriums, classrooms, open plan with many devices.", maxUsersPerAP: 50, maxDevicesPerAP: 100),
        RequirementProfile(id: "location", name: "Location (RTLS)", minSignalDbm: -67, minSecondarySignalDbm: -72, minSNRDb: 20,
                           minDataRateMbps: nil, minAudibleAPs: 3, audibleLevelDbm: -75, maxCoChannelAPs: 2,
                           bands: [.ghz2_4, .ghz5], builtIn: true, notes: "At least three APs heard everywhere."),
        RequirementProfile(id: "scanners", name: "Scanners and IoT", minSignalDbm: -70, minSecondarySignalDbm: -75, minSNRDb: 20,
                           minDataRateMbps: nil, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: 2,
                           bands: [.ghz2_4, .ghz5], builtIn: true, notes: "Handheld scanners, vehicle terminals, sensors.", maxUsersPerAP: 30, maxDevicesPerAP: 60),
        RequirementProfile(id: "none", name: "No coverage needed", minSignalDbm: -100, minSecondarySignalDbm: nil, minSNRDb: 0,
                           minDataRateMbps: nil, minAudibleAPs: nil, audibleLevelDbm: nil, maxCoChannelAPs: nil,
                           bands: [], noCoverage: true, builtIn: true, notes: "Lift shafts, risers, plant rooms."),
    ]
}

// MARK: Area types

/// What a room is used for, and the requirement profile that comes with it.
struct AreaType: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var profileId: String
    /// Floor area per person, m², for capacity planning (Phase 3).
    var m2PerPerson: Double?
    var devicesPerPerson: Double?
    var symbol: String
    var outdoor: Bool = false
    var builtIn: Bool = false

    static let builtIn: [AreaType] = [
        AreaType(id: "office", name: "Office", profileId: "office_data", m2PerPerson: 10, devicesPerPerson: 2.5, symbol: "desktopcomputer", builtIn: true),
        AreaType(id: "open_plan", name: "Open plan", profileId: "office_data", m2PerPerson: 8, devicesPerPerson: 2.5, symbol: "person.3", builtIn: true),
        AreaType(id: "meeting", name: "Meeting room", profileId: "voice", m2PerPerson: 3, devicesPerPerson: 2, symbol: "person.2.wave.2", builtIn: true),
        AreaType(id: "auditorium", name: "Auditorium", profileId: "high_density", m2PerPerson: 1.2, devicesPerPerson: 1.5, symbol: "theatermasks", builtIn: true),
        AreaType(id: "classroom", name: "Classroom", profileId: "high_density", m2PerPerson: 2, devicesPerPerson: 1.5, symbol: "graduationcap", builtIn: true),
        AreaType(id: "corridor", name: "Corridor", profileId: "voice", m2PerPerson: nil, devicesPerPerson: nil, symbol: "arrow.left.and.right", builtIn: true),
        AreaType(id: "lobby", name: "Lobby and reception", profileId: "basic", m2PerPerson: 5, devicesPerPerson: 1.2, symbol: "door.revolving", builtIn: true),
        AreaType(id: "kitchen", name: "Kitchen and break area", profileId: "basic", m2PerPerson: 4, devicesPerPerson: 1, symbol: "cup.and.saucer", builtIn: true),
        AreaType(id: "retail", name: "Retail floor", profileId: "location", m2PerPerson: 5, devicesPerPerson: 1.2, symbol: "cart", builtIn: true),
        AreaType(id: "ward", name: "Patient ward", profileId: "voice", m2PerPerson: 8, devicesPerPerson: 2, symbol: "cross.case", builtIn: true),
        AreaType(id: "warehouse", name: "Warehouse", profileId: "scanners", m2PerPerson: 100, devicesPerPerson: 1, symbol: "shippingbox", builtIn: true),
        AreaType(id: "clean_room", name: "Clean room or lab", profileId: "office_data", m2PerPerson: 15, devicesPerPerson: 1.5, symbol: "flask", builtIn: true),
        AreaType(id: "storage", name: "Storage", profileId: "basic", m2PerPerson: nil, devicesPerPerson: nil, symbol: "archivebox", builtIn: true),
        AreaType(id: "server_room", name: "Server or comms room", profileId: "basic", m2PerPerson: nil, devicesPerPerson: nil, symbol: "server.rack", builtIn: true),
        AreaType(id: "bathroom", name: "Washroom", profileId: "none", m2PerPerson: nil, devicesPerPerson: nil, symbol: "drop", builtIn: true),
        AreaType(id: "plant", name: "Plant room, shaft or riser", profileId: "none", m2PerPerson: nil, devicesPerPerson: nil, symbol: "gearshape.2", builtIn: true),
        AreaType(id: "home", name: "Home living space", profileId: "office_data", m2PerPerson: 15, devicesPerPerson: 4, symbol: "sofa", builtIn: true),
        AreaType(id: "parking", name: "Parking", profileId: "basic", m2PerPerson: 50, devicesPerPerson: 1, symbol: "car", builtIn: true),
        AreaType(id: "outdoor", name: "Outdoor area", profileId: "basic", m2PerPerson: 10, devicesPerPerson: 1, symbol: "tree", outdoor: true, builtIn: true),
    ]

    /// Area type for a room's older free-text use ("office", "server_room", ...).
    static func forCategory(_ category: String?) -> String? {
        guard let c = category?.lowercased() else { return nil }
        switch c {
        case "office", "open_plan", "meeting", "corridor", "lobby", "kitchen", "bathroom", "storage",
             "server_room", "warehouse", "classroom", "ward", "retail", "auditorium", "outdoor", "parking":
            return c
        case "dining": return "kitchen"
        case "living", "bedroom": return "office"
        case "laundry": return "storage"
        case "garage", "parking_lot": return "parking"
        case "open_office": return "open_plan"
        default: return nil
        }
    }
}

enum RFPlanning {
    /// Where a room's target comes from, for the room screen.
    enum TargetSource: String { case room, areaType = "area_type", siteDefault = "site_default" }

    /// The room's area type: chosen, else derived from its older "use" field.
    static func areaType(of room: Room, rf: RFSettings) -> AreaType? {
        rf.areaType(room.areaTypeId ?? AreaType.forCategory(room.category))
    }

    /// The requirement a room is planned against: its own override, else its area type's, else the site default.
    static func requirement(for room: Room, rf: RFSettings) -> (profile: RequirementProfile, source: TargetSource) {
        if let p = rf.profile(room.requirementId) { return (p, .room) }
        if let a = areaType(of: room, rf: rf), let p = rf.profile(a.profileId) { return (p, .areaType) }
        return (rf.profile(rf.defaultProfileId) ?? RequirementProfile.builtIn[1], .siteDefault)
    }

    /// Problems with an AP's radios under the site settings.
    static func radioWarnings(_ ap: AccessPoint, rf: RFSettings, model: APModelSpec?) -> [String] {
        var out: [String] = []
        for r in ap.radios ?? [] where r.enabled {
            if let m = model, !m.supports(r.band) { out.append("\(m.model) has no \(r.band.label) radio.") ; continue }
            if !rf[r.band].enabled { out.append("\(r.band.label) is turned off in the site's RF settings.") }
            if let ch = r.channel {
                if !rf.domain.channels(r.band).contains(ch) {
                    out.append("Channel \(ch) isn't allowed in \(rf.domain.name).")
                } else if !rf.allowDFS && Regulatory.isDFS(ch, band: r.band) {
                    out.append("Channel \(ch) is a DFS channel, and DFS is off for this site.")
                }
            }
            if let w = r.widthMHz, !ChannelPlan.widths(for: r.band).contains(w) { out.append("\(w) MHz isn't valid in \(r.band.label).") }
            if r.band == .ghz6, rf.pscOnly6 == true, let ch = r.channel, (r.widthMHz ?? rf[.ghz6].widthMHz) == 20, !Regulatory.psc6.contains(ch) {
                out.append("Channel \(ch) isn't a 6 GHz PSC channel, and this site uses PSC only.")
            }
            if let p = r.txPowerDbm {
                let plan = rf[r.band]
                if p > plan.maxTxDbm || p < plan.minTxDbm {
                    out.append("\(r.band.label) power \(Int(p)) dBm is outside the site's \(Int(plan.minTxDbm))-\(Int(plan.maxTxDbm)) dBm.")
                }
                if let e = rf.maxEIRP(r.band) {
                    let gain = model?.peakGainDbi[r.band] ?? 4
                    if p + gain > e + 0.05 {
                        out.append(String(format: "%@ EIRP %.0f dBm (power plus %.0f dBi antenna) is above %@'s %.0f dBm limit.",
                                          r.band.label, p + gain, gain, rf.domain.name, e))
                    }
                }
                if let m = model, p > m.maxTxDbm[r.band], m.maxTxDbm[r.band] > 0 {
                    out.append("\(r.band.label) power is above the \(m.model)'s maximum of \(Int(m.maxTxDbm[r.band])) dBm.")
                }
            }
        }
        return out
    }
}

// MARK: AP radios and orientation

/// One radio of an AP, as configured (or planned).
struct APRadio: Codable, Hashable, Identifiable {
    var band: WiFiBand
    var enabled: Bool = true
    /// Primary 20 MHz channel.
    var channel: Int?
    var widthMHz: Int?
    var txPowerDbm: Double?

    var id: String { band.rawValue }
}

enum APOrientation {
    /// Plan direction for an azimuth: 0° points to plan +y (up on the plan), clockwise.
    static func direction(azimuthDeg: Double) -> Vec2 {
        let a = azimuthDeg * .pi / 180
        return Vec2(sin(a), cos(a))
    }

    /// Azimuth (0-360, clockwise from plan +y) that points from `a` toward `b`.
    static func azimuth(from a: Vec2, to b: Vec2) -> Double {
        let d = b - a
        var deg = atan2(d.x, d.y) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    static func normalized(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d
    }

    static func compass(_ deg: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int((normalized(deg) + 22.5) / 45) % 8]
    }
}
