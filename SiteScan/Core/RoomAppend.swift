import Foundation

// Adding newly scanned rooms to a floor that already has rooms ("Add rooms"), for a floor too
// big to scan in one go. The new scan must already be in the floor's coordinates (lined up by
// the saved map, shared walls, a doorframe label, or by hand: see AppendAlignment).
//
// The rule is simple: what is already on the plan is never replaced. From the new scan:
//   - Rooms are added, except ones that mostly lie inside rooms already on the plan (the
//     surveyor starts each session by looking at a room scanned before).
//   - A wall that lies on a wall already on the plan (a shared wall seen from the other side) is
//     not added twice: the old wall stays, with its material and measured thickness. A wall that
//     only partly overlaps keeps the part that is new.
//   - Doors and windows on a merged wall move onto the old wall, unless it already has one there.
//   - Objects and devices inside rooms already on the plan are left out; the rest are added.
//
// Cost: one pass over the new walls against the old ones, once, when the session finishes, on
// the background finish thread. A 300-wall floor is well under 100 ms.

enum RoomAppend {
    /// A new wall within this distance of a parallel old wall lies on it.
    static let sameWallM = 0.35
    /// Walls within this angle are parallel.
    static let angleTolDeg = 10.0
    /// A new wall this much covered by old walls is a duplicate.
    static let duplicateShare = 0.8
    /// Shortest new piece of a partly overlapping wall that is kept.
    static let minPieceM = 0.6
    /// A new room this much inside old rooms was scanned before.
    static let overlapShare = 0.5

    struct Report: Hashable {
        var roomsAdded = 0, roomsSkipped = 0
        var wallsAdded = 0, wallsShared = 0, wallsTrimmed = 0, wallsInsideOld = 0
        var openingsAdded = 0, openingsMerged = 0
        var objectsAdded = 0, objectsSkipped = 0
        var devicesAdded = 0
        var addedRoomNames: [String] = []

        var summary: String {
            var s = "Added \(roomsAdded) room(s)"
            if !addedRoomNames.isEmpty { s += " (" + addedRoomNames.prefix(6).joined(separator: ", ") + (addedRoomNames.count > 6 ? "…" : "") + ")" }
            s += ", \(wallsAdded) wall(s), \(openingsAdded) door(s) and window(s) and \(objectsAdded) object(s) to the floor."
            if wallsShared > 0 { s += " \(wallsShared) wall(s) were already on the plan (shared walls), so they kept their material and thickness." }
            if roomsSkipped > 0 { s += " \(roomsSkipped) room(s) were already scanned and were left as they were." }
            return s + " Rooms from earlier sessions are unchanged."
        }
    }

    /// What the session added, for its ScanSessionRecord.
    struct Added: Hashable {
        var roomIds: [String] = []
        var wallIds: [String] = []
        var openingIds: [String] = []
        var obstacleIds: [String] = []
        var deviceIds: [String] = []
        var sharedWalls = 0
    }

    struct Result {
        var floor: Floor
        var report: Report
        var added: Added
    }

