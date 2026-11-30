import Foundation

// Pure geometry used by the site model. Foundation only (no simd, no UIKit),
// so the Core folder also builds and tests as a plain Swift package.

/// A point or vector on the floor plan, in metres.
/// Plan frame: x = ARKit world x, y = -(ARKit world z). That makes the plan
/// right-handed with y pointing "up" on paper, like CAD/DXF. Images flip y.
struct Vec2: Codable, Hashable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    static let zero = Vec2(0, 0)

    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }

    func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    /// z component of the 3D cross product.
    func cross(_ o: Vec2) -> Double { x * o.y - y * o.x }
    var length: Double { (x * x + y * y).squareRoot() }
    var normalized: Vec2 { let l = length; return l > 1e-12 ? self / l : .zero }
    /// Left-hand perpendicular (rotated +90 degrees).
    var perpendicular: Vec2 { Vec2(-y, x) }

    func distance(to o: Vec2) -> Double { (self - o).length }

    // Encode as [x, y] to match the export schema.
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x.rounded(toPlaces: 3))
        try c.encode(y.rounded(toPlaces: 3))
    }
}

/// A 3D point in ARKit world coordinates (y up), metres.
struct Vec3: Codable, Hashable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }

    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    var length: Double { (x * x + y * y + z * z).squareRoot() }

    /// Projection onto the floor plan (see Vec2 for the frame).
    var plan: Vec2 { Vec2(x, -z) }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
        z = try c.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x.rounded(toPlaces: 3))
        try c.encode(y.rounded(toPlaces: 3))
        try c.encode(z.rounded(toPlaces: 3))
    }
}

struct Segment: Hashable {
    var a: Vec2
    var b: Vec2

    var length: Double { a.distance(to: b) }
    var direction: Vec2 { (b - a).normalized }
    var midpoint: Vec2 { (a + b) / 2 }

    /// Parameter t in [0, 1] of the closest point on the segment to p.
    func closestParameter(to p: Vec2) -> Double {
        let d = b - a
        let len2 = d.dot(d)
        guard len2 > 1e-12 else { return 0 }
        return min(1, max(0, (p - a).dot(d) / len2))
    }

    func distance(to p: Vec2) -> Double {
        let t = closestParameter(to: p)
        return p.distance(to: a + (b - a) * t)
    }

    /// Distance from p to the infinite line through the segment (signed: positive on the left).
    func signedLineDistance(to p: Vec2) -> Double {
        direction.cross(p - a)
    }

    /// Proper intersection with another segment. Returns (t on self, u on other) both in [0, 1].
    func intersection(with o: Segment) -> (t: Double, u: Double)? {
        let r = b - a
        let s = o.b - o.a
        let denom = r.cross(s)
        guard abs(denom) > 1e-12 else { return nil } // parallel or collinear: treated as no crossing
        let qp = o.a - a
        let t = qp.cross(s) / denom
        let u = qp.cross(r) / denom
        let eps = 1e-9
        guard t >= -eps, t <= 1 + eps, u >= -eps, u <= 1 + eps else { return nil }
        return (t, u)
    }
}

struct Bounds2D {
    var min: Vec2
    var max: Vec2

    init?(points: [Vec2]) {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points.dropFirst() {
            lo.x = Swift.min(lo.x, p.x); lo.y = Swift.min(lo.y, p.y)
            hi.x = Swift.max(hi.x, p.x); hi.y = Swift.max(hi.y, p.y)
        }
        min = lo; max = hi
    }

    var width: Double { max.x - min.x }
    var height: Double { max.y - min.y }
}

/// Signed polygon area (positive when counter-clockwise).
func polygonArea(_ pts: [Vec2]) -> Double {
    guard pts.count >= 3 else { return 0 }
    var s = 0.0
    for i in pts.indices {
        let p = pts[i], q = pts[(i + 1) % pts.count]
        s += p.cross(q)
    }
    return s / 2
}

func polygonCentroid(_ pts: [Vec2]) -> Vec2 {
    guard !pts.isEmpty else { return .zero }
    return pts.reduce(Vec2.zero, +) / Double(pts.count)
}

extension Double {
    func rounded(toPlaces p: Int) -> Double {
        let m = pow(10.0, Double(p))
        return (self * m).rounded() / m
    }
}
