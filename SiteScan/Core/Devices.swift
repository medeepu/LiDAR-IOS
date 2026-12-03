import Foundation

// IT and IoT equipment found during or after a scan: access points, cameras, switches, racks,
// printers, displays, readers, sensors and so on. Each one has a place on the plan (and a height),
// a category, a confidence, where the evidence came from, and a review status the surveyor sets.
//
// What finds them (see DetectionReliability for how far each can be trusted):
//  - RoomPlan's own object categories (it recognises televisions; tall storage boxes of rack size
//    are flagged as possible racks).
//  - The LiDAR mesh: small objects hanging just below the ceiling (APs, detectors, dome cameras,
//    sensors). The mesh finds that something is there; what it is stays for the surveyor or a model.
//  - Text and barcodes on labels read by Vision (vendor names, model numbers, MAC, serial).
//  - An optional object-detection model (Core ML) the team trains on its own devices.
// All of this runs on the phone; nothing leaves it.

/// Broad groups, for filters and colours.
enum DeviceFamily: String, Codable, CaseIterable, Identifiable, Hashable {
    case network, security, building, av, endpoints, power, appliances, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .network: return "Network"
        case .security: return "Security"
        case .building: return "Building and IoT"
        case .av: return "Displays and AV"
        case .endpoints: return "Endpoints"
        case .power: return "Power"
        case .appliances: return "Appliances"
        case .other: return "Unidentified"
        }
    }
    var colorHex: String {
        switch self {
        case .network: return "#2EBD85"
        case .security: return "#F26B5B"
        case .building: return "#F5B841"
        case .av: return "#6FA8FF"
        case .endpoints: return "#B48CFF"
        case .power: return "#FF9F43"
        case .appliances: return "#3FB5C4"
        case .other: return "#9AA3AD"
        }
    }
    var symbol: String {
        switch self {
        case .network: return "network"
        case .security: return "lock.shield"
        case .building: return "building.2"
        case .av: return "tv"
        case .endpoints: return "desktopcomputer"
        case .power: return "bolt"
        case .appliances: return "refrigerator"
        case .other: return "questionmark.circle"
        }
    }
}

/// How far detection of a category can be trusted on the phone, without a team-trained model.
enum DetectionReliability: Int, Codable, Comparable, CaseIterable {
    case low = 0, fair, good, high
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var label: String {
        switch self {
        case .low: return "Low"
        case .fair: return "Fair"
        case .good: return "Good"
        case .high: return "High"
        }
    }
}

enum DeviceCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    // Network
    case accessPoint = "access_point", networkSwitch = "switch", router, firewall, rack
    case patchPanel = "patch_panel", networkJack = "network_jack", wirelessBridge = "wireless_bridge"
    // Security
    case camera, accessReader = "access_reader", intercom, alarmPanel = "alarm_panel", motionSensor = "motion_sensor"
    // Building and IoT
    case smokeDetector = "smoke_detector", thermostat, environmentSensor = "environment_sensor"
    case smartLock = "smart_lock", iotGateway = "iot_gateway"
    // AV
    case display, television, projector, speaker, videoConference = "video_conference"
    // Endpoints
    case printer, computer, voipPhone = "voip_phone", kiosk
    // Power
    case ups, pdu
    // Appliances that matter for Wi-Fi (interference or a large metal body)
    case microwave, refrigerator, cordlessPhone = "cordless_phone"
    // Found by shape only
    case ceilingDevice = "ceiling_device", other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessPoint: return "Access point"
        case .networkSwitch: return "Switch"
        case .router: return "Router"
        case .firewall: return "Firewall"
        case .rack: return "Rack / cabinet"
        case .patchPanel: return "Patch panel"
        case .networkJack: return "Network jack"
        case .wirelessBridge: return "Wireless bridge"
        case .camera: return "Camera"
        case .accessReader: return "Access-control reader"
        case .intercom: return "Intercom"
        case .alarmPanel: return "Alarm panel"
        case .motionSensor: return "Motion sensor"
        case .smokeDetector: return "Smoke detector"
        case .thermostat: return "Thermostat"
        case .environmentSensor: return "Environment sensor"
        case .smartLock: return "Smart lock"
        case .iotGateway: return "IoT gateway"
        case .display: return "Display / monitor"
        case .television: return "Smart TV"
        case .projector: return "Projector"
        case .speaker: return "Speaker"
        case .videoConference: return "Video-conference unit"
        case .printer: return "Printer"
        case .computer: return "Computer"
        case .voipPhone: return "VoIP phone"
        case .kiosk: return "Kiosk / POS"
        case .ups: return "UPS"
        case .pdu: return "PDU"
        case .microwave: return "Microwave oven"
        case .refrigerator: return "Refrigerator"
        case .cordlessPhone: return "DECT / cordless phone"
        case .ceilingDevice: return "Ceiling device (not identified)"
        case .other: return "Other device"
        }
    }

    var symbol: String {
        switch self {
        case .accessPoint: return "wifi.router"
        case .networkSwitch: return "rectangle.connected.to.line.below"
        case .router: return "point.3.connected.trianglepath.dotted"
        case .firewall: return "shield.lefthalf.filled"
        case .rack: return "server.rack"
        case .patchPanel: return "cable.connector"
        case .networkJack: return "cable.connector.horizontal"
        case .wirelessBridge: return "antenna.radiowaves.left.and.right"
        case .camera: return "video.fill"
        case .accessReader: return "creditcard"
        case .intercom: return "bell"
        case .alarmPanel: return "exclamationmark.shield"
        case .motionSensor: return "sensor"
        case .smokeDetector: return "smoke"
        case .thermostat: return "thermometer"
        case .environmentSensor: return "humidity"
        case .smartLock: return "lock"
        case .iotGateway: return "dot.radiowaves.left.and.right"
        case .display: return "display"
        case .television: return "tv"
        case .projector: return "videoprojector"
        case .speaker: return "hifispeaker"
        case .videoConference: return "video.circle"
        case .printer: return "printer"
        case .computer: return "desktopcomputer"
        case .voipPhone: return "phone"
        case .kiosk: return "cart"
        case .ups: return "battery.100.bolt"
        case .pdu: return "powerplug"
        case .microwave: return "microwave"
        case .refrigerator: return "refrigerator"
        case .cordlessPhone: return "phone.connection"
        case .ceilingDevice: return "circle.dashed"
        case .other: return "questionmark.circle"
        }
    }

    var family: DeviceFamily {
        switch self {
        case .accessPoint, .networkSwitch, .router, .firewall, .rack, .patchPanel, .networkJack, .wirelessBridge: return .network
        case .camera, .accessReader, .intercom, .alarmPanel, .motionSensor: return .security
        case .smokeDetector, .thermostat, .environmentSensor, .smartLock, .iotGateway: return .building
        case .display, .television, .projector, .speaker, .videoConference: return .av
        case .printer, .computer, .voipPhone, .kiosk: return .endpoints
        case .ups, .pdu: return .power
        case .microwave, .refrigerator, .cordlessPhone: return .appliances
        case .ceilingDevice, .other: return .other
        }
    }

    /// Without a team-trained model: how reliably the phone finds this category.
    var reliability: DetectionReliability {
        switch self {
        case .television: return .high                         // RoomPlan category
        case .rack: return .good                               // RoomPlan box of rack size + mesh
        case .accessPoint, .networkSwitch, .printer, .ups: return .fair   // ceiling shape and/or label text
        case .ceilingDevice: return .fair
        default: return .low
        }
    }

    /// How the phone finds it, in a sentence (shown in Settings › Device detection).
    var howDetected: String {
        switch self {
        case .television: return "RoomPlan recognises TVs as an object category, with a box and size."
        case .rack: return "RoomPlan sees racks as storage; boxes 1.6 to 2.4 m tall and 0.5 to 1.2 m wide and deep are flagged as racks. Labels confirm the vendor."
        case .accessPoint: return "The LiDAR mesh finds small objects hanging below the ceiling; AP-sized ones (15 to 35 cm) are suggested as APs. A readable label (Aruba, Meraki, UniFi, Cisco, Ruckus, Mist, ...) or its QR code confirms it and fills in MAC and serial."
        case .ceilingDevice: return "Something small below the ceiling that the mesh found but couldn't name: an AP, detector, dome camera, speaker or sensor. You pick which."
        case .networkSwitch, .patchPanel, .router, .firewall, .ups, .pdu:
            return "Found from the label: vendor and model text (Catalyst, FortiGate, APC Smart-UPS, ...) read while the camera is close."
        case .printer: return "Found from the label or front text (LaserJet, Xerox, Ricoh, ...)."
        case .camera, .smokeDetector, .motionSensor, .environmentSensor:
            return "Too small for the LiDAR mesh to tell apart; shows up as an unidentified ceiling device unless a label is readable. A trained model makes this reliable."
        case .networkJack: return "Too small for LiDAR and rarely labelled legibly from a distance. Needs a trained model, or add them by hand."
        default: return "Found from readable brand or model text, or by a trained model."
        }
    }

    /// Usually mounted on or just below the ceiling.
    var isCeilingMounted: Bool {
        switch self {
        case .accessPoint, .smokeDetector, .ceilingDevice, .speaker, .projector, .motionSensor: return true
        default: return false
        }
    }

    /// Typical PoE draw in watts (0: not PoE-powered), for closet PoE budgets.
    var typicalPoEW: Double {
        switch self {
        case .accessPoint: return 25
        case .camera: return 13
        case .voipPhone: return 7
        case .accessReader: return 6
        case .intercom: return 13
        case .videoConference: return 30
        case .iotGateway, .environmentSensor, .motionSensor: return 4
        case .wirelessBridge: return 10
        default: return 0
        }
    }

    /// Model labels (Core ML detectors, COCO and our own) to categories.
    static func fromModelLabel(_ raw: String) -> DeviceCategory? {
        let k = raw.lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        if let c = DeviceCategory(rawValue: k) { return c }
        switch k {
        case "ap", "wifi_ap", "wireless_access_point", "wap", "accesspoint": return .accessPoint
        case "network_switch", "ethernet_switch": return .networkSwitch
        case "server_rack", "network_cabinet", "server", "cabinet_rack": return .rack
        case "ethernet_port", "rj45", "data_port", "wall_jack", "data_outlet": return .networkJack
        case "cctv", "dome_camera", "bullet_camera", "security_camera", "ip_camera", "ptz_camera": return .camera
        case "smoke_alarm", "fire_detector", "heat_detector": return .smokeDetector
        case "card_reader", "badge_reader", "keypad": return .accessReader
        case "tv", "tvmonitor", "smart_tv": return .television
        case "monitor", "screen", "computer_monitor": return .display
        case "laptop", "desktop", "pc", "keyboard": return .computer
        case "phone", "desk_phone", "ip_phone": return .voipPhone
        case "loudspeaker", "ceiling_speaker": return .speaker
        case "occupancy_sensor", "pir": return .motionSensor
        case "microwave_oven", "oven": return .microwave
        case "fridge", "freezer": return .refrigerator
        case "dect_phone", "cordless": return .cordlessPhone
        default: return nil
        }
    }
}

