import Foundation
import ARKit
import RoomPlan

/// One continuous scanning session for one floor.
///
/// All rooms of a floor are scanned with the SAME ARSession, so they share one
/// coordinate frame (RoomPlan multi-room, iOS 17+). After the scan the same
/// ARSession is handed to the AR annotation screen, so AP taps and reveal
/// measurements land in the scan's frame. If the app is closed, the session is
/// gone; AR annotation for that floor then needs a re-scan (plan taps still work).
@MainActor
final class FloorScanSession: ObservableObject {
    enum State: Equatable {
        case ready            // about to scan a room
        case scanning
        case processing       // RoomPlan is post-processing the room
        case roomDone
        case merging
        case finished
        case failed(String)
    }

    let projectId: String
    let floorId: String
    let arSession = ARSession()
    /// Live guidance for the scan HUD.
    let coach = ScanCoach()

    @Published var state: State = .ready
    @Published private(set) var rooms: [CapturedRoom] = []
    @Published var lastSummary: String?
    /// Bumped to force a fresh RoomCaptureView for the next room.
    @Published var captureGeneration = 0

    init(projectId: String, floorId: String) {
        self.projectId = projectId
        self.floorId = floorId
    }

    static var isSupported: Bool { ScanSupport.isSupported }

    func roomProcessed(_ room: CapturedRoom) {
        rooms.append(room)
        coach.roomFinished(room)
        state = .roomDone
    }

    func roomFailed(_ error: Error) {
        state = .failed(error.localizedDescription)
    }

    func scanNextRoom() {
        captureGeneration += 1
        state = .ready
    }

    /// Merges all rooms, converts them into the floor model, saves raw RoomPlan files, and stores the floor.
    func finish(store: ProjectStore) async {
        guard !rooms.isEmpty, let project = store.project(projectId) else {
            state = .failed("Nothing scanned yet.")
            return
        }
        state = .merging

        // Merge with StructureBuilder; fall back to plain concatenation (same frame anyway).
        var walls: [CapturedRoom.Surface] = []
        var doors: [CapturedRoom.Surface] = []
        var windows: [CapturedRoom.Surface] = []
        var openings: [CapturedRoom.Surface] = []
        var floors: [CapturedRoom.Surface] = []
        var objects: [CapturedRoom.Object] = []
        var capturedRooms = rooms
        var mergeNote = ""
        var structure: CapturedStructure?

        do {
            let builder = StructureBuilder(options: [.beautifyObjects])
            let s = try await builder.capturedStructure(from: rooms)
            structure = s
            walls = s.walls; doors = s.doors; windows = s.windows; openings = s.openings
            floors = s.floors; objects = s.objects; capturedRooms = s.rooms
        } catch {
            mergeNote = " (merge failed, rooms combined without alignment: \(error.localizedDescription))"
            for r in rooms {
                walls += r.walls; doors += r.doors; windows += r.windows; openings += r.openings
                floors += r.floors; objects += r.objects
            }
        }

        let out = RoomPlanConverter.convert(walls: walls, doors: doors, windows: windows, openings: openings,
                                            floors: floors, objects: objects, capturedRooms: capturedRooms,
                                            library: project.materials)

        // Save the raw RoomPlan output next to the project (JSON + USDZ), for 3D use and re-processing.
        var files: [String] = []
        let enc = JSONEncoder()
        let short = String(floorId.prefix(8))
        for (i, r) in rooms.enumerated() {
            let base = "scan_\(short)_room\(i + 1)"
            if let data = try? enc.encode(r) {
                let name = base + ".json"
                try? data.write(to: store.assetURL(projectId: projectId, file: name))
                files.append(name)
            }
            let usdz = base + ".usdz"
            if (try? r.export(to: store.assetURL(projectId: projectId, file: usdz))) != nil { files.append(usdz) }
        }
        if let s = structure, let data = try? enc.encode(s) {
            let name = "scan_\(short)_structure.json"
            try? data.write(to: store.assetURL(projectId: projectId, file: name))
            files.append(name)
        }

        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.walls = out.walls
            f.openings = out.openings
            f.obstacles = out.obstacles
            f.rooms = out.rooms
            f.floorWorldY = out.floorWorldY
            f.ceilingHeightM = out.ceilingHeightM
            f.scannedAt = Date()
            f.scanFiles = files
            f.scanStats = coach.stats()
        }
        coach.stop()

        var outlineText = ""
        if let saved = store.project(projectId)?.floors.first(where: { $0.id == floorId }) {
            let o = FloorOutlineBuilder.build(floor: saved)
            let area = String(format: "%.0f", o.areaM2)
            outlineText = o.isClosed ? "\(area) m² inside a closed outline. " : "\(area) m² inside the outline, \(o.openEnds.count) gap(s). "
        }
        let counts = "\(out.walls.count) walls, \(out.openings.count) doors/windows/openings, \(out.obstacles.count) objects. "
        let thickness = "Thickness measured on \(out.pairsFound) wall(s) from both faces.\(mergeNote)"
        lastSummary = counts + outlineText + thickness
        state = .finished
    }
}

/// Keeps the live AR sessions of floors scanned since the app started, so AR annotation
/// can reuse the scan's coordinate frame.
@MainActor
final class LiveScanSessions: ObservableObject {
    static let shared = LiveScanSessions()
    @Published private(set) var sessions: [String: FloorScanSession] = [:]   // floorId -> session

    func start(projectId: String, floorId: String) -> FloorScanSession {
        // Only one ARSession can run at a time. Older floors' sessions are paused; ARKit tries to
        // relocalize when one is resumed, but the frame may not line up perfectly afterwards.
        for s in sessions.values { s.arSession.pause() }
        let s = FloorScanSession(projectId: projectId, floorId: floorId)
        sessions[floorId] = s
        return s
    }

    func session(for floorId: String) -> FloorScanSession? {
        guard let s = sessions[floorId], s.state == .finished else { return nil }
        return s
    }

    func discard(floorId: String) {
        sessions[floorId]?.arSession.pause()
        sessions[floorId] = nil
    }
}
