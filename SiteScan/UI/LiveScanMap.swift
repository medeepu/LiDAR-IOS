import SwiftUI
import UIKit

/// Top-down live map for scanning: finished rooms in soft grey with the stitched outline,
/// the room being scanned coloured by RoomPlan confidence (green high, amber medium, red low),
/// doors and windows, red pulsing dots at open wall ends (gaps to scan), and the camera.
struct LiveScanMap: View {
    struct Segment: Hashable {
        var a: Vec2
        var b: Vec2
        var kind: OpeningKind
    }

    var finished: [Wall]
    var live: [Wall]
    var openings: [Segment] = []
    var openEnds: [Vec2] = []
    var outline: [Vec2] = []
    var camera: ScanCoach.CameraPose? = nil
    /// LiDAR coverage cells (red, amber, green).
    var coverage: CoverageGrid? = nil
    /// Objects seen so far (RoomPlan boxes or traced outlines), already filtered.
    var objects: [Obstacle] = []
    /// Aligned blueprint drawn under everything.
    var underlay: BlueprintUnderlay? = nil
    var underlayImage: UIImage? = nil
    /// Draw newly detected walls as if sketched by a pen (the large live-blueprint pane).
    var sketch = false
    /// Pulsing gap markers. Off when the phone is warm (a repeating animation keeps the display
    /// redrawing at full rate).
    var animated = true
    /// Extra points the view keeps in frame (the building or blueprint outline), so the map
    /// doesn't jump around while the first walls come in.
    var framePoints: [Vec2] = []
    /// Add rooms: rooms scanned in earlier sessions, drawn faintly (already in this session's
    /// coordinates), and the doorway the session starts from.
    var ghostWalls: [Wall] = []
    var ghostRooms: [[Vec2]] = []
    var ghostTarget: Vec2? = nil

    @State private var pulse = false
    @State private var firstSeen: [String: Date] = [:]

    private func nearGhostPoints(around c: Vec2) -> [Vec2] {
        var out: [Vec2] = []
        for w in ghostWalls {
            if w.start.distance(to: c) < 8 { out.append(w.start) }
            if w.end.distance(to: c) < 8 { out.append(w.end) }
        }
        return out
    }

    private var aligned: Bool { underlay?.isAligned == true && underlayImage != nil }