/// Where a detection came from.
enum DetectionSource: String, Codable, CaseIterable, Hashable {
    case roomPlan = "roomplan", lidarShape = "lidar_shape", labelText = "label_text", barcode
    case model, manual, demo
    var label: String {
        switch self {
        case .roomPlan: return "RoomPlan"
        case .lidarShape: return "LiDAR shape"
        case .labelText: return "Label text"
        case .barcode: return "QR / barcode"
        case .model: return "Detection model"
        case .manual: return "Added by hand"
        case .demo: return "Simulated"
        }
    }
}

enum DeviceStatus: String, Codable, CaseIterable, Hashable {
    case suggested, confirmed, rejected
    var label: String {
        switch self {
        case .suggested: return "To review"
        case .confirmed: return "Confirmed"
        case .rejected: return "Rejected"
        }
    }
}

/// An IT or IoT device on a floor.
struct DetectedDevice: Codable, Hashable, Identifiable {
    var id: String
    var category: DeviceCategory
    var name: String?
    /// 0...1, fused from every observation.
    var confidence: Double
    var sources: [DetectionSource]
    var status: DeviceStatus = .suggested
    /// Plan position and height above this floor.
    var position: Vec2
    var heightM: Double
    /// ARKit world position, when found during a scan.
    var worldPosition: Vec3?
    var vendor: String?
    var model: String?
    var mac: String?
    var serial: String?
    /// Text read from its label (first lines).
    var labelText: String?
    var photoFile: String?
    /// The AP, object or closet this device became or belongs to.
    var linkedAPId: String?
    var linkedObstacleId: String?
    var linkedClosetId: String?
    /// Other categories it could be (for unidentified ceiling devices), most likely first.
    var alternatives: [DeviceCategory]?
    var notes: String?
    var detectedAt: Date?
    /// Camera frames that saw it.
    var observations: Int?
    /// Kept as a marking on the blueprint, the 3D model and the plan exports (PNG, SVG, DXF, PDF).
    /// Nil follows the default: confirmed devices are drawn, the others are not.
    var onPlan: Bool?
    /// The device catalogue model this device is (DeviceCatalog), when one was picked.
    var catalogModelId: String? = nil

    // R3: evidence for identifying the device remotely (optional so older files still load).
    /// The sightings its position was worked out from (at most 16 kept).
    var sightings: [DeviceSighting]? = nil
    /// Horizontal radius it is within, metres, from the spread of its sightings.
    var positionUncertaintyM: Double? = nil
    /// ± height, metres.
    var heightUncertaintyM: Double? = nil
    /// Close-up cut from the photo taken when it was found.
    var cropFile: String? = nil
    /// Printed marker label ID (MarkerID), read from its QR code during the scan or given on confirming.
    var markerId: String? = nil
    /// How it seems to be mounted, from its height and the nearest wall and ceiling.
    var mountingGuess: Mounting? = nil
    /// Direction it faces when wall-mounted: 0° = plan +y, clockwise.
    var facingDeg: Double? = nil

