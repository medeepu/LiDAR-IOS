import Foundation

// Wiring side of the survey (Phase 2): IDF and MDF closets on the plan, a cable run from
// each AP back to its closet, and the length check against the 100 m Ethernet limit
// (TIA-568: 90 m permanent link plus up to 10 m of patch cords).

enum ClosetKind: String, Codable, CaseIterable, Identifiable {
    case mdf, idf
    var id: String { rawValue }
    var label: String { self == .mdf ? "MDF (main)" : "IDF (floor)" }
    var short: String { rawValue.uppercased() }
}

/// A switch in a closet, for port and PoE checks.
struct ClosetSwitch: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var model: String = ""
    var ports: Int = 48
    /// PoE budget in watts.
    var poeBudgetW: Double = 740
}

struct Closet: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var kind: ClosetKind
    var position: Vec2
    /// Height of the patch panel above the floor, where runs terminate.
    var rackHeightM: Double = 1.5
    var racks: Int = 1
    var switches: [ClosetSwitch]? = nil
    var notes: String? = nil
    var photoFiles: [String]? = nil
}

enum CableRouting: String, Codable, CaseIterable, Identifiable {
    /// Right-angle route along the plan's axes, as trays usually run.
    case auto
    /// Waypoints drawn by the surveyor.
    case drawn
    /// Along the floor's shared cable trays: closet to the nearest tray, along it, then down to the AP.
    case tray
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automatic (right angles)"
        case .drawn: return "Drawn on the plan"
        case .tray: return "Along the shared trays"
        }
    }
}

/// A shared cable tray or conduit drawn on a floor. Runs set to `.tray` follow it.
struct CableTray: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var points: [Vec2]
    /// Height above the floor; nil uses the run's tray height.
    var heightM: Double?
    var length: Double { CablePlanner.polylineLength(points) }
}

enum TrayRouting {
    /// Closest point on a polyline and its distance along it.
    static func project(_ p: Vec2, on pts: [Vec2]) -> (point: Vec2, along: Double, distance: Double)? {
        guard pts.count >= 2 else { return nil }
        var best: (Vec2, Double, Double)?
        var walked = 0.0
        for (a, b) in zip(pts, pts.dropFirst()) {
            let seg = Segment(a: a, b: b)
            let t = max(0, min(1, seg.closestParameter(to: p)))
            let q = a + (b - a) * t
            let d = q.distance(to: p)
            if best == nil || d < best!.2 { best = (q, walked + seg.length * t, d) }
            walked += seg.length
        }
        return best.map { (point: $0.0, along: $0.1, distance: $0.2) }
    }

    /// The part of a polyline between two distances along it, in travel order.
    static func slice(_ pts: [Vec2], from s0: Double, to s1: Double) -> [Vec2] {
        let lo = min(s0, s1), hi = max(s0, s1)
        var out: [Vec2] = []
        var walked = 0.0
        func at(_ s: Double) -> Vec2 {
            var w = 0.0
            for (a, b) in zip(pts, pts.dropFirst()) {
                let l = a.distance(to: b)
                if s <= w + l || l == 0 { return l == 0 ? a : a + (b - a) * ((s - w) / l) }
                w += l
            }
            return pts.last!
        }
        out.append(at(lo))
        for (i, p) in pts.enumerated() where i > 0 {
            walked += pts[i - 1].distance(to: p)
            if walked > lo && walked < hi { out.append(p) }
        }
        out.append(at(hi))
        return s0 <= s1 ? out : out.reversed()
    }

    /// Best route from `a` to `b` along one of the trays: straight to the tray, along it, straight off.
    /// Nil when there are no trays, or going direct is shorter.
    static func route(from a: Vec2, to b: Vec2, trays: [CableTray]) -> [Vec2]? {
        var best: ([Vec2], Double)?
        for t in trays where t.points.count >= 2 {
            guard let pa = project(a, on: t.points), let pb = project(b, on: t.points) else { continue }
            let mid = slice(t.points, from: pa.along, to: pb.along)
            let path = [a] + mid + [b]
            let len = CablePlanner.polylineLength(path)
            if best == nil || len < best!.1 { best = (path, len) }
        }
        return best?.0
    }
}

