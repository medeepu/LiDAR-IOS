import Foundation

// Device and appliance catalogue: vendor models of the IT, IoT and household equipment a survey
// finds, with size, mounting, power and what each one does to Wi-Fi (extra loss behind it, or
// interference). Works like the AP catalogue: a built-in starter set, models added or changed on
// the phone merged over it by id, and JSON import and export to share a team's list.
// Foundation only.

struct DeviceModelSpec: Codable, Hashable, Identifiable {
    var id: String
    var vendor: String
    var model: String
    var category: DeviceCategory
    /// Outside size in metres (width × depth × height), when known.
    var widthM: Double?
    var depthM: Double?
    var heightM: Double?
    var mounting: DeviceMounting = .wall
    /// Typical PoE draw in watts (nil: not PoE-powered or not known).
    var poeW: Double?
    /// Radios it has ("Wi-Fi 2.4 GHz", "BLE", "Zigbee", "DECT 1.9 GHz"...).
    var radios: [String] = []
    /// Extra loss in dB for signal passing through or behind it, at 5 GHz (big metal bodies).
    var blockingDb: Double?
    /// What it does to Wi-Fi, in a sentence (interference, shadowing).
    var rfNote: String?
    var notes: String?
    /// "starter", "custom" or "file: name.json".
    var source: String = "custom"

    var title: String {
        let t = [vendor, model].filter { !$0.isEmpty }.joined(separator: " ")
        return t.isEmpty ? category.title : t
    }
    var family: DeviceFamily { category.family }
    /// True when it affects Wi-Fi planning (interference or noticeable blocking).
    var affectsRF: Bool { (blockingDb ?? 0) >= 3 || !(rfNote ?? "").isEmpty }

    var sizeText: String? {
        guard let w = widthM, let h = heightM else { return nil }
        let d = depthM.map { String(format: " × %.2f", $0) } ?? ""
        return String(format: "%.2f", w) + d + String(format: " × %.2f m", h)
    }

    init(id: String, vendor: String, model: String, category: DeviceCategory, widthM: Double? = nil, depthM: Double? = nil,
         heightM: Double? = nil, mounting: DeviceMounting = .wall, poeW: Double? = nil, radios: [String] = [],
         blockingDb: Double? = nil, rfNote: String? = nil, notes: String? = nil, source: String = "custom") {
        self.id = id; self.vendor = vendor; self.model = model; self.category = category
        self.widthM = widthM; self.depthM = depthM; self.heightM = heightM; self.mounting = mounting
        self.poeW = poeW; self.radios = radios; self.blockingDb = blockingDb; self.rfNote = rfNote
        self.notes = notes; self.source = source
    }

    // Tolerant decoding: files from other tools or older versions may leave fields out.
    enum CodingKeys: String, CodingKey {
        case id, vendor, model, category, widthM, depthM, heightM, mounting, poeW, radios, blockingDb, rfNote, notes, source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        vendor = (try? c.decode(String.self, forKey: .vendor)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        category = (try? c.decode(DeviceCategory.self, forKey: .category)) ?? .other
        widthM = try? c.decode(Double.self, forKey: .widthM)
        depthM = try? c.decode(Double.self, forKey: .depthM)
        heightM = try? c.decode(Double.self, forKey: .heightM)
        mounting = (try? c.decode(DeviceMounting.self, forKey: .mounting)) ?? .wall
        poeW = try? c.decode(Double.self, forKey: .poeW)
        radios = (try? c.decode([String].self, forKey: .radios)) ?? []
        blockingDb = try? c.decode(Double.self, forKey: .blockingDb)
        rfNote = try? c.decode(String.self, forKey: .rfNote)
        notes = try? c.decode(String.self, forKey: .notes)
        source = (try? c.decode(String.self, forKey: .source)) ?? "custom"
    }
}

enum DeviceMounting: String, Codable, CaseIterable, Identifiable, Hashable {
    case ceiling, wall, desk, floor, rack, pole
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ceiling: return "Ceiling"
        case .wall: return "Wall"
        case .desk: return "Desk or counter"
        case .floor: return "Floor-standing"
        case .rack: return "Rack"
        case .pole: return "Pole or outdoor"
        }
    }
}

