import Foundation

// IFC4 (ISO 16739) STEP file of the site: project > site > building > storeys,
// with walls (extruded, with IfcOpeningElement voids filled by doors and
// windows), spaces from rooms, a floor slab from the stitched outline, objects
// as proxies and APs as communications appliances. Each wall carries its
// material, Pset_WallCommon.IsExternal, base quantities and a Pset_SiteScan
// with thickness source, confidence and per-band attenuation.
//
// Opens in BIM viewers (BIMcollab Zoom, Solibri, usBIM, xBIM, BlenderBIM) and
// Revit/ArchiCAD import. Coordinates: plan x/y, z up, metres; storey z = elevation.

struct IFCWriter {
    private(set) var lines: [String] = []
    private var next = 1

    /// Adds an entity and returns its reference ("#12").
    @discardableResult
    mutating func add(_ entity: String) -> String {
        let id = next
        next += 1
        lines.append("#\(id)=\(entity);")
        return "#\(id)"
    }

    // MARK: Value encoding

    static func str(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "$" }
        var out = "'"
        for u in s.unicodeScalars {
            switch u.value {
            case 0x27: out += "''"
            case 0x5C: out += "\\\\"
            case 0x20...0x7E: out.unicodeScalars.append(u)
            case 0x0A, 0x0D: out += " "
            case 0...0xFFFF: out += String(format: "\\X2\\%04X\\X0\\", u.value)
            default: out += String(format: "\\X4\\%08X\\X0\\", u.value)
            }
        }
        return out + "'"
    }

    static func real(_ v: Double) -> String {
        guard v.isFinite else { return "0." }
        var s = String(format: "%.6f", v)
        while s.hasSuffix("0") { s.removeLast() }       // "1.500000" -> "1.5", "2.000000" -> "2."
        if s == "-0." { s = "0." }
        return s
    }

    static func list(_ items: [String]) -> String { "(" + items.joined(separator: ",") + ")" }

    /// IFC GlobalId: 128 bits as 22 characters of the IFC base-64 alphabet. Stable for a given key.
    static func guid(_ key: String) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$")
        func fnv(_ seed: UInt64) -> UInt64 {
            var h: UInt64 = 0xcbf29ce484222325 ^ seed
            for b in key.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
            return h
        }
        let hi = fnv(0x9E3779B97F4A7C15), lo = fnv(0x0123456789ABCDEF)
        var bytes: [UInt8] = []
        for i in (0..<8).reversed() { bytes.append(UInt8((hi >> (UInt64(i) * 8)) & 0xFF)) }
        for i in (0..<8).reversed() { bytes.append(UInt8((lo >> (UInt64(i) * 8)) & 0xFF)) }
        // First char: top 2 bits; then 21 chars of 6 bits.
        var out = [alphabet[Int(bytes[0] >> 6)]]
        var acc: UInt32 = UInt32(bytes[0] & 0x3F), bits = 6
        for b in bytes.dropFirst() {
            acc = (acc << 8) | UInt32(b); bits += 8
            while bits >= 6 {
                bits -= 6
                out.append(alphabet[Int((acc >> UInt32(bits)) & 0x3F)])
            }
        }
        return String(out)
    }
}

