import Foundation

// Object-by-object comparison of two plans of the same floor (Phase 2 version diff).
// Objects are matched by id first. A re-scan gives walls and rooms new ids, so what's
// left is matched by position: a wall with both ends within 30 cm of an old wall is the
// same wall, moved or unchanged. APs left over are matched by MAC, serial or name.

enum DiffObjectKind: String, CaseIterable, Identifiable, Hashable {
    case wall, opening, object, room, ap, closet, cable
    var id: String { rawValue }
    var label: String {
        switch self {
        case .wall: return "Walls"
        case .opening: return "Doors and windows"
        case .object: return "Objects"
        case .room: return "Rooms"
        case .ap: return "Access points"
        case .closet: return "Closets"
        case .cable: return "Cable runs"
        }
    }
    var singular: String {
        switch self {
        case .wall: return "Wall"
        case .opening: return "Opening"
        case .object: return "Object"
        case .room: return "Room"
        case .ap: return "AP"
        case .closet: return "Closet"
        case .cable: return "Cable run"
        }
    }
}

enum DiffStatus: String, CaseIterable, Hashable {
    case added, removed, moved, changed, unchanged
    var label: String { rawValue.capitalized }
}

struct DiffItem: Identifiable, Hashable {
    var kind: DiffObjectKind
    var status: DiffStatus
    /// Id in the newer plan (nil when removed).
    var newId: String?
    /// Id in the older plan (nil when added).
    var oldId: String?
    var name: String
    /// What changed, in words ("moved 0.40 m", "material Brick → Glass").
    var detail: String

    var id: String { "\(kind.rawValue)|\(oldId ?? "-")|\(newId ?? "-")" }
}

struct PlanDiff: Hashable {
    var items: [DiffItem]

    var changed: [DiffItem] { items.filter { $0.status != .unchanged } }

    func count(_ status: DiffStatus, _ kind: DiffObjectKind? = nil) -> Int {
        items.filter { $0.status == status && (kind == nil || $0.kind == kind) }.count
    }

    /// Status of an object of the newer plan.
    func statusOfNew(_ kind: DiffObjectKind, _ id: String) -> DiffStatus? {
        items.first { $0.kind == kind && $0.newId == id }?.status
    }

    /// Ids in the older plan that were removed.
    func removedOld(_ kind: DiffObjectKind) -> Set<String> {
        Set(items.filter { $0.kind == kind && $0.status == .removed }.compactMap { $0.oldId })
    }

    /// Ids in the older plan that moved or changed (drawn faintly in the overlay).
    func changedOld(_ kind: DiffObjectKind) -> Set<String> {
        Set(items.filter { $0.kind == kind && ($0.status == .moved || $0.status == .changed) }.compactMap { $0.oldId })
    }

    var isEmpty: Bool { changed.isEmpty }

    /// "3 added · 1 removed · 2 moved · 4 changed".
    var summary: String {
        let parts = [DiffStatus.added, .removed, .moved, .changed].compactMap { s -> String? in
            let n = count(s)
            return n > 0 ? "\(n) \(s.rawValue)" : nil
        }
        return parts.isEmpty ? "No differences" : parts.joined(separator: " · ")
    }
}

enum PlanDiffer {
    /// Distance under which a matched object counts as not moved.
    static let moveTolerance = 0.05
    /// Distance under which unmatched objects are taken to be the same object.
    static let matchTolerance = 0.30

