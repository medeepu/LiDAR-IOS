import Foundation

// Guidance while scanning: a checklist for the room being scanned and for the
// floor so far, from the surfaces RoomPlan has reported. Drives the live scan
// HUD and the simulated scan. Foundation only.
//
// GUESS: thresholds (3 walls, 70% high confidence, 0.3 m gap tolerance) are hand-set.

struct ScanCheckItem: Identifiable, Hashable {
    enum State: String { case done, warn, todo }
    var id: String
    var title: String
    var detail: String
    var state: State
}

/// Coverage colours for the live map, by RoomPlan confidence.
enum ScanCoverageColor {
    static func hex(for detection: String) -> String {
        switch detection.lowercased() {
        case "high": return "#47D6A0"      // scanned well
        case "medium": return "#F2B04A"    // scanned, could be better
        case "low": return "#FF6B6B"       // weak: scan again closer
        default: return "#9A9AA2"
        }
    }
}

enum ScanCompleteness {
    /// Checklist for the room currently being scanned.
    static func room(walls: [Wall], doors: Int, windows: Int, openings: Int, hasFloor: Bool, objects: Int) -> [ScanCheckItem] {
        var items: [ScanCheckItem] = []
        items.append(ScanCheckItem(id: "walls", title: "Walls",
                                   detail: walls.isEmpty ? "Point the camera at a wall" : "\(walls.count) found",
                                   state: walls.count >= 3 ? .done : (walls.isEmpty ? .todo : .warn)))

        var probe = Floor(id: "live", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        probe.walls = walls
        let ends = walls.count >= 3 ? FloorOutlineBuilder.build(floor: probe).openEnds.count : -1
        items.append(ScanCheckItem(id: "closed", title: "Closed perimeter",
                                   detail: ends < 0 ? "Scan all the walls around you" : (ends == 0 ? "Every wall meets the next" : "\(ends) open corner(s): follow the red dots"),
                                   state: ends == 0 ? .done : (ends < 0 ? .todo : .warn)))

        items.append(ScanCheckItem(id: "floor", title: "Floor",
                                   detail: hasFloor ? "Detected" : "Tilt down to the floor for a moment",
                                   state: hasFloor ? .done : .todo))

        let n = openings + doors + windows
        items.append(ScanCheckItem(id: "openings", title: "Doors and windows",
                                   detail: n == 0 ? "None yet. Sweep slowly past each door and window"
                                                  : "\(doors) door(s), \(windows) window(s), \(openings) opening(s)",
                                   state: n > 0 ? .done : .todo))

        let high = walls.isEmpty ? 0 : Double(walls.filter { $0.detectionConfidence == "high" }.count) / Double(walls.count)
        items.append(ScanCheckItem(id: "quality", title: "Scan quality",
                                   detail: walls.isEmpty ? "–" : "\(Int((high * 100).rounded()))% of walls high confidence" + (high < 0.7 ? ". Go back over the amber and red walls" : ""),
                                   state: walls.isEmpty ? .todo : (high >= 0.7 ? .done : .warn)))

        if objects > 0 {
            items.append(ScanCheckItem(id: "objects", title: "Objects", detail: "\(objects) found (cabinets, racks, appliances…)", state: .done))
        }
        return items
    }

    /// Checklist for the floor: rooms stitched so far plus the live room.
    static func floor(_ floor: Floor, roomsScanned: Int, outline: FloorOutline? = nil) -> [ScanCheckItem] {
        guard !floor.walls.isEmpty else {
            return [ScanCheckItem(id: "rooms", title: "Rooms", detail: "No room finished yet", state: .todo)]
        }
        // The live scan passes the outline it already built, so it isn't rasterised twice.
        let o = outline ?? FloorOutlineBuilder.build(floor: floor)
        var items = [
            ScanCheckItem(id: "rooms", title: "Rooms", detail: "\(roomsScanned) scanned, \(String(format: "%.0f", o.areaM2)) m² so far", state: .done),
            ScanCheckItem(id: "joined", title: "Rooms joined up",
                          detail: o.components <= 1 ? "All rooms connect" : "\(o.components) separate areas: walk through the door between them with the camera up",
                          state: o.components <= 1 ? .done : .warn),
            ScanCheckItem(id: "outline", title: "Building outline",
                          detail: o.isClosed ? "Closed" : "\(o.openEnds.count) open wall end(s)", state: o.isClosed ? .done : .warn),
        ]
        let pairs = floor.walls.filter { $0.thicknessSource == .twoSided }.count
        items.append(ScanCheckItem(id: "thickness", title: "Wall thickness",
                                   detail: pairs > 0 ? "\(pairs) wall(s) measured from both sides" : "Scan rooms on both sides of a wall to measure it",
                                   state: pairs > 0 ? .done : .todo))
        return items
    }

    /// 0...1 progress score for a room, for the progress ring.
    static func progress(_ items: [ScanCheckItem]) -> Double {
        guard !items.isEmpty else { return 0 }
        let s = items.reduce(0.0) { $0 + ($1.state == .done ? 1 : ($1.state == .warn ? 0.5 : 0)) }
        return s / Double(items.count)
    }

    /// Text for RoomPlan's coaching instruction ids.
    static func instructionText(_ id: String) -> (text: String, symbol: String)? {
        switch id {
        case "moveCloseToWall": return ("Move closer to the wall", "arrow.up.forward")
        case "moveAwayFromWall": return ("Step back from the wall", "arrow.down.backward")
        case "slowDown": return ("Slow down", "tortoise.fill")
        case "turnOnLight": return ("Too dark: turn on the lights", "lightbulb.fill")
        case "lowTexture": return ("Plain surface: add some angle or light", "square.dashed")
        default: return nil
        }
    }
}
