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
        case placing          // Add rooms: the surveyor places the new rooms on the plan by hand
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

    @Published var state: State = .ready {
        didSet {
            // Add rooms: where the session starts (the doorway), for lining it up by its walls.
            if appendMode, state == .scanning, appendStartCamera == nil { appendStartCamera = coach.camera?.position }
        }
    }
    /// Camera position when this session's first room began (Add rooms), in the session's coordinates.
    var appendStartCamera: Vec2?
    /// Patching one room: only this room of the floor is replaced (RoomPatch).
    var patchRoomId: String?

    // Add rooms: a floor scanned in several sessions (RoomAppend, AppendAlignment).
    /// The new rooms are added to the floor instead of replacing it.
    var appendMode = false
    /// Where the surveyor starts (a doorway into unscanned space), in plan coordinates.
    var appendNear: Vec2?
    /// The area map the session lines up with (nil: the floor's own map, or none).
    var lineUpArea: FloorMapStore.AreaRecord?
    /// Earlier rooms drawn faintly on the live plan once lined up, in this session's coordinates.
    @Published private(set) var ghostWalls: [Wall] = []
    @Published private(set) var ghostRooms: [[Vec2]] = []
    @Published private(set) var ghostTarget: Vec2?
    /// The floor as it was when the session started, for the overlay.
    var ghostSource: Floor?
    /// Waiting for the surveyor to place the new rooms by hand.
    @Published var placement: PendingPlacement?
    /// Label for the version an Add rooms session saves.
    var appendVersionLabel: String?
    /// A short note for the scan screen ("Tracking was lost, so the room restarted").
    @Published var scanNotice: String?
    /// Automatic restarts after RoomPlan lost tracking, since the last room was captured.
    private var trackingRetries = 0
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
    var writtenFiles: Set<String> = []
    /// Devices found by this scan (for the Review button).
    @Published var devicesFound = 0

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
    /// What the session is lining up with before the first room.
    enum RelocalizeTarget { case pausedScan, floorMap }
    private(set) var relocalizeTarget: RelocalizeTarget = .pausedScan
    /// This session's coordinates are the floor's: it lined up with the floor's saved map
    /// (FloorMapStore), or continued a paused scan that had. Decides whether the finished scan
    /// needs lining up by its walls (ScanAlignment).
    private(set) var inFloorFrame = false
    /// How the finished scan was lined up with the floor's earlier plan.
    @Published var alignment: ScanAlignment?
    /// The step running while the floor is being finished, for the progress line.
    @Published var finishStep: String?
    /// This session's AR coordinates are the floor's plan coordinates, so AR marking can use the
    /// live session. False after the scan was moved onto the old plan by a wall fit; AR marking
    /// then lines up with the floor's saved map instead.
    var arFrameMatchesFloor: Bool { alignment?.transform == nil }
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
        trackingRetries = 0
        scanNotice = nil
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
        relocalizeTarget = .pausedScan
        relocalizing = loaded.map != nil
        // Without a map to line up with, the new rooms start in their own coordinates.
        inFloorFrame = loaded.map != nil && (loaded.record.inFloorFrame ?? false)
    }

    /// A re-scan: line up with the floor's saved map before the first room, so the new rooms land
    /// in the floor's coordinates and materials, thickness and devices carry over reliably.
    func lineUp(withFloorMap map: ARWorldMap) {
        relocalizeMap = map
        relocalizeTarget = .floorMap
        relocalizing = true
    }

    /// Add rooms: line up with the map of the area the surveyor starts in (or the floor's map).
    func lineUp(forAddRooms l: FloorMapStore.LineUpMap) {
        relocalizeMap = l.map
        relocalizeTarget = .floorMap
        relocalizing = true
        lineUpArea = l.area
    }

    /// The earlier rooms in this session's coordinates, for the live plan. Built once, when the
    /// session lines up (a few hundred segments; drawing them is a single path per frame).
    func buildGhost() {
        guard let f = ghostSource, f.hasGeometry else { return }
        let back = (lineUpArea?.transform ?? .identity).inverse
        ghostWalls = f.walls.map { w in
            var x = w
            x.start = back.apply(w.start)
            x.end = back.apply(w.end)
            return x
        }
        ghostRooms = f.rooms.filter { $0.polygon.count >= 3 }.map { $0.polygon.map(back.apply) }
        ghostTarget = appendNear.map(back.apply)
    }

    /// Called by the capture screen when lining up ends: `ok` when ARKit relocalised, false when
    /// the surveyor chose to go on without it.
    func relocalizationEnded(ok: Bool) {
        relocalizeMap = nil
        relocalizing = false
        switch relocalizeTarget {
        case .pausedScan:
            relocalized = ok
            if !ok { inFloorFrame = false }
        case .floorMap:
            inFloorFrame = ok
            if !ok { lineUpArea = nil }
        }
        if appendMode {
            if inFloorFrame { buildGhost() }
            saveAppendCheckpoint()
        }
        if ok {
            Haptics.success()
            if patchRoomId == nil { scanNotice = nil }
        } else if appendMode {
            scanNotice = "Scanning without lining up first. Scan a few metres of the room you came from first: the new rooms are matched to its walls when you finish, or you place them by hand."
        } else if patchRoomId != nil {
            scanNotice = "Scanning without lining up first. The room is matched to the walls around it when you finish."
        } else {
            scanNotice = relocalizeTarget == .floorMap
                ? "Scanning without lining up first. The new scan is matched to the floor's walls when it finishes."
                : "Scanning without lining up first. New rooms get their own coordinates."
        }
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
        // The mesh is read and written off the main thread (it can be several MB). Anchors never
        // change once ARKit hands them out, so they are safe to read there.
        let anchors = arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        let earlier = earlierSamples   // mesh from before an earlier pause, when this session lined up with it
        let part = thisSessionPart ?? "mesh_part\(priorMeshFiles.count + 1).obj"
        let mesh = await Task.detached(priority: .utility) { () -> (samples: [MeshSample], wrote: Bool) in
            let samples = MeshSampleCodec.merge(earlier, MeshSampler.samplesWithStep(anchors: anchors, maxSamples: 600_000).samples)
            let wrote = MeshSampler.writeOBJ(anchors: anchors, to: folder.appendingPathComponent(part)) > 0
            return (samples, wrote)
        }.value
        var meshFiles = priorMeshFiles
        if mesh.wrote {
            if !meshFiles.contains(part) { meshFiles.append(part) }
            thisSessionPart = part
        }
        if appendMode { saveAppendCheckpoint() }
        let record = ScanPauseRecord(pausedAt: Date(), setup: setup, rooms: rooms.count, hasWorldMap: map != nil, mapStatus: status,
                                     photos: photos, meshSamples: mesh.samples.count, meshFiles: meshFiles,
                                     parts: (pauseRecord?.parts ?? 0) + 1,
                                     scanSeconds: (pauseRecord?.scanSeconds ?? 0) + coach.elapsed,
                                     inFloorFrame: inFloorFrame)
        let photoFiles = jpegs
        let samples = mesh.samples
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

    static func mapStatus(_ s: ARFrame.WorldMappingStatus) -> String {
        switch s {
        case .mapped: return "mapped"
        case .extending: return "extending"
        case .limited: return "limited"
        case .notAvailable: return "not_available"
        @unknown default: return "limited"
        }
    }

    func roomFailed(_ error: Error) {
        // RoomPlan stops for good when ARKit loses tracking (a black camera, then "World tracking
        // failure"). Recover once on our own; after that, say what helps and offer to try again.
        if Self.isTrackingFailure(error), trackingRetries < 1 {
            trackingRetries += 1
            retryRoom()
            scanNotice = "Tracking was lost, so this room restarted. Keep the camera on lit, textured surfaces and move slowly."
            return
        }
        state = .failed(Self.isTrackingFailure(error)
            ? "The camera lost track of where it is. This happens in dim light, on blank walls or with fast movement. Try this room again; the rooms already captured are kept."
            : error.localizedDescription)
    }

    static func isTrackingFailure(_ error: Error) -> Bool {
        if let e = error as? RoomCaptureSession.CaptureError, case .worldTrackingFailure = e { return true }
        return error.localizedDescription.localizedCaseInsensitiveContains("tracking")
    }

    /// Starts the current room again after a failure. Before any room of this session, tracking
    /// restarts from scratch (there is nothing to stay lined up with). After one, the AR session
    /// keeps running so the next attempt stays in the same coordinates as the captured rooms.
    func retryRoom() {
        let noRoomsYet = rooms.count == resumedRooms
        if noRoomsYet {
            RoomCaptureViewController.restartTracking(arSession)
            appendStartCamera = nil
            // A fresh start loses any lining up done before the first room.
            relocalizeMap = nil
            relocalizing = false
            if inFloorFrame { inFloorFrame = false }
            if fromEarlierSession { relocalized = false }
        }
        scanNextRoom()
    }

    func scanNextRoom() {
        captureGeneration += 1
        state = .ready
    }

    /// Merges all rooms, converts them into the floor model, saves raw RoomPlan files, and stores
    /// the floor. The heavy part runs off the main thread (FloorAssembler) and the result is
    /// applied in one save, so the screen stays responsive at the end of a long scan.
    func finish(store: ProjectStore) async {
        guard !rooms.isEmpty, let project = store.project(projectId) else {
            state = .failed("Nothing scanned yet.")
            return
        }
        state = .merging
        finishStep = "Merging rooms…"
        // Photos are encoded in the background during the scan; make sure the last ones are in.
        await coach.waitForPhotos()
        let fullOldFloor = project.floors.first(where: { $0.id == floorId })
            ?? Floor(id: floorId, name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        // A room patch lines up with, and carries over from, only the plan around that room.
        let oldFloor = patchRoomId.flatMap { RoomPatch.neighbourhood(of: fullOldFloor, roomId: $0) } ?? fullOldFloor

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

        // Take what the background work needs from ARKit now. Mesh anchors never change once
        // ARKit hands them out, so they are safe to read off the main thread; the frame itself
        // is let go at once (holding ARFrames stalls ARKit).
        let anchors = arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        // The map of the space, saved for the floor below when it describes the floor's coordinates.
        let worldMap = await arSession.floorWorldMap()
        let settings = AppSettingsStore.shared.settings
        // A per-scan stamp keeps earlier scans' files, which older versions of the floor still point at.
        let stamp = "\(floorId.prefix(8))_\(Int(Date().timeIntervalSince1970))"
        let input = FloorAssembler.Input(
            walls: walls, doors: doors, windows: windows, openings: openings, floors: floors, objects: objects,
            capturedRooms: capturedRooms, rawRooms: rooms, structure: structure, library: project.materials,
            anchors: anchors, earlierSamples: earlierSamples, evidence: coach.evidence, coverage: coach.coverage,
            // Only a blueprint aligned during this scan is in this scan's coordinates; otherwise the
            // floor keeps the one it has.
            underlay: alignPairs.count >= 2 ? coach.underlay : nil, fusion: coach.fusion, stats: coach.stats(),
            oldFloor: oldFloor, inFloorFrame: inFloorFrame,
            detectionOn: settings.detectionMode != .off, detectionMinConfidence: settings.detectionMinConfidence,
            environment: setup.environment,
            construction: project.siteDefaults?.construction
                ?? ConstructionProfile.suggested(environment: setup.environment ?? oldFloor.surveyEnvironment,
                                                 region: Locale.current.region?.identifier),
            assetsFolder: store.assetsFolder(for: projectId), stamp: stamp,
            checkpointFolder: checkpointFolder, priorMeshFiles: priorMeshFiles, pausedAt: pauseRecord?.pausedAt,
            relocalizedToPause: relocalized,
            append: appendMode && fullOldFloor.hasGeometry
                ? FloorAssembler.AppendHints(near: appendNear, areaTransform: inFloorFrame ? lineUpArea?.transform : nil,
                                           startInSession: appendStartCamera) : nil)
        coach.stop()
        finishStep = "Building the plan, measuring from the mesh and finding devices…"
        let result = await Task.detached(priority: .userInitiated) { FloorAssembler.run(input) }.value
        finishStep = "Saving…"

        if let roomId = patchRoomId {
            applyPatch(result, roomId: roomId, onto: fullOldFloor, store: store, settings: settings)
            return
        }
        if result.append != nil {
            applyAppend(result, worldMap: worldMap, store: store, settings: settings)
            return
        }

        // One save for the whole floor (each save diffs the site for the audit log).
        let built = result.floor
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.walls = built.walls
            f.openings = built.openings
            f.obstacles = built.obstacles
            f.evidence = built.evidence
            f.coverage = built.coverage
            f.underlay = built.underlay
            f.rooms = built.rooms
            f.floorWorldY = built.floorWorldY
            f.ceilingHeightM = built.ceilingHeightM
            f.scannedAt = built.scannedAt
            f.scanFiles = built.scanFiles
            f.scanStats = built.scanStats
            f.devices = built.devices
            f.scanFrameId = built.scanFrameId
            f.surveyEnvironment = built.surveyEnvironment
            f.anchors = built.anchors
            // A scan of the whole floor replaces the rooms every earlier session added.
            f.scanSessions = nil
        }
        alignment = result.alignment
        devicesFound = result.devicesSuggested

        // The map describes the floor's coordinates unless the scan was moved onto the old plan
        // (then the old map still does, and is kept).
        if result.alignment.newMapMatchesFloor, let map = worldMap.map, let frame = built.scanFrameId {
            FloorMapStore.save(map, mapStatus: worldMap.status, frameId: frame, projectId: projectId, floorId: floorId, store: store)
        }

        let counts = "\(result.counts.walls) walls, \(result.counts.openings) doors/windows/openings, \(result.counts.objects) objects. "
        let thickness = "Thickness measured on \(result.pairsFound) wall(s) from both faces.\(mergeNote)"
        let meshText = result.meshApplied.map {
            " Mesh: thickness on \($0.walls) wall(s), ceiling in \($0.rooms) room(s), \(result.traced) object outline(s) traced."
        } ?? ""
        let kept = result.kept
        let keptText = kept.matched > 0 ? " Kept \(kept.materials) material(s) and \(kept.thickness) measured thickness(es) from the earlier scan." : ""
        let meshObjects = result.objectsFromMesh > 0
            ? " Added \(result.objectsFromMesh) desk(s) and chair(s) RoomPlan missed, from the LiDAR mesh." : ""
        let mats = result.materials
        let materialText = mats.suggested > 0
            ? " Suggested a material for \(mats.suggested) wall(s)" + (mats.withPhoto > 0 ? " (\(mats.withPhoto) from their photo)" : "")
                + ". Confirm them under Confirm materials."
            : ""
        let photos = (built.evidence ?? []).filter { $0.kind == .photo && $0.file != nil }.count
        let coveragePct = Int((coach.coverageFraction * 100).rounded())
        var deviceText = ""
        if settings.detectionMode != .off {
            let passes = coach.detectionPasses
            deviceText = " \(result.devicesShown) IT/IoT device(s) found" + (passes > 0 ? " (\(passes) camera passes)." : ".")
        }
        let failText = result.failures.isEmpty ? ""
            : " Couldn't save " + result.failures.joined(separator: ", ") + " (is the phone's storage full?). The plan itself is saved."
        writtenFiles = Set(result.files + (built.evidence ?? []).compactMap { $0.file })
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
        lastSummary = counts + result.outlineText + thickness + meshText + meshObjects + keptText + materialText + result.alignment.summary
            + " \(photos) photo(s) saved as evidence. Coverage \(coveragePct)%." + deviceText + failText + versionText + resumedText
        ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
        // The photos are on disk now; drop the in-memory copies (tens of MB on a long scan).
        coach.releaseMemory()
        finishStep = nil
        state = .finished
    }

    /// Puts a patch scan of one room into the floor. Needs the scan to be in the floor's
    /// coordinates; otherwise nothing changes and the surveyor is told why.
    private func applyPatch(_ result: FloorAssembler.Output, roomId: String, onto old: Floor, store: ProjectStore, settings: AppSettings) {
        var lined = result.alignment.carriesOver
        if case .firstScan = result.alignment { lined = false }
        guard lined, let patched = RoomPatch.apply(patch: result.floor, onto: old, roomId: roomId) else {
            coach.releaseMemory()
            finishStep = nil
            state = .failed("This room couldn't be lined up with the floor's plan, so nothing was changed. Start inside the room, "
                            + "point the camera at its walls for a few seconds before scanning, or re-scan the whole floor.")
            return
        }
        alignment = result.alignment
        let f2 = patched.floor
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.walls = f2.walls
            f.openings = f2.openings
            f.obstacles = f2.obstacles
            f.rooms = f2.rooms
            f.devices = f2.devices
            f.evidence = f2.evidence
            f.scanFiles = f2.scanFiles
            f.scannedAt = f2.scannedAt
        }
        devicesFound = result.devicesSuggested
        writtenFiles = Set(result.files + (result.floor.evidence ?? []).compactMap { $0.file })
        let label = "Patch: \(patched.report.roomName)"
        let versionText: String
        if settings.reviewAfterScan {
            needsReview = true
            savedVersion = ScanReview.saveScanVersion(store: store, projectId: projectId, floorId: floorId, label: label)
            versionText = (savedVersion.map { " Saved as \($0.title)." } ?? "") + " Review the scan to confirm devices and choose what to keep."
        } else {
            versionText = " " + ScanReview.complete(store: store, projectId: projectId, floorId: floorId, deletable: writtenFiles,
                                                     retention: settings.retention, versionLabel: label)
        }
        lastSummary = patched.report.summary + result.alignment.summary + versionText
        ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
        coach.releaseMemory()
        finishStep = nil
        state = .finished
    }

    /// Finishes the review: applies what to keep, turns confirmed APs into APs, saves the version.
    /// The version this scan saved when it finished (amended after the review).
    var savedVersion: ScanVersion?
    var versionLabel: String { appendVersionLabel ?? (setup.mode == .blueprintAssisted ? "Scan over blueprint" : "Scan") }

    func completeReview(store: ProjectStore, retention: ScanRetention) {
        guard needsReview else { return }
        needsReview = false
        let text = ScanReview.complete(store: store, projectId: projectId, floorId: floorId, deletable: writtenFiles,
                                       retention: retention, versionLabel: versionLabel, amending: savedVersion?.number)
        lastSummary = (lastSummary ?? "") + " " + text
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
        guard let s = sessions[floorId], s.state == .finished, s.arFrameMatchesFloor else { return nil }
        return s
    }

    func discard(floorId: String) {
        sessions[floorId]?.arSession.pause()
        sessions[floorId] = nil
        order.removeAll { $0 == floorId }
    }
}