enum IFCExporter {
    static func ifc(project: SiteProject, now: Date = Date()) -> String {
        var w = IFCWriter()
        let s = IFCWriter.str, r = IFCWriter.real, l = IFCWriter.list
        func g(_ k: String) -> String { "'" + IFCWriter.guid(project.id + "/" + k) + "'" }
        let lib = project.materials

        // Geometry helpers
        func pt3(_ x: Double, _ y: Double, _ z: Double) -> String { w.add("IFCCARTESIANPOINT((\(r(x)),\(r(y)),\(r(z))))") }
        func pt2(_ x: Double, _ y: Double) -> String { w.add("IFCCARTESIANPOINT((\(r(x)),\(r(y))))") }
        let origin = pt3(0, 0, 0)
        let zAxis = w.add("IFCDIRECTION((0.,0.,1.))")
        let xAxis = w.add("IFCDIRECTION((1.,0.,0.))")
        let origin2 = pt2(0, 0)
        let worldPlacement = w.add("IFCAXIS2PLACEMENT3D(\(origin),\(zAxis),\(xAxis))")
        func placement3(_ x: Double, _ y: Double, _ z: Double, dir: Vec2? = nil) -> String {
            let loc = pt3(x, y, z)
            if let d = dir {
                let ref = w.add("IFCDIRECTION((\(r(d.x)),\(r(d.y)),0.))")
                return w.add("IFCAXIS2PLACEMENT3D(\(loc),\(zAxis),\(ref))")
            }
            return w.add("IFCAXIS2PLACEMENT3D(\(loc),$,$)")
        }
        func local(_ rel: String?, _ p: String) -> String { w.add("IFCLOCALPLACEMENT(\(rel ?? "$"),\(p))") }

        // Context and units
        let context = w.add("IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-05,\(worldPlacement),$)")
        let body = w.add("IFCGEOMETRICREPRESENTATIONSUBCONTEXT('Body','Model',*,*,*,*,\(context),$,.MODEL_VIEW.,$)")
        let uLen = w.add("IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.)")
        let uArea = w.add("IFCSIUNIT(*,.AREAUNIT.,$,.SQUARE_METRE.)")
        let uVol = w.add("IFCSIUNIT(*,.VOLUMEUNIT.,$,.CUBIC_METRE.)")
        let uAngle = w.add("IFCSIUNIT(*,.PLANEANGLEUNIT.,$,.RADIAN.)")
        let units = w.add("IFCUNITASSIGNMENT(\(l([uLen, uArea, uVol, uAngle])))")

        let ifcProject = w.add("IFCPROJECT(\(g("project")),$,\(s(project.name)),\(s(project.notes)),$,$,$,(\(context)),\(units))")
        let sitePl = local(nil, placement3(0, 0, 0))
        let site = w.add("IFCSITE(\(g("site")),$,\(s(project.address ?? "Site")),$,$,\(sitePl),$,$,.ELEMENT.,$,$,$,$,$)")
        let bldPl = local(sitePl, placement3(0, 0, 0))
        let building = w.add("IFCBUILDING(\(g("building")),$,\(s(project.building.isEmpty ? project.name : project.building)),$,$,\(bldPl),$,$,.ELEMENT.,$,$,$)")
        w.add("IFCRELAGGREGATES(\(g("agg-project")),$,$,$,\(ifcProject),(\(site)))")
        w.add("IFCRELAGGREGATES(\(g("agg-site")),$,$,$,\(site),(\(building)))")

        // Shape helpers
        func shape(_ items: [String], type: String = "SweptSolid") -> String {
            let rep = w.add("IFCSHAPEREPRESENTATION(\(body),'Body',\(s(type)),\(l(items)))")
            return w.add("IFCPRODUCTDEFINITIONSHAPE($,$,(\(rep)))")
        }
        func rectSolid(cx: Double, cy: Double, xDim: Double, yDim: Double, z: Double, depth: Double) -> String {
            let pos2 = w.add("IFCAXIS2PLACEMENT2D(\(pt2(cx, cy)),$)")
            let prof = w.add("IFCRECTANGLEPROFILEDEF(.AREA.,$,\(pos2),\(r(max(0.001, xDim))),\(r(max(0.001, yDim))))")
            let pos = placement3(0, 0, z)
            return w.add("IFCEXTRUDEDAREASOLID(\(prof),\(pos),\(zAxis),\(r(max(0.001, depth))))")
        }
        func polySolid(_ poly: [Vec2], z: Double, depth: Double) -> String? {
            guard poly.count >= 3 else { return nil }
            var pts = poly.map { pt2($0.x, $0.y) }
            pts.append(pts[0])
            let line = w.add("IFCPOLYLINE(\(l(pts)))")
            let prof = w.add("IFCARBITRARYCLOSEDPROFILEDEF(.AREA.,$,\(line))")
            return w.add("IFCEXTRUDEDAREASOLID(\(prof),\(placement3(0, 0, z)),\(zAxis),\(r(max(0.001, depth))))")
        }
        func pset(_ key: String, _ name: String, _ objects: [String], _ props: [(String, String)]) {
            guard !objects.isEmpty, !props.isEmpty else { return }
            let ps = props.map { w.add("IFCPROPERTYSINGLEVALUE(\(s($0.0)),$,\($0.1),$)") }
            let set = w.add("IFCPROPERTYSET(\(g("pset-" + key)),$,\(s(name)),$,\(l(ps)))")
            w.add("IFCRELDEFINESBYPROPERTIES(\(g("rel-pset-" + key)),$,$,$,\(l(objects)),\(set))")
        }
        func qto(_ key: String, _ name: String, _ object: String, lengths: [(String, Double)], areas: [(String, Double)], volumes: [(String, Double)] = []) {
            var q: [String] = []
            for (n, v) in lengths { q.append(w.add("IFCQUANTITYLENGTH(\(s(n)),$,$,\(r(v)),$)")) }
            for (n, v) in areas { q.append(w.add("IFCQUANTITYAREA(\(s(n)),$,$,\(r(v)),$)")) }
            for (n, v) in volumes { q.append(w.add("IFCQUANTITYVOLUME(\(s(n)),$,$,\(r(v)),$)")) }
            guard !q.isEmpty else { return }
            let eq = w.add("IFCELEMENTQUANTITY(\(g("qto-" + key)),$,\(s(name)),$,$,\(l(q)))")
            w.add("IFCRELDEFINESBYPROPERTIES(\(g("rel-qto-" + key)),$,$,$,(\(object)),\(eq))")
        }
        func label(_ v: String) -> String { "IFCLABEL(\(s(v) == "$" ? "''" : s(v)))" }
        func number(_ v: Double) -> String { "IFCREAL(\(r(v)))" }
        func length(_ v: Double) -> String { "IFCLENGTHMEASURE(\(r(v)))" }
        func bool(_ b: Bool) -> String { "IFCBOOLEAN(\(b ? ".T." : ".F."))" }

        var materialRefs: [String: String] = [:]
        var materialUsers: [String: [String]] = [:]
        func material(_ id: String) -> String {
            if let m = materialRefs[id] { return m }
            let m = lib.material(id)
            let ref = w.add("IFCMATERIAL(\(s(m.name)),$,\(s(m.categoryValue.label)))")
            materialRefs[id] = ref
            return ref
        }

        var storeys: [String] = []
        for f in project.floors.sorted(by: { $0.level < $1.level }) {
            let fk = "floor-" + f.id
            let measurements = FloorMeasurements(floor: f, library: lib)
            let stPl = local(bldPl, placement3(0, 0, f.elevationM))
            let storey = w.add("IFCBUILDINGSTOREY(\(g(fk)),$,\(s(f.name)),\(s("Level \(f.level)")),$,\(stPl),$,$,.ELEMENT.,\(r(f.elevationM)))")
            storeys.append(storey)
            var contained: [String] = []
            var spaces: [String] = []

            // Slab from the stitched outline
            if let solid = polySolid(measurements.outline.polygon, z: -0.2, depth: 0.2) {
                let slab = w.add("IFCSLAB(\(g(fk + "-slab")),$,\(s("Slab \(f.name)")),$,$,\(local(stPl, placement3(0, 0, 0))),\(shape([solid])),$,.FLOOR.)")
                contained.append(slab)
                qto(fk + "-slab", "Qto_SlabBaseQuantities", slab, lengths: [("Perimeter", measurements.outline.perimeterM)],
                    areas: [("GrossArea", measurements.outline.areaM2)])
            }

            // Walls
            for wall in f.walls {
                let wk = fk + "-" + wall.id
                let dir = wall.segment.direction
                let wallPl = local(stPl, placement3(wall.start.x, wall.start.y, wall.baseM, dir: dir))
                let solid = rectSolid(cx: wall.length / 2, cy: 0, xDim: wall.length, yDim: wall.thicknessM, z: 0, depth: wall.heightM)
                let m = lib.material(wall.materialId)
                let ifcWall = w.add("IFCWALL(\(g(wk)),$,\(s("Wall \(wall.id)")),\(s(m.name)),$,\(wallPl),\(shape([solid])),\(s(wall.id)),.STANDARD.)")
                contained.append(ifcWall)
                materialUsers[wall.materialId, default: []].append(ifcWall)
                let wm = measurements.walls[wall.id]
                let att = m.attenuation(thicknessM: wall.thicknessM)
                pset(wk + "-common", "Pset_WallCommon", [ifcWall], [("IsExternal", bool(wm?.isExterior ?? false)),
                                                                     ("Reference", "IFCIDENTIFIER(\(s(wall.id)))")])
                pset(wk + "-sitescan", "Pset_SiteScan", [ifcWall], [
                    ("ThicknessSource", label(wall.thicknessSource.rawValue)),
                    ("ThicknessConfidence", number(wall.thicknessConfidence)),
                    ("MaterialId", label(wall.materialId)),
                    ("MaterialConfirmed", bool(wall.materialSource == .confirmed)),
                    ("Attenuation_2_4GHz_dB", number(att.ghz2_4)),
                    ("Attenuation_5GHz_dB", number(att.ghz5)),
                    ("Attenuation_6GHz_dB", number(att.ghz6)),
                    ("ScanConfidence", label(wall.detectionConfidence)),
                ] + ((wall.notes ?? "").isEmpty ? [] : [("Notes", "IFCTEXT(\(s(wall.notes)))")]))
                if let wm {
                    qto(wk, "Qto_WallBaseQuantities", ifcWall,
                        lengths: [("Length", wall.length), ("Width", wall.thicknessM), ("Height", wall.heightM)],
                        areas: [("GrossSideArea", wm.grossArea.value), ("NetSideArea", wm.netArea.value)],
                        volumes: [("NetVolume", wm.volume.value)])
                }

                // Openings in this wall
                for o in f.openings where o.wallId == wall.id {
                    let ok = fk + "-" + o.id
                    let opPl = local(wallPl, placement3(o.offsetM, 0, o.sillM))
                    let voidSolid = rectSolid(cx: 0, cy: 0, xDim: o.widthM, yDim: wall.thicknessM + 0.1, z: 0, depth: o.heightM)
                    let opening = w.add("IFCOPENINGELEMENT(\(g(ok + "-void")),$,\(s("Opening \(o.id)")),$,$,\(opPl),\(shape([voidSolid])),$,.OPENING.)")
                    w.add("IFCRELVOIDSELEMENT(\(g(ok + "-voids")),$,$,$,\(ifcWall),\(opening))")
                    guard o.kind != .opening else { continue }
                    let fillPl = local(opPl, placement3(0, 0, 0))
                    let leaf = rectSolid(cx: 0, cy: 0, xDim: o.widthM, yDim: o.kind == .door ? 0.045 : 0.02, z: 0, depth: o.heightM)
                    let filler: String
                    if o.kind == .door {
                        filler = w.add("IFCDOOR(\(g(ok)),$,\(s("Door \(o.id)")),\(s(lib.material(o.materialId).name)),$,\(fillPl),\(shape([leaf])),\(s(o.id)),\(r(o.heightM)),\(r(o.widthM)),.DOOR.,.NOTDEFINED.,$)")
                    } else {
                        filler = w.add("IFCWINDOW(\(g(ok)),$,\(s("Window \(o.id)")),\(s(lib.material(o.materialId).name)),$,\(fillPl),\(shape([leaf])),\(s(o.id)),\(r(o.heightM)),\(r(o.widthM)),.WINDOW.,.NOTDEFINED.,$)")
                    }
                    w.add("IFCRELFILLSELEMENT(\(g(ok + "-fills")),$,$,$,\(opening),\(filler))")
                    contained.append(filler)
                    materialUsers[o.materialId, default: []].append(filler)
                    let oa = lib.material(o.materialId).attenuation(thicknessM: nil)
                    pset(ok + "-sitescan", "Pset_SiteScan", [filler], [
                        ("SillHeight", length(o.sillM)),
                        ("Attenuation_5GHz_dB", number(oa.ghz5)),
                        ("ScanConfidence", label(o.detectionConfidence)),
                    ])
                }
            }

            // Spaces
            for room in f.rooms where room.polygon.count >= 3 {
                let rk = fk + "-" + room.id
                let rm = measurements.rooms[room.id]
                let height = rm?.ceilingHeight.value ?? 2.7
                guard let solid = polySolid(room.polygon, z: 0, depth: height) else { continue }
                let space = w.add("IFCSPACE(\(g(rk)),$,\(s(room.id)),$,$,\(local(stPl, placement3(0, 0, 0))),\(shape([solid])),\(s(room.name)),.ELEMENT.,.INTERNAL.,$)")
                spaces.append(space)
                if let rm {
                    qto(rk, "Qto_SpaceBaseQuantities", space,
                        lengths: [("Height", height), ("GrossPerimeter", rm.perimeter.value)],
                        areas: [("NetFloorArea", rm.area.value)], volumes: [("NetVolume", rm.volume.value)])
                }
                pset(rk + "-sitescan", "Pset_SiteScan", [space], [("CeilingSource", label(rm?.ceilingHeight.source ?? "")),
                                                                  ("Use", label(room.category ?? ""))])
            }

            // Objects
            for o in f.obstacles where o.polygon.count >= 3 {
                guard let solid = polySolid(o.polygon, z: o.baseM, depth: o.heightM) else { continue }
                let proxy = w.add("IFCBUILDINGELEMENTPROXY(\(g(fk + "-" + o.id)),$,\(s(o.category)),$,\(s(o.category)),\(local(stPl, placement3(0, 0, 0))),\(shape([solid])),\(s(o.id)),.NOTDEFINED.)")
                contained.append(proxy)
                materialUsers[o.materialId, default: []].append(proxy)
            }

            // Access points
            for ap in f.accessPoints {
                let ak = fk + "-" + ap.id
                let solid = rectSolid(cx: 0, cy: 0, xDim: 0.22, yDim: 0.22, z: -0.05, depth: 0.05)
                let pl = local(stPl, placement3(ap.position.x, ap.position.y, ap.mountHeightM))
                let dev = w.add("IFCCOMMUNICATIONSAPPLIANCE(\(g(ak)),$,\(s(ap.name)),\(s(ap.model)),\(s("WirelessAccessPoint")),\(pl),\(shape([solid])),\(s(ap.id)),.USERDEFINED.)")
                contained.append(dev)
                pset(ak, "Pset_SiteScan_AccessPoint", [dev], [
                    ("MAC", label(ap.mac)), ("Serial", label(ap.serial)), ("Vendor", label(ap.vendor ?? "")),
                    ("AssetTag", label(ap.assetTag ?? "")), ("IPAddress", label(ap.ipAddress ?? "")),
                    ("Channels", label(ap.channels ?? "")), ("Status", label((ap.status ?? .existing).rawValue)),
                    ("MountHeight", length(ap.mountHeightM)), ("Mounting", label(ap.mounting.rawValue)),
                    ("Placement", label(ap.placement.rawValue)),
                ])
            }

            if !spaces.isEmpty { w.add("IFCRELAGGREGATES(\(g(fk + "-spaces")),$,$,$,\(storey),\(l(spaces)))") }
            if !contained.isEmpty { w.add("IFCRELCONTAINEDINSPATIALSTRUCTURE(\(g(fk + "-contains")),$,$,$,\(l(contained)),\(storey))") }
        }
        if !storeys.isEmpty { w.add("IFCRELAGGREGATES(\(g("agg-building")),$,$,$,\(building),\(l(storeys)))") }

        for (id, users) in materialUsers.sorted(by: { $0.key < $1.key }) where !users.isEmpty {
            w.add("IFCRELASSOCIATESMATERIAL(\(g("mat-" + id)),$,$,$,\(l(users)),\(material(id)))")
        }
        _ = origin2

        let stamp: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            return f.string(from: now)
        }()
        var out = "ISO-10303-21;\nHEADER;\n"
        out += "FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');\n"
        out += "FILE_NAME(\(s(FloorExportFiles.slug(project.name) + ".ifc")),'\(stamp)',('SiteScan'),('SiteScan'),'SiteScan \(SiteModelExporter.appVersion)','SiteScan','');\n"
        out += "FILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n"
        out += w.lines.joined(separator: "\n")
        out += "\nENDSEC;\nEND-ISO-10303-21;\n"
        return out
    }
}
