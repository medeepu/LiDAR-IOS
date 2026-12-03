import Foundation

// Objects in 3D in their real shape, the way a car's driving display shows a cone as a cone.
//
// RoomPlan reports each object as a category, a size and a facing. Before 0.16 the 3D view
// extruded that into a block, so a chair was a cube. Now each category has a low-poly model built
// from simple parts (an office chair is a five-star base, gas lift, seat, backrest and armrests;
// a desk is a top on legs; shelving is open shelves between side panels) and the model is
// stretched to the measured width, depth and height, turned to face the way the object faces
// (chairs towards their desk, sofas and beds with their back or head to the wall, cabinets and
// appliances with their back to the wall).
//
// Cost: built from the plan when the 3D view opens or its layers change, never during a scan.
// About 50 to 250 triangles per object (an office of 100 chairs and 30 desks is ~20k triangles,
// which the GPU draws without effort; SceneKit only redraws when the view moves).

/// A box frame on the plan: centre, unit axis across the width, and +y pointing to the back.
struct ObjectFrame {
    var c: Vec2
    var u: Vec2
    var v: Vec2
    var width: Double
    var depth: Double
    func p(_ x: Double, _ y: Double) -> Vec2 { c + u * x + v * y }

    init(c: Vec2, u: Vec2, v: Vec2, width: Double, depth: Double) {
        self.c = c; self.u = u; self.v = v; self.width = width; self.depth = depth
    }

    init(_ s: FurnitureShape) {
        self.init(c: s.center, u: s.u, v: s.v, width: s.width, depth: s.depth)
    }

    /// From an object's 4-corner box: width along the longer side, back towards the nearest wall.
    static func infer(_ o: Obstacle, walls: [Wall]) -> ObjectFrame? {
        guard o.polygon.count == 4 else { return nil }
        let p = o.polygon
        let ex = p[1] - p[0], ez = p[3] - p[0]
        guard ex.length > 0.02, ez.length > 0.02 else { return nil }
        let longX = ex.length >= ez.length
        let u = (longX ? ex : ez).normalized
        var f = ObjectFrame(c: polygonCentroid(p), u: u, v: u.perpendicular,
                            width: longX ? ex.length : ez.length, depth: longX ? ez.length : ex.length)
        let plus = f.p(0, f.depth / 2), minus = f.p(0, -f.depth / 2)
        let dp = FurnitureShapes.nearestParallelWall(plus, along: u, walls: walls)
        let dm = FurnitureShapes.nearestParallelWall(minus, along: u, walls: walls)
        if dm < dp { f.v = f.v * -1 }
        return f
    }
}

enum ObjectModels {
    typealias G = Mesh3D.Group

    // MARK: Parts (x across, y front-to-back with +y the back, z up from the object's base)

    static func cuboid(_ g: inout G, _ f: ObjectFrame, x0: Double, x1: Double, y0: Double, y1: Double, z0: Double, z1: Double, base: Double) {
        guard x1 > x0, y1 > y0, z1 > z0 else { return }
        Mesh3D.prism(&g, polygon: [f.p(x0, y0), f.p(x1, y0), f.p(x1, y1), f.p(x0, y1)], y0: base + z0, y1: base + z1)
    }

    /// A box with its plan corners cut by `r` (cushions, seats, rounded table tops).
    static func roundedSlab(_ g: inout G, _ f: ObjectFrame, x0: Double, x1: Double, y0: Double, y1: Double, z0: Double, z1: Double,
                            r: Double, base: Double) {
        let r = max(0, min(r, (x1 - x0) / 2.2, (y1 - y0) / 2.2))
        guard r > 0.005 else { return cuboid(&g, f, x0: x0, x1: x1, y0: y0, y1: y1, z0: z0, z1: z1, base: base) }
        let pts: [(Double, Double)] = [(x0 + r, y0), (x1 - r, y0), (x1, y0 + r), (x1, y1 - r), (x1 - r, y1), (x0 + r, y1), (x0, y1 - r), (x0, y0 + r)]
        Mesh3D.prism(&g, polygon: pts.map { f.p($0.0, $0.1) }, y0: base + z0, y1: base + z1)
    }

