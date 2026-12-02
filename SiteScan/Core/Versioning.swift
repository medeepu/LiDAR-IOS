import Foundation

// Numbered versions per floor. A version is a frozen snapshot of the floor's plan
// (walls, openings, objects, rooms, APs, dimensions). The metadata lives on the floor
// (Floor.versions); the snapshot JSON lives beside the project in
// versions/<floorId>/v<n>.json, written by the app's store. Edits after the latest
// version are the floor's draft. Rolling back never deletes history: it saves the
// restored state as a new version.

enum VersionKind: String, Codable, CaseIterable {
    /// Saved automatically when a scan finishes.
    case scan
    /// Saved by hand from the floor's timeline.
    case edit
    /// An earlier version restored as the newest.
    case rollback
    /// Came in from a backup of the same site made on another phone.
    case imported
    /// Created on first launch of the versioned app for floors that already had a plan.
    case baseline

    var label: String {
        switch self {
        case .scan: return "Scan"
        case .edit: return "Edits"
        case .rollback: return "Rollback"
        case .imported: return "From backup"
        case .baseline: return "Baseline"
        }
    }

    var symbol: String {
        switch self {
        case .scan: return "camera.metering.matrix"
        case .edit: return "pencil"
        case .rollback: return "arrow.uturn.backward"
        case .imported: return "tray.and.arrow.down"
        case .baseline: return "flag"
        }
    }
}

struct VersionCounts: Codable, Hashable {
    var walls = 0
    var confirmedWalls = 0
    var measuredWalls = 0
    var rooms = 0
    var openings = 0
    var objects = 0
    var accessPoints = 0
    var dimensions = 0
}

struct ScanVersion: Codable, Hashable, Identifiable {
    var id: String
    /// 1, 2, 3 … per floor. Never reused.
    var number: Int
    var kind: VersionKind
    var label: String
    var notes: String?
    var author: String
    var createdAt: Date
    /// Fingerprint of the plan content (FloorVersioning.fingerprint).
    var fingerprint: String
    var counts: VersionCounts
    /// What changed since the version before, in words ("3 walls added").
    var changes: [String]
    /// For a rollback: the version that was restored.
    var restoredFrom: Int?
    /// For an imported version: where it came from ("v3 by Asha on iPhone").
    var importedFrom: String?

    /// Snapshot file name inside versions/<floorId>/.
    var fileName: String { "v\(number).json" }
    var title: String { "v\(number)" }
}

enum FloorVersioning {
    /// The parts of a floor a version tracks. Floor identity (name, level, building) and
    /// scan by-products (evidence, coverage) are not part of it.
    struct Content: Codable, Hashable {
        var walls: [Wall]
        var openings: [Opening]
        var obstacles: [Obstacle]
        var rooms: [Room]
        var accessPoints: [AccessPoint]
        var dimensions: [DimensionLine]
        var ceilingHeightM: Double?
        var underlay: BlueprintUnderlay?
        var notes: String?
        var closets: [Closet]?
        var cableRuns: [CableRun]?
        var zones: [PlanZone]?
        var slabMaterialId: String?
        var alignOffset: Vec2?
        var alignRotationDeg: Double?
        var trays: [CableTray]?
        var devices: [DetectedDevice]?

        init(_ f: Floor) {
            walls = f.walls; openings = f.openings; obstacles = f.obstacles; rooms = f.rooms
            accessPoints = f.accessPoints; dimensions = f.dimensions ?? []
            ceilingHeightM = f.ceilingHeightM; underlay = f.underlay
            notes = (f.notes?.isEmpty ?? true) ? nil : f.notes
            closets = (f.closets ?? []).isEmpty ? nil : f.closets
            cableRuns = (f.cableRuns ?? []).isEmpty ? nil : f.cableRuns
            zones = (f.zones ?? []).isEmpty ? nil : f.zones
            slabMaterialId = f.slabMaterialId
            alignOffset = f.alignOffset
            alignRotationDeg = (f.alignRotationDeg ?? 0) == 0 ? nil : f.alignRotationDeg
            trays = (f.trays ?? []).isEmpty ? nil : f.trays
            // Only reviewed devices are part of the plan; new suggestions don't make a draft.
            let reviewed = (f.devices ?? []).filter { $0.status != .suggested || $0.onPlan != nil }
            devices = reviewed.isEmpty ? nil : reviewed
        }
    }

    // MARK: Snapshots

    /// The floor as saved in a snapshot file: everything except its own history.
    static func snapshot(of f: Floor) -> Floor {
        var s = f
        s.versions = nil
        return s
    }

