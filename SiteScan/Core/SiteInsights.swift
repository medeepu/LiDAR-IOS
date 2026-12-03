import Foundation

// What the Home dashboard and global search need: open issues per site, and a search
// across sites, buildings, floors, rooms, APs and materials.

struct SiteIssue: Hashable, Identifiable {
    enum Kind: String, Hashable, CaseIterable {
        case notScanned, unsavedDraft, outlineGaps, unconfirmedWalls, apMissingID, apMissingMountPhoto, duplicateMAC, duplicateSerial, cableOverLimit

        var symbol: String {
            switch self {
            case .notScanned: return "viewfinder"
            case .unsavedDraft: return "square.and.pencil"
            case .outlineGaps: return "exclamationmark.triangle"
            case .unconfirmedWalls: return "rectangle.split.3x1"
            case .apMissingID: return "barcode.viewfinder"
            case .apMissingMountPhoto: return "camera"
            case .duplicateMAC, .duplicateSerial: return "exclamationmark.2"
            case .cableOverLimit: return "cable.connector"
            }
        }
        /// Higher sorts first.
        var severity: Int {
            switch self {
            case .duplicateMAC, .duplicateSerial: return 3
            case .apMissingID, .outlineGaps, .cableOverLimit: return 2
            case .unconfirmedWalls, .apMissingMountPhoto, .unsavedDraft: return 1
            case .notScanned: return 0
            }
        }
    }

    var kind: Kind
    var projectId: String
    var floorId: String?
    /// An AP id for AP issues.
    var objectId: String?
    var title: String
    var detail: String

    var id: String { [kind.rawValue, projectId, floorId ?? "", objectId ?? ""].joined(separator: "|") }
}

enum SiteInsights {
    /// Open issues for one site, most serious first.
    /// `draftFloors`: ids of floors with unsaved changes, when the caller has them cached (nil = work them out).
    static func issues(_ p: SiteProject, requireMountPhoto: Bool = true, draftFloors: Set<String>? = nil) -> [SiteIssue] {
        var out: [SiteIssue] = []
        for f in p.floors {
            let where_ = "\(p.name) · \(SiteHierarchy.floorLabel(f, in: p))"
            if !f.hasGeometry && f.accessPoints.isEmpty {
                out.append(SiteIssue(kind: .notScanned, projectId: p.id, floorId: f.id, title: "\(f.name) not scanned", detail: p.name))
                continue
            }
            if !(f.versions ?? []).isEmpty && (draftFloors?.contains(f.id) ?? FloorVersioning.hasDraft(f)) {
                out.append(SiteIssue(kind: .unsavedDraft, projectId: p.id, floorId: f.id,
                                     title: "Unsaved changes on \(f.name)", detail: "\(p.name). Save a version to keep them in the history."))
            }
            if f.hasGeometry {
                let o = FloorOutlineBuilder.build(floor: f)
                if !o.isClosed {
                    out.append(SiteIssue(kind: .outlineGaps, projectId: p.id, floorId: f.id,
                                         title: "\(FloorVersioning.plural(o.openEnds.count, "gap")) in the outline", detail: where_))
                }
                let unconfirmed = f.walls.filter { $0.materialSource != .confirmed }.count
                if unconfirmed > 0 {
                    out.append(SiteIssue(kind: .unconfirmedWalls, projectId: p.id, floorId: f.id,
                                         title: "\(FloorVersioning.plural(unconfirmed, "wall")) unconfirmed", detail: where_))
                }
            }
            for r in f.cableRuns ?? [] {
                guard let e = CablePlanner.estimate(r, floor: f, in: p), e.status == .over else { continue }
                let ap = f.accessPoints.first { $0.id == r.apId }?.name ?? "an AP"
                out.append(SiteIssue(kind: .cableOverLimit, projectId: p.id, floorId: f.id, objectId: r.id,
                                     title: String(format: "Cable to %@ is %.0f m", ap, e.channelM),
                                     detail: (e.warning ?? "") + " " + where_))
            }
            for a in f.accessPoints {
                if a.mac.isEmpty && a.serial.isEmpty {
                    out.append(SiteIssue(kind: .apMissingID, projectId: p.id, floorId: f.id, objectId: a.id,
                                         title: "\(a.name) has no MAC or serial", detail: where_))
                }
                if requireMountPhoto && a.mountPhotoFile == nil && (a.status ?? .existing) == .existing {
                    out.append(SiteIssue(kind: .apMissingMountPhoto, projectId: p.id, floorId: f.id, objectId: a.id,
                                         title: "\(a.name) has no mount photo", detail: where_))
                }
            }
        }
        for d in duplicates(p) {
            out.append(SiteIssue(kind: d.isMAC ? .duplicateMAC : .duplicateSerial, projectId: p.id, floorId: d.aps.first?.floorId,
                                 objectId: d.aps.first?.apId,
                                 title: "\(d.isMAC ? "MAC" : "Serial") \(d.value) used by \(d.aps.count) APs",
                                 detail: d.aps.map { $0.name }.joined(separator: ", ")))
        }
        return out.sorted { $0.kind.severity > $1.kind.severity }
    }

