import Foundation

// Evidence captured during a scan: camera photos tied to the wall or object in view, the
// LiDAR mesh file, and measurement records (thickness at a frame, ceiling height, object size).
// Each item keeps where the camera was, so a reviewer can see what was looked at and from where.

struct EvidenceItem: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case photo, mesh, measurement, note
        var title: String {
            switch self {
            case .photo: return "Photo"
            case .mesh: return "LiDAR mesh"
            case .measurement: return "Measurement"
            case .note: return "Note"
            }
        }
        var symbol: String {
            switch self {
            case .photo: return "camera.fill"
            case .mesh: return "cube.transparent"
            case .measurement: return "ruler"
            case .note: return "note.text"
            }
        }
    }

    var id: String
    var kind: Kind
    /// File in the project's assets folder (photo JPEG, mesh OBJ). Nil for records and simulated items.
    var file: String?
    /// What it's about: "wall", "obstacle", "opening", "room", "floor".
    var objectType: String
    var objectId: String?
    var at: Date
    /// Camera position and heading on the plan when it was captured.
    var cameraPosition: Vec2?
    var cameraHeadingRad: Double?
    var detail: String
    /// "auto" (taken by the scan), "manual" (shutter) or "demo".
    var source: String = "auto"
}

enum EvidencePlanner {
    /// The wall the camera is looking at: first wall hit by a ray from the camera along its heading,
    /// within `maxRange` metres. Returns the wall's index.
    static func wallInView(position: Vec2, heading: Double, walls: [Wall], maxRange: Double = 6) -> Int? {
        let dir = Vec2(cos(heading), sin(heading))
        let ray = Segment(a: position, b: position + dir * maxRange)
        var best: (Int, Double)?
        for (i, w) in walls.enumerated() {
            guard let hit = ray.intersection(with: w.segment) else { continue }
            let d = hit.t * maxRange
            if best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    /// The object the camera is looking at: nearest object whose outline the ray crosses or contains.
    static func objectInView(position: Vec2, heading: Double, objects: [Obstacle], maxRange: Double = 5) -> Int? {
        let dir = Vec2(cos(heading), sin(heading))
        var best: (Int, Double)?
        for (i, o) in objects.enumerated() where o.outline.count >= 3 {
            var d = 0.2
            while d <= maxRange {
                if pointInPolygon(position + dir * d, o.outline) {
                    if best == nil || d < best!.1 { best = (i, d) }
                    break
                }
                d += 0.1
            }
        }
        return best?.0
    }

    /// After the scan, re-points photos taken of live walls/objects at the final ids: each item goes
    /// to the final wall nearest the point the camera was aimed at.
    static func attach(_ items: [EvidenceItem], walls: [Wall], obstacles: [Obstacle]) -> [EvidenceItem] {
        items.map { item in
            var it = item
            guard let pos = item.cameraPosition, let hd = item.cameraHeadingRad else { return it }
            switch item.objectType {
            case "wall":
                if let i = wallInView(position: pos, heading: hd, walls: walls, maxRange: 8) { it.objectId = walls[i].id }
            case "obstacle":
                if let i = objectInView(position: pos, heading: hd, objects: obstacles, maxRange: 6) { it.objectId = obstacles[i].id }
            default: break
            }
            return it
        }
    }

    /// Walls with no photo yet (for the "materials" checklist item).
    static func wallsMissingPhotos(walls: [Wall], evidence: [EvidenceItem]) -> [Wall] {
        let seen = Set(evidence.filter { $0.kind == .photo && $0.objectType == "wall" }.compactMap { $0.objectId })
        return walls.filter { !seen.contains($0.id) && ($0.photoFiles ?? []).isEmpty }
    }
}
