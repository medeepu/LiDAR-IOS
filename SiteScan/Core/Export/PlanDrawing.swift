import Foundation

// A floor plan as a flat list of drawing primitives in plan metres. The SVG
// exporter, the PNG renderer (CoreGraphics, app side) and the in-app plan view
// all draw from this, so they always match.

enum TextAnchor: String { case start, middle, end }

enum PlanPrimitive {
    case polygon(points: [Vec2], fill: String, fillOpacity: Double, stroke: String?, strokeWidthPx: Double)
    /// widthM is the real-world width (wall thickness); minWidthPx keeps thin walls visible.
    case line(a: Vec2, b: Vec2, color: String, widthM: Double, minWidthPx: Double, dashed: Bool)
    case circle(center: Vec2, radiusPx: Double, fill: String, stroke: String, strokeWidthPx: Double)
    case text(at: Vec2, text: String, sizePx: Double, color: String, anchor: TextAnchor, bold: Bool)
}

struct PlanStyle {
    var pxPerM: Double = 50
    var marginM: Double = 1.0
    var showWallLabels: Bool = false
    var showRoomNames: Bool = true
    var showLegend: Bool = true
    var showOutline: Bool = true
    var showRoomAreas: Bool = true
    var showDimensions: Bool = true
    /// IT and IoT devices kept on the plan (DetectedDevice.isOnPlan).
    var showDevices: Bool = true
    var title: String? = nil
}

/// Maps plan metres to image pixels (y flipped). px = originPx.x + x * pxPerM, py = originPx.y - y * pxPerM.
struct ImageMapping {
    var pxPerM: Double
    var originPx: Vec2
    var widthPx: Int
    var heightPx: Int

    func toPixels(_ p: Vec2) -> (x: Double, y: Double) {
        (originPx.x + p.x * pxPerM, originPx.y - p.y * pxPerM)
    }
}

struct PlanDrawing {
    var mapping: ImageMapping
    var primitives: [PlanPrimitive]
    /// Plan-metre bounds of the floor content (without margins and footer).
    var contentBounds: Bounds2D?