    /// The floor with the new scan's rooms added. `new` holds only the new scan's content
    /// (walls, openings, objects, rooms, devices, evidence, files), in the floor's coordinates.
    static func apply(new: Floor, onto old: Floor) -> Result {
        var out = old
        var r = Report()
        var added = Added()
        let oldRooms = old.rooms.filter { $0.polygon.count >= 3 }
        let cosTol = cos(angleTolDeg * .pi / 180)

        func insideOld(_ p: Vec2, margin: Double = 0) -> Bool {
            oldRooms.contains { room in
                guard pointInPolygon(p, room.polygon) else { return false }
                guard margin > 0 else { return true }
                for i in room.polygon.indices where Segment(a: room.polygon[i], b: room.polygon[(i + 1) % room.polygon.count]).distance(to: p) < margin {
                    return false
                }
                return true
            }
        }

        // Rooms first: which new rooms are new.
        var keptRooms: [Room] = []
        var takenRoomIds = Set(old.rooms.map { $0.id })
        var takenNames = Set(old.rooms.map { $0.name })
        for var room in new.rooms where room.polygon.count >= 3 {
            if share(of: room.polygon, insideAnyOf: oldRooms) >= overlapShare {
                r.roomsSkipped += 1
                continue
            }
            room.id = RoomPatch.unique(room.id, in: &takenRoomIds)
            room.name = uniqueName(room.name, in: &takenNames)
            keptRooms.append(room)
        }
        func insideKeptNew(_ p: Vec2) -> Bool { keptRooms.contains { pointInPolygon(p, $0.polygon) } }

        // Walls.
        var takenWalls = Set(old.walls.map { $0.id })
        /// New wall id -> where its openings go: a kept piece (new id, start along the old line) or an old wall.
        struct Piece { var id: String; var from: Double; var to: Double }
        var pieces: [String: [Piece]] = [:]
        var sharedWith: [String: String] = [:]   // new wall id -> old wall id it lies on (for the covered part)
        for w in new.walls {
            let seg = w.segment
            let len = seg.length
            guard len > 0.05 else { continue }
            let dir = seg.direction
            // A wall well inside a room already on the plan is that room seen again.
            if insideOld(seg.midpoint, margin: 0.5) && !insideKeptNew(seg.midpoint) {
                r.wallsInsideOld += 1
                continue
            }
            // Parts of this wall that lie on old walls.
            var covered: [(Double, Double)] = []
            var best: (id: String, overlap: Double)?
            for o in old.walls {
                let os = o.segment
                guard abs(os.direction.dot(dir)) >= cosTol else { continue }
                // Both ends of the overlap must be close to the old wall's line.
                let da = abs(os.signedLineDistance(to: seg.a)), db = abs(os.signedLineDistance(to: seg.b))
                guard min(da, db) <= sameWallM * 1.5, max(da, db) <= sameWallM * 2 else { continue }
                let t0 = (os.a - seg.a).dot(dir), t1 = (os.b - seg.a).dot(dir)
                let lo = max(0, min(t0, t1)), hi = min(len, max(t0, t1))
                guard hi - lo > 0.1 else { continue }
                // Distance at the overlap's middle.
                let mid = seg.a + dir * ((lo + hi) / 2)
                guard abs(os.signedLineDistance(to: mid)) <= sameWallM else { continue }
                covered.append((lo, hi))
                if best == nil || hi - lo > best!.overlap { best = (o.id, hi - lo) }
            }
            let merged = union(covered)
            let coveredLen = merged.reduce(0) { $0 + ($1.1 - $1.0) }
            if let best { sharedWith[w.id] = best.id }
            if coveredLen >= duplicateShare * len {
                r.wallsShared += 1
                added.sharedWalls += 1
                continue
            }
            let free = complement(merged, within: len).filter { $0.1 - $0.0 >= minPieceM }
            guard !free.isEmpty else { r.wallsShared += 1; added.sharedWalls += 1; continue }
            if coveredLen > 0.1 { r.wallsTrimmed += 1 }
            var ps: [Piece] = []
            for (k, f) in free.enumerated() {
                var nw = w
                nw.id = RoomPatch.unique(k == 0 ? w.id : "\(w.id)_\(k + 1)", in: &takenWalls)
                nw.start = seg.a + dir * f.0
                nw.end = seg.a + dir * f.1
                out.walls.append(nw)
                added.wallIds.append(nw.id)
                r.wallsAdded += 1
                ps.append(Piece(id: nw.id, from: f.0, to: f.1))
            }
            pieces[w.id] = ps
        }

        // Doors, windows and openings.
        var takenOpenings = Set(out.openings.map { $0.id })
        for var o in new.openings {
            if let wid = o.wallId {
                if let ps = pieces[wid], let p = ps.first(where: { o.offsetM >= $0.from - 0.05 && o.offsetM <= $0.to + 0.05 }) {
                    o.wallId = p.id
                    o.offsetM = max(0, o.offsetM - p.from)
                } else if let oldId = sharedWith[wid], let ow = old.wall(oldId) {
                    // On a shared wall: keep the one already there.
                    if out.openings.contains(where: { $0.wallId == oldId && $0.center.distance(to: o.center) < 0.6 }) {
                        r.openingsMerged += 1
                        continue
                    }
                    o.wallId = oldId
                    o.offsetM = max(0, min(ow.segment.length, ow.segment.closestParameter(to: o.center) * ow.segment.length))
                } else {
                    continue   // its wall was left out (inside an old room)
                }
            } else {
                if insideOld(o.center, margin: 0.3) && !insideKeptNew(o.center) { continue }
                if out.openings.contains(where: { $0.center.distance(to: o.center) < 0.6 }) { r.openingsMerged += 1; continue }
            }
            o.id = RoomPatch.unique(o.id, in: &takenOpenings)
            out.openings.append(o)
            added.openingIds.append(o.id)
            r.openingsAdded += 1
        }

        // Rooms.
        out.rooms += keptRooms
        added.roomIds = keptRooms.map { $0.id }
        r.roomsAdded = keptRooms.count
        r.addedRoomNames = keptRooms.map { $0.name }

        // Objects.
        var takenObjects = Set(out.obstacles.map { $0.id })
        var objectRename: [String: String] = [:]
        for var o in new.obstacles {
            let c = RoomPatch.centre(o.polygon)
            let dupe = old.obstacles.contains { $0.category == o.category && RoomPatch.centre($0.polygon).distance(to: c) < 0.4 }
            if dupe || (insideOld(c) && !insideKeptNew(c)) { r.objectsSkipped += 1; continue }
            let id = RoomPatch.unique(o.id, in: &takenObjects)
            if id != o.id { objectRename[o.id] = id; o.id = id }
            out.obstacles.append(o)
            added.obstacleIds.append(o.id)
            r.objectsAdded += 1
        }

        // Devices.
        let oldDevices = old.devices ?? []
        let oldDeviceIds = Set(oldDevices.map { $0.id })
        var takenDevices = oldDeviceIds
        var deviceRename: [String: String] = [:]
        for var d in new.devices ?? [] where !oldDeviceIds.contains(d.id) {
            if oldDevices.contains(where: { $0.category == d.category && $0.position.distance(to: d.position) < 0.6 }) { continue }
            if insideOld(d.position) && !insideKeptNew(d.position) { continue }
            let id = RoomPatch.unique(d.id, in: &takenDevices)
            if id != d.id { deviceRename[d.id] = id; d.id = id }
            out.devices = (out.devices ?? []) + [d]
            added.deviceIds.append(d.id)
            r.devicesAdded += 1
        }

        // Evidence, renumbered so ids stay unique and point at the kept ids.
        var takenEvidence = Set((out.evidence ?? []).map { $0.id })
        var evidence: [EvidenceItem] = []
        for var e in new.evidence ?? [] {
            if let o = e.objectId {
                switch e.objectType {
                case "wall": e.objectId = pieces[o]?.first?.id ?? sharedWith[o] ?? o
                case "obstacle": e.objectId = objectRename[o] ?? o
                case "device", "device_crop": e.objectId = deviceRename[o] ?? o
                default: break
                }
            }
            e.id = RoomPatch.unique(e.id, in: &takenEvidence)
            evidence.append(e)
        }
        if !evidence.isEmpty { out.evidence = (out.evidence ?? []) + evidence }

        out.scanFiles = old.scanFiles + new.scanFiles.filter { !old.scanFiles.contains($0) }
        out.scannedAt = new.scannedAt ?? old.scannedAt
        if let nc = new.coverage { out.coverage = old.coverage.map { $0.merging(nc) } ?? nc }
        if out.ceilingHeightM == nil { out.ceilingHeightM = new.ceilingHeightM }
        return Result(floor: out, report: r, added: added)
    }

