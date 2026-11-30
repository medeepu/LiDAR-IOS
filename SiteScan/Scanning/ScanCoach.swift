import Foundation
import ARKit
import RoomPlan

/// What RoomPlan has seen so far in the room being scanned, as plan-frame values.
struct LiveRoomSnapshot {
    var walls: [Wall]
    var openings: [LiveScanMap.Segment]
    var doors: Int
    var windows: Int
    var openingCount: Int
    var objects: Int
    var hasFloor: Bool

    init(room: CapturedRoom) {
        walls = room.walls.enumerated().map { i, s in
            let (a, b) = RoomPlanConverter.endpoints(of: s)
            return Wall(id: "live\(i)", start: a, end: b, heightM: Double(s.dimensions.y), thicknessM: 0.1,
                        thicknessSource: .materialDefault, thicknessConfidence: 0, materialId: MaterialLibrary.unknownId,
                        materialSource: .none, materialConfidence: 0,
                        detectionConfidence: RoomPlanConverter.confidenceString(s.confidence))
        }
        func segs(_ list: [CapturedRoom.Surface], _ kind: OpeningKind) -> [LiveScanMap.Segment] {
            list.map { s in
                let (a, b) = RoomPlanConverter.endpoints(of: s)
                return LiveScanMap.Segment(a: a, b: b, kind: kind)
            }
        }
        openings = segs(room.doors, .door) + segs(room.windows, .window) + segs(room.openings, .opening)
        doors = room.doors.count
        windows = room.windows.count
        openingCount = room.openings.count
        objects = room.objects.count
        hasFloor = !room.floors.isEmpty
    }
}

/// Live guidance for the scan HUD: coverage by confidence, coaching, checklists and the stitched floor so far.
@MainActor
final class ScanCoach: ObservableObject {
    struct CameraPose: Equatable { var position: Vec2; var heading: Double }

    @Published private(set) var live = LiveRoomSnapshot.empty
    @Published private(set) var finishedWalls: [Wall] = []
    @Published private(set) var finishedRooms = 0
    @Published private(set) var instruction: String?
    @Published private(set) var camera: CameraPose?
    @Published private(set) var elapsed: TimeInterval = 0

    private(set) var instructionCounts: [String: Int] = [:]
    private var lastInstruction: String?
    private let startedAt = Date()
    private var timer: Timer?
    weak var arSession: ARSession?

    var roomChecklist: [ScanCheckItem] {
        ScanCompleteness.room(walls: live.walls, doors: live.doors, windows: live.windows, openings: live.openingCount,
                              hasFloor: live.hasFloor, objects: live.objects)
    }

    /// Finished rooms plus the live room, stitched into one floor for the floor checklist and outline.
    var floorSoFar: Floor {
        var f = Floor(id: "scan", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        let paired = WallThicknessEstimator.pairFaces(finishedWalls + live.walls.map { w in
            var w = w; w.id = "c" + w.id; return w
        })
        f.walls = paired.walls
        return f
    }

    var floorChecklist: [ScanCheckItem] { ScanCompleteness.floor(floorSoFar, roomsScanned: finishedRooms) }

    var openEnds: [Vec2] {
        guard live.walls.count >= 3 else { return [] }
        var f = Floor(id: "live", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.walls = live.walls
        return FloorOutlineBuilder.build(floor: f).openEnds
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        elapsed = Date().timeIntervalSince(startedAt)
        guard let t = arSession?.currentFrame?.camera.transform else { return }
        let pos = Vec3(Double(t.columns.3.x), Double(t.columns.3.y), Double(t.columns.3.z)).plan
        let fwd = Vec3(Double(-t.columns.2.x), Double(-t.columns.2.y), Double(-t.columns.2.z)).plan
        let pose = CameraPose(position: pos, heading: atan2(fwd.y, fwd.x))
        if camera.map({ $0.position.distance(to: pose.position) > 0.03 || abs($0.heading - pose.heading) > 0.05 }) ?? true {
            camera = pose
        }
    }

    func update(_ snapshot: LiveRoomSnapshot) { live = snapshot }

    func instruction(_ id: String) {
        instruction = id == "normal" ? nil : id
        if id != "normal" && id != lastInstruction { instructionCounts[id, default: 0] += 1 }
        lastInstruction = id
    }

    /// Call when a room is finished: its walls join the stitched floor and the live view resets.
    func roomFinished(_ room: CapturedRoom) {
        let snap = LiveRoomSnapshot(room: room)
        let base = finishedWalls.count
        finishedWalls += snap.walls.enumerated().map { i, w in var w = w; w.id = "f\(base + i)"; return w }
        finishedRooms += 1
        live = .empty
        instruction = nil
    }

    func stats() -> ScanStats {
        let all = finishedWalls
        let high = all.isEmpty ? 0 : Double(all.filter { $0.detectionConfidence == "high" }.count) / Double(all.count)
        return ScanStats(rooms: finishedRooms, durationS: Date().timeIntervalSince(startedAt).rounded(),
                         instructions: instructionCounts, highConfidenceShare: high.rounded(toPlaces: 2))
    }

    static func instructionId(_ i: RoomCaptureSession.Instruction) -> String {
        switch i {
        case .moveCloseToWall: return "moveCloseToWall"
        case .moveAwayFromWall: return "moveAwayFromWall"
        case .slowDown: return "slowDown"
        case .turnOnLight: return "turnOnLight"
        case .normal: return "normal"
        case .lowTexture: return "lowTexture"
        @unknown default: return "normal"
        }
    }
}

extension LiveRoomSnapshot {
    static let empty = LiveRoomSnapshot(walls: [], openings: [], doors: 0, windows: 0, openingCount: 0, objects: 0, hasFloor: false)

    init(walls: [Wall], openings: [LiveScanMap.Segment], doors: Int, windows: Int, openingCount: Int, objects: Int, hasFloor: Bool) {
        self.walls = walls; self.openings = openings; self.doors = doors; self.windows = windows
        self.openingCount = openingCount; self.objects = objects; self.hasFloor = hasFloor
    }
}
