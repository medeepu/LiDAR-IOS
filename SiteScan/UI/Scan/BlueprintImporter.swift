import SwiftUI
import UIKit
import PDFKit

/// Imports a blueprint (PDF page or image) into the project's assets as a PNG, and loads it back.
enum BlueprintImporter {
    /// Longest side of the stored image. Big enough to read room names, small enough to draw live.
    static let maxSide: CGFloat = 3000

    static func pdfPageCount(_ url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? 0 }

    /// Renders one PDF page (respecting its rotation) on white.
    static func renderPDF(_ url: URL, page index: Int) -> UIImage? {
        guard let doc = PDFDocument(url: url), let page = doc.page(at: max(0, min(index, doc.pageCount - 1))) else { return nil }
        let box = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0
        let w = rotated ? box.height : box.width, h = rotated ? box.width : box.height
        guard w > 0, h > 0 else { return nil }
        let s = maxSide / max(w, h)
        return page.thumbnail(of: CGSize(width: w * s, height: h * s), for: .mediaBox)
    }

    /// Redraws an image upright (applies EXIF orientation) at most maxSide pixels, scale 1.
    static func normalized(_ img: UIImage) -> UIImage {
        let s = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: (img.size.width * s).rounded(), height: (img.size.height * s).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Saves the image as the floor's underlay and returns it (scale and alignment start empty).
    @MainActor
    static func save(_ image: UIImage, source: String, name: String?, page: Int?,
                     store: ProjectStore, projectId: String, floorId: String) -> BlueprintUnderlay? {
        let img = normalized(image)
        guard let data = img.pngData() else { return nil }
        let file = "blueprint_\(floorId.prefix(8))_\(Int(Date().timeIntervalSince1970)).png"
        do { try data.write(to: store.assetURL(projectId: projectId, file: file)) } catch { return nil }
        let u = BlueprintUnderlay(imageFile: file, widthPx: Double(img.size.width), heightPx: Double(img.size.height),
                                  source: source, originalName: name, pageIndex: page)
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.underlay = u }
        UnderlayImageCache.shared.put(img, for: file)
        return u
    }

    /// Draws the demo layout as a "drawing" and imports it, with the scale already set from its
    /// 20 m width and the building outline traced. For the Simulator.
    @MainActor
    static func importDemoBlueprint(level: Int, store: ProjectStore, projectId: String, floorId: String) -> BlueprintUnderlay? {
        var style = PlanStyle()
        style.showRoomNames = false
        style.showRoomAreas = false
        style.showLegend = false
        style.showDimensions = false
        let drawing = PlanDrawing.build(floor: DemoSite.blueprintFloor(level: level), library: .defaults, style: style)
        guard let data = PNGRenderer.png(drawing), let img = UIImage(data: data) else { return nil }
        guard var u = save(img, source: "image", name: "Sample drawing (demo)", page: nil,
                           store: store, projectId: projectId, floorId: floorId) else { return nil }
        func px(_ p: Vec2) -> Vec2 { let q = drawing.mapping.toPixels(p); return Vec2(q.x, q.y) }
        u.setScale(a: px(Vec2(0, 0)), b: px(Vec2(20, 0)), distanceM: 20)
        u.outlinePx = [px(Vec2(0, 0)), px(Vec2(20, 0)), px(Vec2(20, 12)), px(Vec2(0, 12))]
        let saved = u
        store.updateFloor(projectId: projectId, floorId: floorId) { $0.underlay = saved }
        return u
    }

    @MainActor
    static func image(for u: BlueprintUnderlay?, store: ProjectStore, projectId: String) -> UIImage? {
        guard let u else { return nil }
        if let img = UnderlayImageCache.shared.get(u.imageFile) { return img }
        guard let img = UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: u.imageFile).path) else { return nil }
        UnderlayImageCache.shared.put(img, for: u.imageFile)
        return img
    }
}

/// Keeps decoded blueprint images in memory; they're drawn every frame.
final class UnderlayImageCache {
    static let shared = UnderlayImageCache()
    private let cache = NSCache<NSString, UIImage>()
    func get(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func put(_ img: UIImage, for key: String) { cache.setObject(img, forKey: key as NSString) }
}

/// A blueprint image fitted into the available space, with tappable pixel coordinates and markers.
struct FittedBlueprintImage: View {
    struct Marker: Hashable {
        var px: Vec2
        var label: String
        var color: Color
        var size: CGFloat = 18
    }

    let image: UIImage
    var markers: [Marker] = []
    /// Lines between pixel points (scale line, outline).
    var lines: [[Vec2]] = []
    var closedLines = false
    var onTap: ((Vec2) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let rect = fit(image.size, in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                Canvas { ctx, _ in
                    for line in lines where line.count >= 2 {
                        var p = Path()
                        p.move(to: view(line[0], rect))
                        for q in line.dropFirst() { p.addLine(to: view(q, rect)) }
                        if closedLines && line.count >= 3 { p.closeSubpath() }
                        ctx.stroke(p, with: .color(Theme.accentDeep), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                    for m in markers {
                        let c = view(m.px, rect)
                        let r = m.size / 2
                        let dot = CGRect(x: c.x - r, y: c.y - r, width: m.size, height: m.size)
                        ctx.fill(Path(ellipseIn: dot), with: .color(m.color))
                        ctx.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: m.size > 14 ? 2 : 1.2)
                        ctx.draw(Text(m.label).font(.system(size: m.size > 14 ? 10 : 8, weight: .heavy)).foregroundColor(.white), at: c)
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { loc in
                guard rect.contains(loc) else { return }
                let px = Vec2(Double((loc.x - rect.minX) / rect.width * image.size.width),
                              Double((loc.y - rect.minY) / rect.height * image.size.height))
                Haptics.select()
                onTap?(px)
            }
        }
    }

    private func fit(_ img: CGSize, in box: CGSize) -> CGRect {
        guard img.width > 0, img.height > 0 else { return .zero }
        let s = min(box.width / img.width, box.height / img.height)
        let w = img.width * s, h = img.height * s
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    private func view(_ px: Vec2, _ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(px.x) / image.size.width * rect.width,
                y: rect.minY + CGFloat(px.y) / image.size.height * rect.height)
    }
}
