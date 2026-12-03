import Foundation

// App-wide settings (Phase 1 sections). Stored by the app as JSON in UserDefaults
// (AppSettingsStore). Kept Foundation-only so the logic that reads them is testable.

enum UnitSystem: String, Codable, CaseIterable, Identifiable {
    case metric, imperial
    var id: String { rawValue }
    var label: String { self == .metric ? "Metric (m, m²)" : "Imperial (ft, ft²)" }
}

/// Formats lengths and areas for screens in the chosen unit system. Data files always stay in metres.
enum DisplayUnits {
    /// Set by the app from settings at launch and whenever the setting changes.
    static var system: UnitSystem = .metric
    /// Units of the site on screen when it overrides the app setting; nil outside a site.
    static var siteOverride: UnitSystem?

    static let feetPerMetre = 3.280839895

    /// "2.45 m" or "8′ 0″". Imperial lengths are feet and inches up to 100 ft, so a screen never mixes
    /// "8′ 6″" with "13.1 ft"; longer runs are whole feet ("328 ft").
    static func length(_ m: Double, digits: Int = 2) -> String {
        switch system {
        case .metric:
            return String(format: "%.\(digits)f m", m)
        case .imperial:
            let ft = m * feetPerMetre
            if abs(ft) < 99.9 {
                let totalIn = (abs(ft) * 12).rounded()
                let f = Int(totalIn) / 12, i = Int(totalIn) % 12
                return "\(m < 0 ? "-" : "")\(f)′ \(i)″"
            }
            return String(format: "%.0f ft", ft)
        }
    }

    /// Short length for small values: centimetres or inches.
    static func shortLength(_ m: Double) -> String {
        switch system {
        case .metric: return m < 1 ? "\(Int((m * 100).rounded())) cm" : String(format: "%.2f m", m)
        case .imperial:
            let inch = m * feetPerMetre * 12
            return inch < 24 ? String(format: "%.1f in", inch) : length(m)
        }
    }

    static func area(_ m2: Double) -> String {
        switch system {
        case .metric: return String(format: m2 < 100 ? "%.1f m²" : "%.0f m²", m2)
        case .imperial:
            let ft2 = m2 * feetPerMetre * feetPerMetre
            return String(format: ft2 < 1000 ? "%.1f ft²" : "%.0f ft²", ft2)
        }
    }

    static func volume(_ m3: Double) -> String {
        switch system {
        case .metric: return String(format: "%.0f m³", m3)
        case .imperial: return String(format: "%.0f ft³", m3 * pow(feetPerMetre, 3))
        }
    }

    static func point(_ x: Double, _ y: Double) -> String {
        switch system {
        case .metric: return String(format: "x %.2f, y %.2f m", x, y)
        case .imperial: return String(format: "x %.1f, y %.1f ft", x * feetPerMetre, y * feetPerMetre)
        }
    }

    /// Unit label for text fields that take a length.
    static var lengthUnit: String { system == .metric ? "m" : "ft" }
    static func toMetres(_ v: Double) -> Double { system == .metric ? v : v / feetPerMetre }
    static func fromMetres(_ m: Double) -> Double { system == .metric ? m : m * feetPerMetre }
}

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Match iPhone"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

enum DateFormatChoice: String, Codable, CaseIterable, Identifiable {
    case system, iso, dayMonthYear = "dmy", monthDayYear = "mdy"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Match iPhone"
        case .iso: return "2026-12-31"
        case .dayMonthYear: return "31/12/2026"
        case .monthDayYear: return "12/31/2026"
        }
    }
}

/// Formats dates for screens and reports in the chosen style. Data files always use ISO 8601.
enum DisplayDates {
    /// Set by the app from settings at launch and whenever the setting changes.
    static var choice: DateFormatChoice = .system

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f
    }

    private static var datePattern: String? {
        switch choice {
        case .system: return nil
        case .iso: return "yyyy-MM-dd"
        case .dayMonthYear: return "dd/MM/yyyy"
        case .monthDayYear: return "MM/dd/yyyy"
        }
    }

    /// "1 Dec 2026" or "2026-12-01".
    static func date(_ d: Date) -> String {
        guard let p = datePattern else {
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none
            return f.string(from: d)
        }
        return formatter(p).string(from: d)
    }

    /// Date and time: "1 Dec 2026 at 16:20" or "2026-12-01 16:20".
    static func dateTime(_ d: Date) -> String {
        guard let p = datePattern else {
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
            return f.string(from: d)
        }
        return formatter(p + " HH:mm").string(from: d)
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short
        return f.string(from: d)
    }
}