    var family: DeviceFamily { category.family }
    /// Drawn on the blueprint and in the plan exports. Devices that became an AP are drawn as that AP.
    var isOnPlan: Bool { status != .rejected && linkedAPId == nil && (onPlan ?? (status == .confirmed)) }
    /// Shown in the app's 2D and 3D views: on the plan, or still to review (dimmed) when that layer is on.
    func isShown(includeUnconfirmed: Bool) -> Bool {
        isOnPlan || (includeUnconfirmed && status == .suggested && onPlan != false && linkedAPId == nil)
    }
    var displayName: String { (name?.isEmpty == false ? name! : nil) ?? [vendor, model].compactMap { $0 }.joined(separator: " ").nonEmpty ?? category.title }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: Label text

/// Reads device category and vendor out of label text or a barcode payload.
enum DeviceKeywords {
    struct Match: Hashable {
        var category: DeviceCategory?
        var vendor: String?
        var confidence: Double
    }

    /// (phrase, category, vendor, confidence). Phrases are matched as whole words, lowercased.
    /// Long brand names are strong evidence; short or generic words are weak.
    static let table: [(String, DeviceCategory?, String?, Double)] = [
        // Access points
        ("aruba instant", .accessPoint, "Aruba", 0.8), ("aruba ap", .accessPoint, "Aruba", 0.8),
        ("meraki mr", .accessPoint, "Cisco Meraki", 0.85), ("unifi", .accessPoint, "Ubiquiti", 0.7),
        ("uap", .accessPoint, "Ubiquiti", 0.6), ("u6", .accessPoint, "Ubiquiti", 0.5), ("u7", .accessPoint, "Ubiquiti", 0.5),
        ("ruckus", .accessPoint, "Ruckus", 0.7), ("juniper mist", .accessPoint, "Juniper Mist", 0.8), ("mist", .accessPoint, "Juniper Mist", 0.45),
        ("aironet", .accessPoint, "Cisco", 0.85), ("air ap", .accessPoint, "Cisco", 0.7), ("air cap", .accessPoint, "Cisco", 0.7),
        ("catalyst 9136", .accessPoint, "Cisco", 0.85), ("catalyst 9166", .accessPoint, "Cisco", 0.85), ("catalyst 9120", .accessPoint, "Cisco", 0.85),
        ("c9120axi", .accessPoint, "Cisco", 0.85), ("c9130axi", .accessPoint, "Cisco", 0.85), ("cw9166i", .accessPoint, "Cisco", 0.85),
        ("fortiap", .accessPoint, "Fortinet", 0.85), ("omada", .accessPoint, "TP-Link", 0.6), ("eap", .accessPoint, "TP-Link", 0.4),
        ("cambium", .accessPoint, "Cambium", 0.6), ("extreme networks", .accessPoint, "Extreme", 0.55),
        ("access point", .accessPoint, nil, 0.75), ("wireless ap", .accessPoint, nil, 0.7),
        ("aruba", .accessPoint, "Aruba", 0.55), ("hpe aruba", .accessPoint, "Aruba", 0.6),
        // Switches, routers, firewalls
        ("catalyst", .networkSwitch, "Cisco", 0.6), ("ws c", .networkSwitch, "Cisco", 0.7), ("c9200", .networkSwitch, "Cisco", 0.8),
        ("c9300", .networkSwitch, "Cisco", 0.8), ("meraki ms", .networkSwitch, "Cisco Meraki", 0.85), ("procurve", .networkSwitch, "HPE", 0.8),
        ("aruba cx", .networkSwitch, "Aruba", 0.8), ("ex2300", .networkSwitch, "Juniper", 0.8), ("ex3400", .networkSwitch, "Juniper", 0.8),
        ("icx", .networkSwitch, "Ruckus", 0.6), ("usw", .networkSwitch, "Ubiquiti", 0.6), ("poe switch", .networkSwitch, nil, 0.75),
        ("switch", .networkSwitch, nil, 0.4), ("netgear", .networkSwitch, "Netgear", 0.45),
        ("fortigate", .firewall, "Fortinet", 0.85), ("palo alto", .firewall, "Palo Alto", 0.8), ("sonicwall", .firewall, "SonicWall", 0.85),
        ("meraki mx", .firewall, "Cisco Meraki", 0.85), ("firepower", .firewall, "Cisco", 0.8), ("firewall", .firewall, nil, 0.6),
        ("isr", .router, "Cisco", 0.5), ("router", .router, nil, 0.55), ("edgerouter", .router, "Ubiquiti", 0.8),
        ("patch panel", .patchPanel, nil, 0.8), ("cat6a", .patchPanel, nil, 0.35),
        ("nanobeam", .wirelessBridge, "Ubiquiti", 0.85), ("litebeam", .wirelessBridge, "Ubiquiti", 0.85), ("powerbeam", .wirelessBridge, "Ubiquiti", 0.85),
        ("airmax", .wirelessBridge, "Ubiquiti", 0.7),
        // Security
        ("axis", .camera, "Axis", 0.55), ("hikvision", .camera, "Hikvision", 0.85), ("dahua", .camera, "Dahua", 0.85),
        ("hanwha", .camera, "Hanwha", 0.8), ("wisenet", .camera, "Hanwha", 0.8), ("avigilon", .camera, "Avigilon", 0.85),
        ("verkada", .camera, "Verkada", 0.85), ("meraki mv", .camera, "Cisco Meraki", 0.85), ("flexidome", .camera, "Bosch", 0.85),
        ("ip camera", .camera, nil, 0.75), ("cctv", .camera, nil, 0.6),
        ("hid", .accessReader, "HID", 0.45), ("iclass", .accessReader, "HID", 0.8), ("signo", .accessReader, "HID", 0.8),
        ("multiclass", .accessReader, "HID", 0.8), ("lenel", .accessReader, "LenelS2", 0.7), ("brivo", .accessReader, "Brivo", 0.8),
        ("kisi", .accessReader, "Kisi", 0.8), ("openpath", .accessReader, "Avigilon Alta", 0.8), ("card reader", .accessReader, nil, 0.75),
        ("2n", .intercom, "2N", 0.4), ("intercom", .intercom, nil, 0.7), ("aiphone", .intercom, "Aiphone", 0.8),
        ("alarm panel", .alarmPanel, nil, 0.75), ("dsc", .alarmPanel, "DSC", 0.35), ("ademco", .alarmPanel, "Honeywell", 0.7),
        ("motion sensor", .motionSensor, nil, 0.75), ("occupancy sensor", .motionSensor, nil, 0.75),
        // Building and IoT
        ("smoke", .smokeDetector, nil, 0.55), ("kidde", .smokeDetector, "Kidde", 0.8), ("system sensor", .smokeDetector, "System Sensor", 0.8),
        ("first alert", .smokeDetector, "First Alert", 0.75), ("notifier", .smokeDetector, "Notifier", 0.7),
        ("thermostat", .thermostat, nil, 0.8), ("ecobee", .thermostat, "ecobee", 0.85), ("nest", .thermostat, "Google Nest", 0.5),
        ("honeywell", .thermostat, "Honeywell", 0.45), ("airthings", .environmentSensor, "Airthings", 0.8), ("co2", .environmentSensor, nil, 0.45),
        ("zigbee", .iotGateway, nil, 0.55), ("lorawan", .iotGateway, nil, 0.7), ("iot gateway", .iotGateway, nil, 0.8),
        ("smart lock", .smartLock, nil, 0.75), ("salto", .smartLock, "Salto", 0.6),
        // AV
        ("projector", .projector, nil, 0.75), ("powerlite", .projector, "Epson", 0.8),
        ("sonos", .speaker, "Sonos", 0.8), ("speaker", .speaker, nil, 0.5),
        ("logitech rally", .videoConference, "Logitech", 0.85), ("meetup", .videoConference, "Logitech", 0.6),
        ("poly studio", .videoConference, "Poly", 0.85), ("webex room", .videoConference, "Cisco", 0.85), ("neat bar", .videoConference, "Neat", 0.85),
        ("smart tv", .television, nil, 0.7), ("monitor", .display, nil, 0.4), ("viewsonic", .display, "ViewSonic", 0.6),
        // Endpoints
        ("laserjet", .printer, "HP", 0.85), ("officejet", .printer, "HP", 0.85), ("xerox", .printer, "Xerox", 0.8),
        ("ricoh", .printer, "Ricoh", 0.75), ("imagerunner", .printer, "Canon", 0.85), ("kyocera", .printer, "Kyocera", 0.75),
        ("lexmark", .printer, "Lexmark", 0.8), ("printer", .printer, nil, 0.7), ("brother", .printer, "Brother", 0.4),
        ("polycom", .voipPhone, "Poly", 0.75), ("yealink", .voipPhone, "Yealink", 0.75), ("grandstream", .voipPhone, "Grandstream", 0.75),
        ("ip phone", .voipPhone, nil, 0.75), ("avaya", .voipPhone, "Avaya", 0.7),
        // Power
        ("smart ups", .ups, "APC", 0.85), ("apc", .ups, "APC", 0.45), ("eaton", .ups, "Eaton", 0.45), ("liebert", .ups, "Vertiv", 0.75),
        ("cyberpower", .ups, "CyberPower", 0.75), ("ups", .ups, nil, 0.35),
        // Appliances that matter for Wi-Fi
        ("microwave", .microwave, nil, 0.7), ("refrigerator", .refrigerator, nil, 0.6), ("fridge", .refrigerator, nil, 0.5),
        ("gigaset", .cordlessPhone, "Gigaset", 0.75), ("dect", .cordlessPhone, nil, 0.55),
        ("pdu", .pdu, nil, 0.7), ("raritan", .pdu, "Raritan", 0.75), ("servertech", .pdu, "Server Technology", 0.75),
    ]

