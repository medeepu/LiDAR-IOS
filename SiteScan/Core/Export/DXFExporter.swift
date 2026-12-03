import Foundation

// Minimal ASCII DXF (AutoCAD R12 / AC1009) writer, one file per floor.
// Units are metres (R12 has no units header, so importers must be told "metres").
// Layer scheme, chosen for planners that map one wall type per layer (e.g. TP-Link Omada):
//   WALL_<MATERIAL>   wall centrelines, one layer per material id
//   WALLFACE          both faces of each wall (offset by half the thickness), for CAD viewers
//   DOOR / WINDOW / OPENING, DOOR_SWING, OBSTACLE, ROOM, ROOM_LABEL, OUTLINE (stitched building outline),
//   WALL_TAG (id + thickness), DIMENSION (AR-measured lines), AP, AP_LABEL, DEVICE, DEVICE_LABEL
//   (IT and IoT devices kept on the plan), TEXT

enum DXFExporter {
    static func dxf(floor: Floor, library: MaterialLibrary) -> String {
        var layers: [String: Int] = [
            "WALLFACE": 8, "DOOR": 30, "WINDOW": 4, "OPENING": 9, "OBSTACLE": 6,
            "ROOM": 254, "AP": 3, "AP_LABEL": 3, "TEXT": 7,
            "DOOR_SWING": 30, "ROOM_LABEL": 7, "OUTLINE": 1, "WALL_TAG": 8, "DIMENSION": 2, "DEVICE": 5, "DEVICE_LABEL": 5, "FURNITURE_DETAIL": 6,
        ]
        for w in floor.walls {
            let name = wallLayer(w.materialId)
            if layers[name] == nil { layers[name] = aciColor(library.material(w.materialId).colorHex) }
        }

        var e = DXFWriter()
        // HEADER
        e.pair(0, "SECTION"); e.pair(2, "HEADER")
        e.pair(9, "$ACADVER"); e.pair(1, "AC1009")
        if let b = Bounds2D(points: floor.allPoints) {
            e.pair(9, "$EXTMIN"); e.point(10, b.min.x, b.min.y)
            e.pair(9, "$EXTMAX"); e.point(10, b.max.x, b.max.y)
        }
        e.pair(0, "ENDSEC")

        // TABLES: LTYPE + LAYER
        e.pair(0, "SECTION"); e.pair(2, "TABLES")
        e.pair(0, "TABLE"); e.pair(2, "LTYPE"); e.pair(70, "1")
        e.pair(0, "LTYPE"); e.pair(2, "CONTINUOUS"); e.pair(70, "0"); e.pair(3, "Solid line")
        e.pair(72, "65"); e.pair(73, "0"); e.pair(40, "0.0")
        e.pair(0, "ENDTAB")
        e.pair(0, "TABLE"); e.pair(2, "LAYER"); e.pair(70, "\(layers.count)")
        for (name, color) in layers.sorted(by: { $0.key < $1.key }) {
            e.pair(0, "LAYER"); e.pair(2, name); e.pair(70, "0"); e.pair(62, "\(color)"); e.pair(6, "CONTINUOUS")
        }
        e.pair(0, "ENDTAB")
        e.pair(0, "ENDSEC")

        // ENTITIES
        e.pair(0, "SECTION"); e.pair(2, "ENTITIES")
        let outline = FloorOutlineBuilder.build(floor: floor)
        if outline.polygon.count >= 3 { e.polyline(outline.polygon, layer: "OUTLINE", closed: true) }
        for room in floor.rooms where room.polygon.count >= 3 {
            e.polyline(room.polygon, layer: "ROOM", closed: true)
            let c = polygonCentroid(room.polygon)
            if !room.name.isEmpty { e.text(room.name, at: c, height: 0.25, layer: "ROOM_LABEL") }
            e.text(String(format: "%.1f m2", abs(polygonArea(room.polygon))), at: c - Vec2(0, 0.35), height: 0.18, layer: "ROOM_LABEL")
        }
        for w in floor.walls {
            e.line(w.start, w.end, layer: wallLayer(w.materialId))
            let off = w.segment.direction.perpendicular * (w.thicknessM / 2)
            e.line(w.start + off, w.end + off, layer: "WALLFACE")
            e.line(w.start - off, w.end - off, layer: "WALLFACE")
            let tagAt = w.segment.midpoint + w.segment.direction.perpendicular * (w.thicknessM / 2 + 0.12)
            e.text("\(w.id) \(Int((w.thicknessM * 100).rounded()))cm", at: tagAt, height: 0.12, layer: "WALL_TAG")
        }
        for o in floor.openings {
            guard let w = floor.wall(o.wallId) else { continue }
            let d = w.segment.direction
            let c = w.start + d * o.offsetM
            e.line(c - d * (o.widthM / 2), c + d * (o.widthM / 2), layer: o.kind.rawValue.uppercased())
            if o.kind == .door {
                // Quarter-circle swing from the hinge at the opening's start edge, on the left side.
                let hinge = c - d * (o.widthM / 2)
                let start = atan2(d.y, d.x) * 180 / .pi
                e.arc(hinge, radius: o.widthM, startDeg: start, endDeg: start + 90, layer: "DOOR_SWING")
                let leafEnd = hinge + d.perpendicular * o.widthM
                e.line(hinge, leafEnd, layer: "DOOR_SWING")
            }
        }
        for dim in floor.dimensions ?? [] {
            e.line(dim.a, dim.b, layer: "DIMENSION")
            let mid = (dim.a + dim.b) / 2 + (dim.b - dim.a).normalized.perpendicular * 0.15
            e.text("\(dim.label.isEmpty ? "" : dim.label + " ")\(String(format: "%.2f", dim.distance3dM)) m", at: mid, height: 0.15, layer: "DIMENSION")
        }
        for o in floor.obstacles where o.outline.count >= 3 {
            let shape = floor.furnitureShape(o)
            e.polyline(shape.map(FurnitureShapes.outline) ?? o.outline, layer: "OBSTACLE", closed: true)
            if let shape {
                for line in FurnitureShapes.detailLines(shape) where line.count >= 2 {
                    e.polyline(line, layer: "FURNITURE_DETAIL", closed: false)
                }
            }
        }
        for ap in floor.accessPoints {
            e.circle(ap.position, radius: 0.2, layer: "AP")
            e.text(ap.name, at: ap.position + Vec2(0.3, 0.3), height: 0.25, layer: "AP_LABEL")
        }
        // Devices: the type's network icon in outline (badge and glyph), 0.3 m across, and a label.
        for d in floor.planDevices {
            let icon = DeviceIcon.icon(for: d.category)
            let size = 0.3
            func m(_ p: Vec2) -> Vec2 { DeviceIcon.toPlan(p, center: d.position, size: size) }
            e.polyline(icon.badge.map(m), layer: "DEVICE", closed: true)
            for s in icon.shapes {
                switch s {
                case .path(let pts, let closed, let filled):
                    e.polyline(pts.map(m), layer: "DEVICE", closed: closed || filled)
                case .circle(let c, let r, _):
                    e.circle(m(c), radius: r * size / DeviceIcon.grid, layer: "DEVICE")
                }
            }
            e.text(d.displayName, at: d.position + Vec2(0.2, -0.3), height: 0.15, layer: "DEVICE_LABEL")
        }
        e.pair(0, "ENDSEC")
        e.pair(0, "EOF")
        return e.out
    }