enum PhotoSize: Int, Codable, CaseIterable, Identifiable {
    /// Longest edge in pixels; 0 keeps the camera's full size.
    case original = 0, large = 3024, medium = 2048, small = 1280
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .original: return "Full size"
        case .large: return "Large (3024 px)"
        case .medium: return "Medium (2048 px)"
        case .small: return "Small (1280 px)"
        }
    }
    /// Size of the image scaled to fit this setting, or nil when it already fits.
    func fitted(width: Double, height: Double) -> (Double, Double)? {
        let edge = Double(rawValue)
        let longest = max(width, height)
        guard edge > 0, longest > edge else { return nil }
        let k = edge / longest
        return ((width * k).rounded(), (height * k).rounded())
    }
}

enum AutoBackup: String, Codable, CaseIterable, Identifiable {
    case off, afterEachVersion = "after_each_version", daily
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .afterEachVersion: return "After each saved version"
        case .daily: return "Once a day"
        }
    }
}

struct AppSettings: Codable, Hashable {
    // General
    var surveyorName: String = ""
    var company: String = ""
    var units: UnitSystem = .metric
    var dateFormat: DateFormatChoice = .system
    var appearance: AppearanceMode = .system

    // Scanning
    var defaultScanMode: ScanMode = .fromScratch
    var defaultFocus: Set<ScanFocus> = Set(ScanFocus.allCases)
    var autoVersionOnScan: Bool = true
    var haptics: Bool = true
    /// Live effects versus heat and battery (PowerPolicy). Never changes what a scan measures.
    var powerMode: PowerMode = .auto
    /// When the screen is kept from auto-locking.
    var keepAwake: KeepAwake = .whileOpen
    /// Moving background and liquid-metal logo (decorative; PowerPolicy can still stop it).
    var ambientMotion: AmbientMotion = .brief

    // Access point defaults
    var apVendor: String = ""
    var apModel: String = ""
    var apMountHeightM: Double = 2.7
    var apMounting: Mounting = .ceiling
    /// Tokens: {site} {building} {floor} {level} {n} {nn} {nnn}.
    var apNamePattern: String = "AP-L{level}-{nn}"
    /// Ask for a mount photo before an AP counts as complete.
    var requireMountPhoto: Bool = true

    // Export
    var exportFormats: [String] = []          // ExportFormat raw values; empty = all
    var exportPxPerM: Double = 50
    var exportIncludePhotos: Bool = true
    var exportIncludeRawScans: Bool = true

    // Storage and backup
    var autoBackup: AutoBackup = .afterEachVersion
    var keepBackupsPerSite: Int = 5
    /// Photos and meshes are kept for the newest N versions of each floor; older versions keep
    /// their plan data only. 0 keeps everything.
    var keepMediaVersions: Int = 0
    /// Longest edge of photos saved into a site; smaller photos make smaller backups.
    var photoSize: PhotoSize = .medium
    /// JPEG quality for saved photos, 0.5 to 1.
    var photoQuality: Double = 0.8

    // Phase 2: RF, catalogue, cabling, export presets
    /// Country for new sites' RF settings.
    var defaultCountry: String = "US"
    /// Catalogue model ids the team deploys; they come first in pickers.
    var favouriteModels: [String] = []
    var cableSlackM: Double = 5
    var cablePatchAllowanceM: Double = 10
    /// Tray height when a floor has no ceiling height.
    var cableTrayHeightM: Double = 3
    var cableType: String = "Cat6A"
    /// Cable length rules (TIA-568 / ISO 11801 defaults): warn from, permanent link limit, channel limit.
    var cableWarnM: Double = 80
    var cableLinkLimitM: Double = 90
    var cableChannelLimitM: Double = 100
    var customExportPresets: [ExportPreset] = []
    var defaultExportPresetId: String? = nil

    // Phase 1 gap: first-run onboarding
    var onboardingDone: Bool = false

