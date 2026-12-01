import Foundation

// Audit trail: every save compares the old and new project and records what
// changed (who, when, which object, old -> new). Foundation only.

enum AuditLog {
    static let maxEntries = 5000

    static func diff(old: SiteProject, new: SiteProject, user: String, at: Date = Date()) -> [AuditEntry] {
        var out: [AuditEntry] = []
        func add(_ floorId: String?, _ type: String, _ id: String, _ action: String, _ detail: String) {
            out.append(AuditEntry(id: UUID().uuidString, at: at, user: user, floorId: floorId,
                                  objectType: type, objectId: id, action: action, detail: detail))
        }
        let lib = new.materials

        // Site
        if old.name != new.name { add(nil, "site", new.id, "renamed", "\(old.name) → \(new.name)") }
        if old.building != new.building { add(nil, "site", new.id, "edited", "building: \(old.building) → \(new.building)") }
        if old.notes != new.notes { add(nil, "site", new.id, "notes", "site notes edited") }
        if let a = old.rf, let b = new.rf, a != b {
            var what: [String] = []
            if a.country != b.country { what.append("country \(a.country) → \(b.country)") }
            if a.band24 != b.band24 || a.band5 != b.band5 || a.band6 != b.band6 || a.allowDFS != b.allowDFS { what.append("bands and channels") }
            if a.profiles != b.profiles || a.areaTypes != b.areaTypes || a.defaultProfileId != b.defaultProfileId { what.append("coverage targets") }
            add(nil, "site", new.id, "rf settings", what.isEmpty ? "edited" : what.joined(separator: ", "))
        }
        for (label, a, b) in [("client", old.client, new.client), ("address", old.address, new.address),
                              ("surveyor", old.surveyor, new.surveyor)] where (a ?? "") != (b ?? "") {
            add(nil, "site", new.id, "edited", "\(label): \(a ?? "") → \(b ?? "")")
        }

        // Materials (library edits)
        let oldMats = Dictionary(old.materials.materials.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for m in new.materials.materials {
            if let o = oldMats[m.id] {
                if o.attenuationDb != m.attenuationDb {
                    add(nil, "material", m.id, "edited",
                        "\(m.name) 5 GHz \(o.attenuationDb.ghz5.oneDecimal) → \(m.attenuationDb.ghz5.oneDecimal) dB")
                }
            } else if !old.materials.materials.isEmpty {
                add(nil, "material", m.id, "added", m.name)
            }
        }

        // Buildings
        let oldB = Dictionary((old.buildings ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newB = Set((new.buildings ?? []).map { $0.id })
        if !(old.buildings ?? []).isEmpty {
            for b in new.buildings ?? [] {
                if let o = oldB[b.id] {
                    if o.name != b.name { add(nil, "building", b.id, "renamed", "\(o.name) → \(b.name)") }
                } else {
                    add(nil, "building", b.id, "added", b.name)
                }
            }
            for b in old.buildings ?? [] where !newB.contains(b.id) { add(nil, "building", b.id, "deleted", b.name) }
        }

        // Floors
        let oldFloors = Dictionary(old.floors.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIds = Set(new.floors.map { $0.id })
        for f in old.floors where !newIds.contains(f.id) { add(f.id, "floor", f.id, "deleted", f.name) }
        for f in new.floors {
            guard let o = oldFloors[f.id] else { add(f.id, "floor", f.id, "added", "\(f.name) (level \(f.level))"); continue }
            if o.name != f.name { add(f.id, "floor", f.id, "renamed", "\(o.name) → \(f.name)") }
            if o.buildingId != nil, o.buildingId != f.buildingId {
                let name = new.buildings?.first { $0.id == f.buildingId }?.name ?? "another building"
                add(f.id, "floor", f.id, "moved", "to \(name)")
            }
            let oldNums = Set((o.versions ?? []).map { $0.number })
            for v in f.versions ?? [] where !oldNums.contains(v.number) {
                add(f.id, "floor", f.id, "version", "\(v.title) \(v.label)" + (v.restoredFrom.map { " (restored v\($0))" } ?? ""))
            }
            if o.level != f.level || o.elevationM != f.elevationM {
                add(f.id, "floor", f.id, "edited", "level \(o.level) → \(f.level), elevation \(o.elevationM.twoDecimals) → \(f.elevationM.twoDecimals) m")
            }
            if o.scannedAt != f.scannedAt, f.scannedAt != nil {
                add(f.id, "floor", f.id, "scanned", "\(f.walls.count) walls, \(f.openings.count) openings, \(f.rooms.count) rooms")
                continue   // a re-scan replaces geometry; don't log every wall
            }
            if (o.notes ?? "") != (f.notes ?? "") { add(f.id, "floor", f.id, "notes", "floor notes edited") }

            diffWalls(o, f, lib: lib, add: add)
            diffAPs(o, f, add: add)
            diffRooms(o, f, add: add)
            diffOpenings(o, f, lib: lib, add: add)
            diffInfrastructure(o, f, add: add)
            let od = o.dimensions?.count ?? 0, nd = f.dimensions?.count ?? 0
            if od != nd { add(f.id, "floor", f.id, nd > od ? "measured" : "edited", "\(nd) dimension line(s)") }
        }
        return out
    }

    private static func diffInfrastructure(_ o: Floor, _ f: Floor, add: (String?, String, String, String, String) -> Void) {
        let oldC = Dictionary((o.closets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newC = Set((f.closets ?? []).map { $0.id })
        for c in o.closets ?? [] where !newC.contains(c.id) { add(f.id, "closet", c.id, "deleted", c.name) }
        for c in f.closets ?? [] {
            if let p = oldC[c.id] {
                if p.position.distance(to: c.position) > 0.01 { add(f.id, "closet", c.id, "moved", c.name) }
                else if p != c { add(f.id, "closet", c.id, "edited", c.name) }
            } else {
                add(f.id, "closet", c.id, "added", "\(c.kind.short) \(c.name)")
            }
        }
        let oldR = Dictionary((o.cableRuns ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newR = Set((f.cableRuns ?? []).map { $0.id })
        let apName = { (id: String) in f.accessPoints.first { $0.id == id }?.name ?? o.accessPoints.first { $0.id == id }?.name ?? id }
        for r in o.cableRuns ?? [] where !newR.contains(r.id) { add(f.id, "cable", r.id, "deleted", "to \(apName(r.apId))") }
        for r in f.cableRuns ?? [] {
            if let p = oldR[r.id] { if p != r { add(f.id, "cable", r.id, "edited", "to \(apName(r.apId))") } }
            else { add(f.id, "cable", r.id, "added", "to \(apName(r.apId))") }
        }
    }

    private static func diffWalls(_ o: Floor, _ f: Floor, lib: MaterialLibrary,
                                  add: (String?, String, String, String, String) -> Void) {
        let old = Dictionary(o.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(f.walls.map { $0.id })
        for w in o.walls where !ids.contains(w.id) { add(f.id, "wall", w.id, "deleted", "") }
        for w in f.walls {
            guard let p = old[w.id] else { add(f.id, "wall", w.id, "added", w.length.twoDecimals + " m"); continue }
            if p.materialId != w.materialId || p.materialSource != w.materialSource {
                add(f.id, "wall", w.id, w.materialSource == .confirmed ? "material confirmed" : "material changed",
                    "\(lib.material(p.materialId).name) → \(lib.material(w.materialId).name)")
            }
            if abs(p.thicknessM - w.thicknessM) > 0.0005 || p.thicknessSource != w.thicknessSource {
                add(f.id, "wall", w.id, "thickness", "\(Int((p.thicknessM * 100).rounded())) → \(Int((w.thicknessM * 100).rounded())) cm (\(w.thicknessSource.rawValue))")
            }
            if (p.notes ?? "") != (w.notes ?? "") { add(f.id, "wall", w.id, "notes", "notes edited") }
            if (p.photoFiles ?? []).count != (w.photoFiles ?? []).count { add(f.id, "wall", w.id, "photos", "\((w.photoFiles ?? []).count) photo(s)") }
            if (p.tags ?? []) != (w.tags ?? []) { add(f.id, "wall", w.id, "tags", (w.tags ?? []).joined(separator: ", ")) }
        }
    }

    private static func diffAPs(_ o: Floor, _ f: Floor, add: (String?, String, String, String, String) -> Void) {
        let old = Dictionary(o.accessPoints.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(f.accessPoints.map { $0.id })
        for a in o.accessPoints where !ids.contains(a.id) { add(f.id, "ap", a.id, "deleted", a.name) }
        for a in f.accessPoints {
            guard let p = old[a.id] else {
                add(f.id, "ap", a.id, "placed", "\(a.name) at \(a.mountHeightM.twoDecimals) m (\(a.placement.rawValue))")
                continue
            }
            var changes: [String] = []
            if p.name != a.name { changes.append("name \(p.name) → \(a.name)") }
            if p.mac != a.mac { changes.append("MAC \(p.mac.isEmpty ? "–" : p.mac) → \(a.mac)") }
            if p.serial != a.serial { changes.append("serial → \(a.serial)") }
            if p.model != a.model { changes.append("model → \(a.model)") }
            if (p.vendor ?? "") != (a.vendor ?? "") { changes.append("vendor → \(a.vendor ?? "")") }
            if (p.assetTag ?? "") != (a.assetTag ?? "") { changes.append("asset tag → \(a.assetTag ?? "")") }
            if (p.ipAddress ?? "") != (a.ipAddress ?? "") { changes.append("IP → \(a.ipAddress ?? "")") }
            if (p.channels ?? "") != (a.channels ?? "") { changes.append("channels → \(a.channels ?? "")") }
            if p.status != a.status { changes.append("status → \((a.status ?? .existing).label)") }
            if p.position.distance(to: a.position) > 0.01 { changes.append("moved \(p.position.distance(to: a.position).twoDecimals) m") }
            if abs(p.mountHeightM - a.mountHeightM) > 0.005 { changes.append("height \(p.mountHeightM.twoDecimals) → \(a.mountHeightM.twoDecimals) m") }
            if p.mounting != a.mounting { changes.append("mounting → \(a.mounting.label)") }
            if p.notes != a.notes { changes.append("notes edited") }
            if p.catalogId != a.catalogId { changes.append("catalogue model → \(a.catalogId ?? "none")") }
            if p.azimuthDeg != a.azimuthDeg || p.tiltDeg != a.tiltDeg {
                changes.append("aimed \(Int(a.azimuthDeg ?? 0))°" + (a.tiltDeg.map { ", tilt \(Int($0))°" } ?? ""))
            }
            if p.radios != a.radios { changes.append("radios edited") }
            if p.allPhotos.count != a.allPhotos.count { changes.append("\(a.allPhotos.count) photo(s)") }
            if !changes.isEmpty { add(f.id, "ap", a.id, "edited", changes.joined(separator: "; ")) }
        }
    }

    private static func diffRooms(_ o: Floor, _ f: Floor, add: (String?, String, String, String, String) -> Void) {
        let old = Dictionary(o.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for r in f.rooms {
            guard let p = old[r.id] else { add(f.id, "room", r.id, "added", r.name); continue }
            if p.name != r.name { add(f.id, "room", r.id, "renamed", "\(p.name) → \(r.name)") }
            if p.category != r.category { add(f.id, "room", r.id, "edited", "use → \(r.category ?? "")") }
            if p.ceilingHeightM != r.ceilingHeightM {
                add(f.id, "room", r.id, "ceiling", "\(p.ceilingHeightM?.twoDecimals ?? "–") → \(r.ceilingHeightM?.twoDecimals ?? "–") m (\(r.ceilingSource ?? ""))")
            }
            if (p.notes ?? "") != (r.notes ?? "") { add(f.id, "room", r.id, "notes", "notes edited") }
            if p.areaTypeId != r.areaTypeId { add(f.id, "room", r.id, "area type", r.areaTypeId ?? "from use") }
            if p.requirementId != r.requirementId { add(f.id, "room", r.id, "target", r.requirementId ?? "from area type") }
            if (p.photoFiles ?? []).count != (r.photoFiles ?? []).count { add(f.id, "room", r.id, "photos", "\((r.photoFiles ?? []).count) photo(s)") }
        }
    }

    private static func diffOpenings(_ o: Floor, _ f: Floor, lib: MaterialLibrary,
                                     add: (String?, String, String, String, String) -> Void) {
        let old = Dictionary(o.openings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for x in f.openings {
            guard let p = old[x.id] else { add(f.id, "opening", x.id, "added", x.kind.rawValue); continue }
            if p.materialId != x.materialId || p.materialSource != x.materialSource {
                add(f.id, "opening", x.id, "material", "\(lib.material(p.materialId).name) → \(lib.material(x.materialId).name)")
            }
            if (p.notes ?? "") != (x.notes ?? "") { add(f.id, "opening", x.id, "notes", "notes edited") }
        }
    }

    /// Appends entries and trims the log to maxEntries (oldest dropped).
    static func append(_ entries: [AuditEntry], to project: inout SiteProject) {
        guard !entries.isEmpty else { return }
        var log = project.audit ?? []
        for e in entries {
            // Coalesce bursts (typing notes, dragging a stepper): same object and action within 2 minutes.
            if let last = log.last, last.objectId == e.objectId, last.objectType == e.objectType,
               last.action == e.action, last.user == e.user, e.at.timeIntervalSince(last.at) < 120 {
                log[log.count - 1] = AuditEntry(id: last.id, at: e.at, user: e.user, floorId: e.floorId,
                                                objectType: e.objectType, objectId: e.objectId, action: e.action, detail: e.detail)
            } else {
                log.append(e)
            }
        }
        if log.count > maxEntries { log.removeFirst(log.count - maxEntries) }
        project.audit = log
    }
}

extension Double {
    var oneDecimal: String { String(format: "%.1f", self) }
    var twoDecimals: String { String(format: "%.2f", self) }
}
