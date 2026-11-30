import SwiftUI

/// Interactive 2D floor plan. Draws the same PlanDrawing used for the PNG/SVG export.
/// Pinch to zoom, drag to pan, tap a wall or AP to inspect it.
struct PlanCanvasView: View {
    let floor: Floor
    let library: MaterialLibrary
    var selectedId: String?
    var onTapWall: (String) -> Void
    var onTapAP: (String) -> Void
    var onTapEmpty: ((Vec2) -> Void)?

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let drawing = PlanDrawing.build(floor: floor, library: library,
                                            style: PlanStyle(pxPerM: 50, marginM: 0.5, showLegend: false),
                                            selectedId: selectedId)
            let t = transform(for: drawing.mapping, in: geo.size)

            Canvas { ctx, _ in
                for p in drawing.primitives { draw(p, mapping: drawing.mapping, t: t, in: &ctx) }
            }
            .background(Color.white)
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    MagnificationGesture().updating($pinch) { v, s, _ in s = v }
                        .onEnded { v in zoom = min(8, max(0.5, zoom * v)) },
                    DragGesture(minimumDistance: 8).updating($drag) { v, s, _ in s = v.translation }
                        .onEnded { v in pan.width += v.translation.width; pan.height += v.translation.height }
                )
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { e in handleTap(at: e.location, drawing: drawing, t: t) }
            )
            .overlay(alignment: .topTrailing) {
                Button { zoom = 1; pan = .zero } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .padding(8)
                    .background(.ultraThinMaterial, in: Circle())
                    .padding(8)
            }
        }
    }

    // Image pixels -> view points: v = offset + px * scale
    struct ViewTransform { var scale: CGFloat; var offset: CGPoint }

    private func transform(for m: ImageMapping, in size: CGSize) -> ViewTransform {
        let fit = min(size.width / CGFloat(m.widthPx), size.height / CGFloat(m.heightPx))
        let s = fit * zoom * pinch
        let ox = (size.width - CGFloat(m.widthPx) * s) / 2 + pan.width + drag.width
        let oy = (size.height - CGFloat(m.heightPx) * s) / 2 + pan.height + drag.height
        return ViewTransform(scale: s, offset: CGPoint(x: ox, y: oy))
    }

    private func toView(_ p: Vec2, _ m: ImageMapping, _ t: ViewTransform) -> CGPoint {
        let q = m.toPixels(p)
        return CGPoint(x: t.offset.x + CGFloat(q.x) * t.scale, y: t.offset.y + CGFloat(q.y) * t.scale)
    }

    private func toPlan(_ v: CGPoint, _ m: ImageMapping, _ t: ViewTransform) -> Vec2 {
        let px = Double((v.x - t.offset.x) / t.scale), py = Double((v.y - t.offset.y) / t.scale)
        return Vec2((px - m.originPx.x) / m.pxPerM, (m.originPx.y - py) / m.pxPerM)
    }

    private func handleTap(at v: CGPoint, drawing: PlanDrawing, t: ViewTransform) {
        let p = toPlan(v, drawing.mapping, t)
        let metresPerPoint = 1 / (Double(t.scale) * drawing.mapping.pxPerM)
        if let ap = floor.accessPoints.min(by: { $0.position.distance(to: p) < $1.position.distance(to: p) }),
           ap.position.distance(to: p) < 22 * metresPerPoint {
            onTapAP(ap.id); return
        }
        if let onTapEmpty { onTapEmpty(p); return }
        if let w = floor.walls.min(by: { $0.segment.distance(to: p) < $1.segment.distance(to: p) }),
           w.segment.distance(to: p) < max(0.15, 16 * metresPerPoint) {
            onTapWall(w.id)
        }
    }

    private func draw(_ p: PlanPrimitive, mapping m: ImageMapping, t: ViewTransform, in ctx: inout GraphicsContext) {
        switch p {
        case let .polygon(points, fill, fillOpacity, stroke, strokeWidthPx):
            guard let first = points.first else { return }
            var path = Path()
            path.move(to: toView(first, m, t))
            for q in points.dropFirst() { path.addLine(to: toView(q, m, t)) }
            path.closeSubpath()
            ctx.fill(path, with: .color(Color(hex: fill).opacity(fillOpacity)))
            if let stroke { ctx.stroke(path, with: .color(Color(hex: stroke)), lineWidth: strokeWidthPx) }
        case let .line(a, b, color, widthM, minWidthPx, dashed):
            var path = Path()
            path.move(to: toView(a, m, t))
            path.addLine(to: toView(b, m, t))
            let w = max(CGFloat(minWidthPx), CGFloat(widthM * m.pxPerM) * t.scale)
            ctx.stroke(path, with: .color(Color(hex: color)),
                       style: StrokeStyle(lineWidth: w, lineCap: .butt, dash: dashed ? [6, 4] : []))
        case let .circle(center, radiusPx, fill, stroke, strokeWidthPx):
            let c = toView(center, m, t)
            let r = CGFloat(radiusPx)
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(Color(hex: fill)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(Color(hex: stroke)), lineWidth: strokeWidthPx)
        case let .text(at, text, sizePx, color, anchor, bold):
            let unit: UnitPoint = anchor == .start ? .bottomLeading : (anchor == .end ? .bottomTrailing : .bottom)
            let font = Font.system(size: sizePx, weight: bold ? .bold : .regular)
            ctx.draw(Text(text).font(font).foregroundColor(Color(hex: color)), at: toView(at, m, t), anchor: unit)
        }
    }
}