    /// An upright cylinder (or elliptic prism) centred at local (x, y).
    static func cylinder(_ g: inout G, _ f: ObjectFrame, x: Double, y: Double, rx: Double, ry: Double, z0: Double, z1: Double,
                         sides: Int = 12, base: Double) {
        guard rx > 0, ry > 0, z1 > z0 else { return }
        let pts = (0..<sides).map { k -> Vec2 in
            let a = Double(k) / Double(sides) * 2 * Double.pi
            return f.p(x + rx * cos(a), y + ry * sin(a))
        }
        Mesh3D.prism(&g, polygon: pts, y0: base + z0, y1: base + z1)
    }

    /// A thin bar from local (x0, y0) to (x1, y1), `t` thick, between heights z0 and z1.
    static func bar(_ g: inout G, _ f: ObjectFrame, from a: (Double, Double), to b: (Double, Double), t: Double, z0: Double, z1: Double, base: Double) {
        Mesh3D.box(&g, a: f.p(a.0, a.1), b: f.p(b.0, b.1), thickness: t, y0: base + z0, y1: base + z1)
    }

    // MARK: Models

    /// Builds the object's model into `g`. Returns false when the object has no frame (the caller
    /// then extrudes its outline as before).
    @discardableResult
    static func build(_ o: Obstacle, floor: Floor, into g: inout G, elevation e: Double) -> Bool {
        let base = e + o.baseM
        let h = max(0.1, o.measuredHeightM ?? o.heightM)
        let attrs = Set((o.attributes ?? []).map { $0.lowercased() })
        let shape = floor.furnitureShape(o)
        let cat = o.category.lowercased()

        if let s = shape {
            let f = ObjectFrame(s)
            switch s.kind {
            case .chair:
                let office = attrs.contains("chair:swivel")
                    || (!attrs.contains("chair:dining") && !attrs.contains("chair:stool") && floor.surveyEnvironment != .home)
                if attrs.contains("chair:stool") { stool(&g, f, h: h, base: base) }
                else if office { officeChair(&g, f, h: h, base: base) } else { diningChair(&g, f, h: h, base: base) }
            case .table:
                if s.outline == .round { roundTable(&g, f, h: h, base: base) }
                else if s.outline == .lShaped { lDesk(&g, s, h: h, base: base) }
                else { desk(&g, f, h: h, base: base) }
            case .sofa:
                sofa(&g, s, h: h, base: base)
            case .bed:
                bed(&g, f, h: h, base: base)
            }
            return true
        }
        guard let f = ObjectFrame.infer(o, walls: floor.walls) else { return false }
        switch cat {
        case "storage", "cabinet", "locker":
            if attrs.contains("storage:shelf") || h > 1.2 && f.depth < 0.5 && !attrs.contains("storage:cabinet") {
                shelving(&g, f, h: h, base: base)
            } else {
                cabinet(&g, f, h: h, base: base)
            }
        case "shelving", "bookshelf": shelving(&g, f, h: h, base: base)
        case "refrigerator": fridge(&g, f, h: h, base: base)
        case "stove", "oven": stove(&g, f, h: h, base: base)
        case "dishwasher", "washerdryer", "washer_dryer": appliance(&g, f, h: h, base: base)
        case "television": television(&g, f, h: h, base: base, wallMounted: o.baseM > 0.4)
        case "toilet": toilet(&g, f, h: h, base: base)
        case "sink": sink(&g, f, h: h, base: base)
        case "bathtub": bathtub(&g, f, h: h, base: base)
        case "stairs": stairs(&g, f, h: h, base: base)
        case "fireplace": fireplace(&g, f, h: h, base: base)
        case "server_rack", "rack", "network_cabinet": rack(&g, f, h: h, base: base)
        default: return false
        }
        return true
    }

    // Seating