    struct Duplicate: Hashable {
        struct APRef: Hashable { var floorId: String; var apId: String; var name: String }
        var isMAC: Bool
        var value: String
        var aps: [APRef]
    }

    /// MACs or serials shared by more than one AP in the site.
    static func duplicates(_ p: SiteProject) -> [Duplicate] {
        var macs: [String: [Duplicate.APRef]] = [:], serials: [String: [Duplicate.APRef]] = [:]
        for f in p.floors {
            for a in f.accessPoints {
                let ref = Duplicate.APRef(floorId: f.id, apId: a.id, name: a.name)
                let m = APLabelParser.normalizeMAC(a.mac).lowercased()
                if !m.isEmpty { macs[m, default: []].append(ref) }
                let s = a.serial.trimmingCharacters(in: .whitespaces).uppercased()
                if !s.isEmpty { serials[s, default: []].append(ref) }
            }
        }
        let d1 = macs.filter { $0.value.count > 1 }.map { Duplicate(isMAC: true, value: $0.key, aps: $0.value) }
        let d2 = serials.filter { $0.value.count > 1 }.map { Duplicate(isMAC: false, value: $0.key, aps: $0.value) }
        return (d1 + d2).sorted { $0.value < $1.value }
    }

    /// Other APs in the site that share this AP's MAC or serial.
    static func conflicts(for ap: AccessPoint, in p: SiteProject) -> [String] {
        let mac = APLabelParser.normalizeMAC(ap.mac).lowercased()
        let serial = ap.serial.trimmingCharacters(in: .whitespaces).uppercased()
        var out: [String] = []
        for f in p.floors {
            for a in f.accessPoints where a.id != ap.id {
                if !mac.isEmpty && APLabelParser.normalizeMAC(a.mac).lowercased() == mac { out.append("MAC also on \(a.name) (\(f.name))") }
                if !serial.isEmpty && a.serial.trimmingCharacters(in: .whitespaces).uppercased() == serial { out.append("Serial also on \(a.name) (\(f.name))") }
            }
        }
        return out
    }

    /// 0…1: share of the site's walls with a confirmed material and measured thickness, and APs
    /// with an ID. A simple completeness figure for site cards.
    static func completeness(_ p: SiteProject) -> Double {
        let walls = p.floors.flatMap { $0.walls }
        let aps = p.floors.flatMap { $0.accessPoints }
        var parts: [Double] = []
        if !walls.isEmpty {
            parts.append(Double(walls.filter { $0.materialSource == .confirmed }.count) / Double(walls.count))
            parts.append(Double(walls.filter { $0.thicknessSource != .materialDefault }.count) / Double(walls.count))
        }
        if !aps.isEmpty { parts.append(Double(aps.filter { !$0.mac.isEmpty || !$0.serial.isEmpty }.count) / Double(aps.count)) }
        let scanned = p.floors.isEmpty ? 0 : Double(p.floors.filter { $0.hasGeometry }.count) / Double(p.floors.count)
        parts.append(scanned)
        return parts.reduce(0, +) / Double(parts.count)
    }
}

