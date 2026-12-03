import Foundation

// Patching one room: re-scan a single room and put it into the floor's plan, leaving the rest
// of the floor as it was. The new scan must already be in the floor's coordinates (it lined
// up with the floor's saved map, or its walls were fitted onto the walls around the room).
//
// What is replaced: walls, doors and windows on those walls, objects and detected devices
// inside the room (with a small margin, so the room's own walls are included), and the room
// itself. The room keeps its id, name and use, so requirements, APs and links stay put. APs are
// never touched: they are placed by the surveyor.
//
// Cost: one pass over the old and new objects, once, when the patch scan finishes.

enum RoomPatch {
    /// Walls whose middle is this close to the room's outline count as the room's walls.
    static let marginM = 0.4
    /// How far around the room the old plan is kept for lining up and carrying over.
    static let neighbourhoodM = 2.5

    struct Report: Hashable {
        var wallsRemoved = 0, wallsAdded = 0
        var openingsRemoved = 0, openingsAdded = 0
        var objectsRemoved = 0, objectsAdded = 0
        var devicesRemoved = 0, devicesAdded = 0
        var roomName = ""

        var summary: String {
            "Patched \(roomName): \(wallsAdded) wall(s) in place of \(wallsRemoved), \(openingsAdded) door(s) and window(s) in place of \(openingsRemoved), "
                + "\(objectsAdded) object(s) in place of \(objectsRemoved). The rest of the floor is unchanged."
        }
    }

    /// Inside the room, or within `margin` of its outline.
    static func inRegion(_ p: Vec2, _ poly: [Vec2], margin: Double = marginM) -> Bool {
        guard poly.count >= 3 else { return false }
        if pointInPolygon(p, poly) { return true }
        guard margin > 0 else { return false }
        for i in poly.indices {
            if Segment(a: poly[i], b: poly[(i + 1) % poly.count]).distance(to: p) <= margin { return true }
        }
        return false
    }

    static func centre(_ poly: [Vec2]) -> Vec2 {
        guard !poly.isEmpty else { return Vec2(0, 0) }
        return poly.reduce(Vec2(0, 0)) { $0 + $1 } * (1 / Double(poly.count))
    }

    /// The part of the floor around the room: what the patch scan is lined up with and carries
    /// materials, thickness and device decisions over from. Matching against the whole floor
    /// could put a room onto a look-alike elsewhere.
    static func neighbourhood(of floor: Floor, roomId: String) -> Floor? {
        guard let room = floor.rooms.first(where: { $0.id == roomId }), room.polygon.count >= 3 else { return nil }
        let poly = room.polygon
        var f = floor
        f.walls = floor.walls.filter { inRegion($0.segment.midpoint, poly, margin: neighbourhoodM) }
        let wallIds = Set(f.walls.map { $0.id })
        f.openings = floor.openings.filter { o in o.wallId.map { wallIds.contains($0) } ?? inRegion(o.center, poly, margin: neighbourhoodM) }
        f.obstacles = floor.obstacles.filter { inRegion(centre($0.polygon), poly, margin: neighbourhoodM) }
        f.rooms = [room]
        f.devices = floor.devices?.filter { inRegion($0.position, poly, margin: neighbourhoodM) }
        return f
    }