    /// Lowercased words separated by single spaces (punctuation and hyphens become spaces).
    static func normalise(_ text: String) -> String {
        let mapped = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// The strongest match in the text; ties go to the longer phrase.
    static func match(_ text: String) -> Match? {
        let n = " " + normalise(text) + " "
        guard n.count > 2 else { return nil }
        var best: (String, DeviceCategory?, String?, Double)?
        for row in table where contains(n, row.0) {
            if best == nil || row.3 > best!.3 || (row.3 == best!.3 && row.0.count > best!.0.count) { best = row }
        }
        guard let b = best else { return nil }
        // A vendor named anywhere fills in the vendor even if the category came from a generic word.
        var vendor = b.2
        if vendor == nil {
            vendor = table.filter { $0.2 != nil && $0.3 >= 0.5 && contains(n, $0.0) }.max { $0.3 < $1.3 }?.2
        }
        return Match(category: b.1, vendor: vendor, confidence: b.3)
    }

    /// The phrase starts a word in `n` (space-padded) and ends at a word end or before digits,
    /// so "meraki mr" matches "meraki mr46" but "mist" doesn't match "chemistry".
    static func contains(_ n: String, _ phrase: String) -> Bool {
        let needle = " " + phrase
        var from = n.startIndex
        while let r = n.range(of: needle, range: from..<n.endIndex) {
            if r.upperBound == n.endIndex { return true }
            let next = n[r.upperBound]
            if next == " " || next.isNumber { return true }
            from = n.index(after: r.lowerBound)
        }
        return false
    }

    /// A model number such as "AP-515", "MR46", "C9300-48P" or "U6-LR": the first token with letters and digits.
    static func modelNumber(in text: String) -> String? {
        let tokens = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:()")))
        for t in tokens {
            let s = t.trimmingCharacters(in: CharacterSet(charactersIn: ".'\""))
            guard (3...16).contains(s.count), s.contains(where: { $0.isLetter }), s.contains(where: { $0.isNumber }) else { continue }
            if APLabelParser.mac(in: s) != nil { continue }
            let upper = s.uppercased()
            if upper.hasPrefix("SN") || upper.hasPrefix("S/N") { continue }
            return upper
        }
        return nil
    }
}

// MARK: Observations and fusion

/// One sighting from one camera frame (or the mesh, or RoomPlan), in ARKit world metres.
struct DeviceObservation: Hashable {
    var category: DeviceCategory?
    var confidence: Double
    var source: DetectionSource
    var world: Vec3
    /// Label text or barcode payload.
    var text: String?
    var at: TimeInterval = 0
    /// Where the camera was, for camera sightings.
    var camera: Vec3? = nil
}

/// One sighting kept with a device, for the evidence screen and the export.
struct DeviceSighting: Codable, Hashable {
    var world: Vec3
    var source: DetectionSource
    var confidence: Double
    /// Seconds into the scan.
    var at: TimeInterval
    /// Camera distance, metres, for camera sightings.
    var rangeM: Double?
}

/// Merges sightings of the same device (same spot, compatible category) into one track with a
/// fused confidence. Runs on the main thread during a scan; every call is a few hundred
/// comparisons at most.
struct DeviceFusion {
    struct Track: Hashable, Identifiable {
        var id: String
        var scores: [DeviceCategory: Double] = [:]
        var sources: Set<DetectionSource> = []
        var world: Vec3
        var hits = 0
        var firstAt: TimeInterval = 0
        var lastAt: TimeInterval = 0
        var vendor: String?
        var model: String?
        var mac: String?
        var serial: String?
        var texts: [String] = []
        var photoTaken = false
        /// Kept sightings (the first and the latest, at most `maxSightings`).
        var sightings: [DeviceSighting] = []
        /// Spread of the positional sightings (Welford): count, mean and sum of squared deviations.
        var posN = 0
        var posMean = Vec3(0, 0, 0)
        var posM2 = Vec3(0, 0, 0)
        var markerId: String?

        static let maxSightings = 16

        /// Standard deviation of the positional sightings per axis (zero with fewer than two).
        var spread: Vec3 {
            guard posN >= 2 else { return Vec3(0, 0, 0) }
            let k = 1 / Double(posN - 1)
            return Vec3((posM2.x * k).squareRoot(), (posM2.y * k).squareRoot(), (posM2.z * k).squareRoot())
        }