    // Device detection, what a scan keeps, and views
    var detectionMode: DetectionMode = .live
    /// Detections below this confidence are not shown or saved.
    var detectionMinConfidence: Double = 0.35
    /// Take one photo of each new device during a live scan (at most 40 per scan).
    var detectionPhotos: Bool = true
    /// Open the review (devices and what to keep) when a scan finishes.
    var reviewAfterScan: Bool = true
    /// What a scan keeps when the review is skipped, and what the review starts with.
    var retention: ScanRetention = ScanRetention()
    /// Default view and layers for 2D and 3D.
    var views: ViewPrefs = ViewPrefs()
    /// Device families that go on the blueprint and plan exports when confirmed. Each device can
    /// still be kept or left out on its own.
    var devicePlanFamilies: Set<DeviceFamily> = Set(DeviceFamily.allCases)

    init() {}

    // Decode field by field so settings saved by an older build keep working when fields are added.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.defaultsValue
        surveyorName = (try? c.decode(String.self, forKey: .surveyorName)) ?? d.surveyorName
        company = (try? c.decode(String.self, forKey: .company)) ?? d.company
        units = (try? c.decode(UnitSystem.self, forKey: .units)) ?? d.units
        dateFormat = (try? c.decode(DateFormatChoice.self, forKey: .dateFormat)) ?? d.dateFormat
        appearance = (try? c.decode(AppearanceMode.self, forKey: .appearance)) ?? d.appearance
        defaultScanMode = (try? c.decode(ScanMode.self, forKey: .defaultScanMode)) ?? d.defaultScanMode
        defaultFocus = (try? c.decode(Set<ScanFocus>.self, forKey: .defaultFocus)) ?? d.defaultFocus
        autoVersionOnScan = (try? c.decode(Bool.self, forKey: .autoVersionOnScan)) ?? d.autoVersionOnScan
        haptics = (try? c.decode(Bool.self, forKey: .haptics)) ?? d.haptics
        powerMode = (try? c.decode(PowerMode.self, forKey: .powerMode)) ?? d.powerMode
        keepAwake = (try? c.decode(KeepAwake.self, forKey: .keepAwake)) ?? d.keepAwake
        ambientMotion = (try? c.decode(AmbientMotion.self, forKey: .ambientMotion)) ?? d.ambientMotion
        apVendor = (try? c.decode(String.self, forKey: .apVendor)) ?? d.apVendor
        apModel = (try? c.decode(String.self, forKey: .apModel)) ?? d.apModel
        apMountHeightM = (try? c.decode(Double.self, forKey: .apMountHeightM)) ?? d.apMountHeightM
        apMounting = (try? c.decode(Mounting.self, forKey: .apMounting)) ?? d.apMounting
        apNamePattern = (try? c.decode(String.self, forKey: .apNamePattern)) ?? d.apNamePattern
        requireMountPhoto = (try? c.decode(Bool.self, forKey: .requireMountPhoto)) ?? d.requireMountPhoto
        exportFormats = (try? c.decode([String].self, forKey: .exportFormats)) ?? d.exportFormats
        exportPxPerM = (try? c.decode(Double.self, forKey: .exportPxPerM)) ?? d.exportPxPerM
        exportIncludePhotos = (try? c.decode(Bool.self, forKey: .exportIncludePhotos)) ?? d.exportIncludePhotos
        exportIncludeRawScans = (try? c.decode(Bool.self, forKey: .exportIncludeRawScans)) ?? d.exportIncludeRawScans
        autoBackup = (try? c.decode(AutoBackup.self, forKey: .autoBackup)) ?? d.autoBackup
        keepBackupsPerSite = (try? c.decode(Int.self, forKey: .keepBackupsPerSite)) ?? d.keepBackupsPerSite
        keepMediaVersions = (try? c.decode(Int.self, forKey: .keepMediaVersions)) ?? d.keepMediaVersions
        photoSize = (try? c.decode(PhotoSize.self, forKey: .photoSize)) ?? d.photoSize
        photoQuality = (try? c.decode(Double.self, forKey: .photoQuality)) ?? d.photoQuality
        defaultCountry = (try? c.decode(String.self, forKey: .defaultCountry)) ?? d.defaultCountry
        favouriteModels = (try? c.decode([String].self, forKey: .favouriteModels)) ?? d.favouriteModels
        cableSlackM = (try? c.decode(Double.self, forKey: .cableSlackM)) ?? d.cableSlackM
        cablePatchAllowanceM = (try? c.decode(Double.self, forKey: .cablePatchAllowanceM)) ?? d.cablePatchAllowanceM
        cableTrayHeightM = (try? c.decode(Double.self, forKey: .cableTrayHeightM)) ?? d.cableTrayHeightM
        cableType = (try? c.decode(String.self, forKey: .cableType)) ?? d.cableType
        cableWarnM = (try? c.decode(Double.self, forKey: .cableWarnM)) ?? d.cableWarnM
        cableLinkLimitM = (try? c.decode(Double.self, forKey: .cableLinkLimitM)) ?? d.cableLinkLimitM
        cableChannelLimitM = (try? c.decode(Double.self, forKey: .cableChannelLimitM)) ?? d.cableChannelLimitM
        customExportPresets = (try? c.decode([ExportPreset].self, forKey: .customExportPresets)) ?? d.customExportPresets
        defaultExportPresetId = try? c.decode(String.self, forKey: .defaultExportPresetId)
        // Settings saved before onboarding existed belong to someone who already set the app up.
        onboardingDone = (try? c.decode(Bool.self, forKey: .onboardingDone)) ?? true
        detectionMode = (try? c.decode(DetectionMode.self, forKey: .detectionMode)) ?? d.detectionMode
        detectionMinConfidence = (try? c.decode(Double.self, forKey: .detectionMinConfidence)) ?? d.detectionMinConfidence
        detectionPhotos = (try? c.decode(Bool.self, forKey: .detectionPhotos)) ?? d.detectionPhotos
        reviewAfterScan = (try? c.decode(Bool.self, forKey: .reviewAfterScan)) ?? d.reviewAfterScan
        retention = (try? c.decode(ScanRetention.self, forKey: .retention)) ?? d.retention
        views = (try? c.decode(ViewPrefs.self, forKey: .views)) ?? d.views
        devicePlanFamilies = (try? c.decode(Set<DeviceFamily>.self, forKey: .devicePlanFamilies)) ?? d.devicePlanFamilies
    }

    /// Built-in presets first, then the team's own.
    var exportPresets: [ExportPreset] { ExportPreset.builtIn + customExportPresets }

    /// A new cable run with the cabling defaults.
    func cableDefaults() -> CableRun {
        CableRun(id: "", apId: "", closetId: "", slackM: cableSlackM, patchAllowanceM: cablePatchAllowanceM, cableType: cableType)
    }

    private static let defaultsValue = AppSettings()

    /// These settings with a site's overrides applied (units, AP and cable defaults).
    func effective(for project: SiteProject?) -> AppSettings {
        guard let d = project?.siteDefaults else { return self }
        var s = self
        if let v = d.units { s.units = v }
        if let v = d.apVendor { s.apVendor = v }
        if let v = d.apModel { s.apModel = v }
        if let v = d.apMountHeightM { s.apMountHeightM = v }
        if let v = d.apMounting { s.apMounting = v }
        if let v = d.apNamePattern, !v.trimmingCharacters(in: .whitespaces).isEmpty { s.apNamePattern = v }
        if let v = d.cableType, !v.isEmpty { s.cableType = v }
        return s
    }

    /// Pushes the settings that non-view code reads into their static homes.
    func applyGlobals() {
        DisplayUnits.system = DisplayUnits.siteOverride ?? units
        DisplayDates.choice = dateFormat
        CablePlanner.setLimits(warnM: cableWarnM, linkM: cableLinkLimitM, channelM: cableChannelLimitM)
    }

    /// The New Scan sheet starts with these.
    var scanSetup: ScanSetup {
        var s = ScanSetup.defaults(for: defaultScanMode)
        if !defaultFocus.isEmpty { s.focus = defaultFocus }
        return s
    }
}

