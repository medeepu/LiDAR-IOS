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
        case paused           // saved to continue later
        case failed(String)
    }

    let projectId: String
    let floorId: String
    let setup: ScanSetup
    let arSession = ARSession()
    /// Live guidance for the scan HUD.
    let coach = ScanCoach()

    /// Blueprint alignment: pairs of (blueprint pixel, AR plan point) marked during the scan.
    struct AlignPair: Hashable { var image: Vec2; var plan: Vec2 }
    @Published private(set) var alignPairs: [AlignPair] = []
    /// Blueprint point picked and waiting for its AR spot.
    @Published var pendingImagePoint: Vec2?
    @Published var alignMessage: String?

    @Published var state: State = .ready
    @Published private(set) var rooms: [CapturedRoom] = []
    @Published var lastSummary: String?
    /// Bumped to force a fresh RoomCaptureView for the next room.
    @Published var captureGeneration = 0
    /// Where finished rooms are checkpointed (ScanCheckpoint). Nil for no checkpoints.
    var checkpointFolder: URL?
    /// Rooms brought back from an interrupted scan. They were captured in another AR session.
    @Published private(set) var resumedRooms = 0
    /// The floor is saved but the surveyor hasn't reviewed devices and what to keep yet.
    @Published var needsReview = false
    /// Files this scan wrote: the only ones the review may delete.
    private(set) var writtenFiles: Set<String> = []
    /// Devices found by this scan (for the Review button).
    @Published private(set) var devicesFound = 0

    // Pause and continue later (ScanPauseRecord).
    /// Stop after the room being scanned and pause.
    var pauseAfterRoom = false
    @Published private(set) var pausing = false
    /// Map from the paused session, waiting for the capture screen to relocalise with it.
    private(set) var relocalizeMap: ARWorldMap?
    /// Lining up with the paused session's map before the next room starts.
    @Published private(set) var relocalizing = false
    /// The paused session's coordinates were recovered, so old and new rooms share one frame.
    @Published private(set) var relocalized = false
    /// This scan continues a paused one.
    private(set) var pauseRecord: ScanPauseRecord?
    /// LiDAR mesh points and mesh files from the sessions before this one (a paused scan).
    private var priorSamples: [MeshSample] = []
    private var priorMeshFiles: [String] = []
    /// This session continues a scan saved by an earlier session.
    private var fromEarlierSession = false
    /// The mesh file this session's pauses write (one per session, rewritten on each pause).
    private var thisSessionPart: String?
    /// Earlier sessions' mesh points, when they share the coordinates of the rooms being merged:
    /// this session lined up with them, or no new room was scanned in this session.
    private var earlierSamples: [MeshSample] {
        fromEarlierSession && (relocalized || rooms.count == resumedRooms) ? priorSamples : []
    }

    init(projectId: String, floorId: String, setup: ScanSetup = ScanSetup(), underlay: BlueprintUnderlay? = nil) {
        self.projectId = projectId
        self.floorId = floorId
        self.setup = setup
        coach.setup = setup
        coach.underlay = setup.mode == .blueprintAssisted ? underlay : nil
        let s = AppSettingsStore.shared.settings
        coach.enableDetection(mode: s.detectionMode, minConfidence: s.detectionMinConfidence, photos: s.detectionPhotos)
    }

    /// Marks the AR spot under the screen centre for the pending blueprint point. Two pairs align the blueprint.
    func markAlignmentPoint() {
        guard let px = pendingImagePoint else { alignMessage = "Pick a spot on the blueprint first."; return }
        guard let plan = raycastCentre() else {
            alignMessage = "No surface at the crosshair yet. Aim at the floor at that spot, move a little, and try again."
            return
        }
        if let last = alignPairs.last, alignPairs.count % 2 == 1, last.plan.distance(to: plan) < 2 {
            alignMessage = "That's less than 2 m from the first point. Pick two spots far apart (opposite corners work best)."
            return
        }
        alignPairs.append(AlignPair(image: px, plan: plan))
        pendingImagePoint = nil
        guard alignPairs.count >= 2, var u = coach.underlay else {
            alignMessage = "Point 1 marked. Now pick point 2 on the blueprint, far from the first."
            return
        }
        let a = alignPairs[alignPairs.count - 2], b = alignPairs[alignPairs.count - 1]
        let mismatch = u.align(imageA: a.image, imageB: b.image, planA: a.plan, planB: b.plan)
        coach.underlay = u
        if let m = mismatch, m > 0.05 {
            alignMessage = "Aligned, but the drawing's scale and the room differ by \(Int((m * 100).rounded()))%. Check the scale step or re-mark the points."
        } else {
            alignMessage = "Blueprint aligned. The map now shows where you are on the drawing."
        }
        Haptics.success()
    }

    func resetAlignment() {
        alignPairs = []
        pendingImagePoint = nil
        coach.underlay?.alignment = nil
        alignMessage = nil
    }

    /// AR world point under the centre of the camera image, on the plan.
    private func raycastCentre() -> Vec2? {
        guard let frame = arSession.currentFrame else { return nil }
        let q = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: .estimatedPlane, alignment: .any)
        guard let r = arSession.raycast(q).first else { return nil }
        let c = r.worldTransform.columns.3
        return Vec3(Double(c.x), Double(c.y), Double(c.z)).plan
    }

    static var isSupported: Bool { ScanSupport.isSupported }

    /// Starts from the rooms an interrupted scan saved.
    func preload(_ saved: [CapturedRoom]) {
        rooms = saved
        resumedRooms = saved.count
    }

    func roomProcessed(_ room: CapturedRoom) {
        rooms.append(room)
        if let checkpointFolder { ScanCheckpoint.save(room, index: rooms.count, in: checkpointFolder) }
        coach.roomFinished(room)
        state = .roomDone
        if pauseAfterRoom {
            pauseAfterRoom = false
            Task { await pause() }
        }
    }

    // MARK: Pause and continue later

    /// Continues a paused scan: its photos come back now, and the capture screen lines the
    /// new session up with the saved map before the next room starts.
    func restore(_ loaded: ScanCheckpoint.Loaded) {
        pauseRecord = loaded.record
        fromEarlierSession = true
        priorSamples = loaded.samples
        priorMeshFiles = loaded.record.meshFiles
        coach.restore(loaded.photos)
        relocalizeMap = loaded.map
        relocalizing = loaded.map != nil
    }

    /// Called by the capture screen when lining up ends: `ok` when ARKit relocalised, false when
    /// the surveyor chose to go on without it.
    func relocalizationEnded(ok: Bool) {
        relocalizeMap = nil
        relocalizing = false
        relocalized = ok
        if ok { Haptics.success() }
    }

    /// Saves everything needed to continue later and stops the camera and LiDAR.
    /// The rooms are already checkpointed; this adds ARKit's map, the mesh and photos so far.
    func pause() async {
        guard let folder = checkpointFolder, !rooms.isEmpty else {
            lastSummary = "Finish at least one room before pausing."
            return
        }
        pausing = true
        await coach.waitForPhotos()
        let status = arSession.currentFrame.map { Self.mapStatus($0.worldMappingStatus) } ?? "not_available"
        let map: ARWorldMap? = await withCheckedContinuation { c in
            arSession.getCurrentWorldMap { map, _ in c.resume(returning: map) }
        }
        var photos: [EvidenceItem] = []
        var jpegs: [(name: String, jpeg: Data)] = []
        for (i, e) in coach.evidence.enumerated() {
            var item = e.item
            if let d = e.jpeg {
                let name = String(format: "ev_%03d.jpg", i + 1)
                item.file = name
                jpegs.append((name, d))
            } else {
                item.file = nil
            }
            photos.append(item)
        }
        // Mesh from before an earlier pause only counts when this session lined up with it.
        let samples = MeshSampleCodec.merge(earlierSamples, MeshSampler.samples(from: arSession))
        var meshFiles = priorMeshFiles
        let part = thisSessionPart ?? "mesh_part\(priorMeshFiles.count + 1).obj"
        if MeshSampler.writeOBJ(from: arSession, to: folder.appendingPathComponent(part)) > 0 {
            meshFiles.append(part)
            thisSessionPart = part
        }
        let record = ScanPauseRecord(pausedAt: Date(), setup: setup, rooms: rooms.count, hasWorldMap: map != nil, mapStatus: status,
                                     photos: photos, meshSamples: samples.count, meshFiles: meshFiles,
                                     parts: (pauseRecord?.parts ?? 0) + 1,
                                     scanSeconds: (pauseRecord?.scanSeconds ?? 0) + coach.elapsed)
        let photoFiles = jpegs
        let ok = await Task.detached(priority: .utility) {
            ScanCheckpoint.writePause(record, map: map, samples: samples, photos: photoFiles, in: folder)
        }.value
        // Nothing needs the camera or LiDAR until the surveyor continues.
        arSession.pause()
        pausing = false
        lastSummary = ok
            ? "Paused with \(rooms.count) room(s) and \(photos.count) photo(s) saved. Continue from the floor page whenever you're back. " + record.resumeAdvice
            : "The rooms are saved, but the map of the space couldn't be written (storage full?). You can still continue later; check that the rooms line up."
        state = .paused
        Haptics.success()
    }

    /// Continues straight away after a pause, in the same session.
    func continueAfterPause() {
        scanNextRoom()
    }

    private static func mapStatus(_ s: ARFrame.WorldMappingStatus) -> String {
        switch s {
        case .mapped: return "mapped"
        case .extending: return "extending"
        case .limited: return "limited"
        case .notAvailable: return "not_available"
        @unknown default: return "limited"
        }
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
        // Photos are encoded in the background during the scan; make sure the last ones are in.
        await coach.waitForPhotos()
        let oldDevices = project.floors.first(where: { $0.id == floorId })?.devices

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

        // True object outlines and heights from the LiDAR mesh (RoomPlan only gives boxes).
        // Mesh points from before a pause count when the sessions were lined up.
        let samples = MeshSampleCodec.merge(earlierSamples, MeshSampler.samples(from: arSession))
        var obstacles = out.obstacles
        let traced = ObjectShape.refine(&obstacles, samples: samples, floorY: out.floorWorldY)

        // Save the raw RoomPlan output next to the project (JSON + USDZ), for 3D use and re-processing.
        var files: [String] = []
        let enc = JSONEncoder()
        // A per-scan stamp keeps earlier scans' files, which older versions of the floor still point at.
        let short = "\(floorId.prefix(8))_\(Int(Date().timeIntervalSince1970))"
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

        // Evidence: photos taken during the scan, the mesh, and object measurements.
        var evidence: [EvidenceItem] = []
        for (i, e) in coach.evidence.enumerated() {
            var item = e.item
            if let data = e.jpeg {
                let name = "ev_\(short)_\(i + 1).jpg"
                if (try? data.write(to: store.assetURL(projectId: projectId, file: name))) != nil { item.file = name }
            }
            evidence.append(item)
        }
        evidence = EvidencePlanner.attach(evidence, walls: out.walls, obstacles: obstacles)
        let meshName = "scan_\(short)_mesh.obj"
        let meshVerts = MeshSampler.writeOBJ(from: arSession, to: store.assetURL(projectId: projectId, file: meshName))
        if meshVerts > 0 {
            files.append(meshName)
            evidence.append(EvidenceItem(id: "ev_mesh", kind: .mesh, file: meshName, objectType: "floor", objectId: floorId,
                                         at: Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                         detail: "LiDAR mesh, \(meshVerts) vertices (OBJ, ARKit world metres)"))
        }
        // Mesh of each part scanned before a pause, kept as evidence too.
        if let checkpointFolder {
            for (i, part) in priorMeshFiles.enumerated() {
                let name = "scan_\(short)_mesh_part\(i + 1).obj"
                let dest = store.assetURL(projectId: projectId, file: name)
                try? FileManager.default.removeItem(at: dest)
                guard (try? FileManager.default.copyItem(at: checkpointFolder.appendingPathComponent(part), to: dest)) != nil else { continue }
                files.append(name)
                evidence.append(EvidenceItem(id: "ev_mesh_part\(i + 1)", kind: .mesh, file: name, objectType: "floor", objectId: floorId,
                                             at: pauseRecord?.pausedAt ?? Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                             detail: "LiDAR mesh scanned before pause \(i + 1) (OBJ, \(relocalized ? "same" : "its own") coordinates)"))
            }
        }
        for o in obstacles where o.shapeSource == "lidar_mesh" {
            evidence.append(EvidenceItem(id: "ev_shape_\(o.id)", kind: .measurement, file: nil, objectType: "obstacle", objectId: o.id,
                                         at: Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                         detail: String(format: "Traced outline %.2f m², height %.2f m (RoomPlan box %.2f m²)",
                                                        abs(polygonArea(o.outline)), o.measuredHeightM ?? o.heightM,
                                                        abs(polygonArea(o.polygon)))))
        }
        // Photos also listed on the wall/object they show. Walls keep the materials and measured
        // thickness an earlier scan of this floor had.
        var photoWalls = out.walls
        let oldWalls = project.floors.first(where: { $0.id == floorId })?.walls ?? []
        let kept = ScanMerge.carryOver(from: oldWalls, into: &photoWalls, library: project.materials)
        for e in evidence where e.kind == .photo {
            guard let file = e.file, let id = e.objectId else { continue }
            if e.objectType == "wall", let i = photoWalls.firstIndex(where: { $0.id == id }) {
                photoWalls[i].photoFiles = (photoWalls[i].photoFiles ?? []) + [file]
            } else if e.objectType == "obstacle", let i = obstacles.firstIndex(where: { $0.id == id }) {
                obstacles[i].photoFiles = (obstacles[i].photoFiles ?? []) + [file]
            }
        }
        let finalWalls = photoWalls
        let finalObstacles = obstacles
        let finalEvidence = evidence
        let finalCoverage = coach.coverage
        let finalUnderlay = coach.underlay

        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.walls = finalWalls
            f.openings = out.openings
            f.obstacles = finalObstacles
            f.evidence = finalEvidence
            f.coverage = finalCoverage
            if let u = finalUnderlay { f.underlay = u }
            f.rooms = out.rooms
            f.floorWorldY = out.floorWorldY
            f.ceilingHeightM = out.ceilingHeightM
            f.scannedAt = Date()
            f.scanFiles = files
            f.scanStats = coach.stats()
        }
        coach.stop()

        // Wall thickness at door/window frames and ceiling heights from the same mesh, with a record each.
        var meshText = ""
        if !samples.isEmpty, let saved = store.project(projectId)?.floors.first(where: { $0.id == floorId }) {
            let th = MeshAnalysis.thicknessAtOpenings(samples: samples, floor: saved)
            let ce = MeshAnalysis.ceilingHeights(samples: samples, floor: saved)
            var applied = (walls: 0, rooms: 0)
            let now = Date()
            let records: [EvidenceItem] = th.map { r in
                EvidenceItem(id: "ev_th_\(r.openingId)", kind: .measurement, file: nil, objectType: "wall",
                             objectId: r.wallId, at: now, cameraPosition: nil, cameraHeadingRad: nil,
                             detail: String(format: "Thickness %.0f cm from %ld mesh points, confidence %.2f", r.thicknessM * 100,
                                            r.samples, r.confidence) + " at \(r.openingId) (\(r.note))")
            } + ce.map { c in
                EvidenceItem(id: "ev_ceil_\(c.roomId)", kind: .measurement, file: nil, objectType: "room",
                             objectId: c.roomId, at: now, cameraPosition: nil, cameraHeadingRad: nil,
                             detail: String(format: "Ceiling %.2f m from %ld mesh points", c.heightM, c.samples))
            }
            store.updateFloor(projectId: projectId, floorId: floorId) { f in
                applied = MeshAnalysis.apply(thickness: th, ceilings: ce, to: &f)
                f.evidence = (f.evidence ?? []) + records
            }
            meshText = " Mesh: thickness on \(applied.walls) wall(s), ceiling in \(applied.rooms) room(s), \(traced) object outline(s) traced."
        }

        var outlineText = ""
        if let saved = store.project(projectId)?.floors.first(where: { $0.id == floorId }) {
            let o = FloorOutlineBuilder.build(floor: saved)
            let area = String(format: "%.0f", o.areaM2)
            outlineText = o.isClosed ? "\(area) m² inside a closed outline. " : "\(area) m² inside the outline, \(o.openEnds.count) gap(s). "
        }
        let counts = "\(out.walls.count) walls, \(out.openings.count) doors/windows/openings, \(out.obstacles.count) objects. "
        let thickness = "Thickness measured on \(out.pairsFound) wall(s) from both faces.\(mergeNote)"
        let photos = finalEvidence.filter { $0.kind == .photo && $0.file != nil }.count
        let coveragePct = Int((coach.coverageFraction * 100).rounded())
        let keptText = kept.matched > 0 ? " Kept \(kept.materials) material(s) and \(kept.thickness) measured thickness(es) from the earlier scan." : ""
        // IT and IoT devices: what the camera saw during the scan, plus RoomPlan's objects and
        // small things under the ceiling in the LiDAR mesh (one pass, after the scan).
        var deviceText = ""
        let settings = AppSettingsStore.shared.settings
        if settings.detectionMode != .off, let saved = store.project(projectId)?.floors.first(where: { $0.id == floorId }) {
            let found = Self.detectDevices(fusion: coach.fusion, floor: saved, samples: samples, floorY: out.floorWorldY,
                                           minConfidence: settings.detectionMinConfidence, evidence: saved.evidence ?? [],
                                           old: oldDevices)
            store.updateFloor(projectId: projectId, floorId: floorId) { f in
                f.devices = found.devices.isEmpty ? nil : found.devices
                f.evidence = found.evidence.isEmpty ? nil : found.evidence
            }
            devicesFound = found.devices.filter { $0.status == .suggested }.count
            let passes = coach.detectionPasses
            deviceText = " \(found.devices.filter { $0.status != .rejected }.count) IT/IoT device(s) found"
                + (passes > 0 ? " (\(passes) camera passes)." : ".")
        }
        writtenFiles = Set(files + finalEvidence.compactMap { $0.file })
        var versionText = ""
        if settings.reviewAfterScan {
            needsReview = true
            savedVersion = ScanReview.saveScanVersion(store: store, projectId: projectId, floorId: floorId, label: versionLabel)
            versionText = (savedVersion.map { " Saved as \($0.title)." } ?? "")
                + " Review the scan to confirm devices and choose what to keep."
        } else {
            versionText = " " + ScanReview.complete(store: store, projectId: projectId, floorId: floorId, deletable: writtenFiles,
                                                     retention: settings.retention, versionLabel: versionLabel)
        }
        let resumedText: String
        if resumedRooms > 0 && rooms.count > resumedRooms {
            resumedText = fromEarlierSession && relocalized
                ? " \(resumedRooms) room(s) came from the paused scan and were lined up with its saved map."
                : " \(resumedRooms) room(s) came from an earlier session; check that they line up with the rooms scanned after it."
        } else {
            resumedText = ""
        }
        lastSummary = counts + outlineText + thickness + meshText + keptText + " \(photos) photo(s) saved as evidence. Coverage \(coveragePct)%."
            + deviceText + versionText + resumedText
        ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
        // The photos are on disk now; drop the in-memory copies (tens of MB on a long scan).
        coach.releaseMemory()
        state = .finished
    }

    /// Finishes the review: applies what to keep, turns confirmed APs into APs, saves the version.
    /// The version this scan saved when it finished (amended after the review).
    private(set) var savedVersion: ScanVersion?
    private var versionLabel: String { setup.mode == .blueprintAssisted ? "Scan over blueprint" : "Scan" }

    func completeReview(store: ProjectStore, retention: ScanRetention) {
        guard needsReview else { return }
        needsReview = false
        let text = ScanReview.complete(store: store, projectId: projectId, floorId: floorId, deletable: writtenFiles,
                                       retention: retention, versionLabel: versionLabel, amending: savedVersion?.number)
        lastSummary = (lastSummary ?? "") + " " + text
    }

    /// Devices for the saved floor from the live sightings, RoomPlan objects and the LiDAR mesh,
    /// with the decisions of earlier scans kept and device photos attached.
    static func detectDevices(fusion live: DeviceFusion, floor: Floor, samples: [MeshSample], floorY: Double, minConfidence: Double,
                              evidence: [EvidenceItem], old: [DetectedDevice]?) -> (devices: [DetectedDevice], evidence: [EvidenceItem]) {
        var fusion = live
        var obstacleOf: [String: String] = [:]   // track id -> obstacle id
        for (o, oid) in RoomPlanDevices.observations(from: floor.obstacles, floorY: floorY) {
            if let r = fusion.add(o) { obstacleOf[fusion.tracks[r.index].id] = oid }
        }
        if !samples.isEmpty {
            let ceilingAt: (Vec2) -> Double? = { p in
                floor.rooms.first { $0.polygon.count >= 3 && pointInPolygon(p, $0.polygon) }?.ceilingHeightM ?? floor.ceilingHeightM
            }
            for c in CeilingDevices.find(samples: samples, floorY: floorY, walls: floor.walls, ceilingAt: ceilingAt) {
                fusion.add(CeilingDevices.observation(c, floorY: floorY))
            }
        }
        var fresh = fusion.devices(floorY: floorY, minConfidence: minConfidence)
        let photos = Dictionary(evidence.filter { $0.objectType == "device" && $0.file != nil }.map { ($0.objectId ?? "", $0.file!) },
                                uniquingKeysWith: { a, _ in a })
        for i in fresh.indices {
            let track = String(fresh[i].id.dropFirst("dev_".count))
            fresh[i].photoFile = photos[track]
            fresh[i].linkedObstacleId = obstacleOf[track]
        }
        var out = DevicePromotion.carryOver(old: old ?? [], new: fresh)
        DevicePromotion.renumber(&out, existing: out.map { $0.id })
        // Point the device photos at the final ids.
        var finalId: [String: String] = [:]
        for i in fresh.indices { finalId[String(fresh[i].id.dropFirst("dev_".count))] = out[i].id }
        let ev = evidence.map { e -> EvidenceItem in
            guard e.objectType == "device", let id = e.objectId, let f = finalId[id] else { return e }
            var e = e; e.objectId = f; return e
        }
        return (out, ev)
    }
}