        /// Horizontal radius the device is within, metres. A single sighting gets twice the base.
        var positionUncertaintyM: Double {
            let base = sources.contains(.lidarShape) || sources.contains(.manual) ? 0.08 : 0.15
            guard posN >= 2 else { return base * 2 }
            let s = spread
            let planSigma = ((s.x * s.x + s.z * s.z) / 2).squareRoot()
            return min(1.5, base + 2 * planSigma / Double(posN).squareRoot())
        }

        var heightUncertaintyM: Double {
            let base = sources.contains(.lidarShape) ? 0.05 : 0.12
            guard posN >= 2 else { return base * 2 }
            return min(1.5, base + 2 * spread.y / Double(posN).squareRoot())
        }

        var category: DeviceCategory {
            scores.max { a, b in a.value == b.value ? a.key.rawValue > b.key.rawValue : a.value < b.value }?.key ?? .other
        }
        var confidence: Double { scores[category] ?? 0 }
    }

    private(set) var tracks: [Track] = []
    /// Doorframe QR labels seen (AnchorMarker), for lining up Add rooms sessions. Not devices.
    private(set) var anchors = AnchorSightings()
    private var counter = 0
    /// Observations within this distance of a track are the same device.
    var mergeRadiusM = 0.6
    /// Label text is read from further away than it is attached: up to this distance.
    var textRadiusM = 0.9
    /// Most tracks kept (oldest weak ones are dropped first), so a long scan can't grow without bound.
    var maxTracks = 400

    /// Adds one sighting. Returns the track's index and whether it is new.
    @discardableResult
    mutating func add(_ o: DeviceObservation) -> (index: Int, isNew: Bool)? {
        if let text = o.text, let marker = AnchorMarker.parse(text) {
            anchors.add(marker, world: o.world)
            return nil
        }
        let radius = (o.source == .labelText || o.source == .barcode) ? textRadiusM : mergeRadiusM
        var near: (Int, Double)?
        for i in tracks.indices {
            let d = Self.distance(tracks[i].world, o.world)
            guard d <= radius, Self.compatible(tracks[i], o.category) else { continue }
            if near == nil || d < near!.1 { near = (i, d) }
        }

        if let hit = near {
            Self.update(&tracks[hit.0], with: o)
            return (hit.0, false)
        }
        // Text with no category (just a MAC, say) doesn't start a device on its own.
        guard let c = o.category, o.confidence > 0 else { return nil }
        counter += 1
        var t = Track(id: "t\(counter)", world: o.world, firstAt: o.at, lastAt: o.at)
        t.scores[c] = 0
        Self.update(&t, with: o)
        if tracks.count >= maxTracks {
            guard let weakest = tracks.indices.min(by: { tracks[$0].confidence < tracks[$1].confidence }),
                  tracks[weakest].confidence < t.confidence else { return nil }
            tracks.remove(at: weakest)
        }
        tracks.append(t)
        return (tracks.count - 1, true)
    }

    /// Moves every track (a scan lined up with the floor's plan after it finished, see WallFit).
    mutating func move(by t: PlanTransform) {
        for i in tracks.indices { tracks[i].world = t.apply(tracks[i].world) }
        anchors.move(by: t)
    }

    /// Different categories at the same spot stay separate, unless one is still unidentified.
    private static func compatible(_ t: Track, _ c: DeviceCategory?) -> Bool {
        guard let c else { return true }
        let tc = t.category
        if tc == c || tc == .ceilingDevice || tc == .other { return true }
        if c == .ceilingDevice || c == .other { return true }
        return t.scores[c] != nil
    }

    mutating func markPhotoTaken(_ index: Int) {
        guard tracks.indices.contains(index) else { return }
        tracks[index].photoTaken = true
    }

    private static func update(_ t: inout Track, with o: DeviceObservation) {
        t.hits += 1
        t.lastAt = max(t.lastAt, o.at)
        t.sources.insert(o.source)
        let sighting = DeviceSighting(world: o.world, source: o.source, confidence: o.confidence.rounded(toPlaces: 2), at: o.at,
                                      rangeM: o.camera.map { (o.world - $0).length.rounded(toPlaces: 2) })
        if t.sightings.count >= Track.maxSightings { t.sightings.remove(at: 1) }
        t.sightings.append(sighting)
        // Position: running mean, but text sightings don't move a device found by shape or a model.
        let positional = o.source != .labelText && o.source != .barcode
        if positional || t.hits == 1 {
            let k = 1 / Double(max(1, positional ? t.hits : 1))
            t.world = Vec3(t.world.x + (o.world.x - t.world.x) * k, t.world.y + (o.world.y - t.world.y) * k,
                           t.world.z + (o.world.z - t.world.z) * k)
        }
        if positional {
            t.posN += 1
            let n = Double(t.posN)
            let d = o.world - t.posMean
            t.posMean = Vec3(t.posMean.x + d.x / n, t.posMean.y + d.y / n, t.posMean.z + d.z / n)
            let d2 = o.world - t.posMean
            t.posM2 = Vec3(t.posM2.x + d.x * d2.x, t.posM2.y + d.y * d2.y, t.posM2.z + d.z * d2.z)
        }
        if let c = o.category {
            // Noisy-OR: each independent sighting adds evidence. Repeats from the same source count
            // for less, so one detector seeing the same thing 50 times can't reach certainty alone.
            let old = t.scores[c] ?? 0
            let weight = old > 0 && t.sources.count == 1 ? 0.5 : 0.8
            let cap = Self.cap(for: o.source, sources: t.sources)
            t.scores[c] = min(cap, 1 - (1 - old) * (1 - o.confidence * weight))
            // An unidentified ceiling device named by a label becomes that device.
            if c != .ceilingDevice, let u = t.scores[.ceilingDevice] { t.scores[.ceilingDevice] = min(u, (t.scores[c] ?? 0) * 0.9) }
        }
        if let text = o.text, !text.isEmpty {
            if let marker = MarkerID.parse(text) { t.markerId = marker; return }
            if t.texts.count < 5, !t.texts.contains(text) { t.texts.append(text) }
            let m = DeviceKeywords.match(text)
            if t.vendor == nil, let v = m?.vendor { t.vendor = v }
            let parsed = APLabelParser.parse(text)
            if t.model == nil, m != nil || t.vendor != nil,
               let mn = DeviceKeywords.modelNumber(in: text), mn != parsed.serial { t.model = mn }
            if t.mac == nil, let mac = parsed.mac { t.mac = mac }
            if t.serial == nil, let s = parsed.serial { t.serial = s }
        }
    }

    /// Highest confidence a track can reach from these sources.
    static func cap(for source: DetectionSource, sources: Set<DetectionSource>) -> Double {
        if sources.count >= 2 { return 0.97 }
        switch source {
        case .lidarShape: return 0.55
        case .roomPlan: return 0.9
        case .model: return 0.92
        case .labelText, .barcode: return 0.9
        case .manual, .demo: return 1
        }
    }

    static func distance(_ a: Vec3, _ b: Vec3) -> Double { (a - b).length }

