import Foundation

enum SVGExporter {
    static func svg(_ drawing: PlanDrawing) -> String {
        let m = drawing.mapping
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(m.widthPx)" height="\(m.heightPx)" viewBox="0 0 \(m.widthPx) \(m.heightPx)" font-family="Helvetica, Arial, sans-serif">
        <!-- Plan scale: \(fmt(m.pxPerM)) px per metre. Plan origin (0,0) at pixel (\(fmt(m.originPx.x)), \(fmt(m.originPx.y))); plan y points up. -->
        <rect x="0" y="0" width="\(m.widthPx)" height="\(m.heightPx)" fill="#FFFFFF"/>

        """
        for p in drawing.primitives {
            switch p {
            case let .polygon(points, fill, fillOpacity, stroke, strokeWidthPx):
                let pts = points.map { let q = m.toPixels($0); return "\(fmt(q.x)),\(fmt(q.y))" }.joined(separator: " ")
                let strokeAttr = stroke.map { " stroke=\"\($0)\" stroke-width=\"\(fmt(strokeWidthPx))\"" } ?? ""
                out += "<polygon points=\"\(pts)\" fill=\"\(fill)\" fill-opacity=\"\(fmt(fillOpacity))\"\(strokeAttr)/>\n"
            case let .line(a, b, color, widthM, minWidthPx, dashed):
                let pa = m.toPixels(a), pb = m.toPixels(b)
                let w = max(minWidthPx, widthM * m.pxPerM)
                let dash = dashed ? " stroke-dasharray=\"6 4\"" : ""
                out += "<line x1=\"\(fmt(pa.x))\" y1=\"\(fmt(pa.y))\" x2=\"\(fmt(pb.x))\" y2=\"\(fmt(pb.y))\" stroke=\"\(color)\" stroke-width=\"\(fmt(w))\" stroke-linecap=\"butt\"\(dash)/>\n"
            case let .circle(center, radiusPx, fill, stroke, strokeWidthPx):
                let c = m.toPixels(center)
                out += "<circle cx=\"\(fmt(c.x))\" cy=\"\(fmt(c.y))\" r=\"\(fmt(radiusPx))\" fill=\"\(fill)\" stroke=\"\(stroke)\" stroke-width=\"\(fmt(strokeWidthPx))\"/>\n"
            case let .text(at, text, sizePx, color, anchor, bold):
                let q = m.toPixels(at)
                let weight = bold ? " font-weight=\"bold\"" : ""
                out += "<text x=\"\(fmt(q.x))\" y=\"\(fmt(q.y))\" font-size=\"\(fmt(sizePx))\" fill=\"\(color)\" text-anchor=\"\(anchor.rawValue)\"\(weight)>\(escape(text))</text>\n"
            }
        }
        out += "</svg>\n"
        return out
    }

    static func fmt(_ v: Double) -> String { String(format: "%.1f", v) }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