enum DeviceCatalog {
    struct File: Codable {
        var format = "sitescan-device-catalog"
        var version = 1
        var models: [DeviceModelSpec]
    }

    struct MergeResult: Hashable {
        var added = 0
        var updated = 0
        var unchanged = 0
    }

    static func encode(_ models: [DeviceModelSpec]) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(File(models: models))
    }

    /// Reads a catalogue file, or a bare array of models.
    static func decode(_ data: Data) throws -> [DeviceModelSpec] {
        let dec = JSONDecoder()
        if let f = try? dec.decode(File.self, from: data) { return f.models }
        return try dec.decode([DeviceModelSpec].self, from: data)
    }

    /// `local` over `base` by id. Returns the merged list (sorted by family, vendor, model) and counts.
    static func merge(_ local: [DeviceModelSpec], into base: [DeviceModelSpec]) -> (list: [DeviceModelSpec], result: MergeResult) {
        var byId = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var r = MergeResult()
        for m in local {
            if let old = byId[m.id] { if old == m { r.unchanged += 1 } else { r.updated += 1 } } else { r.added += 1 }
            byId[m.id] = m
        }
        let order = Dictionary(uniqueKeysWithValues: DeviceFamily.allCases.enumerated().map { ($1, $0) })
        let list = byId.values.sorted {
            let a = order[$0.family] ?? 0, b = order[$1.family] ?? 0
            if a != b { return a < b }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        return (list, r)
    }

    static func search(_ models: [DeviceModelSpec], text: String, family: DeviceFamily?, rfOnly: Bool = false) -> [DeviceModelSpec] {
        let q = text.trimmingCharacters(in: .whitespaces)
        return models.filter { m in
            (family == nil || m.family == family) && (!rfOnly || m.affectsRF) &&
            (q.isEmpty || m.title.localizedCaseInsensitiveContains(q) || m.category.title.localizedCaseInsensitiveContains(q))
        }
    }

    /// Catalogue models of a device type, for linking a detected device.
    static func models(for category: DeviceCategory, in models: [DeviceModelSpec]) -> [DeviceModelSpec] {
        models.filter { $0.category == category }
    }

    /// A new blank model of a type, prefilled from the type's defaults.
    static func blank(_ category: DeviceCategory = .camera, at date: Date = Date()) -> DeviceModelSpec {
        DeviceModelSpec(id: "custom-dev-\(Int(date.timeIntervalSince1970))", vendor: "", model: "", category: category,
                        mounting: category.isCeilingMounted ? .ceiling : .wall,
                        poeW: category.typicalPoEW > 0 ? category.typicalPoEW : nil, source: "custom")
    }

    // MARK: Starter set
    //
    // Typical, rounded values for common models: check sizes and power against the datasheet.
    // Blocking values are planning guesses for a signal passing through or just behind the
    // object at 5 GHz (big metal bodies shadow; small plastic ones don't matter).

    private static func m(_ id: String, _ vendor: String, _ model: String, _ c: DeviceCategory, _ w: Double?, _ d: Double?, _ h: Double?,
                          _ mount: DeviceMounting, poe: Double? = nil, radios: [String] = [], block: Double? = nil,
                          rf: String? = nil, notes: String? = nil) -> DeviceModelSpec {
        DeviceModelSpec(id: id, vendor: vendor, model: model, category: c, widthM: w, depthM: d, heightM: h, mounting: mount,
                        poeW: poe, radios: radios, blockingDb: block, rfNote: rf, notes: notes, source: "starter")
    }

    static let starter: [DeviceModelSpec] = [
        // Network
        m("cisco-c9300-48p", "Cisco", "Catalyst 9300-48P", .networkSwitch, 0.445, 0.45, 0.044, .rack, notes: "48 × PoE+, 1RU"),
        m("cisco-c9200l-24p", "Cisco", "Catalyst 9200L-24P", .networkSwitch, 0.445, 0.29, 0.044, .rack, notes: "24 × PoE+, 1RU"),
        m("aruba-cx6100-48g", "HPE Aruba", "CX 6100 48G Class4 PoE", .networkSwitch, 0.442, 0.255, 0.044, .rack),
        m("meraki-ms120-8fp", "Cisco Meraki", "MS120-8FP", .networkSwitch, 0.25, 0.21, 0.044, .desk, notes: "Compact 8-port PoE"),
        m("unifi-usw-pro-24-poe", "Ubiquiti", "USW-Pro-24-PoE", .networkSwitch, 0.442, 0.4, 0.044, .rack),
        m("fortigate-60f", "Fortinet", "FortiGate 60F", .firewall, 0.216, 0.161, 0.037, .desk),
        m("meraki-mx68", "Cisco Meraki", "MX68", .firewall, 0.249, 0.144, 0.035, .desk),
        m("generic-rack-42u", "Generic", "42U network rack", .rack, 0.6, 1.0, 2.0, .floor, block: 20,
          rf: "A metal cabinet: shadows Wi-Fi behind it. Don't mount APs on or just behind it."),
        m("generic-wall-cabinet-12u", "Generic", "12U wall cabinet", .rack, 0.6, 0.45, 0.64, .wall, block: 15,
          rf: "Metal cabinet: shadows Wi-Fi behind it."),
        m("generic-patch-panel-24", "Generic", "24-port Cat6A patch panel", .patchPanel, 0.483, 0.1, 0.044, .rack),
        m("generic-rj45-outlet", "Generic", "RJ45 wall outlet", .networkJack, 0.086, 0.04, 0.086, .wall),
        m("ubiquiti-nanobeam-5ac", "Ubiquiti", "NanoBeam 5AC", .wirelessBridge, 0.32, 0.18, 0.32, .pole, poe: 8.5,
          radios: ["5 GHz point-to-point"], rf: "Narrow 5 GHz beam; check its channel doesn't overlap the indoor plan near windows."),
        // Security
        m("axis-p3265-lve", "Axis", "P3265-LVE dome", .camera, 0.15, 0.15, 0.12, .ceiling, poe: 12.95),
        m("hikvision-ds2cd2143g2", "Hikvision", "DS-2CD2143G2-I dome", .camera, 0.11, 0.11, 0.08, .ceiling, poe: 6),
        m("meraki-mv13", "Cisco Meraki", "MV13", .camera, 0.12, 0.12, 0.1, .ceiling, poe: 12.95, radios: ["BLE"]),
        m("verkada-cd42", "Verkada", "CD42 dome", .camera, 0.15, 0.15, 0.1, .ceiling, poe: 12.95),
        m("hid-signo-20", "HID", "Signo 20 reader", .accessReader, 0.05, 0.03, 0.15, .wall, poe: 6, radios: ["NFC", "BLE"]),
        m("2n-ip-verso", "2N", "IP Verso intercom", .intercom, 0.11, 0.04, 0.24, .wall, poe: 13),
        m("generic-pir", "Generic", "PIR motion sensor", .motionSensor, 0.06, 0.04, 0.1, .wall),
        // Building and IoT
        m("generic-smoke-detector", "Generic", "Optical smoke detector", .smokeDetector, 0.11, 0.11, 0.05, .ceiling),
        m("google-nest-thermostat", "Google", "Nest Thermostat", .thermostat, 0.085, 0.027, 0.085, .wall, radios: ["Wi-Fi 2.4 GHz", "BLE", "Thread"]),
        m("meraki-mt10", "Cisco Meraki", "MT10 temperature sensor", .environmentSensor, 0.06, 0.02, 0.06, .wall, radios: ["BLE"]),
        m("generic-zigbee-gateway", "Generic", "Zigbee / BLE IoT gateway", .iotGateway, 0.1, 0.1, 0.03, .ceiling, poe: 4,
          radios: ["Zigbee 2.4 GHz", "BLE"], rf: "Zigbee and BLE share 2.4 GHz with Wi-Fi; keep Zigbee on channels 15, 20, 25 or 26."),
        m("assa-abloy-smart-lock", "ASSA ABLOY", "Wireless door lock", .smartLock, 0.08, 0.06, 0.28, .wall, radios: ["BLE"]),
        // Displays and AV
        m("samsung-qm65", "Samsung", "QM65 65\" display", .display, 1.45, 0.06, 0.83, .wall, block: 6,
          rf: "Metal back panel: some shadowing for an AP mounted right behind it."),
        m("lg-55-smart-tv", "LG", "55\" smart TV", .television, 1.23, 0.05, 0.71, .wall, radios: ["Wi-Fi", "BLE"], block: 5),
        m("epson-eb-l520u", "Epson", "EB-L520U projector", .projector, 0.44, 0.3, 0.13, .ceiling),
        m("poly-studio-x50", "Poly", "Studio X50", .videoConference, 0.84, 0.08, 0.12, .wall, poe: 30, radios: ["Wi-Fi", "BLE"]),
        m("sonos-era-100", "Sonos", "Era 100", .speaker, 0.12, 0.13, 0.18, .desk, radios: ["Wi-Fi", "BLE"]),
        // Endpoints
        m("hp-laserjet-m507", "HP", "LaserJet Enterprise M507", .printer, 0.42, 0.38, 0.29, .desk, radios: ["Wi-Fi Direct"],
          rf: "Wi-Fi Direct printers can beacon their own network; turn it off where the channel plan is tight."),
        m("cisco-8845", "Cisco", "IP Phone 8845", .voipPhone, 0.26, 0.2, 0.2, .desk, poe: 6.9),
        m("dell-optiplex-micro", "Dell", "OptiPlex Micro", .computer, 0.18, 0.18, 0.036, .desk),
        m("generic-pos-kiosk", "Generic", "Self-service kiosk", .kiosk, 0.6, 0.5, 1.7, .floor, block: 10,
          rf: "Steel body: shadows Wi-Fi behind it."),
        // Power
        m("apc-smt1500rmi2u", "APC", "Smart-UPS 1500 2U", .ups, 0.432, 0.457, 0.089, .rack, block: 4),
        m("apc-ap7920b", "APC", "Switched rack PDU", .pdu, 0.483, 0.2, 0.044, .rack),
        // Appliances
        m("generic-microwave", "Generic", "Microwave oven (domestic)", .microwave, 0.48, 0.36, 0.28, .desk, block: 8,
          rf: "Leaks 2.4 GHz energy while running, strongest on channels 6 to 11 within a few metres. Keep APs 3 m or more away and prefer 5 and 6 GHz in kitchens and break rooms."),
        m("generic-microwave-commercial", "Generic", "Microwave oven (commercial)", .microwave, 0.52, 0.48, 0.34, .desk, block: 10,
          rf: "Higher power than domestic ovens: noticeable 2.4 GHz interference across the band nearby while running."),
        m("generic-fridge", "Generic", "Refrigerator", .refrigerator, 0.6, 0.65, 1.8, .floor, block: 15,
          rf: "Large metal and water mass: a strong shadow behind it. Not an interference source."),
        m("generic-vending", "Generic", "Vending machine", .refrigerator, 0.9, 0.8, 1.83, .floor, block: 18,
          rf: "Steel cabinet: a strong shadow behind it. Some machines also carry their own cellular or Wi-Fi modem."),
        m("gigaset-n870-ip", "Gigaset", "N870 IP Pro DECT base", .cordlessPhone, 0.15, 0.04, 0.2, .ceiling, poe: 5,
          radios: ["DECT 1.9 GHz"], rf: "DECT (1.88 to 1.9 GHz in Europe) doesn't use the Wi-Fi bands. Older 2.4 GHz cordless phones in some countries do and interfere."),
        m("generic-24ghz-video-sender", "Generic", "2.4 GHz wireless video sender / baby monitor", .cordlessPhone, 0.1, 0.05, 0.12, .desk,
          radios: ["2.4 GHz analogue"], rf: "A continuous 2.4 GHz transmitter: can block several Wi-Fi channels. Replace or move away from APs."),
    ]
}
