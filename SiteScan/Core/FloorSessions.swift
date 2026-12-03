import Foundation

// A big floor scanned in several sessions: a few rooms today, more rooms another day, all on
// one plan. Each "Add rooms" session is recorded here with what it added and how it was lined
// up with the rooms already on the plan, so the floor can show which rooms came from which
// session, what is still unscanned, and remove one session without touching the others.
//
// Cost: plain bookkeeping, a few ids per room. Nothing here runs during scanning.

/// One scanning session that added rooms to a floor.
struct ScanSessionRecord: Codable, Hashable, Identifiable {
    /// 1, 2, 3 … per floor. Session 1 is the floor's first scan.
    var index: Int
    var at: Date
    /// What the session added, so it can be listed and removed on its own.
    var roomIds: [String] = []
    var wallIds: [String] = []
    var openingIds: [String] = []
    var obstacleIds: [String] = []
    var deviceIds: [String] = []
    /// How the session was lined up with the rooms already on the plan.
    var lineUp: SessionLineUp
    /// The move from the session's own AR coordinates onto the floor's plan (nil: none needed).
    var transform: PlanTransform?
    /// Plan area the session covered, for picking the right saved map next time.
    var areaMin: Vec2?
    var areaMax: Vec2?
    /// Shared walls merged with walls already on the plan.
    var sharedWalls: Int?
    /// The session saved its own ARKit map (FloorMapStore area map) under this name.
    var areaMapName: String?

    var id: Int { index }
    var title: String { "Session \(index)" }

    func covers(_ p: Vec2, margin: Double = 3) -> Bool {
        guard let lo = areaMin, let hi = areaMax else { return false }
        return p.x >= lo.x - margin && p.x <= hi.x + margin && p.y >= lo.y - margin && p.y <= hi.y + margin
    }
}

/// How an Add rooms session was put onto the floor's plan.
enum SessionLineUp: String, Codable, Hashable {
    /// The floor's first scan: it set the plan's coordinates.
    case firstScan = "first_scan"
    /// ARKit recognised the place from a saved map of the floor.
    case savedMap = "saved_map"
    /// Walls scanned near the doorway matched the walls already on the plan.
    case sharedWalls = "shared_walls"
    /// Printed doorframe QR labels seen in both sessions.
    case marker
    /// The surveyor dragged and turned the new rooms into place.
    case byHand = "by_hand"

    var title: String {
        switch self {
        case .firstScan: return "First scan"
        case .savedMap: return "Saved map of the space"
        case .sharedWalls: return "Matched shared walls"
        case .marker: return "Doorframe QR label"
        case .byHand: return "Placed by hand"
        }
    }

    var symbol: String {
        switch self {
        case .firstScan: return "1.circle"
        case .savedMap: return "scope"
        case .sharedWalls: return "square.split.2x1"
        case .marker: return "qrcode"
        case .byHand: return "hand.draw"
        }
    }
}

enum FloorSessions {
    /// Colours for rooms by session on the plan (the plan is drawn on a dark background).
    static let palette = ["#4D8DF7", "#47D6A0", "#F2B04A", "#C084FC", "#FF8A65", "#4DD0E1", "#F06292", "#AED581"]

    static func hex(forSession index: Int) -> String { palette[(max(1, index) - 1) % palette.count] }

    /// The session that added a room, if the floor records sessions.
    static func session(ofRoom id: String, in floor: Floor) -> ScanSessionRecord? {
        floor.scanSessions?.first { $0.roomIds.contains(id) }
    }

    /// Records the floor's existing plan as session 1, the first time rooms are added to it.
    static func ensureBaseline(_ f: inout Floor) {
        guard f.scanSessions == nil || f.scanSessions!.isEmpty, f.hasGeometry else { return }
        var r = ScanSessionRecord(index: 1, at: f.scannedAt ?? Date(), lineUp: .firstScan)
        r.roomIds = f.rooms.map { $0.id }
        r.wallIds = f.walls.map { $0.id }
        r.openingIds = f.openings.map { $0.id }
        r.obstacleIds = f.obstacles.map { $0.id }
        r.deviceIds = (f.devices ?? []).map { $0.id }
        let pts = f.walls.flatMap { [$0.start, $0.end] }
        if let b = Bounds2D(points: pts) { r.areaMin = b.min; r.areaMax = b.max }
        f.scanSessions = [r]
    }

    static func nextIndex(_ f: Floor) -> Int { ((f.scanSessions ?? []).map { $0.index }.max() ?? (f.hasGeometry ? 1 : 0)) + 1 }

    /// The floor without what one session added. Shared walls merged into older walls stay
    /// (they belong to the older session). APs are never removed.
    static func removing(session index: Int, from f: Floor) -> Floor {
        guard let s = f.scanSessions?.first(where: { $0.index == index }) else { return f }
        var out = f
        let rooms = Set(s.roomIds), walls = Set(s.wallIds), openings = Set(s.openingIds)
        let objects = Set(s.obstacleIds), devices = Set(s.deviceIds)
        out.rooms.removeAll { rooms.contains($0.id) }
        out.walls.removeAll { walls.contains($0.id) }
        out.openings.removeAll { openings.contains($0.id) || ($0.wallId.map { walls.contains($0) } ?? false) }
        out.obstacles.removeAll { objects.contains($0.id) }
        // Devices the surveyor confirmed or linked to an AP are kept.
        out.devices = out.devices?.filter { !devices.contains($0.id) || $0.status == .confirmed || $0.linkedAPId != nil }
        out.scanSessions = f.scanSessions?.filter { $0.index != index }
        return out
    }
}

