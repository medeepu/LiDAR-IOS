import SwiftUI
import UIKit

/// Network icons (Core/DeviceIcons.swift) as images, drawn once per device type and size and
/// cached, so lists, the blueprint and the 3D model only blit a small bitmap.
/// Not actor-bound: the blueprint canvas draws from its own render closure. A lock guards the cache.
enum DeviceIconImages {
    private static var cache: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func image(_ c: DeviceCategory, pt: CGFloat) -> UIImage {
        let key = "\(c.rawValue)@\(Int(pt.rounded()))"
        lock.lock()
        defer { lock.unlock() }
        if let img = cache[key] { return img }
        let img = render(c, pt: pt, scale: 3)
        if cache.count > 200 { cache.removeAll() }
        cache[key] = img
        return img
    }

    /// Draws the badge in the family colour and the glyph in white.
    static func render(_ c: DeviceCategory, pt: CGFloat, scale: CGFloat) -> UIImage {
        let icon = DeviceIcon.icon(for: c)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: pt, height: pt), format: format).image { r in
            let ctx = r.cgContext
            let k = pt / CGFloat(DeviceIcon.grid)
            func p(_ v: Vec2) -> CGPoint { CGPoint(x: CGFloat(v.x) * k, y: CGFloat(v.y) * k) }
            func path(_ pts: [Vec2], closed: Bool) -> CGPath {
                let m = CGMutablePath()
                guard let first = pts.first else { return m }
                m.move(to: p(first))
                for q in pts.dropFirst() { m.addLine(to: p(q)) }
                if closed { m.closeSubpath() }
                return m
            }
            // Badge, with a thin darker rim so it reads on light and dark plans.
            let badge = path(icon.badge, closed: true)
            ctx.addPath(badge)
            ctx.setFillColor(UIColor(hex: c.family.colorHex).cgColor)
            ctx.fillPath()
            ctx.addPath(badge)
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.25).cgColor)
            ctx.setLineWidth(max(0.5, 0.6 * k))
            ctx.strokePath()

            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.setLineWidth(CGFloat(DeviceIcon.stroke) * k)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for s in icon.shapes {
                switch s {
                case .path(let pts, let closed, let filled):
                    ctx.addPath(path(pts, closed: closed || filled))
                    if filled { ctx.fillPath() } else { ctx.strokePath() }
                case .circle(let c, let r, let filled):
                    let rect = CGRect(x: CGFloat(c.x - r) * k, y: CGFloat(c.y - r) * k, width: CGFloat(2 * r) * k, height: CGFloat(2 * r) * k)
                    if filled { ctx.fillEllipse(in: rect) } else { ctx.strokeEllipse(in: rect) }
                }
            }
        }
    }
}

/// A device type's network icon.
struct DeviceIconView: View {
    let category: DeviceCategory
    var size: CGFloat = 28

    var body: some View {
        Image(uiImage: DeviceIconImages.image(category, pt: size))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityLabel(category.title)
    }
}