    /// Tracks worth showing: one model hit is often a flicker, so model-only tracks need two
    /// sightings unless the model is very sure.
    func devices(floorY: Double, minConfidence: Double, at date: Date = Date()) -> [DetectedDevice] {
        tracks.compactMap { t -> DetectedDevice? in
            let c = t.category
            guard t.confidence >= minConfidence else { return nil }
            if t.sources == [.model] && t.hits < 2 && t.confidence < 0.8 { return nil }
            let alts: [DeviceCategory]? = c == .ceilingDevice ? CeilingDevices.alternatives(for: t) : nil
            return DetectedDevice(id: "dev_" + t.id, category: c, name: nil, confidence: t.confidence.rounded(toPlaces: 2),
                                  sources: DetectionSource.allCases.filter { t.sources.contains($0) },
                                  position: t.world.plan, heightM: (t.world.y - floorY).rounded(toPlaces: 2), worldPosition: t.world,
                                  vendor: t.vendor, model: t.model, mac: t.mac, serial: t.serial,
                                  labelText: t.texts.isEmpty ? nil : t.texts.joined(separator: " · "),
                                  alternatives: alts, detectedAt: date, observations: t.hits,
                                  sightings: t.sightings.isEmpty ? nil : t.sightings,
                                  positionUncertaintyM: t.positionUncertaintyM.rounded(toPlaces: 2),
                                  heightUncertaintyM: t.heightUncertaintyM.rounded(toPlaces: 2), markerId: t.markerId)
        }
    }
}

// MARK: LiDAR mesh: small objects under the ceiling

/// Finds small objects hanging just below the ceiling in the LiDAR mesh: APs, smoke and heat
/// detectors, dome cameras, speakers, occupancy sensors. The mesh is coarse (a few centimetres),
/// so a flush-mounted device may be missed and the shape can't name the device. Size gives a hint.
enum CeilingDevices {
    struct Options {
        var cellM = 0.05
        /// Points between these distances below the ceiling count as "hanging".
        var minDropM = 0.025
        var maxDropM = 0.30
        /// Ignore the strip along walls, where the wall-ceiling junction makes noise.
        var wallClearanceM = 0.2
        var minExtentM = 0.07
        var maxExtentM = 0.6
        var minPoints = 5
    }

    struct Candidate: Hashable {
        var center: Vec2
        var heightM: Double
        var extentM: Double
        var dropM: Double
        var points: Int
        var category: DeviceCategory
        var confidence: Double
    }

    /// `ceilingAt` gives the ceiling height above the floor at a plan point (room ceiling, else floor ceiling).
    static func find(samples: [MeshSample], floorY: Double, walls: [Wall], ceilingAt: (Vec2) -> Double?,
                     options: Options = .init()) -> [Candidate] {
        var cells: [Int64: (n: Int, sx: Double, sy: Double, lo: Double)] = [:]
        let cell = options.cellM
        func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(j))) }
        for s in samples where s.cls != .wall && s.cls != .floor && s.cls != .window && s.cls != .door {
            let p = s.p.plan
            guard let ceil = ceilingAt(p), ceil > 1.8 else { continue }
            let h = s.p.y - floorY
            let drop = ceil - h
            guard drop >= options.minDropM, drop <= options.maxDropM else { continue }
            if walls.contains(where: { $0.segment.distance(to: p) < options.wallClearanceM }) { continue }
            let i = Int((p.x / cell).rounded(.down)), j = Int((p.y / cell).rounded(.down))
            let k = key(i, j)
            var c = cells[k] ?? (0, 0, 0, .infinity)
            c.n += 1; c.sx += p.x; c.sy += p.y; c.lo = min(c.lo, h)
            cells[k] = c
        }
        // Connected groups of occupied cells.
        var seen = Set<Int64>()
        var out: [Candidate] = []
        for (k0, _) in cells where !seen.contains(k0) {
            var stack = [k0]; seen.insert(k0)
            var members: [Int64] = []
            while let k = stack.popLast() {
                members.append(k)
                let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                    let nk = key(i + di, j + dj)
                    if cells[nk] != nil, !seen.contains(nk) { seen.insert(nk); stack.append(nk) }
                }
            }
            var n = 0, sx = 0.0, sy = 0.0, lo = Double.infinity
            var minI = Int.max, maxI = Int.min, minJ = Int.max, maxJ = Int.min
            for k in members {
                let c = cells[k]!
                n += c.n; sx += c.sx; sy += c.sy; lo = min(lo, c.lo)
                let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
                minI = min(minI, i); maxI = max(maxI, i); minJ = min(minJ, j); maxJ = max(maxJ, j)
            }
            let extent = Double(max(maxI - minI, maxJ - minJ) + 1) * cell
            guard n >= options.minPoints, extent >= options.minExtentM, extent <= options.maxExtentM else { continue }
            let center = Vec2(sx / Double(n), sy / Double(n))
            guard let ceil = ceilingAt(center) else { continue }
            let drop = ceil - lo
            let (cat, conf) = hint(extentM: extent, dropM: drop)
            out.append(Candidate(center: center, heightM: (ceil - min(drop, 0.06)).rounded(toPlaces: 2), extentM: extent.rounded(toPlaces: 2),
                                 dropM: drop.rounded(toPlaces: 3), points: n, category: cat, confidence: conf))
        }
        return out.sorted { $0.center.x == $1.center.x ? $0.center.y < $1.center.y : $0.center.x < $1.center.x }
    }

    /// A guess from size alone. Deliberately weak: the surveyor or a label decides.
    static func hint(extentM: Double, dropM: Double) -> (DeviceCategory, Double) {
        if extentM >= 0.15 && extentM <= 0.36 && dropM <= 0.12 { return (.accessPoint, 0.4) }
        return (.ceilingDevice, 0.35)
    }

    /// Likely categories for an unidentified ceiling device, by size (from its fused track).
    static func alternatives(for t: DeviceFusion.Track) -> [DeviceCategory] {
        [.accessPoint, .smokeDetector, .camera, .speaker, .motionSensor, .environmentSensor]
    }

    /// Devices hanging below something other than the ceiling: an AP clipped under a cable tray,
    /// on a beam or on a drop rod in a room with an exposed slab. `find` only looks 3 to 30 cm
    /// below the ceiling, and a tray with an AP on it is one long shape, so these were missed.
    /// Here every 5 cm cell above `minHeightM` keeps its lowest mesh point; a small patch that
    /// hangs 4 to 35 cm below a surface around it (looked up 35 cm away in 16 directions, on at
    /// least two sides), with nothing around as low, is a candidate.
    /// Cost: one pass over the mesh samples plus 16 lookups per occupied cell, once per scan.
    static func findHanging(samples: [MeshSample], floorY: Double, walls: [Wall], minHeightM: Double = 2.3,
                            exclude: [Vec2] = []) -> [Candidate] {
        let cell = 0.05
        func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(j))) }
        var low: [Int64: Double] = [:]
        for s in samples where s.cls != .wall && s.cls != .floor && s.cls != .window && s.cls != .door {
            let h = s.p.y - floorY
            guard h >= minHeightM else { continue }
            let p = s.p.plan
            let k = key(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down)))
            if let l = low[k] { if h < l { low[k] = h } } else { low[k] = h }
        }
        let ring = (0..<16).map { a -> (Int, Int) in
            let t = Double(a) / 16 * 2 * Double.pi
            return (Int((cos(t) * 7).rounded()), Int((sin(t) * 7).rounded()))
        }
        var hits: [Int64: (h: Double, ref: Double)] = [:]
        for (k, h) in low {
            let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
            // The surface it hangs from: ring points 4 to 35 cm above it, on at least two sides
            // (a tray runs past on both ends). Nothing around may be as low (a local low point).
            var near: [Double] = []
            var sides = Set<Int>()
            var lowest = Double.infinity
            for (n, (di, dj)) in ring.enumerated() {
                guard let l = low[key(i + di, j + dj)] else { continue }
                lowest = min(lowest, l)
                if l - h >= 0.04 && l - h <= 0.35 { near.append(l); sides.insert(n / 4) }
            }
            guard near.count >= 3, sides.count >= 2, lowest >= h + 0.03 else { continue }
            near.sort()
            hits[k] = (h, near[near.count / 2])
        }
        var seen = Set<Int64>()
        var out: [Candidate] = []
        for k0 in hits.keys where !seen.contains(k0) {
            var stack = [k0]; seen.insert(k0)
            var members: [Int64] = []
            while let k = stack.popLast() {
                members.append(k)
                let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                    let nk = key(i + di, j + dj)
                    if hits[nk] != nil, !seen.contains(nk) { seen.insert(nk); stack.append(nk) }
                }
            }
            var minI = Int.max, maxI = Int.min, minJ = Int.max, maxJ = Int.min
            var sx = 0.0, sy = 0.0, lo = Double.infinity, ref = 0.0
            for k in members {
                let i = Int(k >> 32), j = Int(Int32(truncatingIfNeeded: k))
                minI = min(minI, i); maxI = max(maxI, i); minJ = min(minJ, j); maxJ = max(maxJ, j)
                sx += (Double(i) + 0.5) * cell; sy += (Double(j) + 0.5) * cell
                lo = min(lo, hits[k]!.h); ref += hits[k]!.ref
            }
            let extent = Double(max(maxI - minI, maxJ - minJ) + 1) * cell
            let minor = Double(min(maxI - minI, maxJ - minJ) + 1) * cell
            // AP-sized and roughly round or square: 12 to 45 cm across, not a long light or pipe.
            guard members.count >= 3, extent >= 0.12, extent <= 0.45, minor >= extent * 0.5 else { continue }
            let center = Vec2(sx / Double(members.count), sy / Double(members.count))
            if walls.contains(where: { $0.segment.distance(to: center) < 0.25 }) { continue }
            if exclude.contains(where: { $0.distance(to: center) < 0.5 }) { continue }
            let drop = ref / Double(members.count) - lo
            out.append(Candidate(center: center, heightM: (lo + 0.03).rounded(toPlaces: 2), extentM: extent.rounded(toPlaces: 2),
                                 dropM: drop.rounded(toPlaces: 3), points: members.count,
                                 category: extent >= 0.15 && extent <= 0.36 ? .accessPoint : .ceilingDevice, confidence: 0.35))
        }
        return out.sorted { $0.center.x == $1.center.x ? $0.center.y < $1.center.y : $0.center.x < $1.center.x }
    }

    static func observation(_ c: Candidate, floorY: Double) -> DeviceObservation {
        DeviceObservation(category: c.category, confidence: c.confidence, source: .lidarShape,
                          world: Vec3(c.center.x, floorY + c.heightM, -c.center.y))
    }
}