    static func build(floor: Floor, library: MaterialLibrary, style: PlanStyle = .init(), selectedId: String? = nil) -> PlanDrawing {
        let ppm = style.pxPerM
        let content = Bounds2D(points: floor.allPoints) ?? Bounds2D(points: [Vec2(0, 0), Vec2(5, 5)])!

        // Footer (scale bar + legend) lives below the content, sized in pixels.
        let usedMaterials = Array(Set(floor.walls.map { $0.materialId } + floor.openings.map { $0.materialId }))
            .sorted()
            .map { library.material($0) }
            .filter { $0.id != "air" }
        let deviceTypes = style.showDevices
            ? DeviceCategory.allCases.filter { c in floor.planDevices.contains { $0.category == c } } : []
        let legendRows = style.showLegend ? Int(ceil(Double(usedMaterials.count + deviceTypes.count) / 3.0)) : 0
        let footerPx = 40.0 + Double(legendRows) * 20.0 + (style.title != nil ? 24 : 0)
        let footerM = footerPx / ppm

        let minX = content.min.x - style.marginM
        let maxX = content.max.x + style.marginM
        let maxY = content.max.y + style.marginM
        let minY = content.min.y - style.marginM - footerM
        let widthPx = max(320, Int(ceil((maxX - minX) * ppm)))
        let heightPx = Int(ceil((maxY - minY) * ppm))
        let mapping = ImageMapping(pxPerM: ppm, originPx: Vec2(-minX * ppm, maxY * ppm),
                                   widthPx: widthPx, heightPx: heightPx)

        var prims: [PlanPrimitive] = []

        // Rooms
        for room in floor.rooms where room.polygon.count >= 3 {
            prims.append(.polygon(points: room.polygon, fill: "#F5F5F5", fillOpacity: 1, stroke: nil, strokeWidthPx: 0))
        }
        // Stitched building outline
        if style.showOutline {
            let outline = FloorOutlineBuilder.build(floor: floor)
            if outline.polygon.count >= 3 {
                prims.append(.polygon(points: outline.polygon, fill: "#FFFFFF", fillOpacity: 0, stroke: "#B0BEC5", strokeWidthPx: 1.5))
            }
        }
        // Obstacles
        for o in floor.obstacles where o.outline.count >= 3 {
            let m = library.material(o.materialId)
            let shape = floor.furnitureShape(o)
            prims.append(.polygon(points: shape.map(FurnitureShapes.outline) ?? o.outline, fill: m.colorHex, fillOpacity: 0.35,
                                  stroke: m.colorHex, strokeWidthPx: 1))
            if let shape {
                for line in FurnitureShapes.detailLines(shape) {
                    for (a, b) in zip(line, line.dropFirst()) {
                        prims.append(.line(a: a, b: b, color: m.colorHex, widthM: 0, minWidthPx: 0.8, dashed: false))
                    }
                }
            }
        }
        // Walls (centreline, drawn at real thickness)
        for w in floor.walls {
            let m = library.material(w.materialId)
            let selected = w.id == selectedId
            prims.append(.line(a: w.start, b: w.end, color: selected ? "#FF1744" : m.colorHex,
                               widthM: w.thicknessM, minWidthPx: selected ? 5 : 3,
                               dashed: w.materialSource != .confirmed && w.materialId == MaterialLibrary.unknownId))
        }
        // Openings, drawn over their wall
        for o in floor.openings {
            guard let w = floor.wall(o.wallId) else { continue }
            let d = w.segment.direction
            let c = w.start + d * o.offsetM
            let a = c - d * (o.widthM / 2), b = c + d * (o.widthM / 2)
            let color: String
            switch o.kind {
            case .door: color = library.material(o.materialId).colorHex
            case .window: color = library.material(o.materialId).colorHex
            case .opening: color = "#FFFFFF"
            }
            let selected = o.id == selectedId
            prims.append(.line(a: a, b: b, color: selected ? "#FF1744" : color, widthM: w.thicknessM + 0.04,
                               minWidthPx: 5, dashed: false))
            if o.kind == .door {
                // Simple door swing marker: a short perpendicular tick at the hinge.
                let n = d.perpendicular * o.widthM * 0.6
                prims.append(.line(a: a, b: a + n, color: "#795548", widthM: 0, minWidthPx: 1, dashed: true))
            }
        }
        // Room names
        if style.showRoomNames {
            for room in floor.rooms where room.polygon.count >= 3 && !room.name.isEmpty {
                prims.append(.text(at: polygonCentroid(room.polygon), text: room.name, sizePx: 12,
                                   color: "#757575", anchor: .middle, bold: false))
                if style.showRoomAreas {
                    prims.append(.text(at: polygonCentroid(room.polygon) - Vec2(0, 15 / ppm),
                                       text: String(format: "%.1f m²", abs(polygonArea(room.polygon))), sizePx: 10,
                                       color: "#9E9E9E", anchor: .middle, bold: false))
                }
            }
        }
        if style.showDimensions {
            for d in floor.dimensions ?? [] {
                prims.append(.line(a: d.a, b: d.b, color: "#E65100", widthM: 0, minWidthPx: 1.5, dashed: false))
                for end in [d.a, d.b] {
                    prims.append(.circle(center: end, radiusPx: 2.5, fill: "#E65100", stroke: "#E65100", strokeWidthPx: 1))
                }
                let mid = (d.a + d.b) / 2 + (d.b - d.a).normalized.perpendicular * (10 / ppm)
                prims.append(.text(at: mid, text: (d.label.isEmpty ? "" : d.label + " ") + String(format: "%.2f m", d.distance3dM),
                                   sizePx: 10, color: "#E65100", anchor: .middle, bold: true))
            }
        }
        if style.showWallLabels {
            for w in floor.walls {
                prims.append(.text(at: w.segment.midpoint, text: w.id, sizePx: 9, color: "#424242", anchor: .middle, bold: false))
            }
        }
        // Access points
        for ap in floor.accessPoints {
            let selected = ap.id == selectedId
            prims.append(.circle(center: ap.position, radiusPx: selected ? 10 : 8, fill: "#00C853",
                                 stroke: selected ? "#FF1744" : "#1B5E20", strokeWidthPx: 2))
            prims.append(.text(at: ap.position + Vec2(0, 14 / ppm), text: ap.name, sizePx: 11,
                               color: "#1B5E20", anchor: .middle, bold: true))
        }

        // IT and IoT devices kept on the plan: the type's network icon, with a label.
        if style.showDevices {
            for d in floor.planDevices {
                prims += iconPrimitives(d.category, at: d.position, sizePx: 18, ppm: ppm, selected: d.id == selectedId)
                prims.append(.text(at: d.position + Vec2(0, -17 / ppm), text: d.displayName, sizePx: 9,
                                   color: "#37474F", anchor: .middle, bold: false))
            }
        }

        // Footer: title, scale bar, legend.
        var y = content.min.y - style.marginM - 16 / ppm
        let x0 = minX + 16 / ppm
        if let title = style.title {
            prims.append(.text(at: Vec2(x0, y), text: title, sizePx: 14, color: "#212121", anchor: .start, bold: true))
            y -= 24 / ppm
        }
        let barM = niceScaleLength(widthM: maxX - minX)
        prims.append(.line(a: Vec2(x0, y), b: Vec2(x0 + barM, y), color: "#212121", widthM: 0, minWidthPx: 3, dashed: false))
        prims.append(.line(a: Vec2(x0, y - 4 / ppm), b: Vec2(x0, y + 4 / ppm), color: "#212121", widthM: 0, minWidthPx: 2, dashed: false))
        prims.append(.line(a: Vec2(x0 + barM, y - 4 / ppm), b: Vec2(x0 + barM, y + 4 / ppm), color: "#212121", widthM: 0, minWidthPx: 2, dashed: false))
        prims.append(.text(at: Vec2(x0 + barM + 8 / ppm, y - 4 / ppm), text: "\(formatMetres(barM))  (\(Int(ppm)) px/m)",
                           sizePx: 11, color: "#212121", anchor: .start, bold: false))
        y -= 24 / ppm
        if style.showLegend {
            let colW = (maxX - minX - 32 / ppm) / 3
            for (i, m) in usedMaterials.enumerated() {
                let cx = x0 + Double(i % 3) * colW
                let cy = y - Double(i / 3) * 20 / ppm
                prims.append(.line(a: Vec2(cx, cy), b: Vec2(cx + 18 / ppm, cy), color: m.colorHex, widthM: 0, minWidthPx: 6, dashed: false))
                prims.append(.text(at: Vec2(cx + 24 / ppm, cy - 4 / ppm), text: m.name, sizePx: 10, color: "#424242", anchor: .start, bold: false))
            }
            // Device types drawn on this plan, after the materials.
            for (j, c) in deviceTypes.enumerated() {
                let i = usedMaterials.count + j
                let cx = x0 + Double(i % 3) * colW
                let cy = y - Double(i / 3) * 20 / ppm
                prims += iconPrimitives(c, at: Vec2(cx + 9 / ppm, cy), sizePx: 14, ppm: ppm, selected: false)
                prims.append(.text(at: Vec2(cx + 24 / ppm, cy - 4 / ppm), text: c.title, sizePx: 10, color: "#424242", anchor: .start, bold: false))
            }
        }

        return PlanDrawing(mapping: mapping, primitives: prims, contentBounds: Bounds2D(points: floor.allPoints))
    }

