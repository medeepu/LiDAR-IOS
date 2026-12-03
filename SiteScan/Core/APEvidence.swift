import Foundation

// Evidence that lets someone in OpManager identify a physical AP without visiting the site:
// a close-up, the sightings its position came from and how far they spread, how it seems to be
// mounted and which way it faces, and a stable marker ID printed as a QR label.
//
// Cost: the sightings are kept as the scan already makes them (at most 16 per device); the
// spread is a running sum. Mounting and facing are one pass over the walls per device, once,
// when the floor is finished. Nothing here adds per-frame work.

/// What detection saw for an AP, kept on the AP.
struct APEvidence: Codable, Hashable {
    var deviceId: String
    var confidence: Double
    var sources: [DetectionSource]
    /// Sightings in total, and the ones kept.
    var observations: Int
    var sightings: [DeviceSighting]?
    /// Horizontal radius the AP is within, metres.
    var positionUncertaintyM: Double?
    /// ± height, metres.
    var heightUncertaintyM: Double?
    var photoFile: String?
    var cropFile: String?
    var labelText: String?
    var mountingGuess: Mounting?
    var facingDeg: Double?
    var detectedAt: Date?

    init(_ d: DetectedDevice) {
        deviceId = d.id
        confidence = d.confidence
        sources = d.sources
        observations = d.observations ?? d.sightings?.count ?? 1
        sightings = d.sightings
        positionUncertaintyM = d.positionUncertaintyM
        heightUncertaintyM = d.heightUncertaintyM
        photoFile = d.photoFile
        cropFile = d.cropFile
        labelText = d.labelText
        mountingGuess = d.mountingGuess
        facingDeg = d.facingDeg
        detectedAt = d.detectedAt
    }
}

/// Stable IDs for printed AP marker labels: "AP-7K3M-Q9TD", in a QR code as "SSAP:AP-7K3M-Q9TD".
/// Crockford base32 (no I, L, O, U), so a label can be read aloud or typed without confusion.
enum MarkerID {
    static let qrPrefix = "SSAP:"
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func make(existing: Set<String>, random: () -> UInt64 = { UInt64.random(in: 0...UInt64.max) }) -> String {
        while true {
            var v = random()
            var chars: [Character] = []
            for _ in 0..<8 { chars.append(alphabet[Int(v & 31)]); v >>= 5 }
            let id = "AP-" + String(chars[0..<4]) + "-" + String(chars[4..<8])
            if !existing.contains(id) { return id }
        }
    }

    /// The QR payload for a marker.
    static func qrPayload(_ id: String) -> String { qrPrefix + id }

    /// The marker ID in a QR payload or typed text, if it is one.
    static func parse(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.hasPrefix(qrPrefix) { t.removeFirst(qrPrefix.count) }
        guard isValid(t) else { return nil }
        return t
    }

    static func isValid(_ id: String) -> Bool {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "AP", parts[1].count == 4, parts[2].count == 4 else { return false }
        return (parts[1] + parts[2]).allSatisfy { alphabet.contains($0) }
    }
}

/// How a device seems to be mounted, from its height and the ceiling and walls around it.
enum DeviceMountingEstimate {
    /// Ceiling: within this distance below the ceiling. Wall: its centre this close to a wall.
    static let ceilingGapM = 0.35
    static let wallGapM = 0.3

    static func estimate(position p: Vec2, heightM h: Double, floor: Floor) -> (mounting: Mounting?, facingDeg: Double?) {
        let ceiling = floor.rooms.first { $0.polygon.count >= 3 && pointInPolygon(p, $0.polygon) }?.ceilingHeightM ?? floor.ceilingHeightM
        if let c = ceiling, c - h <= ceilingGapM { return (c > 5 && c - h > 0.15 ? .dropRod : .ceiling, nil) }
        if let c = ceiling, c > 5, h > 4 { return (.dropRod, nil) }
        // Nearest wall: wall-mounted, facing away from it into the room.
        var best: (Wall, Double)?
        for w in floor.walls {
            let d = w.segment.distance(to: p)
            if best == nil || d < best!.1 { best = (w, d) }
        }
        if let (w, d) = best, d <= wallGapM + w.thicknessM / 2, w.length > 0 {
            let dir = (w.end - w.start) * (1 / w.length)
            var n = dir.perpendicular
            if (p - w.start).dot(n) < 0 { n = n * -1 }
            var az = atan2(n.x, n.y) * 180 / .pi
            if az < 0 { az += 360 }
            return (.wall, az.rounded())
        }
        if h < 1.4 { return (.desk, nil) }
        return (nil, nil)
    }
}