// MARK: AP names

enum APNaming {
    static let tokens = ["{site}", "{building}", "{floor}", "{level}", "{n}", "{nn}", "{nnn}"]

    /// Fills a name pattern. `index` is 1-based.
    static func name(pattern: String, site: String, building: String, floor: String, level: Int, index: Int) -> String {
        let p = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? "AP-L{level}-{nn}" : pattern
        return p
            .replacingOccurrences(of: "{site}", with: compact(site))
            .replacingOccurrences(of: "{building}", with: compact(building))
            .replacingOccurrences(of: "{floor}", with: compact(floor))
            .replacingOccurrences(of: "{level}", with: "\(level)")
            .replacingOccurrences(of: "{nnn}", with: String(format: "%03d", index))
            .replacingOccurrences(of: "{nn}", with: String(format: "%02d", index))
            .replacingOccurrences(of: "{n}", with: "\(index)")
    }

    /// The next free name on a floor: counts up from the floor's AP count until the name is unused in the site.
    static func next(pattern: String, project: SiteProject, floor: Floor) -> String {
        let used = Set(project.floors.flatMap { $0.accessPoints.map { $0.name.lowercased() } })
        let building = SiteHierarchy.building(of: floor, in: project)?.name ?? ""
        var i = floor.accessPoints.count + 1
        while true {
            let n = name(pattern: pattern, site: project.name, building: building, floor: floor.name, level: floor.level, index: i)
            if !used.contains(n.lowercased()) || i > 9999 { return n }
            i += 1
        }
    }