// MARK: Search

struct SearchHit: Hashable, Identifiable {
    enum Kind: String, Hashable, CaseIterable {
        case site, building, floor, room, accessPoint, wall, material
        var label: String {
            switch self {
            case .site: return "Sites"
            case .building: return "Buildings"
            case .floor: return "Floors"
            case .room: return "Rooms"
            case .accessPoint: return "Access points"
            case .wall: return "Walls"
            case .material: return "Materials"
            }
        }
        var symbol: String {
            switch self {
            case .site: return "mappin.and.ellipse"
            case .building: return "building.2"
            case .floor: return "square.3.layers.3d"
            case .room: return "square.dashed"
            case .accessPoint: return "wifi.router"
            case .wall: return "rectangle.split.3x1"
            case .material: return "square.stack.3d.up"
            }
        }
    }
    var kind: Kind
    var projectId: String
    var buildingId: String?
    var floorId: String?
    var objectId: String?
    var title: String
    var subtitle: String
    var id: String { [kind.rawValue, projectId, buildingId ?? "", floorId ?? "", objectId ?? ""].joined(separator: "|") }
}

enum SiteSearch {
    /// Case- and accent-insensitive search. MAC matches ignore separators ("aabb" finds "aa:bb:…").
    static func search(_ projects: [SiteProject], query raw: String, limit: Int = 200) -> [SearchHit] {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        let qHex = q.lowercased().filter { $0.isHexDigit }
        func has(_ s: String?) -> Bool { s.map { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil } ?? false }
        func macHas(_ mac: String) -> Bool {
            qHex.count >= 4 && qHex.count == q.filter({ $0 != ":" && $0 != "-" && $0 != "." }).count
                && mac.lowercased().filter { $0.isHexDigit }.contains(qHex)
        }

        var hits: [SearchHit] = []
        var materialsSeen = Set<String>()
        for p in projects {
            if has(p.name) || has(p.client) || has(p.address) {
                hits.append(SearchHit(kind: .site, projectId: p.id, title: p.name, subtitle: [p.client, p.address].compactMap { $0 }.joined(separator: " · ")))
            }
            for b in p.buildings ?? [] where has(b.name) || has(b.address) {
                hits.append(SearchHit(kind: .building, projectId: p.id, buildingId: b.id, title: b.name, subtitle: p.name))
            }
            for f in p.floors {
                let place = "\(p.name) · \(SiteHierarchy.floorLabel(f, in: p))"
                if has(f.name) { hits.append(SearchHit(kind: .floor, projectId: p.id, floorId: f.id, title: f.name, subtitle: p.name)) }
                for r in f.rooms where has(r.name) || has(r.category) {
                    hits.append(SearchHit(kind: .room, projectId: p.id, floorId: f.id, objectId: r.id, title: r.name, subtitle: place))
                }
                for a in f.accessPoints where has(a.name) || has(a.serial) || has(a.model) || has(a.assetTag) || has(a.ipAddress) || macHas(a.mac) || has(a.mac) {
                    hits.append(SearchHit(kind: .accessPoint, projectId: p.id, floorId: f.id, objectId: a.id, title: a.name,
                                          subtitle: [a.mac, a.serial, place].filter { !$0.isEmpty }.joined(separator: " · ")))
                }
                for w in f.walls where w.id.lowercased() == q.lowercased() || (w.tags ?? []).contains(where: { has($0) }) || has(w.notes) {
                    hits.append(SearchHit(kind: .wall, projectId: p.id, floorId: f.id, objectId: w.id,
                                          title: "Wall \(w.id)", subtitle: "\(p.materials.material(w.materialId).name) · \(place)"))
                }
            }
            for m in p.materials.materials where (has(m.name) || has(m.id)) && !materialsSeen.contains(m.id) {
                materialsSeen.insert(m.id)
                hits.append(SearchHit(kind: .material, projectId: p.id, objectId: m.id, title: m.name, subtitle: "Material library"))
            }
        }
        return Array(hits.prefix(limit))
    }
}