    static func encode(_ f: Floor) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(snapshot(of: f))
    }

    static func decode(_ data: Data) throws -> Floor {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Floor.self, from: data)
    }

    /// Stable hash of the plan content (FNV-1a, 64 bit, hex).
    static func fingerprint(_ f: Floor) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        let data = (try? enc.encode(Content(f))) ?? Data()
        var h: UInt64 = 0xcbf29ce484222325
        for b in data { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(format: "%016llx", h)
    }

    static func counts(_ f: Floor) -> VersionCounts {
        VersionCounts(walls: f.walls.count,
                      confirmedWalls: f.walls.filter { $0.materialSource == .confirmed }.count,
                      measuredWalls: f.walls.filter { $0.thicknessSource != .materialDefault }.count,
                      rooms: f.rooms.count, openings: f.openings.count, objects: f.obstacles.count,
                      accessPoints: f.accessPoints.count, dimensions: f.dimensions?.count ?? 0)
    }

    // MARK: Draft state

    static func latest(_ f: Floor) -> ScanVersion? { f.versions?.max { $0.number < $1.number } }

    /// True when the floor has plan content that no version holds yet.
    static func hasDraft(_ f: Floor) -> Bool {
        guard let v = latest(f) else { return f.hasGeometry || !f.accessPoints.isEmpty }
        return v.fingerprint != fingerprint(f)
    }

    static func nextNumber(_ f: Floor) -> Int { (f.versions?.map { $0.number }.max() ?? 0) + 1 }

    /// Builds the metadata for a new version of `f`. `previous` is the plan of the version before
    /// (nil for the first), used for the change list.
    static func makeVersion(of f: Floor, previous: Floor?, kind: VersionKind, label: String? = nil,
                            notes: String? = nil, author: String, at date: Date = Date(),
                            restoredFrom: Int? = nil, importedFrom: String? = nil) -> ScanVersion {
        ScanVersion(id: UUID().uuidString, number: nextNumber(f), kind: kind,
                    label: (label?.isEmpty == false ? label! : kind.label), notes: notes, author: author,
                    createdAt: date, fingerprint: fingerprint(f), counts: counts(f),
                    changes: previous.map { changes(from: $0, to: f) } ?? firstChanges(f),
                    restoredFrom: restoredFrom, importedFrom: importedFrom)
    }

    /// Puts a snapshot's plan back on the floor. The floor keeps its identity (id, name, level,
    /// elevation, building) and its history.
    static func restore(_ snapshot: Floor, onto current: Floor) -> Floor {
        var f = snapshot
        f.id = current.id
        f.name = current.name
        f.level = current.level
        f.elevationM = current.elevationM
        f.buildingId = current.buildingId
        f.versions = current.versions
        return f
    }

    // MARK: Change list

    private static func firstChanges(_ f: Floor) -> [String] {
        var out: [String] = []
        if !f.walls.isEmpty { out.append(plural(f.walls.count, "wall")) }
        if !f.rooms.isEmpty { out.append(plural(f.rooms.count, "room")) }
        if !f.openings.isEmpty { out.append(plural(f.openings.count, "door or window", "doors and windows")) }
        if !f.obstacles.isEmpty { out.append(plural(f.obstacles.count, "object")) }
        if !f.accessPoints.isEmpty { out.append(plural(f.accessPoints.count, "AP")) }
        return out.isEmpty ? ["Empty floor"] : out
    }

    /// What changed between two plans, in words, most important first.
    static func changes(from old: Floor, to new: Floor) -> [String] {
        var out: [String] = []

        func idDiff<T: Identifiable & Hashable>(_ a: [T], _ b: [T]) -> (added: Int, removed: Int, changed: Int) where T.ID == String {
            let oldById = Dictionary(a.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
            let newIds = Set(b.map { $0.id })
            let added = b.filter { oldById[$0.id] == nil }.count
            let removed = a.filter { !newIds.contains($0.id) }.count
            let changed = b.filter { x in oldById[x.id].map { $0 != x } ?? false }.count
            return (added, removed, changed)
        }
        func describe(_ d: (added: Int, removed: Int, changed: Int), _ one: String, _ many: String? = nil) {
            if d.added > 0 { out.append("\(plural(d.added, one, many)) added") }
            if d.removed > 0 { out.append("\(plural(d.removed, one, many)) removed") }
            if d.changed > 0 { out.append("\(plural(d.changed, one, many)) changed") }
        }

        // Walls: say what kind of change, since that's what a reviewer of the timeline cares about.
        let oldWalls = Dictionary(old.walls.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let newWallIds = Set(new.walls.map { $0.id })
        let wallsAdded = new.walls.filter { oldWalls[$0.id] == nil }.count
        let wallsRemoved = old.walls.filter { !newWallIds.contains($0.id) }.count
        var confirmed = 0, measured = 0, materialChanged = 0, moved = 0, other = 0
        for w in new.walls {
            guard let o = oldWalls[w.id], o != w else { continue }
            if o.start.distance(to: w.start) > 0.02 || o.end.distance(to: w.end) > 0.02 { moved += 1 }
            else if o.materialSource != .confirmed && w.materialSource == .confirmed { confirmed += 1 }
            else if o.materialId != w.materialId { materialChanged += 1 }
            else if o.thicknessSource == .materialDefault && w.thicknessSource != .materialDefault { measured += 1 }
            else { other += 1 }
        }
        if wallsAdded > 0 { out.append("\(plural(wallsAdded, "wall")) added") }
        if wallsRemoved > 0 { out.append("\(plural(wallsRemoved, "wall")) removed") }
        if moved > 0 { out.append("\(plural(moved, "wall")) moved") }
        if confirmed > 0 { out.append("\(plural(confirmed, "material")) confirmed") }
        if materialChanged > 0 { out.append("\(plural(materialChanged, "wall material")) changed") }
        if measured > 0 { out.append("\(plural(measured, "wall thickness", "wall thicknesses")) measured") }
        if other > 0 { out.append("\(plural(other, "wall")) edited") }

        // APs by id, with moves called out.
        let oldAPs = Dictionary(old.accessPoints.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let newAPIds = Set(new.accessPoints.map { $0.id })
        let apAdded = new.accessPoints.filter { oldAPs[$0.id] == nil }.count
        let apRemoved = old.accessPoints.filter { !newAPIds.contains($0.id) }.count
        var apMoved = 0, apEdited = 0
        for a in new.accessPoints {
            guard let o = oldAPs[a.id], o != a else { continue }
            if o.position.distance(to: a.position) > 0.05 || abs(o.mountHeightM - a.mountHeightM) > 0.05 { apMoved += 1 } else { apEdited += 1 }
        }
        if apAdded > 0 { out.append("\(plural(apAdded, "AP")) added") }
        if apRemoved > 0 { out.append("\(plural(apRemoved, "AP")) removed") }
        if apMoved > 0 { out.append("\(plural(apMoved, "AP")) moved") }
        if apEdited > 0 { out.append("\(plural(apEdited, "AP")) edited") }

        describe(idDiff(old.rooms, new.rooms), "room")
        describe(idDiff(old.openings, new.openings), "door or window", "doors and windows")
        describe(idDiff(old.obstacles, new.obstacles), "object")
        describe(idDiff(old.dimensions ?? [], new.dimensions ?? []), "dimension")
        if old.ceilingHeightM != new.ceilingHeightM { out.append("Ceiling height changed") }
        if old.underlay != new.underlay { out.append(new.underlay == nil ? "Blueprint removed" : "Blueprint changed") }
        if (old.notes ?? "") != (new.notes ?? "") { out.append("Floor notes edited") }
        describe(idDiff(old.closets ?? [], new.closets ?? []), "closet")
        describe(idDiff(old.cableRuns ?? [], new.cableRuns ?? []), "cable run")
        return out.isEmpty ? ["No plan changes"] : out
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : (many ?? one + "s"))"
    }

    // MARK: Merging a backup of the same floor

    /// What to do with each version of an incoming floor (from a backup of the same site made on
    /// another phone): versions whose plan this phone already has are skipped, the rest are added
    /// as new local versions in their original order. `incomingCurrent` is the incoming floor's
    /// live plan, added last when it matches none of its own versions (an unsaved draft there).
    struct MergeStep: Hashable {
        /// Incoming version number, or nil for the incoming floor's unsaved draft.
        var incomingNumber: Int?
        var newNumber: Int
    }

    static func mergePlan(local: [ScanVersion], localCurrentFingerprint: String,
                          incoming: [ScanVersion], incomingCurrentFingerprint: String) -> [MergeStep] {
        var known = Set(local.map { $0.fingerprint })
        known.insert(localCurrentFingerprint)
        var next = (local.map { $0.number }.max() ?? 0) + 1
        var steps: [MergeStep] = []
        for v in incoming.sorted(by: { $0.number < $1.number }) where !known.contains(v.fingerprint) {
            steps.append(MergeStep(incomingNumber: v.number, newNumber: next))
            known.insert(v.fingerprint)
            next += 1
        }
        if !known.contains(incomingCurrentFingerprint) {
            steps.append(MergeStep(incomingNumber: nil, newNumber: next))
        }
        return steps
    }
}
