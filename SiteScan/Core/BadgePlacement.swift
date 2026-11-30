import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where to put a small name pill next to a dot (AP badges on the plan), in screen points.
/// Tries the four spots touching the dot first, then spots further out, nearest first.
/// A spot must stay clear of `hard` boxes (dimension tags, other dots and badges) and should stay
/// clear of `soft` boxes (objects), so a badge never sits on top of a table it could avoid.
enum BadgePlacement {
    /// Half the size of the dot's own box (the dot plus its ring).
    static let dotRadius: CGFloat = 11

    static func candidates(around c: CGPoint, width pw: CGFloat, height ph: CGFloat) -> [CGRect] {
        let base = [
            CGRect(x: c.x - pw / 2, y: c.y + 13, width: pw, height: ph),        // below
            CGRect(x: c.x - pw / 2, y: c.y - 13 - ph, width: pw, height: ph),   // above
            CGRect(x: c.x + 14, y: c.y - ph / 2, width: pw, height: ph),        // right
            CGRect(x: c.x - 14 - pw, y: c.y - ph / 2, width: pw, height: ph),   // left
        ]
        let own = CGRect(x: c.x - dotRadius, y: c.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
        let r1 = 13 + ph / 2, step = ph + 4
        let dxs: [CGFloat] = [0, pw / 2 + 14, -(pw / 2 + 14), pw / 2 + 34, -(pw / 2 + 34), pw + 24, -(pw + 24)]
        let dys: [CGFloat] = [r1, -r1, 0, r1 + step, -(r1 + step), r1 + 2 * step, -(r1 + 2 * step)]
        var extra: [(CGFloat, CGRect)] = []
        for dx in dxs {
            for dy in dys {
                let r = CGRect(x: c.x + dx - pw / 2, y: c.y + dy - ph / 2, width: pw, height: ph)
                guard !r.intersects(own) else { continue }
                extra.append((dx * dx + dy * dy, r))
            }
        }
        var out = base
        for (_, r) in extra.sorted(by: { $0.0 < $1.0 })
        where !out.contains(where: { abs($0.minX - r.minX) < 0.5 && abs($0.minY - r.minY) < 0.5 }) {
            out.append(r)
        }
        return out
    }

    /// The first spot clear of both lists; else the first of the four near spots clear of `hard`;
    /// else the first spot clear of `hard`; else below the dot.
    static func pick(around c: CGPoint, width pw: CGFloat, height ph: CGFloat,
                     hard: [CGRect], soft: [CGRect]) -> CGRect {
        let options = candidates(around: c, width: pw, height: ph)
        func isHard(_ o: CGRect) -> Bool { hard.contains { $0.intersects(o) } }
        func isSoft(_ o: CGRect) -> Bool { soft.contains { $0.intersects(o) } }
        return options.first { !isHard($0) && !isSoft($0) }
            ?? options.prefix(4).first { !isHard($0) }
            ?? options.first { !isHard($0) }
            ?? options[0]
    }

    /// True when the pill isn't touching the dot's neighbourhood, so it needs a leader line.
    static func needsLeader(_ pill: CGRect, dot c: CGPoint) -> Bool {
        let nx = min(max(c.x, pill.minX), pill.maxX), ny = min(max(c.y, pill.minY), pill.maxY)
        return hypot(nx - c.x, ny - c.y) > 16
    }
}