    static func officeChair(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = min(f.width, 0.7) / 2, d = min(f.depth, 0.7) / 2
        let seat = min(0.5, max(0.38, h * 0.48))
        // Five-star base with casters, and the gas lift.
        for k in 0..<5 {
            let a = Double(k) / 5 * 2 * Double.pi + Double.pi / 2
            let r = min(w, d) * 0.95
            bar(&g, f, from: (0, 0), to: (r * cos(a), r * sin(a)), t: 0.045, z0: 0.05, z1: 0.09, base: base)
            cylinder(&g, f, x: r * cos(a), y: r * sin(a), rx: 0.025, ry: 0.025, z0: 0, z1: 0.05, sides: 6, base: base)
        }
        cylinder(&g, f, x: 0, y: 0, rx: 0.03, ry: 0.03, z0: 0.09, z1: seat - 0.08, sides: 8, base: base)
        // Seat, backrest on a spine, armrests.
        let sw = w * 0.9, sd = d * 0.85
        roundedSlab(&g, f, x0: -sw, x1: sw, y0: -sd, y1: sd * 0.8, z0: seat - 0.08, z1: seat, r: 0.06, base: base)
        let backY0 = d * 0.75, backY1 = backY0 + 0.05
        bar(&g, f, from: (0, sd * 0.6), to: (0, backY0 + 0.02), t: 0.04, z0: seat - 0.06, z1: seat + 0.12, base: base)
        roundedSlab(&g, f, x0: -sw * 0.92, x1: sw * 0.92, y0: backY0, y1: backY1, z0: seat + 0.1, z1: max(seat + 0.35, h), r: 0.02, base: base)
        for side in [-1.0, 1.0] {
            let x = side * (sw - 0.03)
            cuboid(&g, f, x0: x - 0.02, x1: x + 0.02, y0: -0.02, y1: 0.02, z0: seat, z1: seat + 0.2, base: base)
            roundedSlab(&g, f, x0: x - 0.04, x1: x + 0.04, y0: -sd * 0.6, y1: sd * 0.3, z0: seat + 0.2, z1: seat + 0.23, r: 0.015, base: base)
        }
    }