    var body: some View {
        GeometryReader { geo in
            // Earlier rooms near the camera stay in view (not the whole floor, which would shrink the map).
            let here = camera?.position ?? ghostTarget
            let nearGhost = here.map { nearGhostPoints(around: $0) } ?? []
            let pts = (finished + live).flatMap { [$0.start, $0.end] } + (camera.map { [$0.position] } ?? []) + outline
                + (aligned ? (underlay?.targetPolygon ?? []) : []) + framePoints + nearGhost + (ghostTarget.map { [$0] } ?? [])
            let fit = Fit(points: pts, size: geo.size)
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !sketching)) { tl in
                Canvas { ctx, _ in
                    if aligned, let img = underlayImage, let u = underlay {
                        drawUnderlay(&ctx, image: Image(uiImage: img), underlay: u, scale: fit.scale, offset: fit.offset, opacity: 0.5)
                    }
                    if !ghostWalls.isEmpty {
                        // One path each, limited to what is within 25 m of the camera.
                        let c = here
                        var rooms = Path()
                        for r in ghostRooms where r.count >= 3 && (c.map { r[0].distance(to: $0) < 30 } ?? true) {
                            rooms.move(to: fit.pt(r[0]))
                            for q in r.dropFirst() { rooms.addLine(to: fit.pt(q)) }
                            rooms.closeSubpath()
                        }
                        ctx.fill(rooms, with: .color(Color.white.opacity(0.05)))
                        var walls = Path()
                        for w in ghostWalls where c.map({ w.start.distance(to: $0) < 25 || w.end.distance(to: $0) < 25 }) ?? true {
                            walls.move(to: fit.pt(w.start)); walls.addLine(to: fit.pt(w.end))
                        }
                        ctx.stroke(walls, with: .color(Theme.textDim.opacity(0.4)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4]))
                        if let g = ghostTarget {
                            let p = fit.pt(g)
                            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(Theme.accent), lineWidth: 2)
                        }
                    }
                    if let cov = coverage {
                        let side = max(1, CGFloat(cov.cellM) * fit.scale)
                        var paths: [CoverageGrid.Quality: Path] = [:]
                        for cell in cov.cells() {
                            let c = fit.pt(cell.center)
                            paths[cell.quality, default: Path()].addRect(CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side))
                        }
                        for (q, p) in paths { ctx.fill(p, with: .color(Color(hex: CoverageGrid.hex(q)).opacity(0.35))) }
                    }
                    for o in objects where o.outline.count >= 3 {
                        var p = Path()
                        p.move(to: fit.pt(o.outline[0]))
                        for q in o.outline.dropFirst() { p.addLine(to: fit.pt(q)) }
                        p.closeSubpath()
                        ctx.fill(p, with: .color(.white.opacity(0.12)))
                        ctx.stroke(p, with: .color(.white.opacity(0.55)), lineWidth: 1)
                    }
                    // Grid every metre
                    if let b = fit.bounds {
                        var grid = Path()
                        var x = b.min.x.rounded(.down)
                        while x <= b.max.x { grid.move(to: fit.pt(Vec2(x, b.min.y))); grid.addLine(to: fit.pt(Vec2(x, b.max.y))); x += 1 }
                        var y = b.min.y.rounded(.down)
                        while y <= b.max.y { grid.move(to: fit.pt(Vec2(b.min.x, y))); grid.addLine(to: fit.pt(Vec2(b.max.x, y))); y += 1 }
                        ctx.stroke(grid, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
                    }
                    if outline.count >= 3 {
                        var p = Path()
                        p.move(to: fit.pt(outline[0]))
                        for q in outline.dropFirst() { p.addLine(to: fit.pt(q)) }
                        p.closeSubpath()
                        ctx.fill(p, with: .color(Theme.good.opacity(0.08)))
                        ctx.stroke(p, with: .color(Theme.good.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    for w in finished {
                        var p = Path(); p.move(to: fit.pt(w.start)); p.addLine(to: fit.pt(w.end))
                        ctx.stroke(p, with: .color(Theme.textDim.opacity(0.7)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                    for w in live {
                        // Sketch: a new wall is drawn from its start over 0.8 s, with a glowing pen tip.
                        let t = sketch ? min(1, max(0, tl.date.timeIntervalSince(firstSeen[w.id] ?? .distantPast) / 0.8)) : 1
                        let tip = w.start + (w.end - w.start) * t
                        var p = Path(); p.move(to: fit.pt(w.start)); p.addLine(to: fit.pt(tip))
                        let color = Color(hex: ScanCoverageColor.hex(for: w.detectionConfidence))
                        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: sketch ? 5 : 4, lineCap: .round))
                        if t < 1 {
                            let c = fit.pt(tip)
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(Theme.accent.opacity(0.3)))
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(Theme.accent))
                        }
                    }
                    for o in openings {
                        var p = Path(); p.move(to: fit.pt(o.a)); p.addLine(to: fit.pt(o.b))
                        let c: Color = o.kind == .window ? Color(hex: "#7FD8FF") : (o.kind == .door ? Theme.accent : .white)
                        ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: 6, lineCap: .butt))
                    }
                    if let cam = camera {
                        let c = fit.pt(cam.position)
                        // View cone
                        var cone = Path()
                        let r: CGFloat = 26, half = 0.5
                        cone.move(to: c)
                        cone.addLine(to: CGPoint(x: c.x + r * cos(-cam.heading - half), y: c.y + r * sin(-cam.heading - half)))
                        cone.addLine(to: CGPoint(x: c.x + r * cos(-cam.heading + half), y: c.y + r * sin(-cam.heading + half)))
                        cone.closeSubpath()
                        ctx.fill(cone, with: .color(Theme.accent.opacity(0.25)))
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Theme.accent))
                    }
                }
                }
                ForEach(Array(openEnds.enumerated()), id: \.offset) { _, e in
                    Circle().fill(Theme.bad).frame(width: 9, height: 9)
                        .overlay {
                            if animated {
                                Circle().stroke(Theme.bad.opacity(0.6), lineWidth: 2).scaleEffect(pulse ? 2.4 : 1).opacity(pulse ? 0 : 1)
                            } else {
                                Circle().stroke(Theme.bad.opacity(0.6), lineWidth: 2).scaleEffect(1.8)
                            }
                        }
                        .position(fit.pt(e))
                }
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { pulse = true }
            noteNewWalls()
        }
        .onChange(of: live.map(\.id)) { _, _ in noteNewWalls() }
    }

    /// True while some wall is still being drawn in.
    private var sketching: Bool {
        guard sketch else { return false }
        let now = Date()
        return live.contains { now.timeIntervalSince(firstSeen[$0.id] ?? now) < 0.9 }
    }

    private func noteNewWalls() {
        guard sketch else { return }
        let now = Date()
        // Ids restart with each room ("live0"...), so forget walls that are gone.
        let ids = Set(live.map(\.id))
        for k in firstSeen.keys where !ids.contains(k) { firstSeen[k] = nil }
        for w in live where firstSeen[w.id] == nil { firstSeen[w.id] = now }
    }

    /// Fits plan points into the view, y up.
    struct Fit {
        var bounds: Bounds2D?
        var scale: CGFloat = 20
        var offset: CGPoint = .zero

        init(points: [Vec2], size: CGSize) {
            guard var b = Bounds2D(points: points) else { return }
            // At least 6 m across so a first wall doesn't fill the screen.
            let minSpan = 6.0
            if b.width < minSpan { let c = (b.min.x + b.max.x) / 2; b.min.x = c - minSpan / 2; b.max.x = c + minSpan / 2 }
            if b.height < minSpan { let c = (b.min.y + b.max.y) / 2; b.min.y = c - minSpan / 2; b.max.y = c + minSpan / 2 }
            let pad: CGFloat = 16
            scale = min((size.width - 2 * pad) / CGFloat(b.width), (size.height - 2 * pad) / CGFloat(b.height))
            let cx = CGFloat((b.min.x + b.max.x) / 2), cy = CGFloat((b.min.y + b.max.y) / 2)
            offset = CGPoint(x: size.width / 2 - cx * scale, y: size.height / 2 + cy * scale)
            bounds = b
        }

        func pt(_ p: Vec2) -> CGPoint { CGPoint(x: offset.x + CGFloat(p.x) * scale, y: offset.y - CGFloat(p.y) * scale) }
    }
}