// MARK: Gaps: doorways that lead to unscanned space

/// A doorway or opening with a scanned room on one side and nothing scanned on the other.
/// On a floor scanned in sessions these are where the next session starts.
struct FloorGap: Hashable, Identifiable {
    var id: String
    /// Centre of the doorway on the plan.
    var position: Vec2
    /// Unit direction from the scanned room into the unscanned side.
    var outward: Vec2
    var kind: OpeningKind
    var widthM: Double
    /// Name of the scanned room it leads out of.
    var fromRoom: String

    /// Short words for the side it faces ("north-east").
    var heading: String {
        let deg = (atan2(outward.y, outward.x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        let names = ["east", "north-east", "north", "north-west", "west", "south-west", "south", "south-east"]
        return names[Int(((deg + 22.5) / 45).rounded(.down)) % 8]
    }

    var title: String { "\(kind == .door ? "Door" : "Opening") from \(fromRoom), \(heading) side" }
}

enum FloorGaps {
    /// How far either side of the doorway is checked for a room.
    static let probeM = 0.7

    static func find(_ f: Floor) -> [FloorGap] {
        var out: [FloorGap] = []
        let rooms = f.rooms.filter { $0.polygon.count >= 3 }
        guard !rooms.isEmpty else { return [] }
        func room(at p: Vec2) -> Room? { rooms.first { pointInPolygon(p, $0.polygon) } }
        for o in f.openings where o.kind != .window {
            let dir: Vec2
            if let w = f.wall(o.wallId) { dir = (w.end - w.start).normalized } else { continue }
            guard dir.length > 0.5 else { continue }
            let n = dir.perpendicular
            let a = o.center + n * probeM, b = o.center - n * probeM
            let ra = room(at: a), rb = room(at: b)
            switch (ra, rb) {
            case (let r?, nil):
                out.append(FloorGap(id: o.id, position: o.center, outward: n * -1, kind: o.kind, widthM: o.widthM, fromRoom: r.name))
            case (nil, let r?):
                out.append(FloorGap(id: o.id, position: o.center, outward: n, kind: o.kind, widthM: o.widthM, fromRoom: r.name))
            default:
                continue
            }
        }
        return out
    }
}

// MARK: Doorframe QR labels (anchors)

/// Stable IDs for printed doorframe labels: "AN-7K3M-Q9TD", in a QR code as "SSAN:AN-7K3M-Q9TD".
/// A label stuck on a doorframe is seen in both sessions and gives an exact common point.
enum AnchorMarker {
    static let qrPrefix = "SSAN:"
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func make(existing: Set<String>, random: () -> UInt64 = { UInt64.random(in: 0...UInt64.max) }) -> String {
        while true {
            var v = random()
            var chars: [Character] = []
            for _ in 0..<8 { chars.append(alphabet[Int(v & 31)]); v >>= 5 }
            let id = "AN-" + String(chars[0..<4]) + "-" + String(chars[4..<8])
            if !existing.contains(id) { return id }
        }
    }

    static func qrPayload(_ id: String) -> String { qrPrefix + id }

    static func parse(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.hasPrefix(qrPrefix) { t.removeFirst(qrPrefix.count) }
        let parts = t.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "AN", parts[1].count == 4, parts[2].count == 4,
              (parts[1] + parts[2]).allSatisfy({ alphabet.contains($0) }) else { return nil }
        return t
    }
}

/// A doorframe label on the floor's plan.
struct FloorAnchor: Codable, Hashable, Identifiable {
    var id: String          // the marker ID, "AN-…"
    var position: Vec2
    var heightM: Double?
    /// Session that first saw it.
    var session: Int?
    var seenAt: Date?
    /// Times it was seen across sessions.
    var sightings: Int?
}

/// Where each doorframe label was seen during one scan, in that scan's AR coordinates.
struct AnchorSightings: Hashable {
    struct Mean: Hashable {
        var world: Vec3
        var n: Int
    }
    private(set) var byId: [String: Mean] = [:]

    var isEmpty: Bool { byId.isEmpty }
    var count: Int { byId.count }

    mutating func add(_ id: String, world: Vec3) {
        guard var m = byId[id] else { byId[id] = Mean(world: world, n: 1); return }
        let n = Double(m.n + 1)
        m.world = Vec3(m.world.x + (world.x - m.world.x) / n, m.world.y + (world.y - m.world.y) / n,
                       m.world.z + (world.z - m.world.z) / n)
        m.n += 1
        byId[id] = m
    }

    mutating func move(by t: PlanTransform) {
        for k in byId.keys { byId[k]!.world = t.apply(byId[k]!.world) }
    }

    /// Plan positions, ids sorted.
    var points: [(id: String, plan: Vec2, y: Double, n: Int)] {
        byId.keys.sorted().map { k in (k, byId[k]!.world.plan, byId[k]!.world.y, byId[k]!.n) }
    }
}

extension FloorAnchor {
    /// The floor's labels after a scan saw `seen` (already in the floor's coordinates): known ones
    /// get a sighting, new ones are added.
    static func record(_ seen: AnchorSightings, into existing: [FloorAnchor], floorY: Double, session: Int, at: Date = Date()) -> [FloorAnchor] {
        var out = existing
        for s in seen.points {
            if let i = out.firstIndex(where: { $0.id == s.id }) {
                out[i].sightings = (out[i].sightings ?? 1) + 1
            } else {
                out.append(FloorAnchor(id: s.id, position: s.plan, heightM: (s.y - floorY).rounded(toPlaces: 2),
                                       session: session, seenAt: at, sightings: 1))
            }
        }
        return out
    }
}