    // MARK: Pieces

    /// Share of a polygon's area inside any of `rooms`, by sampling a grid (at most ~400 points).
    static func share(of poly: [Vec2], insideAnyOf rooms: [Room]) -> Double {
        guard !rooms.isEmpty, let b = Bounds2D(points: poly) else { return 0 }
        let area = abs(polygonArea(poly))
        guard area > 0.01 else { return 0 }
        let step = max(0.25, (area / 400).squareRoot())
        var total = 0, inside = 0
        var y = b.min.y + step / 2
        while y < b.max.y {
            var x = b.min.x + step / 2
            while x < b.max.x {
                let p = Vec2(x, y)
                if pointInPolygon(p, poly) {
                    total += 1
                    if rooms.contains(where: { pointInPolygon(p, $0.polygon) }) { inside += 1 }
                }
                x += step
            }
            y += step
        }
        return total == 0 ? 0 : Double(inside) / Double(total)
    }

    static func union(_ intervals: [(Double, Double)]) -> [(Double, Double)] {
        let s = intervals.sorted { $0.0 < $1.0 }
        var out: [(Double, Double)] = []
        for i in s {
            if let last = out.last, i.0 <= last.1 + 0.05 { out[out.count - 1].1 = max(last.1, i.1) } else { out.append(i) }
        }
        return out
    }

    static func complement(_ covered: [(Double, Double)], within len: Double) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        var at = 0.0
        for c in covered {
            if c.0 > at { out.append((at, c.0)) }
            at = max(at, c.1)
        }
        if at < len { out.append((at, len)) }
        return out
    }

    static func uniqueName(_ name: String, in taken: inout Set<String>) -> String {
        var candidate = name
        var n = 2
        while taken.contains(candidate) { candidate = "\(name) \(n)"; n += 1 }
        taken.insert(candidate)
        return candidate
    }
}

extension CoverageGrid {
    /// This grid with another's hits added (both in the same plan coordinates).
    func merging(_ other: CoverageGrid) -> CoverageGrid {
        var out = self
        guard other.cols > 0 else { return out }
        if out.cols == 0 { return other }
        for j in 0..<other.rows {
            for i in 0..<other.cols {
                let h = other.hits[j * other.cols + i]
                if h > 0 { out.add(other.center(i, j), weight: h) }
            }
        }
        return out
    }
}