// MARK: RoomPlan objects

enum RoomPlanDevices {
    /// RoomPlan objects that are (or may be) IT equipment: TVs, and storage boxes of rack size.
    static func observations(from obstacles: [Obstacle], floorY: Double) -> [(DeviceObservation, obstacleId: String)] {
        obstacles.compactMap { o -> (DeviceObservation, obstacleId: String)? in
            let c = polygonCentroid(o.outline)
            let conf: Double
            switch o.detectionConfidence { case "high": conf = 0.9; case "medium": conf = 0.75; default: conf = 0.55 }
            let world = Vec3(c.x, floorY + o.baseM + o.heightM / 2, -c.y)
            switch o.category.lowercased() {
            case "television":
                return (DeviceObservation(category: .television, confidence: conf, source: .roomPlan, world: world), o.id)
            case "server_rack", "rack", "network_cabinet":
                return (DeviceObservation(category: .rack, confidence: conf, source: .roomPlan, world: world), o.id)
            case "storage":
                guard isRackSized(o) else { return nil }
                return (DeviceObservation(category: .rack, confidence: conf * 0.55, source: .roomPlan, world: world), o.id)
            default:
                return nil
            }
        }
    }

    /// 19-inch racks are 0.6 or 0.8 m wide, 0.6 to 1.2 m deep and 1.6 to 2.3 m (32U to 48U) tall.
    static func isRackSized(_ o: Obstacle) -> Bool {
        let d = FloorMeasurements.minAreaRect(o.outline)
        let h = o.measuredHeightM ?? o.heightM
        return h >= 1.6 && h <= 2.4 && d.width >= 0.5 && d.width <= 1.2 && d.length >= 0.5 && d.length <= 1.25
    }
}

// MARK: Vision geometry

enum VisionGeometry {
    /// A point in Vision's normalised space for an image handed over with orientation .right
    /// (portrait, origin bottom-left) to the camera sensor's normalised image space (landscape,
    /// origin top-left), which ARKit's intrinsics use. [Verify] on device with a known target.
    static func sensorPoint(fromPortraitVision p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        // Portrait top-left (u, v) = (x, 1 - y). Rotating the sensor image 90° clockwise maps
        // sensor (sx, sy) to portrait (1 - sy, sx), so sx = v and sy = 1 - u.
        let u = p.x, v = 1 - p.y
        return (v, 1 - u)
    }

    /// Camera-space ray direction (ARKit camera: +x right, +y up, -z forward, in sensor orientation)
    /// through a sensor-normalised image point, from intrinsics fx, fy, cx, cy at a resolution.
    static func cameraRay(sensorPoint p: (x: Double, y: Double), fx: Double, fy: Double, cx: Double, cy: Double,
                          width: Double, height: Double) -> Vec3 {
        let px = p.x * width, py = p.y * height
        let x = (px - cx) / fx
        let y = -(py - cy) / fy
        let len = (x * x + y * y + 1).squareRoot()
        return Vec3(x / len, y / len, -1 / len)
    }
}

// MARK: Turning confirmed devices into the site model

enum DevicePromotion {
    struct Result: Hashable { var addedAPs = 0; var linkedAPs = 0 }

