import Foundation

// A simple triangle model of the whole site, built from the floor models:
// walls as boxes with door and window holes cut out, floor slabs from the
// stitched outline, objects as prisms, and APs as small markers. OBJ export
// (Core) and USDZ export (app side, SceneKit) both use it.
//
// 3D frame: Y up, metres. x = plan x, y = floor elevation + height, z = -plan y
// (this is ARKit's world frame for a floor's scan, shifted up by the elevation).

struct Mesh3D {
    struct Group {
        var name: String          // "L0_wall_w1"
        var material: String      // material id
        var colorHex: String
        var opacity: Double
        var vertices: [Vec3] = []
        var triangles: [(Int, Int, Int)] = []
    }

    var groups: [Group] = []

    var vertexCount: Int { groups.reduce(0) { $0 + $1.vertices.count } }
    var triangleCount: Int { groups.reduce(0) { $0 + $1.triangles.count } }

    static func plan(_ p: Vec2, _ y: Double) -> Vec3 { Vec3(p.x, y, -p.y) }

    // MARK: Primitives

    /// A wall-aligned box from `a` to `b` on the plan, `thickness` wide, between heights y0 and y1.
    static func box(_ g: inout Group, a: Vec2, b: Vec2, thickness: Double, y0: Double, y1: Double) {
        guard a.distance(to: b) > 1e-4, y1 > y0 else { return }
        let n = (b - a).normalized.perpendicular * (thickness / 2)
        let corners = [a - n, b - n, b + n, a + n]
        prism(&g, polygon: corners, y0: y0, y1: y1)
    }

    /// Extrudes a plan polygon between heights y0 and y1 (caps triangulated by ear clipping).
    static func prism(_ g: inout Group, polygon: [Vec2], y0: Double, y1: Double) {
        guard polygon.count >= 3, y1 > y0 else { return }
        var poly = polygon
        if polygonArea(poly) < 0 { poly.reverse() }             // counter-clockwise on the plan
        let base = g.vertices.count
        let k = poly.count
        for p in poly { g.vertices.append(plan(p, y0)) }
        for p in poly { g.vertices.append(plan(p, y1)) }
        // Sides, counter-clockwise seen from outside (outward normals). A CCW plan polygon is
        // also CCW seen from +y in this frame, because (x, -z, y) is right-handed.
        for i in 0..<k {
            let j = (i + 1) % k
            g.triangles.append((base + i, base + j, base + k + i))
            g.triangles.append((base + j, base + k + j, base + k + i))
        }
        let tris = earClip(poly)
        for t in tris {
            g.triangles.append((base + k + t.0, base + k + t.1, base + k + t.2))   // top, facing +y
            g.triangles.append((base + t.0, base + t.2, base + t.1))               // bottom, facing -y
        }
    }

