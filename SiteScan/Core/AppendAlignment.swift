import Foundation

// How an "Add rooms" session is put onto the floor's plan, tried in order:
//   1. The session lined up with a saved ARKit map of the floor (the whole floor's map, or the
//      map a later session saved for its own area, which carries that session's move).
//   2. Doorframe QR labels seen in this session and an earlier one. Two labels fix the move on
//      their own; one label is tried together with the walls around it.
//   3. The walls scanned near the doorway the session started from, matched with the walls
//      already on the plan (WallFit.fitPartial).
//   4. Otherwise the surveyor places the new rooms by hand, starting from the best guess.
//
// Cost: step 3 is the only real work, a few thousand candidate moves scored on ~150 points,
// once, on the background finish thread (well under a second on a phone).

enum AppendAlignment: Hashable {
    /// Lined up with a saved map; the transform is the area map's move (nil: the floor's own map).
    case savedMap(PlanTransform?)
    case marker(PlanTransform, labels: Int)
    case sharedWalls(PlanTransform, matchedM: Double)
    case byHand(PlanTransform)
    /// Couldn't be lined up safely: the surveyor places the rooms, starting from `guess`.
    case needsPlacement(reason: String, guess: PlanTransform)

    var transform: PlanTransform? {
        switch self {
        case .savedMap(let t): return t
        case .marker(let t, _), .sharedWalls(let t, _), .byHand(let t): return t
        case .needsPlacement: return nil
        }
    }

    var lineUp: SessionLineUp? {
        switch self {
        case .savedMap: return .savedMap
        case .marker: return .marker
        case .sharedWalls: return .sharedWalls
        case .byHand: return .byHand
        case .needsPlacement: return nil
        }
    }

    var summary: String {
        switch self {
        case .savedMap: return " Lined up with the floor's saved map of the space."
        case .marker(_, let n): return " Lined up by \(n) doorframe label(s) seen in an earlier session."
        case .sharedWalls(_, let m): return String(format: " Lined up by matching %.1f m of walls around the doorway with the walls already on the plan.", m)
        case .byHand: return " Placed on the plan by hand."
        case .needsPlacement(let reason, _): return " Couldn't line the new rooms up on their own (\(reason)). Place them on the plan."
        }
    }

    /// Old walls this far from the start point are used for matching, when one was chosen.
    static let nearM = 12.0

    /// The session's start (camera position when the first room began) must land this close to
    /// the doorway picked as the start.
    static let pinRadiusM = 4.0

