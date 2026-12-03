import SwiftUI
import UIKit

// Interactive vector blueprint. Everything is drawn from the floor model in metres on
// every frame, so it stays crisp at any zoom. Pinch zooms around your fingers, drag pans
// with a little inertia, double-tap zooms in, and there's a fit button and a minimap.

struct BlueprintLayers: Equatable {
    var grid = true
    var rooms = true
    var walls = true
    var openings = true
    var obstacles = true
    var aps = true
    var dimensions = true
    var labels = true
    var rings = false
    var legend = false
    /// Imported blueprint drawn under a floor that has no scan yet.
    var underlay = true
    /// Blueprint also drawn under scanned walls. Off by default: the drawing's own labels and
    /// legend would show through the plan's.
    var underlayOverScan = false
    /// LiDAR coverage from the last scan, as coloured cells.
    var coverage = false
    /// Object groups hidden on the plan (furniture, storage, ...).
    var hiddenGroups: Set<ObjectGroup> = []
    /// Which way each aimed AP faces (an arrow, or a wedge for directional models).
    var orientation = true
    /// IDF/MDF closets and cable runs.
    var infrastructure = true
    /// No-AP zones and mounting areas.
    var zones = true
    /// The floors above and below, faintly, for lining up.
    var ghostFloors = false
    /// APs with status Planned (from the planner or drawn as a proposal).
    var plannedAPs = true
    /// Shared cable trays and conduits.
    var trays = true
    /// IT and IoT devices found by the scan (APs that became APs are drawn as APs).
    var devices = true
    /// Devices still waiting for review (dashed); rejected ones are never drawn.
    var unconfirmedDevices = true
    var hiddenDeviceFamilies: Set<DeviceFamily> = []
}

extension BlueprintLayers {
    /// The 2D layers chosen in Settings › Views.
    init(prefs: ViewPrefs) {
        self.init()
        let on = prefs.plan
        walls = on.contains(.walls); openings = on.contains(.openings); rooms = on.contains(.rooms)
        obstacles = on.contains(.objects); aps = on.contains(.aps); plannedAPs = on.contains(.plannedAPs)
        devices = on.contains(.devices); unconfirmedDevices = on.contains(.unconfirmedDevices)
        dimensions = on.contains(.dimensions); labels = on.contains(.labels); grid = on.contains(.grid)
        coverage = on.contains(.coverage); rings = on.contains(.rings); orientation = on.contains(.orientation)
        infrastructure = on.contains(.infrastructure); trays = on.contains(.trays); zones = on.contains(.zones)
        ghostFloors = on.contains(.ghostFloors); legend = on.contains(.legend)
        hiddenGroups = prefs.hiddenGroups
        hiddenDeviceFamilies = prefs.hiddenDeviceFamilies
    }

    /// These layers as the 2D part of the view settings.
    func applied(to prefs: ViewPrefs) -> ViewPrefs {
        var p = prefs
        let pairs: [(ViewLayer, Bool)] = [(.walls, walls), (.openings, openings), (.rooms, rooms), (.objects, obstacles), (.aps, aps),
                                          (.plannedAPs, plannedAPs), (.devices, devices), (.unconfirmedDevices, unconfirmedDevices),
                                          (.dimensions, dimensions), (.labels, labels), (.grid, grid), (.coverage, coverage),
                                          (.rings, rings), (.orientation, orientation), (.infrastructure, infrastructure),
                                          (.trays, trays), (.zones, zones), (.ghostFloors, ghostFloors), (.legend, legend)]
        p.plan = Set(pairs.filter { $0.1 }.map { $0.0 })
        p.hiddenGroups = hiddenGroups
        p.hiddenDeviceFamilies = hiddenDeviceFamilies
        return p
    }

    /// Devices this layer set draws.
    func shownDevices(_ floor: Floor) -> [DetectedDevice] {
        guard devices else { return [] }
        return floor.activeDevices.filter { d in
            !hiddenDeviceFamilies.contains(d.family) && d.isShown(includeUnconfirmed: unconfirmedDevices)
        }
    }
}

/// Extra drawing on top of the plan (version diff, route being drawn). Plan -> view through `vp`.
typealias BlueprintOverlay = (inout GraphicsContext, BlueprintViewport) -> Void

/// Pixel -> view transform for an underlay image, given a plan -> view mapping of
/// view.x = offset.x + x * scale, view.y = offset.y - y * scale.
func underlayTransform(_ t: Similarity2D, scale k: CGFloat, offset: CGPoint) -> CGAffineTransform {
    let ks = k * CGFloat(t.scale), c = CGFloat(cos(t.rotation)), s = CGFloat(sin(t.rotation))
    return CGAffineTransform(a: ks * c, b: -ks * s, c: ks * s, d: ks * c,
                             tx: offset.x + k * CGFloat(t.tx), ty: offset.y - k * CGFloat(t.ty))
}

/// Draws an underlay image (inverted, so a white drawing reads on the dark canvas).
func drawUnderlay(_ ctx: inout GraphicsContext, image: Image, underlay u: BlueprintUnderlay, scale: CGFloat, offset: CGPoint,
                  opacity: Double? = nil) {
    guard let t = u.transform else { return }
    var layer = ctx
    layer.concatenate(underlayTransform(t, scale: scale, offset: offset))
    layer.opacity = opacity ?? u.opacity
    layer.addFilter(.colorInvert())
    layer.draw(image, in: CGRect(x: 0, y: 0, width: u.widthPx, height: u.heightPx))
}

/// Plan metres <-> view points. view.x = offset.x + x * scale; view.y = offset.y - y * scale.
struct BlueprintViewport: Equatable {
    var scale: CGFloat = 30          // points per metre
    var offset: CGPoint = .zero

    func toView(_ p: Vec2) -> CGPoint { CGPoint(x: offset.x + CGFloat(p.x) * scale, y: offset.y - CGFloat(p.y) * scale) }
    func toPlan(_ v: CGPoint) -> Vec2 { Vec2(Double((v.x - offset.x) / scale), Double((offset.y - v.y) / scale)) }

    static func fit(_ b: Bounds2D, in size: CGSize, padding: CGFloat = 28) -> BlueprintViewport {
        let w = max(b.width, 1), h = max(b.height, 1)
        let s = min((size.width - padding * 2) / CGFloat(w), (size.height - padding * 2) / CGFloat(h))
        let scale = max(2, s)
        let cx = CGFloat(b.min.x + b.width / 2), cy = CGFloat(b.min.y + b.height / 2)
        return BlueprintViewport(scale: scale, offset: CGPoint(x: size.width / 2 - cx * scale, y: size.height / 2 + cy * scale))
    }
}

// MARK: Renderer