    static func diff(old: Floor, new: Floor, library: MaterialLibrary = .defaults) -> PlanDiff {
        var items: [DiffItem] = []
        items += walls(old.walls, new.walls, library: library)
        items += generic(.opening, old.openings, new.openings,
                         name: { $0.kind.rawValue.capitalized + " " + $0.id },
                         position: { $0.center },
                         compare: { a, b in
                             var d: [String] = []
                             if abs(a.widthM - b.widthM) > 0.02 { d.append(String(format: "width %.2f → %.2f m", a.widthM, b.widthM)) }
                             if a.materialId != b.materialId { d.append("material \(library.material(a.materialId).name) → \(library.material(b.materialId).name)") }
                             if a.kind != b.kind { d.append("\(a.kind.rawValue) → \(b.kind.rawValue)") }
                             return d
                         })
        items += generic(.object, old.obstacles, new.obstacles,
                         name: { $0.category.replacingOccurrences(of: "_", with: " ").capitalized },
                         position: { polygonCentroid($0.outline) },
                         sameKind: { $0.category == $1.category },
                         compare: { a, b in
                             var d: [String] = []
                             if a.materialId != b.materialId { d.append("material \(library.material(a.materialId).name) → \(library.material(b.materialId).name)") }
                             if abs(a.heightM - b.heightM) > 0.05 { d.append(String(format: "height %.2f → %.2f m", a.heightM, b.heightM)) }
                             return d
                         })
        items += generic(.room, old.rooms, new.rooms,
                         name: { $0.name.isEmpty ? "Room" : $0.name },
                         position: { polygonCentroid($0.polygon) },
                         sameKind: { $0.name.lowercased() == $1.name.lowercased() || $0.name.isEmpty || $1.name.isEmpty },
                         tolerance: 1.0,
                         compare: { a, b in
                             var d: [String] = []
                             if a.name != b.name { d.append("renamed \(a.name) → \(b.name)") }
                             let aa = abs(polygonArea(a.polygon)), ba = abs(polygonArea(b.polygon))
                             if abs(aa - ba) > 0.5 { d.append(String(format: "area %.1f → %.1f m²", aa, ba)) }
                             if a.areaTypeId != b.areaTypeId { d.append("area type changed") }
                             if a.requirementId != b.requirementId { d.append("target changed") }
                             return d
                         })
        items += accessPoints(old.accessPoints, new.accessPoints)
        items += generic(.closet, old.closets ?? [], new.closets ?? [],
                         name: { $0.name }, position: { $0.position },
                         compare: { a, b in a.name != b.name ? ["renamed \(a.name) → \(b.name)"] : (a == b ? [] : ["details edited"]) })
        let apName: (String) -> String = { id in new.accessPoints.first { $0.id == id }?.name ?? old.accessPoints.first { $0.id == id }?.name ?? id }
        items += generic(.cable, old.cableRuns ?? [], new.cableRuns ?? [],
                         name: { "Cable to \(apName($0.apId))" }, position: { _ in Vec2.zero }, tolerance: -1,
                         compare: { a, b in
                             var d: [String] = []
                             if a.closetId != b.closetId { d.append("closet changed") }
                             if a.waypoints != b.waypoints || a.routing != b.routing { d.append("route changed") }
                             if d.isEmpty && a != b { d.append("details edited") }
                             return d
                         })
        return PlanDiff(items: items)
    }

    // MARK: Walls

    private static func wallShift(_ a: Wall, _ b: Wall) -> Double {
        let same = max(a.start.distance(to: b.start), a.end.distance(to: b.end))
        let flipped = max(a.start.distance(to: b.end), a.end.distance(to: b.start))
        return min(same, flipped)
    }

    private static func wallDetail(_ a: Wall, _ b: Wall, library: MaterialLibrary) -> [String] {
        var d: [String] = []
        let shift = wallShift(a, b)
        if shift > moveTolerance { d.append(String(format: "moved %.2f m", shift)) }
        if abs(a.length - b.length) > moveTolerance { d.append(String(format: "length %.2f → %.2f m", a.length, b.length)) }
        if a.materialId != b.materialId {
            d.append("material \(library.material(a.materialId).name) → \(library.material(b.materialId).name)")
        } else if a.materialSource != .confirmed && b.materialSource == .confirmed {
            d.append("material confirmed")
        }
        if abs(a.thicknessM - b.thicknessM) > 0.01 { d.append(String(format: "thickness %.0f → %.0f mm", a.thicknessM * 1000, b.thicknessM * 1000)) }
        if abs(a.heightM - b.heightM) > 0.05 { d.append(String(format: "height %.2f → %.2f m", a.heightM, b.heightM)) }
        return d
    }