    static func diningChair(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = min(f.width, 0.6) / 2, d = min(f.depth, 0.6) / 2
        let seat = min(0.47, max(0.4, h * 0.5)), leg = 0.035
        for (x, y) in [(-w + leg, -d + leg), (w - leg, -d + leg), (-w + leg, d - leg), (w - leg, d - leg)] {
            cuboid(&g, f, x0: x - leg / 2, x1: x + leg / 2, y0: y - leg / 2, y1: y + leg / 2, z0: 0, z1: seat - 0.04, base: base)
        }
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: seat - 0.04, z1: seat, base: base)
        for x in [-w + leg, w - leg] {
            cuboid(&g, f, x0: x - leg / 2, x1: x + leg / 2, y0: d - leg, y1: d, z0: seat, z1: max(seat + 0.3, h), base: base)
        }
        cuboid(&g, f, x0: -w, x1: w, y0: d - 0.03, y1: d, z0: max(seat + 0.15, h - 0.25), z1: max(seat + 0.3, h), base: base)
    }

    static func stool(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let r = min(f.width, f.depth) / 2
        cylinder(&g, f, x: 0, y: 0, rx: r * 0.8, ry: r * 0.8, z0: 0, z1: 0.03, sides: 12, base: base)
        cylinder(&g, f, x: 0, y: 0, rx: 0.03, ry: 0.03, z0: 0.03, z1: h - 0.05, sides: 8, base: base)
        cylinder(&g, f, x: 0, y: 0, rx: r * 0.9, ry: r * 0.9, z0: h - 0.05, z1: h, sides: 16, base: base)
    }

    static func sofa(_ g: inout G, _ s: FurnitureShape, h: Double, base: Double) {
        let f = ObjectFrame(s)
        let w = s.width / 2, d = s.depth / 2
        let seatH = min(0.45, h * 0.55), armH = min(0.65, h * 0.8)
        let back = min(0.22, s.depth * 0.24), arm = min(0.2, s.width * 0.1), feet = 0.08
        // Plinth on feet, seat cushions with small gaps, back cushions, arms.
        for (x, y) in [(-w + 0.06, -d + 0.06), (w - 0.06, -d + 0.06), (-w + 0.06, d - 0.06), (w - 0.06, d - 0.06)] {
            cuboid(&g, f, x0: x - 0.025, x1: x + 0.025, y0: y - 0.025, y1: y + 0.025, z0: 0, z1: feet, base: base)
        }
        if s.outline == .lShaped {
            for b in FurnitureShapes.blocks(s, height: h) {
                Mesh3D.prism(&g, polygon: b.polygon, y0: base + feet + b.y0 * (1 - feet / h), y1: base + feet + b.y1 * (1 - feet / h))
            }
            return
        }
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: feet, z1: seatH - 0.12, base: base)
        let x0 = -w + arm, x1 = w - arm
        let n = s.singleSeat ? 1 : max(1, min(4, Int(((x1 - x0) / 0.7).rounded())))
        let cw = (x1 - x0) / Double(n)
        for k in 0..<n {
            let a = x0 + Double(k) * cw + 0.01, b = a + cw - 0.02
            roundedSlab(&g, f, x0: a, x1: b, y0: -d + 0.02, y1: d - back, z0: seatH - 0.12, z1: seatH, r: 0.04, base: base)
            roundedSlab(&g, f, x0: a, x1: b, y0: d - back - 0.02, y1: d - back + 0.12, z0: seatH, z1: max(seatH + 0.2, h - 0.12), r: 0.04, base: base)
        }
        cuboid(&g, f, x0: -w, x1: w, y0: d - back + 0.1, y1: d, z0: seatH - 0.12, z1: h, base: base)
        if !s.singleSeat || s.width > 0.7 {
            roundedSlab(&g, f, x0: -w, x1: -w + arm, y0: -d, y1: d, z0: feet, z1: armH, r: 0.04, base: base)
            roundedSlab(&g, f, x0: w - arm, x1: w, y0: -d, y1: d, z0: feet, z1: armH, r: 0.04, base: base)
        }
    }

    static func bed(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        let frameTop = min(0.3, h * 0.5), mattress = max(frameTop + 0.15, min(0.6, h))
        let head = min(0.08, f.depth * 0.05)
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d - head, z0: 0.08, z1: frameTop, base: base)
        for (x, y) in [(-w + 0.05, -d + 0.05), (w - 0.05, -d + 0.05)] {
            cuboid(&g, f, x0: x - 0.03, x1: x + 0.03, y0: y - 0.03, y1: y + 0.03, z0: 0, z1: 0.08, base: base)
        }
        roundedSlab(&g, f, x0: -w + 0.02, x1: w - 0.02, y0: -d + 0.02, y1: d - head - 0.01, z0: frameTop, z1: mattress, r: 0.05, base: base)
        // Duvet over the lower two thirds, pillows at the head, headboard.
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d, y1: d - f.depth * 0.36, z0: mattress - 0.05, z1: mattress + 0.04, r: 0.04, base: base)
        let n = f.width >= 1.2 ? 2 : 1
        let gap = 0.08, pw = (f.width - gap * Double(n + 1)) / Double(n)
        for k in 0..<n {
            let x0 = -w + gap + Double(k) * (pw + gap)
            roundedSlab(&g, f, x0: x0, x1: x0 + pw, y0: d - head - 0.42, y1: d - head - 0.06, z0: mattress, z1: mattress + 0.12, r: 0.06, base: base)
        }
        roundedSlab(&g, f, x0: -w, x1: w, y0: d - head, y1: d, z0: 0, z1: max(mattress + 0.45, h + 0.4), r: 0.03, base: base)
    }

    // Tables and desks

    static func desk(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2, top = 0.03, leg = 0.04, inset = 0.06
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: h - top, z1: h, r: 0.02, base: base)
        // Leg pairs at each end and, on long bench desks, every ~1.6 m, joined by a rail.
        let spans = max(1, Int((f.width / 1.6).rounded(.up)))
        for k in 0...spans {
            let x = -w + inset + (f.width - 2 * inset) * Double(k) / Double(spans)
            for y in [-d + inset, d - inset] {
                cuboid(&g, f, x0: x - leg / 2, x1: x + leg / 2, y0: y - leg / 2, y1: y + leg / 2, z0: 0, z1: h - top, base: base)
            }
            cuboid(&g, f, x0: x - leg / 2, x1: x + leg / 2, y0: -d + inset, y1: d - inset, z0: h - top - 0.06, z1: h - top, base: base)
        }
        if f.depth > 1.1 {
            // Bench desk: a low screen down the middle between the two sides.
            cuboid(&g, f, x0: -w + 0.05, x1: w - 0.05, y0: -0.015, y1: 0.015, z0: h, z1: h + 0.3, base: base)
        }
    }

    static func lDesk(_ g: inout G, _ s: FurnitureShape, h: Double, base: Double) {
        let outline = FurnitureShapes.outline(s)
        Mesh3D.prism(&g, polygon: outline, y0: base + h - 0.03, y1: base + h)
        let f = ObjectFrame(s)
        let w = s.width / 2, d = s.depth / 2, e = s.lEnd ?? 1
        for (x, y) in [(-w + 0.06, d - 0.06), (w - 0.06, d - 0.06), (w - 0.06, -d + 0.06), (-w + 0.06, d - FurnitureShapes.seatDepth(s) + 0.06)] {
            cuboid(&g, f, x0: x * e - 0.02, x1: x * e + 0.02, y0: y - 0.02, y1: y + 0.02, z0: 0, z1: h - 0.03, base: base)
        }
    }

    static func roundTable(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let rx = f.width / 2, ry = f.depth / 2
        cylinder(&g, f, x: 0, y: 0, rx: rx, ry: ry, z0: h - 0.03, z1: h, sides: 24, base: base)
        cylinder(&g, f, x: 0, y: 0, rx: 0.05, ry: 0.05, z0: 0.03, z1: h - 0.03, sides: 10, base: base)
        cylinder(&g, f, x: 0, y: 0, rx: min(rx, ry) * 0.45, ry: min(rx, ry) * 0.45, z0: 0, z1: 0.03, sides: 16, base: base)
    }

    // Storage

    static func cabinet(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        cuboid(&g, f, x0: -w + 0.02, x1: w - 0.02, y0: -d + 0.03, y1: d, z0: 0, z1: 0.08, base: base)       // plinth
        cuboid(&g, f, x0: -w, x1: w, y0: -d + 0.02, y1: d, z0: 0.08, z1: h - 0.02, base: base)
        cuboid(&g, f, x0: -w - 0.01, x1: w + 0.01, y0: -d, y1: d, z0: h - 0.02, z1: h, base: base)          // top
        // Door seams and handles on the front.
        let doors = max(1, Int((f.width / 0.5).rounded()))
        for k in 0..<doors {
            let x = -w + f.width * (Double(k) + 0.5) / Double(doors)
            cuboid(&g, f, x0: x - 0.01, x1: x + 0.01, y0: -d - 0.015, y1: -d + 0.02, z0: h * 0.45, z1: h * 0.6, base: base)
        }
    }

    static func shelving(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2, t = 0.02
        cuboid(&g, f, x0: -w, x1: -w + t, y0: -d, y1: d, z0: 0, z1: h, base: base)
        cuboid(&g, f, x0: w - t, x1: w, y0: -d, y1: d, z0: 0, z1: h, base: base)
        cuboid(&g, f, x0: -w, x1: w, y0: d - t, y1: d, z0: 0, z1: h, base: base)
        let n = max(2, Int((h / 0.36).rounded()))
        for k in 0...n {
            let z = h * Double(k) / Double(n)
            cuboid(&g, f, x0: -w + t, x1: w - t, y0: -d, y1: d - t, z0: max(0, z - t), z1: max(t, z), base: base)
        }
    }

    static func rack(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        cuboid(&g, f, x0: -w, x1: w, y0: -d + 0.02, y1: d, z0: 0, z1: h, base: base)
        cuboid(&g, f, x0: -w + 0.03, x1: w - 0.03, y0: -d, y1: -d + 0.02, z0: 0.05, z1: h - 0.05, base: base)   // door
    }

    // Kitchen, bathroom, living

    static func fridge(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d + 0.04, y1: d, z0: 0, z1: h, r: 0.03, base: base)
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d + 0.01, y1: -d + 0.04, z0: 0.02, z1: h * 0.62, r: 0.01, base: base)
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d + 0.01, y1: -d + 0.04, z0: h * 0.63, z1: h - 0.01, r: 0.01, base: base)
        for (z0, z1) in [(h * 0.4, h * 0.58), (h * 0.66, h * 0.8)] {
            cuboid(&g, f, x0: w - 0.07, x1: w - 0.05, y0: -d - 0.02, y1: -d + 0.01, z0: z0, z1: z1, base: base)
        }
    }

    static func stove(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: 0, z1: h - 0.02, base: base)
        for (x, y) in [(-w / 2, -d / 2), (w / 2, -d / 2), (-w / 2, d / 2), (w / 2, d / 2)] {
            cylinder(&g, f, x: x, y: y, rx: min(w, d) * 0.35, ry: min(w, d) * 0.35, z0: h - 0.02, z1: h, sides: 10, base: base)
        }
        cuboid(&g, f, x0: -w, x1: w, y0: d - 0.05, y1: d, z0: h, z1: h + 0.1, base: base)                     // splash
    }

    static func appliance(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        roundedSlab(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: 0, z1: h, r: 0.02, base: base)
        cuboid(&g, f, x0: -w + 0.03, x1: w - 0.03, y0: -d - 0.015, y1: -d, z0: h - 0.12, z1: h - 0.04, base: base)  // control panel
    }

    static func television(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double, wallMounted: Bool) {
        let w = f.width / 2
        let panelH = min(h, f.width * 0.6)
        let z0 = wallMounted ? 0 : max(0, h - panelH)
        cuboid(&g, f, x0: -w, x1: w, y0: 0.01, y1: 0.05, z0: z0, z1: h, base: base)
        if !wallMounted && z0 > 0.05 {
            cuboid(&g, f, x0: -0.03, x1: 0.03, y0: 0.02, y1: 0.05, z0: 0.02, z1: z0, base: base)
            roundedSlab(&g, f, x0: -w * 0.35, x1: w * 0.35, y0: -0.1, y1: 0.12, z0: 0, z1: 0.02, r: 0.03, base: base)
        }
    }

    static func toilet(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let d = f.depth / 2
        let seat = min(0.42, h * 0.55)
        cylinder(&g, f, x: 0, y: -d * 0.15, rx: min(f.width, 0.4) * 0.35, ry: d * 0.45, z0: 0, z1: seat - 0.05, sides: 14, base: base)
        cylinder(&g, f, x: 0, y: -d * 0.2, rx: min(f.width, 0.4) * 0.48, ry: d * 0.62, z0: seat - 0.05, z1: seat, sides: 16, base: base)
        cuboid(&g, f, x0: -min(f.width, 0.45) / 2, x1: min(f.width, 0.45) / 2, y0: d - 0.18, y1: d, z0: seat - 0.05, z1: max(seat + 0.3, h), base: base)
    }

    static func sink(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: 0, z1: h - 0.15, base: base)
        // Rim around a basin (four walls), and a tap at the back.
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: -d + 0.05, z0: h - 0.15, z1: h, base: base)
        cuboid(&g, f, x0: -w, x1: w, y0: d - 0.08, y1: d, z0: h - 0.15, z1: h, base: base)
        cuboid(&g, f, x0: -w, x1: -w + 0.05, y0: -d, y1: d, z0: h - 0.15, z1: h, base: base)
        cuboid(&g, f, x0: w - 0.05, x1: w, y0: -d, y1: d, z0: h - 0.15, z1: h, base: base)
        cylinder(&g, f, x: 0, y: d - 0.05, rx: 0.015, ry: 0.015, z0: h, z1: h + 0.15, sides: 6, base: base)
        bar(&g, f, from: (0, d - 0.05), to: (0, d - 0.16), t: 0.02, z0: h + 0.13, z1: h + 0.15, base: base)
    }

    static func bathtub(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2, t = 0.07
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: 0, z1: 0.1, base: base)
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: -d + t, z0: 0.1, z1: h, base: base)
        cuboid(&g, f, x0: -w, x1: w, y0: d - t, y1: d, z0: 0.1, z1: h, base: base)
        cuboid(&g, f, x0: -w, x1: -w + t, y0: -d + t, y1: d - t, z0: 0.1, z1: h, base: base)
        cuboid(&g, f, x0: w - t, x1: w, y0: -d + t, y1: d - t, z0: 0.1, z1: h, base: base)
    }

    static func stairs(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        // Steps rise along the longer side, about 17 cm each.
        let n = max(2, min(30, Int((h / 0.17).rounded())))
        let run = f.width / Double(n), w = f.width / 2, d = f.depth / 2
        for k in 0..<n {
            let x0 = -w + Double(k) * run
            cuboid(&g, f, x0: x0, x1: w, y0: -d, y1: d, z0: h * Double(k) / Double(n), z1: h * Double(k + 1) / Double(n), base: base)
        }
    }

    static func fireplace(_ g: inout G, _ f: ObjectFrame, h: Double, base: Double) {
        let w = f.width / 2, d = f.depth / 2
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: 0, z1: 0.12, base: base)
        cuboid(&g, f, x0: -w, x1: -w * 0.55, y0: -d, y1: d, z0: 0.12, z1: h - 0.08, base: base)
        cuboid(&g, f, x0: w * 0.55, x1: w, y0: -d, y1: d, z0: 0.12, z1: h - 0.08, base: base)
        cuboid(&g, f, x0: -w, x1: w, y0: -d, y1: d, z0: h * 0.6, z1: h - 0.08, base: base)
        cuboid(&g, f, x0: -w * 0.55, x1: w * 0.55, y0: d - 0.05, y1: d, z0: 0.12, z1: h * 0.6, base: base)
        cuboid(&g, f, x0: -w - 0.05, x1: w + 0.05, y0: -d - 0.05, y1: d, z0: h - 0.08, z1: h, base: base)   // mantel
    }
}