enum BlueprintRenderer {
    static let paper = Color(hex: "#0C0D10")

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, floor: Floor, library: MaterialLibrary,
                     vp: BlueprintViewport, layers: BlueprintLayers, selectedId: String?, compact: Bool = false,
                     reserved: [CGRect] = [], underlayImage: Image? = nil, cableStatus: [String: CableStatus] = [:],
                     beamwidths: [String: Double] = [:], overlay: BlueprintOverlay? = nil, ghosts: [Floor] = []) {
        var floor = floor
        if !layers.plannedAPs { floor.accessPoints.removeAll { $0.status == .planned } }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
        if let img = underlayImage, let u = floor.underlay,
           floor.hasGeometry ? layers.underlayOverScan : layers.underlay {
            drawUnderlay(&ctx, image: img, underlay: u, scale: vp.scale, offset: vp.offset,
                         opacity: floor.hasGeometry ? min(u.opacity, 0.35) : nil)
        }
        if layers.grid { drawGrid(&ctx, size: size, vp: vp) }
        if layers.ghostFloors && !ghosts.isEmpty { drawGhosts(&ctx, ghosts: ghosts, vp: vp) }
        if layers.zones { drawZones(&ctx, floor: floor, vp: vp, labels: !compact && layers.labels) }
        if layers.coverage, let cov = floor.coverage {
            let side = CGFloat(cov.cellM) * vp.scale
            for cell in cov.cells() {
                let c = vp.toView(cell.center)
                ctx.fill(Path(CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)),
                         with: .color(Color(hex: CoverageGrid.hex(cell.quality)).opacity(0.22)))
            }
        }

        if layers.rooms {
            for r in floor.rooms where r.polygon.count >= 3 {
                let path = polygonPath(r.polygon, vp)
                ctx.fill(path, with: .color(.white.opacity(0.035)))
            }
        }
        if layers.rings {
            for ap in floor.accessPoints {
                let c = vp.toView(ap.position)
                for (i, m) in [5.0, 10.0, 15.0].enumerated() {
                    let r = CGFloat(m) * vp.scale
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                    ctx.stroke(Path(ellipseIn: rect), with: .color(Theme.ap.opacity(0.22 - Double(i) * 0.06)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                }
            }
        }
        if layers.obstacles {
            for o in floor.obstacles where o.outline.count >= 3 && !layers.hiddenGroups.contains(o.group) {
                let m = library.material(o.materialId)
                let shape = floor.furnitureShape(o)
                let path = polygonPath(shape.map(FurnitureShapes.outline) ?? o.outline, vp)
                ctx.fill(path, with: .color(Color(hex: m.colorHex).opacity(0.22)))
                ctx.stroke(path, with: .color(Color(hex: m.colorHex).opacity(0.7)), lineWidth: 1)
                // Back, arms, cushions, pillows: drawn once the object is big enough on screen to read.
                if let shape, CGFloat(min(shape.width, shape.depth)) * vp.scale > 14 {
                    var detail = Path()
                    for line in FurnitureShapes.detailLines(shape) where line.count >= 2 {
                        detail.move(to: vp.toView(line[0]))
                        for q in line.dropFirst() { detail.addLine(to: vp.toView(q)) }
                    }
                    ctx.stroke(detail, with: .color(Color(hex: m.colorHex).opacity(0.75)), lineWidth: 0.8)
                }
                if o.id == selectedId { ctx.stroke(path, with: .color(Theme.accent), lineWidth: 2) }
            }
        }
        if layers.trays && !compact { drawTrays(&ctx, floor: floor, vp: vp, selectedId: selectedId) }
        if layers.infrastructure && !compact { drawCables(&ctx, floor: floor, vp: vp, status: cableStatus, selectedId: selectedId) }
        if layers.walls { drawWalls(&ctx, floor: floor, library: library, vp: vp, selectedId: selectedId) }
        if layers.openings { drawOpenings(&ctx, floor: floor, library: library, vp: vp, selectedId: selectedId) }
        // Closets go under the dimension tags, so a marker never hides a measurement.
        if layers.infrastructure { drawClosets(&ctx, floor: floor, vp: vp, selectedId: selectedId, labels: !compact) }
        // Screen space already used, which room labels must keep clear of. `reserved` is where the
        // floating controls sit over the canvas.
        var taken: [CGRect] = []
        var dimLines: [(CGPoint, CGPoint)] = []
        if layers.dimensions && !compact {
            let d = drawDimensions(&ctx, floor: floor, vp: vp)
            taken += d.boxes; dimLines = d.lines
        }
        // Object outlines on screen: badges and room-name tags (both opaque) keep off them when they can.
        let objectBoxes = layers.obstacles
            ? floor.obstacles.filter { $0.outline.count >= 3 && !layers.hiddenGroups.contains($0.group) }
                .map { polygonPath(floor.drawOutline($0), vp).boundingRect }
            : []
        var badges: [String: CGRect] = [:]
        if layers.aps {
            // AP dots and badges claim space first; badges move off dimension tags. The soft glow
            // doesn't count, so room labels may sit under it.
            taken += floor.accessPoints.map { apDotBox(vp.toView($0.position)) }
            if layers.labels && !compact {
                badges = layoutAPBadges(&ctx, floor: floor, vp: vp, avoid: taken, prefer: objectBoxes)
                taken += badges.values
            }
        }
        // Closet markers and names claim their space before room names, so the two never overlap.
        if layers.infrastructure { taken += closetBoxes(&ctx, floor: floor, vp: vp, selectedId: selectedId, labels: !compact) }
        if layers.labels && !compact {
            drawRoomLabels(&ctx, size: size, floor: floor, vp: vp, avoid: taken, lines: dimLines, reserved: reserved,
                           objects: objectBoxes)
        }
        if layers.aps && layers.orientation && !compact { drawOrientation(&ctx, floor: floor, vp: vp, beamwidths: beamwidths) }
        if layers.devices { drawDevices(&ctx, devices: layers.shownDevices(floor), vp: vp, selectedId: selectedId, compact: compact) }
        if layers.aps { drawAPs(&ctx, floor: floor, vp: vp, selectedId: selectedId, labels: layers.labels && !compact, badges: badges) }
        overlay?(&ctx, vp)
    }

    /// IT and IoT devices: the type's network icon (Core/DeviceIcons.swift); faded with a dashed
    /// ring while a suggestion isn't kept on the plan.
    static func drawDevices(_ ctx: inout GraphicsContext, devices: [DetectedDevice], vp: BlueprintViewport, selectedId: String?, compact: Bool) {
        let side: CGFloat = compact ? 9 : 18
        for d in devices {
            let c = vp.toView(d.position)
            let rect = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
            let kept = d.isOnPlan   // kept on the plan: solid, as in the exports
            // The network icon (cached bitmap). Suggestions not kept are faded with a dashed ring.
            var layer = ctx
            if !kept { layer.opacity = 0.55 }
            layer.draw(Image(uiImage: DeviceIconImages.image(d.category, pt: compact ? 12 : 22)), in: rect.insetBy(dx: compact ? -1.5 : -2, dy: compact ? -1.5 : -2))
            if !kept {
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -4, dy: -4)), with: .color(Color(hex: d.family.colorHex)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            if d.id == selectedId {
                ctx.stroke(Path(roundedRect: rect.insetBy(dx: -4, dy: -4), cornerRadius: side * 0.4), with: .color(Theme.accent), lineWidth: 1.5)
            }
        }
    }

    /// Walls of other floors (already moved into this floor's frame), faint and dashed.
    static func drawGhosts(_ ctx: inout GraphicsContext, ghosts: [Floor], vp: BlueprintViewport) {
        let colors = [Color(hex: "#6FA8FF"), Color(hex: "#FFB86B")]
        for (i, g) in ghosts.enumerated() {
            var p = Path()
            for w in g.walls { p.move(to: vp.toView(w.start)); p.addLine(to: vp.toView(w.end)) }
            ctx.stroke(p, with: .color(colors[i % colors.count].opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            for ap in g.accessPoints {
                let c = vp.toView(ap.position)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)),
                           with: .color(colors[i % colors.count].opacity(0.6)), lineWidth: 1)
            }
        }
    }

    /// No-AP zones (red) and mounting areas (blue).
    static func drawZones(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, labels: Bool) {
        for z in floor.zones ?? [] where z.polygon.count >= 3 {
            let color = z.kind == .noAP ? Color(hex: "#FF6B6B") : Color(hex: "#5AC8FA")
            let path = polygonPath(z.polygon, vp)
            ctx.fill(path, with: .color(color.opacity(0.10)))
            ctx.stroke(path, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, dash: [6, 4]))
            if labels {
                let t = ctx.resolve(Text(z.name.isEmpty ? z.kind.label : z.name).font(.system(size: 9, weight: .bold)).foregroundColor(color))
                ctx.draw(t, at: vp.toView(polygonCentroid(z.polygon)), anchor: .center)
            }
        }
    }

    static func cableColor(_ s: CableStatus?) -> Color {
        switch s {
        case .over: return Theme.bad
        case .near: return Theme.warn
        case .ok: return Color(hex: "#6FA8FF")
        case nil: return Theme.textDim
        }
    }

    /// Cable routes from closet to AP: dashed lines, coloured by length status.
    /// Shared trays: wide translucent bands under the cable lines.
    static func drawTrays(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, selectedId: String?) {
        for t in floor.trays ?? [] where t.points.count >= 2 {
            var path = Path()
            path.move(to: vp.toView(t.points[0]))
            for q in t.points.dropFirst() { path.addLine(to: vp.toView(q)) }
            let sel = t.id == selectedId
            ctx.stroke(path, with: .color(Color(hex: "#6FA8FF").opacity(sel ? 0.45 : 0.22)),
                       style: StrokeStyle(lineWidth: max(5, CGFloat(0.3) * vp.scale), lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: .color(Color(hex: "#6FA8FF").opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))
        }
    }

    static func drawCables(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, status: [String: CableStatus],
                           selectedId: String?) {
        for r in floor.cableRuns ?? [] {
            guard let ap = floor.accessPoints.first(where: { $0.id == r.apId }) else { continue }
            // A closet on another floor: its riser is at the same plan position.
            guard let from = (floor.closets ?? []).first(where: { $0.id == r.closetId })?.position ?? r.riserPoint else { continue }
            let pts: [Vec2]
            switch r.routing {
            case .drawn where !r.waypoints.isEmpty: pts = [from] + r.waypoints + [ap.position]
            case .tray: pts = TrayRouting.route(from: from, to: ap.position, trays: floor.trays ?? []) ?? CablePlanner.autoRoute(from: from, to: ap.position)
            default: pts = CablePlanner.autoRoute(from: from, to: ap.position)
            }
            var path = Path()
            path.move(to: vp.toView(pts[0]))
            for q in pts.dropFirst() { path.addLine(to: vp.toView(q)) }
            let selected = r.id == selectedId
            ctx.stroke(path, with: .color(cableColor(status[r.id]).opacity(selected ? 1 : 0.75)),
                       style: StrokeStyle(lineWidth: selected ? 2.6 : 1.4, lineCap: .round, lineJoin: .round, dash: [6, 4]))
            if r.routing == .drawn {
                for w in r.waypoints {
                    let c = vp.toView(w)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(cableColor(status[r.id])))
                }
            }
        }
    }

    /// IDF/MDF closets: a square tag with the kind.
    static func drawClosets(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, selectedId: String?, labels: Bool) {
        for c in floor.closets ?? [] {
            let p = vp.toView(c.position)
            let selected = c.id == selectedId
            let side: CGFloat = selected ? 18 : 14
            let rect = CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)
            let color = c.kind == .mdf ? Color(hex: "#B48CFF") : Color(hex: "#6FA8FF")
            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color))
            ctx.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 5),
                       with: .color(selected ? Theme.accent : color.opacity(0.6)), lineWidth: selected ? 2 : 1)
            let k = ctx.resolve(Text(c.kind.short).font(.system(size: 7, weight: .bold)).foregroundColor(Color(hex: "#0C0D10")))
            ctx.draw(k, at: p, anchor: .center)
            if labels {
                let t = ctx.resolve(Text(c.name).font(.system(size: 10, weight: .bold)).foregroundColor(color))
                let box = closetLabelBox(t, at: p, side: side)
                ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(paper.opacity(0.92)))
                ctx.draw(t, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
            }
        }
    }

    /// Where a closet's name sits: centred above its marker, on a small opaque tag.
    private static func closetLabelBox(_ t: GraphicsContext.ResolvedText, at p: CGPoint, side: CGFloat) -> CGRect {
        let sz = t.measure(in: CGSize(width: 300, height: 40))
        let w = sz.width + 8, h = sz.height + 4
        return CGRect(x: p.x - w / 2, y: p.y - side / 2 - 5 - h, width: w, height: h)
    }

    /// Screen space the closets use (marker and name tag), for room names to keep clear of.
    static func closetBoxes(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, selectedId: String?, labels: Bool) -> [CGRect] {
        (floor.closets ?? []).flatMap { c -> [CGRect] in
            let p = vp.toView(c.position)
            let side: CGFloat = c.id == selectedId ? 18 : 14
            var out = [CGRect(x: p.x - side / 2 - 4, y: p.y - side / 2 - 4, width: side + 8, height: side + 8)]
            if labels {
                let t = ctx.resolve(Text(c.name).font(.system(size: 10, weight: .bold)))
                out.append(closetLabelBox(t, at: p, side: side).insetBy(dx: -2, dy: -2))
            }
            return out
        }
    }

    /// Facing of aimed APs: a short arrow, or a beam wedge for directional models.
    static func drawOrientation(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, beamwidths: [String: Double]) {
        for ap in floor.accessPoints {
            guard let az = ap.azimuthDeg else { continue }
            let c = vp.toView(ap.position)
            let d = APOrientation.direction(azimuthDeg: az)
            // Screen y points down, plan y up.
            let dir = CGPoint(x: CGFloat(d.x), y: -CGFloat(d.y))
            if let bw = beamwidths[ap.id], bw < 180 {
                let r: CGFloat = max(34, min(90, CGFloat(6) * vp.scale))
                let a0 = Angle.radians(atan2(Double(dir.y), Double(dir.x))) - .degrees(bw / 2)
                var wedge = Path()
                wedge.move(to: c)
                wedge.addArc(center: c, radius: r, startAngle: a0, endAngle: a0 + .degrees(bw), clockwise: false)
                wedge.closeSubpath()
                ctx.fill(wedge, with: .radialGradient(Gradient(colors: [Theme.ap.opacity(0.35), Theme.ap.opacity(0.02)]),
                                                      center: c, startRadius: 0, endRadius: r))
                ctx.stroke(wedge, with: .color(Theme.ap.opacity(0.5)), lineWidth: 0.8)
            } else {
                let len: CGFloat = 22
                let tip = CGPoint(x: c.x + dir.x * len, y: c.y + dir.y * len)
                var a = Path(); a.move(to: CGPoint(x: c.x + dir.x * 10, y: c.y + dir.y * 10)); a.addLine(to: tip)
                let left = CGPoint(x: tip.x - dir.x * 6 - dir.y * 4, y: tip.y - dir.y * 6 + dir.x * 4)
                let right = CGPoint(x: tip.x - dir.x * 6 + dir.y * 4, y: tip.y - dir.y * 6 - dir.x * 4)
                a.move(to: left); a.addLine(to: tip); a.addLine(to: right)
                ctx.stroke(a, with: .color(Theme.ap), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }

    static func polygonPath(_ pts: [Vec2], _ vp: BlueprintViewport) -> Path {
        var p = Path()
        p.move(to: vp.toView(pts[0]))
        for q in pts.dropFirst() { p.addLine(to: vp.toView(q)) }
        p.closeSubpath()
        return p
    }

    static func drawGrid(_ ctx: inout GraphicsContext, size: CGSize, vp: BlueprintViewport) {
        let minor: Double = vp.scale >= 22 ? 1 : (vp.scale >= 6 ? 5 : 10)
        let major = minor * 5
        let tl = vp.toPlan(.zero), br = vp.toPlan(CGPoint(x: size.width, y: size.height))
        var minorPath = Path(), majorPath = Path()
        var x = floor(tl.x / minor) * minor
        while x <= br.x {
            let vx = vp.toView(Vec2(x, 0)).x
            let isMajor = abs(x.truncatingRemainder(dividingBy: major)) < 1e-6
            var path = isMajor ? majorPath : minorPath
            path.move(to: CGPoint(x: vx, y: 0)); path.addLine(to: CGPoint(x: vx, y: size.height))
            if isMajor { majorPath = path } else { minorPath = path }
            x += minor
        }
        var y = floor(br.y / minor) * minor
        while y <= tl.y {
            let vy = vp.toView(Vec2(0, y)).y
            let isMajor = abs(y.truncatingRemainder(dividingBy: major)) < 1e-6
            var path = isMajor ? majorPath : minorPath
            path.move(to: CGPoint(x: 0, y: vy)); path.addLine(to: CGPoint(x: size.width, y: vy))
            if isMajor { majorPath = path } else { minorPath = path }
            y += minor
        }
        ctx.stroke(minorPath, with: .color(.white.opacity(0.035)), lineWidth: 0.5)
        ctx.stroke(majorPath, with: .color(.white.opacity(0.075)), lineWidth: 0.8)
    }

    static func drawWalls(_ ctx: inout GraphicsContext, floor: Floor, library: MaterialLibrary, vp: BlueprintViewport, selectedId: String?) {
        // Selection glow first, underneath.
        if let sel = floor.walls.first(where: { $0.id == selectedId }) {
            var p = Path(); p.move(to: vp.toView(sel.start)); p.addLine(to: vp.toView(sel.end))
            let w = max(2, CGFloat(sel.thicknessM) * vp.scale) + 10
            ctx.stroke(p, with: .color(Theme.accent.opacity(0.28)), style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
        for w in floor.walls {
            let m = library.material(w.materialId)
            var p = Path(); p.move(to: vp.toView(w.start)); p.addLine(to: vp.toView(w.end))
            let width = max(1.8, CGFloat(w.thicknessM) * vp.scale)
            let color = w.id == selectedId ? Theme.accent : Color(hex: m.colorHex)
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .square))
            if w.materialSource != .confirmed {
                // Unconfirmed material: a dashed centre line.
                ctx.stroke(p, with: .color(paper.opacity(0.85)),
                           style: StrokeStyle(lineWidth: max(0.8, min(2, width * 0.3)), dash: [4, 4]))
            }
        }
    }

    static func drawOpenings(_ ctx: inout GraphicsContext, floor: Floor, library: MaterialLibrary, vp: BlueprintViewport, selectedId: String?) {
        for o in floor.openings {
            guard let w = floor.wall(o.wallId) else { continue }
            let d = w.segment.direction
            let n = d.perpendicular
            let c = w.start + d * o.offsetM
            let a = c - d * (o.widthM / 2), b = c + d * (o.widthM / 2)
            let thick = max(1.8, CGFloat(w.thicknessM) * vp.scale)
            let color = o.id == selectedId ? Theme.accent : Color(hex: library.material(o.materialId).colorHex)

            // Cut the wall.
            var cut = Path(); cut.move(to: vp.toView(a)); cut.addLine(to: vp.toView(b))
            ctx.stroke(cut, with: .color(paper), style: StrokeStyle(lineWidth: thick + 1.5, lineCap: .butt))

            switch o.kind {
            case .door:
                let leafEnd = a + n * o.widthM
                var leaf = Path(); leaf.move(to: vp.toView(a)); leaf.addLine(to: vp.toView(leafEnd))
                ctx.stroke(leaf, with: .color(color.opacity(0.95)), lineWidth: 1.6)
                // Swing arc from the open leaf back to the far jamb.
                var arc = Path()
                let steps = 16
                for i in 0...steps {
                    let t = Double(i) / Double(steps) * Double.pi / 2
                    let p = a + (n * cos(t) + d * sin(t)) * o.widthM
                    if i == 0 { arc.move(to: vp.toView(p)) } else { arc.addLine(to: vp.toView(p)) }
                }
                ctx.stroke(arc, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            case .window:
                let off = n * (w.thicknessM / 2)
                for s in [-1.0, 0.0, 1.0] {
                    var p = Path(); p.move(to: vp.toView(a + off * s)); p.addLine(to: vp.toView(b + off * s))
                    ctx.stroke(p, with: .color(color.opacity(s == 0 ? 0.6 : 1)), lineWidth: s == 0 ? 0.8 : 1.4)
                }
            case .opening:
                let off = n * (w.thicknessM / 2 + 0.05)
                for e in [a, b] {
                    var p = Path(); p.move(to: vp.toView(e - off)); p.addLine(to: vp.toView(e + off))
                    ctx.stroke(p, with: .color(Theme.textDim), lineWidth: 1.2)
                }
            }
        }
    }

    /// Draws wall-length tags and returns their on-screen boxes, so room labels can avoid them.
    @discardableResult
    static func drawDimensions(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport) -> (boxes: [CGRect], lines: [(CGPoint, CGPoint)]) {
        var boxes: [CGRect] = []
        var lines: [(CGPoint, CGPoint)] = []
        let centre = polygonCentroid(floor.walls.flatMap { [$0.start, $0.end] })
        for w in floor.walls {
            let screenLen = CGFloat(w.length) * vp.scale
            guard screenLen > 74 else { continue }
            let d = w.segment.direction
            var n = d.perpendicular
            // Put the dimension on the side facing away from the floor's centre.
            if (w.segment.midpoint - centre).dot(n) < 0 { n = n * -1 }
            let gap = (w.thicknessM / 2) + Double(14 / vp.scale)
            let a = w.start + n * gap, b = w.end + n * gap
            let va = vp.toView(a), vb = vp.toView(b)

            var line = Path(); line.move(to: va); line.addLine(to: vb)
            let tick = n * Double(4 / vp.scale)
            for e in [a, b] {
                line.move(to: vp.toView(e - tick)); line.addLine(to: vp.toView(e + tick))
            }
            ctx.stroke(line, with: .color(Theme.accent.opacity(0.45)), lineWidth: 0.8)
            lines.append((va, vb))

            var angle = atan2(Double(vb.y - va.y), Double(vb.x - va.x))
            if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
            let mid = CGPoint(x: (va.x + vb.x) / 2, y: (va.y + vb.y) / 2)
            let label = Text(DisplayUnits.length(w.length))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundColor(Theme.accent)
            var layer = ctx
            layer.translateBy(x: mid.x, y: mid.y)
            layer.rotate(by: .radians(angle))
            let resolved = layer.resolve(label)
            let sz = resolved.measure(in: CGSize(width: 200, height: 40))
            let bgRect = CGRect(x: -sz.width / 2 - 4, y: -sz.height / 2 - 1, width: sz.width + 8, height: sz.height + 2)
            layer.fill(Path(roundedRect: bgRect, cornerRadius: 4), with: .color(paper))
            layer.draw(resolved, at: .zero, anchor: .center)
            // Axis-aligned box around the rotated tag.
            let cs = abs(CGFloat(cos(angle))), sn = abs(CGFloat(sin(angle)))
            let bw = bgRect.width * cs + bgRect.height * sn, bh = bgRect.width * sn + bgRect.height * cs
            boxes.append(CGRect(x: mid.x - bw / 2, y: mid.y - bh / 2, width: bw, height: bh))
        }
        return (boxes, lines)
    }

    /// True when segment a-b touches the rectangle.
    static func segment(_ a: CGPoint, _ b: CGPoint, hits r: CGRect) -> Bool {
        if r.contains(a) || r.contains(b) { return true }
        let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        return (0..<4).contains { segmentsCross(a, b, c[$0], c[($0 + 1) % 4]) }
    }

    static func segmentsCross(_ p1: CGPoint, _ p2: CGPoint, _ q1: CGPoint, _ q2: CGPoint) -> Bool {
        func cross(_ o: CGPoint, _ p: CGPoint, _ q: CGPoint) -> CGFloat { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
        let d1 = cross(q1, q2, p1), d2 = cross(q1, q2, p2), d3 = cross(p1, p2, q1), d4 = cross(p1, p2, q2)
        return (d1 > 0) != (d2 > 0) && (d3 > 0) != (d4 > 0)
    }

    static func apDotBox(_ c: CGPoint) -> CGRect { CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22) }

    static func apBadgeText(_ ctx: inout GraphicsContext, _ name: String) -> GraphicsContext.ResolvedText {
        ctx.resolve(Text(name).font(.system(size: 10, weight: .bold)).foregroundColor(Color(hex: "#0C0D10")))
    }

    /// Picks each AP's name-badge spot: next to the dot if clear, else further out (with a leader line).
    /// `avoid` must stay clear (tags, dots, other badges); `prefer` is avoided when some option allows it (objects).
    static func layoutAPBadges(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, avoid: [CGRect],
                               prefer: [CGRect] = []) -> [String: CGRect] {
        var taken = avoid
        var out: [String: CGRect] = [:]
        for ap in floor.accessPoints {
            let c = vp.toView(ap.position)
            let sz = apBadgeText(&ctx, ap.name).measure(in: CGSize(width: 200, height: 30))
            let pw = sz.width + 14, ph = sz.height + 6
            let own = apDotBox(c)
            let pick = BadgePlacement.pick(around: c, width: pw, height: ph,
                                           hard: taken.filter { $0 != own }, soft: prefer)
            out[ap.id] = pick
            taken.append(pick)
        }
        return out
    }

    /// Room name and area. Tries inside the room (name + area, then name only), then a callout
    /// outside the room with a leader line. A name is never dropped.
    static func drawRoomLabels(_ ctx: inout GraphicsContext, size: CGSize, floor: Floor, vp: BlueprintViewport,
                               avoid: [CGRect] = [], lines: [(CGPoint, CGPoint)] = [], reserved: [CGRect] = [],
                               objects: [CGRect] = []) {
        var taken = avoid + reserved
        let canvas = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
        for r in floor.rooms where r.polygon.count >= 3 && !r.name.isEmpty {
            guard let b = Bounds2D(points: r.polygon) else { continue }
            let w = CGFloat(b.width) * vp.scale, h = CGFloat(b.height) * vp.scale
            guard w > 20, h > 14 else { continue }
            let c = vp.toView(polygonCentroid(r.polygon))
            let p0 = vp.toView(b.min), p1 = vp.toView(b.max)
            let roomBox = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
            let inner = roomBox.insetBy(dx: 4, dy: 4)

            let upper = r.name.uppercased()
            let words = upper.split(separator: " ")
            let twoLines: String? = words.count > 1
                ? words[0..<(words.count + 1) / 2].joined(separator: " ") + "\n" + words[((words.count + 1) / 2)...].joined(separator: " ")
                : nil
            func label(_ s: String, _ size: CGFloat) -> GraphicsContext.ResolvedText {
                ctx.resolve(Text(s).font(.system(size: size, weight: .bold)).tracking(size * 0.1).foregroundColor(Theme.textDim))
            }
            var fonts: [(String, CGFloat)] = [(upper, 10)]
            if let t = twoLines { fonts.append((t, 10)) }
            fonts.append((upper, 8))
            if let t = twoLines { fonts.append((t, 8)) }
            let area = ctx.resolve(Text(DisplayUnits.area(abs(polygonArea(r.polygon))))
                .font(.system(size: 10, weight: .medium)).foregroundColor(Theme.textFaint))
            let areaSz = area.measure(in: CGSize(width: 300, height: 40))

            func blockSize(_ sz: CGSize, _ withArea: Bool) -> CGSize {
                CGSize(width: max(sz.width, withArea ? areaSz.width : 0) + 6,
                       height: sz.height + (withArea ? areaSz.height + 2 : 0) + 4)
            }
            func clear(_ box: CGRect) -> Bool { !taken.contains { $0.intersects(box) } }

            // Inside spots: centroid first, then shifts across the room, nearest first.
            var spots: [CGPoint] = []
            let steps: [CGFloat] = [0, -0.08, 0.08, -0.16, 0.16, -0.24, 0.24, -0.32, 0.32, -0.4, 0.4]
            for fx in steps { for fy in steps { spots.append(CGPoint(x: c.x + fx * w, y: c.y + fy * h)) } }
            spots.sort { hypot($0.x - c.x, $0.y - c.y) < hypot($1.x - c.x, $1.y - c.y) }

            var placed: (GraphicsContext.ResolvedText, CGSize, CGRect, Bool)?
            inside: for withArea in [true, false] {
                for (s, fs) in fonts {
                    let t = label(s, fs)
                    let sz = t.measure(in: CGSize(width: 1000, height: 100))
                    let bs = blockSize(sz, withArea)
                    guard bs.width <= inner.width, bs.height <= inner.height else { continue }
                    for p in spots {
                        let box = CGRect(x: p.x - bs.width / 2, y: p.y - bs.height / 2, width: bs.width, height: bs.height)
                        guard inner.contains(box), pointInPolygon(vp.toPlan(p), r.polygon), clear(box) else { continue }
                        placed = (t, sz, box, withArea); break inside
                    }
                }
            }

            var callout = false
            if placed == nil {
                // Callout outside the room: name over area on a dark tag, leader line to the room centre.
                let t = label(upper, 10)
                let sz = t.measure(in: CGSize(width: 1000, height: 100))
                let bs = blockSize(sz, true)
                var centres: [CGPoint] = []
                for g in [14, 40, 70] as [CGFloat] {
                    let up = roomBox.minY - g - bs.height / 2, down = roomBox.maxY + g + bs.height / 2
                    let right = roomBox.maxX + g + bs.width / 2, left = roomBox.minX - g - bs.width / 2
                    centres += [CGPoint(x: roomBox.midX, y: up), CGPoint(x: roomBox.midX, y: down),
                                CGPoint(x: right, y: roomBox.midY), CGPoint(x: left, y: roomBox.midY),
                                CGPoint(x: right, y: up), CGPoint(x: left, y: up), CGPoint(x: right, y: down), CGPoint(x: left, y: down)]
                    // Sideways shifts above and below, so neighbouring rooms' tags can sit side by side.
                    for dx in [-0.6, 0.6, -1.2, 1.2] as [CGFloat] {
                        centres += [CGPoint(x: roomBox.midX + dx * bs.width, y: up), CGPoint(x: roomBox.midX + dx * bs.width, y: down)]
                    }
                }
                // Score each spot: controls' safe area is a hard no; overlaps, dimension lines under the
                // tag and dimension lines crossed by the leader each cost one. Lowest score wins, in order.
                var best: (CGRect, Int)?
                for p in centres {
                    let box = CGRect(x: p.x - bs.width / 2, y: p.y - bs.height / 2, width: bs.width, height: bs.height)
                    guard canvas.contains(box), !reserved.contains(where: { $0.intersects(box) }) else { continue }
                    let from = CGPoint(x: min(max(c.x, box.minX), box.maxX), y: min(max(c.y, box.minY), box.maxY))
                    // Covering another tag, badge or marker hides text, so it costs far more than a line underneath.
                    var score = taken.filter { $0.intersects(box.insetBy(dx: -2, dy: -2)) }.count * 10
                    score += lines.filter { segment($0.0, $0.1, hits: box) }.count
                    score += lines.filter { segmentsCross(from, c, $0.0, $0.1) }.count
                    score += objects.filter { $0.intersects(box) }.count
                    if best == nil || score < best!.1 { best = (box, score) }
                    if score == 0 { break }
                }
                if let box = best?.0 {
                    placed = (t, sz, box, true); callout = true
                } else {
                    // Last resort: smallest name at the centroid, even if it touches something.
                    let t8 = label(twoLines ?? upper, 8)
                    let s8 = t8.measure(in: CGSize(width: 1000, height: 100))
                    let bs8 = blockSize(s8, false)
                    placed = (t8, s8, CGRect(x: c.x - bs8.width / 2, y: c.y - bs8.height / 2, width: bs8.width, height: bs8.height), false)
                }
            }

            guard let (t, sz, box, withArea) = placed else { continue }
            taken.append(box)
            if callout {
                // Leader from the tag edge nearest the room to the room centre.
                let from = CGPoint(x: min(max(c.x, box.minX), box.maxX), y: min(max(c.y, box.minY), box.maxY))
                var leader = Path(); leader.move(to: from); leader.addLine(to: c)
                ctx.stroke(leader, with: .color(Theme.textFaint), lineWidth: 0.8)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(Theme.textDim))
                ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(paper.opacity(0.92)))
                ctx.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(Theme.textFaint.opacity(0.6)), lineWidth: 0.6)
            }
            let nameY = box.minY + 2 + sz.height / 2
            ctx.draw(t, at: CGPoint(x: box.midX, y: nameY), anchor: .center)
            if withArea {
                ctx.draw(area, at: CGPoint(x: box.midX, y: nameY + sz.height / 2 + 2 + areaSz.height / 2), anchor: .center)
            }
        }
    }

    static func drawAPs(_ ctx: inout GraphicsContext, floor: Floor, vp: BlueprintViewport, selectedId: String?, labels: Bool,
                        badges: [String: CGRect] = [:]) {
        for ap in floor.accessPoints {
            let c = vp.toView(ap.position)
            let selected = ap.id == selectedId
            let glow: CGFloat = selected ? 22 : 16
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - glow, y: c.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [Theme.ap.opacity(0.3), Theme.ap.opacity(0)]),
                                           center: c, startRadius: 0, endRadius: glow))
            let r: CGFloat = selected ? 8 : 6
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(Theme.ap))
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(selected ? Theme.accent : Theme.ap.opacity(0.6)),
                       lineWidth: selected ? 2 : 1.2)
            if labels {
                let t = apBadgeText(&ctx, ap.name)
                let sz = t.measure(in: CGSize(width: 200, height: 30))
                let pill = badges[ap.id] ?? CGRect(x: c.x - sz.width / 2 - 7, y: c.y + 13, width: sz.width + 14, height: sz.height + 6)
                if BadgePlacement.needsLeader(pill, dot: c) {
                    let to = CGPoint(x: min(max(c.x, pill.minX), pill.maxX), y: min(max(c.y, pill.minY), pill.maxY))
                    var leader = Path(); leader.move(to: c); leader.addLine(to: to)
                    ctx.stroke(leader, with: .color(Theme.ap.opacity(0.8)), lineWidth: 1)
                }
                ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(Theme.ap))
                ctx.draw(t, at: CGPoint(x: pill.midX, y: pill.midY), anchor: .center)
            }
        }
    }
}