    /// Confirmed access points become APs (or are linked to an AP already within 1.2 m, filling
    /// in its MAC, serial, vendor and model when they are empty). Other categories stay devices.
    @discardableResult
    static func apply(to floor: inout Floor, project: SiteProject, settings: AppSettings) -> Result {
        var r = Result()
        let ceiling = floor.ceilingHeightM
        for i in floor.devices?.indices ?? (0..<0) {
            guard var d = floor.devices?[i], d.status == .confirmed, d.category == .accessPoint, d.linkedAPId == nil else { continue }
            // A marker label read in the scan names the AP wherever it is; otherwise the nearest within 1.2 m.
            let byMarker = d.markerId.flatMap { m in floor.accessPoints.firstIndex { $0.markerId == m } }
            if let j = byMarker ?? floor.accessPoints.indices
                .filter({ floor.accessPoints[$0].position.distance(to: d.position) < 1.2 })
                .min(by: { floor.accessPoints[$0].position.distance(to: d.position) < floor.accessPoints[$1].position.distance(to: d.position) }) {
                var ap = floor.accessPoints[j]
                if ap.markerId == nil { ap.markerId = d.markerId }
                ap.evidence = APEvidence(d)
                if ap.mac.isEmpty, let m = d.mac { ap.mac = m }
                if ap.serial.isEmpty, let s = d.serial { ap.serial = s }
                if ap.model.isEmpty, let m = d.model { ap.model = m }
                if ap.vendor == nil { ap.vendor = d.vendor }
                if ap.photoFile == nil { ap.photoFile = d.photoFile }
                floor.accessPoints[j] = ap
                d.linkedAPId = ap.id
                r.linkedAPs += 1
            } else {
                let name = d.name?.isEmpty == false ? d.name! : APNaming.next(pattern: settings.apNamePattern, project: project, floor: floor)
                let nearCeiling = ceiling.map { d.heightM >= $0 - 0.45 } ?? (d.heightM >= 2.2)
                var ap = AccessPoint(id: IDMaker.next(prefix: "ap", existing: floor.accessPoints.map { $0.id }), name: name,
                                     mac: d.mac ?? "", serial: d.serial ?? "", model: d.model ?? "",
                                     position: d.position, mountHeightM: d.heightM,
                                     mounting: d.mountingGuess ?? (nearCeiling ? .ceiling : .wall), placement: .detected,
                                     worldPosition: d.worldPosition, photoFile: d.photoFile,
                                     notes: "Found by device detection (\(d.sources.map { $0.label }.joined(separator: ", ")), confidence \(Int((d.confidence * 100).rounded()))%).")
                ap.vendor = d.vendor
                ap.status = .existing
                ap.azimuthDeg = d.facingDeg
                ap.evidence = APEvidence(d)
                ap.markerId = d.markerId
                    ?? MarkerID.make(existing: Set(project.floors.flatMap { $0.accessPoints.compactMap { $0.markerId } }
                                                   + floor.accessPoints.compactMap { $0.markerId }))
                floor.accessPoints.append(ap)
                d.linkedAPId = ap.id
                r.addedAPs += 1
            }
            floor.devices?[i] = d
        }
        return r
    }

    /// A closet for a confirmed rack (IDF unless the site has no MDF yet).
    static func closet(for d: DetectedDevice, floor: Floor, project: SiteProject) -> Closet {
        let hasMDF = project.floors.contains { ($0.closets ?? []).contains { $0.kind == .mdf } }
        let kind: ClosetKind = hasMDF ? .idf : .mdf
        let existing = project.floors.flatMap { ($0.closets ?? []).map { $0.id } }
        let id = IDMaker.next(prefix: "c", existing: existing)
        var c = Closet(id: id, name: "\(kind.short)-L\(floor.level)", kind: kind, position: d.position)
        c.notes = [d.vendor, d.model].compactMap { $0 }.joined(separator: " ").isEmpty ? nil : "Rack: " + [d.vendor, d.model].compactMap { $0 }.joined(separator: " ")
        if let p = d.photoFile { c.photoFiles = [p] }
        return c
    }

    /// Keeps what the surveyor decided on an earlier scan: a new detection within 0.6 m of an old
    /// one of the same category takes its status, name and details; an old confirmed or hand-added
    /// device the new scan didn't see is kept.
    static func carryOver(old: [DetectedDevice], new: [DetectedDevice]) -> [DetectedDevice] {
        var out = new
        var used = Set<String>()
        for i in out.indices {
            let n = out[i]
            let byMarker = n.markerId.flatMap { m in old.first { !used.contains($0.id) && $0.markerId == m } }
            guard let o = byMarker ?? old.filter({ !used.contains($0.id) && ($0.category == n.category || n.category == .ceilingDevice)
                                       && $0.position.distance(to: n.position) < 0.6 })
                .min(by: { $0.position.distance(to: n.position) < $1.position.distance(to: n.position) }) else { continue }
            used.insert(o.id)
            if o.status != .suggested {
                out[i].status = o.status
                out[i].category = o.category
            }
            out[i].id = o.id
            out[i].name = o.name
            out[i].notes = o.notes
            out[i].linkedAPId = o.linkedAPId
            out[i].linkedClosetId = o.linkedClosetId
            if out[i].vendor == nil { out[i].vendor = o.vendor }
            if out[i].model == nil { out[i].model = o.model }
            if out[i].mac == nil { out[i].mac = o.mac }
            if out[i].serial == nil { out[i].serial = o.serial }
            if out[i].photoFile == nil { out[i].photoFile = o.photoFile }
            if out[i].cropFile == nil { out[i].cropFile = o.cropFile }
            if out[i].markerId == nil { out[i].markerId = o.markerId }
        }
        for o in old where !used.contains(o.id) && (o.status == .confirmed || o.status == .rejected || o.sources.contains(.manual)) {
            out.append(o)
        }
        return out
    }

    /// Ids for new devices, unique on the floor.
    static func renumber(_ list: inout [DetectedDevice], existing: [String]) {
        var taken = Set(existing)
        var n = 1
        for i in list.indices where list[i].id.hasPrefix("dev_t") {
            while taken.contains("dev\(n)") { n += 1 }
            list[i].id = "dev\(n)"
            taken.insert(list[i].id)
        }
    }
}

extension Floor {
    /// Devices not rejected.
    var activeDevices: [DetectedDevice] { (devices ?? []).filter { $0.status != .rejected } }
    /// Devices kept as markings on the blueprint and in the plan exports.
    var planDevices: [DetectedDevice] { (devices ?? []).filter { $0.isOnPlan } }
}

/// Keeping devices on the blueprint, one at a time or in bulk.
enum DevicePlanMarking {
    /// Confirms a device. A device not yet decided goes on the plan when its family is one of
    /// `planFamilies` (Settings › Device detection › On the blueprint).
    static func confirm(_ d: inout DetectedDevice, planFamilies: Set<DeviceFamily>) {
        d.status = .confirmed
        if d.onPlan == nil { d.onPlan = planFamilies.contains(d.family) }
    }

    /// Sets on/off for the devices that match. Rejected devices are left alone. Returns how many changed.
    @discardableResult
    static func set(_ on: Bool, in devices: inout [DetectedDevice], where match: (DetectedDevice) -> Bool) -> Int {
        var n = 0
        for i in devices.indices where devices[i].status != .rejected && match(devices[i]) {
            if devices[i].onPlan != on || devices[i].isOnPlan != on { n += 1 }
            devices[i].onPlan = on
        }
        return n
    }
}