    static func wallLayer(_ materialId: String) -> String {
        let cleaned = materialId.uppercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return "WALL_" + String(cleaned)
    }

    /// Nearest of a few AutoCAD Color Index entries. Good enough for layer colours.
    static func aciColor(_ hex: String) -> Int {
        let palette: [(Int, (Double, Double, Double))] = [
            (1, (255, 0, 0)), (2, (255, 255, 0)), (3, (0, 255, 0)), (4, (0, 255, 255)),
            (5, (0, 0, 255)), (6, (255, 0, 255)), (8, (128, 128, 128)), (9, (192, 192, 192)),
            (30, (255, 127, 0)), (34, (153, 76, 0)), (250, (51, 51, 51)),
        ]
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = Int(s, radix: 16) else { return 7 }
        let r = Double((v >> 16) & 0xFF), g = Double((v >> 8) & 0xFF), b = Double(v & 0xFF)
        return palette.min { a, c in
            let da = pow(a.1.0 - r, 2) + pow(a.1.1 - g, 2) + pow(a.1.2 - b, 2)
            let dc = pow(c.1.0 - r, 2) + pow(c.1.1 - g, 2) + pow(c.1.2 - b, 2)
            return da < dc
        }?.0 ?? 7
    }
}

struct DXFWriter {
    var out = ""

    mutating func pair(_ code: Int, _ value: String) {
        out += "\(code)\n\(value)\n"
    }

    mutating func num(_ code: Int, _ v: Double) { pair(code, String(format: "%.4f", v)) }

    /// Writes x (code), y (code+10), z (code+20).
    mutating func point(_ code: Int, _ x: Double, _ y: Double, _ z: Double = 0) {
        num(code, x); num(code + 10, y); num(code + 20, z)
    }

    mutating func line(_ a: Vec2, _ b: Vec2, layer: String) {
        pair(0, "LINE"); pair(8, layer)
        point(10, a.x, a.y); point(11, b.x, b.y)
    }

    mutating func circle(_ c: Vec2, radius: Double, layer: String) {
        pair(0, "CIRCLE"); pair(8, layer)
        point(10, c.x, c.y); num(40, radius)
    }

    mutating func text(_ s: String, at p: Vec2, height: Double, layer: String) {
        pair(0, "TEXT"); pair(8, layer)
        point(10, p.x, p.y); num(40, height); pair(1, DXFWriter.ascii(s))
    }

    mutating func arc(_ c: Vec2, radius: Double, startDeg: Double, endDeg: Double, layer: String) {
        pair(0, "ARC"); pair(8, layer)
        point(10, c.x, c.y); num(40, radius)
        num(50, normalized(startDeg)); num(51, normalized(endDeg))
    }

    private func normalized(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d
    }

    /// R12 text is 8-bit: encode anything outside printable ASCII as AutoCAD's \U+XXXX escape.
    static func ascii(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            if u.value >= 0x20 && u.value < 0x7F { out.unicodeScalars.append(u) }
            else if u == "\n" || u == "\r" || u == "\t" { out += " " }
            else { out += String(format: "\\U+%04X", min(u.value, 0xFFFF)) }
        }
        return out
    }

    /// R12 2D polyline (POLYLINE + VERTEX + SEQEND).
    mutating func polyline(_ pts: [Vec2], layer: String, closed: Bool) {
        pair(0, "POLYLINE"); pair(8, layer); pair(66, "1")
        point(10, 0, 0); pair(70, closed ? "1" : "0")
        for p in pts {
            pair(0, "VERTEX"); pair(8, layer); point(10, p.x, p.y)
        }
        pair(0, "SEQEND"); pair(8, layer)
    }
}