/// Keeps the live AR sessions of floors scanned since the app started, so AR annotation
/// can reuse the scan's coordinate frame.
@MainActor
final class LiveScanSessions: ObservableObject {
    static let shared = LiveScanSessions()
    @Published private(set) var sessions: [String: FloorScanSession] = [:]   // floorId -> session
    /// Floor ids, oldest first.
    private var order: [String] = []
    /// Each kept session holds an ARSession with its world map, RoomPlan rooms and the LiDAR mesh.
    /// Keeping every floor scanned since launch let memory climb all day, so only the latest
    /// few are kept for AR marking.
    private let maxKept = 2

    func start(projectId: String, floorId: String, setup: ScanSetup = ScanSetup(), underlay: BlueprintUnderlay? = nil) -> FloorScanSession {
        // Only one ARSession can run at a time. Older floors' sessions are paused; ARKit tries to
        // relocalize when one is resumed, but the frame may not line up perfectly afterwards.
        for s in sessions.values { s.arSession.pause() }
        let s = FloorScanSession(projectId: projectId, floorId: floorId, setup: setup, underlay: underlay)
        sessions[floorId] = s
        order.removeAll { $0 == floorId }
        order.append(floorId)
        while order.count > maxKept { sessions[order.removeFirst()] = nil }
        return s
    }

    func session(for floorId: String) -> FloorScanSession? {
        guard let s = sessions[floorId], s.state == .finished else { return nil }
        return s
    }

    func discard(floorId: String) {
        sessions[floorId]?.arSession.pause()
        sessions[floorId] = nil
        order.removeAll { $0 == floorId }
    }
}
