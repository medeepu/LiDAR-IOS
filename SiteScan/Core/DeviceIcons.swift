import Foundation

/// Network-diagram icons for IT and IoT devices, in the style of the symbols used on network
/// drawings: a badge in the device family's colour (rounded square for network gear, circle for
/// everything else) with a white line glyph: radio waves for an AP, crossing arrows for a switch,
/// four arrows for a router, a brick wall for a firewall, and so on.
///
/// One vector definition feeds every place a device appears: the device lists and blueprint
/// (rendered once per type and cached), the PNG, SVG and PDF plans (PlanDrawing), the DXF
/// (DEVICE layer) and the 3D model (a small icon plate). Drawing it costs a few short lines.
///
/// Coordinates are on a 24 × 24 grid, origin top-left, y down (like an SVG icon).
struct DeviceIcon: Hashable {
    enum Shape: Hashable {
        /// Line strip through the points; closed joins the last to the first; filled is solid white.
        case path([Vec2], closed: Bool, filled: Bool)
        case circle(Vec2, r: Double, filled: Bool)
    }

    static let grid = 24.0
    /// Glyph line width on the 24 grid.
    static let stroke = 1.7

    /// Rounded square (network gear) or circle.
    var squareBadge: Bool
    var shapes: [Shape]

    /// The badge outline as a closed path on the grid (circle approximated with 32 points).
    var badge: [Vec2] {
        if squareBadge { return Self.roundedRect(1, 1, 23, 23, r: 4.5) }
        return Self.arc(Vec2(12, 12), r: 11, from: 0, to: 360, steps: 32)
    }

    /// Maps grid points to plan metres around `center`, `size` metres across, y up.
    static func toPlan(_ p: Vec2, center: Vec2, size: Double) -> Vec2 {
        let k = size / grid
        return Vec2(center.x + (p.x - grid / 2) * k, center.y - (p.y - grid / 2) * k)
    }

    // MARK: Building blocks

    static func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Shape {
        .path([Vec2(x1, y1), Vec2(x2, y2)], closed: false, filled: false)
    }

    static func rect(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, filled: Bool = false) -> Shape {
        .path([Vec2(x1, y1), Vec2(x2, y1), Vec2(x2, y2), Vec2(x1, y2)], closed: true, filled: filled)
    }

    /// Points along an arc; angles in degrees, 0 = right, 90 = down (y-down grid).
    static func arc(_ c: Vec2, r: Double, from a0: Double, to a1: Double, steps: Int = 10) -> [Vec2] {
        let pts = (0...steps).map { i -> Vec2 in
            let a = (a0 + (a1 - a0) * Double(i) / Double(steps)) * .pi / 180
            return Vec2(c.x + r * cos(a), c.y + r * sin(a))
        }
        // A full turn ends where it began: drop the repeat, the path is closed instead.
        return a1 - a0 >= 360 ? Array(pts.dropLast()) : pts
    }

    static func arcShape(_ cx: Double, _ cy: Double, r: Double, from a0: Double, to a1: Double) -> Shape {
        .path(arc(Vec2(cx, cy), r: r, from: a0, to: a1), closed: false, filled: false)
    }

    static func roundedRect(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, r: Double) -> [Vec2] {
        arc(Vec2(x2 - r, y1 + r), r: r, from: -90, to: 0, steps: 4)
            + arc(Vec2(x2 - r, y2 - r), r: r, from: 0, to: 90, steps: 4)
            + arc(Vec2(x1 + r, y2 - r), r: r, from: 90, to: 180, steps: 4)
            + arc(Vec2(x1 + r, y1 + r), r: r, from: 180, to: 270, steps: 4)
    }