    static func decide(newWalls: [Wall], newFloorY: Double, old: Floor, near: Vec2?, inFloorFrame: Bool,
                       areaTransform: PlanTransform?, seen: AnchorSightings, startInSession: Vec2? = nil,
                       newRooms: [[Vec2]] = [], newOpenings: [Opening] = [],
                       options: WallFit.PartialOptions = .init()) -> AppendAlignment {
        let dy = (old.floorWorldY ?? newFloorY) - newFloorY
        if inFloorFrame { return .savedMap(areaTransform) }

        // Doorframe labels.
        let known = Dictionary(uniqueKeysWithValues: (old.anchors ?? []).map { ($0.id, $0.position) })
        let pairs = seen.points.compactMap { s in known[s.id].map { (from: s.plan, to: $0) } }
        var seeds: [PlanTransform] = []
        var exact: PlanTransform?
        if pairs.count >= 2, let t = WallFit.rigidFit(pairs.map { $0.from }, pairs.map { $0.to }) {
            let worst = pairs.map { t.apply($0.from).distance(to: $0.to) }.max() ?? 0
            let spread = pairs.map { $0.to.distance(to: pairs[0].to) }.max() ?? 0
            if worst <= 0.3 && spread >= 1 { exact = t; seeds.append(t) }
        }
        if let p = pairs.first {
            // One label: its position plus the direction of the wall it is on, both ways round.
            let nw = newWalls.min { $0.segment.distance(to: p.from) < $1.segment.distance(to: p.from) }
            let ow = old.walls.min { $0.segment.distance(to: p.to) < $1.segment.distance(to: p.to) }
            if let nw, let ow, nw.segment.distance(to: p.from) < 0.6, ow.segment.distance(to: p.to) < 0.6 {
                let nd = nw.segment.direction, od = ow.segment.direction
                let base = atan2(od.y, od.x) - atan2(nd.y, nd.x)
                for flip in [0.0, Double.pi] {
                    var t = PlanTransform(rotationRad: WallFit.normalise(base + flip))
                    t.offset = p.to - t.apply(p.from)
                    seeds.append(t)
                }
            }
        }

        // Walls around the start point (or the whole plan).
        let region: (Vec2) -> Bool = { p in near.map { p.distance(to: $0) <= nearM } ?? true }
        let oldWalls = old.walls.filter { region($0.segment.midpoint) || region($0.start) || region($0.end) }
        let oldRooms = old.rooms.filter { $0.polygon.contains(where: region) }.map { $0.polygon }
        let pin = near.flatMap { p in startInSession.map { (session: $0, plan: p, radius: pinRadiusM) } }
        func doors(_ openings: [Opening], _ walls: [Wall]) -> [(center: Vec2, dir: Vec2)] {
            openings.filter { $0.kind != .window }.compactMap { o in
                walls.first { $0.id == o.wallId }.map { (center: o.center, dir: $0.segment.direction) }
            }
        }
        let outcome = WallFit.fitPartial(new: newWalls, old: oldWalls, oldRooms: oldRooms, seeds: seeds, pin: pin,
                                         newRooms: newRooms, newDoors: doors(newOpenings, newWalls), oldDoors: doors(old.openings, old.walls),
                                         options: options)

        func withDy(_ t: PlanTransform) -> PlanTransform { var x = t; x.dy = dy; return x }
        switch outcome {
        case .fitted(let r):
            if let exact, !r.fromSeed, !close(r.transform, exact) {
                // The labels and the walls disagree: trust neither.
                return .needsPlacement(reason: "the doorframe labels and the walls point to different places", guess: withDy(exact))
            }
            return r.fromSeed || exact != nil ? .marker(withDy(r.transform), labels: pairs.count)
                                              : .sharedWalls(withDy(r.transform), matchedM: r.matchedM)
        case .ambiguous(let best, _):
            if let exact { return .marker(withDy(exact), labels: pairs.count) }
            return .needsPlacement(reason: "the walls near the doorway fit in more than one place", guess: withDy(best.transform))
        case .poor(let best):
            if let exact { return .marker(withDy(exact), labels: pairs.count) }
            let reason: String
            if let b = best {
                reason = b.matchedM < options.minMatchedM
                    ? String(format: "only %.1f m of wall matched the plan; scan a little of the room you came from", b.matchedM)
                    : "the walls that matched all run one way, so the rooms could slide"
            } else {
                reason = "no walls to compare"
            }
            return .needsPlacement(reason: reason, guess: withDy(best?.transform ?? seeds.first ?? rough(newWalls, near: near, old: old)))
        }
    }

    /// A starting place for hand placement: the new rooms' middle on the start point (or next to the plan).
    static func rough(_ newWalls: [Wall], near: Vec2?, old: Floor) -> PlanTransform {
        guard let nb = Bounds2D(points: newWalls.flatMap { [$0.start, $0.end] }) else { return .identity }
        let mid = (nb.min + nb.max) * 0.5
        let target: Vec2
        if let near { target = near } else if let ob = Bounds2D(points: old.walls.flatMap { [$0.start, $0.end] }) {
            target = Vec2(ob.max.x + nb.width / 2 + 1, (ob.min.y + ob.max.y) / 2)
        } else { target = mid }
        return PlanTransform(rotationRad: 0, offset: target - mid)
    }

    static func close(_ a: PlanTransform, _ b: PlanTransform) -> Bool {
        abs(WallFit.normalise(a.rotationRad - b.rotationRad)) <= 4 * .pi / 180 && a.offset.distance(to: b.offset) <= 0.4
    }
}