    /// Names go on device labels and into the NMS: keep them short and free of spaces.
    private static func compact(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: "")
    }
}

// MARK: AP label scanning

/// Reads a MAC address and serial number out of a scanned label (QR payload, barcode or text).
enum APLabelParser {
    struct Result: Hashable { var mac: String?; var serial: String? }

    static func parse(_ raw: String) -> Result {
        var r = Result()
        let text = raw.replacingOccurrences(of: "\r", with: "\n")

        // 1. Labelled fields: "MAC: …", "S/N: …", "SN=…", "Serial Number …", also inside URLs (?sn=…&mac=…).
        let fields = text.components(separatedBy: CharacterSet(charactersIn: "\n;,|&?"))
        for f in fields {
            let parts = f.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "=" || $0 == "\t" }).map(String.init)
            let key: String, value: String
            if parts.count == 2 {
                key = parts[0]; value = parts[1]
            } else {
                // "SN ABC123" or "MAC 001122334455": key then whitespace.
                let ws = f.split(maxSplits: 1, whereSeparator: { $0 == " " }).map(String.init)
                guard ws.count == 2 else { continue }
                key = ws[0]; value = ws[1]
            }
            let k = key.lowercased().filter { $0.isLetter }
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if r.mac == nil, k.hasSuffix("mac") || k == "ethmac" || k == "macaddress" || k == "basemac" {
                if let m = mac(in: v) { r.mac = m }
            } else if r.serial == nil, ["sn", "serial", "serialnumber", "serialno", "psn", "snr"].contains(k) || k.hasPrefix("serial") {
                let s = v.split(whereSeparator: { $0 == " " }).first.map(String.init) ?? v
                if s.count >= 4 { r.serial = s.uppercased() }
            }
        }

        // 2. Unlabelled: a bare MAC anywhere in the text.
        if r.mac == nil { r.mac = mac(in: text) }

        // 3. Unlabelled serial: a single alphanumeric token of 8–20 characters with letters and digits
        //    that isn't the MAC (typical of a 1D barcode payload).
        if r.serial == nil {
            let tokens = text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            let macHex = r.mac?.replacingOccurrences(of: ":", with: "").uppercased()
            let candidates = tokens.filter { t in
                (8...20).contains(t.count) && t.contains(where: { $0.isLetter }) && t.contains(where: { $0.isNumber })
                    && t.uppercased() != macHex && !(t.count == 12 && t.allSatisfy { $0.isHexDigit })
            }
            if candidates.count == 1 { r.serial = candidates[0].uppercased() }
        }
        return r
    }

    /// Finds a MAC address ("AA:BB:CC:DD:EE:FF", "AA-BB-…", "AABB.CCDD.EEFF", "AABBCCDDEEFF") and normalises it.
    static func mac(in text: String) -> String? {
        let tokens = text.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: ":-.")))
        for t in tokens {
            let stripped = t.trimmingCharacters(in: CharacterSet(charactersIn: ":-."))
            let hex = stripped.filter { $0.isHexDigit }
            guard hex.count == 12, hex.count == stripped.filter({ $0 != ":" && $0 != "-" && $0 != "." }).count else { continue }
            return normalizeMAC(hex)
        }
        return nil
    }

    static func normalizeMAC(_ s: String) -> String {
        let h = s.lowercased().filter { $0.isHexDigit }
        guard h.count == 12 else { return s.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        var i = h.startIndex
        while i < h.endIndex {
            let j = h.index(i, offsetBy: 2)
            out.append(String(h[i..<j]))
            i = j
        }
        return out.joined(separator: ":")
    }
}