    /// A line with an arrowhead at `to`.
    static func arrow(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, head: Double = 2.6) -> [Shape] {
        let d = Vec2(x2 - x1, y2 - y1)
        let len = max(1e-9, (d.x * d.x + d.y * d.y).squareRoot())
        let u = Vec2(d.x / len, d.y / len), n = Vec2(-u.y, u.x)
        let tip = Vec2(x2, y2)
        let back = Vec2(tip.x - u.x * head, tip.y - u.y * head)
        return [line(x1, y1, x2, y2),
                .path([Vec2(back.x + n.x * head * 0.7, back.y + n.y * head * 0.7), tip,
                       Vec2(back.x - n.x * head * 0.7, back.y - n.y * head * 0.7)], closed: false, filled: false)]
    }

    static func dot(_ x: Double, _ y: Double, _ r: Double = 1.4) -> Shape { .circle(Vec2(x, y), r: r, filled: true) }

    // MARK: The set

    static func icon(for c: DeviceCategory) -> DeviceIcon {
        DeviceIcon(squareBadge: c.family == .network || c == .ups || c == .pdu, shapes: glyph(c))
    }

    // swiftlint:disable:next function_body_length
    private static func glyph(_ c: DeviceCategory) -> [Shape] {
        switch c {
        case .accessPoint:
            // Radiating waves both sides of the radio.
            return [dot(12, 12, 1.8),
                    arcShape(12, 12, r: 4.2, from: -45, to: 45), arcShape(12, 12, r: 7.4, from: -45, to: 45),
                    arcShape(12, 12, r: 4.2, from: 135, to: 225), arcShape(12, 12, r: 7.4, from: 135, to: 225)]
        case .networkSwitch:
            // Workgroup switch: arrows crossing both ways.
            return arrow(5, 8, 19, 8) + arrow(19, 12, 5, 12) + arrow(5, 16, 19, 16)
        case .router:
            // Four arrows: two in, two out.
            return arrow(5.5, 5.5, 10.2, 10.2) + arrow(18.5, 18.5, 13.8, 13.8)
                + arrow(13.8, 10.2, 18.5, 5.5) + arrow(10.2, 13.8, 5.5, 18.5)
        case .firewall:
            // Brick wall.
            return [rect(5, 6, 19, 18), line(5, 10, 19, 10), line(5, 14, 19, 14),
                    line(10, 6, 10, 10), line(15, 6, 15, 10), line(7.5, 10, 7.5, 14), line(12.5, 10, 12.5, 14),
                    line(17, 10, 17, 14), line(10, 14, 10, 18), line(15, 14, 15, 18)]
        case .rack:
            // Cabinet with units.
            return [rect(7.5, 4, 16.5, 20), line(7.5, 8, 16.5, 8), line(7.5, 12, 16.5, 12), line(7.5, 16, 16.5, 16),
                    dot(14.5, 6, 0.8), dot(14.5, 10, 0.8), dot(14.5, 14, 0.8)]
        case .patchPanel:
            return [rect(4, 8.5, 20, 15.5),
                    rect(6, 10.5, 8, 13.5, filled: true), rect(9.5, 10.5, 11.5, 13.5, filled: true),
                    rect(13, 10.5, 15, 13.5, filled: true), rect(16.5, 10.5, 18.5, 13.5, filled: true)]
        case .networkJack:
            // RJ45 socket face with its tab notch and pins.
            return [.path([Vec2(6.5, 6.5), Vec2(17.5, 6.5), Vec2(17.5, 15), Vec2(14.5, 15), Vec2(14.5, 17.5),
                           Vec2(9.5, 17.5), Vec2(9.5, 15), Vec2(6.5, 15)], closed: true, filled: false),
                    line(9, 8, 9, 10.5), line(11, 8, 11, 10.5), line(13, 8, 13, 10.5), line(15, 8, 15, 10.5)]
        case .wirelessBridge:
            // Two radios pointing at each other.
            return [dot(5.5, 12, 1.6), dot(18.5, 12, 1.6),
                    arcShape(5.5, 12, r: 3.6, from: -50, to: 50), arcShape(5.5, 12, r: 6.4, from: -50, to: 50),
                    arcShape(18.5, 12, r: 3.6, from: 130, to: 230), arcShape(18.5, 12, r: 6.4, from: 130, to: 230)]
        case .camera:
            // CCTV camera: body, lens hood, wall mount.
            return [.path([Vec2(4.5, 8), Vec2(15, 8), Vec2(15, 14), Vec2(4.5, 14)], closed: true, filled: false),
                    .path([Vec2(15, 9.5), Vec2(19.5, 7.5), Vec2(19.5, 14.5), Vec2(15, 12.5)], closed: true, filled: true),
                    line(8, 14, 8, 17.5), line(5.5, 17.5, 10.5, 17.5)]
        case .accessReader:
            return [.path(roundedRect(8, 4.5, 16, 19.5, r: 1.6), closed: true, filled: false),
                    .circle(Vec2(12, 10), r: 2.2, filled: false), line(10, 15.5, 14, 15.5)]
        case .intercom:
            return [rect(7, 4, 17, 20), line(9.5, 7.5, 14.5, 7.5), line(9.5, 9.5, 14.5, 9.5), line(9.5, 11.5, 14.5, 11.5),
                    .circle(Vec2(12, 16), r: 1.9, filled: false)]
        case .alarmPanel:
            return [rect(5, 5, 19, 19), line(7.5, 8, 16.5, 8),
                    dot(8.5, 12, 1), dot(12, 12, 1), dot(15.5, 12, 1), dot(8.5, 15.5, 1), dot(12, 15.5, 1), dot(15.5, 15.5, 1)]
        case .motionSensor:
            // Dome with sensing waves.
            return [.path(arc(Vec2(7, 12), r: 3, from: -90, to: 90, steps: 8), closed: true, filled: true),
                    arcShape(7, 12, r: 6.5, from: -40, to: 40), arcShape(7, 12, r: 10, from: -35, to: 35)]
        case .smokeDetector:
            return [.circle(Vec2(12, 12), r: 6.8, filled: false), .circle(Vec2(12, 12), r: 2.4, filled: true),
                    arcShape(12, 12, r: 4.6, from: 200, to: 250), arcShape(12, 12, r: 4.6, from: 290, to: 340)]
        case .thermostat:
            return [.circle(Vec2(12, 12), r: 7, filled: false), line(12, 7.5, 12, 13.5), dot(12, 15, 1.9)]
        case .environmentSensor:
            // Thermometer and humidity drop.
            return [line(8.5, 6, 8.5, 14), dot(8.5, 16, 2),
                    .path(arc(Vec2(15.5, 14.5), r: 3, from: -30, to: 210, steps: 10) + [Vec2(15.5, 7.5)], closed: true, filled: false)]
        case .smartLock:
            return [rect(7, 11, 17, 19), arcShape(12, 11, r: 3.6, from: 180, to: 360), dot(12, 15, 1.2)]
        case .iotGateway:
            // Hub with spokes.
            return [.circle(Vec2(12, 12), r: 2.4, filled: true),
                    line(10.3, 10.3, 7, 7), line(13.7, 10.3, 17, 7), line(10.3, 13.7, 7, 17), line(13.7, 13.7, 17, 17),
                    .circle(Vec2(6, 6), r: 1.6, filled: false), .circle(Vec2(18, 6), r: 1.6, filled: false),
                    .circle(Vec2(6, 18), r: 1.6, filled: false), .circle(Vec2(18, 18), r: 1.6, filled: false)]
        case .display:
            return [rect(4.5, 5.5, 19.5, 15), line(12, 15, 12, 18), line(8, 18.5, 16, 18.5)]
        case .television:
            return [rect(4, 7, 20, 17), line(9, 3.5, 12, 7), line(15, 3.5, 12, 7), line(9, 19.5, 15, 19.5)]
        case .projector:
            return [rect(5, 9, 14.5, 15.5), .circle(Vec2(11, 12.25), r: 1.8, filled: false),
                    line(14.5, 10.5, 18.5, 8.5), line(14.5, 14, 18.5, 16)]
        case .speaker:
            return [.path([Vec2(5, 9.5), Vec2(8.5, 9.5), Vec2(12.5, 6), Vec2(12.5, 18), Vec2(8.5, 14.5), Vec2(5, 14.5)],
                          closed: true, filled: true),
                    arcShape(12.5, 12, r: 3.4, from: -45, to: 45), arcShape(12.5, 12, r: 6.4, from: -45, to: 45)]
        case .videoConference:
            return [rect(4.5, 8, 19.5, 17.5), dot(12, 5.2, 1.5), line(9, 20, 15, 20),
                    .circle(Vec2(9.5, 12), r: 1.5, filled: false), .circle(Vec2(14.5, 12), r: 1.5, filled: false),
                    arcShape(9.5, 16.5, r: 2.4, from: 200, to: 340), arcShape(14.5, 16.5, r: 2.4, from: 200, to: 340)]
        case .printer:
            return [rect(4.5, 10, 19.5, 16), rect(8, 5, 16, 10), rect(8, 16, 16, 19.5), dot(17, 12, 0.8)]
        case .computer:
            return [rect(5, 7, 14, 13.5), line(9.5, 13.5, 9.5, 16), line(7, 16.5, 12, 16.5), rect(15.5, 7, 19, 17),
                    line(16.5, 9, 18, 9)]
        case .voipPhone:
            return [rect(6, 11, 18, 19), .path(roundedRect(4.5, 5.5, 19.5, 9.5, r: 1.8), closed: true, filled: false),
                    dot(9, 14, 0.9), dot(12, 14, 0.9), dot(15, 14, 0.9), dot(9, 16.8, 0.9), dot(12, 16.8, 0.9), dot(15, 16.8, 0.9)]
        case .kiosk:
            return [rect(8.5, 5, 15.5, 19), rect(10, 6.8, 14, 11.5), line(10.5, 14.5, 13.5, 14.5)]
        case .ups:
            // Battery with a lightning bolt.
            return [rect(4.5, 7.5, 19.5, 18), rect(7.5, 5.5, 10, 7.5, filled: true), rect(14, 5.5, 16.5, 7.5, filled: true),
                    .path([Vec2(13, 9), Vec2(10, 13.3), Vec2(13, 13.3), Vec2(11, 17)], closed: false, filled: false)]
        case .pdu:
            return [rect(3.5, 8.5, 20.5, 15.5),
                    .circle(Vec2(7.5, 12), r: 1.7, filled: false), .circle(Vec2(12, 12), r: 1.7, filled: false),
                    .circle(Vec2(16.5, 12), r: 1.7, filled: false)]
        case .microwave:
            // Oven door with its window and two knobs.
            return [rect(3.5, 6.5, 20.5, 17.5), rect(6, 9, 14.5, 15), dot(17.5, 10.3, 1), dot(17.5, 13.7, 1)]
        case .refrigerator:
            return [rect(7, 3.5, 17, 20.5), line(7, 10, 17, 10), line(9.5, 5.5, 9.5, 8), line(9.5, 12, 9.5, 15.5)]
        case .cordlessPhone:
            // Handset with an aerial and a radio wave.
            return [rect(8.5, 8.5, 14.5, 20), line(13, 8.5, 13, 4.5), dot(11.5, 12, 0.9), line(10.5, 16.5, 12.5, 16.5),
                    arcShape(13, 5, r: 3.8, from: -50, to: 40)]
        case .ceilingDevice:
            // Something on the ceiling, type not known yet.
            return [.circle(Vec2(12, 12), r: 6.5, filled: false), .circle(Vec2(12, 12), r: 1.6, filled: true),
                    line(12, 3.5, 12, 5.5), line(12, 18.5, 12, 20.5), line(3.5, 12, 5.5, 12), line(18.5, 12, 20.5, 12)]
        case .other:
            return [dot(7, 12, 1.6), dot(12, 12, 1.6), dot(17, 12, 1.6)]
        }
    }
}
