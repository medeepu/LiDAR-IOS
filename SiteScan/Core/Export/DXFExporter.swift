import Foundation

// Minimal ASCII DXF (AutoCAD R12 / AC1009) writer, one file per floor.
// Units are metres (R12 has no units header, so importers must be told "metres").
// Layer scheme, chosen for planners that map one wall type per layer (e.g. TP-Link Omada):
//   WALL_<MATERIAL>   wall centrelines, one layer per material id
//   WALLFACE          both faces of each wall (offset by half the thickness), for CAD viewers
//   DOOR / WINDOW / OPENING, OBSTACLE, ROOM, AP, AP_LABEL, TEXT

enum DXFExporter {
    static func dxf(floor: Floor, library: MaterialLibrary) -> String {
        var layers: [String: Int] = [
            "WALLFACE": 8, "DOOR": 30, "WINDOW": 4, "OPENING": 9, "OBSTACLE": 6,
            "ROOM": 254, "AP": 3, "AP_LABEL": 3, "TEXT": 7,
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
        for room in floor.rooms where room.polygon.count >= 3 {
            e.polyline(room.polygon, layer: "ROOM", closed: true)
            if !room.name.isEmpty { e.text(room.name, at: polygonCentroid(room.polygon), height: 0.25, layer: "TEXT") }
        }
        for w in floor.walls {
            e.line(w.start, w.end, layer: wallLayer(w.materialId))
            let off = w.segment.direction.perpendicular * (w.thicknessM / 2)
            e.line(w.start + off, w.end + off, layer: "WALLFACE")
            e.line(w.start - off, w.end - off, layer: "WALLFACE")
        }
        for o in floor.openings {
            guard let w = floor.wall(o.wallId) else { continue }
            let d = w.segment.direction
            let c = w.start + d * o.offsetM
            e.line(c - d * (o.widthM / 2), c + d * (o.widthM / 2), layer: o.kind.rawValue.uppercased())
        }
        for o in floor.obstacles where o.polygon.count >= 3 {
            e.polyline(o.polygon, layer: "OBSTACLE", closed: true)
        }
        for ap in floor.accessPoints {
            e.circle(ap.position, radius: 0.2, layer: "AP")
            e.text(ap.name, at: ap.position + Vec2(0.3, 0.3), height: 0.25, layer: "AP_LABEL")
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
        point(10, p.x, p.y); num(40, height); pair(1, s.replacingOccurrences(of: "\n", with: " "))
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