    private static func walls(_ old: [Wall], _ new: [Wall], library: MaterialLibrary) -> [DiffItem] {
        var out: [DiffItem] = []
        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var unmatchedOld = Set(old.map { $0.id })
        var unmatchedNew: [Wall] = []
        for w in new {
            if let o = oldById[w.id] {
                unmatchedOld.remove(w.id)
                out.append(item(.wall, o, w, name: "Wall \(w.id)", detail: wallDetail(o, w, library: library), shift: wallShift(o, w)))
            } else {
                unmatchedNew.append(w)
            }
        }
        // Re-scanned walls: nearest unmatched old wall with both ends close.
        for w in unmatchedNew {
            let best = old.filter { unmatchedOld.contains($0.id) }
                .map { ($0, wallShift($0, w)) }
                .filter { $0.1 <= matchTolerance }
                .min { $0.1 < $1.1 }
            if let (o, shift) = best {
                unmatchedOld.remove(o.id)
                out.append(item(.wall, o, w, name: "Wall \(w.id)", detail: wallDetail(o, w, library: library), shift: shift))
            } else {
                out.append(DiffItem(kind: .wall, status: .added, newId: w.id, oldId: nil, name: "Wall \(w.id)",
                                    detail: String(format: "%.2f m, %@", w.length, library.material(w.materialId).name)))
            }
        }
        for o in old where unmatchedOld.contains(o.id) {
            out.append(DiffItem(kind: .wall, status: .removed, newId: nil, oldId: o.id, name: "Wall \(o.id)",
                                detail: String(format: "%.2f m, %@", o.length, library.material(o.materialId).name)))
        }
        return out
    }

    private static func item<T: Identifiable & Equatable>(_ kind: DiffObjectKind, _ o: T, _ n: T, name: String, detail: [String],
                                                          shift: Double) -> DiffItem where T.ID == String {
        let status: DiffStatus
        if shift > moveTolerance { status = .moved }
        else if !detail.isEmpty { status = .changed }
        // Same id but some field we don't describe changed (notes, photos): an edit.
        // Different ids with nothing we compare changed: the same wall from a re-scan.
        else { status = (o.id == n.id && o != n) ? .changed : .unchanged }
        return DiffItem(kind: kind, status: status, newId: n.id, oldId: o.id, name: name,
                        detail: detail.isEmpty ? (status == .changed ? "details edited" : "") : detail.joined(separator: ", "))
    }

    // MARK: APs

    private static func apKey(_ a: AccessPoint) -> [String] {
        var k: [String] = []
        let mac = APLabelParser.normalizeMAC(a.mac).lowercased()
        if !mac.isEmpty { k.append("mac:" + mac) }
        let sn = a.serial.trimmingCharacters(in: .whitespaces).uppercased()
        if !sn.isEmpty { k.append("sn:" + sn) }
        if !a.name.isEmpty { k.append("name:" + a.name.lowercased()) }
        return k
    }

    private static func apDetail(_ a: AccessPoint, _ b: AccessPoint) -> [String] {
        var d: [String] = []
        let shift = a.position.distance(to: b.position)
        if shift > moveTolerance { d.append(String(format: "moved %.2f m", shift)) }
        if abs(a.mountHeightM - b.mountHeightM) > moveTolerance { d.append(String(format: "height %.2f → %.2f m", a.mountHeightM, b.mountHeightM)) }
        if a.name != b.name { d.append("renamed \(a.name) → \(b.name)") }
        if a.mac != b.mac { d.append("MAC changed") }
        if a.serial != b.serial { d.append("serial changed") }
        if a.catalogId != b.catalogId || a.model != b.model { d.append("model \(a.model.isEmpty ? "none" : a.model) → \(b.model.isEmpty ? "none" : b.model)") }
        if a.azimuthDeg != b.azimuthDeg || a.tiltDeg != b.tiltDeg { d.append("re-aimed") }
        if a.mounting != b.mounting { d.append("mount \(a.mounting.label) → \(b.mounting.label)") }
        if a.radios != b.radios { d.append("radio settings changed") }
        if (a.status ?? .existing) != (b.status ?? .existing) { d.append("status \((a.status ?? .existing).label) → \((b.status ?? .existing).label)") }
        return d
    }