    /// Ear-clipping triangulation of a simple counter-clockwise polygon. Returns index triples.
    static func earClip(_ poly: [Vec2]) -> [(Int, Int, Int)] {
        var idx = Array(poly.indices)
        var out: [(Int, Int, Int)] = []
        func isConvex(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Bool { (b - a).cross(c - b) > 1e-12 }
        func inTri(_ p: Vec2, _ a: Vec2, _ b: Vec2, _ c: Vec2) -> Bool {
            let d1 = (b - a).cross(p - a), d2 = (c - b).cross(p - b), d3 = (a - c).cross(p - c)
            return d1 >= 0 && d2 >= 0 && d3 >= 0
        }
        var guardCount = 0
        while idx.count > 3 && guardCount < 10_000 {
            guardCount += 1
            var clipped = false
            for i in idx.indices {
                let ia = idx[(i + idx.count - 1) % idx.count], ib = idx[i], ic = idx[(i + 1) % idx.count]
                let a = poly[ia], b = poly[ib], c = poly[ic]
                guard isConvex(a, b, c) else { continue }
                let blocked = idx.contains { j in j != ia && j != ib && j != ic && inTri(poly[j], a, b, c) }
                if blocked { continue }
                out.append((ia, ib, ic))
                idx.remove(at: i)
                clipped = true
                break
            }
            if !clipped {               // degenerate input: fan the rest
                for i in 1..<(idx.count - 1) { out.append((idx[0], idx[i], idx[i + 1])) }
                return out
            }
        }
        if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
        return out
    }

    // MARK: Site model

    struct Options {
        var slabThicknessM = 0.2
        var includeObjects = true
        var includeAPs = true
        var includeSlabs = true
        // Viewer choices (the exports use the defaults: everything except devices).
        var includeWalls = true
        var includeOpenings = true
        var includePlannedAPs = true
        var includeDevices = false
        var includeUnconfirmedDevices = true
        var hiddenGroups: Set<ObjectGroup> = []
        var hiddenDeviceFamilies: Set<DeviceFamily> = []
        /// Only these floors (nil: all).
        var floorIds: Set<String>? = nil
        /// Walls cut off at this height above each floor, like a dollhouse (nil: full height).
        var wallCutM: Double? = nil
        /// Objects as models in their real shape (false: plain extruded outlines, as in 0.15 and before).
        var objectModels = true
    }

    static func build(project: SiteProject, options: Options = .init()) -> Mesh3D {
        var mesh = Mesh3D()
        let lib = project.materials
        for f in project.floors.sorted(by: { $0.level < $1.level }) where options.floorIds?.contains(f.id) ?? true {
            let e = f.elevationM
            let L = "L\(f.level)"

            if options.includeSlabs {
                let outline = FloorOutlineBuilder.build(floor: f)
                if outline.polygon.count >= 3 {
                    var g = Group(name: "\(L)_slab", material: "slab", colorHex: "#BDBDBD", opacity: 1)
                    prism(&g, polygon: outline.polygon, y0: e - options.slabThicknessM, y1: e)
                    mesh.groups.append(g)
                }
            }

            for w in f.walls where options.includeWalls {
                let m = lib.material(w.materialId)
                var g = Group(name: "\(L)_wall_\(w.id)", material: m.id, colorHex: m.colorHex,
                              opacity: m.categoryValue == .glass ? 0.35 : 1)
                let d = w.segment.direction
                let len = w.length
                let base = e + w.baseM
                let top = options.wallCutM.map { min(e + w.baseM + w.heightM, e + $0) } ?? (e + w.baseM + w.heightM)
                guard top > base else { continue }
                // Cut openings: solid between openings, and below/above each opening.
                let ops = f.openings.filter { $0.wallId == w.id }
                    .map { (lo: max(0, $0.offsetM - $0.widthM / 2), hi: min(len, $0.offsetM + $0.widthM / 2),
                            sill: $0.sillM, head: $0.sillM + $0.heightM) }
                    .filter { $0.hi > $0.lo }
                    .sorted { $0.lo < $1.lo }
                var cursor = 0.0
                for o in ops {
                    let lo = max(cursor, o.lo)
                    if lo > cursor { box(&g, a: w.start + d * cursor, b: w.start + d * lo, thickness: w.thicknessM, y0: base, y1: top) }
                    let hi = max(lo, o.hi)
                    if hi > lo {
                        box(&g, a: w.start + d * lo, b: w.start + d * hi, thickness: w.thicknessM, y0: base, y1: min(top, e + o.sill))
                        box(&g, a: w.start + d * lo, b: w.start + d * hi, thickness: w.thicknessM, y0: max(base, e + o.head), y1: top)
                    }
                    cursor = max(cursor, hi)
                }
                if cursor < len { box(&g, a: w.start + d * cursor, b: w.end, thickness: w.thicknessM, y0: base, y1: top) }
                mesh.groups.append(g)
            }

            // Door leaves and window panes, thin and centred in the opening.
            for o in f.openings where o.kind != .opening && options.includeOpenings {
                guard let w = f.wall(o.wallId) else { continue }
                let m = lib.material(o.materialId)
                var g = Group(name: "\(L)_\(o.kind.rawValue)_\(o.id)", material: m.id, colorHex: m.colorHex,
                              opacity: o.kind == .window ? 0.3 : 1)
                let d = w.segment.direction
                let c = w.start + d * o.offsetM
                let head = options.wallCutM.map { min(e + o.sillM + o.heightM, e + $0) } ?? (e + o.sillM + o.heightM)
                box(&g, a: c - d * (o.widthM / 2), b: c + d * (o.widthM / 2), thickness: o.kind == .window ? 0.02 : 0.045,
                    y0: e + o.sillM, y1: head)
                mesh.groups.append(g)
            }

            if options.includeObjects {
                for o in f.obstacles where o.outline.count >= 3 && !options.hiddenGroups.contains(o.group) {
                    let m = lib.material(o.materialId)
                    var g = Group(name: "\(L)_object_\(o.id)", material: m.id, colorHex: m.colorHex, opacity: 1)
                    // A model in the object's real shape (chair, desk, shelving...), sized and turned
                    // to the scan; anything without one is extruded from its outline.
                    if !options.objectModels || !ObjectModels.build(o, floor: f, into: &g, elevation: e) {
                        prism(&g, polygon: o.outline, y0: e + o.baseM, y1: e + o.baseM + o.heightM)
                    }
                    mesh.groups.append(g)
                }
            }

            if options.includeAPs {
                for ap in f.accessPoints where options.includePlannedAPs || ap.status != .planned {
                    var g = Group(name: "\(L)_ap_\(ap.id)", material: "access_point", colorHex: "#2EBD85", opacity: 1)
                    let s = 0.11
                    let p = ap.position
                    prism(&g, polygon: [p + Vec2(-s, -s), p + Vec2(s, -s), p + Vec2(s, s), p + Vec2(-s, s)],
                          y0: e + max(0, ap.mountHeightM - 0.05), y1: e + ap.mountHeightM)
                    mesh.groups.append(g)
                }
            }

            if options.includeDevices {
                for d in f.activeDevices where !options.hiddenDeviceFamilies.contains(d.family)
                    && d.isShown(includeUnconfirmed: options.includeUnconfirmedDevices) {
                    var g = Group(name: "\(L)_device_\(d.id)", material: "device_\(d.family.rawValue)", colorHex: d.family.colorHex,
                                  opacity: d.isOnPlan ? 1 : 0.55)
                    let s = d.category == .rack ? 0.3 : 0.08
                    let p = d.position
                    let h = max(0.02, d.heightM)
                    let y0 = d.category == .rack ? e : e + max(0, h - s), y1 = d.category == .rack ? e + max(h * 2, 1.8) : e + h + s * 0.5
                    prism(&g, polygon: [p + Vec2(-s, -s), p + Vec2(s, -s), p + Vec2(s, s), p + Vec2(-s, s)], y0: y0, y1: y1)
                    mesh.groups.append(g)
                }
            }
        }
        return mesh
    }
}

// MARK: OBJ + MTL

enum OBJExporter {
    /// Wavefront OBJ referencing `mtlName`. One group per element, one material per wall material.
    static func obj(_ mesh: Mesh3D, mtlName: String, title: String) -> String {
        var out = "# SiteScan 3D model: \(title.replacingOccurrences(of: "\n", with: " "))\n"
        out += "# Units: metres. Y up. x = plan x, z = -plan y.\n"
        out += "# \(mesh.vertexCount) vertices, \(mesh.triangleCount) triangles\n"
        out += "mtllib \(mtlName)\n"
        var offset = 1
        for g in mesh.groups where !g.triangles.isEmpty {
            out += "g \(safe(g.name))\n"
            out += "usemtl \(safe(materialName(g)))\n"
            for v in g.vertices { out += String(format: "v %.4f %.4f %.4f\n", v.x, v.y, v.z) }
            for t in g.triangles { out += "f \(t.0 + offset) \(t.1 + offset) \(t.2 + offset)\n" }
            offset += g.vertices.count
        }
        return out
    }

    static func mtl(_ mesh: Mesh3D) -> String {
        var out = "# SiteScan materials\n"
        var seen = Set<String>()
        for g in mesh.groups {
            let name = safe(materialName(g))
            guard seen.insert(name).inserted else { continue }
            let (r, gr, b) = rgb(g.colorHex)
            out += "newmtl \(name)\n"
            out += String(format: "Ka %.3f %.3f %.3f\nKd %.3f %.3f %.3f\nKs 0.050 0.050 0.050\nNs 10\n", r * 0.2, gr * 0.2, b * 0.2, r, gr, b)
            out += String(format: "d %.2f\nillum 2\n\n", g.opacity)
        }
        return out
    }

    /// Material name includes opacity so glass and solid uses of the same colour stay separate.
    static func materialName(_ g: Mesh3D.Group) -> String { g.opacity < 1 ? "\(g.material)_transparent" : g.material }

    static func safe(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" })
    }

    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return (0.7, 0.7, 0.7) }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}
