import SwiftUI
import Foundation
import ARKit
import RoomPlan
import CoreImage
import ImageIO

/// What RoomPlan has seen so far in the room being scanned, as plan-frame values.
struct LiveRoomSnapshot {
    var walls: [Wall]
    var openings: [LiveScanMap.Segment]
    var doors: Int
    var windows: Int
    var openingCount: Int
    var objects: Int
    var hasFloor: Bool
    /// Objects as RoomPlan boxes, for the live map and the object filter.
    var objectShapes: [Obstacle] = []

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
        objectShapes = room.objects.enumerated().map { i, o in
            Obstacle(id: "lo\(i)", category: RoomPlanConverter.categoryName(o.category), materialId: MaterialLibrary.unknownId,
                     materialSource: .none, polygon: RoomPlanConverter.boxPolygon(of: o), heightM: Double(o.dimensions.y),
                     baseM: 0, detectionConfidence: RoomPlanConverter.confidenceString(o.confidence))
        }
    }
}

/// Fast-changing scan values (camera pose, clock), observed only by the views that draw them.
@MainActor
final class ScanTicker: ObservableObject {
    @Published var camera: ScanCoach.CameraPose?
    @Published var elapsed: TimeInterval = 0
}

/// Lets a small part of a view watch the ticker without making the whole screen redraw.
struct TickerReader<Content: View>: View {
    @ObservedObject var ticker: ScanTicker
    @ViewBuilder var content: (ScanTicker) -> Content
    var body: some View { content(ticker) }
}

/// Live guidance for the scan HUD: coverage by confidence, coaching, checklists and the stitched floor so far.
@MainActor
final class ScanCoach: ObservableObject {
    struct CameraPose: Equatable { var position: Vec2; var heading: Double }

    @Published private(set) var live = LiveRoomSnapshot.empty
    @Published private(set) var finishedWalls: [Wall] = []
    @Published private(set) var finishedRooms = 0
    @Published private(set) var instruction: String?
    /// The camera pose and the clock change several times a second. They live in their own
    /// small object so only the plan map and the clock redraw for them, not the whole scan screen.
    let ticker = ScanTicker()
    var camera: CameraPose? { ticker.camera }
    var elapsed: TimeInterval { ticker.elapsed }

    private(set) var instructionCounts: [String: Int] = [:]
    private var lastInstruction: String?
    private let startedAt = Date()
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    weak var arSession: ARSession?

    // Power: everything below runs on the main thread or feeds a redraw, so it is paced by the
    // power tier (PowerPolicy). RoomPlan and ARKit themselves are never slowed down.
    private var budget = PowerTier.full.budget
    private var coverageThrottle = Throttle()
    private var evidenceThrottle = Throttle()
    private var liveThrottle = Throttle()
    private var pendingLive: CapturedRoom?
    private var coverageBusy = false
    /// The Coverage camera look is showing, so overlay points are worth computing.
    var wantsOverlayPoints = false
    private static let work = DispatchQueue(label: "sitescan.scancoach", qos: .userInitiated)
    private static let photoQueue = DispatchQueue(label: "sitescan.scancoach.photos", qos: .utility)

    // MARK: New scan flows: coverage, camera overlay, blueprint, evidence, filters

    /// A mesh point for the camera overlay, coloured by the coverage of its cell.
    struct OverlayPoint {
        var world: SIMD3<Float>
        var quality: CoverageGrid.Quality
        var cls: MeshClass
    }

    var setup = ScanSetup()
    /// The floor's blueprint; gets its alignment during the scan.
    @Published var underlay: BlueprintUnderlay?
    @Published private(set) var coverage = CoverageGrid()
    /// Share of the target area (aligned blueprint outline, else the outline scanned so far) at fair or better.
    @Published private(set) var coverageFraction: Double = 0
    @Published private(set) var overlayPoints: [OverlayPoint] = []
    @Published var filter = ObjectFilter()
    @Published private(set) var evidenceCount = 0
    @Published private(set) var prompt: String?
    @Published private(set) var lastCaptureNote: String?
    /// Photos taken so far (JPEG in memory until the floor is saved).
    private(set) var evidence: [(item: EvidenceItem, jpeg: Data?)] = []
    private var photographed: Set<String> = []
    private var ticks = 0
    /// Camera-path coverage, used when the session exposes no LiDAR mesh anchors.
    private var walkedGrid = CoverageGrid()
    /// False until mesh anchors show up (RoomPlan may not expose them on every iOS version).
    @Published private(set) var meshAvailable = false
    private static let ciContext = CIContext()
    /// Upper bound for automatic photos, so a long scan doesn't fill memory.
    let maxAutoPhotos = 150