/// One cable from a closet to an AP, stored on the AP's floor.
struct CableRun: Codable, Hashable, Identifiable {
    var id: String
    var apId: String
    var closetId: String
    /// Floor of the closet when it's not this floor (the run goes up or down a riser).
    var closetFloorId: String?
    /// Where the riser from a closet on another floor comes through this floor (the closet's plan position).
    var riserPoint: Vec2?
    var routing: CableRouting = .auto
    /// Waypoints between the closet (or riser) and the AP, for drawn routes.
    var waypoints: [Vec2] = []
    /// Height of the cable tray or ceiling void the run follows. Nil uses the floor's ceiling height.
    var trayHeightM: Double?
    /// Spare cable left at each end (service loops), total.
    var slackM: Double = 5
    /// Patch cords at both ends, not part of the permanent link.
    var patchAllowanceM: Double = 10
    var switchId: String?
    var port: String?
    /// PoE draw of the AP, watts (802.3at is 30 W at the switch, 802.3bt type 3 is 60 W).
    var poeW: Double?
    var cableType: String = "Cat6A"
    var notes: String?
}

enum CableStatus: String, Codable, Hashable {
    case ok, near, over
    var label: String {
        switch self {
        case .ok: return "Within limit"
        case .near: return "Near the limit"
        case .over: return "Over the limit"
        }
    }
}

struct CableEstimate: Hashable {
    /// Plan route from the closet (or riser) to the AP.
    var path: [Vec2]
    var horizontalM: Double
    /// Up from the rack to the tray, and down from the tray to the AP.
    var verticalM: Double
    /// Between floors, when the closet is on another floor.
    var riserM: Double
    var slackM: Double
    /// Installed cable: the run that's tested as the permanent link.
    var permanentLinkM: Double
    /// Permanent link plus patch cords.
    var channelM: Double
    var status: CableStatus

    var warning: String? {
        switch status {
        case .ok: return nil
        case .near: return String(format: "%.0f m permanent link, close to the %.0f m limit.", permanentLinkM, CablePlanner.permanentLinkLimitM)
        case .over:
            return channelM > CablePlanner.channelLimitM
                ? String(format: "%.0f m channel, over the %.0f m limit. Add a closet nearer this AP, or a PoE extender.", channelM, CablePlanner.channelLimitM)
                : String(format: "%.0f m permanent link, over the %.0f m limit.", permanentLinkM, CablePlanner.permanentLinkLimitM)
        }
    }
}

enum CablePlanner {
    // Settings › Cabling (defaults: TIA-568 / ISO 11801). Set by the app from settings.
    private(set) static var channelLimitM = 100.0
    private(set) static var permanentLinkLimitM = 90.0
    /// Warn from this permanent link length.
    private(set) static var nearLimitM = 80.0

    /// Sets the length rules, keeping warn ≤ link ≤ channel.
    static func setLimits(warnM: Double, linkM: Double, channelM: Double) {
        channelLimitM = max(10, channelM)
        permanentLinkLimitM = min(max(10, linkM), channelLimitM)
        nearLimitM = min(max(0, warnM), permanentLinkLimitM)
    }
    static let defaultTrayHeightM = 3.0

    /// Right-angle route from `a` to `b`, along the longer axis first.
    static func autoRoute(from a: Vec2, to b: Vec2) -> [Vec2] {
        let d = b - a
        if abs(d.x) < 0.01 || abs(d.y) < 0.01 { return [a, b] }
        let corner = abs(d.x) >= abs(d.y) ? Vec2(b.x, a.y) : Vec2(a.x, b.y)
        return [a, corner, b]
    }