    /// The floor with the room replaced by what the patch scan found there.
    static func apply(patch new: Floor, onto old: Floor, roomId: String) -> (floor: Floor, report: Report)? {
        guard let room = old.rooms.first(where: { $0.id == roomId }), room.polygon.count >= 3 else { return nil }
        let poly = room.polygon
        var out = old
        var r = Report()
        r.roomName = room.name

        // Walls.
        let oldIn = old.walls.filter { inRegion($0.segment.midpoint, poly) }
        let oldInIds = Set(oldIn.map { $0.id })
        var newIn = new.walls.filter { inRegion($0.segment.midpoint, poly) }
        out.walls.removeAll { oldInIds.contains($0.id) }
        r.wallsRemoved = oldIn.count

        // New ids must not collide with what the floor keeps.
        var taken = Set(out.walls.map { $0.id })
        var wallRename: [String: String] = [:]
        for i in newIn.indices {
            let id = unique(newIn[i].id, in: &taken)
            if id != newIn[i].id { wallRename[newIn[i].id] = id; newIn[i].id = id }
        }
        out.walls += newIn
        r.wallsAdded = newIn.count
        let newInIds = Set(newIn.map { $0.id })

        // Doors and windows follow their walls.
        let oldOpenings = old.openings.filter { o in o.wallId.map { oldInIds.contains($0) } ?? inRegion(o.center, poly, margin: 0) }
        let oldOpeningIds = Set(oldOpenings.map { $0.id })
        out.openings.removeAll { oldOpeningIds.contains($0.id) }
        r.openingsRemoved = oldOpenings.count
        var takenOpenings = Set(out.openings.map { $0.id })
        var newOpenings: [Opening] = []
        for var o in new.openings {
            if let w = o.wallId { o.wallId = wallRename[w] ?? w }
            let belongs = o.wallId.map { newInIds.contains($0) } ?? inRegion(o.center, poly, margin: 0)
            guard belongs else { continue }
            o.id = unique(o.id, in: &takenOpenings)
            newOpenings.append(o)
        }
        out.openings += newOpenings
        r.openingsAdded = newOpenings.count

        // Objects inside the room.
        let oldObjects = Set(old.obstacles.filter { inRegion(centre($0.polygon), poly, margin: 0) }.map { $0.id })
        out.obstacles.removeAll { oldObjects.contains($0.id) }
        r.objectsRemoved = oldObjects.count
        var takenObjects = Set(out.obstacles.map { $0.id })
        var objectRename: [String: String] = [:]
        for var o in new.obstacles where inRegion(centre(o.polygon), poly, margin: 0) {
            let id = unique(o.id, in: &takenObjects)
            if id != o.id { objectRename[o.id] = id; o.id = id }
            out.obstacles.append(o)
            r.objectsAdded += 1
        }

        // Detected devices: the room's undecided ones are replaced; confirmed or linked ones stay.
        let keepOld: (DetectedDevice) -> Bool = { d in
            !inRegion(d.position, poly, margin: 0) || d.status == .confirmed || d.linkedAPId != nil
        }
        let oldDevices = old.devices ?? []
        out.devices = oldDevices.filter(keepOld)
        r.devicesRemoved = oldDevices.count - (out.devices?.count ?? 0)
        var takenDevices = Set((out.devices ?? []).map { $0.id })
        var deviceRename: [String: String] = [:]
        for var d in new.devices ?? [] where inRegion(d.position, poly, margin: 0) {
            // One already kept at this spot (confirmed earlier) wins.
            if (out.devices ?? []).contains(where: { $0.category == d.category && $0.position.distance(to: d.position) < 0.5 }) { continue }
            let id = unique(d.id, in: &takenDevices)
            if id != d.id { deviceRename[d.id] = id; d.id = id }
            out.devices = (out.devices ?? []) + [d]
            r.devicesAdded += 1
        }

        // The room: the largest new room inside takes the old room's identity.
        let candidates = new.rooms.filter { $0.polygon.count >= 3 && inRegion(centre($0.polygon), poly) }
        if let best = candidates.max(by: { abs(polygonArea($0.polygon)) < abs(polygonArea($1.polygon)) }),
           let i = out.rooms.firstIndex(where: { $0.id == roomId }) {
            var patched = out.rooms[i]
            patched.polygon = best.polygon
            if best.ceilingSource == "lidar_mesh", let c = best.ceilingHeightM {
                patched.ceilingHeightM = c
                patched.ceilingSource = best.ceilingSource
            }
            out.rooms[i] = patched
        }

        // Evidence from the patch scan, renumbered so ids stay unique and pointing at the new ids.
        var takenEvidence = Set((out.evidence ?? []).map { $0.id })
        var added: [EvidenceItem] = []
        for var e in new.evidence ?? [] {
            if let o = e.objectId {
                switch e.objectType {
                case "wall": e.objectId = wallRename[o] ?? o
                case "obstacle": e.objectId = objectRename[o] ?? o
                case "device", "device_crop": e.objectId = deviceRename[o] ?? o
                default: break
                }
            }
            e.id = unique(e.id, in: &takenEvidence)
            added.append(e)
        }
        if !added.isEmpty { out.evidence = (out.evidence ?? []) + added }
        // Device photos point at evidence by file name, which stays the same.
        out.scanFiles = old.scanFiles + new.scanFiles.filter { !old.scanFiles.contains($0) }
        out.scannedAt = new.scannedAt ?? old.scannedAt
        return (out, r)
    }

    /// `id`, or `id` with a suffix when it is taken. Adds the result to `taken`.
    static func unique(_ id: String, in taken: inout Set<String>) -> String {
        var candidate = id
        var n = 2
        while taken.contains(candidate) { candidate = "\(id)_p\(n)"; n += 1 }
        taken.insert(candidate)
        return candidate
    }
}