    private static func accessPoints(_ old: [AccessPoint], _ new: [AccessPoint]) -> [DiffItem] {
        var out: [DiffItem] = []
        var unmatchedOld = old
        for a in new {
            let idx = unmatchedOld.firstIndex { $0.id == a.id }
                ?? unmatchedOld.firstIndex { !Set(apKey($0)).isDisjoint(with: apKey(a)) }
                ?? unmatchedOld.firstIndex { $0.position.distance(to: a.position) <= matchTolerance }
            guard let i = idx else {
                out.append(DiffItem(kind: .ap, status: .added, newId: a.id, oldId: nil, name: a.name, detail: a.model))
                continue
            }
            let o = unmatchedOld.remove(at: i)
            let detail = apDetail(o, a)
            let moved = o.position.distance(to: a.position) > moveTolerance || abs(o.mountHeightM - a.mountHeightM) > moveTolerance
            let status: DiffStatus = moved ? .moved : (!detail.isEmpty ? .changed : (o.id == a.id && o != a ? .changed : .unchanged))
            out.append(DiffItem(kind: .ap, status: status, newId: a.id, oldId: o.id, name: a.name,
                                detail: detail.isEmpty && status == .changed ? "details edited" : detail.joined(separator: ", ")))
        }
        for o in unmatchedOld {
            out.append(DiffItem(kind: .ap, status: .removed, newId: nil, oldId: o.id, name: o.name, detail: o.model))
        }
        return out
    }

    // MARK: Everything else

    /// Matches by id, then by position within `tolerance` (negative: id only), using `sameKind` as a filter.
    private static func generic<T: Identifiable & Equatable>(_ kind: DiffObjectKind, _ old: [T], _ new: [T],
                                                             name: (T) -> String, position: (T) -> Vec2,
                                                             sameKind: (T, T) -> Bool = { _, _ in true },
                                                             tolerance: Double = matchTolerance,
                                                             compare: (T, T) -> [String]) -> [DiffItem] where T.ID == String {
        var out: [DiffItem] = []
        var unmatchedOld = old
        for n in new {
            var idx = unmatchedOld.firstIndex { $0.id == n.id }
            if idx == nil, tolerance >= 0 {
                let p = position(n)
                idx = unmatchedOld.indices
                    .filter { sameKind(unmatchedOld[$0], n) && position(unmatchedOld[$0]).distance(to: p) <= tolerance }
                    .min { position(unmatchedOld[$0]).distance(to: p) < position(unmatchedOld[$1]).distance(to: p) }
            }
            guard let i = idx else {
                out.append(DiffItem(kind: kind, status: .added, newId: n.id, oldId: nil, name: name(n), detail: ""))
                continue
            }
            let o = unmatchedOld.remove(at: i)
            var detail = compare(o, n)
            let shift = tolerance >= 0 ? position(o).distance(to: position(n)) : 0
            if shift > moveTolerance && kind != .room { detail.insert(String(format: "moved %.2f m", shift), at: 0) }
            let status: DiffStatus
            if shift > moveTolerance && kind != .room { status = .moved }
            else if !detail.isEmpty { status = .changed }
            else { status = (o.id == n.id && o != n) ? .changed : .unchanged }
            out.append(DiffItem(kind: kind, status: status, newId: n.id, oldId: o.id, name: name(n),
                                detail: detail.isEmpty && status == .changed ? "details edited" : detail.joined(separator: ", ")))
        }
        for o in unmatchedOld {
            out.append(DiffItem(kind: kind, status: .removed, newId: nil, oldId: o.id, name: name(o), detail: ""))
        }
        return out
    }
}
