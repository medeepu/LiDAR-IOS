import Foundation

// An imported blueprint (PDF page or image) used as an underlay for a blueprint-assisted scan.
//
// Two steps place it on the floor:
//  1. Scale: the surveyor taps two points on the image and types the real distance between them
//     (or uses the drawing's scale bar). That gives metres per pixel.
//  2. Align: during the scan, the surveyor taps a point on the blueprint and marks the same spot
//     in AR, twice. Two pairs fix rotation, offset and (again) scale, so the blueprint lines up
//     with the LiDAR frame and the live map shows where you are on the drawing.
// Image pixels are x right, y down. Plan metres are x right, y up (see Vec2).

/// Image pixels -> plan metres: plan = t + s * R(theta) * (px.x, -px.y).
struct Similarity2D: Codable, Hashable {
    var scale: Double          // metres per pixel
    var rotation: Double       // radians
    var tx: Double
    var ty: Double

    static func scaleOnly(_ metresPerPixel: Double) -> Similarity2D {
        Similarity2D(scale: metresPerPixel, rotation: 0, tx: 0, ty: 0)
    }

    func apply(_ px: Vec2) -> Vec2 {
        let ux = px.x, uy = -px.y
        let c = cos(rotation), s = sin(rotation)
        return Vec2(tx + scale * (c * ux - s * uy), ty + scale * (s * ux + c * uy))
    }

    func inverse(_ p: Vec2) -> Vec2 {
        let dx = (p.x - tx) / scale, dy = (p.y - ty) / scale
        let c = cos(rotation), s = sin(rotation)
        // Undo the rotation, then flip y back to pixels.
        let ux = c * dx + s * dy, uy = -s * dx + c * dy
        return Vec2(ux, -uy)
    }

    /// The transform that maps image points a, b onto plan points pa, pb.
    static func fromPairs(imageA a: Vec2, imageB b: Vec2, planA pa: Vec2, planB pb: Vec2) -> Similarity2D? {
        let u = Vec2(b.x - a.x, -(b.y - a.y))            // image vector in y-up terms
        let v = pb - pa
        guard u.length > 1e-6, v.length > 1e-6 else { return nil }
        let s = v.length / u.length
        let theta = atan2(v.y, v.x) - atan2(u.y, u.x)
        var t = Similarity2D(scale: s, rotation: theta, tx: 0, ty: 0)
        let mapped = t.apply(a)
        t.tx = pa.x - mapped.x
        t.ty = pa.y - mapped.y
        return t
    }
}

struct BlueprintUnderlay: Codable, Hashable {
    /// Image file in the project's assets folder (PDF pages are rendered to PNG on import).
    var imageFile: String
    var widthPx: Double
    var heightPx: Double
    /// "pdf" or "image".
    var source: String
    var originalName: String?
    var pageIndex: Int?

    /// Metres per pixel from the scale step (nil until scaled).
    var metresPerPixel: Double?
    /// The two image points and the distance typed in for the scale step.
    var scaleA: Vec2?
    var scaleB: Vec2?
    var scaleDistanceM: Double?

    /// Placement on the floor once aligned in AR (or preset in the demo).
    var alignment: Similarity2D?
    /// Image points and plan points used for the alignment, kept for the record.
    var alignImagePoints: [Vec2]?
    var alignPlanPoints: [Vec2]?

    /// Optional building outline traced on the image (pixels). Coverage is measured inside it.
    var outlinePx: [Vec2]?
    var opacity: Double = 0.55

    var isScaled: Bool { metresPerPixel != nil || alignment != nil }
    var isAligned: Bool { alignment != nil }

    /// Pixel -> plan transform: the alignment if there is one, else scale only.
    var transform: Similarity2D? {
        alignment ?? metresPerPixel.map { Similarity2D.scaleOnly($0) }
    }

    /// The area to cover, in plan metres: the traced outline, else the whole image.
    var targetPolygon: [Vec2] {
        guard let t = transform else { return [] }
        let px = (outlinePx?.count ?? 0) >= 3 ? outlinePx! :
            [Vec2(0, 0), Vec2(widthPx, 0), Vec2(widthPx, heightPx), Vec2(0, heightPx)]
        return px.map { t.apply($0) }
    }

    /// Sets the scale from two image points and the real distance between them.
    mutating func setScale(a: Vec2, b: Vec2, distanceM: Double) {
        let d = a.distance(to: b)
        guard d > 1, distanceM > 0 else { return }
        scaleA = a; scaleB = b; scaleDistanceM = distanceM
        metresPerPixel = distanceM / d
    }

    /// Aligns from two image/plan pairs. Returns how far the AR distance differs from the scale step (as a
    /// fraction), so the UI can warn when the drawing's scale and the room disagree.
    @discardableResult
    mutating func align(imageA: Vec2, imageB: Vec2, planA: Vec2, planB: Vec2) -> Double? {
        guard let t = Similarity2D.fromPairs(imageA: imageA, imageB: imageB, planA: planA, planB: planB) else { return nil }
        alignment = t
        alignImagePoints = [imageA, imageB]
        alignPlanPoints = [planA, planB]
        guard let m = metresPerPixel else { return nil }
        return abs(t.scale - m) / m
    }
}