// MARK: Interactive canvas

struct BlueprintCanvas: View {
    let floor: Floor
    let library: MaterialLibrary
    var selectedId: String? = nil
    @Binding var layers: BlueprintLayers
    var showsControls = true
    var showsMinimap = true
    var onTapWall: (String) -> Void = { _ in }
    var onTapAP: (String) -> Void = { _ in }
    var onTapEmpty: ((Vec2) -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    /// The floor's imported blueprint image, if any (drawn under the plan once scaled or aligned).
    var underlayImage: UIImage? = nil
    /// Length status per cable run id, for colouring routes.
    var cableStatus: [String: CableStatus] = [:]
    /// Beamwidth per AP id for directional models (drawn as a wedge).
    var beamwidths: [String: Double] = [:]
    /// Drawn on top of the plan.
    var overlay: BlueprintOverlay? = nil
    /// Fit to these bounds instead of the floor's (two plans side by side share one frame).
    var fitBounds: Bounds2D? = nil
    var onTapCloset: ((String) -> Void)? = nil
    /// While drawing (a tray, a route, a placement), every tap is a plan point, even on an AP or closet.
    var tapsGoToPlan = false
    /// Floors above and below, moved into this floor's frame (shown when the ghost layer is on).
    var ghosts: [Floor] = []
    /// Tap on an IT or IoT device marker.
    var onTapDevice: ((String) -> Void)? = nil

    @State private var vp = BlueprintViewport()
    @State private var size: CGSize = .zero
    @State private var fitted = false
    @State private var pinchStart: BlueprintViewport?
    @State private var dragStart: CGPoint?

    private var bounds: Bounds2D {
        if let fitBounds { return fitBounds }
        let under = floor.hasGeometry ? [] : (floor.underlay?.targetPolygon ?? [])
        return Bounds2D(points: floor.allPoints + under) ?? Bounds2D(points: [Vec2(0, 0), Vec2(10, 8)])!
    }

    private var fitViewport: BlueprintViewport { BlueprintViewport.fit(bounds, in: size) }

    /// The plan is a drawing: it stays dark in light mode too.
    var body: some View { canvasBody.environment(\.colorScheme, .dark) }

    @ViewBuilder private var canvasBody: some View {
        GeometryReader { geo in
            Canvas { ctx, sz in
                BlueprintRenderer.draw(&ctx, size: sz, floor: floor, library: library, vp: vp,
                                       layers: layers, selectedId: selectedId, reserved: reservedAreas(sz),
                                       underlayImage: underlayImage.map { Image(uiImage: $0) },
                                       cableStatus: cableStatus, beamwidths: beamwidths, overlay: overlay, ghosts: ghosts)
            }
            .contentShape(Rectangle())
            .gesture(SimultaneousGesture(magnify, pan))
            .gesture(taps)
            .onAppear { size = geo.size; fitIfNeeded(force: true) }
            .onChange(of: geo.size) { _, s in size = s; fitIfNeeded(force: !fitted) }
            .overlay(alignment: .topTrailing) { if showsControls { controls } }
            .overlay(alignment: .bottomLeading) { if showsControls { scaleBar } }
            .overlay(alignment: .bottomTrailing) { if showsMinimap && showsControls && size.width > 260 { minimap.padding(12) } }
            .overlay(alignment: .topLeading) { if layers.legend { legend.padding(12) } }
        }
        .background(BlueprintRenderer.paper)
    }

    // MARK: Gestures

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = vp }
                guard let base = pinchStart else { return }
                let newScale = clampScale(base.scale * v.magnification)
                let anchor = v.startLocation
                let p = base.toPlan(anchor)
                vp.scale = newScale
                vp.offset = CGPoint(x: anchor.x - CGFloat(p.x) * newScale, y: anchor.y + CGFloat(p.y) * newScale)
                fitted = true
            }
            .onEnded { _ in pinchStart = nil; Haptics.select() }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if dragStart == nil { dragStart = vp.offset }
                guard let s = dragStart else { return }
                vp.offset = CGPoint(x: s.x + v.translation.width, y: s.y + v.translation.height)
            }
            .onEnded { v in
                dragStart = nil
                // A little inertia from the predicted end of the drag.
                let dx = (v.predictedEndTranslation.width - v.translation.width) * 0.35
                let dy = (v.predictedEndTranslation.height - v.translation.height) * 0.35
                withAnimation(.interpolatingSpring(stiffness: 120, damping: 20)) {
                    vp.offset = CGPoint(x: vp.offset.x + dx, y: vp.offset.y + dy)
                }
            }
    }

    private var taps: some Gesture {
        ExclusiveGesture(SpatialTapGesture(count: 2), SpatialTapGesture(count: 1))
            .onEnded { value in
                switch value {
                case .first(let e): zoom(by: 2, at: e.location)
                case .second(let e): handleTap(at: e.location)
                }
            }
    }

    private func clampScale(_ s: CGFloat) -> CGFloat {
        let fit = fitViewport.scale
        return min(max(s, fit * 0.5), 400)
    }

    private func zoom(by factor: CGFloat, at anchor: CGPoint) {
        let p = vp.toPlan(anchor)
        let newScale = clampScale(vp.scale * factor)
        Haptics.tap()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            vp.scale = newScale
            vp.offset = CGPoint(x: anchor.x - CGFloat(p.x) * newScale, y: anchor.y + CGFloat(p.y) * newScale)
        }
    }

    private func fitIfNeeded(force: Bool) {
        guard size.width > 0, size.height > 0, force else { return }
        vp = fitViewport
        fitted = true
    }

    private func handleTap(at v: CGPoint) {
        let p = vp.toPlan(v)
        let metresPerPoint = 1 / Double(vp.scale)
        if tapsGoToPlan, let onTapEmpty { Haptics.tap(); onTapEmpty(p); return }
        if let ap = floor.accessPoints.min(by: { $0.position.distance(to: p) < $1.position.distance(to: p) }),
           ap.position.distance(to: p) < 24 * metresPerPoint {
            Haptics.select(); onTapAP(ap.id); return
        }
        if let onTapCloset, layers.infrastructure,
           let c = (floor.closets ?? []).min(by: { $0.position.distance(to: p) < $1.position.distance(to: p) }),
           c.position.distance(to: p) < 24 * metresPerPoint {
            Haptics.select(); onTapCloset(c.id); return
        }
        if let onTapDevice,
           let d = layers.shownDevices(floor).min(by: { $0.position.distance(to: p) < $1.position.distance(to: p) }),
           d.position.distance(to: p) < 20 * metresPerPoint {
            Haptics.select(); onTapDevice(d.id); return
        }
        if let onTapEmpty { Haptics.tap(); onTapEmpty(p); return }
        if let w = floor.walls.min(by: { $0.segment.distance(to: p) < $1.segment.distance(to: p) }),
           w.segment.distance(to: p) < max(0.12, 18 * metresPerPoint) {
            Haptics.select(); onTapWall(w.id)
        }
    }

    // MARK: Overlays

    /// Where the floating overlays sit, so callouts stay clear of them (sizes match the views below).
    private func reservedAreas(_ sz: CGSize) -> [CGRect] {
        var out: [CGRect] = []
        if showsControls {
            let buttons: CGFloat = onExpand == nil ? 4 : 5
            out.append(CGRect(x: sz.width - 38 - 24 - 6, y: 0, width: 38 + 24 + 6, height: buttons * 38 + (buttons - 1) * 10 + 24 + 6))
            out.append(CGRect(x: 0, y: sz.height - 80, width: 170, height: 80))   // scale bar
            if showsMinimap && sz.width > 260 { out.append(CGRect(x: sz.width - 116 - 30, y: sz.height - 84 - 30, width: 146, height: 114)) }
        }
        if layers.legend { out.append(CGRect(x: 0, y: 0, width: 244, height: 220)) }
        return out
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let onExpand {
                roundButton("arrow.up.left.and.arrow.down.right") { onExpand() }
            }
            roundButton("scope") {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { vp = fitViewport }
            }
            Menu {
                Toggle("Walls", isOn: $layers.walls)
                Toggle("Doors & windows", isOn: $layers.openings)
                Toggle("Access points", isOn: $layers.aps)
                if floor.accessPoints.contains(where: { $0.status == .planned }) { Toggle("Planned APs", isOn: $layers.plannedAPs) }
                Toggle("Rooms", isOn: $layers.rooms)
                Toggle("Objects", isOn: $layers.obstacles)
                Menu("Object types") {
                    ForEach(ObjectGroup.allCases) { g in
                        Toggle(g.title, isOn: Binding(get: { !layers.hiddenGroups.contains(g) },
                                                      set: { on in if on { layers.hiddenGroups.remove(g) } else { layers.hiddenGroups.insert(g) } }))
                    }
                }
                if floor.underlay?.transform != nil {
                    if floor.hasGeometry {
                        Toggle("Blueprint under the scan", isOn: $layers.underlayOverScan)
                    } else {
                        Toggle("Blueprint underlay", isOn: $layers.underlay)
                    }
                }
                if floor.coverage != nil { Toggle("Scan coverage", isOn: $layers.coverage) }
                Toggle("Dimensions", isOn: $layers.dimensions)
                Toggle("Labels", isOn: $layers.labels)
                Toggle("Grid", isOn: $layers.grid)
                Toggle("AP range rings (5/10/15 m)", isOn: $layers.rings)
                Toggle("AP facing", isOn: $layers.orientation)
                if !(floor.closets ?? []).isEmpty || !(floor.cableRuns ?? []).isEmpty {
                    Toggle("Closets and cables", isOn: $layers.infrastructure)
                    if !(floor.trays ?? []).isEmpty { Toggle("Cable trays", isOn: $layers.trays) }
                }
                if !(floor.zones ?? []).isEmpty { Toggle("No-AP and mounting zones", isOn: $layers.zones) }
                if !floor.activeDevices.isEmpty {
                    Toggle("IT & IoT devices", isOn: $layers.devices)
                    Toggle("Devices not yet reviewed", isOn: $layers.unconfirmedDevices)
                    Menu("Device types") {
                        ForEach(DeviceFamily.allCases) { g in
                            Toggle(g.title, isOn: Binding(get: { !layers.hiddenDeviceFamilies.contains(g) },
                                                          set: { on in if on { layers.hiddenDeviceFamilies.remove(g) } else { layers.hiddenDeviceFamilies.insert(g) } }))
                        }
                    }
                }
                Button {
                    AppSettingsStore.shared.settings.views = layers.applied(to: AppSettingsStore.shared.settings.views)
                    Haptics.success()
                } label: {
                    Label("Save these layers as the 2D default", systemImage: "square.and.arrow.down")
                }
                if !ghosts.isEmpty { Toggle("Floors above and below", isOn: $layers.ghostFloors) }
                Toggle("Material legend", isOn: $layers.legend)
            } label: {
                roundIcon("square.3.layers.3d")
            }
            roundButton("plus.magnifyingglass") { zoom(by: 1.6, at: CGPoint(x: size.width / 2, y: size.height / 2)) }
            roundButton("minus.magnifyingglass") { zoom(by: 1 / 1.6, at: CGPoint(x: size.width / 2, y: size.height / 2)) }
        }
        .padding(12)
    }

    private func roundButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { roundIcon(symbol) }
            .buttonStyle(TactileStyle(scale: 0.9))
    }

    private func roundIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(width: 38, height: 38)
            .background(Circle().fill(Theme.surfaceHigh.opacity(0.92)))
            .overlay(Circle().strokeBorder(Theme.hairline))
            .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
    }

    private var scaleBar: some View {
        let targetPts: CGFloat = 90
        let span = Double(targetPts / vp.scale) * 5
        // Imperial: a round number of feet, drawn at its length in metres.
        let imperial = DisplayUnits.system == .imperial
        let feet = imperial ? PlanDrawing.niceScaleLength(widthM: span * DisplayUnits.feetPerMetre) : 0
        let metres = imperial ? feet / DisplayUnits.feetPerMetre : PlanDrawing.niceScaleLength(widthM: span)
        let scaleLabel = imperial ? (feet < 1 ? "\(Int((feet * 12).rounded())) in" : "\(Int(feet)) ft") : PlanDrawing.formatMetres(metres)
        let width = CGFloat(metres) * vp.scale
        let zoomPct = Int((vp.scale / max(fitViewport.scale, 0.001)) * 100)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(scaleLabel).font(.system(size: 11, weight: .bold))
                Text("\(zoomPct)%").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint)
            }
            .foregroundStyle(Theme.text)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.text).frame(width: width, height: 2)
                HStack { Rectangle().frame(width: 2, height: 8); Spacer(minLength: 0); Rectangle().frame(width: 2, height: 8) }
                    .frame(width: width).foregroundStyle(Theme.text)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface.opacity(0.85)))
        .padding(12)
        .allowsHitTesting(false)
    }

    private var minimap: some View {
        let mapSize = CGSize(width: 116, height: 84)
        let mvp = BlueprintViewport.fit(bounds, in: mapSize, padding: 8)
        var miniLayers = BlueprintLayers()
        miniLayers.grid = false; miniLayers.dimensions = false; miniLayers.labels = false; miniLayers.obstacles = false
        return Canvas { ctx, sz in
            BlueprintRenderer.draw(&ctx, size: sz, floor: floor, library: library, vp: mvp,
                                   layers: miniLayers, selectedId: nil, compact: true)
            // Viewport rectangle.
            let tl = vp.toPlan(.zero), br = vp.toPlan(CGPoint(x: size.width, y: size.height))
            let a = mvp.toView(tl), b = mvp.toView(br)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(Theme.accent), lineWidth: 1.5)
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            // Centre the main view on the touched point.
            let p = mvp.toPlan(v.location)
            vp.offset = CGPoint(x: size.width / 2 - CGFloat(p.x) * vp.scale, y: size.height / 2 + CGFloat(p.y) * vp.scale)
        })
    }

    private var legend: some View {
        let ids = Array(Set(floor.walls.map { $0.materialId } + floor.openings.map { $0.materialId })).sorted()
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(ids.filter { $0 != "air" }, id: \.self) { id in
                let m = library.material(id)
                HStack(spacing: 8) {
                    Swatch(hex: m.colorHex, size: 10)
                    Text(m.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface.opacity(0.9)))
        .frame(maxWidth: 220, alignment: .leading)
        .allowsHitTesting(false)
    }
}

/// Non-interactive thumbnail for cards.
struct BlueprintThumbnail: View {
    let floor: Floor
    let library: MaterialLibrary

    /// The plan is a drawing: it stays dark in light mode too.
    var body: some View { thumbBody.environment(\.colorScheme, .dark) }

    @ViewBuilder private var thumbBody: some View {
        Canvas { ctx, sz in
            guard let b = Bounds2D(points: floor.allPoints) else {
                ctx.fill(Path(CGRect(origin: .zero, size: sz)), with: .color(BlueprintRenderer.paper))
                return
            }
            var layers = BlueprintLayers()
            layers.dimensions = false; layers.labels = false
            BlueprintRenderer.draw(&ctx, size: sz, floor: floor, library: library,
                                   vp: BlueprintViewport.fit(b, in: sz, padding: 12), layers: layers,
                                   selectedId: nil, compact: true)
        }
        .allowsHitTesting(false)
    }
}