    // MARK: Device detection (IT and IoT equipment)

    /// When detection runs (Settings › Device detection). Live passes are paced by the power tier.
    var detectionMode: DetectionMode = .off
    var detectionMinConfidence = 0.35
    /// One photo per new device, at most `maxDevicePhotos` per scan.
    var detectionPhotos = true
    let maxDevicePhotos = 40
    private var detector: DeviceDetector?
    private var detectionThrottle = Throttle()
    /// Every sighting so far, merged into devices. Read when the floor is saved.
    private(set) var fusion = DeviceFusion()
    @Published private(set) var deviceCount = 0
    /// Category of the last device found, for the HUD.
    @Published private(set) var lastDevice: String?
    private var devicePhotoCount = 0

    /// Turns on live detection (call before the scan starts).
    func enableDetection(mode: DetectionMode, minConfidence: Double, photos: Bool) {
        detectionMode = mode
        detectionMinConfidence = minConfidence
        detectionPhotos = photos
        detector = mode == .live ? DeviceDetector() : nil
    }

    /// Live passes run so far (for the summary).
    var detectionPasses: Int { detector?.passes ?? 0 }

    private func runDetection(now: TimeInterval) {
        guard detectionMode == .live, budget.detectionAllowed, let d = detector, !d.busy,
              let s = arSession, let frame = s.currentFrame else { return }
        // Blurry frames read badly and cost the same: only when tracking is good.
        guard case .normal = frame.camera.trackingState else { return }
        guard detectionThrottle.ready(at: now, every: budget.detectionS) else { return }
        d.process(frame: frame, session: s) { [weak self] obs in self?.ingest(obs) }
    }

    private func ingest(_ obs: [DeviceObservation]) {
        guard !obs.isEmpty else { return }
        var newest: DeviceCategory?
        for o in obs {
            guard let r = fusion.add(o) else { continue }
            let t = fusion.tracks[r.index]
            if r.isNew || (!t.photoTaken && t.confidence >= 0.5) {
                if t.confidence >= detectionMinConfidence { newest = t.category }
                if detectionPhotos, !t.photoTaken, t.confidence >= 0.45, devicePhotoCount < maxDevicePhotos, pendingPhotos < 3,
                   let frame = arSession?.currentFrame, let cam = camera {
                    devicePhotoCount += 1
                    fusion.markPhotoTaken(r.index)
                    capture(frame, cam: cam, objectType: "device", objectId: t.id, detail: t.category.title, source: "auto",
                            crop: Self.cropRect(for: t.world, frame: frame))
                }
            }
        }
        let count = fusion.tracks.filter { $0.confidence >= detectionMinConfidence }.count
        if count != deviceCount { deviceCount = count }
        if let newest { lastDevice = newest.title }
    }