    /// A device type's network icon (DeviceIcon) as plan primitives, `sizePx` across at `ppm`.
    static func iconPrimitives(_ c: DeviceCategory, at center: Vec2, sizePx: Double, ppm: Double, selected: Bool) -> [PlanPrimitive] {
        let icon = DeviceIcon.icon(for: c)
        let size = sizePx / ppm
        let k = sizePx / DeviceIcon.grid
        func m(_ p: Vec2) -> Vec2 { DeviceIcon.toPlan(p, center: center, size: size) }
        var out: [PlanPrimitive] = [.polygon(points: icon.badge.map(m), fill: c.family.colorHex, fillOpacity: 1,
                                             stroke: selected ? "#FF1744" : "#263238", strokeWidthPx: selected ? 2 : 0.6)]
        let w = max(0.8, DeviceIcon.stroke * k)
        func strip(_ pts: [Vec2], closed: Bool) {
            let q = pts.map(m)
            guard q.count > 1 else { return }
            for i in 0..<(q.count - 1) {
                out.append(.line(a: q[i], b: q[i + 1], color: "#FFFFFF", widthM: 0, minWidthPx: w, dashed: false))
            }
            if closed { out.append(.line(a: q[q.count - 1], b: q[0], color: "#FFFFFF", widthM: 0, minWidthPx: w, dashed: false)) }
        }
        for s in icon.shapes {
            switch s {
            case .path(let pts, let closed, let filled):
                if filled {
                    out.append(.polygon(points: pts.map(m), fill: "#FFFFFF", fillOpacity: 1, stroke: "#FFFFFF", strokeWidthPx: 0.5))
                } else {
                    strip(pts, closed: closed)
                }
            case .circle(let c, let r, let filled):
                if filled {
                    out.append(.circle(center: m(c), radiusPx: r * k, fill: "#FFFFFF", stroke: "#FFFFFF", strokeWidthPx: 0.5))
                } else {
                    strip(DeviceIcon.arc(c, r: r, from: 0, to: 360, steps: 16), closed: true)
                }
            }
        }
        return out
    }

    static func niceScaleLength(widthM: Double) -> Double {
        let target = widthM / 5
        for c in [0.5, 1, 2, 5, 10, 20, 50, 100] where c >= target { return c }
        return 100
    }

    static func formatMetres(_ m: Double) -> String {
        m < 1 ? "\(Int(m * 100)) cm" : (m == m.rounded() ? "\(Int(m)) m" : String(format: "%.1f m", m))
    }
}