/// Checklist rows used by the scan HUD and the simulated scan.
struct ScanChecklistView: View {
    let items: [ScanCheckItem]
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 9) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: icon(item.state)).font(.system(size: 13, weight: .bold)).foregroundStyle(color(item.state))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        if !compact || item.state != .done {
                            Text(item.detail).font(.system(size: 11)).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func icon(_ s: ScanCheckItem.State) -> String {
        switch s { case .done: return "checkmark.circle.fill"; case .warn: return "exclamationmark.circle.fill"; case .todo: return "circle.dotted" }
    }

    private func color(_ s: ScanCheckItem.State) -> Color {
        switch s { case .done: return Theme.good; case .warn: return Theme.warn; case .todo: return Theme.textFaint }
    }
}

/// Small legend for the coverage colours.
struct CoverageLegend: View {
    var body: some View {
        HStack(spacing: 10) {
            dot(Theme.good, "Good")
            dot(Theme.warn, "Fair")
            dot(Theme.bad, "Rescan")
            dot(Theme.textDim, "Done rooms")
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(Theme.textDim)
    }

    private func dot(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 7, height: 7); Text(t) }
    }
}

#Preview("Live scan map") {
    let f = DemoSite.floor(level: 0, name: "G")
    let live = Array(f.walls.prefix(5)).enumerated().map { i, w -> Wall in
        var w = w; w.detectionConfidence = ["high", "medium", "low", "high", "high"][i]; return w
    }
    return LiveScanMap(finished: Array(f.walls.dropFirst(5)), live: live, openEnds: [Vec2(3, 3)],
                       outline: FloorOutlineBuilder.build(floor: f).polygon,
                       camera: .init(position: Vec2(5, 5), heading: 0.6))
        .frame(height: 300)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
}