    static func polylineLength(_ pts: [Vec2]) -> Double {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// Length of a run. `closet` is the run's closet; `closetFloor` its floor (nil when it is `floor`).
    static func estimate(_ run: CableRun, floor: Floor, closet: Closet, closetFloor: Floor?) -> CableEstimate? {
        guard let ap = floor.accessPoints.first(where: { $0.id == run.apId }) else { return nil }
        // A closet on another floor feeds this floor through a riser straight above or below it.
        let start = closet.position
        let path: [Vec2]
        switch run.routing {
        case .drawn where !run.waypoints.isEmpty: path = [start] + run.waypoints + [ap.position]
        case .tray:
            // On another floor the cable arrives by the riser above the closet, then takes this floor's trays.
            path = TrayRouting.route(from: start, to: ap.position, trays: floor.trays ?? []) ?? autoRoute(from: start, to: ap.position)
        default: path = autoRoute(from: start, to: ap.position)
        }
        let horizontal = polylineLength(path)
        let tray = run.trayHeightM ?? floor.ceilingHeightM ?? defaultTrayHeightM
        var riser = 0.0
        var vertical: Double
        if let cf = closetFloor, cf.id != floor.id {
            // Rack up to the closet floor's tray, along the riser, then down to the AP.
            let closetTray = cf.ceilingHeightM ?? defaultTrayHeightM
            // Tray to tray through the riser is the floor-to-floor distance plus the difference in tray heights.
            riser = abs((floor.elevationM + tray) - (cf.elevationM + closetTray))
            vertical = max(0, closetTray - closet.rackHeightM) + abs(tray - ap.mountHeightM)
        } else {
            vertical = max(0, tray - closet.rackHeightM) + abs(tray - ap.mountHeightM)
        }
        let link = horizontal + vertical + riser + run.slackM
        let channel = link + run.patchAllowanceM
        let status: CableStatus = (link > permanentLinkLimitM || channel > channelLimitM) ? .over : (link > nearLimitM ? .near : .ok)
        return CableEstimate(path: path, horizontalM: horizontal, verticalM: vertical, riserM: riser, slackM: run.slackM,
                             permanentLinkM: link, channelM: channel, status: status)
    }

    /// The closet and its floor for a run, looked up in the project.
    static func closet(for run: CableRun, floor: Floor, in project: SiteProject) -> (Closet, Floor)? {
        let cf = run.closetFloorId.flatMap { id in project.floors.first { $0.id == id } } ?? floor
        guard let c = (cf.closets ?? []).first(where: { $0.id == run.closetId }) else { return nil }
        return (c, cf)
    }

    static func estimate(_ run: CableRun, floor: Floor, in project: SiteProject) -> CableEstimate? {
        guard let pair = closet(for: run, floor: floor, in: project) else { return nil }
        return estimate(run, floor: floor, closet: pair.0, closetFloor: pair.1.id == floor.id ? nil : pair.1)
    }

    /// Status of every run on a floor, by run id.
    static func statuses(project: SiteProject, floorId: String) -> [String: CableStatus] {
        guard let f = project.floors.first(where: { $0.id == floorId }) else { return [:] }
        var out: [String: CableStatus] = [:]
        for r in f.cableRuns ?? [] { out[r.id] = estimate(r, floor: f, in: project)?.status }
        return out
    }

    /// Closets the AP's floor can use: its own, then those on other floors of the same building.
    static func candidateClosets(for floor: Floor, in project: SiteProject) -> [(Closet, Floor)] {
        let own = (floor.closets ?? []).map { ($0, floor) }
        let others = project.floors
            .filter { $0.id != floor.id && ($0.buildingId == floor.buildingId || floor.buildingId == nil) }
            .sorted { abs($0.elevationM - floor.elevationM) < abs($1.elevationM - floor.elevationM) }
            .flatMap { f in (f.closets ?? []).map { ($0, f) } }
        return own + others
    }

    /// Runs for every AP on the floor that has none yet, each to the closet giving the shortest cable.
    static func autoAssign(floor: Floor, in project: SiteProject, defaults: CableRun? = nil) -> [CableRun] {
        let candidates = candidateClosets(for: floor, in: project)
        guard !candidates.isEmpty else { return [] }
        let wired = Set((floor.cableRuns ?? []).map { $0.apId })
        var out: [CableRun] = []
        var used = (floor.cableRuns ?? []).map { $0.id }
        for ap in floor.accessPoints where !wired.contains(ap.id) && (ap.status ?? .existing) != .toRemove {
            var best: (CableRun, Double)?
            for (c, cf) in candidates {
                var run = defaults ?? CableRun(id: "", apId: "", closetId: "")
                run.id = IDMaker.next(prefix: "cab", existing: used)
                run.apId = ap.id
                run.closetId = c.id
                run.closetFloorId = cf.id == floor.id ? nil : cf.id
                run.riserPoint = cf.id == floor.id ? nil : c.position
                run.routing = (floor.trays ?? []).contains { $0.points.count >= 2 } ? .tray : .auto
                run.waypoints = []
                guard let e = estimate(run, floor: floor, closet: c, closetFloor: cf.id == floor.id ? nil : cf) else { continue }
                if best == nil || e.channelM < best!.1 { best = (run, e.channelM) }
            }
            if let b = best { out.append(b.0); used.append(b.0.id) }
        }
        return out
    }

    struct PoECheck: Hashable {
        var switchName: String
        var closetName: String
        var drawW: Double
        var budgetW: Double
        var portsUsed: Int
        var ports: Int
        var overBudget: Bool { drawW > budgetW }
        var overPorts: Bool { portsUsed > ports }
    }

    /// Port and PoE use of every switch in the site.
    static func poeChecks(_ project: SiteProject, catalog: [APModelSpec] = APCatalog.starter) -> [PoECheck] {
        // A run without its own PoE takes the AP model's class from the catalogue, else 802.3at.
        var apPoE: [String: Double] = [:]
        for f in project.floors {
            for a in f.accessPoints {
                if let id = a.catalogId, let w = catalog.first(where: { $0.id == id })?.poeClass?.watts { apPoE[a.id] = w }
            }
        }
        var runsBySwitch: [String: [CableRun]] = [:]
        for f in project.floors { for r in f.cableRuns ?? [] { if let s = r.switchId { runsBySwitch[s, default: []].append(r) } } }
        var out: [PoECheck] = []
        for f in project.floors {
            for c in f.closets ?? [] {
                for s in c.switches ?? [] {
                    let runs = runsBySwitch[s.id] ?? []
                    out.append(PoECheck(switchName: s.name, closetName: c.name, drawW: runs.reduce(0) { $0 + ($1.poeW ?? apPoE[$1.apId] ?? 30) },
                                        budgetW: s.poeBudgetW, portsUsed: runs.count, ports: s.ports))
                }
            }
        }
        return out
    }

    /// One line per cable run in the site, for the schedules and the infrastructure screen.
    struct ScheduleRow: Hashable {
        var floor: String
        var ap: String
        var closet: String
        var switchName: String
        var port: String
        var routing: String
        var horizontalM: Double
        var verticalM: Double
        var riserM: Double
        var slackM: Double
        var permanentLinkM: Double
        var channelM: Double
        var status: CableStatus
    }

    static func schedule(_ project: SiteProject) -> [ScheduleRow] {
        var out: [ScheduleRow] = []
        for f in project.floors.sorted(by: { $0.level < $1.level }) {
            for r in f.cableRuns ?? [] {
                guard let pair = closet(for: r, floor: f, in: project) else { continue }
                let c = pair.0, cf = pair.1
                guard let e = estimate(r, floor: f, closet: c, closetFloor: cf.id == f.id ? nil : cf),
                      let ap = f.accessPoints.first(where: { $0.id == r.apId }) else { continue }
                let sw = (c.switches ?? []).first { $0.id == r.switchId }?.name ?? ""
                out.append(ScheduleRow(floor: f.name, ap: ap.name, closet: c.name + (cf.id == f.id ? "" : " (\(cf.name))"),
                                       switchName: sw, port: r.port ?? "", routing: r.routing.rawValue,
                                       horizontalM: e.horizontalM, verticalM: e.verticalM, riserM: e.riserM, slackM: e.slackM,
                                       permanentLinkM: e.permanentLinkM, channelM: e.channelM, status: e.status))
            }
        }
        return out
    }

    /// Runs whose AP or closet no longer exists (after an AP was deleted or a closet moved floors).
    static func orphanedRuns(floor: Floor, in project: SiteProject) -> [CableRun] {
        (floor.cableRuns ?? []).filter { r in
            !floor.accessPoints.contains { $0.id == r.apId } || closet(for: r, floor: floor, in: project) == nil
        }
    }
}