    // Derived from the live room and finished rooms. Kept as stored values, rebuilt only when
    // RoomPlan's walls change, because the scan screen reads them on every redraw.
    @Published private(set) var roomChecklist: [ScanCheckItem] = []
    @Published private(set) var floorChecklist: [ScanCheckItem] = []
    @Published private(set) var openEnds: [Vec2] = []
    /// Stitched outline of the finished rooms plus the live room (empty before the first room is done).
    @Published private(set) var outlineSoFar: [Vec2] = []
    private(set) var floorSoFar = Floor(id: "scan", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
    private var outlineAll: [Vec2] = []

    /// Rebuilds the derived values above. Called when the live room or the finished rooms change.
    /// The room checklist is cheap and updates at once. The stitched outline rasterises the whole
    /// floor, which grows with every room, so it runs on a background queue: one build at a
    /// time, and changes that arrive meanwhile are folded into a single follow-up build. Before
    /// this ran on the main thread up to four times a second and froze the scan screen after a
    /// few rooms.
    private func rebuildDerived() {
        let checklist = ScanCompleteness.room(walls: live.walls, doors: live.doors, windows: live.windows,
                                              openings: live.openingCount, hasFloor: live.hasFloor, objects: live.objects)
        if checklist != roomChecklist { roomChecklist = checklist }
        guard !derivedBusy else { derivedDirty = true; return }
        derivedBusy = true
        derivedDirty = false
        let finished = finishedWalls, liveWalls = live.walls, rooms = finishedRooms
        Self.derivedQueue.async { [weak self] in
            let d = Self.derive(finished: finished, live: liveWalls, rooms: rooms)
            DispatchQueue.main.async {
                guard let self else { return }
                self.derivedBusy = false
                self.floorSoFar = d.floor
                self.outlineAll = d.outline
                if d.checklist != self.floorChecklist { self.floorChecklist = d.checklist }
                let shown = self.finishedRooms > 0 ? d.outline : []
                if shown != self.outlineSoFar { self.outlineSoFar = shown }
                if d.openEnds != self.openEnds { self.openEnds = d.openEnds }
                if self.derivedDirty { self.rebuildDerived() }
            }
        }
    }

    private struct Derived {
        var floor: Floor
        var outline: [Vec2]
        var checklist: [ScanCheckItem]
        var openEnds: [Vec2]
    }

    private static let derivedQueue = DispatchQueue(label: "sitescan.scancoach.derived", qos: .userInitiated)
    private var derivedBusy = false
    private var derivedDirty = false

    nonisolated private static func derive(finished: [Wall], live: [Wall], rooms: Int) -> Derived {
        // Live preview resolution: about 15 cm cells, a fraction of the work of the saved outline
        // (the saved floor is still built at full resolution when the scan finishes).
        let liveOutline = FloorOutlineBuilder.Options(maxCells: 60_000, minCellM: 0.15)
        var f = Floor(id: "scan", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.walls = WallThicknessEstimator.pairFaces(finished + live.map { w in
            var w = w; w.id = "c" + w.id; return w
        }).walls
        let outline: FloorOutline? = finished.count + live.count >= 3 ? FloorOutlineBuilder.build(floor: f, options: liveOutline) : nil
        let checklist = ScanCompleteness.floor(f, roomsScanned: rooms, outline: outline)
        var ends: [Vec2] = []
        if live.count >= 3 {
            var lf = Floor(id: "live", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
            lf.walls = live
            ends = FloorOutlineBuilder.build(floor: lf, options: liveOutline).openEnds
        }
        return Derived(floor: f, outline: outline?.polygon ?? [], checklist: checklist, openEnds: ends)
    }

    func start() {
        rebuildDerived()
        schedule(budget.coachTickS)
    }

    func stop() { timer?.invalidate(); timer = nil; timerInterval = 0 }

    /// New power tier: re-pace the coaching timer and refreshes.
    func apply(_ b: PowerBudget) {
        budget = b
        if timer != nil, b.coachTickS != timerInterval { schedule(b.coachTickS) }
    }

    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        timerInterval = interval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // Lets iOS line our wake-ups up with others, which saves power.
        t.tolerance = interval * 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = Date().timeIntervalSince(startedAt)
        // The clock shows whole seconds, so publish only when the second changes (each publish redraws the HUD).
        if Int(now) != Int(elapsed) { ticker.elapsed = now }
        ticks += 1
        if let p = pendingLive, liveThrottle.ready(at: now, every: budget.liveUpdateS) { pendingLive = nil; apply(LiveRoomSnapshot(room: p)) }
        if coverageThrottle.ready(at: now, every: budget.coverageS) { refreshCoverage() }
        if evidenceThrottle.ready(at: now, every: 1.5) { autoEvidence() }
        runDetection(now: now)
        guard let t = arSession?.currentFrame?.camera.transform else { return }
        let pos = Vec3(Double(t.columns.3.x), Double(t.columns.3.y), Double(t.columns.3.z)).plan
        let fwd = Vec3(Double(-t.columns.2.x), Double(-t.columns.2.y), Double(-t.columns.2.z)).plan
        let pose = CameraPose(position: pos, heading: atan2(fwd.y, fwd.x))
        if camera.map({ $0.position.distance(to: pose.position) > 0.03 || abs($0.heading - pose.heading) > 0.05 }) ?? true {
            ticker.camera = pose
        }
    }

    /// RoomPlan's live room. RoomPlan sends these many times a second; they are applied at most
    /// once per `liveUpdateS` (the latest one wins), since each one redraws the plan and checklists.
    /// Only the latest CapturedRoom is kept; it is converted to plan values when it is applied,
    /// so the updates that are skipped cost nothing.
    func update(_ room: CapturedRoom) {
        if liveThrottle.ready(at: Date().timeIntervalSince(startedAt), every: budget.liveUpdateS) {
            pendingLive = nil
            apply(LiveRoomSnapshot(room: room))
        } else {
            pendingLive = room
        }
    }

    private func apply(_ snapshot: LiveRoomSnapshot) {
        live = snapshot
        rebuildDerived()
    }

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
        pendingLive = nil
        live = .empty
        instruction = nil
        rebuildDerived()
    }

    func stats() -> ScanStats {
        let all = finishedWalls
        let high = all.isEmpty ? 0 : Double(all.filter { $0.detectionConfidence == "high" }.count) / Double(all.count)
        return ScanStats(rooms: finishedRooms, durationS: Date().timeIntervalSince(startedAt).rounded(),
                         instructions: instructionCounts, highConfidenceShare: high.rounded(toPlaces: 2),
                         mode: setup.mode.rawValue, coverage: coverageFraction.rounded(toPlaces: 3),
                         photos: evidence.filter { $0.jpeg != nil }.count)
    }

    /// The area coverage is measured against.
    var targetPolygon: [Vec2] {
        if setup.mode == .blueprintAssisted, let u = underlay, u.isAligned { return u.targetPolygon }
        return outlineAll
    }

    /// Rebuilds coverage from the current LiDAR mesh and picks the overlay points. The mesh is
    /// read and binned on a background queue so the main thread (and the camera) stay smooth.
    private func refreshCoverage() {
        guard let s = arSession, !coverageBusy else { return }
        // Take the mesh anchors and let the frame go at once (holding ARFrames stalls ARKit).
        let anchors = s.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        guard !anchors.isEmpty else {
            // Fallback without mesh: floor within 1.5 m of where the camera has been, plus RoomPlan's
            // walls weighted by their confidence.
            if let cam = camera {
                var y = -1.5
                while y <= 1.5 {
                    var x = -1.5
                    while x <= 1.5 {
                        if x * x + y * y <= 2.25 { walkedGrid.add(cam.position + Vec2(x, y), weight: 3) }
                        x += walkedGrid.cellM
                    }
                    y += walkedGrid.cellM
                }
            }
            var g = walkedGrid
            for w in finishedWalls + live.walls {
                let weight: UInt16 = w.detectionConfidence == "high" ? 20 : (w.detectionConfidence == "medium" ? 8 : 2)
                let n = max(1, Int(w.length / 0.1))
                for k in 0...n { g.add(w.start + (w.end - w.start) * (Double(k) / Double(n)), weight: weight) }
            }
            coverage = g
            if !overlayPoints.isEmpty { overlayPoints = [] }
            coverageFraction = g.fraction(inside: targetPolygon)
            prompt = nextPrompt()
            return
        }
        if !meshAvailable { meshAvailable = true }
        coverageBusy = true
        let maxSamples = budget.coverageSamples
        let wantPoints = wantsOverlayPoints ? budget.overlayPoints : 0
        let target = targetPolygon
        Self.work.async { [weak self] in
            let (samples, step) = MeshSampler.samplesWithStep(anchors: anchors, maxSamples: maxSamples)
            var g = CoverageGrid()
            let w = UInt16(min(step, 200))
            for sm in samples where sm.cls != .ceiling { g.add(sm.p.plan, weight: w) }
            var points: [OverlayPoint] = []
            if wantPoints > 0 {
                let k = max(1, samples.count / wantPoints)
                points = stride(from: 0, to: samples.count, by: k).map { i in
                    let sm = samples[i]
                    return OverlayPoint(world: SIMD3<Float>(Float(sm.p.x), Float(sm.p.y), Float(sm.p.z)),
                                        quality: g.quality(at: sm.p.plan), cls: sm.cls)
                }
            }
            let fraction = g.fraction(inside: target)
            DispatchQueue.main.async {
                guard let self else { return }
                self.coverageBusy = false
                self.coverage = g
                if !(points.isEmpty && self.overlayPoints.isEmpty) { self.overlayPoints = points }
                self.coverageFraction = fraction
                self.prompt = self.nextPrompt()
            }
        }
    }

    /// Rotates through what still needs doing, most important first.
    private func nextPrompt() -> String? {
        var list: [String] = []
        if setup.mode == .blueprintAssisted, underlay?.isAligned != true {
            list.append("Align the blueprint: tap Align, pick a spot on the drawing, then aim at it and tap Mark. Twice.")
        }
        if coverageFraction < 0.85 {
            list.append("\(Int(coverageFraction * 100))% covered. Walk the red and grey areas; hold the camera at chest height, pointing slightly down.")
        }
        if setup.focus.contains(.materials) || setup.focus.contains(.evidence) {
            let missing = live.walls.filter { !photographed.contains(key(wall: $0.id)) }.count
            if missing > 0 { list.append("Hold the camera on \(missing) more wall(s) for a second each: a photo is taken for its material.") }
        }
        if setup.focus.contains(.thickness), live.doors + live.openingCount > 0 {
            list.append("Look straight through each door frame from both sides: the jamb depth gives the wall thickness.")
        }
        if setup.focus.contains(.obstacles), !live.objectShapes.isEmpty {
            list.append("Walk around large objects so their real outline is captured, not just a box.")
        }
        // What this kind of space needs (Warehouse: roof deck and rack aisles; Hospital: shielded walls…).
        list += setup.environment?.prompts ?? []
        guard !list.isEmpty else { return nil }
        // A new tip every 6 seconds.
        return list[(Int(elapsed) / 6) % list.count]
    }

    private func key(wall id: String) -> String { "r\(finishedRooms)-\(id)" }
    private func key(object id: String) -> String { "r\(finishedRooms)-\(id)" }

    /// Takes a photo of the wall or object in front of the camera the first time it is in view.
    private func autoEvidence() {
        guard setup.focus.contains(.evidence) || setup.focus.contains(.materials),
              evidence.count < maxAutoPhotos, pendingPhotos < 2,
              let frame = arSession?.currentFrame, let cam = camera else { return }
        guard case .normal = frame.camera.trackingState else { return }
        if let i = EvidencePlanner.wallInView(position: cam.position, heading: cam.heading, walls: live.walls, maxRange: 4) {
            let w = live.walls[i]
            let k = key(wall: w.id)
            if !photographed.contains(k), w.detectionConfidence != "low" {
                photographed.insert(k)
                capture(frame, cam: cam, objectType: "wall", objectId: k,
                        detail: String(format: "Wall, %.1f m long", w.length), source: "auto")
                return
            }
        }
        if setup.focus.contains(.obstacles) || setup.focus.contains(.evidence),
           let j = EvidencePlanner.objectInView(position: cam.position, heading: cam.heading, objects: live.objectShapes, maxRange: 3) {
            let o = live.objectShapes[j]
            let k = key(object: o.id)
            if !photographed.contains(k) {
                photographed.insert(k)
                capture(frame, cam: cam, objectType: "obstacle", objectId: k, detail: o.category, source: "auto")
            }
        }
    }

    /// Shutter button: photo of whatever is in view, tied to the wall in front if there is one.
    func captureManual() {
        guard let frame = arSession?.currentFrame, let cam = camera else { return }
        let wall = EvidencePlanner.wallInView(position: cam.position, heading: cam.heading, walls: live.walls, maxRange: 5)
        capture(frame, cam: cam, objectType: wall == nil ? "floor" : "wall", objectId: wall.map { key(wall: live.walls[$0].id) },
                detail: "Manual photo", source: "manual")
    }

    /// Where a device sits in the photo, as a square in the upright half-size JPEG's pixels
    /// (origin top left), sized to about 60 cm at its distance. Nil when it is behind the camera
    /// or off the image.
    static func cropRect(for world: Vec3, frame: ARFrame) -> CGRect? {
        let cam = frame.camera
        let res = cam.imageResolution                       // landscape sensor pixels
        let p = simd_float3(Float(world.x), Float(world.y), Float(world.z))
        // In camera space the camera looks down -z.
        let local = simd_mul(simd_inverse(cam.transform), simd_float4(p, 1))
        guard local.z < -0.1 else { return nil }
        let depth = Double(-local.z)
        // Upright (portrait) image: width and height swap.
        let pt = cam.projectPoint(p, orientation: .portrait, viewportSize: CGSize(width: res.height, height: res.width))
        let side = min(900, max(160, Double(cam.intrinsics[0][0]) * 0.6 / depth))
        var r = CGRect(x: Double(pt.x) - side / 2, y: Double(pt.y) - side / 2, width: side, height: side)
        let bounds = CGRect(x: 0, y: 0, width: res.height, height: res.width)
        guard bounds.contains(CGPoint(x: pt.x, y: pt.y)) else { return nil }
        r = r.intersection(bounds)
        // The JPEG is half size.
        return CGRect(x: r.minX / 2, y: r.minY / 2, width: r.width / 2, height: r.height / 2)
    }

    private func capture(_ frame: ARFrame, cam: CameraPose, objectType: String, objectId: String?, detail: String, source: String,
                         crop: CGRect? = nil) {
        let item = EvidenceItem(id: "ev\(evidence.count + 1)", kind: .photo, file: nil, objectType: objectType, objectId: objectId,
                                at: Date(), cameraPosition: cam.position, cameraHeadingRad: cam.heading, detail: detail, source: source)
        // ARKit draws camera images from a small pool; holding one while a JPEG is encoded (or
        // queued behind other work) starves the pool and the camera feed stalls. So copy the image
        // into our own buffer now (about 1 ms) and hand ARKit's back at once. Encoding has its own
        // queue so it never waits behind coverage sampling.
        guard let buffer = PixelBufferCopy.copy(frame.capturedImage) else { return }
        let index = evidence.count
        evidence.append((item, nil))
        // A close-up of the device, cut from the same image, for identifying it remotely.
        var cropIndex: Int?
        if crop != nil {
            var c = item
            c.id = "ev\(evidence.count + 1)"
            c.objectType = "device_crop"
            c.detail = detail + " (close-up)"
            cropIndex = evidence.count
            evidence.append((c, nil))
        }
        evidenceCount = evidence.count
        lastCaptureNote = objectType == "floor" ? "Photo saved"
            : "Photo saved for this \(objectType == "obstacle" ? "object" : (objectType == "device" ? "device" : "wall"))"
        pendingPhotos += 1
        Self.photoQueue.async { [weak self] in
            let jpeg = Self.jpeg(buffer)
            let cropJpeg = crop.flatMap { Self.jpeg(buffer, crop: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingPhotos -= 1
                if index < self.evidence.count { self.evidence[index].jpeg = jpeg }
                if let i = cropIndex, i < self.evidence.count { self.evidence[i].jpeg = cropJpeg }
            }
        }
    }

    /// After the floor is saved: drops photo data and overlay points held for the live screen.
    func releaseMemory() {
        stop()
        evidence = evidence.map { ($0.item, nil) }
        if !overlayPoints.isEmpty { overlayPoints = [] }
        pendingLive = nil
    }

    /// Photos still being encoded; finishing a floor waits for them (see waitForPhotos).
    private var pendingPhotos = 0

    /// Waits (briefly) until every photo taken during the scan is encoded.
    func waitForPhotos() async {
        var waited = 0
        while pendingPhotos > 0 && waited < 50 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
    }

    /// Photo evidence from before a pause, put back first so numbering and counts carry on.
    func restore(_ items: [(item: EvidenceItem, jpeg: Data?)]) {
        guard !items.isEmpty else { return }
        evidence = items + evidence
        evidenceCount = evidence.count
    }

    static func jpeg(_ frame: ARFrame) -> Data? { jpeg(frame.capturedImage) }

    /// A square cut of the upright half-size image (rect in its pixels, origin top left).
    static func jpeg(_ pixelBuffer: CVPixelBuffer, crop rect: CGRect) -> Data? {
        let img = CIImage(cvPixelBuffer: pixelBuffer).oriented(.right)
        let small = img.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let e = small.extent
        // Core Image's origin is bottom left.
        let flipped = CGRect(x: e.minX + rect.minX, y: e.maxY - rect.maxY, width: rect.width, height: rect.height)
        let cut = small.cropped(to: flipped.intersection(e))
        guard !cut.extent.isEmpty, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return ciContext.jpegRepresentation(of: cut, colorSpace: cs,
                                            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8])
    }

    /// Camera image, upright for portrait, half size, as JPEG.
    static func jpeg(_ pixelBuffer: CVPixelBuffer) -> Data? {
        let img = CIImage(cvPixelBuffer: pixelBuffer).oriented(.right)
        let small = img.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return ciContext.jpegRepresentation(of: small, colorSpace: cs,
                                            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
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

    init(walls: [Wall], openings: [LiveScanMap.Segment], doors: Int, windows: Int, openingCount: Int, objects: Int, hasFloor: Bool,
         objectShapes: [Obstacle] = []) {
        self.walls = walls; self.openings = openings; self.doors = doors; self.windows = windows
        self.openingCount = openingCount; self.objects = objects; self.hasFloor = hasFloor
        self.objectShapes = objectShapes
    }
}
