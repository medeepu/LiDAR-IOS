import UIKit

/// Renders a PlanDrawing to a PNG at exactly mapping.pxPerM pixels per metre,
/// so an NMS can be told the scale (or calibrate it from the scale bar).
enum PNGRenderer {
    static func png(_ drawing: PlanDrawing) -> Data? {
        let m = drawing.mapping
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: m.widthPx, height: m.heightPx), format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: m.widthPx, height: m.heightPx))
            for p in drawing.primitives { draw(p, mapping: m, in: cg) }
        }
        return image.pngData()
    }

    static func point(_ p: Vec2, _ m: ImageMapping) -> CGPoint {
        let q = m.toPixels(p)
        return CGPoint(x: q.x, y: q.y)
    }

    static func draw(_ p: PlanPrimitive, mapping m: ImageMapping, in cg: CGContext) {
        switch p {
        case let .polygon(points, fill, fillOpacity, stroke, strokeWidthPx):
            guard let first = points.first else { return }
            cg.beginPath()
            cg.move(to: point(first, m))
            for q in points.dropFirst() { cg.addLine(to: point(q, m)) }
            cg.closePath()
            cg.setFillColor(UIColor(hex: fill, alpha: fillOpacity).cgColor)
            if let stroke {
                cg.setStrokeColor(UIColor(hex: stroke).cgColor)
                cg.setLineWidth(strokeWidthPx)
                cg.drawPath(using: .fillStroke)
            } else {
                cg.fillPath()
            }
        case let .line(a, b, color, widthM, minWidthPx, dashed):
            cg.beginPath()
            cg.move(to: point(a, m))
            cg.addLine(to: point(b, m))
            cg.setStrokeColor(UIColor(hex: color).cgColor)
            cg.setLineWidth(max(minWidthPx, widthM * m.pxPerM))
            cg.setLineCap(.butt)
            cg.setLineDash(phase: 0, lengths: dashed ? [6, 4] : [])
            cg.strokePath()
            cg.setLineDash(phase: 0, lengths: [])
        case let .circle(center, radiusPx, fill, stroke, strokeWidthPx):
            let c = point(center, m)
            let rect = CGRect(x: c.x - radiusPx, y: c.y - radiusPx, width: radiusPx * 2, height: radiusPx * 2)
            cg.setFillColor(UIColor(hex: fill).cgColor)
            cg.setStrokeColor(UIColor(hex: stroke).cgColor)
            cg.setLineWidth(strokeWidthPx)
            cg.addEllipse(in: rect)
            cg.drawPath(using: .fillStroke)
        case let .text(at, text, sizePx, color, anchor, bold):
            let font = bold ? UIFont.boldSystemFont(ofSize: sizePx) : UIFont.systemFont(ofSize: sizePx)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(hex: color)]
            let s = text as NSString
            let size = s.size(withAttributes: attrs)
            var o = point(at, m)
            switch anchor {
            case .start: break
            case .middle: o.x -= size.width / 2
            case .end: o.x -= size.width
            }
            o.y -= font.ascender // SVG text y is the baseline
            UIGraphicsPushContext(cg)
            s.draw(at: o, withAttributes: attrs)
            UIGraphicsPopContext()
        }
    }
}
